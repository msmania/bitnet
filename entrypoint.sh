#!/bin/bash
set -euo pipefail

: "${PORT:=8080}"
: "${BACKEND_PORT:=10000}"
: "${CTX_SIZE:=2048}"
: "${DATA_DIR:=/data}"

# An Open WebUI admin can run Python on the server (Tools/Functions), so an
# instance that anyone can become admin of is remote code execution for anyone
# who can reach the port. Refuse to start in that state unless asked to.
auth="${WEBUI_AUTH:-true}"
if [[ "${auth,,}" != "true" ]]; then
  echo "WARNING: WEBUI_AUTH is disabled. Every visitor is an admin." \
       "Do not expose this port beyond localhost." >&2
elif [[ ! -f "${DATA_DIR}/webui.db" \
        && ( -z "${WEBUI_ADMIN_EMAIL:-}" || -z "${WEBUI_ADMIN_PASSWORD:-}" ) \
        && "${ALLOW_OPEN_SIGNUP:-false}" != "true" ]]; then
  cat >&2 <<'EOF'
ERROR: no admin account is configured.

Set WEBUI_ADMIN_EMAIL and WEBUI_ADMIN_PASSWORD to create the admin account on
first start (sign-up is then disabled), e.g.

  docker run -e WEBUI_ADMIN_EMAIL=me@example.com -e WEBUI_ADMIN_PASSWORD=... ...

To let the first visitor register as admin instead (only safe when the port
is not reachable by anyone else), set ALLOW_OPEN_SIGNUP=true.
EOF
  exit 1
fi

# `open-webui serve` keeps its generated secret key in the working directory.
cd "${DATA_DIR}"

trap 'kill $(jobs -p) 2>/dev/null || true' TERM INT

# The backend has no authentication of its own: keep it on loopback so that
# only Open WebUI can reach it.
/app/BitNet/llama-server \
  --model "${MODEL_PATH}" \
  --host 127.0.0.1 \
  --port "${BACKEND_PORT}" \
  --ctx-size "${CTX_SIZE}" &

OPENAI_API_BASE_URL="http://127.0.0.1:${BACKEND_PORT}/v1" \
  open-webui serve --host 0.0.0.0 --port "${PORT}" &

# Exit (and let the container restart) as soon as either process stops.
wait -n
status=$?
kill $(jobs -p) 2>/dev/null || true
exit "${status}"
