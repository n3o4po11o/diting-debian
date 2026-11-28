# shellcheck shell=bash
# Cross-building the arm64 packages on a host of another architecture (the
# x86_64 build server). In a build chroot of the host's own architecture:
# apt installs the arm64 libraries there beside the host's packages
# (libfoo-dev:arm64; both architectures are in the one Debian archive), the
# cross toolchain of the host compiles for arm64 with them (its search
# paths are the arm64 ones under /usr), and dpkg-buildpackage -a arm64
# builds a Debian source package for the target. Nothing runs under
# qemu-user but what has to be an arm64 program: a test, a tool of the
# target. The arm64 chroot of lib-buildd.sh builds the same under
# emulation, about ten times slower (docs/BUILD_PIPELINE_OPTIMIZATION.md,
# 4.9 has the whole account: what each package needed, how it was verified,
# and the pitfalls). On an arm64 host nothing of this is used: there every
# package builds natively.
# Sourced by lib-buildd.sh, after lib.sh, on a host that is not arm64; needs
# sudo. Provides cross_setup, cross_deps, cross_sync_archs and
# cross_meson_file; the chroot is $CH, as the arm64 one is when it builds.
#
#   DITING_CROSS=0   on another host too, build in the arm64 chroot under
#                    qemu-user: to compare the two, or for a package that
#                    does not cross-build (lib-buildd.sh says which take
#                    which)

cross_setup() {
	if [ ! -x "$XCH/usr/bin/dpkg-buildpackage" ]; then
		log "creating the $HOST_ARCH build chroot $XCH, for cross-building $TARGET"
		sudo rm -rf "$XCH"
		sudo /usr/sbin/debootstrap --variant=buildd --keyring="$DISTRO_KEYRING" \
			"$DISTRO_SUITE" "$XCH" "$DISTRO_MIRROR"
	fi
	for m in proc sys dev dev/pts; do
		mountpoint -q "$XCH/$m" || sudo mount --bind "/$m" "$XCH/$m"
	done
	sudo cp /etc/resolv.conf "$XCH/etc/resolv.conf"
	# The archive as the rootfs has it, with its source packages, for both
	# architectures: one file.
	sudo rm -f "$XCH/etc/apt/sources.list.d/"*.sources "$XCH/etc/apt/sources.list"
	distro_sources | sed 's/^Types: deb$/Types: deb deb-src/' |
		sudo tee "$XCH/etc/apt/sources.list.d/debian.sources" > /dev/null
	inch dpkg --add-architecture "$TARGET"
	inch apt-get update -qq
	# update returning 0 is not enough (lib.sh, distro_sources): a package
	# of main has to be known, for the host and for the target (a package of
	# another architecture than the host's is asked for by name, vainfo:arm64)
	for a in "$HOST_ARCH" "$TARGET"; do
		known="$(LC_ALL=C inch apt-cache policy "vainfo:$a")"
		grep -q "$DISTRO_SUITE/main $a Packages" <<<"$known" ||
			die "the cross chroot has no package lists of $DISTRO_SUITE/main for $a (its apt sources: $XCH/etc/apt/sources.list.d/debian.sources)"
	done
	# crossbuild-essential-arm64: the C and C++ cross compilers, with the
	# libc of the target. equivs is what mk-build-deps makes its package
	# with (devscripts only recommends it). The runtime libraries of the
	# target are there as packages too: dpkg-shlibdeps names what a binary
	# needs by the package that owns the library, and the cross toolchain's
	# libc is none (diting-firmware-setup, 2026-11-28).
	inch apt-get -y -q install --no-install-recommends "crossbuild-essential-$TARGET" devscripts equivs \
		"libc6:$TARGET" "libgcc-s1:$TARGET" "libstdc++6:$TARGET" > /dev/null
	# apt removes nothing here. A dependency of the target's architecture
	# that only fits after removing a tool of the host is refused, not
	# solved: on 2026-11-28 an unqualified build-essential in a build
	# dependency package for arm64 had apt take out the cross compilers, the
	# host's gcc and rustc to make room for the arm64 ones.
	sudo tee "$XCH/etc/apt/apt.conf.d/99no-remove" > /dev/null <<'A'
APT::Get::no-remove "true";
A
	# The cross compiler brings the target's libc headers: without them it
	# takes the host's /usr/include (2026-11-28).
	[ -e "$XCH/usr/$TRIPLET/include/errno.h" ] ||
		die "the cross chroot has no libc headers of $TARGET under /usr/$TRIPLET/include"
	cross_meson_file > /dev/null
	log "cross-building in $XCH ($HOST_ARCH) for $TARGET"
}

