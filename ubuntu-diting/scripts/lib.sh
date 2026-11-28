#!/bin/bash
# Shared helpers for the Diting build scripts. Source, do not execute.
# shellcheck disable=SC2034

set -euo pipefail

DITING_TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
UD="$DITING_TOP/ubuntu-diting"
WORK="${WORK:-$UD/work}"
OUT="${OUT:-$UD/output}"
KERNEL_DIR="$DITING_TOP/kernel"
KERNEL_GIT="$KERNEL_DIR/upstream"
KERNEL_PATCHES="$KERNEL_DIR/patches"
KERNEL_FRAGMENT="$KERNEL_DIR/config/diting.config"
DEVICE_DATA="$DITING_TOP/device-data"

# shellcheck source=../config/diting.conf
. "$UD/config/diting.conf"
# shellcheck source=../config/kernel.lock
. "$UD/config/kernel.lock"

KERNEL_SRC="$WORK/kernel-src"
KERNEL_OBJ="$WORK/kernel-obj"
KERNEL_RELEASE="${KERNEL_VERSION}${KERNEL_LOCALVERSION}"
JOBS="${JOBS:-$(nproc)}"
# depmod and friends live in sbin, which is not in a user PATH on some hosts
case ":$PATH:" in *:/usr/sbin:*) ;; *) PATH="$PATH:/usr/sbin:/sbin" ;; esac
if [ "$(uname -m)" != aarch64 ] && [ -z "${CROSS_COMPILE:-}" ]; then
	# Debian/Ubuntu name first, then openSUSE's cross-aarch64-gcc*
	for p in aarch64-linux-gnu- aarch64-suse-linux-; do
		if command -v "${p}gcc" >/dev/null; then CROSS_COMPILE=$p; break; fi
	done
	CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
fi

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

need() {
	local t
	for t in "$@"; do
		command -v "$t" >/dev/null 2>&1 || die "missing host tool: $t (see docs/BUILD.md)"
	done
}

# A source tree under references/, at a pinned commit. `make sources` does
# not fetch these: each build fetches the one it needs when it gets there
# (scripts/fetch-sources.sh --help has the whole list). Cloned on first use,
# blob-less, so that only what is read is downloaded.
need_ref() { # name url commit: the tree, checked out at the commit
	local dir="$DITING_TOP/references/$1"
	ref_clone "$1" "$dir" "$2"
	if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" != "$3" ]; then
		ref_has_commit "$1" "$dir" "$3"
		git -C "$dir" checkout -q "$3" || die "references/$1: cannot check out $3"
	fi
}

have_ref() { # name url commit: the tree, with the commit in it (built with git archive)
	local dir="$DITING_TOP/references/$1"
	ref_clone "$1" "$dir" "$2"
	ref_has_commit "$1" "$dir" "$3"
}

ref_clone() { # name dir url
	if [ ! -d "$2/.git" ]; then
		log "cloning $1"
		git clone -q --filter=blob:none "$3" "$2" || die "cannot clone $1 from $3"
	fi
}

ref_has_commit() { # name dir commit
	git -C "$2" cat-file -e "$3^{commit}" 2>/dev/null ||
		die "references/$1 has no commit $3: it was cloned from somewhere else. Remove it, and it is cloned again when it is needed."
}

# The CIX P1 build host (edge kernel 7.1.8) corrupts compiler memory under
# parallel load when transparent huge pages are used: 6/72 vs 0/72 crashing
# parallel compiles (docs/BUILD.md). Run builds with THP disabled per
# process via prctl; this does not change any host setting. (Linux only: on
# another system nothing is compiled, and the scripts that do not build - the
# fetches, packages/ffmpeg-diting/rebase.sh - run as they are. Nor without a
# compiler on this side: the container of ci/ffmpeg.sh has none, its build
# is in a chroot of another release.)
NOTHP=""
if [ "${DITING_NOTHP:-1}" = 1 ] && [ "$(uname -s)" = Linux ] && command -v cc >/dev/null 2>&1; then
	NOTHP="$WORK/tools/nothp-$(uname -m)"
	if [ ! -x "$NOTHP" ] || [ "$DITING_TOP/tools/src/nothp.c" -nt "$NOTHP" ]; then
		mkdir -p "$WORK/tools"
		cc -O2 -Wall -o "$NOTHP" "$DITING_TOP/tools/src/nothp.c"
	fi
