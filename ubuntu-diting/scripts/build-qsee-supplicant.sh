#!/bin/bash
# Build qsee-supplicant-diting: QSEECOM listener supplicant and TA loader
# (BSD-2-Clause) + systemd/udev integration for Goodix fingerprint on diting.
. "$(dirname "$0")/lib.sh"
need dpkg-deb make gcc

PKG=qsee-supplicant-diting
VER=0.1.0
files=('debs/qsee-supplicant-diting_*_arm64.deb')
key="$(cache_key "@$UD/scripts/build-qsee-supplicant.sh" "@$UD/packages/qsee-supplicant" "$(build_way cross)")"
if cache_ok qsee-supplicant-diting "$key" "${files[@]}"; then
	log "qsee-supplicant: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi

CC_BIN=gcc
STRIP_BIN=strip
if [ "$(dpkg --print-architecture)" != arm64 ]; then
	command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 ||
		die "on a non-arm64 host, qsee-supplicant is cross-built and needs aarch64-linux-gnu-gcc"
	CC_BIN=aarch64-linux-gnu-gcc
	STRIP_BIN=aarch64-linux-gnu-strip
fi

b="$WORK/qsee-supplicant-build"
rm -rf "$b"
mkdir -p "$b/src" "$b/root"
cp -a "$UD/packages/qsee-supplicant/." "$b/src/"

(
	cd "$b/src"
	make -j"$(nproc)" CC="$CC_BIN" qsee-supplicant qsee-app-loader
	"$STRIP_BIN" qsee-supplicant qsee-app-loader
) > "$OUT/logs/qsee-supplicant-build.log" 2>&1

install -Dm755 "$b/src/qsee-supplicant" "$b/root/usr/sbin/qsee-supplicant"
install -Dm755 "$b/src/qsee-app-loader" "$b/root/usr/sbin/qsee-app-loader"
install -Dm644 "$b/src/systemd/qsee-supplicant.service" "$b/root/usr/lib/systemd/system/qsee-supplicant.service"
install -Dm644 "$b/src/systemd/qsee-app-loader@.service" "$b/root/usr/lib/systemd/system/qsee-app-loader@.service"
install -Dm644 "$b/src/systemd/fprintd-goodix-qsee.conf" "$b/root/usr/lib/systemd/system/fprintd.service.d/goodix-qsee.conf"
install -Dm644 "$b/src/udev/60-goodix-qsee.rules" "$b/root/usr/lib/udev/rules.d/60-goodix-qsee.rules"
install -dm755 "$b/root/var/lib/goodix-fp/data/vendor_de/0/fpdata"

mkdir -p "$b/root/DEBIAN"
cat > "$b/root/DEBIAN/control" <<EOF
Package: $PKG
Version: $VER
Architecture: arm64
Maintainer: diting-ubuntu <dev@diting-ubuntu>
Depends: libc6
Section: utils
Priority: optional
Description: Qualcomm QSEECOM listener supplicant and TA loader for Xiaomi Diting
 Serves QSEECOM FS/GPFS listener requests and loads Goodix fingerprint TAs
 via /dev/teepriv0.
EOF

cat > "$b/root/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ -d /run/systemd/system ]; then
	systemctl daemon-reload >/dev/null 2>&1 || true
	systemctl enable qsee-supplicant.service >/dev/null 2>&1 || true
	systemctl restart qsee-supplicant.service >/dev/null 2>&1 || true
	udevadm control --reload-rules >/dev/null 2>&1 || true
	udevadm trigger --subsystem-match=misc --attr-match=name=goodix_fp >/dev/null 2>&1 || true
fi
EOF
chmod 755 "$b/root/DEBIAN/postinst"

mkdir -p "$OUT/debs"
rm -f "$OUT/debs/${PKG}_"*"_arm64.deb"
dpkg-deb --build --root-owner-group "$b/root" "$OUT/debs/${PKG}_${VER}_arm64.deb"
cache_put qsee-supplicant-diting "$key" "${files[@]}"
log "built $OUT/debs/${PKG}_${VER}_arm64.deb"
