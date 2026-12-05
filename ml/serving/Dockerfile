# Model server: Ollama serving the champion model on an NVIDIA GPU (Cloud Run L4),
# OpenAI-compatible on port 8080. Without a GPU, Ollama falls back to the CPU.
# The weights are baked into the image at build time, so a Cloud Run cold start downloads
# nothing. MODEL comes from the champion record (registry.py passes it):
#   docker build --build-arg MODEL=qwen3:4b-q4_K_M -t pantrypath-model-server ml/serving
ARG OLLAMA_VERSION=0.40.15

# Take the Ollama binary, its CPU backends and its CUDA backends (cuda_*) from the official
# image; leave the runtimes Cloud Run's NVIDIA GPUs don't use (ROCm, Vulkan, MLX-CUDA with
# cuDNN, the CUDA headers)
FROM ollama/ollama:${OLLAMA_VERSION} AS ollama
RUN rm -rf /usr/lib/ollama/mlx_cuda_* /usr/lib/ollama/include \
           /usr/lib/ollama/rocm* /usr/lib/ollama/vulkan*

FROM ubuntu:24.04
# ca-certificates: the model pull below; the backends need only glibc and libstdc++ (the
# CUDA ones bring their own CUDA libraries, and Cloud Run mounts the NVIDIA driver)
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=ollama /usr/bin/ollama /usr/bin/ollama
COPY --from=ollama /usr/lib/ollama /usr/lib/ollama

ARG MODEL
# Keep the model loaded between requests, one request at a time (Cloud Run concurrency 1),
# and leave room for the refine prompt plus its reply. The NVIDIA_* and LD_LIBRARY_PATH
# lines are the official image's: where Cloud Run mounts the driver, and what it exposes.
ENV OLLAMA_HOST=0.0.0.0:8080 \
    NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility \
    LD_LIBRARY_PATH=/usr/local/nvidia/lib:/usr/local/nvidia/lib64 \
    OLLAMA_MODELS=/models \
    OLLAMA_KEEP_ALIVE=-1 \
    OLLAMA_NUM_PARALLEL=1 \
    OLLAMA_CONTEXT_LENGTH=8192

RUN test -n "$MODEL" || (echo "build with --build-arg MODEL=<ollama model id>" && exit 1); \
    ollama serve & pid=$!; \
    until ollama list >/dev/null 2>&1; do sleep 1; done; \
    ollama pull "$MODEL" && kill "$pid"

EXPOSE 8080
ENTRYPOINT ["/usr/bin/ollama"]
CMD ["serve"]
