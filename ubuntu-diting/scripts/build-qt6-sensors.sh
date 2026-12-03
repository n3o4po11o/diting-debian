#!/bin/bash
# Rebuild Debian's qt6-sensors with the patches in packages/qt6-sensors/
# (guard iio-sensor-proxy D-Bus callbacks against inactive/destroyed sensors)
# in the arm64 buildd chroot (lib-buildd.sh).
. "$(dirname "$0")/lib.sh"

QT6_SENSORS_VERSION="${QT6_SENSORS_VERSION:-6.8.2-3}"
LOCAL_SUFFIX="diting1"
PKG="$UD/packages/qt6-sensors"

patches=("@$UD/scripts/build-qt6-sensors.sh" "$QT6_SENSORS_VERSION" "$(build_way)")
for p in "$PKG"/*.patch; do patches+=("@$p"); done
files=('debs/libqt6sensors6_*_*.deb' 'debs/qml6-module-qtsensors_*_*.deb' 'debs/qt6-sensors-dev_*_*.deb')
key="$(cache_key "${patches[@]}")"
if cache_ok qt6-sensors "$key" "${files[@]}"; then
	log "qt6-sensors: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

buildd_setup
sudo sed -i 's/^Types: deb$/Types: deb deb-src/' "$CH/etc/apt/sources.list.d/debian.sources"
inch apt-get update -qq
inch apt-get -y -q install --no-install-recommends dpkg-dev devscripts quilt > /dev/null

log "fetching qt6-sensors $QT6_SENSORS_VERSION source"
sudo rm -rf "$CH/build" && sudo mkdir -p "$CH/build"
inch sh -ec "cd /build && apt-get source -q --only-source qt6-sensors=$QT6_SENSORS_VERSION" > /dev/null
src=$(find "$CH/build" -maxdepth 1 -mindepth 1 -type d -print -quit)
[ -n "$src" ] || die "qt6-sensors source directory not found in $CH/build"
src="/build/$(basename "$src")"

log "adding $(ls "$PKG"/*.patch | wc -l) patch(es)"
sudo mkdir -p "$CH$src/debian/patches"
for p in "$PKG"/*.patch; do
	sudo cp "$p" "$CH$src/debian/patches/"
	basename "$p" | sudo tee -a "$CH$src/debian/patches/series" > /dev/null
done
inch sh -ec "cd $src && QUILT_PATCHES=debian/patches quilt push -a -q > /dev/null && quilt pop -a -q > /dev/null"
inch sh -ec "cd $src && DEBFULLNAME='ubuntu-diting local build' DEBEMAIL=ubuntu-diting@localhost \
	dch -v ${QT6_SENSORS_VERSION}${LOCAL_SUFFIX} -D $DISTRO_SUITE --force-distribution \
	'Local Diting build: guard iio-sensor-proxy D-Bus callbacks.'"

log "installing build dependencies"
inch sh -ec "cd $src && apt-get -y -q build-dep --no-install-recommends ." > /dev/null
mkdir -p "$OUT/logs" "$OUT/debs"
log "building (log: $OUT/logs/qt6-sensors-build.log)"
inch sh -ec "cd $src && DEB_BUILD_OPTIONS='nocheck noddebs parallel=$(nproc)' dpkg-buildpackage -B -us -uc" \
	> "$OUT/logs/qt6-sensors-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/qt6-sensors-build.log"; die "dpkg-buildpackage failed"; }
cp "$CH"/build/*.deb "$OUT/debs/"
log "wrote: $(cd "$CH/build" && ls ./*.deb | tr '\n' ' ')"
cache_put qt6-sensors "$key" "${files[@]}"
