#!/bin/bash
# Build diting-firmware-setup (first-boot firmware extraction, see
# packages/diting-firmware-setup) in the build chroot (lib-buildd.sh): on an
# arm64 host natively, elsewhere cross-built. Needs sudo.
#
# Built before from the same inputs, the packages still there: not built
# again (the fingerprint cache, lib.sh).
. "$(dirname "$0")/lib.sh"
need git

P="$UD/packages/diting-firmware-setup"
T="$DITING_TOP/tools"
files=('debs/diting-firmware-setup*_arm64.deb')

key="$(cache_key "@$P" "@$UD/packages/audio-topology" "@$UD/scripts/build-firmware-setup.sh" \
	"@$T/firmware/diting-build-firmware" "@$T/lpmeta.py" "@$T/mdt-squash.py" "@$T/ath11k-board2.py" \
	"@$T/camera/chromatix-to-camregs.py" "@$T/camera/chromatix_regs.py" \
	"@$T/acdb/build-voice-tplg.sh" "@$T/acdb/voice-tplg.py" "@$T/acdb/acdb-query.c" "@$T/acdb/logstub.c" \
	"$AUDIOREACH_TOPOLOGY_COMMIT" "$AUDIOREACH_GRAPHSERVICES_COMMIT" "$(build_way cross)")"
if cache_ok diting-firmware-setup "$key" "${files[@]}"; then
	log "diting-firmware-setup: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

R="$DITING_TOP/references"
need_ref audioreach-topology "$AUDIOREACH_TOPOLOGY_URL" "$AUDIOREACH_TOPOLOGY_COMMIT"
need_ref ar-audioreach-graphservices "$AUDIOREACH_GRAPHSERVICES_URL" "$AUDIOREACH_GRAPHSERVICES_COMMIT"

src="$WORK/diting-firmware-setup-pkg"
rm -rf "$src" && mkdir -p "$src/tools/camera" "$src/tools/acdb" "$src/audioreach-topology" "$src/graphservices"
cp -a "$P/debian" "$P/diting-firmware-setup" "$src/"
cp "$T/firmware/diting-build-firmware" "$T/lpmeta.py" "$T/mdt-squash.py" "$T/ath11k-board2.py" "$src/tools/"
cp "$T/camera/chromatix-to-camregs.py" "$T/camera/chromatix_regs.py" "$src/tools/camera/"
cp "$T/acdb/build-voice-tplg.sh" "$T/acdb/voice-tplg.py" "$T/acdb/acdb-query.c" "$T/acdb/logstub.c" "$src/tools/acdb/"
git -C "$R/audioreach-topology" archive HEAD | tar -x -C "$src/audioreach-topology"
git -C "$R/ar-audioreach-graphservices" archive HEAD acdb ar_osal LICENSE | tar -x -C "$src/graphservices"
cp -a "$UD/packages/audio-topology" "$src/audio-topology"

buildd_setup cross
buildd_build "$src" diting-firmware-setup gcc
cache_put diting-firmware-setup "$key" "${files[@]}"
