#!/bin/bash
# Build diting-daemons (native C replacements for powerkey + session/system
# monitoring daemons) as an arm64 Debian package in the cross/native buildd chroot.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/lib-buildd.sh"

DAEMONS_VERSION="0.1-1"
buildd_setup cross
buildd_src

files=("debs/diting-daemons_${DAEMONS_VERSION}_arm64.deb")
key="$(cache_key "@$UD/scripts/build-diting-daemons.sh" "@$UD/packages/diting-powerkey/src" "@$UD/packages/diting-daemons/src" "$(build_way cross)")"
if cache_ok diting-daemons "$key" "${files[@]}"; then
	log "diting-daemons: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi

libs="libsystemd-dev libwayland-dev libudev-dev"
[ -z "$cross" ] || libs="libsystemd-dev:$TARGET libwayland-dev:$TARGET libudev-dev:$TARGET"
# shellcheck disable=SC2086
inch apt-get -y -q install --no-install-recommends gcc make $libs > /dev/null

log "preparing diting-daemons build tree"
sudo rm -rf "$CH/build/diting-powerkey" "$CH/build/diting-daemons" "$CH/build/daemons-pkg"
sudo mkdir -p "$CH/build/diting-powerkey" "$CH/build/diting-daemons"
sudo cp -a "$UD/packages/diting-powerkey/src/." "$CH/build/diting-powerkey/"
sudo cp -a "$UD/packages/diting-daemons/src/." "$CH/build/diting-daemons/"

cc=gcc
strip=strip
[ -z "$cross" ] || { cc="$TRIPLET-gcc"; strip="$TRIPLET-strip"; }

log "building diting-daemons $DAEMONS_VERSION"
: > "$OUT/logs/diting-daemons-build.log"
# shellcheck disable=SC2016
inch sh -ec "
	make -C /build/diting-powerkey CC=$cc clean all
	make -C /build/diting-daemons CC=$cc clean all
	mkdir -p /build/daemons-pkg/DEBIAN \
		/build/daemons-pkg/usr/bin \
		/build/daemons-pkg/usr/lib/diting \
		/build/daemons-pkg/usr/libexec/diting \
		/build/daemons-pkg/usr/share/doc/diting-daemons \
		/build/shl/debian
	install -m 755 /build/diting-powerkey/diting-dpms /build/daemons-pkg/usr/bin/diting-dpms
	install -m 755 /build/diting-powerkey/diting-lockscreen-powerkey /build/daemons-pkg/usr/lib/diting/diting-lockscreen-powerkey
	install -m 755 /build/diting-daemons/liuqin-flashlight-service /build/daemons-pkg/usr/libexec/liuqin-flashlight-service
	install -m 755 /build/diting-daemons/diting-fod-overlay /build/daemons-pkg/usr/libexec/diting/diting-fod-overlay
	install -m 755 /build/diting-daemons/diting-callaudio /build/daemons-pkg/usr/libexec/diting/diting-callaudio
	install -m 755 /build/diting-daemons/diting-voice-call /build/daemons-pkg/usr/libexec/diting/diting-voice-call
	install -m 755 /build/diting-daemons/diting-imshelper /build/daemons-pkg/usr/libexec/diting/diting-imshelper
	install -m 755 /build/diting-daemons/diting-input-method /build/daemons-pkg/usr/lib/diting/diting-input-method
	install -m 755 /build/diting-daemons/diting-wifi-band-steer /build/daemons-pkg/usr/libexec/diting/diting-wifi-band-steer
	$strip /build/daemons-pkg/usr/bin/diting-dpms \
		/build/daemons-pkg/usr/lib/diting/* \
		/build/daemons-pkg/usr/libexec/liuqin-flashlight-service \
		/build/daemons-pkg/usr/libexec/diting/*
	echo '$UD/packages/diting-daemons' > /build/daemons-pkg/usr/share/doc/diting-daemons/SOURCE
	printf 'Source: diting-daemons\n\nPackage: diting-daemons\nArchitecture: arm64\n' > /build/shl/debian/control
	deps=\$(cd /build/shl && dpkg-shlibdeps -O \
		/build/daemons-pkg/usr/bin/diting-dpms \
		/build/daemons-pkg/usr/lib/diting/diting-lockscreen-powerkey \
		/build/daemons-pkg/usr/lib/diting/diting-input-method \
		/build/daemons-pkg/usr/libexec/liuqin-flashlight-service \
		/build/daemons-pkg/usr/libexec/diting/diting-fod-overlay \
		/build/daemons-pkg/usr/libexec/diting/diting-callaudio \
		/build/daemons-pkg/usr/libexec/diting/diting-voice-call \
		/build/daemons-pkg/usr/libexec/diting/diting-imshelper \
		/build/daemons-pkg/usr/libexec/diting/diting-wifi-band-steer | sed 's/^shlibs:Depends=//')
	[ -n \"\$deps\" ]
	cat > /build/daemons-pkg/DEBIAN/control <<C
Package: diting-daemons
Architecture: arm64
Version: $DAEMONS_VERSION
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: \$deps
Replaces: device-xiaomi-diting (<< 0.7.49)
Breaks: device-xiaomi-diting (<< 0.7.49)
Section: utils
Priority: optional
Description: Native C system and session daemons for Xiaomi diting
 Replaces the Python and shell daemons (powerkey, fod-overlay watcher,
 flashlight, callaudio, voice-call, imshelper, input-method, wifi-band-steer)
 with low-RSS native C implementations.
C
	mkdir -p /build/debs
	dpkg-deb --root-owner-group -Zxz --build /build/daemons-pkg /build/debs/diting-daemons_${DAEMONS_VERSION}_arm64.deb
" >> "$OUT/logs/diting-daemons-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/diting-daemons-build.log"; die "diting-daemons build failed (log: $OUT/logs/diting-daemons-build.log)"; }

mkdir -p "$OUT/debs"
rm -f "$OUT"/debs/diting-daemons_*_arm64.deb
sudo cp "$CH/build/debs/diting-daemons_${DAEMONS_VERSION}_arm64.deb" "$OUT/debs/"
log "wrote $OUT/debs/diting-daemons_${DAEMONS_VERSION}_arm64.deb"