fi

# Re-run the calling script under nothp so that all its children (make,
# gcc, dpkg, debootstrap in the chroot) run without THP.
# Only for real script files; when sourced from an interactive or "bash -c"
# shell, $0 is the shell itself (wrap such calls with work/tools/nothp).
if [ -n "$NOTHP" ] && [ -f "$0" ] && [ "${0##*.}" = sh ] &&
	grep -q '^THP_enabled:[[:space:]]*1' /proc/self/status 2>/dev/null; then
	exec "$NOTHP" "$0" "$@"
fi

# Run make for the kernel with a fixed, reproducible environment.
kmake() {
	make -C "$KERNEL_SRC" O="$KERNEL_OBJ" ARCH=arm64 \
		${CROSS_COMPILE:+CROSS_COMPILE="$CROSS_COMPILE"} \
		KBUILD_BUILD_USER=diting KBUILD_BUILD_HOST=ubuntu-diting \
		KBUILD_BUILD_TIMESTAMP="$KERNEL_RELEASE_DATE" \
		KBUILD_BUILD_VERSION="$KERNEL_DEB_REVISION" \
		LOCALVERSION= -j"$JOBS" "$@"
}

# The archive of the distribution as apt reads it, in the deb822 format, on
# standard output: the suite with its updates, the security suite, and
# backports. Backports is NotAutomatic: apt gives it 100, so nothing comes
# from there unless a build names it (apt-get -t $DISTRO_BACKPORTS_SUITE).
# The same file goes into the build chroot and into the rootfs; with deb-src
# added it is where the builds read source packages from.
# The components are space separated here: apt takes a comma separated list
# for one component that does not exist, and update then only warns
# (2026-11-28, "doesn't have the component 'main,non-free-firmware'", and
# nothing of main was installed). apt-get update returning 0 is therefore
# not enough: after it, where it ran, `apt-cache policy vainfo` has to show
# a candidate from "$DISTRO_SUITE/main" (lib-buildd.sh, build-rootfs.sh).
#   distro_sources > "$ROOT/etc/apt/sources.list.d/debian.sources"
distro_sources() {
	local components="${DISTRO_COMPONENTS//,/ }"
	cat <<S
Types: deb
URIs: $DISTRO_MIRROR
Suites: $DISTRO_SUITE $DISTRO_SUITE-updates
Components: $components
Signed-By: $DISTRO_KEYRING_FILE

Types: deb
URIs: $DISTRO_SECURITY_MIRROR
Suites: $DISTRO_SUITE-security
Components: $components
Signed-By: $DISTRO_KEYRING_FILE

Types: deb
URIs: $DISTRO_MIRROR
Suites: $DISTRO_BACKPORTS_SUITE
Components: $DISTRO_BACKPORTS_COMPONENTS
Signed-By: $DISTRO_KEYRING_FILE
S
}

sha256_of() { sha256sum "$1" | cut -d' ' -f1; }

# stamp: standard input to standard output again, every line with the
# seconds since the script started first: where the time of a long step
# went, read off its log afterwards (docs/BUILD_PIPELINE_OPTIMIZATION.md,
# phase 0). SECONDS keeps counting in the subshell of a pipeline, so `cmd |
# stamp` with pipefail has the exit status of cmd.
stamp() {
	local line
	while IFS= read -r line || [ -n "$line" ]; do
		printf '[%6ds] %s\n' "$SECONDS" "${line//$'\r'/}"
	done
}

