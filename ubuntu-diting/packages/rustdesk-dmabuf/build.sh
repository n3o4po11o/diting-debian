#!/usr/bin/env bash
set -euo pipefail

# Build liblibrustdesk.so (RustDesk 1.5.3 + PipeWire DMA-BUF zero-copy + VA-API VPP)
# inside an arm64 Debian Trixie Docker container.
#
# Usage:
#   ./build.sh [work_dir] [output_dir]
#
# Defaults:
#   work_dir   = ./work
#   output_dir = ./output

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(realpath -m "${1:-$SCRIPT_DIR/work}")"
OUTPUT_DIR="$(realpath -m "${2:-$SCRIPT_DIR/output}")"

RUSTDESK_TAG="${RUSTDESK_TAG:-1.5.3}"
HWCODEC_REV="${HWCODEC_REV:-ec38eba}"
IMAGE_NAME="${IMAGE_NAME:-rustdesk-builder:trixie}"
DOCKER="${DOCKER:-docker}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 6)}"

mkdir -p "$WORK_DIR/cargo-registry" "$WORK_DIR/cargo-git" "$OUTPUT_DIR"

if ! $DOCKER image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
  echo "[*] Building Docker image $IMAGE_NAME ..."
  $DOCKER build -t "$IMAGE_NAME" "$SCRIPT_DIR"
fi

if [ ! -d "$WORK_DIR/rustdesk/.git" ]; then
  echo "[*] Cloning rustdesk ($RUSTDESK_TAG) ..."
  git clone --depth 1 --branch "$RUSTDESK_TAG" https://github.com/rustdesk/rustdesk.git "$WORK_DIR/rustdesk"
  git -C "$WORK_DIR/rustdesk" submodule update --init --depth 1 libs/hbb_common
fi

if [ ! -d "$WORK_DIR/hwcodec/.git" ]; then
  echo "[*] Cloning hwcodec ($HWCODEC_REV) ..."
  git clone https://github.com/rustdesk-org/hwcodec.git "$WORK_DIR/hwcodec"
  git -C "$WORK_DIR/hwcodec" checkout "$HWCODEC_REV"
fi

echo "[*] Resetting worktrees and applying patches ..."
git -C "$WORK_DIR/rustdesk" checkout -- .
git -C "$WORK_DIR/rustdesk" clean -fd -e target -e src/bridge_generated.rs
git -C "$WORK_DIR/hwcodec" checkout -- .
git -C "$WORK_DIR/hwcodec" clean -fd

git -C "$WORK_DIR/hwcodec" apply "$SCRIPT_DIR/patches/hwcodec-dmabuf-vaapi.patch"
git -C "$WORK_DIR/rustdesk" apply "$SCRIPT_DIR/patches/rustdesk-dmabuf-vaapi.patch"

echo "[*] Building liblibrustdesk.so inside $IMAGE_NAME (-j $JOBS) ..."
$DOCKER run --rm --name rustdesk-build-run \
  -v "$WORK_DIR/rustdesk:/src" \
  -v "$WORK_DIR/hwcodec:/hwcodec" \
  -v "$WORK_DIR/cargo-registry:/usr/local/cargo/registry" \
  -v "$WORK_DIR/cargo-git:/usr/local/cargo/git" \
  -e RUSTFLAGS="-C link-arg=-fuse-ld=lld" \
  -w /src \
  "$IMAGE_NAME" \
  bash -c "
    set -e
    if [ ! -f src/bridge_generated.rs ]; then
      flutter_rust_bridge_codegen \
        --rust-input ./src/flutter_ffi.rs \
        --dart-output /tmp/generated_bridge.dart \
        --c-output /tmp/bridge_generated.h \
        --rust-output ./src/bridge_generated.rs || true
    fi
    test -f src/bridge_generated.rs
    cargo build --release --lib --features flutter,hwcodec,linux-pkg-config -j $JOBS
  "

install -m 755 "$WORK_DIR/rustdesk/target/release/liblibrustdesk.so" "$OUTPUT_DIR/liblibrustdesk.so"
echo "[+] Built: $OUTPUT_DIR/liblibrustdesk.so"
ls -lh "$OUTPUT_DIR/liblibrustdesk.so"
