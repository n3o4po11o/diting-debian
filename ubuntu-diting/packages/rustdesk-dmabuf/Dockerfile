FROM debian:trixie

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    clang \
    cmake \
    curl \
    git \
    libaom-dev \
    libasound2-dev \
    libavcodec-dev \
    libavfilter-dev \
    libavformat-dev \
    libavutil-dev \
    libclang-dev \
    libdbus-1-dev \
    libdrm-dev \
    libgstreamer-plugins-base1.0-dev \
    libgstreamer1.0-dev \
    libgtk-3-dev \
    libopus-dev \
    libpipewire-0.3-dev \
    libpulse-dev \
    libssl-dev \
    libswscale-dev \
    libva-dev \
    libvpx-dev \
    libxcb-randr0-dev \
    libxcb-shape0-dev \
    libxcb-xfixes0-dev \
    libxdo-dev \
    libxfixes-dev \
    libxtst-dev \
    libyuv-dev \
    lld \
    nasm \
    ninja-build \
    pkg-config \
    python3 \
    yasm \
    && rm -rf /var/lib/apt/lists/*

ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal \
    && rustup default stable \
    && chmod -R a+rX /usr/local/rustup /usr/local/cargo

WORKDIR /src

RUN rustup component add rustfmt
ENV VCPKG_ROOT=/opt/vcpkg
RUN mkdir -p /opt/vcpkg/installed/arm64-linux && \
    ln -s /usr/include/aarch64-linux-gnu /opt/vcpkg/installed/arm64-linux/include && \
    ln -s /usr/lib/aarch64-linux-gnu /opt/vcpkg/installed/arm64-linux/lib
RUN printf "prefix=/usr\nlibdir=\${prefix}/lib/aarch64-linux-gnu\nincludedir=\${prefix}/include\nName: libyuv\nDescription: YUV conversion and scaling\nVersion: 0.0.1899\nLibs: -L\${libdir} -lyuv\nCflags: -I\${includedir}\n" > /usr/lib/aarch64-linux-gnu/pkgconfig/libyuv.pc
RUN cargo install cargo-expand --locked && \
    cargo install flutter_rust_bridge_codegen --version 1.80.1 --features "uuid" --locked
