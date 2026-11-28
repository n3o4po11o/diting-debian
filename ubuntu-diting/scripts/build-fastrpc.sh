#!/bin/bash
# Build fastrpc-diting: Qualcomm's FastRPC userspace (BSD-3-Clause) at the
# pinned commit, for adsprpcd (the ADSP audio PD that loads the voice call's
# dynamic modules). The distribution does not package it (Debian has no
# fastrpc package). Natively on an arm64 host. Elsewhere in a build chroot
# (lib-buildd.sh): cross-built where the host is another architecture, with
# autotools' --host and the arm64 libyaml (since 2026-11-28); DITING_CROSS=0
# takes the arm64 chroot under qemu-user, as before. libyaml is a build and
# runtime dependency, so it is in Depends.
. "$(dirname "$0")/lib.sh"
need dpkg-deb autoreconf libtoolize make gcc git

PKG=fastrpc-diting
files=('debs/fastrpc-diting_*_arm64.deb')
# Built before from the same inputs, the package still there: not built again
# (the fingerprint cache, lib.sh)
key="$(cache_key "@$UD/scripts/build-fastrpc.sh" "$FASTRPC_COMMIT" "$(build_way cross)")"
if cache_ok fastrpc-diting "$key" "${files[@]}"; then
	log "fastrpc: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
need_ref fastrpc "$FASTRPC_URL" "$FASTRPC_COMMIT"
SRC="$DITING_TOP/references/fastrpc"
build_native() {
	(cd "$b/src" && sh ./autogen.sh && ./configure --prefix=/usr --libdir=/usr/lib/aarch64-linux-gnu &&
		make -j"$(nproc)" && make install DESTDIR="$b/root") > "$OUT/logs/fastrpc-build.log" 2>&1
}
build_chroot() {
	# A chroot: the bare cross toolchain cannot satisfy the libyaml build
	# dependency, the chroot installs it with apt. Cross-built, the tools
	# are the host's and libyaml and libbsd the target's.
	. "$UD/scripts/lib-buildd.sh"
	buildd_setup cross
	host=()
	libs="libyaml-dev libbsd-dev"
	if [ -n "$cross" ]; then
		host=(--host="$TRIPLET")
		libs="libyaml-dev:$TARGET libbsd-dev:$TARGET"
	fi
	sudo rm -rf "$CH/build/fastrpc" "$CH/build/fastrpc-root"
	sudo mkdir -p "$CH/build/fastrpc"
	sudo cp -a "$b/src/." "$CH/build/fastrpc/"
	# shellcheck disable=SC2086 # the libraries are words, one package each
	inch apt-get -y -q install --no-install-recommends autoconf automake libtool \
		pkg-config $libs gcc make libc6-dev > /dev/null
	# shellcheck disable=SC2086 # no --host at all in the arm64 chroot
	inch sh -ec "cd /build/fastrpc && sh ./autogen.sh &&
		./configure ${host[*]} --prefix=/usr --libdir=/usr/lib/aarch64-linux-gnu &&
		make -j\"\$(nproc)\" && make install DESTDIR=/build/fastrpc-root" \
		> "$OUT/logs/fastrpc-build.log" 2>&1
	sudo cp -a "$CH/build/fastrpc-root/." "$b/root/"
	sudo chown -R "$(id -u):$(id -g)" "$b/root"
}
PKG_VERSION="0.0~git$(git -C "$SRC" show -s --format=%cd --date=format:%Y%m%d HEAD).$(git -C "$SRC" rev-parse --short=7 HEAD)-1"

b="$WORK/fastrpc"
rm -rf "$b"
mkdir -p "$b/src" "$b/root" "$OUT/debs" "$OUT/logs"
git -C "$SRC" archive HEAD | tar -x -C "$b/src"
if [ "$(dpkg --print-architecture 2>/dev/null || uname -m)" = arm64 ]; then
	log "building fastrpc $FASTRPC_COMMIT (native arm64)"
	build_native
elif [ "${DITING_CROSS:-1}" = 1 ]; then
	log "building fastrpc $FASTRPC_COMMIT (cross-built for arm64)"
	build_chroot
else
	log "building fastrpc $FASTRPC_COMMIT (arm64 buildd chroot under qemu)"
	build_chroot
fi ||
	{ tail -30 "$OUT/logs/fastrpc-build.log"; die "fastrpc build failed"; }
# runtime only: no headers, static or libtool archives
rm -rf "$b/root/usr/include" "$b/root/usr/lib/aarch64-linux-gnu/pkgconfig" \
	"$b/root/usr/share/fastrpc_test" "$b/root/usr/bin/fastrpc_test" \
	"$b/root/usr/lib/aarch64-linux-gnu/fastrpc_test"
# upstream systemd units are not used: device-xiaomi-diting starts adsprpcd
rm -rf "$b/root/usr/lib/systemd" "$b/root/lib/systemd"
find "$b/root" \( -name '*.la' -o -name '*.a' \) -delete
mkdir -p "$b/root/DEBIAN" "$b/root/usr/share/doc/$PKG"
cp "$b/src/LICENSE.txt" "$b/root/usr/share/doc/$PKG/copyright" 2>/dev/null ||
	cp "$b/src"/LICENSE* "$b/root/usr/share/doc/$PKG/copyright"
echo "$FASTRPC_URL $FASTRPC_COMMIT" > "$b/root/usr/share/doc/$PKG/SOURCE"
cat > "$b/root/DEBIAN/control" <<C
Package: $PKG
Version: $PKG_VERSION
Architecture: arm64
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: libc6, libyaml-0-2, libbsd0
Section: libs
Priority: optional
Homepage: https://github.com/qualcomm/fastrpc
Description: Qualcomm FastRPC userspace for Xiaomi diting (local build)
 libadsprpc, libcdsprpc, libsdsprpc and the adsprpcd/cdsprpcd daemons from
 Qualcomm's FastRPC project at commit ${FASTRPC_COMMIT:0:12}. On diting,
 adsprpcd hosts the ADSP audio PD that loads the voice call modules.
C
mkdir -p "$b/root/DEBIAN"
printf '#!/bin/sh\nset -e\n[ "$1" = configure ] && ldconfig || true\n' > "$b/root/DEBIAN/postinst"
printf '#!/bin/sh\nset -e\n[ "$1" = remove ] && ldconfig || true\n' > "$b/root/DEBIAN/postrm"
chmod 755 "$b/root/DEBIAN/postinst" "$b/root/DEBIAN/postrm"
chmod -R u=rwX,go=rX "$b/root/usr"
deb="$OUT/debs/${PKG}_${PKG_VERSION}_arm64.deb"
dpkg-deb --root-owner-group -Zxz --build "$b/root" "$deb" >/dev/null
log "wrote $deb"
dpkg-deb -c "$deb" | awk '{print $6}' | grep -v '/$'
cache_put fastrpc-diting "$key" "${files[@]}"
