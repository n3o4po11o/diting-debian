#!/bin/bash
# Build the sensor clients as local Debian packages: libssc-diting (QMI
# client library for the Qualcomm sensor core on the SLPI) and the
# distribution's iio-sensor-proxy packaging (Debian 13: 3.7) on upstream
# 3.9 with SSC support, in the build chroot (lib-buildd.sh): on an arm64
# host natively, elsewhere cross-built; no rootfs is needed either way, so
# both come before any rootfs is (docs/BUILD_PIPELINE_OPTIMIZATION.md, 4.3).
# Needs sudo.
#
# libssc is built and installed in the chroot first: iio-sensor-proxy needs
# its library and headers. Of that only the deb leaves the chroot.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/lib-buildd.sh"
need git

need_ref libssc "$LIBSSC_URL" "$LIBSSC_COMMIT"
need_ref iio-sensor-proxy "$IIO_SENSOR_PROXY_URL" "$IIO_SENSOR_PROXY_COMMIT"

buildd_setup cross
buildd_src

# Built before from the same inputs, the packages still there: not built
# again (the fingerprint cache, lib.sh). One input follows the archive: the
# packaging iio-sensor-proxy takes from it, Debian 13's 3.7 at that time, so
# its version is part of the fingerprint - which is why this check comes
# after the chroot, whose package lists say it.
iio="$(LC_ALL=C inch apt-cache policy "iio-sensor-proxy:$TARGET" | sed -n 's/^  Candidate: //p')"
[ -n "$iio" ] || die "the archive has no iio-sensor-proxy for $TARGET in $CH"
files=('debs/libssc-diting_*_arm64.deb' 'debs/iio-sensor-proxy_*diting*_arm64.deb')
key="$(cache_key "@$UD/scripts/build-sensors.sh" "$LIBSSC_COMMIT" "$IIO_SENSOR_PROXY_COMMIT" "$iio" "$(build_way cross)")"
if cache_ok sensors "$key" "${files[@]}"; then
	log "sensors: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi

# the tools are for the host, the libraries for the target: libqmi and
# protobuf-c are what libssc builds with. What the archive's package builds
# with, its packaging builds 3.9 too.
libs="libqmi-glib-dev libprotobuf-c-dev"
[ -z "$cross" ] || libs="libqmi-glib-dev:$TARGET libprotobuf-c-dev:$TARGET"
# shellcheck disable=SC2086 # the libraries are words, one package each
inch apt-get -y -q install --no-install-recommends dpkg-dev devscripts meson ninja-build \
	pkgconf protobuf-c-compiler protobuf-compiler python3-protobuf python3-dev $libs > /dev/null
buildd_deps iio-sensor-proxy

log "preparing the build tree"
sudo rm -rf "$CH/build/libssc" "$CH/build/iio-sensor-proxy-3.9" && sudo mkdir -p "$CH/build/libssc" "$CH/build/iio-sensor-proxy-3.9"
git -C "$DITING_TOP/references/libssc" archive "$LIBSSC_COMMIT" | sudo tar -x -C "$CH/build/libssc"
git -C "$DITING_TOP/references/iio-sensor-proxy" archive "$IIO_SENSOR_PROXY_COMMIT" | sudo tar -x -C "$CH/build/iio-sensor-proxy-3.9"
meson="meson setup --prefix=/usr --libdir=lib/aarch64-linux-gnu --buildtype=release"
[ -z "$cross" ] || meson="$meson --cross-file $(cross_meson_file)"

# the compiler's and dpkg's output goes to the log, not to standard output
mkdir -p "$OUT/logs"

