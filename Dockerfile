# syntax=docker/dockerfile:1
ARG CUDA_VERSION=13.4.3

FROM nvidia/cuda:${CUDA_VERSION}-devel-ubuntu24.04 AS build
ARG BASALT_REF=v0.10.0
ARG BASALT_MODELS=all
# Basalt 0.10.0 needs GCC 13 or newer (Ubuntu 24.04's g++ is 13).
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates cmake g++ make git python3 \
 && rm -rf /var/lib/apt/lists/*
ADD --keep-git-dir=true https://github.com/jesdga95/basalt.git#${BASALT_REF} /src
WORKDIR /src
# uv (fetched by the build, pinned in cmake/python_env.cmake) makes the server's
# Python environment. Keep it on the image's /usr/bin/python3, which the final
# stage has at the same path; never a Python uv downloads into this stage's home.
ENV UV_PYTHON=/usr/bin/python3 \
    UV_PYTHON_PREFERENCE=only-system \
    UV_PYTHON_DOWNLOADS=never \
    UV_LINK_MODE=copy \
    UV_NO_CACHE=1
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=Release "-DBASALT_MODELS=${BASALT_MODELS}" \
 && cmake --build build -j"$(nproc)"
# A release archive's tree, then its venv: since 0.10.0 pyproject.toml and
# uv.lock replace requirements.txt, and `uv sync --locked` installs them. The
# venv names /opt/basalt absolutely, so the final stage keeps that path.
RUN python3 tools/package_release.py --tag "${BASALT_REF}" --platform linux-x64 --out /dist \
 && mkdir /opt/basalt \
 && tar -xzf /dist/basalt-*.tar.gz -C /opt/basalt --strip-components=1 \
 && uv=$(sed -n 's/^BASALT_UV:FILEPATH=//p' build/CMakeCache.txt) \
 && cd /opt/basalt && "$uv" sync --locked

FROM nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu24.04
# The base carries cuBLAS, the one CUDA library the engine loads (the CUDA
# runtime is linked in since 0.10.0). python3 is what the venv's python points
# at; the FFmpeg libraries are loaded at run time for video input.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates libavcodec60 libavformat60 libavutil58 libswscale7 python3 \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /opt/basalt /opt/basalt
COPY entrypoint.py /usr/local/lib/basalt-entrypoint.py
ENV PATH=/opt/basalt/bin:$PATH \
    PYTHONUNBUFFERED=1
WORKDIR /opt/basalt
EXPOSE 8080
ENTRYPOINT ["python3", "/usr/local/lib/basalt-entrypoint.py"]
