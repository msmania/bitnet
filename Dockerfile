# syntax=docker/dockerfile:1

# Open WebUI requires Python >=3.11,<3.13, so 3.12 is the newest usable base.
ARG PYTHON_IMAGE=python:3.12

# ---------------------------------------------------------------------------
# Stage 1: build llama-server from microsoft/BitNet and fetch the model
# ---------------------------------------------------------------------------
FROM ${PYTHON_IMAGE} AS builder

# microsoft/BitNet main as of 2026-07-27 (embedding-model support, newer llama.cpp)
ARG BITNET_REF=0b341e582afbf9e1011f24744b554c96a3477eb5
ARG MODEL_REPO=microsoft/BitNet-b1.58-2B-4T-gguf
ARG MODEL_FILE=ggml-model-i2_s.gguf
ARG MODEL_REVISION=main
# OFF builds for a generic AVX2 CPU, so the image runs on machines other than
# the one that built it. Set to ON to tune for the build machine's CPU.
ARG GGML_NATIVE=OFF
# arm64 only (ignored when GGML_NATIVE=ON). The I2_S kernels are only correct
# on ARM when built with the dot-product extension.
ARG ARM_ARCH=armv8.2-a+dotprod

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    git build-essential cmake clang \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app/BitNet
RUN git init -q . \
  && git remote add origin https://github.com/microsoft/BitNet.git \
  && git fetch -q --depth 1 origin "${BITNET_REF}" \
  && git checkout -q FETCH_HEAD \
  && git submodule update --init --recursive --depth 1

# Fixes that upstream has not merged yet; see patches/README.md.
COPY patches/ /patches/
RUN cd 3rdparty/llama.cpp && git apply --verbose /patches/*.patch

# Only llama-server is needed at runtime; link it statically so that it is the
# single artifact to copy. Its own web UI is left out: Open WebUI is the front
# end, and the UI assets llama.cpp would download at build time no longer match
# this llama.cpp revision.
RUN case "$(uname -m)" in \
    aarch64|arm64) arch_flags="-DGGML_CPU_ARM_ARCH=${ARM_ARCH}" ;; \
    *) arch_flags="" ;; \
  esac \
  && cmake -B build \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=clang \
    -DCMAKE_CXX_COMPILER=clang++ \
    -DGGML_NATIVE=${GGML_NATIVE} \
    -DBUILD_SHARED_LIBS=OFF \
    -DLLAMA_OPENSSL=OFF \
    -DLLAMA_BUILD_UI=OFF \
    -DLLAMA_USE_PREBUILT_UI=OFF \
    -DLLAMA_BUILD_COMMON=ON \
    -DLLAMA_BUILD_TOOLS=ON \
    -DLLAMA_BUILD_SERVER=ON \
    ${arch_flags} \
  && cmake --build build --target llama-server -j "$(nproc)"

# The published GGUF is already in i2_s format, so no conversion is needed.
RUN pip install --no-cache-dir huggingface_hub \
  && hf download "${MODEL_REPO}" "${MODEL_FILE}" \
    --revision "${MODEL_REVISION}" --local-dir /models

# ---------------------------------------------------------------------------
# Stage 2: runtime (Open WebUI in front of llama-server)
# ---------------------------------------------------------------------------
FROM ${PYTHON_IMAGE}

ARG OPEN_WEBUI_VERSION=0.14.3
ARG MODEL_FILE=ggml-model-i2_s.gguf

# BitNet inference is CPU-only, so prefer the CPU build of torch (pulled in by
# Open WebUI) over the default one that bundles several GB of CUDA libraries.
RUN pip install --no-cache-dir \
    --extra-index-url https://download.pytorch.org/whl/cpu \
    "open-webui==${OPEN_WEBUI_VERSION}"

# Open WebUI rewrites files in its static directory at startup.
RUN useradd --create-home --uid 1000 app \
  && mkdir -p /data /app/BitNet/models \
  && chown app:app /data \
  && chown -R app:app "$(python -c "import importlib.util as u; print(u.find_spec('open_webui').submodule_search_locations[0])")/static"

COPY --from=builder /app/BitNet/build/bin/llama-server /app/BitNet/
COPY --from=builder /models/${MODEL_FILE} /app/BitNet/models/
COPY chat-template.jinja /app/BitNet/
COPY --chmod=755 entrypoint.sh /app/

ENV MODEL_PATH=/app/BitNet/models/${MODEL_FILE}
ENV CHAT_TEMPLATE_FILE=/app/BitNet/chat-template.jinja
ENV BACKEND_PORT=10000
ENV PORT=8080
ENV CTX_SIZE=2048
ENV DATA_DIR=/data
ENV RAG_EMBEDDING_ENGINE=openai
ENV OPENAI_API_BASE_URL=http://127.0.0.1:10000/v1

USER app
WORKDIR /data
VOLUME /data
EXPOSE 8080

ENTRYPOINT ["/app/entrypoint.sh"]