# libssc: runtime library package with shlibs, headers only in the chroot
LIBSSC_VERSION="0.4.4+git$(git -C "$DITING_TOP/references/libssc" show -s --format=%cd --date=format:%Y%m%d "$LIBSSC_COMMIT").$(git -C "$DITING_TOP/references/libssc" rev-parse --short=7 "$LIBSSC_COMMIT")-1"
log "building libssc $LIBSSC_COMMIT"
# shellcheck disable=SC2016 # the inner shell's variables are escaped
inch sh -ec "
	cd /build/libssc
	$meson build
	ninja -C build
	DESTDIR=/build/libssc-root meson install -C build
	cd /build/libssc-root
	so=\$(cd usr/lib/aarch64-linux-gnu && ls libssc.so.* | sort | head -1)
	soname=\$(objdump -p usr/lib/aarch64-linux-gnu/\$so | awk '/SONAME/ {print \$2}')
	mkdir -p /build/pkg/DEBIAN /build/pkg/usr/lib/aarch64-linux-gnu /build/pkg/usr/share/doc/libssc-diting
	cp -a usr/lib/aarch64-linux-gnu/libssc.so.* /build/pkg/usr/lib/aarch64-linux-gnu/
	[ ! -d usr/bin ] || cp -a usr/bin /build/pkg/usr/
	cp /build/libssc/LICENSE /build/pkg/usr/share/doc/libssc-diting/copyright
	echo '$LIBSSC_URL $LIBSSC_COMMIT' > /build/pkg/usr/share/doc/libssc-diting/SOURCE
	echo \"libssc \${soname#libssc.so.} libssc-diting (>= $LIBSSC_VERSION)\" > /build/pkg/DEBIAN/shlibs
	printf 'activate-noawait ldconfig\n' > /build/pkg/DEBIAN/triggers
	mkdir -p /build/shl/debian
	printf 'Source: libssc\\n\\nPackage: libssc-diting\\nArchitecture: arm64\\n' > /build/shl/debian/control
	deps=\$(cd /build/shl && dpkg-shlibdeps -O -xlibssc-diting /build/pkg/usr/lib/aarch64-linux-gnu/libssc.so.* /build/pkg/usr/bin/* | sed 's/^shlibs:Depends=//')
	[ -n \"\$deps\" ]
	cat > /build/pkg/DEBIAN/control <<C
Package: libssc-diting
Version: $LIBSSC_VERSION
Architecture: arm64
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: \$deps
Provides: libssc
Section: libs
Priority: optional
Homepage: $LIBSSC_URL
Description: Qualcomm Snapdragon Sensor Core client library (local build)
 libssc at commit ${LIBSSC_COMMIT:0:12}: talks QMI over QRTR to the sensor
 core on the SLPI (accelerometer, compass, light, proximity, ...). Used by
 iio-sensor-proxy on the Xiaomi diting.
C
	mkdir -p /build/debs
	dpkg-deb --root-owner-group -Zxz --build /build/pkg /build/debs/libssc-diting_${LIBSSC_VERSION}_arm64.deb
	dpkg -i /build/debs/libssc-diting_${LIBSSC_VERSION}_arm64.deb
	cp -a usr/include/. /usr/include/
	ln -sf \$soname /usr/lib/aarch64-linux-gnu/libssc.so
	cp -a usr/lib/aarch64-linux-gnu/pkgconfig/. /usr/lib/aarch64-linux-gnu/pkgconfig/
" > "$OUT/logs/sensors-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/sensors-build.log"; die "the libssc build failed (log: $OUT/logs/sensors-build.log)"; }

# iio-sensor-proxy: the packaging of the archive (3.7) on upstream 3.9, with SSC support
log "building iio-sensor-proxy 3.9 with SSC support"
# shellcheck disable=SC2016 # expanded inside the chroot
inch sh -ec '
	cd /build
	apt-get source --download-only iio-sensor-proxy
	mkdir packaged && tar -xf iio-sensor-proxy_*.debian.tar.* -C packaged
	cp -a packaged/debian iio-sensor-proxy-3.9/
	cd iio-sensor-proxy-3.9
	# patches of the packaged 3.7 (the version in the archive) that 3.9 does not need
	if [ -s debian/patches/series ]; then
		for p in $(cat debian/patches/series); do
			patch -p1 -N --dry-run -s < debian/patches/$p >/dev/null 2>&1 || {
				echo "dropping debian/patches/$p"; sed -i "\|^$p\$|d" debian/patches/series; }
		done
	fi
	grep -q "ssc-support" debian/rules || printf "\noverride_dh_auto_configure:\n\tdh_auto_configure -- -Dssc-support=enabled\n" >> debian/rules
	sed -i "s/^Build-Depends:/Build-Depends: libssc-diting,/" debian/control
	DEBFULLNAME="ubuntu-diting local build" DEBEMAIL="ubuntu-diting@localhost" \
		dch -v 3.9-0diting1 -D '"$DISTRO_SUITE"' "Upstream 3.9 with Qualcomm SSC (libssc) support."
	'"$BP"' -d
' >> "$OUT/logs/sensors-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/sensors-build.log"; die "the iio-sensor-proxy build failed (log: $OUT/logs/sensors-build.log)"; }
mkdir -p "$OUT/debs"
rm -f "$OUT"/debs/libssc-diting_*.deb "$OUT"/debs/iio-sensor-proxy_*diting*.deb
cp "$CH"/build/debs/libssc-diting_*_arm64.deb "$CH"/build/iio-sensor-proxy_*diting1_arm64.deb "$OUT/debs/"
log "wrote $OUT/debs/libssc-diting_${LIBSSC_VERSION}_arm64.deb and iio-sensor-proxy_3.9-0diting1_arm64.deb ($((SECONDS / 60))m $((SECONDS % 60))s)"
cache_put sensors "$key" "${files[@]}"
