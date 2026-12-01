#!/bin/bash
# Build Kamoso 26.08.3 (Qt6/KF6) with the patches in packages/kamoso/
# (rear shutter/auto flash, tap focus, Iris H.264 recording, camera/torch
# D-Bus coordination) as a local Debian package in the arm64 buildd chroot.
. "$(dirname "$0")/lib.sh"

KAMOSO_VERSION="26.08.3"
KAMOSO_URL="https://download.kde.org/stable/release-service/${KAMOSO_VERSION}/src/kamoso-${KAMOSO_VERSION}.tar.xz"
PKG_VER="${KAMOSO_VERSION}-1diting1"
PKG="$UD/packages/kamoso"

patches=("@$UD/scripts/build-kamoso.sh" "$KAMOSO_VERSION" "$(build_way)")
for p in "$PKG"/*.patch; do patches+=("@$p"); done
files=("debs/kamoso_${PKG_VER}_arm64.deb")
key="$(cache_key "${patches[@]}")"
if cache_ok kamoso "$key" "${files[@]}"; then
	log "kamoso: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

buildd_setup
inch apt-get update -qq > /dev/null
inch apt-get -y -q install --no-install-recommends \
	xz-utils patch cmake ninja-build pkg-config gettext \
	extra-cmake-modules qt6-base-dev qt6-declarative-dev \
	libkf6config-dev libkf6kio-dev libkf6i18n-dev libkf6notifications-dev libkf6purpose-dev \
	libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev dpkg-dev > /dev/null

log "fetching kamoso $KAMOSO_VERSION source"
sudo rm -rf "$CH/build" && sudo mkdir -p "$CH/build/patches"
for p in "$PKG"/*.patch; do
	sudo cp "$p" "$CH/build/patches/"
done
curl -fsSL "$KAMOSO_URL" | sudo tee "$CH/build/kamoso.tar.xz" > /dev/null
inch sh -ec "cd /build && tar -xf kamoso.tar.xz"

src="/build/kamoso-${KAMOSO_VERSION}"
log "applying $(ls "$PKG"/*.patch | wc -l) patch(es)"
inch sh -ec "cd $src && for p in /build/patches/*.patch; do echo \"applying \${p##*/}\"; patch -p1 < \"\$p\"; done && sed -i 's/1\.26\.3/1.26.2/g' CMakeLists.txt"

mkdir -p "$OUT/logs" "$OUT/debs"
log "building kamoso $KAMOSO_VERSION (log: $OUT/logs/kamoso-build.log)"
inch sh -ec "
	set -eu
	cd $src
	cmake -G Ninja -B build -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_BUILD_TYPE=Release -DBUILD_DOC=OFF
	cmake --build build -j '$(nproc)'
	rm -rf /build/pkg
	DESTDIR=/build/pkg cmake --install build
	mkdir -p /build/pkg/DEBIAN
	cat > /build/pkg/DEBIAN/control <<'CTRL'
Package: kamoso
Version: $PKG_VER
Architecture: arm64
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Section: video
Priority: optional
Depends: gstreamer1.0-pipewire, gstreamer1.0-plugins-good, gstreamer1.0-plugins-bad, gstreamer1.0-qt6, pipewire-bin, python3, python3-gi, qml6-module-org-kde-kirigami
Description: tool to take pictures and videos from your webcam (diting)
 Kamoso with rear shutter/automatic flash, tap-to-focus, Iris H.264
 hardware-encoded recording and torch D-Bus coordination.
CTRL
	dpkg-deb --root-owner-group --build /build/pkg /build/kamoso_${PKG_VER}_arm64.deb
" > "$OUT/logs/kamoso-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/kamoso-build.log"; die "kamoso build failed"; }

cp "$CH/build/kamoso_${PKG_VER}_arm64.deb" "$OUT/debs/"
log "wrote: kamoso_${PKG_VER}_arm64.deb"
cache_put kamoso "$key" "${files[@]}"
