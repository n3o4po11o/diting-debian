#!/bin/bash
# Build libfprint-2-2 with Goodix QSEE (gfdit) support for Xiaomi Diting.
. "$(dirname "$0")/lib.sh"
need git tar

UPSTREAM="$DITING_TOP/references/libfprint"
UPSTREAM_COMMIT="430e24e538ba137b6edcfe2e1b3b8cc29c66fa6a"
PKG="$UD/packages/libfprint"
files=('debs/libfprint-2-2_*_arm64.deb')

key="$(cache_key "@$PKG/patches" "@$PKG/debian" "@$UD/scripts/build-libfprint.sh" "$UPSTREAM_COMMIT" "$(build_way cross)")"
if cache_ok libfprint "$key" "${files[@]}"; then
	log "libfprint: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$UD/scripts/lib-buildd.sh"

[ -d "$UPSTREAM/.git" ] || die "missing $UPSTREAM"

shopt -s nullglob
patches=("$PKG"/patches/*.patch)
shopt -u nullglob

log "preparing libfprint source (${UPSTREAM_COMMIT:0:7} + ${#patches[@]} patch(es))"
src="$WORK/libfprint-pkg"
rm -rf "$src" && mkdir -p "$src"
git -C "$UPSTREAM" archive --format=tar "$UPSTREAM_COMMIT" | tar -x -C "$src"
rm -rf "$src/debian"
cp -a "$PKG/debian" "$src/debian"
if [ ${#patches[@]} -gt 0 ]; then
	mkdir -p "$src/debian/patches"
	for p in "${patches[@]}"; do
		cp "$p" "$src/debian/patches/"
		basename "$p" >> "$src/debian/patches/series"
	done
fi

buildd_setup cross
buildd_build "$src" libfprint meson ninja-build pkgconf libglib2.0-dev libgusb-dev libgudev-1.0-dev libnss3-dev libpixman-1-dev libudev-dev quilt
cache_put libfprint "$key" "${files[@]}"