# stamp_last FILE REGEX: the seconds on the last line that stamp wrote to
# FILE whose text matches REGEX; nothing (and status 0) when none does
stamp_last() {
	local line
	line="$({ grep -E "\] ($2)" "$1" || true; } | tail -1)"
	[ -n "$line" ] || return 0
	sed -E 's/^ *\[ *([0-9]+)s\].*/\1/' <<<"$line"
}

# image_usage IMG: "INODES BYTES" of an ext4 image, from its superblock: the
# inodes in use (its files and directories) and the bytes of the blocks in
# use. Fails when the superblock cannot be read.
image_usage() {
	local -a sb
	mapfile -t sb < <(LC_ALL=C dumpe2fs -h "$1" 2>/dev/null |
		sed -n -e 's/^Inode count: *//p' -e 's/^Block count: *//p' -e 's/^Free blocks: *//p' \
			-e 's/^Free inodes: *//p' -e 's/^Block size: *//p')
	[ "${#sb[@]}" = 5 ] || return 1
	echo "$((sb[0] - sb[3])) $(( (sb[1] - sb[2]) * sb[4] ))"
}

# Patch-series fingerprint, used to detect stale kernel source/objects.
patches_digest() {
	cat "$KERNEL_PATCHES"/*.patch "$KERNEL_FRAGMENT" "$UD/config/kernel.lock" | sha256sum | cut -d' ' -f1
}

# Write the boot layout subset of diting.conf used by diting-mkbootimg.
write_bootimg_conf() {
	local v
	{
		echo "# Generated from ubuntu-diting/config/diting.conf"
		for v in BOOT_HEADER_VERSION BOOT_PAGESIZE BOOT_OS_VERSION BOOT_OS_PATCH_LEVEL \
			VENDOR_BOOT_BASE VENDOR_BOOT_KERNEL_OFFSET VENDOR_BOOT_RAMDISK_OFFSET \
			VENDOR_BOOT_TAGS_OFFSET VENDOR_BOOT_DTB_OFFSET BOOT_PARTITION_SIZE \
			VENDOR_BOOT_PARTITION_SIZE ABL_MSM_ID ABL_BOARD_ID ABL_SPLASH_ADDR BOOT_CMDLINE_BASE KERNEL_DTB; do
			printf '%s="%s"\n' "$v" "${!v}"
		done
	} > "$1"
}

# ---- how and where a package is built -------------------------------------
# The architecture of the host, as Debian names it (dpkg on a host that has
# it, uname elsewhere)
HOST_ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"

# build_way [cross]: the way a package builds on this host. natively on
# arm64. On another host in the cross chroot, when the package can and
# DITING_CROSS is not 0; else in the arm64 chroot under qemu-user. lib-buildd.sh
# decides by it, and the fingerprint of a package names it: the two ways
# make the same package, not the same bytes.
build_way() {
	if [ "$HOST_ARCH" = arm64 ]; then echo native
	elif [ "$*" = cross ] && [ "${DITING_CROSS:-1}" = 1 ]; then echo cross
	else echo emulated
	fi
}

# ---- the fingerprint cache of the local packages --------------------------
# A package is built from inputs that change rarely - an upstream commit, its
# patches, its packaging, the script - and its build takes minutes or an
# hour. After a build the script leaves a stamp, $OUT/cache/<name>.stamp: the
# fingerprint of the inputs, and every file the build wrote with its hash.
# Called again with the same fingerprint, and with every one of those files
# still there unchanged, it builds nothing (docs/BUILD_PIPELINE_OPTIMIZATION.md,
# 4.2).
#
#   key="$(cache_key "@$PKG/patches" "@$UD/scripts/build-x.sh" "$COMMIT" "$(build_way cross)")"
#   if cache_ok x "$key" 'debs/x_*_arm64.deb'; then exit 0; fi
#   ... the build ...
#   cache_put x "$key" 'debs/x_*_arm64.deb'
#
# "@" names a file or a directory, hashed by content (a directory: every
# regular file in it, by path and content); anything else is taken as text.
# The patterns name what the build writes, under $OUT. The content of lib.sh,
# lib-buildd.sh and lib-cross.sh is part of every fingerprint, as is the
# suite: the way of building counts as an input.
#
# Not in the fingerprint: the build dependencies, which the archive moves
# under it. A build that starts without output/ has no stamps and builds
# everything (ci/build-fromzero.sh); DITING_CACHE=0 builds whatever the
# fingerprint is; DITING_CACHE_TTL, in hours, makes an older stamp not count.
# When cache_ok returns 0, cache_date is the stamp's.

CACHE_DIR="${CACHE_DIR:-$OUT/cache}"

cache_hash() { # files and directories, by content and path: one sha256
	local p
	for p in "$@"; do
		if [ -d "$p" ]; then
			(cd "$p" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum)
		elif [ -f "$p" ]; then
			(cd "$DITING_TOP" && sha256sum "${p#"$DITING_TOP"/}")
		else
			die "cache_hash: no file $p"
		fi
	done | sha256sum | cut -d' ' -f1
}

cache_key() { # cache_key INPUT...: the fingerprint of a package's inputs
	local a parts=()
	for a in "$@"; do
		if [ "${a#@}" != "$a" ]; then parts+=("file $(cache_hash "${a#@}")")
		else parts+=("text $a"); fi
	done
	printf '%s\n' "$DISTRO_SUITE" "${parts[@]}" \
		"libs $(cache_hash "$UD/scripts/lib.sh" "$UD/scripts/lib-buildd.sh" "$UD/scripts/lib-cross.sh")" |
		sha256sum | cut -d' ' -f1
}

cache_stamp() { echo "$CACHE_DIR/$1.stamp"; }

# cache_ok NAME KEY PATTERN...: did NAME's last build start from KEY, and is
# everything it wrote still there, unchanged? Patterns are under $OUT.
cache_ok() {
	local stamp
	cache_hit="" cache_date=""
	[ "${DITING_CACHE:-1}" = 1 ] || return 1
	stamp="$(cache_stamp "$1")"
	[ -f "$stamp" ] || return 1
	[ "$(sed -n 's/^key //p' "$stamp")" = "$2" ] || return 1
	cache_date="$(sed -n 's/^date //p' "$stamp")"
	if [ -n "${DITING_CACHE_TTL:-}" ]; then
		[ "$(( $(date -u +%s) - $(date -u -d "$cache_date" +%s) ))" -le "$((DITING_CACHE_TTL * 3600))" ] ||
			{ cache_hit=""; return 1; }
	fi
	grep -q '^file ' "$stamp" || return 1
	sed -n 's/^file //p' "$stamp" |
		while read -r f h; do
			[ -f "$OUT/$f" ] && [ "$(sha256_of "$OUT/$f")" = "$h" ] || exit 1
		done || return 1
	cache_hit=1
}

# cache_put NAME KEY PATTERN...: the stamp of a build that just wrote what the
# patterns name. Nothing matching is an error: that build is not a success.
cache_put() {
	local stamp
	stamp="$(cache_stamp "$1")"
	mkdir -p "$CACHE_DIR"
	(
		cd "$OUT" || exit 1
		echo "key $2"
		echo "date $(date -u +%FT%TZ)"
		shift 2
		# shellcheck disable=SC2044  # the patterns are the caller's
		for f in "$@"; do
			# shellcheck disable=SC2206  # a glob to expand
			for g in $f; do
				[ -f "$g" ] || continue
				echo "file $g $(sha256sum "$g" | cut -d' ' -f1)"
			done
		done
	) > "$stamp"
	grep -q '^file ' "$stamp" || { rm -f "$stamp"; die "cache_put $1: nothing under $OUT matches $*"; }
}
