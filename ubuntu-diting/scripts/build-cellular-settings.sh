#!/bin/bash
# Build cellular-settings (packages/cellular-settings: Rust and GTK 4) as a
# deb for arm64. Where this runs decides how; the dependencies are
# config/packages-cellular-settings.list in every case.
#  - In the image of ci/Dockerfile.cellular-settings (ci/cellular-settings.sh):
#    dpkg-buildpackage right there, in a Debian of the suite on arm64. The
#    cargo target directory is kept in work/, so a second build compiles
#    what changed only.
#  - On a host with docker: the same, in that container
#    (ci/cellular-settings.sh once make cellular-settings).
#  - Without docker, as in the builder of the from-zero build: a build
#    chroot (lib-buildd.sh). On an arm64 host that is the arm64 one, and
#    the build is native. Elsewhere the package is cross-built, in a chroot
#    of the host's own architecture: cargo builds for the target with the
#    cross compiler as its linker, against the arm64 GTK 4 (lib-cross.sh),
#    natively where the arm64 chroot does it under qemu-user.
#    DITING_CROSS=0 takes the arm64 chroot there too, as every package built
#    before 2026-11-28.
# The rustc and cargo of the suite are too old for the gtk4 crate (1.92 or
# later): in the chroot they come from backports here, in the image the
# Dockerfile does the same.
# The .deb lands in output/debs/, the build log in output/logs/.
. "$(dirname "$0")/lib.sh"

P="$UD/packages/cellular-settings"
name=cellular-settings

# the words of the list: "#" starts a comment
deps=()
while read -r p; do
	[ -n "$p" ] && deps+=("$p")
done < <(sed 's/#.*//' "$UD/config/packages-$name.list" | tr -s ' \t' '\n')
[ ${#deps[@]} -gt 0 ] || die "empty config/packages-$name.list"

in_image() { [ -e /etc/cellular-settings-builder ]; }

have_docker() {
	# $DOCKER may be more than one word ("sudo docker"): run it as such.
	# lib.sh does not define it (ci/ffmpeg.sh and ci/cellular-settings.sh
	# do), and the from-zero builder runs without docker and without it.
	# shellcheck disable=SC2086
	${DOCKER:-docker} info >/dev/null 2>&1
}

if in_image; then
	need dpkg-buildpackage cargo
	src="$WORK/$name-pkg"
	target="$WORK/cargo-target/$name"
	mkdir -p "$WORK" "$OUT/debs" "$OUT/logs"
	log "building $name in the container"
	# dpkg-buildpackage writes the .deb beside the source directory: no stale
	# one from an earlier build may be taken for this one
	rm -f "$WORK/$name"_*.deb
	rm -rf "$src" && mkdir -p "$src"
	cp -a "$P/." "$src/"
	(cd "$src" && CARGO_TARGET_DIR="$target" dpkg-buildpackage -b -us -uc) \
		> "$OUT/logs/$name-build.log" 2>&1 ||
		{ tail -30 "$OUT/logs/$name-build.log"; die "dpkg-buildpackage failed (log: $OUT/logs/$name-build.log)"; }
	deb="$(ls -t "$WORK/$name"_*.deb 2>/dev/null | head -1 || true)"
	[ -n "$deb" ] || die "dpkg-buildpackage wrote no .deb beside $src"
	need file
	file "$target/release/cellular-settings" | grep -q "ELF 64-bit.*AARCH64\|ELF 64-bit.*aarch64" ||
		die "the binary is not an arm64 executable: $(file "$target/release/cellular-settings")"
	cp "$deb" "$OUT/debs/"
	log "wrote $OUT/debs/$(basename "$deb")"
elif have_docker; then
	"$UD/ci/cellular-settings.sh" build
	"$UD/ci/cellular-settings.sh" up
	exec "$UD/ci/cellular-settings.sh" once make "$name"
else
	# Built before from the same inputs, the package still there: not built
	# again (the fingerprint cache, lib.sh). The image and docker ways keep
	# what cargo compiled and are left as they are.
	files=("debs/${name}_*_arm64.deb")
	key="$(cache_key "@$P/Cargo.toml" "@$P/Cargo.lock" "@$P/debian" "@$P/po" "@$P/data" "@$P/src" \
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
	buildd_from_backports rustc cargo
	buildd_rust_target
	if [ -n "$cross" ]; then
		# What is needed for the host: cargo fetches the crates over TLS,
		# and the check below reads the binary with file. The libraries
		# are the target's: debian/control names them (buildd_build).
		inch apt-get -y -q install --no-install-recommends ca-certificates file > /dev/null
		buildd_build "$src" "$name"
		# what came out has to be for the target
		binary="/build/$name/target/$TRIPLET_RUST/release/$name"
		inch file "$binary" | grep -q "ELF 64-bit.*AARCH64\|ELF 64-bit.*aarch64" ||
			die "the binary is not an arm64 executable: $(inch file "$binary" | cut -c1-160)"
	else
		buildd_build "$src" "$name" "${deps[@]}"
	fi
	cache_put "$name" "$key" "${files[@]}"
fi