# cross_sync_archs: what the host took from the backports suite, the target
# takes from there too. A package that is Multi-Arch: same has to be at the
# one version on every architecture installed: with the host's at the
# backports version (cargo from backports brings libcurl4t64, libnghttp3-9
# and libngtcp2-16 there) and the target's left at the suite's, apt cannot
# install the target's at all, and with them every arm64 library that
# needs them (libgtk-4-dev, 2026-11-28).
cross_sync_archs() {
	local pkgs p args=()
	[ -n "$cross" ] || return 0
	# shellcheck disable=SC2016  # dpkg's format string, read on this side
	pkgs="$(inch dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version} ${Multi-Arch}\n' |
		awk -v m="~bpo${DISTRO_VERSION_ID}+" '$1 == "ii" && index($3, m) && $4 == "same" { print $2 }')"
	[ -n "$pkgs" ] || return 0
	mkdir -p "$OUT/logs"
	for p in $pkgs; do args+=("$p:$TARGET"); done
	inch apt-get -y -q install --no-install-recommends -t "$DISTRO_BACKPORTS_SUITE" "${args[@]}" \
		>> "$OUT/logs/cross-deps.log" 2>&1 ||
		die "the backports versions of the host, for $TARGET, cannot be installed: ${args[*]} (log: $OUT/logs/cross-deps.log)"
}

# cross_meson_file: a meson cross file for the target, written into the
# chroot; prints its path there. meson itself, and what it finds with
# pkg-config (inch), run for the host; the compilers are the cross ones.
# debhelper is given it in DH_MESON_CROSS_FILE: without that it makes one
# with meson's debcrossgen, which names pkg-config under a key meson 1.7 no
# longer reads (qcom-va-driver: "Pkg-config for machine host machine not
# found", 2026-11-28). Under /etc, where buildd_build's cleaning of /build
# does not reach it.
CROSS_MESON=/etc/diting/meson-cross.ini
cross_meson_file() {
	sudo mkdir -p "$CH/etc/diting"
	sudo tee "$CH$CROSS_MESON" > /dev/null <<X
[binaries]
c = '$TRIPLET-gcc'
cpp = '$TRIPLET-g++'
ar = '$TRIPLET-ar'
strip = '$TRIPLET-strip'
pkg-config = 'pkg-config'

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
X
	echo "$CROSS_MESON"
}

# cross_deps WHAT: what a source package needs to build for the target, by
# its debian/control or its name - the libraries for arm64, the tools for
# the host -, installed as a package of its own (mk-build-deps,
# --host-arch): what apt-get build-dep does in the arm64 chroot. -r: the
# package file is removed once installed. What is a tool has to be marked
# :native in the control file, or it is taken for arm64 (the package of
# cellular-settings says how). The output goes to output/logs/cross-deps.log.
cross_deps() {
	mkdir -p "$OUT/logs"
	cross_sync_archs
	inch mk-build-deps --host-arch "$TARGET" -i -r -t "apt-get -y -q --no-install-recommends" "$1" \
		>> "$OUT/logs/cross-deps.log" 2>&1 ||
		{ grep -v "^ dh: warning\|^dh: warning" "$OUT/logs/cross-deps.log" | tail -25
		die "the build dependencies of $1 for $TARGET cannot be installed (log: $OUT/logs/cross-deps.log)"; }
}
