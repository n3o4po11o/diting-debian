#!/bin/bash
# Rebuild the distribution's libcamera with the patches in packages/libcamera/
# (sensor support for the diting cameras) as local Debian packages, in the
# arm64 buildd chroot (lib-buildd.sh), as build-modemmanager.sh: the source
# comes from the Debian archive with apt-get source, and no rootfs is needed
# (docs/BUILD_PIPELINE_OPTIMIZATION.md, 4.3). The source is the one of
# trixie-backports, 0.7.1: trixie itself has 0.4.0, which the patches are not
# carried on. The IPA modules are signed at build time, so all libcamera
# binary packages of one build belong together. Needs sudo.
#
# On the CIX build host this C++ build crashed gcc three times in a row
# (internal compiler errors, 2026-10-13) even with THP disabled; the same
# source/patches built cleanly natively on the phone (dpkg-source -x,
# mk-build-deps, dpkg-buildpackage -b, ~10 min), see docs/BUILD.md.
#
# LIBCAMERA_JOBS compilers in parallel: every core by default (JOBS, lib.sh;
# the owner wants them all used, 2026-11-28); FFMPEG_JOBS is the same for
# `make ffmpeg`.
#
# Built before from the same inputs, the packages still there: not built
# again (the fingerprint cache, lib.sh) - worth its while here: 44 minutes
# under qemu-user on the build server.
. "$(dirname "$0")/lib.sh"

# The source the patches are carried on. Raise LIBCAMERA_DITING_REV with
# every patch added: the version is what tells the builds apart on a phone.
LIBCAMERA_VERSION="${LIBCAMERA_VERSION:-0.7.1-1~bpo13+1}"
PKG="$UD/packages/libcamera"
files=('debs/libcamera/*diting*_*.deb')

key="$(cache_key "@$PKG" "@$UD/scripts/build-libcamera.sh" "$LIBCAMERA_VERSION" \
	"diting${LIBCAMERA_DITING_REV:-2}" "$(build_way)")"
if cache_ok libcamera "$key" "${files[@]}"; then
	log "libcamera: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

mkdir -p "$OUT/logs"
log="$OUT/logs/libcamera-build.log"
: > "$log"

# run LABEL WHAT COMMAND...: a step in the chroot. Its output goes to the log
# with the seconds since the script started (lib.sh, stamp), LABEL with its
# seconds is said when it ends, and WHAT says what went wrong when it fails.
run() {
	local label="$1" what="$2" t=$SECONDS
	shift 2
	inch "$@" 2>&1 | stamp >> "$log" ||
		{ tail -30 "$log"; die "$what (log: $log)"; }
	timing+=("$label $((SECONDS - t))s")
}
timing=()

buildd_setup
buildd_src
run tools "dpkg-dev, devscripts and quilt cannot be installed" \
	sh -ec "apt-get -y -q install --no-install-recommends dpkg-dev devscripts quilt"

sudo rm -rf "$CH/build" && sudo mkdir -p "$CH/build"
run source "libcamera $LIBCAMERA_VERSION: the source cannot be fetched" \
	sh -ec "cd /build && apt-get source -q --only-source libcamera=$LIBCAMERA_VERSION"
src=$(cd "$CH/build" && ls -d libcamera-*/)
src="/build/${src%/}"

# the diting patches after the archive's own, applied for the build: a
# quilt source, and dpkg-buildpackage leaves applied patches as they are
log "applying $(find "$PKG" -maxdepth 1 -name '*.patch' | wc -l) patch(es) after the archive's"
sudo mkdir -p "$CH$src/debian/patches"
for p in "$PKG"/*.patch; do
	sudo cp "$p" "$CH$src/debian/patches/"
	basename "$p" | sudo tee -a "$CH$src/debian/patches/series" > /dev/null
done
# shellcheck disable=SC2016 # $src is expanded here; dch's text is the inner shell's
run patches "a patch does not apply to libcamera $LIBCAMERA_VERSION" sh -ec "cd $src &&
	QUILT_PATCHES=debian/patches quilt push -a -q &&
	DEBFULLNAME='ubuntu-diting local build' DEBEMAIL=ubuntu-diting@localhost \
	dch -v \"\$(dpkg-parsechangelog -S Version)diting${LIBCAMERA_DITING_REV:-2}\" -D $DISTRO_SUITE --force-distribution \
	'Diting camera support: S5K4H7 and S5KHP1 sensor helpers, software ISP focus control and contrast autofocus.' &&
	dpkg-parsechangelog -S Version"
log "version $(tail -1 "$log" | sed -E 's/^ *\[ *[0-9]+s\] //')"

log "installing build dependencies"
run build-deps "the build dependencies of libcamera cannot be installed" \
	sh -ec "cd $src && apt-get -y -q build-dep --no-install-recommends ."

log "building (log: $log), ${LIBCAMERA_JOBS:-$JOBS} in parallel"
run build "dpkg-buildpackage failed" \
	sh -ec "cd $src && DEB_BUILD_OPTIONS='nocheck parallel=${LIBCAMERA_JOBS:-$JOBS}' $BP"
mkdir -p "$OUT/debs/libcamera"
rm -f "$OUT"/debs/libcamera/*.deb
cp "$CH"/build/*diting*_*.deb "$OUT/debs/libcamera/"
log "wrote $(find "$OUT/debs/libcamera" -name '*.deb' | wc -l) packages to $OUT/debs/libcamera in $((SECONDS / 60))m $((SECONDS % 60))s (${timing[*]})"
cache_put libcamera "$key" "${files[@]}"
