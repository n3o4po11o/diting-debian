# shellcheck shell=bash
# arm64 buildd chroot of the configured distribution for building local
# Debian packages: natively on arm64, under qemu-user (binfmt) elsewhere.
# Source after lib.sh; needs sudo. Provides $CH, buildd_setup, inch.
#
# On a host that is not arm64 there are two ways, and every build script
# says which its package takes: `buildd_setup cross` builds in a chroot of
# the host's own architecture, with the cross toolchain (lib-cross.sh);
# plain `buildd_setup` in the arm64 chroot under qemu-user, about ten times
# slower, for the packages that do not cross-build. DITING_CROSS=0 takes the
# second for all of them. $CH, inch and $BP are those of the chroot in use,
# and $cross is set when it is the cross one.
command -v debootstrap >/dev/null || [ -x /usr/sbin/debootstrap ] || die "missing host tool: debootstrap"
# what builds (HOST_ARCH) and which of the ways a package takes on this host
# (build_way) are lib.sh's
TARGET=arm64							# what is built
TRIPLET=aarch64-linux-gnu
TRIPLET_RUST=aarch64-unknown-linux-gnu
XCH="$WORK/cross-chroot-$DISTRO_SUITE-$HOST_ARCH"
CH="$WORK/build-chroot-$DISTRO_SUITE-arm64"
cross=""
# the arm64 chroot needs the emulation, and the cross one for what has to
# run as an arm64 program: a test, a tool of the target
if [ "$HOST_ARCH" != "$TARGET" ] && [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
	die "arm64 emulation (qemu-user binfmt) not registered; see docs/BUILD.md"
fi
if [ "$HOST_ARCH" != "$TARGET" ]; then
	# shellcheck source=lib-cross.sh
	. "$(dirname "${BASH_SOURCE[0]}")/lib-cross.sh"
fi

buildd_cleanup() {
	for m in dev/pts dev proc sys; do sudo umount "$CH/$m" 2>/dev/null || true; done
}

# buildd_setup [cross]: the chroot the package builds in (above)
buildd_setup() {
	trap buildd_cleanup EXIT
	if [ "${1:-}" = cross ] && [ "$(build_way cross)" = cross ]; then
		cross=1
		CH="$XCH"
		# -d: dpkg-checkbuilddeps does not know :native, the mark of every
		# tool in a build dependency (it reports quilt:native unmet); the
		# dependencies are installed for what they are (buildd_deps).
		BP="dpkg-buildpackage -a $TARGET -d -b -us -uc"
		cross_setup
		return
	fi
	cross=""
	CH="$WORK/build-chroot-$DISTRO_SUITE-arm64"
	BP="dpkg-buildpackage -b -us -uc"
	if [ ! -x "$CH/usr/bin/dpkg-buildpackage" ]; then
		log "creating arm64 build chroot $CH"
		sudo rm -rf "$CH"
		sudo /usr/sbin/debootstrap --arch=arm64 --variant=buildd --keyring="$DISTRO_KEYRING" \
			"$DISTRO_SUITE" "$CH" "$DISTRO_MIRROR"
	fi
	for m in proc sys dev dev/pts; do
		mountpoint -q "$CH/$m" || sudo mount --bind "/$m" "$CH/$m"
	done
	sudo cp /etc/resolv.conf "$CH/etc/resolv.conf"
	# debootstrap enables main only; non-free-firmware is where firmware
	# comes from, and backports what libcamera and rustc are taken from
	sudo rm -f "$CH/etc/apt/sources.list.d/"*.sources "$CH/etc/apt/sources.list"
	distro_sources | sudo tee "$CH/etc/apt/sources.list.d/debian.sources" > /dev/null
	inch apt-get update -qq
	# update returning 0 is not enough (lib.sh, distro_sources): a package of
	# main has to be known
	known="$(inch apt-cache policy vainfo)"
	grep -q " $DISTRO_SUITE/main " <<<"$known" ||
		die "the build chroot has no package lists of $DISTRO_SUITE/main (its apt sources: $CH/etc/apt/sources.list.d/debian.sources)"
	if [ "$(uname -m)" != aarch64 ]; then
		warn "building under qemu-user emulation (slower than a native arm64 host)"
	fi
}

# In the cross chroot pkg-config answers with the target's libraries: its
# arm64 packages are installed beside the host's, under their own directory.
# And debhelper builds meson packages with the cross file of lib-cross.sh.
inch() {
	local pc=()
	[ -z "$cross" ] || pc=("PKG_CONFIG_LIBDIR=/usr/lib/$TRIPLET/pkgconfig:/usr/share/pkgconfig"
		"DH_MESON_CROSS_FILE=$CROSS_MESON")
	sudo chroot "$CH" /usr/bin/env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin \
		LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive "${pc[@]}" "$@"
}

# buildd_src: the source packages of the archive as well (apt-get source,
# apt-get build-dep), after buildd_setup. The sources file is the one the
# rootfs gets, backports included. The cross chroot has them from the start.
buildd_src() {
	[ -z "$cross" ] || return 0
	sudo sed -i 's/^Types: deb$/Types: deb deb-src/' "$CH/etc/apt/sources.list.d/debian.sources"
	inch apt-get update -qq
}

# buildd_from_backports <package...>: install packages from the backports
# suite, with what they depend on and is there too (build-cellular-settings.sh:
# the rustc and cargo of the suite are too old). In the cross chroot the
# target then gets the same versions of what has to be at one version on
# both (lib-cross.sh, cross_sync_archs).
buildd_from_backports() {
	inch apt-get -y -q install --no-install-recommends -t "$DISTRO_BACKPORTS_SUITE" "$@" > /dev/null
	[ -z "$cross" ] || cross_sync_archs
}

# buildd_deps WHAT: what a source package needs to build for the target.
# WHAT is the source package's name, or the path in the chroot of its
# debian/control. The arm64 chroot: apt-get build-dep. The cross chroot:
# mk-build-deps, which takes every dependency for its architecture, the
# libraries for arm64 and the tools for the host.
buildd_deps() {
	if [ -n "$cross" ]; then
		cross_deps "$1"
	elif sudo test -f "$CH/$1"; then	# a control file: its directory
		inch apt-get -y -q build-dep --no-install-recommends "$(dirname "$1")" > /dev/null
	else
		inch apt-get -y -q build-dep --no-install-recommends "$1" > /dev/null
	fi
}

# buildd_rust_target: after the rustc of the host was installed (which
# buildd_from_backports does), what it needs to build for the target. rustc
# comes with the standard library of the host's architecture only: the
# package of it is installed for arm64 too, at the very version of the
# host's, and puts the library where rustc looks for the target's. Nothing
# to do on an arm64 host or in the arm64 chroot.
buildd_rust_target() {
	[ -n "$cross" ] || return 0
	local host sysroot rlib pkg ver
	sysroot="$(inch rustc --print sysroot)"
	[ ! -d "$CH$sysroot/lib/rustlib/$TRIPLET_RUST/lib" ] || return 0
	# The standard library of the host is in libstd-rust-dev (Debian), found
	# by the file rustc reads: libstd-rust-<series> has the compiler's own
	# driver, not the library. The suite has other versions of the package,
	# so it is the very version of the host's that is installed, from where
	# the host's came.
	host="$(inch rustc -vV | sed -n 's/^host: //p')"
	rlib="$(inch sh -ec "ls $sysroot/lib/rustlib/$host/lib/libstd-*.rlib | head -1")"
	# "package: /path": the package, without its architecture
	pkg="$(inch dpkg-query -S "$rlib" | head -1 | cut -d: -f1)"
	ver="$(inch dpkg-query -W -f '${Version}' "$pkg")"
	[ -n "${pkg:-}" ] && [ -n "${ver:-}" ] || die "no package of the standard library of the rustc in $CH owns $rlib"
	log "the standard library of Rust for $TARGET: $pkg $ver"
	mkdir -p "$OUT/logs"
	inch apt-get -y -q install --no-install-recommends -t "$DISTRO_BACKPORTS_SUITE" "$pkg:$TARGET=$ver" \
		>> "$OUT/logs/cross-deps.log" 2>&1 ||
		die "the archive has no $pkg $ver for $TARGET: the rustc of the host moved on. Bring the arm64 one level with it, or update both: in $CH, apt-get -t $DISTRO_BACKPORTS_SUITE install rustc cargo (log: $OUT/logs/cross-deps.log)"
	[ -d "$CH$sysroot/lib/rustlib/$TRIPLET_RUST/lib" ] ||
		die "$pkg:$TARGET was installed, but rustc finds no standard library of $TRIPLET_RUST under $sysroot/lib/rustlib"
}

# buildd_build <source dir> <log name> <build deps...>: dpkg-buildpackage -b
# in the chroot; the .debs land in $OUT/debs. The build dependencies given
# are what the arm64 chroot installs (the debian/control of these sources
# names the same). In the cross chroot that control file says what is
# needed, each for its architecture (buildd_deps), and the list is not used:
# the tools it names are there already (build-essential, debhelper, meson,
# ...) or the script installs them for the host.
buildd_build() {
	local src="$1" name="$2"; shift 2
	sudo rm -rf "$CH/build" && sudo mkdir -p "$CH/build"
	sudo cp -a "$src" "$CH/build/$name"
	if [ -n "$cross" ]; then
		buildd_deps "/build/$name/debian/control"
	else
		inch apt-get -y -q install --no-install-recommends debhelper "$@" > /dev/null
	fi
	mkdir -p "$OUT/logs" "$OUT/debs"
	inch sh -ec "cd /build/$name && $BP" \
		> "$OUT/logs/$name-build.log" 2>&1 ||
		{ tail -30 "$OUT/logs/$name-build.log"; die "dpkg-buildpackage failed (log: $OUT/logs/$name-build.log)"; }
	# every package is for the target (or of no architecture)
	local d arch
	for d in "$CH"/build/*.deb; do
		arch="$(inch dpkg-deb -f "/build/${d##*/}" Architecture)"
		case "$arch" in "$TARGET" | all) ;; *) die "${d##*/} is for $arch, not $TARGET" ;; esac
	done
	cp "$CH"/build/*.deb "$OUT/debs/"
	log "wrote: $(cd "$CH/build" && ls ./*.deb | tr '\n' ' ')"
}
