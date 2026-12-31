#!/bin/bash
# Starts the image and checks that it serves chat completions, and only to
# authenticated users. Usage: test/smoke.sh <image>
set -euo pipefail

image="${1:?usage: smoke.sh <image>}"
name="bitnet-smoke-$$"
port=18080
base="http://127.0.0.1:${port}"
email="ci@example.com"
password="$(openssl rand -hex 16)"

cleanup() {
  status=$?
  if [[ ${status} -ne 0 ]]; then
    docker logs --tail 80 "${name}" 2>&1 || true
  fi
  docker rm -f "${name}" >/dev/null 2>&1 || true
  exit "${status}"
}
trap cleanup EXIT

echo "--- refuses to start without an admin account"
if docker run --rm "${image}" >/dev/null 2>&1; then
  echo "container started without WEBUI_ADMIN_EMAIL/WEBUI_ADMIN_PASSWORD" >&2
  exit 1
fi

echo "--- starts with an admin account"
docker run -d --name "${name}" -p "127.0.0.1:${port}:8080" \
  -e WEBUI_ADMIN_EMAIL="${email}" -e WEBUI_ADMIN_PASSWORD="${password}" \
  "${image}" >/dev/null

for _ in $(seq 1 120); do
  if curl -fsS "${base}/health" >/dev/null 2>&1; then break; fi
  if [[ "$(docker inspect -f '{{.State.Running}}' "${name}")" != "true" ]]; then
    echo "container exited during startup" >&2
    exit 1
  fi
  sleep 2
done
curl -fsS "${base}/health" >/dev/null

echo "--- runs as a non-root user, backend bound to loopback only"
[[ "$(docker exec "${name}" id -u)" != "0" ]]
docker exec "${name}" python -c "
import socket, sys
ip = socket.gethostbyname(socket.gethostname())
s = socket.socket(); s.settimeout(2)
sys.exit(0 if s.connect_ex((ip, 10000)) != 0 else 1)"

echo "--- model output is sane (raw completion, no chat template involved)"
completion="$(docker exec "${name}" python -c "
import json, urllib.request
req = urllib.request.Request(
    'http://127.0.0.1:10000/completion',
    data=json.dumps({'prompt': 'The capital of France is',
                     'n_predict': 8, 'temperature': 0}).encode(),
    headers={'Content-Type': 'application/json'})
for _ in range(60):
    try:
        print(json.load(urllib.request.urlopen(req, timeout=120))['content'])
        break
    except OSError:
        import time; time.sleep(2)
")"
echo "completion: ${completion}"
grep -q "Paris" <<< "${completion}"

echo "--- rejects unauthenticated requests and sign-ups"
code="$(curl -s -o /dev/null -w '%{http_code}' "${base}/api/models")"
[[ "${code}" == "401" || "${code}" == "403" ]]
code="$(curl -s -o /dev/null -w '%{http_code}' -X POST "${base}/api/v1/auths/signup" \
  -H 'Content-Type: application/json' \
  -d '{"name":"x","email":"x@example.com","password":"correct-horse-battery"}')"
[[ "${code}" == "401" || "${code}" == "403" ]]

echo "--- signs in and completes a chat"
token="$(curl -fsS -X POST "${base}/api/v1/auths/signin" \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"${email}\",\"password\":\"${password}\"}" | jq -er .token)"

model=""
for _ in $(seq 1 60); do
  model="$(curl -fsS "${base}/api/models" -H "Authorization: Bearer ${token}" \
    | jq -r '.data[0].id // empty')"
  [[ -n "${model}" ]] && break
  sleep 2
done
[[ -n "${model}" ]]
echo "model: ${model}"

# Same question through Open WebUI and the chat template, at temperature 0.
answer="$(curl -fsS -X POST "${base}/api/chat/completions" \
  -H "Authorization: Bearer ${token}" -H 'Content-Type: application/json' \
  -d "{\"model\":\"${model}\",\"stream\":false,\"max_tokens\":32,\"temperature\":0,
       \"messages\":[{\"role\":\"user\",\"content\":\"What is the capital of France?\"}]}" \
  | jq -er '.choices[0].message.content')"
echo "chat answer: ${answer}"
grep -q "Paris" <<< "${answer}"

echo "OK"
