#!/bin/bash
# Rebuild the distribution's ModemManager with the patches in
# packages/modemmanager/ (upstream fixes not yet in the archive version) as a
# local Debian package, in the arm64 buildd chroot (lib-buildd.sh). The source
# comes from the Debian archive with apt-get source, verified against the
# signed Sources index. Needs sudo.
#
#   0001: netlink use-after-free (upstream 9317cbc4); ModemManager crashed
#         with SIGSEGV when it re-created the data link after a resume.
#   0002: the modem stays across suspend (the quick hooks as the default).
#   0003: SIM slots: the first active slot with a SIM is the primary one.
# The patches were written on Ubuntu's 1.25.95; all three apply to Debian's
# 1.24.0 unchanged (2026-11-28, fuzz 0).
# Raise LOCAL_SUFFIX for every patch added: the version is what tells the
# builds apart on a phone.
. "$(dirname "$0")/lib.sh"

MM_VERSION="${MODEMMANAGER_VERSION:-1.24.0-1+deb13u1}"
LOCAL_SUFFIX="diting3"
PKG="$UD/packages/modemmanager"

# Built before from the same inputs, the packages still there: not built
# again (the fingerprint cache, lib.sh). The patches are the inputs, not the
# README and the two old source archives beside them.
patches=("@$UD/scripts/build-modemmanager.sh" "$MM_VERSION" "$(build_way)")
for p in "$PKG"/*.patch; do patches+=("@$p"); done
files=('debs/modemmanager_*_*.deb' 'debs/modemmanager-dev_*_*.deb' 'debs/modemmanager-doc_*_*.deb'
	'debs/gir1.2-modemmanager-1.0_*_*.deb' 'debs/libmm-glib0_*_*.deb' 'debs/libmm-glib-dev_*_*.deb'
	'debs/libmm-glib-doc_*_*.deb')
key="$(cache_key "${patches[@]}")"
if cache_ok modemmanager "$key" "${files[@]}"; then
	log "modemmanager: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

buildd_setup
# source packages for apt-get source
sudo sed -i 's/^Types: deb$/Types: deb deb-src/' "$CH/etc/apt/sources.list.d/debian.sources"
inch apt-get update -qq
inch apt-get -y -q install --no-install-recommends dpkg-dev devscripts quilt > /dev/null

log "fetching modemmanager $MM_VERSION source"
sudo rm -rf "$CH/build" && sudo mkdir -p "$CH/build"
inch sh -ec "cd /build && apt-get source -q --only-source modemmanager=$MM_VERSION" > /dev/null
src=$(cd "$CH/build" && ls -d modemmanager-*/)
src="/build/${src%/}"

log "adding $(ls "$PKG"/*.patch | wc -l) patch(es)"
sudo mkdir -p "$CH$src/debian/patches"
for p in "$PKG"/*.patch; do
	sudo cp "$p" "$CH$src/debian/patches/"
	basename "$p" | sudo tee -a "$CH$src/debian/patches/series" > /dev/null
done
inch sh -ec "cd $src && QUILT_PATCHES=debian/patches quilt push -a -q > /dev/null && quilt pop -a -q > /dev/null"
inch sh -ec "cd $src && DEBFULLNAME='ubuntu-diting local build' DEBEMAIL=ubuntu-diting@localhost \
	dch -v ${MM_VERSION}${LOCAL_SUFFIX} -D $DISTRO_SUITE --force-distribution \
	'Local Diting build: the patches in packages/modemmanager (see its README).'"

log "installing build dependencies"
inch sh -ec "cd $src && apt-get -y -q build-dep --no-install-recommends ." > /dev/null
mkdir -p "$OUT/logs" "$OUT/debs"
log "building (log: $OUT/logs/modemmanager-build.log)"
inch sh -ec "cd $src && DEB_BUILD_OPTIONS='nocheck noddebs parallel=$(nproc)' dpkg-buildpackage -b -us -uc" \
	> "$OUT/logs/modemmanager-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/modemmanager-build.log"; die "dpkg-buildpackage failed"; }
cp "$CH"/build/*.deb "$OUT/debs/"
log "wrote: $(cd "$CH/build" && ls ./*.deb | tr '\n' ' ')"
cache_put modemmanager "$key" "${files[@]}"
