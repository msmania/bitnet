# bitnet

[Open WebUI](https://github.com/open-webui/open-webui) in front of
[bitnet.cpp](https://github.com/microsoft/BitNet) serving
[BitNet b1.58 2B4T](https://huggingface.co/microsoft/BitNet-b1.58-2B-4T-gguf)
on CPU, in one container.

Derived from
[kinesis-network/docker-image-samples/05-bitnet](https://github.com/kinesis-network/docker-image-samples/tree/main/05-bitnet).

## Run

```sh
docker run --rm -p 127.0.0.1:8080:8080 \
  -e WEBUI_ADMIN_EMAIL=me@example.com \
  -e WEBUI_ADMIN_PASSWORD='choose-a-long-password' \
  -v bitnet-data:/data \
  ghcr.io/msmania/bitnet:latest
```

Then open http://localhost:8080 and sign in with that account.

The container refuses to start until an admin account is configured, because
an Open WebUI admin can run Python on the server. See [Security](#security).

## Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `WEBUI_ADMIN_EMAIL`, `WEBUI_ADMIN_PASSWORD` | unset | Admin account created on first start. Sign-up is disabled once it exists. |
| `ALLOW_OPEN_SIGNUP` | `false` | `true` starts without an admin account; the first visitor to register becomes admin. |
| `PORT` | `8080` | Open WebUI port. |
| `BACKEND_PORT` | `10000` | llama-server port (loopback only). |
| `CTX_SIZE` | `2048` | llama-server context size. |
| `CHAT_TEMPLATE_FILE` | `/app/BitNet/chat-template.jinja` | Jinja chat template passed to llama-server. |
| `DATA_DIR` | `/data` | Open WebUI database, uploads and secret key. Mount a volume to keep them. |

Any other [Open WebUI environment variable](https://docs.openwebui.com/getting-started/env-configuration)
is passed through.

## Build

```sh
docker build -t bitnet .
./test/smoke.sh bitnet
```

| Build arg | Default | Purpose |
| --- | --- | --- |
| `BITNET_REF` | `0b341e5` (2026-07-27) | microsoft/BitNet commit to build. |
| `OPEN_WEBUI_VERSION` | `0.14.3` | Open WebUI release from PyPI. |
| `MODEL_REPO`, `MODEL_FILE`, `MODEL_REVISION` | BitNet-b1.58-2B-4T-gguf, `ggml-model-i2_s.gguf`, `main` | Model baked into the image. |
| `GGML_NATIVE` | `OFF` | `ON` tunes llama-server for the build machine's CPU; `OFF` targets any AVX2 CPU. |
| `ARM_ARCH` | `armv8.2-a+dotprod` | arm64 only: `-march` for llama-server. Needs a CPU with dot-product (Raspberry Pi 5, Graviton2+, Apple silicon; not Raspberry Pi 4). |
| `PYTHON_IMAGE` | `python:3.12` | Base image. Open WebUI does not support Python 3.13+ yet. |

Pushes to `main` and `v*` tags publish `ghcr.io/msmania/bitnet` through
[GitHub Actions](.github/workflows/docker.yml), after the smoke test passes.
The image is built for linux/amd64 and linux/arm64, each on a native runner.

## Patches and chat template

microsoft/BitNet at the pinned commit produces wrong output for this model, so
the build applies [patches](patches/README.md) to its llama.cpp submodule that
upstream has not merged yet.

The chat template embedded in the GGUF does not match the model either.
`chat-template.jinja` is the template from `tokenizer_config.json` in
[microsoft/bitnet-b1.58-2B-4T](https://huggingface.co/microsoft/bitnet-b1.58-2B-4T)
and is passed to llama-server explicitly.

## Security

The original 05-bitnet image set `WEBUI_AUTH=False`, which makes every visitor
an admin. Open WebUI admins can install Tools and Functions, which are Python
code executed by the server, so anyone who could reach the port could run
commands in the container. This image differs as follows:

- Authentication is on, and the container will not start without an admin
  account unless `ALLOW_OPEN_SIGNUP=true`.
- llama-server listens on 127.0.0.1 only; it has no authentication of its own.
- Both processes run as an unprivileged user (uid 1000).

Authentication is the only thing between the internet and code execution
here. If the container is reachable from outside, also restrict who can reach
it (IP allowlist, VPN or an authenticating proxy) and keep Open WebUI updated.
