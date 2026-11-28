#!/bin/bash
# Build mobile-config-firefox (postmarketOS' Firefox configuration: a mobile
# UI for Firefox from packages.mozilla.org; Debian has one for its own
# firefox-esr, firefox-esr-mobile-config) from the pinned upstream commit, in
# the build chroot (lib-buildd.sh): on an arm64 host natively, elsewhere
# cross-built. Architecture: all, so nothing of it differs between the two.
#
# Built before from the same inputs, the package still there: not built
# again (the fingerprint cache, lib.sh).
. "$(dirname "$0")/lib.sh"
need git

PKG="$UD/packages/mobile-config-firefox"
files=('debs/mobile-config-firefox_*_all.deb')

key="$(cache_key "@$PKG/debian" "@$UD/scripts/build-mobile-config-firefox.sh" "$MOBILE_CONFIG_FIREFOX_COMMIT" "$(build_way cross)")"
if cache_ok mobile-config-firefox "$key" "${files[@]}"; then
	log "mobile-config-firefox: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

UPSTREAM="$DITING_TOP/references/mobile-config-firefox"
have_ref mobile-config-firefox "$MOBILE_CONFIG_FIREFOX_URL" "$MOBILE_CONFIG_FIREFOX_COMMIT"
src="$WORK/mobile-config-firefox-pkg"
rm -rf "$src" && mkdir -p "$src"
git -C "$UPSTREAM" archive "$MOBILE_CONFIG_FIREFOX_COMMIT" | tar -x -C "$src"
cp -a "$PKG/debian" "$src/debian"

buildd_setup cross
buildd_build "$src" mobile-config-firefox
cache_put mobile-config-firefox "$key" "${files[@]}"
