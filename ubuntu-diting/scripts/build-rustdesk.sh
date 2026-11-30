#!/bin/bash
# Build RustDesk 1.5.3 PipeWire DMA-BUF + VA-API VPP core library
# (liblibrustdesk.so) via packages/rustdesk-dmabuf/build.sh and fetch the
# matching upstream rustdesk-1.5.3-aarch64.deb into output/rustdesk/.
#
#   make rustdesk
#
# Requires Docker (with arm64 support or QEMU binfmt on x86_64) and network
# access to GitHub/crates.io on the first build.
. "$(dirname "$0")/lib.sh"
need curl

RUSTDESK_VERSION="${RUSTDESK_VERSION:-1.5.3}"
RUSTDESK_DEB_URL="https://github.com/rustdesk/rustdesk/releases/download/${RUSTDESK_VERSION}/rustdesk-${RUSTDESK_VERSION}-aarch64.deb"
PKG="$UD/packages/rustdesk-dmabuf"
RDOUT="$OUT/rustdesk"
DEB="$RDOUT/rustdesk-${RUSTDESK_VERSION}-aarch64.deb"
OUT_DEB="$RDOUT/rustdesk-${RUSTDESK_VERSION}-diting-arm64.deb"
SO="$RDOUT/liblibrustdesk.so"
files=("rustdesk/rustdesk-${RUSTDESK_VERSION}-diting-arm64.deb" "rustdesk/liblibrustdesk.so")

key="$(cache_key "@$PKG/patches" "$PKG/Dockerfile" "$PKG/build.sh" "$UD/scripts/build-rustdesk.sh" "$RUSTDESK_VERSION")"
if cache_ok rustdesk "$key" "${files[@]}"; then
	log "rustdesk: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi

mkdir -p "$RDOUT" "$OUT/logs"

if [ ! -s "$DEB" ]; then
	log "fetching rustdesk-${RUSTDESK_VERSION}-aarch64.deb"
	curl -fL --retry 3 -o "$DEB.tmp" "$RUSTDESK_DEB_URL"
	mv "$DEB.tmp" "$DEB"
fi

log "building liblibrustdesk.so ($RUSTDESK_VERSION + DMA-BUF/VA-API)"
"$PKG/build.sh" "$WORK/rustdesk-dmabuf" "$RDOUT" > "$OUT/logs/rustdesk-build.log" 2>&1 ||
	{ tail -40 "$OUT/logs/rustdesk-build.log"; die "rustdesk-dmabuf build failed"; }

[ -s "$SO" ] || die "missing $SO after build"

log "repacking $OUT_DEB with DMA-BUF liblibrustdesk.so"
repack="$WORK/rustdesk-repack"
rm -rf "$repack"
dpkg-deb -R "$DEB" "$repack"
install -m 755 "$SO" "$repack/usr/share/rustdesk/lib/librustdesk.so"
(cd "$repack" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' | xargs -0 md5sum > DEBIAN/md5sums)
dpkg-deb -b "$repack" "$OUT_DEB"
rm -rf "$repack"

cache_put rustdesk "$key" "${files[@]}"
log "wrote $OUT_DEB and $SO"
