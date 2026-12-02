#!/bin/bash
# Build ksystemstats_plugin_gpu from Debian 13's ksystemstats with Adreno
# sysfs/devfreq support (packages/ksystemstats-adreno-gpu/), installed into a
# private Qt6 plugin directory and loaded via a systemd user drop-in so the
# official ksystemstats package stays untouched.
. "$(dirname "$0")/lib.sh"

KSYSTEMSTATS_VERSION="${KSYSTEMSTATS_VERSION:-6.3.4-1}"
PKG="ksystemstats-adreno-gpu"
PKG_VER="${KSYSTEMSTATS_VERSION}+diting2"
PKG_DIR="$UD/packages/ksystemstats-adreno-gpu"

inputs=(
	"@$UD/scripts/build-ksystemstats-gpu.sh"
	"@$PKG_DIR/0001-adreno-platform-gpu.patch"
	"@$PKG_DIR/AdrenoSysfs.h"
	"@$PKG_DIR/LinuxAdrenoGpu.h"
	"@$PKG_DIR/LinuxAdrenoGpu.cpp"
	"@$PKG_DIR/50-diting-gpu.conf"
	"@$PKG_DIR/pages/overview.page"
	"@$PKG_DIR/pages/history.page"
	"$KSYSTEMSTATS_VERSION"
	"$(build_way)"
)
files=("debs/${PKG}_${PKG_VER}_arm64.deb")
key="$(cache_key "${inputs[@]}")"
if cache_ok "$PKG" "$key" "${files[@]}"; then
	log "$PKG: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

buildd_setup
buildd_src
inch apt-get update -qq > /dev/null
inch apt-get -y -q install --no-install-recommends \
	cmake ninja-build pkgconf gettext patch extra-cmake-modules \
	qt6-base-dev libkf6coreaddons-dev libkf6crash-dev libkf6i18n-dev \
	libkf6kio-dev libkf6networkmanagerqt-dev libkf6solid-dev \
	libksysguard-dev libnl-3-dev libnl-route-3-dev libsensors-dev \
	libudev-dev dpkg-dev > /dev/null

log "fetching ksystemstats $KSYSTEMSTATS_VERSION source"
sudo rm -rf "$CH/build/ks-gpu" && sudo mkdir -p "$CH/build/ks-gpu/pkg-files"
sudo cp \
	"$PKG_DIR/0001-adreno-platform-gpu.patch" \
	"$PKG_DIR/AdrenoSysfs.h" \
	"$PKG_DIR/LinuxAdrenoGpu.h" \
	"$PKG_DIR/LinuxAdrenoGpu.cpp" \
	"$PKG_DIR/50-diting-gpu.conf" \
	"$PKG_DIR/pages/overview.page" \
	"$PKG_DIR/pages/history.page" \
	"$CH/build/ks-gpu/pkg-files/"

mkdir -p "$OUT/logs" "$OUT/debs"
log_file="$OUT/logs/ksystemstats-gpu-build.log"
: > "$log_file"

inch sh -ec "
	set -eu
	cd /build/ks-gpu
	apt-get source -q --download-only --only-source 'ksystemstats=$KSYSTEMSTATS_VERSION'
	dpkg-source -x -q ksystemstats_*.dsc src > /dev/null
	cd src
	cp /build/ks-gpu/pkg-files/AdrenoSysfs.h \
		/build/ks-gpu/pkg-files/LinuxAdrenoGpu.h \
		/build/ks-gpu/pkg-files/LinuxAdrenoGpu.cpp \
		plugins/gpu/
	patch -p1 < /build/ks-gpu/pkg-files/0001-adreno-platform-gpu.patch
	cmake -G Ninja -B build -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
	cmake --build build --target ksystemstats_plugin_gpu -j '$(nproc)'
	plugin=\$(find build -name ksystemstats_plugin_gpu.so -type f | head -1)
	[ -n \"\$plugin\" ] || { echo 'ksystemstats_plugin_gpu.so not found' >&2; exit 1; }
	strip --strip-unneeded \"\$plugin\"
	rm -rf /build/ks-gpu/pkg
	install -Dm755 \"\$plugin\" /build/ks-gpu/pkg/usr/lib/aarch64-linux-gnu/diting/qt6/plugins/ksystemstats/ksystemstats_plugin_gpu.so
	install -Dm644 /build/ks-gpu/pkg-files/50-diting-gpu.conf /build/ks-gpu/pkg/usr/lib/systemd/user/plasma-ksystemstats.service.d/50-diting-gpu.conf
	install -Dm644 /build/ks-gpu/pkg-files/overview.page /build/ks-gpu/pkg/usr/local/share/plasma-systemmonitor/overview.page
	install -Dm644 /build/ks-gpu/pkg-files/history.page /build/ks-gpu/pkg/usr/local/share/plasma-systemmonitor/history.page
	mkdir -p /build/ks-gpu/shlib/debian
	printf 'Source: ksystemstats-adreno-gpu\n\nPackage: ksystemstats-adreno-gpu\nArchitecture: arm64\n' > /build/ks-gpu/shlib/debian/control
	shlibs=\$(cd /build/ks-gpu/shlib && dpkg-shlibdeps -O -e/build/ks-gpu/pkg/usr/lib/aarch64-linux-gnu/diting/qt6/plugins/ksystemstats/ksystemstats_plugin_gpu.so | sed 's/^shlibs:Depends=//')
	mkdir -p /build/ks-gpu/pkg/DEBIAN
	cat > /build/ks-gpu/pkg/DEBIAN/control <<CTRL
Package: $PKG
Version: $PKG_VER
Architecture: arm64
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Section: kde
Priority: optional
Depends: ksystemstats (>= ${KSYSTEMSTATS_VERSION%%-*}), \$shlibs
Description: KSystemStats Adreno GPU plugin for Xiaomi Diting
 Builds ksystemstats_plugin_gpu with Adreno sysfs/devfreq discovery and
 installs it into a private Qt6 plugin directory loaded via a systemd user
 drop-in, leaving the distribution ksystemstats package untouched.
CTRL
	dpkg-deb --root-owner-group --build /build/ks-gpu/pkg /build/ks-gpu/${PKG}_${PKG_VER}_arm64.deb
" >> "$log_file" 2>&1 ||
	{ tail -30 "$log_file"; die "$PKG build failed (log: $log_file)"; }

cp "$CH/build/ks-gpu/${PKG}_${PKG_VER}_arm64.deb" "$OUT/debs/"
log "wrote: ${PKG}_${PKG_VER}_arm64.deb"
cache_put "$PKG" "$key" "${files[@]}"
