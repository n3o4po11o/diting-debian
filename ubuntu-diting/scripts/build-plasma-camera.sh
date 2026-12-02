#!/bin/bash
# Build plasma-camera (packages/plasma-camera: Qt 6 / Kirigami / libcamera)
# as a deb for arm64, linked against output/debs/libcamera/ (0.7.1 diting).
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/lib-buildd.sh"

P="$UD/packages/plasma-camera"
name=plasma-camera

LC_DEBS=("$OUT"/debs/libcamera/libcamera0.7_*diting*_arm64.deb "$OUT"/debs/libcamera/libcamera-dev_*diting*_arm64.deb)
for f in "${LC_DEBS[@]}"; do
	[ -f "$f" ] || die "missing $f; run scripts/build-libcamera.sh first"
done

files=("debs/${name}_*_arm64.deb")
key="$(cache_key "@$P/CMakeLists.txt" "@$P/debian" "@$P/src" "@$UD/scripts/build-plasma-camera.sh" "$(basename "${LC_DEBS[1]}")" "$(build_way cross)")"
if cache_ok "$name" "$key" "${files[@]}"; then
	log "$name: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi

src="$WORK/$name-pkg"
rm -rf "$src" && mkdir -p "$src"
cp -a "$P/." "$src/"

buildd_setup cross
mkdir -p "$CH/tmp/lc-debs"
cp "${LC_DEBS[@]}" "$CH/tmp/lc-debs/"
inch sh -c 'dpkg -i /tmp/lc-debs/*.deb >/dev/null 2>&1 || true; apt-get -y -q -f install --no-install-recommends >/dev/null'
rm -rf "$CH/tmp/lc-debs"

if [ -n "$cross" ]; then
	inch apt-get -y -q install --no-install-recommends file > /dev/null
	buildd_build "$src" "$name"
	binary="$(inch find "/build/$name" -type f -name "$name" -executable | head -1 || true)"
	inch file "$binary" | grep -q "ELF 64-bit.*AARCH64\|ELF 64-bit.*aarch64" ||
		die "the binary is not an arm64 executable: $(inch file "$binary" | cut -c1-160)"
else
	buildd_build "$src" "$name"
fi
cache_put "$name" "$key" "${files[@]}"
