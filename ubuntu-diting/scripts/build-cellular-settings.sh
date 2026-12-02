#!/bin/bash
# Build cellular-settings (packages/cellular-settings: C++ / Qt 6 / Kirigami)
# as a deb for arm64. Where this runs decides how; the dependencies are
# config/packages-cellular-settings.list in every case.
# The .deb lands in output/debs/, the build log in output/logs/.
. "$(dirname "$0")/lib.sh"

P="$UD/packages/cellular-settings"
name=cellular-settings

deps=()
while read -r p; do
	[ -n "$p" ] && deps+=("$p")
done < <(sed 's/#.*//' "$UD/config/packages-$name.list" | tr -s ' \t' '\n')
[ ${#deps[@]} -gt 0 ] || die "empty config/packages-$name.list"

in_image() { [ -e /etc/cellular-settings-builder ]; }

have_docker() {
	# shellcheck disable=SC2086
	${DOCKER:-docker} info >/dev/null 2>&1
}

if in_image; then
	need dpkg-buildpackage cmake
	src="$WORK/$name-pkg"
	mkdir -p "$WORK" "$OUT/debs" "$OUT/logs"
	log "building $name in the container"
	rm -f "$WORK/$name"_*.deb
	rm -rf "$src" && mkdir -p "$src"
	cp -a "$P/." "$src/"
	(cd "$src" && dpkg-buildpackage -b -us -uc) \
		> "$OUT/logs/$name-build.log" 2>&1 ||
		{ tail -30 "$OUT/logs/$name-build.log"; die "dpkg-buildpackage failed (log: $OUT/logs/$name-build.log)"; }
	deb="$(ls -t "$WORK/$name"_*.deb 2>/dev/null | head -1 || true)"
	[ -n "$deb" ] || die "dpkg-buildpackage wrote no .deb beside $src"
	need file
	bin="$(find "$src" -type f -name "$name" -executable | head -1 || true)"
	[ -n "$bin" ] && file "$bin" | grep -q "ELF 64-bit.*AARCH64\|ELF 64-bit.*aarch64" ||
		die "the binary is not an arm64 executable: $(file "$bin")"
	cp "$deb" "$OUT/debs/"
	log "wrote $OUT/debs/$(basename "$deb")"
elif have_docker; then
	"$UD/ci/cellular-settings.sh" build
	"$UD/ci/cellular-settings.sh" up
	exec "$UD/ci/cellular-settings.sh" once make "$name"
else
	files=("debs/${name}_*_arm64.deb")
	key="$(cache_key "@$P/CMakeLists.txt" "@$P/debian" "@$P/po" "@$P/data" "@$P/src" \
		"@$UD/scripts/build-cellular-settings.sh" "@$UD/config/packages-$name.list" "$(build_way cross)")"
	if cache_ok "$name" "$key" "${files[@]}"; then
		log "$name: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
		exit 0
	fi
	. "$(dirname "$0")/lib-buildd.sh"
	src="$WORK/$name-pkg"
	rm -rf "$src" && mkdir -p "$src"
	cp -a "$P/." "$src/"
	buildd_setup cross
	if [ -n "$cross" ]; then
		inch apt-get -y -q install --no-install-recommends file > /dev/null
		buildd_build "$src" "$name"
		binary="$(inch find "/build/$name" -type f -name "$name" -executable | head -1 || true)"
		inch file "$binary" | grep -q "ELF 64-bit.*AARCH64\|ELF 64-bit.*aarch64" ||
			die "the binary is not an arm64 executable: $(inch file "$binary" | cut -c1-160)"
	else
		buildd_build "$src" "$name" "${deps[@]}"
	fi
	cache_put "$name" "$key" "${files[@]}"
fi
