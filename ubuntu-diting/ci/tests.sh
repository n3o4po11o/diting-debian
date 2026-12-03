#!/bin/bash
# Tests of the scripts in this directory against stand-ins for make and
# docker. Runs in seconds inside the builder image (bash 5, GNU grep, zstd
# and shellcheck), which is what the lint job of .github/workflows/build.yml
# does:
#
#   docker run --rm -v "$PWD:/src" -w /src diting-builder:<rev> \
#       ubuntu-diting/ci/tests.sh /src /tmp/ci-tests
#
# SRCTREE is the checkout, WORKDIR a directory for the throwaway trees. The
# exit status is 0 when every check passed; a failing check prints FAIL.
set -uo pipefail
SRC="$1"
W="$2"
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "  ok   $*"; }
bad() { fail=$((fail + 1)); echo "  FAIL $*" >&2; }
check() { if "$@"; then ok "${checkdesc:-$*}"; else bad "${checkdesc:-$*}"; fi; }
expect() { checkdesc="output contains: $1"; check grep -qF -- "$1" "$W/out.txt"; }
noexpect() {
	checkdesc="output does not contain: $1"
	if grep -qF -- "$1" "$W/out.txt"; then bad "$checkdesc"; else ok "$checkdesc"; fi
}
absent() { checkdesc="does not exist: ${1#"$W/"}"; check test ! -e "$1"; }
present() { checkdesc="exists: ${1#"$W/"}"; check test -e "$1"; }
rc_is() { checkdesc="exit status $1 (got $2)"; check test "$2" = "$1"; }
rc_not() { checkdesc="exit status is not $1 (got $2)"; check test "$2" != "$1"; }

# ---------------------------------------------------------------- stand-ins
mkdir -p "$W/bin"
cat > "$W/bin/make" <<'MK'
#!/bin/bash
# Stand-in for make: records its targets, prints like the scripts do, and
# leaves behind what the real stage leaves behind, the build logs under
# output/logs included. Fails the stage FAIL_STAGE. Sleeps in SLEEP_STAGE.
T="${TEST_TOP:?}"
U="$T/ubuntu-diting"
build_log() { mkdir -p "$U/output/logs"; echo "$2" >>"$U/output/logs/$1"; }
for t in "$@"; do
	echo "$t" >>"$T/make.log"
	[ -z "${FORCE_ROOTFS:-}" ] || echo "$t" >>"$T/make.forced"
	echo "make: entering the $t stage"
	case "$t" in
	check-host) ;;
	sources)  # the kernel, and nothing else
		mkdir -p "$T/kernel/upstream" "$T/kernel/.gnupg"
		echo x >"$T/kernel/upstream/f" ;;
	kernel)
		mkdir -p "$U/work/kernel-src" "$U/work/kernel-obj" "$U/output/debs" "$U/output/kernel"
		for i in $(seq 1 50); do build_log kernel-build.log "  CC [M] line $i"; done
		head -c 200K /dev/zero >"$U/output/debs/linux-image-7.2.10-diting_7.2.10-52_arm64.deb"
		head -c 100K /dev/zero >"$U/output/kernel/Image-7.2.10-diting" ;;
	packages)
		mkdir -p "$U/output/debs"
		build_log device-pkg-build.log "dpkg-buildpackage: info: package device-xiaomi-diting"
		echo x >"$U/output/debs/device-xiaomi-diting_0.7.34_all.deb" ;;
	rootfs)
		mkdir -p "$U/work/build-chroot-trixie-arm64" "$U/work/rootfs" "$U/output"
		build_log modemmanager-build.log "  CC src/mm-base-modem"
		echo x >"$U/work/rootfs/f"
		echo x >"$U/work/build-chroot-trixie-arm64/f"
		head -c 300K /dev/zero >"$U/output/ubuntu-diting-rootfs-trixie-arm64.img" ;;
	sensors)
		mkdir -p "$U/work/build-chroot-trixie-arm64" "$U/output/debs"
		build_log sensors-build.log "dpkg-buildpackage: info: package iio-sensor-proxy"
		echo x >"$U/output/debs/libssc-diting_0.4.4+git20260909.54dd13e-1_arm64.deb"
		echo x >"$U/output/debs/iio-sensor-proxy_3.9-0diting1_arm64.deb" ;;
	libcamera)
		mkdir -p "$U/work/build-chroot-trixie-arm64" "$U/output/debs/libcamera"
		build_log libcamera-build.log "dpkg-buildpackage: info: package libcamera0.7"
		echo x >"$U/output/debs/libcamera/libcamera0.7_0.7.1-1~bpo13+1diting2_arm64.deb" ;;
	pipewire-libcamera)
		mkdir -p "$U/output/debs"
		build_log pipewire-libcamera-build.log "ninja: entering directory 'build'"
		echo x >"$U/output/debs/libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb" ;;
	public-release)
		n=ubuntu-diting-20261124
		r="$U/output/release/$n"
		mkdir -p "$r" "$U/work/rootfs-public"
		echo x >"$U/work/rootfs-public/f"
		head -c 1M /dev/urandom >"$r/rootfs.img"
		echo boot >"$r/boot.img"
		echo vendor_boot >"$r/vendor_boot.img"
		for f in flash-diting.sh INSTALL.md BUILD-INFO PACKAGES.tsv; do echo "$f" >"$r/$f"; done
		(cd "$r" && sha256sum boot.img vendor_boot.img rootfs.img flash-diting.sh >SHA256SUMS)
		head -c 200K /dev/urandom >"$U/output/release/$n.tar.xz.000"
		(cd "$U/output/release" && sha256sum "$n.tar.xz.000" >"$n.SHA256SUMS")
		head -c 300K /dev/zero >"$U/output/ubuntu-diting-rootfs-trixie-arm64-public.img" ;;
	owner-release)
		o="$U/output/owner"
		mkdir -p "$o" "$U/work/rootfs"
		head -c 400K /dev/urandom >"$o/rootfs.img"
		echo boot >"$o/boot.img"
		echo vendor_boot >"$o/vendor_boot.img"
		for f in BUILD-INFO PACKAGES.tsv; do echo "$f" >"$o/$f"; done ;;
	verify)
		echo "verify: 1 checks, all passed" >"$U/output/MANIFEST.txt"
		: >"$U/output/MANIFEST.sha256"
		: >"$U/output/rootfs-packages-trixie-public.tsv" ;;
	esac
	if [ "$t" = "${FAIL_STAGE:-}" ]; then
		build_log "$t-build.log" "building $t"
		build_log "$t-build.log" "error: simulated failure in $t"
		echo "stub make fails on $t" >&2
		exit 3
	fi
	if [ "$t" = "${SLEEP_STAGE:-}" ]; then sleep "${SLEEP_SECONDS:-3}"; fi
done
MK
cat > "$W/bin/docker" <<'DK'
#!/bin/bash
# Stand-in for docker: "run" executes the command on the host, with the bind
# mounts, the working directory and the environment translated to host paths.
case "${1:-}" in
save) echo "fake image archive of ${2:-}"; exit 0 ;;
image) echo "sha256:fake"; exit 0 ;;
info) exit 0 ;;
build) cat >/dev/null; exit 0 ;;	# add-ssh-key.sh builds its small image; this container has the tools
run) shift ;;
*) echo "stand-in docker: unsupported: $*" >&2; exit 9 ;;
esac
declare -A env mounts
wd=/ image="" opts=""
while [ $# -gt 0 ]; do
	case "$1" in
	--rm | --init | --privileged | --network=host | -i) opts="$opts $1"; shift ;;
	--network | --user) opts="$opts $1 $2"; shift 2 ;;
	-v) c="${2#*:}"; c="${c%:*}"; mounts["$c"]="${2%%:*}"; opts="$opts -v $2"; shift 2 ;;
	-w) wd="$2"; shift 2 ;;
	-e) env["${2%%=*}"]="${2#*=}"; shift 2 ;;
	-*) echo "stand-in docker: unsupported option: $1" >&2; exit 9 ;;
	*) image="$1"; shift; break ;;
	esac
done
case "$image" in "diting-builder:${REV:-}" | diting-add-key) ;; *) echo "stand-in docker: unexpected image: $image" >&2; exit 9 ;; esac	# REV is not set when add-ssh-key.sh is run straight
[ -z "$opts" ] || echo "docker options:$opts" >>"${TEST_TOP:?}/docker.log"
echo "docker run: stages=${env[STAGES]:-} args=[$*]" >>"${TEST_TOP:?}/docker.log"
map() {
	local p
	for p in "${!mounts[@]}"; do
		case "$1" in
		"$p") printf '%s' "${mounts[$p]}"; return ;;
		"$p"/*) printf '%s%s' "${mounts[$p]}" "${1#"$p"}"; return ;;
		esac
	done
	printf '%s' "$1"
}
wd="$(map "$wd")"
args=()
for a in "$@"; do args+=("$(map "$a")"); done
for k in "${!env[@]}"; do export "$k=$(map "${env[$k]}")"; done
if [ "${args[0]}" = cat ]; then echo "stub-package 1.0"; exit 0; fi
[ "${args[0]}" != bash ] || args=("${args[@]:1}")	# a command given to bash: -c …, or a script
cd "$wd" && exec bash "${args[@]}"
DK
chmod +x "$W/bin/"*

# ---------------------------------------------------------------- trees
# the stages of the driver (ci/build-fromzero.sh) by name; the release stage
# runs `make public-release`, the public half of `make release`, so the
# targets are not the names
STAGES="check-host sources kernel packages rootfs sensors libcamera release owner-release verify"
ALL="check-host sources kernel packages rootfs sensors libcamera pipewire-libcamera public-release owner-release verify"
new_tree() { # a tree like the repository, with the scripts under test
	local t="$W/t" u
	rm -rf "$t"
	u="$t/ubuntu-diting"
	mkdir -p "$u/ci" "$u/scripts" "$u/config" "$u/release" "$t/kernel/config" "$t/tools/src"
	cp "$SRC"/ubuntu-diting/ci/{build-fromzero.sh,run-stage.sh,run-pack.sh,pack-artifacts.sh,Dockerfile} "$u/ci/"
	# lib-cross.sh: cache_key hashes it, as every package's fingerprint does
	cp "$SRC"/ubuntu-diting/scripts/{lib.sh,lib-cross.sh} "$u/scripts/"
	cp "$SRC"/ubuntu-diting/release/{flash-diting.sh,add-ssh-key.sh} "$u/release/"
	cp "$SRC"/ubuntu-diting/config/{diting.conf,kernel.lock} "$u/config/"
	cp "$SRC"/kernel/config/diting.config "$t/kernel/config/"
	cp "$SRC/.gitignore" "$t/"
	git -C "$t" init -q
	git -C "$t" add -A
	git -C "$t" -c user.name=t -c user.email=t@t commit -qm "test tree"
	export TEST_TOP="$t" U="$u"
	: >"$t/make.log"
	: >"$t/make.forced"
	: >"$t/docker.log"
}
driver() { # driver [--env VAR=value]... -- [driver arguments]...
	local e=() a=()
	while [ "${1:-}" = --env ]; do e+=("$2"); shift 2; done
	[ "${1:-}" = -- ] && shift
	a=("$@")
	(cd "$TEST_TOP" && env PATH="$W/bin:$PATH" REV=test FROMZERO_LOGDIR="$W/logs" "${e[@]}" \
		"$TEST_TOP/ubuntu-diting/ci/build-fromzero.sh" "${a[@]}" >"$W/out.txt" 2>&1)
}
stage_step() { # stage_step [--resume] STAGES...: ci/run-stage.sh, as a step of the workflow
	local a=()
	if [ "${1:-}" = --resume ]; then a+=(--resume); shift; fi
	a+=("$@")
	(cd "$TEST_TOP" && env PATH="$W/bin:$PATH" REV=test "$TEST_TOP/ubuntu-diting/ci/run-stage.sh" "${a[@]}" >"$W/out.txt" 2>&1)
}
packer() { # ci/run-pack.sh
	rm -rf "$W/g"
	(cd "$TEST_TOP" && env PATH="$W/bin:$PATH" REV=test \
		"$TEST_TOP/ubuntu-diting/ci/run-pack.sh" "$W/g/stage" "$W/g/dest" >"$W/out.txt" 2>&1)
}
# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
made() { checkdesc="make ran exactly: $*"; check bash -c 'tr "\n" " " <"$1" | grep -qxF -- "$2"' _ "$TEST_TOP/make.log" "$(printf '%s ' "$@")"; }
# shellcheck disable=SC2086  # one word per stage
made_all() { made $ALL; }
status_ok() { checkdesc="status.tsv has '$1 0'"; check grep -P -q "^$1	0	" "$W/logs/status.tsv"; }
order() { # order TEXT...: the texts appear in this order in the output
	local n=0 i line
	for i in "$@"; do
		line="$(grep -nF -- "$i" "$W/out.txt" | head -1 | cut -d: -f1)"
		[ -n "$line" ] && [ "$line" -gt "$n" ] || return 1
		n="$line"
	done
}

echo "== 1. the driver, all stages in one call"
new_tree
driver
rc_is 0 "$?"
present "$W/logs/DONE"
made_all
checkdesc="status.tsv has ten lines, all 0"; check test "$(grep -c -P "	0	" "$W/logs/status.tsv")" = 10
expect "# all stages passed"
expect "make: entering the rootfs stage"
order "==> kernel: make kernel" "make: entering the kernel stage" "ok kernel" "==> packages: make packages"
expect "kernel-build.log: 50 lines"
order "==> release: make public-release" "ok release" "==> owner-release: FORCE_ROOTFS=1 make owner-release" "ok owner-release" "==> verify: make verify"
checkdesc="only the owner image's rootfs is built from zero (FORCE_ROOTFS on: $(tr '\n' ' ' <"$TEST_TOP/make.forced"))"
check test "$(cat "$TEST_TOP/make.forced")" = owner-release

echo "== 2. the driver, only some stages (a package for the phone)"
new_tree
driver --env "STAGES=sources packages verify"
rc_is 0 "$?"
made sources packages verify
absent "$W/logs/DONE"
expect "# these stages passed; not passed yet: check-host kernel rootfs sensors libcamera release owner-release"

echo "== 3. the driver, the build in parts, then resumed to the end"
new_tree
driver --env "STAGES=check-host sources kernel packages rootfs"
rc_is 0 "$?"
absent "$W/logs/DONE"
for s in sensors libcamera; do
	driver --env "STAGES=$s" -- --resume
	rc_is 0 "$?"
	absent "$W/logs/DONE"
done
expect "# these stages passed; not passed yet: release owner-release verify"
driver --env "STAGES=release owner-release verify" -- --resume
rc_is 0 "$?"
present "$W/logs/DONE"
made_all
for s in $STAGES; do status_ok "$s"; done

echo "== 4. the driver, a failed stage and the resume after it"
new_tree
driver --env "FAIL_STAGE=kernel" --env "STAGES=check-host sources kernel"
rc_not 0 "$?"
absent "$W/logs/DONE"
checkdesc="status.tsv records kernel with rc 3"; check grep -P -q "^kernel	3	" "$W/logs/status.tsv"
expect "# stopped at a failed stage"
expect "stub make fails on kernel"
expect "::error::stage kernel failed (rc=3,"
expect "--- last 40 lines of output/logs/kernel-build.log ---"
expect "error: simulated failure in kernel"
driver --env "STAGES=kernel" -- --resume
rc_is 0 "$?"
status_ok kernel
made check-host sources kernel kernel
checkdesc="the driver log keeps the failure"; check grep -q "FAILED kernel (rc=3" "$W/logs/driver.log"

echo "== 5. the driver: guards"
new_tree
driver --env "STAGES=nonsense"
rc_is 2 "$?"
expect "unknown stage 'nonsense'"
driver --env "FROMZERO_HEARTBEAT=0"
rc_is 2 "$?"
expect "FROMZERO_HEARTBEAT must be a number of seconds"
driver --env "STAGES=check-host kernel" # the kernel stage creates work/
rc_is 0 "$?"
driver --env "STAGES=sources" # no longer from zero, and no --resume: refused
rc_not 0 "$?"
expect "not a from-zero tree"
made check-host kernel
driver --env "STAGES=check-host kernel" -- --resume
rc_is 0 "$?"
expect "skip kernel (done)"
made check-host kernel

echo "== 6. the driver: progress lines while a stage runs"
new_tree
driver --env "FROMZERO_HEARTBEAT=1" --env "SLEEP_STAGE=kernel" --env "STAGES=check-host sources kernel"
rc_is 0 "$?"
expect "make: entering the kernel stage"
expect "[kernel: 0m,"
expect "kernel-build.log: 50 lines, last:   CC [M] line 50"
order "==> kernel: make kernel" "[kernel: 0m," "ok kernel"

echo "== 7. the driver: a cancelled run stops the stage"
new_tree
(
	cd "$TEST_TOP" && exec env PATH="$W/bin:$PATH" REV=test FROMZERO_LOGDIR="$W/logs" \
		FROMZERO_HEARTBEAT=1 SLEEP_STAGE=kernel SLEEP_SECONDS=40 "STAGES=check-host sources kernel" \
		"$TEST_TOP/ubuntu-diting/ci/build-fromzero.sh"
) >"$W/out.txt" 2>&1 &
pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
	grep -q "make: entering the kernel stage" "$W/out.txt" && break
	sleep 0.5
done
sleep 1
kill -TERM "$pid"
wait "$pid"
rc_is 130 "$?"
expect "cancelled while the stage 'kernel' was running"
sleep 1
checkdesc="the processes of the stage are gone"; check test -z "$(pgrep -f 'sleep 40' || true)"
absent "$W/logs/DONE"

echo "== 8. run-stage.sh: the build as steps"
new_tree
stage_step check-host sources
rc_is 0 "$?"
made check-host sources
expect "==> diting-builder:test on"
present "$U/output/fromzero/status.tsv"
stage_step --resume kernel
rc_is 0 "$?"
made check-host sources kernel
calls="$(sed -n 's/^docker run: stages=//p' "$TEST_TOP/docker.log" | tr '\n' ';')"
checkdesc="two calls: from zero, then with --resume"
check test "$calls" = "check-host sources args=[ci/build-fromzero.sh];kernel args=[ci/build-fromzero.sh --resume];"
stage_step kernel # not from zero any more, and no --resume
rc_not 0 "$?"
expect "not a from-zero tree"
made check-host sources kernel

echo "== 9. run-pack.sh: nothing to pack before the last stage, then the artifacts"
new_tree
stage_step check-host sources
packer
rc_not 0 "$?"
expect "not every stage passed"
checkdesc="nothing was packed"; check test -z "$(ls -A "$W/g/dest" 2>/dev/null || true)"
for s in kernel packages rootfs sensors libcamera release owner-release verify; do
	stage_step --resume "$s"
	rc_is 0 "$?"
done
made_all
present "$U/output/fromzero/DONE"
packer
rc_is 0 "$?"
checkdesc="the artifact directory verifies against its SHA256SUMS"
# shellcheck disable=SC2016  # $1 belongs to the inner shell
check bash -c 'cd "$1" && sha256sum -c --quiet SHA256SUMS' _ "$W/g/dest"
present "$W/g/dest/diting-builder-test.tar.zst"
checkdesc="the saved image is the zstd of what docker save wrote"
check test "$(zstd -dc "$W/g/dest/diting-builder-test.tar.zst")" = "fake image archive of diting-builder:test"
checkdesc="BUILD-INFO names the builder image"
check grep -q "^builder_image=diting-builder:test id=sha256:fake$" "$W/g/dest/BUILD-INFO"
checkdesc="builder-packages.tsv is what the image listed"; check test "$(cat "$W/g/dest/builder-packages.tsv")" = "stub-package 1.0"
noexpect "local_change="
# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
xz_of() { checkdesc="$3 is the xz of ${1#"$U/"}"; check bash -c 'xz -dc "$2" | cmp -s - "$1"' _ "$1" "$2" "$3"; }
xz_of "$U/output/release/ubuntu-diting-20261124/rootfs.img" "$W/g/dest/rootfs.img.xz.000" "rootfs.img.xz.000"
for f in boot.img vendor_boot.img BUILD-INFO PACKAGES.tsv flash-diting.sh; do
	present "$W/g/dest/owner/$f"
done
# The key goes in on the machine the artifact is downloaded to: the workflow
# does not ship release/add-ssh-key.sh (section 11: nor name it).
absent "$W/g/dest/owner/add-ssh-key.sh"
xz_of "$U/output/owner/rootfs.img" "$W/g/dest/owner/rootfs.img.xz.000" "owner/rootfs.img.xz.000"
absent "$W/g/dest/owner/rootfs.img.xz.001"
checkdesc="owner/ verifies against the SHA256SUMS of its own"
# shellcheck disable=SC2016  # $1 belongs to the inner shell
check bash -c 'cd "$1" && sha256sum -c --quiet SHA256SUMS' _ "$W/g/dest/owner"
checkdesc="SHA256SUMS of the artifact has no owner/ line: it would fail where owner/ is not"
# shellcheck disable=SC2016  # $1 belongs to the inner shell
check bash -c '! grep -q "^owner/" "$1"' _ "$W/g/dest/SHA256SUMS"
checkdesc="the owner's flash script is the release one"
check cmp -s "$W/g/dest/owner/flash-diting.sh" "$SRC/ubuntu-diting/release/flash-diting.sh"
rm -rf "$U/output/owner"
checkdesc="pack-artifacts.sh without the owner image is refused"
# shellcheck disable=SC2016  # $1, $2 and $3 belong to the inner shell
check bash -c '! DITING_NOTHP=0 bash "$1" "$2" 2>"$3"' _ "$U/ci/pack-artifacts.sh" "$W/g/dest2" "$W/out.txt"
expect "no owner image"
absent "$W/g/dest2/owner"
absent "$W/g/dest2/rootfs.img.xz.000"

echo "== 10. ci/lint.sh on the real tree (the lint job's command)"
(cd "$SRC" && bash "$SRC/ubuntu-diting/ci/lint.sh" >"$W/out.txt" 2>&1)
rc=$?
rc_is 0 "$rc"
[ "$rc" = 0 ] || cat "$W/out.txt" >&2
checkdesc="shellcheck is the one of the image"
check test "$(shellcheck --version | sed -n 's/^version: //p')" = 0.10.0
# Not the generated trees of .gitignore: on a checkout that has built
# already they hold the kernel source with its thousands of scripts, which
# took this scan from seconds to a quarter of an hour.
(cd "$SRC" && grep -rIlE '^#!([^ ]*/)?(env +)?(ba|da|k)?sh( |$)' --exclude-dir=.git \
	--exclude-dir=upstream --exclude-dir=references --exclude-dir=build --exclude-dir=.gnupg \
	--exclude-dir=device-data --exclude-dir=venv --exclude-dir=work --exclude-dir=output . | sort |
	xargs shellcheck -x -S error -f gcc 2>/dev/null | grep " error: " | cut -d: -f1 | sort | uniq -c) >"$W/outside.txt"
echo "     error-level shellcheck findings in the whole tree (lint.sh covers a part of it):"
sed 's/^/       /' "$W/outside.txt"

echo "== 11. the workflow: scripts that exist, stages in order"
WF="$SRC/.github/workflows/build.yml"
# The scripts a run step names are relative to the root of the checkout, not
# to ubuntu-diting/. The first run of the workflow stopped in no time on
# ci/run-on-github.sh, which is ubuntu-diting/ci/run-on-github.sh.
bad_paths="$(grep -oE '[A-Za-z0-9_./$-]+\.sh\b' "$WF" | sort -u | grep -v '\$' |
	while read -r p; do
		if [ ! -e "$SRC/$p" ]; then echo "$p (missing)"
		elif [ ! -x "$SRC/$p" ]; then echo "$p (not executable)"; fi
	done)"
checkdesc="every script path in build.yml exists and is executable (bad: ${bad_paths:-none})"
check test -z "$bad_paths"
echo "     script paths in build.yml: $(grep -oE '[A-Za-z0-9_./$-]+\.sh\b' "$WF" | sort -u | tr '\n' ' ')"
# One step per stage, the ten of them in order, --resume from the second on.
calls="$(grep -E '^[[:space:]]+run: .*ci/run-stage\.sh' "$WF" | sed -E 's/^[[:space:]]+run: [^ ]*run-stage\.sh[[:space:]]*//' | tr '\n' ';')"
expected="check-host sources;"
for s in kernel packages rootfs sensors libcamera release owner-release verify; do expected="$expected--resume $s;"; done
checkdesc="the ten stages, one step each, in order, --resume after the first (got: $calls)"
check test "$calls" = "$expected"
checkdesc="the workflow packs once, with run-pack.sh"; check test "$(grep -c 'ci/run-pack\.sh' "$WF")" -eq 1
checkdesc="the owner image is uploaded as an artifact of its own"
# shellcheck disable=SC2016  # ${{ env.REV }} is the workflow's expression, not the shell's
check grep -qx '          name: diting-${{ env.REV }}-owner' "$WF"
# Putting the key in is a local step after the download: the workflow does
# not run the script, so it does not name it either.
checkdesc="the workflow does not name add-ssh-key.sh"
if grep -q 'add-ssh-key' "$WF"; then bad "$checkdesc"; else ok "$checkdesc"; fi

echo "== 12. release/add-ssh-key.sh: its part for the container, on small images made here"
# This container has the tools of the image add-ssh-key.sh builds (e2fsprogs,
# android-sdk-libsparse-utils, xz-utils) and no docker. The part that runs in
# the container (--inside) runs here, for real, on small ext4 images; the part
# for the host runs with the docker stand-in, which plays the container by
# running the command as it is. As any user: the owners the small images
# start with want root or uid 1000, and the script sets its own either way.
new_tree
# Three keys made for these tests; the private halves were thrown away.
KEY1='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJac11WmIZewZIskiOqj6NASt8ynMEK+o5QyFlNNSapQ ci-test-key-1'
KEY2='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA8/i3NTWW1gV4CRtVC3+2r+PhzmoLjLQrZFRo3US7Y0 ci-test-key-2'
KEY3='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDSaUCdShXWGnjQzJwSSVfsrscUZQKYs/2BUYzUiwrW9 ci-test-key-3'
K="$W/k"; rm -rf "$K"
# Called with --inside straight, DEST has to be there: in the script it is the host part that makes it.
mkdir -p "$K/keys" "$K/a/flash" "$K/c/flash" "$K/d/flash" "$K/e/flash"
printf '%s\n' "$KEY2" >"$K/keys/k2.pub"; printf '%s\n' "$KEY3" >"$K/keys/k3.pub"
add="$U/release/add-ssh-key.sh"
plain() { sed 's/\x1b\[[0-9;]*m//g' "$1"; }
small_image() { # small_image DIR ssh|nossh [ACCOUNT]: a 16 MB ext4 image with that account (1000; ubuntu as the images had until 2026-11-28), as the sparse DIR/src/rootfs.img
	local u="${3:-ubuntu}"
	mkdir -p "$1/root/etc" "$1/root/home/$u" "$1/src"
	printf 'root:x:0:0:root:/root:/bin/bash\n%s:x:1000:1000::/home/%s:/bin/bash\n' "$u" "$u" >"$1/root/etc/passwd"
	printf 'root:x:0:\n%s:x:1000:\n' "$u" >"$1/root/etc/group"
	printf 'root:*:20000:0:99999:7:::\n%s:!:20000:0:99999:7:::\n' "$u" >"$1/root/etc/shadow"
	printf 'KERNEL_RELEASE=test\nBUILD_DATE=test\n' >"$1/root/etc/diting-build"
	if [ "$2" = ssh ]; then
		mkdir -p "$1/root/home/$u/.ssh"
		printf '%s\n' "$KEY1" >"$1/root/home/$u/.ssh/authorized_keys"
		chown 1000:1000 "$1/root/home/$u/.ssh" "$1/root/home/$u/.ssh/authorized_keys" 2>/dev/null || true
		chmod 700 "$1/root/home/$u/.ssh"; chmod 600 "$1/root/home/$u/.ssh/authorized_keys"
	fi
	chown 1000:1000 "$1/root/home/$u" 2>/dev/null || true; chmod 750 "$1/root/home/$u"
	truncate -s 16M "$1/ext4.img"
	mkfs.ext4 -q -F -b 4096 -d "$1/root" "$1/ext4.img"
	img2simg "$1/ext4.img" "$1/src/rootfs.img"
	for f in boot.img vendor_boot.img flash-diting.sh; do echo "$f" >"$1/src/$f"; done
	chmod 755 "$1/src/flash-diting.sh"
	(cd "$1/src" && sha256sum boot.img vendor_boot.img rootfs.img flash-diting.sh >SHA256SUMS)
}
fs() { debugfs -R "$1" "$2" 2>/dev/null; }	# kept in variables by the callers: under pipefail, `cmd | grep -q` fails when cmd is still writing
keys_of() { fs "cat /home/${2:-ubuntu}/.ssh/authorized_keys" "$1"; }
mode_of() { awk '/^Inode:/{for (i = 1; i < NF; i++) if ($i == "Mode:") print $(i + 1)}'; }
own_of() { awk '/^User:/{print $2, $4}'; }
inode_is() { # inode_is RAW PATH TYPE MODE UID GID: this type, this mode, this owner
	local st; st="$(fs "stat $2" "$1")"
	[[ "$st" == *"Type: $3"* ]] && [ "$(mode_of <<<"$st")" = "$4" ] && [ "$(own_of <<<"$st")" = "$5 $6" ]
}
five="SHA256SUMS boot.img flash-diting.sh rootfs.img vendor_boot.img "
verifies() { (cd "$1" && sha256sum -c --ignore-missing --quiet SHA256SUMS); }

echo "-- a. the owner image as the CI artifact ships it (xz parts): one key in it, one new"
small_image "$K/a" ssh
mkdir -p "$K/a/parts"; (cd "$K/a/src" && cp boot.img vendor_boot.img flash-diting.sh "$K/a/parts/" && xz -T0 -c rootfs.img | split -b 100k -d -a 3 - "$K/a/parts/rootfs.img.xz.")
(cd "$K/a/parts" && sha256sum boot.img vendor_boot.img rootfs.img.xz.* flash-diting.sh >SHA256SUMS)
printf '%s\n' "$KEY2" | bash "$add" --inside ubuntu "$K/a/parts" "$K/a/flash" >"$W/out.txt" 2>&1
rc_is 0 "$?"
simg2img "$K/a/flash/rootfs.img" "$K/a/check.raw" 2>/dev/null
checkdesc="authorized_keys: the key of the image, then the new one"; check test "$(keys_of "$K/a/check.raw")" = "$(printf '%s\n%s' "$KEY1" "$KEY2")"
checkdesc="authorized_keys in the image is a regular file, 0600, 1000:1000"; check inode_is "$K/a/check.raw" /home/ubuntu/.ssh/authorized_keys regular 0600 1000 1000
checkdesc=".ssh in the image is a directory, 0700, 1000:1000"; check inode_is "$K/a/check.raw" /home/ubuntu/.ssh directory 0700 1000 1000
checkdesc="the changed image is a clean ext4 filesystem"
# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
check bash -c 'e2fsck -fn "$1" >/dev/null 2>&1' _ "$K/a/check.raw"
checkdesc="the flash directory has exactly the five files"
check test "$(cd "$K/a/flash" && find . -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | tr '\n' ' ')" = "$five"
checkdesc="the flash directory verifies against its SHA256SUMS"; check verifies "$K/a/flash"
checkdesc="the summary line"; check plain "$W/out.txt" | grep -q '1 key(s) put in, 0 already there; authorized_keys has 2'
checkdesc="it says the account has no password"; check grep -q "has no password" "$W/out.txt"

echo "-- b. the part for the host, on the directory that was made: three keys, the source as it was"
n="$(grep -c '^docker run' "$TEST_TOP/docker.log" 2>/dev/null || true)"
# --user ubuntu: that image is from before 2026-11-29 (e. is the default)
(cd "$K/a/flash" && printf '%s\n' "$KEY3" "$KEY2" | env PATH="$W/bin:$PATH" bash "$add" --user ubuntu "$K/a/flash2" "$K/keys/k3.pub" "$K/keys/k2.pub") >"$W/out.txt" 2>&1
rc_is 0 "$?"
simg2img "$K/a/flash2/rootfs.img" "$K/a/check2.raw" 2>/dev/null
checkdesc="authorized_keys: three keys, the one that was there not repeated"; check test "$(keys_of "$K/a/check2.raw")" = "$(printf '%s\n%s\n%s' "$KEY1" "$KEY2" "$KEY3")"
checkdesc="the summary line"; check plain "$W/out.txt" | grep -q '1 key(s) put in, 1 already there; authorized_keys has 3'
checkdesc="the source still has its five files and verifies"
# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
check bash -c 'cd "$1" && [ "$(find . -mindepth 1 -maxdepth 1 -printf "%f\n" | LC_ALL=C sort | tr "\n" " ")" = "$2" ] && sha256sum -c --ignore-missing --quiet SHA256SUMS' _ "$K/a/flash" "$five"
checkdesc="the second flash directory verifies"; check verifies "$K/a/flash2"
checkdesc="two containers were asked for: the probe and the work"
check test "$(grep -c '^docker run' "$TEST_TOP/docker.log")" = "$((n + 2))"
checkdesc="the working container: no network, the user, read-only but /out"
check grep -qF -- "--rm -i --network none --user $(id -u):$(id -g) -v $K/a/flash:/src:ro -v $K/a/flash2:/out -v $U/release:/tool:ro" "$TEST_TOP/docker.log"
checkdesc="nothing privileged was asked for"
# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
check bash -c '! grep -q -- "--privileged" "$1"' _ "$TEST_TOP/docker.log"

echo "-- c. an image whose user has no .ssh yet"
small_image "$K/c" nossh
printf '%s\n' "$KEY2" | bash "$add" --inside ubuntu "$K/c/src" "$K/c/flash" >"$W/out.txt" 2>&1
rc_is 0 "$?"
simg2img "$K/c/flash/rootfs.img" "$K/c/check.raw" 2>/dev/null
checkdesc="authorized_keys was made, with the key in it"; check test "$(keys_of "$K/c/check.raw")" = "$KEY2"
checkdesc=".ssh was made: a directory, 0700, 1000:1000"; check inode_is "$K/c/check.raw" /home/ubuntu/.ssh directory 0700 1000 1000
checkdesc="authorized_keys: a regular file, 0600, 1000:1000"; check inode_is "$K/c/check.raw" /home/ubuntu/.ssh/authorized_keys regular 0600 1000 1000
checkdesc="the changed image is a clean ext4 filesystem"
# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
check bash -c 'e2fsck -fn "$1" >/dev/null 2>&1' _ "$K/c/check.raw"
expect "making /home/ubuntu/.ssh"

echo "-- d. refused, and nothing of the image changed"
n="$(grep -c '^docker run' "$TEST_TOP/docker.log" 2>/dev/null || true)"
printf 'ssh-ed25519 AAAA not-a-key\n' >"$K/keys/junk.pub"
(cd "$K/c/src" && env PATH="$W/bin:$PATH" bash "$add" "$K/flash-x" "$K/keys/junk.pub") >"$W/out.txt" 2>&1
rc_not 0 "$?"
expect "not a public key line"
checkdesc="no container was asked for"; check test "$(grep -c '^docker run' "$TEST_TOP/docker.log")" = "$n"
absent "$K/flash-x"
small_image "$K/d" ssh; echo changed >>"$K/d/src/boot.img"
printf '%s\n' "$KEY2" | bash "$add" --inside ubuntu "$K/d/src" "$K/d/flash" >"$W/out.txt" 2>&1
rc_not 0 "$?"
expect "does not match its SHA256SUMS: download it again"
absent "$K/d/flash/rootfs.img"
printf '%s\n' "$KEY2" | bash "$add" --inside nosuch "$K/c/src" "$K/e/flash" >"$W/out.txt" 2>&1
rc_not 0 "$?"
expect "no user 'nosuch' in the image"
echo "-- e. the account of the images is debian since 2026-11-29, and the default of the script follows"
small_image "$K/e" nossh debian
printf '%s\n' "$KEY2" | bash "$add" --inside debian "$K/e/src" "$K/e/flash" >"$W/out.txt" 2>&1
rc_is 0 "$?"
simg2img "$K/e/flash/rootfs.img" "$K/e/check.raw" 2>/dev/null
checkdesc="with debian named: the key goes into its home"
check test "$(keys_of "$K/e/check.raw" debian)" = "$KEY2"
checkdesc="the account is still without a password"
c="$(fs 'cat /etc/shadow' "$K/e/check.raw")"
grep -q "^debian:!" <<<"$c"
n="$(grep -c '^docker run' "$TEST_TOP/docker.log" 2>/dev/null || true)"
(cd "$K/e/flash" && printf '%s\n' "$KEY3" | env PATH="$W/bin:$PATH" REV=test bash "$add" "$K/e/flash2" "$K/keys/k3.pub") >"$W/out.txt" 2>&1
rc_is 0 "$?"
simg2img "$K/e/flash2/rootfs.img" "$K/e/check2.raw" 2>/dev/null
checkdesc="without --user: the default is debian, and the key goes there"
check test "$(keys_of "$K/e/check2.raw" debian)" = "$(printf '%s\n%s' "$KEY2" "$KEY3")"
checkdesc="the working container was given that account (two are asked for: the probe and the work)"
check test "$(grep -c -- '--inside debian /src /out' "$TEST_TOP/docker.log")" = 1 && test "$(grep -c '^docker run' "$TEST_TOP/docker.log")" = "$((n + 2))"
printf '%s\n' "$KEY2" | bash "$add" --inside ubuntu "$K/e/src" "$K/e/flash" >"$W/out.txt" 2>&1
rc_not 0 "$?"
expect "no user 'ubuntu' in the image"
rm -rf "$K"

echo "== 13. sources: the kernel alone by make sources, a tree when it is needed"
# Two trees on disk stand in for the remote ones: one with two commits, the
# pinned one first, and one of another history.
R="$W/remotes"
rm -rf "$R"
mkdir -p "$R/input" "$R/other"
git -C "$R/input" init -q
git -C "$R/input" config uploadpack.allowFilter true
echo one >"$R/input/f"
git -C "$R/input" add f
git -C "$R/input" -c user.name=t -c user.email=t@t commit -qm one
one="$(git -C "$R/input" rev-parse HEAD)"
echo two >"$R/input/f"
git -C "$R/input" -c user.name=t -c user.email=t@t commit -qam two
git -C "$R/other" init -q
echo other >"$R/other/f"
git -C "$R/other" add f
git -C "$R/other" -c user.name=t -c user.email=t@t commit -qm other
new_tree
S="$TEST_TOP/ubuntu-diting/scripts"
# lib.sh under test is the one in the tree; DITING_NOTHP=0 keeps it from
# putting the command under its no-THP wrapper. $S, $R and $one are expanded
# by the inner shell, which has them in its environment.
# shellcheck disable=SC2016
LIB='. "$S/lib.sh";'
(cd "$TEST_TOP" && S="$S" DITING_NOTHP=0 bash -c "$LIB need_ref t-input 'file://$R/input' $one" >"$W/out.txt" 2>&1)
rc_is 0 "$?"
expect "cloning t-input"
checkdesc="need_ref: the tree is at the pinned commit, an older one than the clone's own head"
check test "$(git -C "$TEST_TOP/references/t-input" rev-parse HEAD)" = "$one"
checkdesc="need_ref: with that commit's file"
check test "$(cat "$TEST_TOP/references/t-input/f")" = one
(cd "$TEST_TOP" && S="$S" DITING_NOTHP=0 bash -c "$LIB need_ref t-input 'file://$R/input' $one" >"$W/out.txt" 2>&1)
rc_is 0 "$?"
noexpect "cloning"
checkdesc="need_ref: a tree that is there is left alone"
check test "$(git -C "$TEST_TOP/references/t-input" rev-parse HEAD)" = "$one"
# A checkout made by hand, on another commit, is put on the pinned one.
git clone -q "file://$R/input" "$TEST_TOP/references/t-hand"
checkdesc="made by hand: on the newer commit"
check test "$(git -C "$TEST_TOP/references/t-hand" rev-parse HEAD)" != "$one"
(cd "$TEST_TOP" && S="$S" DITING_NOTHP=0 bash -c "$LIB need_ref t-hand 'file://$R/input' $one" >"$W/out.txt" 2>&1)
rc_is 0 "$?"
noexpect "cloning"
checkdesc="need_ref: an existing checkout is put on the pinned commit"
check test "$(git -C "$TEST_TOP/references/t-hand" rev-parse HEAD)" = "$one"
# have_ref needs the commit to be there, not to be checked out.
(cd "$TEST_TOP" && S="$S" DITING_NOTHP=0 bash -c "$LIB have_ref t-arch 'file://$R/input' $one" >"$W/out.txt" 2>&1)
rc_is 0 "$?"
checkdesc="have_ref: the tree stays on the commit the clone made"
check test "$(git -C "$TEST_TOP/references/t-arch" rev-parse HEAD)" != "$one"
# A tree of another history does not have the commit: said, and not used.
(cd "$TEST_TOP" && S="$S" DITING_NOTHP=0 bash -c "$LIB need_ref t-other 'file://$R/other' $one" >"$W/out.txt" 2>&1)
rc_not 0 "$?"
expect "has no commit"
# The command line: a tree by name, the names, and nothing fetched for a wrong call.
cp "$SRC"/ubuntu-diting/scripts/fetch-sources.sh "$S/"
(cd "$TEST_TOP" && DITING_NOTHP=0 bash "$S/fetch-sources.sh" --ref nosuchtree >"$W/out.txt" 2>&1)
rc_not 0 "$?"
expect "no source named nosuchtree"
absent "$TEST_TOP/kernel/upstream"
(cd "$TEST_TOP" && DITING_NOTHP=0 bash "$S/fetch-sources.sh" --ref >"$W/out.txt" 2>&1)
rc_not 0 "$?"
expect "usage: fetch-sources.sh"
(cd "$TEST_TOP" && DITING_NOTHP=0 bash "$S/fetch-sources.sh" --help >"$W/out.txt" 2>&1)
rc_is 0 "$?"
# seven trees that are only read and eleven that a build needs (nvtop and
# libqcnpuperf since 2026-11-29). It was seventeen while libva-v4l2-stateful
# was among them (kept for snap Chromium; gone from this branch with the snap).
checkdesc="the names of the seven trees that are only read and of the eleven a build needs"
check test "$(grep -cE '^[a-z0-9-]+$' "$W/out.txt")" -eq 18
# What the requirement comes down to, where it is written down.
F="$SRC/ubuntu-diting/scripts/fetch-sources.sh"
checkdesc="fetch-sources.sh without an argument fetches the kernel and nothing else"
check grep -qE '^	"" \| --kernel-only\) fetch_kernel ;;' "$F"
checkdesc="the Makefile says so"
check grep -q '^## sources *fetch the locked kernel only' "$SRC/ubuntu-diting/Makefile"
checkdesc="no build script sends anyone to make sources any more"
if grep -l '(make sources)' "$SRC"/ubuntu-diting/scripts/build-*.sh >/dev/null 2>&1; then bad "$checkdesc"; else ok "$checkdesc"; fi
checkdesc="every tree a build asks for is one fetch-sources.sh knows"
missing=""
for n in $(grep -hoE '^(need_ref|have_ref) [a-z0-9-]+' "$SRC"/ubuntu-diting/scripts/build-*.sh | cut -d' ' -f2 | sort -u); do
	grep -qx "$n" "$W/out.txt" || missing="$missing $n"
done
check test -z "$missing"
rm -rf "$R"

echo
echo "== 14. the helper of Cellular Settings that writes /etc/diting/modem-mode"
# The file is sourced as shell code, by root, once a minute: --check must
# accept what diting-modem-setup reads and nothing else. --check writes
# nothing and runs as anyone; the writing itself is tried on the phone.
H="$SRC/ubuntu-diting/packages/cellular-settings/src/cellular-settings-write-modem-mode"
good='allowed="3g|4g|5g"
preferred="5g"
usage="data"
service_domain="ps-only"'
printf '%s\n' "$good" | sh "$H" --check >"$W/out.txt" 2>"$W/err.txt"
rc_is 0 "$?"
checkdesc="--check prints a good file back as it is"
check test "$(cat "$W/out.txt")" = "$good"
checkdesc="--check says nothing of a good file"
check test ! -s "$W/err.txt"
rm -f "$W/err.txt"
refused() { # refused <what> <file>: --check exits with 1 and prints nothing of the file
	checkdesc="--check refuses: $1"
	if printf '%s\n' "$2" | sh "$H" --check >"$W/out.txt" 2>&1; then bad "$checkdesc"; else ok "$checkdesc"; fi
	expect "cellular-settings-write-modem-mode:"
}
refused "an empty file" ""
refused "a command substitution" 'allowed="$(id)"'
refused "a variable the script does not read" 'allowed="4g"
evil="x"'
refused "a value without quotes" 'allowed=4g'
refused "a technology the script does not know" 'allowed="4g|6g"'
refused "a hyphen inside a technology" 'allowed="4-g"'
refused "a preferred technology that is not allowed" 'allowed="4g"
preferred="5g"'
refused "a technology twice" 'allowed="4g|4g"'
refused "an empty technology" 'allowed="4g||5g"'
refused "allowed given twice" 'allowed="4g"
allowed="5g"'
refused "no allowed at all" 'usage="data"'
refused "two assignments on one line" 'allowed="4g" usage="data"'
refused "a second command on the line" 'allowed="4g"; id'
refused "a usage that is no word of the script" 'allowed="4g"
usage="data|voice"'
refused "a service domain that is no word of the script" 'allowed="4g"
service_domain="ps"'
refused "a line that is not ASCII" '# 中文'
refused "a carriage return" $'allowed="4g"\r'
for d in cs-only ps-only cs-ps cs-attach ps-detach; do
	printf 'allowed="4g"\nservice_domain="%s"\n' "$d" | sh "$H" --check >/dev/null 2>&1
	checkdesc="--check accepts service_domain=\"$d\""
	rc_is 0 "$?"
done
if [ "$(id -u)" != 0 ]; then
	printf '%s\n' "$good" | sh "$H" >"$W/out.txt" 2>&1
	rc_not 0 "$?"
	expect "not root"
	sh "$H" --delete >"$W/out.txt" 2>&1
	rc_not 0 "$?"
	expect "not root"
fi

echo
echo "== 15. build-cellular-settings.sh: which way it builds, by where it runs"
# Three hosts run the script: its own image, a host with docker, and the
# builder of the from-zero build, which has neither. The image is tried on
# the phone; these two are tried here, with stand-ins for docker and for
# the chroot library, which must not run here (it would debootstrap). The
# third way was first run on 2026-11-27, and died on the way:
# "DOCKER: unbound variable" before the chroot, in a tree without docker.
new_tree
cp "$SRC"/ubuntu-diting/scripts/build-cellular-settings.sh "$U/scripts/"
cp "$SRC"/ubuntu-diting/config/packages-cellular-settings.list "$U/config/"
# the package's directory as the fingerprint reads it (section 19 is about
# that; here the cache is off, and only the files have to be there)
mkdir -p "$U/packages/cellular-settings"/{debian,po,data,src}
echo x >"$U/packages/cellular-settings/Cargo.toml"
echo x >"$U/packages/cellular-settings/Cargo.lock"
cat >"$U/scripts/lib-buildd.sh" <<'LB'
# Stand-in for the chroot library: records what it is asked for, and on a
# host that is not arm64 takes the cross way, as the real one does
CH=stand-in
TRIPLET_RUST=aarch64-unknown-linux-gnu
cross=""
buildd_setup() {
	echo "buildd_setup $*" >>"${TEST_TOP:?}/buildd.log"
	if [ "${1:-}" = cross ] && [ "$(dpkg --print-architecture 2>/dev/null || uname -m)" != arm64 ] &&
		[ "${DITING_CROSS:-1}" = 1 ]; then cross=1; fi
}
buildd_from_backports() { echo "buildd_from_backports $*" >>"${TEST_TOP:?}/buildd.log"; }
buildd_rust_target() { echo "buildd_rust_target" >>"${TEST_TOP:?}/buildd.log"; }
inch() {
	echo "inch $*" >>"${TEST_TOP:?}/buildd.log"
	# file, as the script reads the binary: an arm64 one, or with TEST_FILE
	# something else
	[ "${1:-}" != file ] || echo "binary: ELF 64-bit LSB executable, $( [ -n "${TEST_FILE:-}" ] && echo x86-64 || echo 'ARM aarch64' )"
}
buildd_build() {
	echo "buildd_build $*" >>"${TEST_TOP:?}/buildd.log"
	mkdir -p "$TEST_TOP/ubuntu-diting/output/debs"
	echo stand-in >"$TEST_TOP/ubuntu-diting/output/debs/cellular-settings_0.1.1_arm64.deb"
}
LB
cat >"$U/ci/cellular-settings.sh" <<'CS'
#!/bin/bash
echo "cellular-settings.sh $*" >>"${TEST_TOP:?}/driver.log"
CS
chmod +x "$U/ci/cellular-settings.sh"
: >"$TEST_TOP/buildd.log"
: >"$TEST_TOP/driver.log"
words="$(sed 's/#.*//' "$SRC/ubuntu-diting/config/packages-cellular-settings.list" | tr -s ' \t' '\n' | grep . | tr '\n' ' ')"
words="${words% }"
# a PATH with the tools the scripts need up to that point, and no docker
# (the host's may be anywhere in its PATH)
mkdir -p "$W/nodocker"
for t in bash dirname sed tr uname nproc cp rm mkdir grep find sort xargs sha256sum cut date; do
	p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$W/nodocker/$t"
done
# These runs are about which way the script takes, run after run with the
# same inputs: the fingerprint cache (section 19) is off in them.
cellular() { # cellular [--env VAR=value]...: the script, in the throwaway tree
	local e=() a=()
	while [ "${1:-}" = --env ]; do e+=("$2"); shift 2; done
	(cd "$TEST_TOP" && env PATH="$W/nodocker" DITING_CACHE=0 "${e[@]}" \
		"$TEST_TOP/ubuntu-diting/scripts/build-cellular-settings.sh" >"$W/out.txt" 2>&1)
}
# the arm64 chroot: the way of an arm64 host, and of any host with DITING_CROSS=0
emulated="$(printf '%s\n' "buildd_setup cross" "buildd_from_backports rustc cargo" buildd_rust_target \
	"buildd_build $U/work/cellular-settings-pkg cellular-settings $words")"
# on a host of another architecture: cross-built, with the Rust standard
# library of the target; the libraries are the target's, named by debian/control
crossway="$(printf '%s\n' "buildd_setup cross" "buildd_from_backports rustc cargo" buildd_rust_target \
	"inch apt-get -y -q install --no-install-recommends ca-certificates file" \
	"buildd_build $U/work/cellular-settings-pkg cellular-settings" \
	"inch file /build/cellular-settings/target/aarch64-unknown-linux-gnu/release/cellular-settings")"
way_of_host() { # the way the host takes: emulated on arm64, cross elsewhere
	if [ "$(uname -m)" = aarch64 ]; then printf '%s\n' "$emulated"; else printf '%s\n' "$crossway"; fi
}
cellular
rc_is 0 "$?"
checkdesc="without docker and without \$DOCKER: the chroot of the host's way, rustc and cargo from backports"
check cmp -s <(way_of_host) "$TEST_TOP/buildd.log"
noexpect "unbound variable"
present "$U/work/cellular-settings-pkg/Cargo.toml"
checkdesc="without docker: the container driver is not run"
check test ! -s "$TEST_TOP/driver.log"
: >"$TEST_TOP/buildd.log"
cellular --env "DOCKER=sudo -n docker"
rc_is 0 "$?"
checkdesc="with \$DOCKER naming a docker that is not there: the chroot all the same, backports included"
check cmp -s <(way_of_host) "$TEST_TOP/buildd.log"
noexpect "unbound variable"
: >"$TEST_TOP/buildd.log"
cellular --env "DITING_CROSS=0"
rc_is 0 "$?"
checkdesc="DITING_CROSS=0: the arm64 chroot's way on any host, the words of the list included"
check cmp -s <(printf '%s\n' "$emulated") "$TEST_TOP/buildd.log"
noexpect "unbound variable"
if [ "$(uname -m)" != aarch64 ]; then
	: >"$TEST_TOP/buildd.log"
	cellular --env "TEST_FILE=x86"
	rc_not 0 "$?"
	checkdesc="cross-built: a binary that is not arm64 stops the script"
	expect "not an arm64 executable"
fi
: >"$TEST_TOP/buildd.log"
(cd "$TEST_TOP" && env PATH="$W/bin:$W/nodocker" \
	"$TEST_TOP/ubuntu-diting/scripts/build-cellular-settings.sh" >"$W/out.txt" 2>&1)
rc_is 0 "$?"
printf 'cellular-settings.sh build\ncellular-settings.sh up\ncellular-settings.sh once make cellular-settings\n' >"$W/want.txt"
checkdesc="with docker: its container is built, started, and builds in tmux there"
check cmp -s "$W/want.txt" "$TEST_TOP/driver.log"
checkdesc="with docker: nothing is asked of the chroot"
check test ! -s "$TEST_TOP/buildd.log"
rm -rf "$W/nodocker"

echo
echo "== 16. lib.sh: stamp, stamp_last and image_usage (the timing of build-rootfs.sh)"
# In a shell of their own: lib.sh sets -euo pipefail, which is not for this one.
# With cc on the PATH lib.sh builds the nothp tool of tools/src into work/
# (scripts/lib.sh): the test tree has to have its source, or lib.sh dies there.
new_tree
cp "$SRC"/tools/src/nothp.c "$TEST_TOP/tools/src/"
libs() { bash -c '. "$1/ubuntu-diting/scripts/lib.sh" 2>/dev/null; shift; "$@"' _ "$TEST_TOP" "$@"; }
out="$({ printf 'a\nb\n'; sleep 1; printf 'last'; } | libs stamp)"
checkdesc="stamp: each line with the seconds since the script started, the last one without its newline kept"
# shellcheck disable=SC2016  # $1 belongs to the inner shell
check bash -c 'n="$(printf "%s\n" "$1" | head -1 | sed -E "s/^\[ *([0-9]+)s\].*/\1/")" && [[ $1 == "[     ${n}s] a
[     ${n}s] b
[     $((n + 1))s] last" ]]' _ "$out"
bash -c '. "$1/ubuntu-diting/scripts/lib.sh" 2>/dev/null; false | stamp' _ "$TEST_TOP"
rc_is 1 "$?"
checkdesc="a failed command through stamp fails the pipeline (pipefail)"
printf '[     3s] Get:1 http://deb.debian.org/debian trixie/main arm64 x 1 [1 kB]\n[    10s] Fetched 1 kB in 1s [1 kB/s]\n[    20s] Unpacking x (1) ...\n[    30s] Setting up x (1) ...\n' >"$W/stamped.txt"
checkdesc="stamp_last: the seconds on the last line that matches (the end of a download)"
check test "$(libs stamp_last "$W/stamped.txt" 'Get:[0-9]+ |Fetched ')" = 10
checkdesc="stamp_last: the end of the unpacking"
check test "$(libs stamp_last "$W/stamped.txt" 'Preparing to unpack|Unpacking ')" = 20
out="$(libs stamp_last "$W/stamped.txt" 'Removing ')"
rc_is 0 "$?"
checkdesc="stamp_last: nothing, and status 0, when no line matches"
check test -z "$out"
# small ext4 images, as build-rootfs.sh makes its rootfs: the second holds
# three inodes more than the empty one, sub, f and g
mkdir -p "$W/i/empty" "$W/i/root/sub"
echo hello >"$W/i/root/sub/f"
echo x >"$W/i/root/g"
for d in empty root; do
	truncate -s 16M "$W/i/$d.img"
	mkfs.ext4 -q -d "$W/i/$d" "$W/i/$d.img"
done
read -r n0 b0 < <(libs image_usage "$W/i/empty.img")
read -r n1 b1 < <(libs image_usage "$W/i/root.img")
echo "     an empty 16 MB ext4 image: $n0 inodes and $b0 bytes in use"
checkdesc="image_usage: three inodes more than the empty image (got $((n1 - n0)))"
check test "$((n1 - n0))" = 3
checkdesc="image_usage: more data than the empty image, less than the image (got $b1)"
check test "$b1" -gt "$b0" -a "$b1" -lt $((16 * 1024 * 1024))
libs image_usage "$W/i/root.img" >/dev/null
rc_is 0 "$?"
echo x >"$W/i/not-an-image"
libs image_usage "$W/i/not-an-image" >/dev/null 2>&1
rc_not 0 "$?"
checkdesc="image_usage fails on what is not an ext4 image"

echo
echo "== 17. build-sensors.sh, build-libcamera.sh and build-nvtop.sh: in the buildd chroot, no rootfs"
# Since 2026-11-28 both build in the buildd chroot and need no rootfs
# (docs/BUILD_PIPELINE_OPTIMIZATION.md, 4.3); before, they built in a copy
# of work/rootfs. The chroot library is a stand-in that records what it is
# asked for and leaves behind what the builds in the chroot would: what is
# tested is the script around the chroot. sudo is one too: nothing here
# needs root. The reference trees are two repositories made here, and
# config/diting.conf names their commits.
new_tree
cp "$SRC"/tools/src/nothp.c "$TEST_TOP/tools/src/"
cat >"$W/bin/sudo" <<'SU'
#!/bin/bash
# Stand-in for sudo: the command as it is, recorded
echo "sudo $*" >>"${TEST_TOP:?}/sudo.log"
exec "$@"
SU
chmod +x "$W/bin/sudo"
# libcamera's debian/rules in the archive (0.7.1-1~bpo13+1), the block the
# documentation step changes; > stands for a tab. The stand-in puts the
# first file in the source tree, the script's step is run on it for real,
# and what comes out is compared with the second.
tr '>' '\t' >"$TEST_TOP/libcamera-rules" <<'R'
override_dh_auto_configure:
>dh_auto_configure -- \
               --libexecdir=libexec/${DEB_HOST_MULTIARCH} \
>>-Dgstreamer=enabled \
>>-Dlibunwind=disabled \
>>-Dpycamera=enabled \
>>-Dqcam=$(QCAM) \
>>-Dtest=true \
>>$(CONFFLAGS) \
>>$(empty)
R
tr '>' '\t' >"$TEST_TOP/libcamera-rules.want" <<'R'
override_dh_auto_configure:
>dh_auto_configure -- \
               --libexecdir=libexec/${DEB_HOST_MULTIARCH} \
>>-Ddocumentation=disabled \
>>-Dgstreamer=enabled \
>>-Dlibunwind=disabled \
>>-Dpycamera=enabled \
>>-Dqcam=$(QCAM) \
>>-Dtest=true \
>>$(CONFFLAGS) \
>>$(empty)
R
# shellcheck disable=SC2016  # $1 belongs to the inner shells
mkref() { # mkref NAME: a repository under references/ with one commit; prints it
	local d="$TEST_TOP/references/$1"
	mkdir -p "$d" && echo "$1" >"$d/VERSION" && git -C "$d" init -q && git -C "$d" add -A &&
		git -C "$d" -c user.name=t -c user.email=t@t commit -qm "$1" && git -C "$d" rev-parse HEAD
}
ssc="$(mkref libssc)"
iio="$(mkref iio-sensor-proxy)"
sed -i -e "s/^LIBSSC_COMMIT=.*/LIBSSC_COMMIT=\"$ssc\"/" -e "s/^IIO_SENSOR_PROXY_COMMIT=.*/IIO_SENSOR_PROXY_COMMIT=\"$iio\"/" \
	"$U/config/diting.conf"
cat >"$U/scripts/lib-buildd.sh" <<'LB'
# Stand-in for the chroot library: records what it is asked for, and leaves
# behind what the step in the chroot would (each step on its own: one call
# of inch can be more than one of these). On a host that is not arm64,
# buildd_setup cross takes the cross way, as the real one does.
CH="$TEST_TOP/ubuntu-diting/work/build-chroot-trixie-arm64"
TRIPLET=aarch64-linux-gnu
TRIPLET_RUST=aarch64-unknown-linux-gnu
TARGET=arm64
cross=""
buildd_setup() {
	echo "buildd_setup $*" >>"${TEST_TOP:?}/buildd.log"
	mkdir -p "$CH/build"
	if [ "${1:-}" = cross ] && [ "$(uname -m)" != aarch64 ] && [ "${DITING_CROSS:-1}" = 1 ]; then cross=1; fi
	if [ -n "$cross" ]; then BP="dpkg-buildpackage -a $TARGET -d -b -us -uc"; else BP="dpkg-buildpackage -b -us -uc"; fi
}
buildd_src() { echo "buildd_src" >>"${TEST_TOP:?}/buildd.log"; }
buildd_deps() { echo "buildd_deps $*" >>"${TEST_TOP:?}/buildd.log"; }
cross_meson_file() { echo "cross_meson_file" >>"${TEST_TOP:?}/buildd.log"; echo /etc/diting/meson-cross.ini; }
inch() {
	echo "inch $*" >>"${TEST_TOP:?}/buildd.log"
	case "$*" in *"apt-cache policy"*) printf 'iio-sensor-proxy:arm64:\n  Installed: (none)\n  Candidate: 3.7-3\n' ;; esac
	case "$*" in *"apt-cache policy nvtop"*) printf 'nvtop:arm64:\n  Installed: (none)\n  Candidate: 3.2.0-1\n' ;; esac
	case "$*" in *"dpkg-deb --root-owner-group -Zxz --build /build/pkg /build/debs/libqcnpuperf-diting"*)
		mkdir -p "$CH/build/debs" && echo x >"$CH/build/debs/libqcnpuperf-diting_1.0.1-0diting1_arm64.deb" ;; esac
	case "$*" in *"apt-get source --download-only nvtop"*)
		echo x >"$CH/build/nvtop_3.4.0-0diting2_arm64.deb"
		[ "${TEST_NPU:-}" = missing ] || echo "--   Found qcnpuperf, version 1.0.0" ;; esac
	case "$*" in *"dpkg-deb --root-owner-group -Zxz --build /build/tools /build/debs/diting-npu-tools"*)
		mkdir -p "$CH/build/debs" && echo x >"$CH/build/debs/diting-npu-tools_0.1-2_arm64.deb" ;; esac
	case "$*" in *"dpkg-deb --root-owner-group -Zxz --build /build/gpu /build/debs/diting-gpu-tools"*)
		echo x >"$CH/build/debs/diting-gpu-tools_0.1-2_arm64.deb" ;; esac
	case "$*" in *"dpkg-deb --root-owner-group -Zxz --build /build/vulkan /build/debs/diting-vulkan-tools"*)
		mkdir -p "$CH/build/debs" && echo x >"$CH/build/debs/diting-vulkan-tools_0.1-1_arm64.deb" ;; esac
	case "$*" in *"command -v glslang"*) echo /usr/bin/glslang ;; esac
	case "$*" in *"quilt push"*) [ "${TEST_FAIL:-}" != patches ] || return 1 ;; esac
	case "$*" in *"apt-get source -q"*)
		mkdir -p "$CH/build/libcamera-0.7.1/debian"
		# debian/rules for the documentation step: the archive's block, which
		# the test wrote, or one without the line the step goes by
		if [ "${TEST_FAIL:-}" = doc ]; then
			printf '#!/usr/bin/make -f\n%%:\n\tdh $@\n' >"$CH/build/libcamera-0.7.1/debian/rules"
		else
			cp "$TEST_TOP/libcamera-rules" "$CH/build/libcamera-0.7.1/debian/rules"
		fi ;;
	esac
	case "$*" in *"dch -v"*) echo "0.7.1-1~bpo13+1diting2" ;; esac
	case "$*" in *libssc-diting_*)
		mkdir -p "$CH/build/debs"; echo x >"$CH/build/debs/libssc-diting_1-1_arm64.deb" ;; esac
	case "$*" in *"dpkg-buildpackage -a arm64 -d -b -us -uc -d"*|*"dpkg-buildpackage -b -us -uc -d"*)
		echo x >"$CH/build/iio-sensor-proxy_3.9-0diting1_arm64.deb" ;; esac
	case "$*" in
	*"dpkg-buildpackage -B -us -uc"*)
		for p in libcamera0.7 libcamera-ipa libcamera-tools libcamera-v4l2 gstreamer1.0-libcamera; do
			echo x >"$CH/build/${p}_0.7.1-1~bpo13+1diting2_arm64.deb"
		done ;;
	esac
	case "$*" in "sh -e /build/documentation-off.sh "*)
		# the documentation step itself, for real, in that tree: a path in
		# the chroot is one under the chroot's directory here
		sh -e "$CH/build/documentation-off.sh" "$CH$4"; return $? ;;
	esac
}
LB
CH="$U/work/build-chroot-trixie-arm64"
# the script, in the throwaway tree, with what it asks of the chroot in
# buildd.log; its output is in out.txt
pkgscript() { # pkgscript SCRIPT [VAR=value...]
	local e=() s="$1"
	shift
	while [ $# -gt 0 ] && [ "${1%%=*}" != "$1" ]; do e+=("$1"); shift; done
	: >"$TEST_TOP/buildd.log"
	: >"$TEST_TOP/sudo.log"
	(cd "$TEST_TOP" && env PATH="$W/bin:$PATH" "${e[@]}" "$U/scripts/$s" >"$W/out.txt" 2>&1)
}
has() { checkdesc="the chroot was asked: $1"; check grep -qF -- "$1" "$TEST_TOP/buildd.log"; }
has_not() { # has_not TEXT: not of the way the host took
	checkdesc="the chroot was not asked: $1"
	if grep -qF -- "$1" "$TEST_TOP/buildd.log"; then bad "$checkdesc"; else ok "$checkdesc"; fi
}
asked_before() { # asked_before TEXT TEXT: the first is asked of the chroot before the second
	local a b
	a="$(grep -nF -- "$1" "$TEST_TOP/buildd.log" | head -1 | cut -d: -f1)"
	b="$(grep -nF -- "$2" "$TEST_TOP/buildd.log" | head -1 | cut -d: -f1)"
	checkdesc="the chroot is asked '$1' before '$2'"
	check test -n "$a" && test -n "$b" && test "$a" -lt "$b"
}
no_rootfs() { # nothing of the rootfs copy is left: no rsync, no work/rootfs
	checkdesc="no rootfs and no rsync (sudo.log: $(tr '\n' '|' <"$TEST_TOP/sudo.log" | cut -c1-120))"
	if grep -q "rootfs\|rsync" "$TEST_TOP/sudo.log"; then bad "$checkdesc"; else ok "$checkdesc"; fi
	absent "$U/work/rootfs"
}
on_arm64() { [ "$(uname -m)" = aarch64 ]; }

echo "-- build-sensors.sh"
cp "$SRC"/ubuntu-diting/scripts/build-sensors.sh "$U/scripts/"
# the way of the host (cross since 2026-11-28 where it is not arm64), then
# the arm64 chroot's, which DITING_CROSS=0 takes on any such host
if on_arm64; then ways=(""); else ways=("cross" ""); fi
for way in "${ways[@]}"; do
	if [ "$way" = cross ]; then pkgscript build-sensors.sh; else pkgscript build-sensors.sh DITING_CROSS=0; fi
	rc_is 0 "$?"
	noexpect "unbound variable"
	has "buildd_setup cross"
	has buildd_src
	has "buildd_deps iio-sensor-proxy"
	has "ssc-support=enabled"
	has "-D trixie"
	present "$U/output/debs/libssc-diting_1-1_arm64.deb"
	present "$U/output/debs/iio-sensor-proxy_3.9-0diting1_arm64.deb"
	present "$U/output/logs/sensors-build.log"
	no_rootfs
	checkdesc="the two reference trees, at their pinned commits, are in the chroot's build tree"
	present "$CH/build/libssc/VERSION"
	present "$CH/build/iio-sensor-proxy-3.9/VERSION"
	asked_before "cd /build/libssc" "apt-get source --download-only iio-sensor-proxy"
	if [ "$way" = cross ]; then
		checkdesc="cross: the libraries for arm64, a meson cross file, and dpkg-buildpackage -a arm64"
		has "libqmi-glib-dev:arm64 libprotobuf-c-dev:arm64"
		has "cross_meson_file"
		has "--cross-file /etc/diting/meson-cross.ini"
		has "-a arm64 -d -b -us -uc -d"
	else
		checkdesc="the arm64 chroot: the libraries as named, no cross file, dpkg-buildpackage as it is"
		has "libqmi-glib-dev libprotobuf-c-dev"
		has_not "cross_meson_file"
		has_not "--cross-file"
		has "dpkg-buildpackage -b -us -uc -d"
	fi
done

echo "-- build-libcamera.sh"
cp "$SRC"/ubuntu-diting/scripts/build-libcamera.sh "$U/scripts/"
mkdir -p "$U/packages/libcamera"
cp "$SRC"/ubuntu-diting/packages/libcamera/*.patch "$U/packages/libcamera/"
rm -rf "$U/output"
pkgscript build-libcamera.sh JOBS=6
rc_is 0 "$?"
noexpect "unbound variable"
has buildd_setup
has buildd_src
has "apt-get source -q --only-source libcamera=0.7.1-1~bpo13+1"
has "quilt push -a -q"
checkdesc="the documentation is off in debian/rules: one line ahead of the gstreamer option, as the archive's rules have it, and nothing else moved"
check cmp -s "$CH/build/libcamera-0.7.1/debian/rules" "$TEST_TOP/libcamera-rules.want"
has "build-dep --no-install-recommends --arch-only ."
has "nocheck parallel=6"
has "dpkg-buildpackage -B -us -uc"
has_not "dpkg-buildpackage -b"
expect "version 0.7.1-1~bpo13+1diting2"
n="$(find "$U/packages/libcamera" -name '*.patch' | wc -l)"
patches="$CH/build/libcamera-0.7.1/debian/patches"
checkdesc="every patch of packages/libcamera is in the source's debian/patches (got $(ls "$patches"/*.patch | wc -l), want $n)"
check test "$(ls "$patches"/*.patch | wc -l)" = "$n"
checkdesc="and in its series, in order"
check cmp -s <(ls "$patches"/*.patch | xargs -n1 basename) "$patches/series"
checkdesc="the five runtime packages come out (got $(ls "$U"/output/debs/libcamera/*.deb | wc -l))"
check test "$(ls "$U"/output/debs/libcamera/*.deb | wc -l)" = 5
present "$U/output/logs/libcamera-build.log"
no_rootfs
checkdesc="a patch that does not apply stops the script before anything is built"
rm -rf "$U/output"
pkgscript build-libcamera.sh TEST_FAIL=patches
rc_not 0 "$?"
expect "does not apply"
absent "$U/output/debs/libcamera"
checkdesc="a rules without the line the documentation step goes by: stopped before anything is built"
rm -rf "$U/output"
pkgscript build-libcamera.sh TEST_FAIL=doc
rc_not 0 "$?"
expect "cannot switch the documentation off"
has_not "dpkg-buildpackage"
absent "$U/output/debs/libcamera"
checkdesc="with LIBCAMERA_JOBS: that many in parallel, whatever JOBS says"
rm -rf "$U/output"
pkgscript build-libcamera.sh JOBS=6 LIBCAMERA_JOBS=3
rc_is 0 "$?"
has "nocheck parallel=3"

echo "-- build-nvtop.sh"
cp "$SRC"/ubuntu-diting/scripts/build-nvtop.sh "$U/scripts/"
mkdir -p "$U/packages/diting-npu-tools/src"
cp "$SRC"/ubuntu-diting/packages/diting-npu-tools/src/*.c "$U/packages/diting-npu-tools/src/"
mkdir -p "$U/packages/diting-gpu-tools/src"
cp "$SRC"/ubuntu-diting/packages/diting-gpu-tools/src/* "$U/packages/diting-gpu-tools/src/"
mkdir -p "$U/packages/diting-vulkan-tools/src/shaders"
cp "$SRC"/ubuntu-diting/packages/diting-vulkan-tools/src/vulkan-test.c "$SRC"/ubuntu-diting/packages/diting-vulkan-tools/src/spv2h.py "$U/packages/diting-vulkan-tools/src/"
cp "$SRC"/ubuntu-diting/packages/diting-vulkan-tools/src/shaders/* "$U/packages/diting-vulkan-tools/src/shaders/"
nvt="$(mkref nvtop)"
qnp="$(mkref libqcnpuperf)"
frc="$(mkref fastrpc)"
# the FastRPC tree gives its headers: inc/ (git archive takes only that)
mkdir -p "$TEST_TOP/references/fastrpc/inc" && echo fastrpc >"$TEST_TOP/references/fastrpc/inc/VERSION" &&
	git -C "$TEST_TOP/references/fastrpc" add -A &&
	git -C "$TEST_TOP/references/fastrpc" -c user.name=t -c user.email=t@t commit -qm inc &&
	frc="$(git -C "$TEST_TOP/references/fastrpc" rev-parse HEAD)"
sed -i -e "s/^NVTOP_COMMIT=.*/NVTOP_COMMIT=\"$nvt\"/" -e "s/^QCNPU_PERF_COMMIT=.*/QCNPU_PERF_COMMIT=\"$qnp\"/" \
	-e "s/^FASTRPC_COMMIT=.*/FASTRPC_COMMIT=\"$frc\"/" "$U/config/diting.conf"
rm -rf "$U/output"
checkdesc="without the FastRPC package (build-fastrpc.sh runs before in make packages) it stops before any chroot"
pkgscript build-nvtop.sh
rc_not 0 "$?"
expect "no fastrpc-diting package"
has_not "buildd_setup"
mkdir -p "$U/output/debs"
echo x >"$U/output/debs/fastrpc-diting_0.0~git20261009.a56e9d4-1_arm64.deb"
pkgscript build-nvtop.sh
rc_is 0 "$?"
noexpect "unbound variable"
has "buildd_setup cross"
has buildd_src
has "buildd_deps nvtop"
asked_before "buildd_deps nvtop" "dpkg-deb --root-owner-group"
has "FASTRPC_INCLUDE_DIR=/build/fastrpc-dev/inc"
has "FASTRPC_LIBRARY=/usr/lib/aarch64-linux-gnu/libcdsprpc.so"
has "dpkg -i /build/fastrpc-diting.deb"
has "ln -sf libcdsprpc.so.1.0.0 /usr/lib/aarch64-linux-gnu/libcdsprpc.so"
if on_arm64; then
	has "libyaml-0-2 libbsd0"
else
	checkdesc="cross: the libraries fastrpc-diting runs with, for arm64"
	has "libyaml-0-2:arm64 libbsd0:arm64"
fi
has "dpkg -i /build/debs/libqcnpuperf-diting_1.0.1-0diting1_arm64.deb"
has_not "--force-depends"
asked_before "dpkg -i /build/debs/libqcnpuperf-diting" "apt-get source --download-only nvtop"
asked_before "dpkg -i /build/fastrpc-diting.deb" "dpkg -i /build/debs/libqcnpuperf-diting"
has "Build-Depends: libqcnpuperf-diting"
has "apt-get source --download-only nvtop"
has "3.4.0-0diting2 -D trixie"
if on_arm64; then
	has_not "-a arm64"
	has_not "CMAKE_TOOLCHAIN_FILE"
else
	checkdesc="cross: dpkg-buildpackage for arm64"
	has "-a arm64 -d -b -us -uc -d"
	checkdesc="cross: the library with a CMake toolchain file for arm64"
	has "-DCMAKE_TOOLCHAIN_FILE=/etc/diting/cmake-cross.cmake"
fi
checkdesc="the reference trees, at their pinned commits, are in the chroot's build tree"
present "$CH/build/nvtop-3.4.0/VERSION"
present "$CH/build/qcnpuperf/VERSION"
present "$CH/build/fastrpc-dev/inc/VERSION"
present "$U/output/debs/nvtop_3.4.0-0diting2_arm64.deb"
present "$U/output/debs/libqcnpuperf-diting_1.0.1-0diting1_arm64.deb"
present "$U/output/debs/diting-npu-tools_0.1-2_arm64.deb"
present "$U/output/debs/diting-gpu-tools_0.1-2_arm64.deb"
present "$U/output/debs/diting-vulkan-tools_0.1-1_arm64.deb"
present "$U/output/logs/nvtop-build.log"
no_rootfs
# diting-gpu-tools: an OpenGL ES program against the archive's EGL and GLES
asked_before "diting-npu-tools" "gpu-bench.c -lEGL -lGLESv2"
has "gpu-bench.c -lEGL -lGLESv2"
has "install -m 755 diting-gpu-metrics /build/gpu/usr/bin/diting-gpu-metrics"
if on_arm64; then
	has "libegl-dev libgles-dev"
else
	checkdesc="cross: the EGL and GLES headers and libraries for arm64"
	has "libegl-dev:arm64 libgles-dev:arm64"
fi
# diting-npu-tools: after libqcnpuperf is in the chroot, since diting-npu-metrics links it
asked_before "npu-metrics.c -lqcnpuperf" "apt-get source --download-only nvtop"
asked_before "dpkg -i /build/debs/libqcnpuperf-diting" "npu-metrics.c -lqcnpuperf"
has "npu-bench.c -lcdsprpc"
if on_arm64; then
	has_not "aarch64-linux-gnu-gcc"
else
	checkdesc="cross: the tools with the cross compiler"
	has "aarch64-linux-gnu-gcc -O2 -Wall -I/build/fastrpc-dev/inc -o /build/tools/usr/bin/diting-npu-bench"
fi
# diting-vulkan-tools: after the GPU tools; its shaders compiled by glslang, made a header, before its program
present "$CH/build/diting-vulkan-tools/shaders/loop.frag"
asked_before "gpu-bench.c -lEGL -lGLESv2" "glslang -V -o spv/fullscreen.vert.spv"
asked_before "python3 spv2h.py spv > shaders.h" "vulkan-test.c -lvulkan"
has '/usr/bin/glslang -V -DITER=$n -o spv/loop$n.frag.spv shaders/loop.frag'	# single quotes: the loop's variable, not expanded here
has "vulkan-test.c -lvulkan"
has "dpkg-deb --root-owner-group -Zxz --build /build/vulkan /build/debs/diting-vulkan-tools"
if on_arm64; then
	has "libvulkan-dev"
else
	checkdesc="cross: the Vulkan headers and library for arm64"
	has "libvulkan-dev:arm64"
fi
checkdesc="glslang, a tool of the host's whatever the target"
has "glslang-tools"
checkdesc="built once from these inputs: a second run finds the packages and asks nothing of the chroot"
rm "$U/output/logs/nvtop-build.log"
pkgscript build-nvtop.sh
rc_is 0 "$?"
has_not "apt-get source"
present "$U/output/debs/nvtop_3.4.0-0diting2_arm64.deb"
present "$U/output/debs/libqcnpuperf-diting_1.0.1-0diting1_arm64.deb"
present "$U/output/debs/diting-npu-tools_0.1-2_arm64.deb"
present "$U/output/debs/diting-gpu-tools_0.1-2_arm64.deb"
present "$U/output/debs/diting-vulkan-tools_0.1-1_arm64.deb"
expect "not built again"
checkdesc="nvtop built without the NPU library (its pkg-config file not seen): stopped, nothing leaves the chroot"
rm -f "$U"/output/debs/nvtop_*diting*.deb "$U"/output/debs/libqcnpuperf-diting_*.deb "$U"/output/debs/diting-npu-tools_*.deb "$U"/output/debs/diting-gpu-tools_*.deb "$U"/output/debs/diting-vulkan-tools_*.deb	# the FastRPC package stays
pkgscript build-nvtop.sh TEST_NPU=missing
rc_not 0 "$?"
expect "built without libqcnpuperf"
absent "$U/output/debs/nvtop_3.4.0-0diting2_arm64.deb"
absent "$U/output/debs/diting-npu-tools_0.1-2_arm64.deb"
absent "$U/output/debs/diting-gpu-tools_0.1-2_arm64.deb"
absent "$U/output/debs/diting-vulkan-tools_0.1-1_arm64.deb"

echo "-- nvtop in the pipeline"
checkdesc="make packages builds nvtop with the device package, fastrpc and hexagonrpcd"
check grep -qxF "$(printf '\t$(S)/build-nvtop.sh')" "$SRC/ubuntu-diting/Makefile"
checkdesc="the references are fetched at the commits pinned in config/diting.conf"
check grep -qxF '	nvtop) need_ref "$1" "$NVTOP_URL" "$NVTOP_COMMIT" ;;' "$SRC/ubuntu-diting/scripts/fetch-sources.sh"
check grep -qxF '	libqcnpuperf) need_ref "$1" "$QCNPU_PERF_URL" "$QCNPU_PERF_COMMIT" ;;' "$SRC/ubuntu-diting/scripts/fetch-sources.sh"
checkdesc="nvtop is in the image's package list (the archive's 3.2.0 first, the local build on top)"
check grep -qxF 'nvtop' "$SRC/ubuntu-diting/config/packages-desktop.list"
checkdesc="the rootfs installs the local nvtop and the NPU and GPU tools when they were built"
check grep -q -F 'apt-get -y install --reinstall --no-install-recommends /tmp/debs/libqcnpuperf-diting_*_arm64.deb /tmp/debs/nvtop_*diting*_arm64.deb /tmp/debs/diting-npu-tools_*_arm64.deb /tmp/debs/diting-gpu-tools_*_arm64.deb' "$SRC/ubuntu-diting/scripts/build-rootfs.sh"
# The block that picks them, run as build-rootfs.sh runs: the newest of each. The tools'
# 0.1-1 stayed in debs/ beside their 0.1-2 (six files), and "all four or none", counted in
# files, wanted none (2026-11-29: an image built with the archive's nvtop and without them)
nvblock="$(sed -n '/^NVTOP_DEBS=()/,/^fi/p' "$SRC/ubuntu-diting/scripts/build-rootfs.sh")"
ND="$W/nvtop-debs"; rm -rf "$ND"; mkdir -p "$ND/debs"
for f in libqcnpuperf-diting_1.0.1-0diting1 nvtop_3.4.0-0diting1 nvtop_3.4.0-0diting2 diting-npu-tools_0.1-1 diting-npu-tools_0.1-2 \
	diting-gpu-tools_0.1-1 diting-gpu-tools_0.1-2 diting-vulkan-tools_0.1-1; do echo x >"$ND/debs/${f}_arm64.deb"; done
pick_nvtop() { OUT="$ND" bash -c 'set -euo pipefail; warn() { echo "WARN: $*"; }; eval "$1"; printf "%s\n" "${NVTOP_DEBS[@]}"' _ "$nvblock"; }
checkdesc="with an older build beside the newer one, the five newest are taken"
check test "$(pick_nvtop)" = "$(printf '%s\n' "$ND/debs/libqcnpuperf-diting_1.0.1-0diting1_arm64.deb" "$ND/debs/nvtop_3.4.0-0diting2_arm64.deb" \
	"$ND/debs/diting-npu-tools_0.1-2_arm64.deb" "$ND/debs/diting-gpu-tools_0.1-2_arm64.deb" "$ND/debs/diting-vulkan-tools_0.1-1_arm64.deb")"
checkdesc="and the install line in the rootfs names the Vulkan tools too"
check grep -q -F '/tmp/debs/diting-vulkan-tools_*_arm64.deb' "$SRC/ubuntu-diting/scripts/build-rootfs.sh"
rm "$ND/debs/libqcnpuperf-diting_1.0.1-0diting1_arm64.deb"
checkdesc="and when one of the four is not there: a warning"
check grep -q '^WARN' <(pick_nvtop)
checkdesc="and none of the others"
check test "$(pick_nvtop | grep -v -e '^WARN' -e '^$' | wc -l)" = 0
checkdesc="and verify.sh wants the GPU tools in the image"
check grep -q -F 'diting-gpu-tools in the image' "$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="the GPU counters script parses"
check bash -n "$SRC/ubuntu-diting/packages/diting-gpu-tools/src/diting-gpu-metrics"
# -h says the commands to test with (the owner, 2026-11-29: "方便直接找到测试命令进行测试")
gms="$SRC/ubuntu-diting/packages/diting-gpu-tools/src/diting-gpu-metrics"
checkdesc="diting-gpu-metrics -h prints its examples and ends well"
check sh -c "'$gms' -h >'$W/out.txt' 2>&1 && grep -q '^Examples:' '$W/out.txt' && grep -qF 'diting-gpu-bench 20 & diting-gpu-metrics 10 1' '$W/out.txt'"
checkdesc="--help and help too, and a wrong argument is refused with the usage"
check sh -c "'$gms' --help >/dev/null 2>&1 && '$gms' help >/dev/null 2>&1 && ! '$gms' x >'$W/out.txt' 2>&1 && grep -q '^usage:' '$W/out.txt'"
for f in npu-bench npu-metrics; do
	checkdesc="$f.c: -h prints examples that name both NPU tools"
	check grep -q -F '"-h"' "$SRC/ubuntu-diting/packages/diting-npu-tools/src/$f.c"
	check grep -q -F 'diting-npu-bench 20 dhrystone 2000000 1 & diting-npu-metrics 10 1' "$SRC/ubuntu-diting/packages/diting-npu-tools/src/$f.c"
done
checkdesc="gpu-bench.c: -h prints examples that name both GPU tools"
check grep -q -F '"-h"' "$SRC/ubuntu-diting/packages/diting-gpu-tools/src/gpu-bench.c"
check grep -q -F 'diting-gpu-bench 20 & diting-gpu-metrics 10 1' "$SRC/ubuntu-diting/packages/diting-gpu-tools/src/gpu-bench.c"
checkdesc="and verify.sh wants the tools in the image"
check grep -q -F 'diting-npu-tools in the image' "$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="both tools refuse to run as root: the call into the DSP would never return, and the DSP's process would hang for every client"
check grep -q -F 'geteuid() == 0' "$SRC/ubuntu-diting/packages/diting-npu-tools/src/npu-bench.c"
check grep -q -F 'geteuid() == 0' "$SRC/ubuntu-diting/packages/diting-npu-tools/src/npu-metrics.c"
checkdesc="the sources live in packages/ (the owner, 2026-11-29), not under tools/"
present "$SRC/ubuntu-diting/packages/diting-npu-tools/src/npu-bench.c"
absent "$SRC/tools/src/cdsp-bench.c"
# Both compile: against stubs of the headers they include (the real ones are
# of fastrpc and libqcnpuperf, built in the chroot). The stand-in chroot
# above does not compile: a comment that ended early (a path with */ in it,
# 2026-11-29) only showed when the package was really built.
mkdir -p "$W/stubinc"
cat >"$W/stubinc/AEEstd.h" <<'H'
#pragma once
#define ITRANSPORT_PREFIX "'\":;./\\"
H
cat >"$W/stubinc/remote.h" <<'H'
#pragma once
#include <stdint.h>
#include <stddef.h>
typedef uint64_t remote_handle64;
typedef struct { void *pv; size_t nLen; } remote_buf;
typedef union { remote_buf buf; } remote_arg;
int remote_handle64_open(const char *name, remote_handle64 *ph);
int remote_handle64_invoke(remote_handle64 h, uint32_t dwScalars, remote_arg *pra);
int remote_handle64_close(remote_handle64 h);
#define REMOTE_SCALARS_MAKEX(a,m,i,o,oi,oo) ((((uint32_t)(a)&7)<<29)|(((uint32_t)(m)&0x1f)<<24)|(((uint32_t)(i)&0xff)<<16)|(((uint32_t)(o)&0xff)<<8)|(((uint32_t)(oi)&0xf)<<4)|((uint32_t)(oo)&0xf))
H
cat >"$W/stubinc/qcom_dsp.h" <<'H'
#pragma once
#include <stdint.h>
enum DspDomainId { DSP_ADSP = 0, DSP_NPU0 = 3 };
struct qcom_dsp_ctx; struct sysmon_query_prof_data;
struct qcom_dsp_ctx *qcom_dsp_open(enum DspDomainId);
struct sysmon_query_prof_data *qcom_dsp_get_prof_data(struct qcom_dsp_ctx *, int *);
float qcom_dsp_prof_get_q6_utilization(const struct sysmon_query_prof_data *);
unsigned int qcom_dsp_prof_get_q6_clock(const struct sysmon_query_prof_data *);
float qcom_dsp_prof_get_hvx_utilization(const struct sysmon_query_prof_data *);
float qcom_dsp_prof_get_hmx_utilization(const struct sysmon_query_prof_data *);
void qcom_dsp_close(struct qcom_dsp_ctx *);
H
for f in npu-bench npu-metrics; do
	checkdesc="$f.c compiles against the stubs of its headers"
	check gcc -fsyntax-only -Wall -Werror -Wno-unused-function -I "$W/stubinc" "$SRC/ubuntu-diting/packages/diting-npu-tools/src/$f.c"
done
# The GPU program against stubs of EGL's and GLES' headers: only what it uses.
mkdir -p "$W/stubinc/EGL" "$W/stubinc/GLES3" "$W/stubinc/GLES2"
cat >"$W/stubinc/EGL/egl.h" <<'H'
#pragma once
#include <stdint.h>
typedef int32_t EGLint;
typedef unsigned int EGLBoolean;
typedef unsigned int EGLenum;
typedef void *EGLDisplay;
typedef void *EGLContext;
typedef void *EGLConfig;
typedef void *EGLSurface;
typedef void *EGLNativeDisplayType;
typedef void (*__eglMustCastToProperFunctionPointerType)(void);
#define EGL_TRUE 1
#define EGL_FALSE 0
#define EGL_NONE 0x3038
#define EGL_OPENGL_ES_API 0x30A0
#define EGL_CONTEXT_CLIENT_VERSION 0x3098
#define EGL_DEFAULT_DISPLAY ((EGLNativeDisplayType)0)
#define EGL_NO_DISPLAY ((EGLDisplay)0)
#define EGL_NO_CONTEXT ((EGLContext)0)
#define EGL_NO_SURFACE ((EGLSurface)0)
EGLDisplay eglGetDisplay(EGLNativeDisplayType display_id);
EGLBoolean eglInitialize(EGLDisplay dpy, EGLint *major, EGLint *minor);
EGLBoolean eglTerminate(EGLDisplay dpy);
EGLenum eglQueryAPI(void);
EGLBoolean eglBindAPI(EGLenum api);
EGLContext eglCreateContext(EGLDisplay dpy, EGLConfig config, EGLContext share_context, const EGLint *attrib_list);
EGLBoolean eglDestroyContext(EGLDisplay dpy, EGLContext ctx);
EGLBoolean eglMakeCurrent(EGLDisplay dpy, EGLSurface draw, EGLSurface read, EGLContext ctx);
EGLBoolean eglMakeContextCurrent(EGLDisplay dpy, EGLSurface draw, EGLSurface read, EGLContext ctx);
const char *eglQueryString(EGLDisplay dpy, EGLint name);
EGLint eglGetError(void);
__eglMustCastToProperFunctionPointerType eglGetProcAddress(const char *procname);
H
cat >"$W/stubinc/EGL/eglext.h" <<'H'
#pragma once
#include <EGL/egl.h>
#define EGL_PLATFORM_SURFACELESS_MESA 0x31DD
#define EGL_NO_CONFIG_KHR ((EGLConfig)0)
typedef EGLDisplay (*PFNEGLGETPLATFORMDISPLAYEXTPROC)(EGLenum platform, void *native_display, const EGLint *attrib_list);
H
cat >"$W/stubinc/GLES3/gl3.h" <<'H'
#pragma once
typedef unsigned int GLenum;
typedef unsigned int GLuint;
typedef int GLint;
typedef int GLsizei;
typedef float GLfloat;
typedef unsigned char GLboolean;
typedef unsigned int GLbitfield;
typedef char GLchar;
typedef unsigned char GLubyte;
typedef uint64_t GLuint64;
#define GL_TRIANGLES 0x0004
#define GL_RGBA 0x1908
#define GL_UNSIGNED_BYTE 0x1401
#define GL_TEXTURE_2D 0x0DE1
#define GL_TEXTURE_MIN_FILTER 0x2801
#define GL_TEXTURE_MAG_FILTER 0x2800
#define GL_TEXTURE_WRAP_S 0x2802
#define GL_TEXTURE_WRAP_T 0x2803
#define GL_NEAREST 0x2600
#define GL_CLAMP_TO_EDGE 0x812F
#define GL_VERTEX_SHADER 0x8B31
#define GL_FRAGMENT_SHADER 0x8B30
#define GL_COMPILE_STATUS 0x8B81
#define GL_LINK_STATUS 0x8B82
#define GL_EXTENSIONS 0x1F03
#define GL_RENDERER 0x1F01
#define GL_VERSION 0x1F02
#define GL_RGBA8 0x8058
#define GL_FRAMEBUFFER 0x8D40
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_QUERY_RESULT_AVAILABLE 0x8867
const GLubyte *glGetString(GLenum name);
GLuint glCreateShader(GLenum type);
void glShaderSource(GLuint shader, GLsizei count, const GLchar *const *string, const GLint *length);
void glCompileShader(GLuint shader);
void glGetShaderiv(GLuint shader, GLenum pname, GLint *params);
void glGetShaderInfoLog(GLuint shader, GLsizei bufSize, GLsizei *length, GLchar *infoLog);
void glDeleteShader(GLuint shader);
GLuint glCreateProgram(void);
void glAttachShader(GLuint program, GLuint shader);
void glLinkProgram(GLuint program);
void glGetProgramiv(GLuint program, GLenum pname, GLint *params);
void glGetProgramInfoLog(GLuint program, GLsizei bufSize, GLsizei *length, GLchar *infoLog);
void glUseProgram(GLuint program);
GLint glGetUniformLocation(GLuint program, const GLchar *name);
void glUniform1f(GLint location, GLfloat v0);
void glUniform1i(GLint location, GLint v0);
void glGenTextures(GLsizei n, GLuint *textures);
void glBindTexture(GLenum target, GLuint texture);
void glTexImage2D(GLenum target, GLint level, GLint internalformat, GLsizei width, GLsizei height, GLint border, GLenum format, GLenum type, const void *pixels);
void glTexParameteri(GLenum target, GLenum pname, GLint param);
void glGenFramebuffers(GLsizei n, GLuint *framebuffers);
void glBindFramebuffer(GLenum target, GLuint framebuffer);
void glFramebufferTexture2D(GLenum target, GLenum attachment, GLenum textarget, GLuint texture, GLint level);
GLenum glCheckFramebufferStatus(GLenum target);
void glViewport(GLint x, GLint y, GLsizei width, GLsizei height);
void glDrawArrays(GLenum mode, GLint first, GLsizei count);
void glReadPixels(GLint x, GLint y, GLsizei width, GLsizei height, GLenum format, GLenum type, void *pixels);
void glGetQueryObjectuiv(GLuint id, GLenum pname, GLuint *params);
H
cat >"$W/stubinc/GLES2/gl2ext.h" <<'H'
#pragma once
#include <GLES3/gl3.h>
#define GL_TIME_ELAPSED_EXT 0x88BF
#define GL_QUERY_RESULT_EXT 0x8866
#define GL_QUERY_RESULT_AVAILABLE_EXT 0x8867
typedef void (*PFNGLGENQUERIESEXTPROC)(GLsizei n, GLuint *ids);
typedef void (*PFNGLBEGINQUERYEXTPROC)(GLenum target, GLuint id);
typedef void (*PFNGLENDQUERYEXTPROC)(GLenum target);
typedef void (*PFNGLGETQUERYOBJECTIVEXTPROC)(GLuint id, GLenum pname, GLint *params);
typedef void (*PFNGLGETQUERYOBJECTUI64VEXTPROC)(GLuint id, GLenum pname, GLuint64 *params);
H
checkdesc="gpu-bench.c compiles against the stubs of its headers"
check gcc -fsyntax-only -Wall -Werror -I "$W/stubinc" "$SRC/ubuntu-diting/packages/diting-gpu-tools/src/gpu-bench.c"
checkdesc="and verify.sh wants the local build in the image"
check grep -q -F 'nvtop is the local build' "$SRC/ubuntu-diting/scripts/verify.sh"

echo
echo "== 18. the build files of the packages: what a cross build needs of them"
# Where the host is not arm64 the packages are cross-built (lib-cross.sh).
# The tools among the build dependencies have to be marked :native, or
# mk-build-deps takes them for arm64, and that architecture's compilers
# come in over the cross ones (2026-11-28). And dpkg-checkbuilddeps does not
# read :native (it reports quilt:native unmet), so dpkg-buildpackage there
# runs with -d.
for p in cellular-settings qcom-va-driver; do
	c="$SRC/ubuntu-diting/packages/$p/debian/control"
	# the Build-Depends, one dependency a line, without the comments
	deps="$(sed -n '/^Build-Depends:/,/^[A-Z][a-z-]*:/p' "$c" | grep -v '^ *#' | tr ',' '\n' |
		sed 's/^ *//; s/ *$//')"
	tools="$(grep -E '^(build-essential|cargo|rustc|pkg-config|pkgconf|ninja-build|gettext|dpkg-dev)(:|\(|$)' <<<"$deps" | grep -v ':native')"
	checkdesc="$p: every tool among its build dependencies is marked :native (not: $(tr '\n' ';' <<<"$tools"))"
	check test -z "$tools"
done
checkdesc="in the cross chroot dpkg-buildpackage goes without the check of the dependencies (they are installed for what they are)"
check grep -q 'BP="dpkg-buildpackage -a $TARGET -d -b -us -uc"' "$SRC/ubuntu-diting/scripts/lib-buildd.sh"
rules="$SRC/ubuntu-diting/packages/cellular-settings/debian/rules"
in_rules() { checkdesc="cellular-settings' rules: $1"; check grep -qF -- "$2" "$rules"; }
in_rules "built for the target's own directory where cross-built" 'CARGO_FLAGS += --target $(RUST_TARGET)'
in_rules "the cross compiler is cargo's linker" 'export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER = $(DEB_HOST_GNU_TYPE)-gcc'
in_rules "pkg-config answers with the target's libraries" 'export PKG_CONFIG_LIBDIR = /usr/lib/$(DEB_HOST_GNU_TYPE)/pkgconfig:/usr/share/pkgconfig'
in_rules "the pkg-config crate is told that cross-compiling is set up" 'export TARGET_PKG_CONFIG_ALLOW_CROSS = 1'
in_rules "the tests run in the cross build too" 'cargo test --release --locked $(CARGO_FLAGS)'
checkdesc="and the binary is taken from there"
check grep -qF -- 'bin = $(CARGO_TARGET_DIR)/$(RUST_TARGET)/release/cellular-settings' "$rules"

echo
echo "== 19. the fingerprint cache of the local packages (lib.sh)"
# A package built before from the same inputs, with everything it wrote still
# there unchanged, is not built again (docs/BUILD_PIPELINE_OPTIMIZATION.md,
# 4.2). The helpers run in a shell of their own (libs, section 16).
new_tree
cp "$SRC"/tools/src/nothp.c "$TEST_TOP/tools/src/"
echo "stand-in for the library" >"$U/scripts/lib-buildd.sh"
mkdir -p "$U/output/debs"
k1="$(libs cache_key some text "@$U/scripts/lib.sh")"
k2="$(libs cache_key some text "@$U/scripts/lib.sh")"
checkdesc="the same inputs give the same fingerprint"
check test "$k1" = "$k2"
checkdesc="other text, another fingerprint"
check test "$k1" != "$(libs cache_key other text "@$U/scripts/lib.sh")"
echo "# a byte more" >>"$U/scripts/lib.sh"
checkdesc="a byte more in a file among the inputs, another fingerprint"
check test "$k1" != "$(libs cache_key some text "@$U/scripts/lib.sh")"
checkdesc="the suite is part of every fingerprint"
check test "$(DISTRO_SUITE=other libs cache_key some text)" != "$(libs cache_key some text)"
libs cache_key "@/nowhere/at/all"
rc_not 0 "$?"
checkdesc="a file of the inputs that is not there is an error, not an input left out"
if [ "$(uname -m)" = aarch64 ]; then
	checkdesc="on an arm64 host every package builds natively"
	check test "$(libs build_way cross)" = native
else
	checkdesc="on another host a package that can is cross-built"
	check test "$(libs build_way cross)" = cross
	checkdesc="and with DITING_CROSS=0 it is not"
	check test "$(DITING_CROSS=0 libs build_way cross)" = emulated
fi
[ "$(uname -m)" != aarch64 ] && way=emulated || way=native
checkdesc="a package that does not cross-build takes the arm64 chroot off arm64, natively there"
check test "$(libs build_way)" = "$way"
if [ "$(uname -m)" != aarch64 ]; then
	checkdesc="and the two ways are two fingerprints: the same package, not the same bytes"
	check test "$(libs build_way cross)" != "$(DITING_CROSS=0 libs build_way cross)"
fi

# the stamp: cache_put writes it after a build, cache_ok reads it before one
echo one >"$U/output/debs/x_1_arm64.deb"
k="$(libs cache_key some text)"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="no stamp: nothing is a hit"
libs cache_put x "$k" 'debs/x_*_arm64.deb'
rc_is 0 "$?"
present "$U/output/cache/x.stamp"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 0 "$?"
checkdesc="a hit says when that build was"
check test "$(K="$k" libs eval 'cache_ok x "$K" "debs/x_*_arm64.deb" && echo "hit=$cache_hit date=$cache_date"')" = "hit=1 date=$(sed -n 's/^date //p' "$U/output/cache/x.stamp")"
libs cache_ok x another-fingerprint 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="other inputs: not a hit"
DITING_CACHE=0 libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="DITING_CACHE=0: never a hit"
echo two >>"$U/output/debs/x_1_arm64.deb"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="a package of the last build changed since: not a hit"
echo one >"$U/output/debs/x_1_arm64.deb"
mv "$U/output/debs/x_1_arm64.deb" "$W/x_1_arm64.deb.away"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="a package of the last build gone: not a hit"
mv "$W/x_1_arm64.deb.away" "$U/output/debs/x_1_arm64.deb"
echo two >"$U/output/debs/x_2_arm64.deb"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 0 "$?"
checkdesc="a package more than the stamp names (an older version left beside) changes nothing"
rm -f "$U/output/debs/x_2_arm64.deb"
sed -i "s/^date .*/date 2020-01-01T00:00:00Z/" "$U/output/cache/x.stamp"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 0 "$?"
checkdesc="without a TTL an old stamp still counts"
DITING_CACHE_TTL=1 libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="with DITING_CACHE_TTL (hours) it does not"
printf 'key %s\ndate 2026-11-28T12:00:00Z\n' "$k" >"$U/output/cache/x.stamp"
libs cache_ok x "$k" 'debs/x_*_arm64.deb'
rc_is 1 "$?"
checkdesc="a stamp that names no file is no stamp"
rm -f "$U/output/cache/x.stamp"
libs cache_put x "$k" 'debs/nothing_*'
rc_not 0 "$?"
absent "$U/output/cache/x.stamp"
checkdesc="a build that left nothing the patterns name is no success: no stamp"

echo
echo "== 20. a package script with the cache: built once, then not again"
# build-qcom-va-driver.sh with the real lib.sh and a stand-in for the chroot
# library, which "builds" by leaving the packages the script's pattern names.
new_tree
cp "$SRC"/tools/src/nothp.c "$TEST_TOP/tools/src/"
q="$(mkref qcom-va-driver)"
sed -i "s/^QCOM_VA_DRIVER_COMMIT=.*/QCOM_VA_DRIVER_COMMIT=\"$q\"/" "$U/config/diting.conf"
mkdir -p "$U/packages/qcom-va-driver"
cp -a "$SRC"/ubuntu-diting/packages/qcom-va-driver/patches "$SRC"/ubuntu-diting/packages/qcom-va-driver/debian "$U/packages/qcom-va-driver/"
cp "$SRC"/ubuntu-diting/scripts/build-qcom-va-driver.sh "$U/scripts/"
cat >"$U/scripts/lib-buildd.sh" <<'LB'
# Stand-in for the chroot library: "builds" by leaving the packages the
# script's pattern names, with what went into them
buildd_setup() { echo "buildd_setup $*" >>"${TEST_TOP:?}/buildd.log"; }
buildd_build() {
	echo "buildd_build $*" >>"${TEST_TOP:?}/buildd.log"
	mkdir -p "$TEST_TOP/ubuntu-diting/output/debs"
	{ echo stand-in; cat "$1/debian/patches/series"; } >"$TEST_TOP/ubuntu-diting/output/debs/qcom-va-driver_1_arm64.deb"
	echo stand-in >"$TEST_TOP/ubuntu-diting/output/debs/qcom-va-driver-dbgsym_1_arm64.deb"
}
LB
qc() { # qc [VAR=value]...: the script, in the throwaway tree
	local e=()
	while [ $# -gt 0 ] && [ "${1%%=*}" != "$1" ]; do e+=("$1"); shift; done
	: >"$TEST_TOP/buildd.log"
	(cd "$TEST_TOP" && env PATH="$W/bin:$PATH" "${e[@]}" \
		"$TEST_TOP/ubuntu-diting/scripts/build-qcom-va-driver.sh" >"$W/out.txt" 2>&1)
}
qc
rc_is 0 "$?"
has buildd_build
present "$U/output/debs/qcom-va-driver_1_arm64.deb"
present "$U/output/debs/qcom-va-driver-dbgsym_1_arm64.deb"
present "$U/output/cache/qcom-va-driver.stamp"
first="$(ls "$U"/packages/qcom-va-driver/patches/*.patch | head -1)"
checkdesc="the source was given its patches: the first of them is in what was built"
check grep -qF -- "$(basename "$first")" "$U/output/debs/qcom-va-driver_1_arm64.deb"
qc
rc_is 0 "$?"
checkdesc="the same inputs, the packages still there: not built again"
check test ! -s "$TEST_TOP/buildd.log"
expect "not built again"
present "$U/output/debs/qcom-va-driver_1_arm64.deb"
qc DITING_CACHE=0
rc_is 0 "$?"
has buildd_build
checkdesc="DITING_CACHE=0 builds it whatever the stamp says"
qc DITING_CACHE_TTL=1
rc_is 0 "$?"
checkdesc="a TTL of an hour does not touch a stamp of this minute"
check test ! -s "$TEST_TOP/buildd.log"
echo "# a byte more" >>"$first"
qc
rc_is 0 "$?"
has buildd_build
checkdesc="a byte more in one of the patches: built again"
rm "$U/output/debs/qcom-va-driver-dbgsym_1_arm64.deb"
qc
rc_is 0 "$?"
has buildd_build
present "$U/output/debs/qcom-va-driver-dbgsym_1_arm64.deb"
checkdesc="a package of the last build gone: built again, and back"
echo "# the script" >>"$U/scripts/build-qcom-va-driver.sh"
qc
rc_is 0 "$?"
has buildd_build

# The package's own files (2026-11-29): the GPU surface copy is built in, with what it needs to build
QD="$SRC/ubuntu-diting/packages/qcom-va-driver/debian"
checkdesc="qcom-va-driver is built with the GPU surface copy; the CDSP and Vulkan video processing stay off"
check grep -qxF '		-Dgpu_copy=enabled -Dcdsp_vpp=disabled -Dvulkan_vpp=disabled \' "$QD/rules"
checkdesc="not with the CPU copy: with it off a GPU producer's frame going into an exported surface was a memcpy on the CPU after a wait (playback never goes through this copy)"
check sh -c "! grep -q -- '-Dgpu_copy=disabled' '$QD/rules'"
checkdesc="and its build depends on libavcodec-dev and libavutil-dev, which the driver's own tests need: the first build on the build server stopped without them"
check grep -q -E "^[[:space:]]+libavcodec-dev," "$QD/control"
check grep -q -E "^[[:space:]]+libavutil-dev$" "$QD/control"
for d in libegl-dev libgles-dev libgbm-dev; do
	checkdesc="its build depends on $d"
	check grep -q -E "^[[:space:]]+$d,?\$" "$QD/control"
done
checkdesc="the changelog says why it came back on, and that playback does not go through it"
check grep -q -F 'exported before it was decoded' "$QD/changelog"
checkdesc="and verify.sh looks for what the GPU copy makes the driver load"
check grep -q -F 'has_words libegl1 libgles2 libgbm1' "$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="the script itself changed: built again"
echo "# the library" >>"$U/scripts/lib-cross.sh"
qc
rc_is 0 "$?"
has buildd_build
checkdesc="a library every package builds with changed: built again too"

echo
echo "== 21. PipeWire's camera plugin and the release target: what is wired where"
# The plugin the archive has is linked to libcamera 0.4, which has no diting
# sensor helper; scripts/build-pipewire-libcamera.sh makes it against the
# libcamera this tree rebuilds (2026-11-28, the owner's decision). And `make
# release` makes both images since the same day: the public half, then
# owner-release.
mk="$SRC/ubuntu-diting/Makefile"
checkdesc="make release is both images: the public half, then owner-release"
check grep -qx 'release: public-release owner-release' "$mk"
checkdesc="the public half keeps a target of its own"
check grep -qx 'public-release:' "$mk"
checkdesc="the from-zero driver's release stage runs the public half only: owner-release is its own stage there"
check grep -q '"release:make public-release"' "$SRC/ubuntu-diting/ci/build-fromzero.sh"
s="$SRC/ubuntu-diting/scripts/build-pipewire-libcamera.sh"
checkdesc="the plugin's build script is there, and a make target names it"
check test -x "$s" && grep -q '^\s*\$(S)/build-pipewire-libcamera.sh' "$mk"
r="$SRC/ubuntu-diting/scripts/build-rootfs.sh"
checkdesc="build-rootfs.sh installs the plugin together with the libcamera packages, installed again like the other local packages"
check grep -qF 'for f in "${LIBCAMERA_DEBS[@]}" "${SPA_CAM_DEBS[@]}"; do' "$r" && grep -qF 'apt-get -y install --reinstall --allow-downgrades --no-install-recommends "${lc[@]}"' "$r"
# the lines that collect the plugin package, run as they are on a tree with
# the package and on one without it: without it the script warns and goes on
# (the first version handed the empty pattern to cp, which stopped the build)
spa="$W/spa"
for d in with without; do
	rm -rf "$spa/$d"; mkdir -p "$spa/$d/debs/libcamera" "$spa/$d/to"
	echo x >"$spa/$d/debs/libcamera/libcamera0.7_1_diting2_arm64.deb"
done
echo x >"$spa/with/debs/libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb"
for d in with without; do
	# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
	bash -c 'set -euo pipefail; warn() { echo "WARN: $*"; }
		OUT="$1"; LIBCAMERA_DEBS=("$OUT/debs/libcamera/libcamera0.7_1_diting2_arm64.deb")
		eval "$(sed -n "/^SPA_CAM_DEBS=()/,/^fi$/p" "$2")"
		lc=()
		for f in "${LIBCAMERA_DEBS[@]}" "${SPA_CAM_DEBS[@]}"; do lc+=("/tmp/debs/${f##*/}"); done
		echo "to install: ${lc[*]}"; cp "${LIBCAMERA_DEBS[@]}" "${SPA_CAM_DEBS[@]}" "$OUT/to/"' _ "$spa/$d" "$r" >"$spa/$d.out" 2>&1
	rc_is 0 "$?"
done
checkdesc="with the plugin package: it goes in with the libcamera packages"
check grep -qx "to install: /tmp/debs/libcamera0.7_1_diting2_arm64.deb /tmp/debs/libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb" "$spa/with.out"
checkdesc="without it: the script warns"
check grep -q "^WARN: no libspa-0.2-libcamera package" "$spa/without.out"
checkdesc="and goes on, copying the libcamera packages alone"
check test "$(ls "$spa/without/to" | wc -l)" = 1
d="$SRC/ubuntu-diting/packages/device-xiaomi-diting"
checkdesc="the device package pins the plugin to the local build"
check grep -qx 'Package: libspa-0.2-libcamera' "$d/etc/libspa-libcamera-diting.pref" && grep -qx 'Pin: version *diting*' "$d/etc/libspa-libcamera-diting.pref"
checkdesc="and installs that pin"
check grep -qx 'etc/libspa-libcamera-diting.pref etc/apt/preferences.d' "$d/debian/install"
v="$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="verify.sh looks for the plugin built here, and for no libcamera 0.4 beside it"
check grep -q "PipeWire's camera plugin is the one built against that libcamera" "$v" && grep -q 'no libcamera 0.4 of the archive in the image' "$v"
l="$SRC/ubuntu-diting/scripts/build-libcamera.sh"
checkdesc="libcamera-doc is not built: the architecture-dependent build dependencies only, the documentation off in meson, -B"
check grep -q 'build-dep --no-install-recommends --arch-only' "$l" && grep -q -- '-Ddocumentation=disabled' "$l" && grep -q -- 'dpkg-buildpackage -B -us -uc' "$l"

echo
echo "== 22. build-pipewire-libcamera.sh before the chroot: what it needs, and the cache"
# With the real lib.sh and a stand-in for the chroot library whose every step
# in the chroot fails: what is tested is what the script does before that,
# and that it does not come back when its inputs and its package are
# unchanged. The steps in the chroot themselves ran for real on the build
# server (2026-11-28).
new_tree
cp "$SRC"/tools/src/nothp.c "$TEST_TOP/tools/src/"
cp "$SRC"/ubuntu-diting/scripts/build-pipewire-libcamera.sh "$U/scripts/"
cat >"$U/scripts/lib-buildd.sh" <<'LB'
# Stand-in for the chroot library: records what it is asked for; the first
# step in the chroot fails, which is where this test ends
CH="$TEST_TOP/ubuntu-diting/work/build-chroot-trixie-arm64"
buildd_setup() { mkdir -p "$CH/build"; echo "buildd_setup $*" >>"${TEST_TOP:?}/buildd.log"; }
buildd_src() { echo "buildd_src" >>"${TEST_TOP:?}/buildd.log"; }
cross_meson_file() { echo /etc/diting/meson-cross.ini; }
inch() { echo "inch $*" >>"${TEST_TOP:?}/buildd.log"; return 1; }
LB
pw() { # pw [VAR=value]...: the script, in the throwaway tree
	local e=()
	while [ $# -gt 0 ] && [ "${1%%=*}" != "$1" ]; do e+=("$1"); shift; done
	: >"$TEST_TOP/buildd.log"
	(cd "$TEST_TOP" && env PATH="$W/bin:$PATH" "${e[@]}" \
		"$TEST_TOP/ubuntu-diting/scripts/build-pipewire-libcamera.sh" >"$W/out.txt" 2>&1)
}
pw
rc_not 0 "$?"
expect "run make libcamera first"
out="$U/output/debs/libcamera"
mkdir -p "$out"
echo dev >"$out/libcamera-dev_0.7.1-1~bpo13+1diting2_arm64.deb"
echo lib >"$out/libcamera0.7_0.7.1-1~bpo13+1diting2_arm64.deb"
pw
rc_not 0 "$?"
expect "cannot be installed"
has buildd_setup
has buildd_src
absent "$U/output/debs/libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb"
# the stamp of an earlier build, made with the script's own inputs and helper
echo plugin >"$U/output/debs/libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb"
libs eval 'dev="$(ls "$OUT"/debs/libcamera/libcamera-dev_*diting*_arm64.deb | sort -V | tail -1)"
	lib="$(ls "$OUT"/debs/libcamera/libcamera0.7_*diting*_arm64.deb | sort -V | tail -1)"
	key="$(cache_key "@$UD/scripts/build-pipewire-libcamera.sh" "@$dev" "@$lib" "1.4.2-1" "1.4.9-1~bpo13+2" "$(build_way cross)")"
	cache_put libspa-0.2-libcamera "$key" "debs/libspa-0.2-libcamera_*_arm64.deb"'
present "$U/output/cache/libspa-0.2-libcamera.stamp"
pw
rc_is 0 "$?"
checkdesc="the same inputs, the package still there: not built again, and no chroot asked for"
check test ! -s "$TEST_TOP/buildd.log"
expect "not built again"
echo "# a byte more" >>"$out/libcamera-dev_0.7.1-1~bpo13+1diting2_arm64.deb"
pw
rc_not 0 "$?"
checkdesc="the libcamera the plugin is built against changed: built again"
has buildd_setup

echo
echo "== 23. The first image on the phone (2026-11-28): the firmware, the first mount, the login screen"
# Three things the first boot of Debian 13 on the phone got wrong, each
# fixed where it was wrong: diting-firmware-setup asked fsck.erofs for an
# option erofs-utils 1.8 does not have; one block of the freshly flashed
# root filesystem was not what the image said, and nothing looked before the
# kernel mounted it; the login screen's keyboard button was small text in a
# corner.
d="$SRC/ubuntu-diting/packages/device-xiaomi-diting"
fw="$SRC/ubuntu-diting/packages/diting-firmware-setup/diting-firmware-setup"

# --- diting-firmware-setup: the three ways of reading the vendor image, on stand-ins
# for fsck.erofs and mount: the lines of the script that do it are run as they are.
awk '/^vendor_dirs=/{on = 1} on {print} on && /^}$/ && ++closed == 2 {exit}' "$fw" >"$W/take.sh"
grep -q '^take_vendor_dirs() {' "$W/take.sh"
cat >"$W/bin/fsck.erofs" <<'E'
#!/bin/bash
# Stand-in for fsck.erofs: knows --path only when SUPPORTS_PATH is yes
if [ "${1:-}" = --help ]; then
	[ "${SUPPORTS_PATH:-}" = yes ] && echo "  --path=X  extract the one path X"
	echo "  --extract[=X]  extract to X"
	exit 0
fi
echo "fsck.erofs $*" >>"${TEST_TOP:?}/calls.log"
extract="" path=""
for a in "$@"; do case "$a" in --extract=*) extract="${a#--extract=}" ;; --path=*) path="${a#--path=}" ;; esac; done
mkdir -p "$extract"
[ -z "$path" ] || echo "from --path $path" >"$extract/file"
[ -n "$path" ] || for p in /firmware /etc/acdbdata/ukee_mtp /etc/sensors /lib64/camera; do
	mkdir -p "$extract$p"; echo "from the whole image" >"$extract$p/file"
done
E
cat >"$W/bin/mount" <<'M'
#!/bin/bash
# Stand-in for mount: the read-only erofs mount either shows the four
# directories (one less with MISSING set), or fails as a kernel without erofs
[ "${MOUNT_WORKS:-}" = yes ] || exit 32
last="${!#}"; image="${@: -2:1}"
echo "mount $*" >>"${TEST_TOP:?}/calls.log"
for p in /firmware /etc/acdbdata/ukee_mtp /etc/sensors /lib64/camera; do
	[ "${p#*/}" != "${MISSING:-}" ] || continue
	mkdir -p "$last$p"; echo "from the mount" >"$last$p/file"
done
echo "$image" >"$last/image-name"
M
cat >"$W/bin/umount" <<'U'
#!/bin/bash
echo "umount $*" >>"${TEST_TOP:?}/calls.log"
U
chmod +x "$W/bin/"*
take() { # take [VAR=value]...: the lines of the script, on a tree of their own
	local e=() out
	while [ $# -gt 0 ] && [ "${1%%=*}" != "$1" ]; do e+=("$1"); shift; done
	rm -rf "$W/t"; mkdir -p "$W/t/tree/vendor" "$W/t/work/vendor-image"
	: >"$W/calls.log"
	local rc=0
	out="$(env PATH="$W/bin:$PATH" TEST_TOP="$W" tree="$W/t/tree" work="$W/t/work" "${e[@]}" \
		bash -c 'say() { echo "say: $*"; }; . "$1"; take_vendor_dirs /dev/mapper/test' _ "$W/take.sh" 2>&1)" || rc=$?
	echo "$out" >"$W/out.txt"
	return "$rc"
}
echo "-- where fsck.erofs has --path (Ubuntu 26.04): as before, the four paths"
take SUPPORTS_PATH=yes
rc_is 0 "$?"
checkdesc="four calls, each with --path"
check test "$(grep -c -- '--path=' "$W/calls.log")" = 4
checkdesc="the four directories in the tree, each from its --path"
check test "$(cat "$W"/t/tree/vendor/firmware/file "$W"/t/tree/vendor/etc/sensors/file "$W"/t/tree/vendor/etc/acdbdata/ukee_mtp/file "$W"/t/tree/vendor/lib64/camera/file | sort -u | wc -l)" = 4
echo "-- where it has not, and the kernel mounts erofs (Debian 13 on the phone)"
take MOUNT_WORKS=yes
rc_is 0 "$?"
checkdesc="mounted read-only once, unmounted once; fsck.erofs not asked"
check test "$(grep -c '^mount -t erofs -o ro ' "$W/calls.log")" = 1 && test "$(grep -c '^umount ' "$W/calls.log")" = 1 && test ! -s "$(grep -v '^mount\|^umount' "$W/calls.log")"
checkdesc="the four directories in the tree, from the mount"
check test "$(cat "$W"/t/tree/vendor/firmware/file "$W"/t/tree/vendor/etc/acdbdata/ukee_mtp/file "$W"/t/tree/vendor/etc/sensors/file "$W"/t/tree/vendor/lib64/camera/file | sort -u)" = "from the mount"
checkdesc="nothing of the mount point was copied along: the tree has the four directories and no image-name file"
check test "$(cd "$W/t/tree/vendor" && find . -type f | wc -l)" = 4
echo "-- where it has not, and the kernel cannot mount the image"
take
rc_is 0 "$?"
checkdesc="the whole image extracted once, with no --path; no mount left"
check test "$(grep -c '^fsck.erofs -d0 --extract=.* --no-preserve /dev/mapper/test$' "$W/calls.log")" = 1 && test "$(grep -c -- '--path=' "$W/calls.log")" = 0 && test "$(grep -c '^umount' "$W/calls.log")" = 0
checkdesc="the four directories in the tree, from the whole image"
check test "$(cat "$W"/t/tree/vendor/firmware/file "$W"/t/tree/vendor/lib64/camera/file | sort -u)" = "from the whole image"
checkdesc="it says what it did"
expect "say: fsck.erofs has no --path and the kernel cannot mount the image: extracting all of it"
echo "-- the image mounted, but without one of the directories"
take MOUNT_WORKS=yes MISSING=etc/sensors
rc_not 0 "$?"
expect "say: the vendor image has no /etc/sensors"
checkdesc="the mount is unmounted all the same"
check test "$(grep -c '^umount ' "$W/calls.log")" = 1
checkdesc="the package is at 0.1.5"
grep -q '^diting-firmware-setup (0.1.5) ' "$SRC/ubuntu-diting/packages/diting-firmware-setup/debian/changelog"

# --- the unit tries once per version of the package
u="$SRC/ubuntu-diting/packages/diting-firmware-setup/debian/diting-firmware-setup.service"
checkdesc="the unit asks the script whether there is something to do, and starts it without a shell around it"
check grep -qx 'ExecCondition=/usr/sbin/diting-firmware-setup --pending' "$u" && grep -qx 'ExecStart=/usr/sbin/diting-firmware-setup --reboot' "$u"
mkdir -p "$W/pbin"
cat >"$W/pbin/dpkg-query" <<'Q'
#!/bin/sh
# Stand-in for dpkg-query: the version of the package is FW_VERSION
[ "$*" = "-W -f \${Version}\n diting-firmware-setup" ] || exec "$REAL_DPKG_QUERY" "$@"
echo "${FW_VERSION:-0.1.5}"
Q
chmod +x "$W/pbin/dpkg-query"
pending() { # pending: --pending as the unit runs it; 0 to run, 1 to skip
	local rc=0
	env PATH="$W/pbin:$PATH" REAL_DPKG_QUERY="$(command -v dpkg-query)" DITING_FW_STATE="$W/state" DITING_FW_MANIFEST="$W/manifest" \
		bash "$fw" --pending >/dev/null 2>&1 || rc=$?
	echo "$rc"
}
rm -rf "$W/state" "$W/manifest"
checkdesc="no firmware package yet, no failed attempt: run"
check test "$(pending)" = 0
echo "0.1.5" >"$W/manifest"
checkdesc="the firmware package is installed: never again"
check test "$(pending)" = 1
rm -f "$W/manifest"; mkdir -p "$W/state"; echo 0.1.5 >"$W/state/failed"
checkdesc="this version failed before: skip"
check test "$(pending)" = 1
: >"$W/state/failed"
checkdesc="the marker of a version before 0.1.5 is empty: that is another version, so run"
check test "$(pending)" = 0
echo 0.1.4 >"$W/state/failed"
checkdesc="a failed attempt of another version: run"
check test "$(pending)" = 0
checkdesc="the script outside a phone stops at its first partition, as it must here"
rm -rf "$W/state"
out="$(env PATH="$W/pbin:$PATH" REAL_DPKG_QUERY="$(command -v dpkg-query)" DITING_FW_STATE="$W/state" bash "$fw" --slot a 2>&1)"
rc_not 0 "$?"
checkdesc="it says which partition it lacks"
check grep -qF "no partition modem_a" <<<"$out"
present "$W/state/failed"
checkdesc="and leaves the version of the package in the marker"
check test "$(cat "$W/state/failed")" = 0.1.5
rm -rf "$W/state"
out="$(env PATH="$W/pbin:$PATH" REAL_DPKG_QUERY="$(command -v dpkg-query)" DITING_FW_STATE="$W/state" bash "$fw" --build-only "$W/bo" --slot a 2>&1)"
rc_not 0 "$?"
checkdesc "--build-only tries nothing on a phone, so it leaves no marker"
absent "$W/state/failed"
checkdesc="and nothing of its work directory"
check test "$(ls -d /var/tmp/diting-firmware.* 2>/dev/null | wc -l)" = 0

# --- the first mount of an image is checked: the initramfs script on a small ext4
fm="$d/initramfs-tools/scripts/local-premount/diting-first-mount"
checkdesc="the device package installs the script, and its hook puts dumpe2fs in the initramfs"
check grep -qx 'initramfs-tools/scripts/local-premount/diting-first-mount usr/share/initramfs-tools/scripts/local-premount' "$d/debian/install" && grep -q '^copy_exec /usr/sbin/dumpe2fs' "$d/initramfs-tools/hooks/diting"
img="$W/first-mount.img"
truncate -s 64M "$img" && mkfs.ext4 -q -F -b 4096 "$img"
checkdesc="a freshly made filesystem was never mounted: count 0"
check test "$(dumpe2fs -h "$img" 2>/dev/null | sed -n 's/^Mount count:[[:space:]]*//p')" = 0
first_mount() { # first_mount: the script as the initramfs runs it, with its logging stand-ins
	(ROOT="$img" ROOTFSTYPE=ext4 FSCK_LOGFILE="$W/fsck.log" bash -c '
		log_begin_msg() { echo "BEGIN: $*"; }
		log_end_msg() { echo "END"; }
		panic() { echo "PANIC: $*"; exit 99; }
		. "$1"' _ "$fm" 2>&1)
	echo "status $?"
}
: >"$W/fsck.log"
echo "-- the block bitmap of the last group all 0xff, as it came out of the flashing"
bb="$(dumpe2fs "$img" 2>/dev/null | awk '/Block bitmap at/ {n = $4} END {print n}')"
checkdesc="the block bitmap of the one block group is found: block $bb"
check test -n "$bb"
tr '\0' '\377' </dev/zero | head -c 4096 | dd of="$img" bs=4096 seek="$bb" conv=notrunc status=none
e2fsck -fn "$img" >"$W/before.txt" 2>&1
rc_not 0 "$?"
checkdesc="e2fsck sees it before: not clean"
grep -q "Block bitmap differences\|bad checksum\|checksum" "$W/before.txt"
echo "-- the script"
out="$(first_mount)"
rc_is 0 "$?"
expect2() { checkdesc="the script: $1"; check grep -qF -- "$1" <<<"$out"; }
expect2 "First mount of this image"
expect2 "END"
checkdesc="no panic"
check test "$(grep -c PANIC <<<"$out")" = 0
checkdesc="e2fsck ran on it, and corrected something"
grep -q "Pass 1" "$W/fsck.log" && grep -qi "corrected\|Fix" "$W/fsck.log"
e2fsck -fn "$img" >"$W/after.txt" 2>&1
st=$?
checkdesc="e2fsck after: clean"
check test "$st" = 0
echo "-- a filesystem that was mounted before is left to the ordinary check"
# s_mnt_count is what the kernel counts mounts in (tune2fs -C leaves it at 0
# here: the mount count is deprecated in e2fsprogs, and not used with no maximum)
debugfs -w -R "ssv mnt_count 1" "$img" >/dev/null 2>&1
checkdesc="mount count set to 1"
check test "$(dumpe2fs -h "$img" 2>/dev/null | sed -n 's/^Mount count:[[:space:]]*//p')" = 1
before="$(wc -c <"$W/fsck.log")"
out="$(first_mount)"
rc_is 0 "$?"
checkdesc="nothing run, nothing said"
check test "$(wc -c <"$W/fsck.log")" = "$before" && test "$out" = "status 0"
echo "-- what cannot be repaired in preen mode is for a person"
debugfs -w -R "ssv mnt_count 0" "$img" >/dev/null 2>&1
(ROOT="$img" ROOTFSTYPE=ext4 FSCK_LOGFILE="$W/fsck.log" bash -c '
	log_begin_msg() { :; }; log_end_msg() { :; }; panic() { echo "PANIC: $*"; exit 99; }
	logsave() { shift 3; "$@"; }
	e2fsck() { return 4; }        # errors left uncorrected
	. "$1"' _ "$fm" >"$W/out.txt" 2>&1)
rc_is 99 "$?"
expect "PANIC"

# --- the login screen: breeze with the keyboard among the big buttons
patch_file="$d/sddm/breeze-diting.patch"
r="$SRC/ubuntu-diting/scripts/build-rootfs.sh"
checkdesc="the theme patch is there, for the main file and the metadata"
check test -s "$patch_file" && grep -q '^--- a/Main.qml$' "$patch_file" && grep -q '^+Theme-Id=breeze-diting$' "$patch_file"
checkdesc="the patch puts the keyboard among the action buttons, with an icon the breeze icon theme has, and hides the old one"
check grep -q '^+                        icon.name: inputPanel.keyboardActive ? "input-keyboard-virtual-hide" : "input-keyboard-virtual-show"$' "$patch_file" && grep -q '^+                        text: i18ndc("plasma-desktop-sddm-theme", "Button to show/hide virtual keyboard", "Virtual Keyboard")$' "$patch_file" && grep -q '^+                visible: false$' "$patch_file"
checkdesc="in both lists of the action buttons"
check test "$(grep -c '^+                        visible: inputPanel.status === Loader.Ready$' "$patch_file")" = 2
checkdesc="build-rootfs.sh copies the breeze of the image, applies it exactly, and names the result"
check grep -qF 'cp -a "$ROOT/usr/share/sddm/themes/breeze" "$ROOT/usr/share/sddm/themes/breeze-diting"' "$r" && grep -qF 'patch -p1 --fuzz=0' "$r" && grep -qx 'Current=breeze-diting' "$r"
checkdesc="plasma-disks, which brings smartd, is left out of the desktop"
check grep -qx 'plasma-disks-' "$SRC/ubuntu-diting/config/packages-desktop.list"
v="$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="verify.sh looks for the theme by name, and for what the initramfs holds"
check grep -q "the login screen's theme is named there: breeze-diting" "$v" && grep -q "the initramfs checks the first mount of an image" "$v" && grep -q 'no smartd in the image' "$v"

echo
echo "== 24. The account of the images is debian (2026-11-29): the lines of build-rootfs.sh, run for real"
# The lines that make the account are taken out of build-rootfs.sh and run
# as they are, with in_root running the command here: this container is
# root's to change, and it goes away. So useradd, usermod and passwd do
# their real work on a real user database, on what a tree that goes on from
# an earlier build has (the account ubuntu) and on what a from-zero tree has
# (nothing).
if [ "$(id -u)" != 0 ]; then
	echo "     not root here: skipped"
else
	groupadd -f render >/dev/null 2>&1	# the one of the four groups a plain container has not
	r="$SRC/ubuntu-diting/scripts/build-rootfs.sh"
	awk '/^user="\$\{ROOTFS_USER:-debian\}"/{on = 1} /^keys="\$\{ROOTFS_SSH_PUBKEYS/{exit} on' "$r" >"$W/account.sh"
	grep -q '^old_user="ubuntu"$' "$W/account.sh" && grep -q 'useradd -m -s /bin/bash -G sudo,adm,video,render' "$W/account.sh"
	account() { # account [ROOTFS_PROFILE=…] [VAR=value...]: the lines, in_root being plain
		local e=()
		while [ $# -gt 0 ] && [ "${1%%=*}" != "$1" ]; do e+=("$1"); shift; done
		rm -rf "$W/aroot"; mkdir -p "$W/aroot/etc/sudoers.d"
		(env ROOT="$W/aroot" ROOTFS_PROFILE=owner "${e[@]}" bash -c '
			log() { echo "==> $*"; }; warn() { echo "WARN: $*"; }; die() { echo "ERROR: $*"; exit 1; }
			in_root() { "$@"; }
			. "$1"' _ "$W/account.sh" 2>&1)
	}
	cleanup_users() { userdel -r debian 2>/dev/null; userdel -r ubuntu 2>/dev/null; groupdel debian 2>/dev/null; groupdel ubuntu 2>/dev/null; true; }
	cleanup_users
	echo "-- a from-zero tree: nothing is there, debian is made"
	out="$(account)"
	rc_is 0 "$?"
	checkdesc="debian exists, with a home of its own and bash"
	check test "$(getent passwd debian | cut -d: -f1,6,7)" = "debian:/home/debian:/bin/bash"
	checkdesc="in the four groups"
	check test "$(id -nG debian | tr ' ' '\n' | grep -c -x -e sudo -e adm -e video -e render)" = 4
	checkdesc="locked: no password, SSH only"
	c="$(getent shadow debian)"; grep -q '^debian:[!*]' <<<"$c"
	checkdesc="sudo without a password, for the owner profile"
	grep -qx 'debian ALL=(ALL) NOPASSWD:ALL' "$W/aroot/etc/sudoers.d/90-diting-user"
	echo "-- run again on that tree: nothing changes"
	u="$(id -u debian)"
	out="$(account)"
	rc_is 0 "$?"
	check test "$(id -u debian)" = "$u"
	checkdesc="and no word of a rename"
	check test "$(grep -c renamed <<<"$out")" = 0
	echo "-- the public profile sets the PIN"
	account ROOTFS_PROFILE=public
	rc_is 0 "$?"
	c="$(getent shadow debian | cut -d: -f2)"
	checkdesc="the PIN (147147) is debian's password now"
	check perl -e 'exit(crypt("147147", $ARGV[0]) eq $ARGV[0] ? 0 : 1)' "$c"
	account >/dev/null
	c="$(getent shadow debian)"
	checkdesc="and back on the owner profile it is locked again"
	grep -q '^debian:[!*]' <<<"$c"
	echo "-- a tree that goes on from an earlier build has ubuntu: renamed, home moved along"
	cleanup_users
	useradd -m -s /bin/bash -G sudo,adm,video,render ubuntu && mkdir -p /home/ubuntu/.config/kwin && echo kept >/home/ubuntu/.config/kwin/x
	ou="$(id -u ubuntu)"
	out="$(account)"
	rc_is 0 "$?"
	expect2() { checkdesc="output contains: $1"; check grep -qF -- "$1" <<<"$out"; }
	expect2 "==> the account of the earlier build, ubuntu: renamed to debian"
	checkdesc="ubuntu is gone"
	check test -z "$(getent passwd ubuntu)"
	checkdesc="debian has its uid and its groups"
	check test "$(id -u debian)" = "$ou" && test "$(id -nG debian | tr ' ' '\n' | grep -c -x -e sudo -e adm -e video -e render)" = 4
	checkdesc="the home was moved, with what was in it, and the old one is gone"
	check test -f /home/debian/.config/kwin/x && test ! -e /home/ubuntu
	c="$(getent shadow debian)"
	checkdesc="locked, and sudo without a password under the new name"
	grep -q '^debian:[!*]' <<<"$c" && grep -qx 'debian ALL=(ALL) NOPASSWD:ALL' "$W/aroot/etc/sudoers.d/90-diting-user"
	checkdesc="its own group is renamed too"
	check test "$(id -gn debian)" = debian
	echo "-- and again on that tree: nothing changes"
	out="$(account)"
	rc_is 0 "$?"
	checkdesc="and no word of a rename"
	check test "$(grep -c renamed <<<"$out")" = 0
	cleanup_users
fi

echo
echo "== 25. Wi-Fi: the supplicant is in the base list (2026-11-29: the first images had none)"
l="$SRC/ubuntu-diting/config/packages.list"
checkdesc="config/packages.list names wpasupplicant"
check grep -qx 'wpasupplicant' "$l"
checkdesc="verify.sh looks for it in the image"
check grep -q "wpa_supplicant installed: NetworkManager brings it only as a recommend on Debian" "$SRC/ubuntu-diting/scripts/verify.sh"

echo
echo "== 26. ping of a user: linux-sysctl-defaults is in the base list (2026-11-29: a user's ping said \"Operation not permitted\")"
checkdesc="config/packages.list names linux-sysctl-defaults"
check grep -qx 'linux-sysctl-defaults' "$l"
checkdesc="verify.sh looks for it in the image"
check grep -q "linux-sysctl-defaults installed: Debian's ping has no capability" "$SRC/ubuntu-diting/scripts/verify.sh"

echo
echo "== 27. The voice call daemon starts on Debian 13 (2026-11-29: its PyGObject 3.50 has no GLibUnix.signal_add; the unit restarted every 2 s)"
s="$SRC/ubuntu-diting/packages/device-xiaomi-diting/src/diting-voice-call"
checkdesc="diting-voice-call asks for the GLibUnix version before it imports the module"
check grep -qx '    gi.require_version("GLibUnix", "2.0")' "$s"
checkdesc="a GLibUnix without signal_add falls through to GLib.unix_signal_add: the AttributeError is caught too"
check grep -qx 'except (ImportError, AttributeError, ValueError):' "$s"
checkdesc="the fallback is GLib.unix_signal_add, which PyGObject 3.50 has"
check grep -qx '    signal_add = GLib.unix_signal_add' "$s"
checkdesc="the unit stops restarting it after ten starts in two minutes"
u="$SRC/ubuntu-diting/packages/device-xiaomi-diting/systemd/diting-voice-call.service"
check grep -qx 'StartLimitIntervalSec=120' "$u"
check grep -qx 'StartLimitBurst=10' "$u"

echo
echo "== 28. device-xiaomi-diting: an upgrade acts only on what it changed (2026-11-29: a two-file change regenerated the initramfs and the boot image files, and restarted nothing)"
D="$SRC/ubuntu-diting/packages/device-xiaomi-diting"
X="$W/upgrade"
rm -rf "$X"
mkdir -p "$X/bin" "$X/log"
# Stand-ins for what only a running system has. Each notes what it is asked;
# systemctl's answers come from two lists of unit names.
export UPG_LOG="$X/log/calls" UPG_ACTIVE= UPG_FAILED=
cat >"$X/bin/systemctl" <<'S'
#!/bin/sh
echo "systemctl $*" >>"$UPG_LOG"
for u in "$@"; do :; done
case "$1" in
is-active) case " $UPG_ACTIVE " in *" $u "*) exit 0 ;; esac; exit 3 ;;
is-failed) case " $UPG_FAILED " in *" $u "*) exit 0 ;; esac; exit 1 ;;
esac
exit 0
S
for n in update-initramfs udevadm; do printf '#!/bin/sh\necho "%s $*" >>"$UPG_LOG"\n' "$n" >"$X/bin/$n"; done
printf '#!/bin/sh\necho "dpkg-trigger $*" >>"$UPG_LOG"\nexit 0\n' >"$X/bin/dpkg-trigger"	# taken, as under dpkg
printf '#!/bin/sh\nexit 0\n' >"$X/bin/dpkg-divert"	# the real one is for the real dpkg
chmod +x "$X/bin/"*
PATH="$X/bin:$PATH"

# A few of the package's files, as the installed version has them, in a
# directory that stands for the system ($DPKG_ROOT), with dpkg's file list.
# under(): the environment of a maintainer script that dpkg runs (dpkg sets
# DPKG_RUNNING_VERSION); empty when the postinst is run by hand
under=(DPKG_RUNNING_VERSION=1.22.22)

upg_root() {
	R="$X/root"
	rm -rf "$R"
	mkdir -p "$R/usr/lib/systemd/system" "$R/usr/lib/systemd/journald.conf.d" "$R/usr/lib/udev/rules.d" \
		"$R/usr/libexec/diting" "$R/usr/lib/diting" "$R/usr/sbin" "$R/usr/share/initramfs-tools/hooks" \
		"$R/etc/initramfs-tools/conf.d" "$R/lib/modules/7.2.10-diting" "$R/run/systemd/system" "$R/run/udev" \
		"$R/var/lib/dpkg/info"
	: >"$R/run/udev/control"
	printf 'Package: device-xiaomi-diting\nStatus: install ok installed\nVersion: 0.7.42\n' >"$R/var/lib/dpkg/status"
	w() { printf '%s\n' "$2" >"$R/$1"; }
	w usr/lib/systemd/system/diting-voice-call.service 'Type=simple
ExecStart=/usr/libexec/diting/diting-voice-call'
	w usr/lib/systemd/system/diting-usb-gadget.service 'Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/lib/diting/diting-usb-gadget'
	w usr/lib/systemd/system/diting-audiopd.service 'Type=simple
ExecStart=/usr/sbin/adsprpcd audiopd'
	w usr/lib/systemd/system/diting-modem-redial.service 'Type=simple
ExecStart=/usr/lib/diting/diting-modem-redial'
	w usr/lib/systemd/system/diting-modem-setup.service 'Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/lib/diting/diting-modem-setup'
	w usr/lib/systemd/system/diting-modem-mode.service 'Type=oneshot
ExecStart=/usr/lib/diting/diting-modem-setup'
	w usr/lib/systemd/system/diting-hardware-recovery.service 'Type=simple
ExecStart=/usr/lib/diting/diting-hardware-recovery'
	w usr/lib/systemd/system/diting-wifi-band-steer.service 'Type=simple
ExecStart=/usr/libexec/diting/diting-wifi-band-steer'
	w usr/lib/systemd/journald.conf.d/10-diting-journald.conf ''
	w usr/lib/udev/rules.d/90-diting-sensors.rules ''
	w usr/libexec/diting/diting-voice-call 'import; spawn /usr/libexec/diting/diting-voice-pcm'
	w usr/libexec/diting/diting-voice-pcm 'pcm'
	w usr/libexec/diting/diting-wifi-band-steer 'steer'
	w usr/lib/diting/diting-modem-redial 'calls /usr/lib/diting/diting-modem-setup'
	w usr/lib/diting/diting-modem-setup 'calls /usr/lib/diting/diting-nas-pref'
	w usr/lib/diting/diting-nas-pref 'nas'
	w usr/lib/diting/diting-usb-gadget 'gadget'
	w usr/lib/diting/diting-hardware-recovery 'resets /usr/lib/diting/diting-usb-gadget'
	w usr/sbin/diting-reboot-bootloader 'reboot'
	w usr/share/initramfs-tools/hooks/diting 'copy_exec /usr/lib/diting/diting-usb-gadget'
	w etc/initramfs-tools/conf.d/diting ''
	(cd "$R" && find ./usr ./etc -type f | sed 's|^\./|/|' | sort) >"$R/var/lib/dpkg/info/device-xiaomi-diting.list"
}
# The upgrade: the preinst of the new version; dpkg rewriting every file,
# the changed ones with other content; the postinst. What was asked of the
# system follows the output of postinst in $UPG_OUT.
upg_upgrade() {	# upg_upgrade <old version> <changed files...>
	local old=$1 f
	shift
	: >"$UPG_LOG"
	env ${under[@]+"${under[@]}"} DPKG_ROOT=$R sh "$D/debian/preinst" upgrade 2>/dev/null
	for f in $(sed 's|^|.|' "$R/var/lib/dpkg/info/device-xiaomi-diting.list"); do
		p=${f#.}
		case " $* " in *" $p "*)
			echo "new: $f" >"$R/$f" ;;
		*)	cp -p "$R/$f" "$R/$f.dpkg-new" && mv -f "$R/$f.dpkg-new" "$R/$f" ;;
		esac
	done
	upg_postinst "$old"
}
upg_postinst() {	# the postinst alone, without the preinst's record
	UPG_OUT=$(mktemp)
	: >"$UPG_LOG"
	{ env ${under[@]+"${under[@]}"} DPKG_ROOT=$R sh "$D/debian/postinst" configure "$@"; echo "rc=$?"; } >"$UPG_OUT" 2>&1
	sort "$UPG_LOG" >>"$UPG_OUT"
}
upg_ok() { checkdesc="$1: postinst ends well"; check grep -qxF 'rc=0' "$UPG_OUT"; }
upg_said() { checkdesc="$1: postinst says \"$2\""; check grep -qxF -- "$2" "$UPG_OUT"; }
upg_asked() {	# upg_asked <scenario> <call>...: exactly these were asked of systemctl, update-initramfs and udevadm (the masks aside)
	local got name=$1
	got=$(grep -E '^(systemctl|update-initramfs|dpkg-trigger|udevadm) ' "$UPG_OUT" |
		grep -v -e ' mask ' -e ' is-active ' -e ' is-failed ' | sort | paste -sd ';' -)
	shift
	checkdesc="$name: asked of the system exactly: ${*:-nothing}"
	check test "$got" = "$(printf '%s\n' "$@" | sed '/^$/d' | sort | paste -sd ';' -)"
}
export UPG_ACTIVE='diting-voice-call.service diting-modem-redial.service diting-hardware-recovery.service diting-wifi-band-steer.service diting-usb-gadget.service diting-modem-setup.service'

upg_root
upg_upgrade 0.7.41
upg_ok "nothing changed, dpkg rewrote every file with the same content"
upg_said "nothing changed" 'device-xiaomi-diting: changed: nothing'
upg_asked "nothing changed"
absent "$R/run/device-xiaomi-diting/before"

upg_root
upg_upgrade 0.7.41 /usr/libexec/diting/diting-voice-call
upg_ok "the voice-call program changed"
upg_said "the voice-call program changed" 'device-xiaomi-diting: changed: /usr/libexec/diting/diting-voice-call'
upg_said "the voice-call program changed" 'device-xiaomi-diting: restarted: diting-voice-call.service'
upg_asked "the voice-call program changed" 'systemctl restart diting-voice-call.service'

upg_root
upg_upgrade 0.7.41 /usr/lib/diting/diting-nas-pref
upg_said "nas-pref changed, two levels under the modem-redial daemon" 'device-xiaomi-diting: restarted: diting-modem-redial.service'
upg_said "nas-pref changed: the oneshot units above it wait for the next boot" \
	'device-xiaomi-diting: take effect at the next boot: diting-modem-mode.service diting-modem-setup.service'
upg_asked "nas-pref changed" 'systemctl restart diting-modem-redial.service'

upg_root
upg_upgrade 0.7.41 /usr/lib/diting/diting-usb-gadget
upg_said "the usb-gadget program changed: the hook copies it into the initramfs" \
	'device-xiaomi-diting: initramfs: what this package puts into it changed; regenerated at the end of this dpkg run'
upg_said "the usb-gadget program changed: the daemon that calls it, never the gadget itself" \
	'device-xiaomi-diting: restarted: diting-hardware-recovery.service'
upg_asked "the usb-gadget program changed" 'systemctl restart diting-hardware-recovery.service' 'dpkg-trigger --no-await update-initramfs'

upg_root
UPG_ACTIVE='diting-modem-redial.service diting-usb-gadget.service'
UPG_FAILED=diting-voice-call.service
upg_upgrade 0.7.41 /usr/share/initramfs-tools/hooks/diting /usr/lib/systemd/system/diting-voice-call.service \
	/usr/lib/systemd/system/diting-wifi-band-steer.service /usr/lib/udev/rules.d/90-diting-sensors.rules \
	/usr/lib/systemd/journald.conf.d/10-diting-journald.conf
upg_ok "a hook, two unit files, a udev rule and a journald drop-in changed; voice-call is failed, wifi-band-steer not running"
upg_said "that: a daemon that failed is started again" 'device-xiaomi-diting: restarted: diting-voice-call.service'
upg_said "that: one that does not run is left for the next boot" \
	'device-xiaomi-diting: take effect at the next boot: diting-wifi-band-steer.service(not running)'
upg_said "that: udev re-reads its rules" 'device-xiaomi-diting: udev rules reloaded'
upg_asked "that" 'systemctl daemon-reload' 'systemctl restart diting-voice-call.service' 'systemctl try-restart systemd-journald.service' \
	'udevadm control --reload' 'dpkg-trigger --no-await update-initramfs'

upg_root
: >"$UPG_LOG"
DPKG_ROOT=$R sh "$D/debian/preinst" upgrade 2>/dev/null
rm "$R/usr/lib/diting/diting-nas-pref"
printf 'new\n' >"$R/usr/lib/diting/diting-new-helper"
printf '/usr/lib/diting/diting-new-helper\n' >>"$R/var/lib/dpkg/info/device-xiaomi-diting.list"
upg_postinst 0.7.41
upg_ok "a file left with the old version and one came with the new"
upg_said "a file left with the old version and one came with the new" \
	'device-xiaomi-diting: changed: /usr/lib/diting/diting-nas-pref /usr/lib/diting/diting-new-helper'
upg_asked "a file left with the old version and one came with the new: the daemon that ran it, two levels down" 'systemctl restart diting-modem-redial.service'

upg_root
upg_upgrade 0.7.41 /usr/lib/systemd/system/diting-audiopd.service
upg_said "the audiopd unit file changed: systemd re-reads, and that is all" 'device-xiaomi-diting: changed: /usr/lib/systemd/system/diting-audiopd.service'
upg_asked "the audiopd unit file changed" 'systemctl daemon-reload'

upg_root
upg_postinst
upg_ok "a first installation"
upg_asked "a first installation: the initramfs, and nothing started" 'dpkg-trigger --no-await update-initramfs'

upg_root
under=()
upg_postinst
upg_ok "a first installation by hand, without dpkg"
upg_said "a first installation by hand: the initramfs by the command, now" 'device-xiaomi-diting: initramfs regenerated (first installed)'
upg_asked "a first installation by hand" 'update-initramfs -u -k 7.2.10-diting'

upg_root
UPG_FAILED= UPG_ACTIVE='diting-voice-call.service diting-modem-redial.service diting-hardware-recovery.service diting-wifi-band-steer.service diting-usb-gadget.service diting-modem-setup.service'
upg_upgrade 0.7.41 /usr/lib/diting/diting-usb-gadget
upg_said "the usb-gadget program changed, by hand: nothing is noted for a later dpkg run" \
	'device-xiaomi-diting: initramfs regenerated (what this package puts into it changed)'
upg_asked "the usb-gadget program changed, by hand" 'systemctl restart diting-hardware-recovery.service' 'update-initramfs -u -k 7.2.10-diting'
under=(DPKG_RUNNING_VERSION=1.22.22)

upg_root
upg_postinst 0.7.42
upg_ok "dpkg-reconfigure: the same version, no record"
upg_asked "dpkg-reconfigure"

upg_root
UPG_FAILED=
UPG_ACTIVE='diting-voice-call.service diting-modem-redial.service diting-hardware-recovery.service diting-wifi-band-steer.service diting-usb-gadget.service diting-modem-setup.service'
upg_postinst 0.7.41
upg_ok "an upgrade that lost its record (interrupted by a reboot): as if everything changed"
upg_said "an upgrade that lost its record" 'device-xiaomi-diting: could not tell what changed, acting as if every file had'
upg_said "an upgrade that lost its record: the oneshot units still wait for the next boot" \
	'device-xiaomi-diting: take effect at the next boot: diting-modem-mode.service diting-modem-setup.service'
upg_asked "an upgrade that lost its record: every daemon that runs, never the gadget nor the audio PD" \
	'systemctl daemon-reload' 'systemctl restart diting-hardware-recovery.service' 'systemctl restart diting-modem-redial.service' \
	'systemctl restart diting-voice-call.service' 'systemctl restart diting-wifi-band-steer.service' \
	'systemctl try-restart systemd-journald.service' 'systemctl try-restart systemd-timesyncd.service' \
	'udevadm control --reload' 'dpkg-trigger --no-await update-initramfs'
PATH=${PATH#"$X/bin:"}

# what the hook copies in from this package is an input of the initramfs for postinst
for src in $(sed -n 's/^copy_exec \([^ ]*\).*/\1/p' "$D/initramfs-tools/hooks/diting"); do
	case $src in /usr/lib/diting/*|/usr/sbin/diting-*) ;; *) continue ;; esac
	checkdesc="every file of this package that the initramfs hook copies in is one for postinst: $src"
	check grep -qF -- "-e '^$src\$'" "$D/debian/postinst"
done
checkdesc="debhelper adds no update-initramfs trigger: it regenerated the initramfs at every install (seen on the phone); postinst asks for it"
check grep -q -E '^[[:space:]]*dh_installinitramfs --noscripts' "$D/debian/rules"
checkdesc="the changelog, different in any two versions, is not a change that postinst reports or acts on"
check grep -q -F '$2 ~ /^\/usr\/share\/doc\//' "$D/debian/postinst"
checkdesc="debhelper still neither starts nor stops anything of the package: postinst restarts what changed, and nothing else"
check grep -q -- '--no-start --no-stop-on-upgrade' "$D/debian/rules"

echo
echo "== 29. The screen turns with a pointing device connected: KWin stays in the tablet mode (2026-11-29: a Bluetooth mouse that reconnected after a boot left it from auto-rotating)"
B="$SRC/ubuntu-diting/scripts/build-rootfs.sh"
checkdesc="the skeleton's kwinrc sets TabletMode=on: KWin auto-rotates only in the tablet mode, and a pointing device takes it out of that"
check grep -qx 'TabletMode=on' "$B"
checkdesc="an account that exists already (a tree that goes on from an earlier build) gets it too"
check grep -q -F 'kwriteconfig6 --file "/home/$user/.config/kwinrc" --group Input --key TabletMode on' "$B"
checkdesc="verify.sh looks for it in the skeleton's kwinrc and in the account's"
check grep -q -F "the skeleton's kwinrc keeps KWin in the tablet mode" "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F "the account's kwinrc does too" "$SRC/ubuntu-diting/scripts/verify.sh"

echo
echo "== 30. KWin's input method follows the keyboards attached (2026-11-29: under Maliit a physical keyboard only types Latin, and with a keyboard and a mouse connected the on-screen keyboard still came up): diting-input-method, a user unit"
P="$SRC/ubuntu-diting/packages/device-xiaomi-diting"
M="$P/src/diting-input-method"
checkdesc="diting-input-method parses"
check bash -n "$M"
for line in 'ExecStart=/usr/lib/diting/diting-input-method' 'After=graphical-session.target' 'PartOf=graphical-session.target' \
	'WantedBy=graphical-session.target'; do
	checkdesc="the user unit has the line: $line"
	check grep -qxF "$line" "$P/systemd/diting-input-method.service"
done
for l in 'src/diting-input-method usr/lib/diting' 'systemd/diting-input-method.service usr/lib/systemd/user' \
	'systemd/10-diting-user.preset usr/lib/systemd/user-preset' 'etc/xdg/fcitx5/profile etc/xdg/fcitx5' \
	'gsettings/10-diting-maliit.gschema.override usr/share/glib-2.0/schemas' \
	'src/diting-maliit-settings usr/lib/diting' 'applications/diting-maliit-settings.desktop usr/share/applications'; do
	checkdesc="the package installs: $l"
	check grep -qxF "$l" "$P/debian/install"
done
checkdesc="the user preset enables the unit (systemd's own 90-systemd.preset disables everything)"
check grep -qxF 'enable diting-input-method.service' "$P/systemd/10-diting-user.preset"
checkdesc="the image has fcitx5 with its pinyin engine"
check grep -qxF 'fcitx5-pinyin' "$SRC/ubuntu-diting/config/packages-desktop.list"
checkdesc="and the package says it needs it (the line continues on the next one)"
check sh -c "tr -d '\n' < '$P/debian/control' | grep -q -E 'Recommends:.*fcitx5-pinyin'"
checkdesc="the default profile of fcitx5 has the English layout"
check grep -qxF 'Name=keyboard-us' "$P/etc/xdg/fcitx5/profile"
checkdesc="and pinyin"
check grep -qxF 'Name=pinyin' "$P/etc/xdg/fcitx5/profile"
checkdesc="the Maliit keyboard has simplified Chinese (pinyin) enabled beside English: Debian's default is English only"
check grep -qxF "enabled-languages=['en', 'zh-hans']" "$P/gsettings/10-diting-maliit.gschema.override"
checkdesc="verify.sh looks for the program and the packages in the image"
check grep -q -F 'diting-input-method' "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F 'fcitx5-pinyin' "$SRC/ubuntu-diting/scripts/verify.sh"

# The program against stand-ins: what kwinrc says and what is written to it,
# and the udev database.
I="$W/input-method"
rm -rf "$I"
mkdir -p "$I/bin" "$I/desktop"
: >"$I/desktop/fcitx5.desktop"
: >"$I/desktop/maliit.desktop"
export IM_LOG="$I/log" IM_STATE="$I/state" IM_DB="$I/udevdb"
export INPUT_METHOD_FCITX="$I/desktop/fcitx5.desktop" INPUT_METHOD_MALIIT="$I/desktop/maliit.desktop"
cat >"$I/bin/udevadm" <<'S'
#!/bin/sh
case "$1" in
info) cat "$IM_DB" ;;
# the monitor: its two-line heading; one event IM_EVENT_AT seconds later, unless never
monitor)
	echo "monitor will print the received events for:"
	echo "UDEV - the event which udev sends out after rule processing"
	[ "${IM_EVENT_AT:-never}" = never ] || { sleep "$IM_EVENT_AT"; echo "UDEV  [1.0] add      /devices/virtual/input/input14/event5 (input)"; }
	exec sleep 20 ;;
esac
S
cat >"$I/bin/kreadconfig6" <<'S'
#!/bin/sh
[ -e "$IM_STATE" ] && cat "$IM_STATE"
exit 0
S
cat >"$I/bin/kwriteconfig6" <<'S'
#!/bin/sh
echo "kwriteconfig6 $*" >>"$IM_LOG"
prev=
for a in "$@"; do
	[ "$prev" = InputMethod ] && printf '%s\n' "$a" >"$IM_STATE"
	prev=$a
done
S
chmod +x "$I/bin/"*
PATH="$I/bin:$PATH"
block() {	# a device of the udev database, as `udevadm info --export-db` prints it: block <syspath> <properties...>
	printf 'P: %s\n' "$1"
	shift
	local e
	for e in "$@"; do printf 'E: %s\n' "$e"; done
	echo
}
phone() {	# the phone's own input devices: keys that are not a keyboard, the touch screen
	block /devices/platform/gpio-keys/input/input2 'NAME=gpio-keys' 'ID_INPUT=1' 'ID_INPUT_KEY=1'
	block /devices/platform/gpio-keys/input/input2/event2 'DEVNAME=/dev/input/event2' 'ID_INPUT=1' 'ID_INPUT_KEY=1'
	block /devices/platform/soc/990000.spi-cs-0/input/input3 'NAME=STM FTM5 Touch' 'ID_INPUT=1' 'ID_INPUT_TOUCHSCREEN=1'
	block /devices/platform/soc/990000.spi-cs-0/input/input3/event3 'DEVNAME=/dev/input/event3' 'ID_INPUT=1' 'ID_INPUT_TOUCHSCREEN=1'
}
keyboard() {	# a Bluetooth keyboard: its input device carries the mark too, and has no event node
	block /devices/virtual/misc/uhid/0005:04E8:7021.0004/input/input12 'NAME=B.O.W Keyboard' 'ID_INPUT=1' 'ID_INPUT_KEYBOARD=1'
	block /devices/virtual/misc/uhid/0005:04E8:7021.0004/input/input12/event6 'DEVNAME=/dev/input/event6' 'ID_INPUT=1' 'ID_INPUT_KEYBOARD=1' 'ID_BUS=bluetooth'
}
mouse() {
	block /devices/virtual/misc/uhid/0005:04E8:7021.0005/input/input13 'NAME=B.O.W Mouse' 'ID_INPUT=1' 'ID_INPUT_MOUSE=1'
	block /devices/virtual/misc/uhid/0005:04E8:7021.0005/input/input13/event7 'DEVNAME=/dev/input/event7' 'ID_INPUT=1' 'ID_INPUT_MOUSE=1' 'ID_BUS=bluetooth'
}
im_once() {	# im_once <what kwinrc says, or nothing> <devices...>: the program, applied once
	rm -f "$IM_STATE" "$IM_LOG"
	[ -z "${1:-}" ] || printf '%s\n' "$1" >"$IM_STATE"
	shift
	{ phone; "$@"; } >"$IM_DB"
	"$M" --once >"$W/out.txt" 2>&1
}
im_wrote() {	# im_wrote <what happened> <desktop file>: that one switch, announced on the session bus
	checkdesc="$1: switched to ${2##*/}, and that is the only write"
	check test "$(cat "$IM_LOG" 2>/dev/null)" = "kwriteconfig6 --notify --file kwinrc --group Wayland --key InputMethod $2"
}
im_quiet() {
	checkdesc="$1: kwinrc is not written"
	check test ! -e "$IM_LOG"
}

im_once "$INPUT_METHOD_MALIIT"
im_quiet "no keyboard attached, Maliit already"
checkdesc="no keyboard attached, Maliit already: says nothing"
check test ! -s "$W/out.txt"
im_once "$INPUT_METHOD_FCITX"
im_wrote "no keyboard attached, fcitx5 still" "$INPUT_METHOD_MALIIT"
expect "start: no keyboard, KWin's input method -> maliit.desktop"
im_once "$INPUT_METHOD_MALIIT" keyboard
im_wrote "a Bluetooth keyboard attached" "$INPUT_METHOD_FCITX"
expect "start: a keyboard is attached, KWin's input method -> fcitx5.desktop"
im_once "$INPUT_METHOD_FCITX" keyboard
im_quiet "a keyboard attached, fcitx5 already"
im_once "$INPUT_METHOD_FCITX" mouse
im_wrote "a mouse alone: Maliit stays, there has to be a way to type" "$INPUT_METHOD_MALIIT"
im_once "$INPUT_METHOD_MALIIT" keyboard mouse
im_wrote "a keyboard and a mouse" "$INPUT_METHOD_FCITX"
rm "$INPUT_METHOD_FCITX"
im_once "$INPUT_METHOD_MALIIT" keyboard
im_quiet "a keyboard attached but fcitx5 is not installed: left as it is"
: >"$INPUT_METHOD_FCITX"
im_once "" keyboard
im_wrote "nothing in kwinrc yet" "$INPUT_METHOD_FCITX"

# the loop: watching udev, a keyboard attached later switches
: >"$IM_LOG"
printf '%s\n' "$INPUT_METHOD_MALIIT" >"$IM_STATE"
phone >"$IM_DB"
IM_EVENT_AT=3 "$M" >"$W/out.txt" 2>&1 &
im=$!
sleep 1.5		# started: applied once, nothing to do
keyboard >>"$IM_DB"	# a keyboard is attached, and udev tells of it
sleep 4		# (after 3 s), then a second of quiet
kill "$im" 2>/dev/null
wait "$im" 2>/dev/null
checkdesc="watching udev: a keyboard attached later switches to fcitx5"
check test "$(cat "$IM_STATE" 2>/dev/null)" = "$INPUT_METHOD_FCITX"
expect "udev: a keyboard is attached, KWin's input method -> fcitx5.desktop"
checkdesc="and that is the only write: the start had nothing to do"
check test "$(wc -l <"$IM_LOG")" -eq 1
PATH=${PATH#"$I/bin:"}

# The settings page of the Maliit keyboard: the "Settings…" item of its menu
# opens settings://system/language, which nothing answered (KIO: "Could not
# read file"). The desktop file claims the scheme for the script, which
# shows the layouts to choose from.
M2="$P/src/diting-maliit-settings"
checkdesc="diting-maliit-settings parses"
check bash -n "$M2"
checkdesc="the desktop file claims the scheme the keyboard's menu opens"
check grep -qxF 'MimeType=x-scheme-handler/settings;' "$P/applications/diting-maliit-settings.desktop"
checkdesc="and runs the script"
check grep -qxF 'Exec=/usr/lib/diting/diting-maliit-settings %u' "$P/applications/diting-maliit-settings.desktop"
checkdesc="the package says it needs the dialog"
check sh -c "tr -d '\n' < '$P/debian/control' | grep -q -E 'Recommends:.*kdialog'"
checkdesc="verify.sh looks for both in the package and in the image"
check grep -q -F 'diting-maliit-settings' "$SRC/ubuntu-diting/scripts/verify.sh"
# the script against stand-ins: the dialog returns MS_OUT with status MS_RC; gsettings answers MS_ENABLED and MS_ACTIVE
J="$W/maliit-settings"
rm -rf "$J"
mkdir -p "$J/bin" "$J/languages/en" "$J/languages/zh-hans" "$J/languages/zh-hant" "$J/languages/fr-ch"
cat >"$J/bin/kdialog" <<'S'
#!/bin/sh
for a in "$@"; do printf '[%s] ' "$a"; done >>"$MS_LOG"
echo >>"$MS_LOG"
printf '%b' "$MS_OUT"
exit "$MS_RC"
S
cat >"$J/bin/gsettings" <<'S'
#!/bin/sh
case "$1 $3" in
"get enabled-languages") printf '%s\n' "$MS_ENABLED" ;;
"get active-language") printf '%s\n' "$MS_ACTIVE" ;;
*) echo "gsettings $*" >>"$MS_LOG" ;;
esac
S
chmod +x "$J/bin/"*
ms_run() {	# ms_run <enabled> <active> <what the dialog returns> <its exit status>
	: >"$MS_LOG"
	PATH="$J/bin:$PATH" MALIIT_LANGUAGES="$J/languages" MS_LOG="$MS_LOG" MS_ENABLED="$1" MS_ACTIVE="$2" MS_OUT="$3" MS_RC="$4" \
		"$M2" settings://system/language >"$W/out.txt" 2>&1
	grep '^gsettings' "$MS_LOG" >"$J/calls"
	grep -o '\[[a-z@-]*\] \[[^]]*\] \[on\]' "$MS_LOG" | cut -d']' -f1 | tr -d '[' | paste -sd' ' - >"$J/on"
}
ms_wrote() {	# ms_wrote <what happened> <gsettings calls, one per argument>
	checkdesc="$1: that is what was written, and nothing else"
	check test "$(cat "$J/calls")" = "$(printf '%s\n' "${@:2}")"
}
export MS_LOG="$J/log"
ms_run "['en', 'zh-hans']" "'en'" 'en\nzh-hans\n' 0
ms_wrote "the two layouts kept" "gsettings set org.maliit.keyboard.maliit enabled-languages ['en', 'zh-hans']"
checkdesc="the two layouts kept: those were on in the chooser"
check test "$(cat "$J/on")" = "en zh-hans"
ms_run "['en', 'zh-hans']" "'en'" 'zh-hant\n' 0
ms_wrote "another layout chosen alone: the layout in use follows" "gsettings set org.maliit.keyboard.maliit enabled-languages ['zh-hant']" \
	"gsettings set org.maliit.keyboard.maliit active-language zh-hant"
ms_run "['en', 'zh-hans']" "'en'" 'en\nzh-hans\n' 1
ms_wrote "the dialog cancelled: nothing is written"
ms_run "['zh-hans']" "'fr-ch'" 'fr-ch\nzh-hans\n' 0
ms_wrote "the layout in use is among the chosen ones: it stays" "gsettings set org.maliit.keyboard.maliit enabled-languages ['fr-ch', 'zh-hans']"
PATH=${PATH#"$J/bin:"}
checkdesc="without the layouts of the keyboard (no Maliit installed) the page does nothing"
check sh -c "MALIIT_LANGUAGES=/nonexistent '$M2' settings://system/language >'$W/out.txt' 2>&1 && test ! -s '$W/out.txt'"

echo
echo "== 31. Vulkan: the driver of the Adreno is in the image (2026-11-29: vulkaninfo said \"Found no drivers!\")"
l="$SRC/ubuntu-diting/config/packages-desktop.list"
V="$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="config/packages-desktop.list names mesa-vulkan-drivers, beside vulkan-tools"
check grep -qx 'mesa-vulkan-drivers' "$l"
check grep -qx 'vulkan-tools' "$l"
checkdesc="verify.sh looks for the package in the image"
check grep -q -F "mesa-vulkan-drivers installed: Turnip, the Adreno's Vulkan driver" "$V"
checkdesc="and for the test tool in the package and in the image"
check grep -q -F 'it has /usr/bin/diting-vulkan-test, executable' "$V"
check grep -q -F 'in_images regular /usr/bin/diting-vulkan-test' "$V"
checkdesc="and for what the loader loads: the driver's ICD and its library"
check grep -q -F 'in_images regular /usr/share/vulkan/icd.d/freedreno_icd.json /usr/lib/aarch64-linux-gnu/libvulkan_freedreno.so' "$V"
# A shell function has to exist when the line that calls it runs. in_image was
# defined in the Plasma branch, below two uses of it that no image had reached
# (the tools were not in one yet); in_deb was below its uses once (2026-11-29).
defined_before_use() {	# defined_before_use <function>: its definition is above its first call
	local d u
	d="$(grep -n -m1 -E "^[[:space:]]*$1\(\)" "$V" | cut -d: -f1)"
	u="$(grep -n -m1 -E "(^|[[:space:]&(])$1 [^[:space:]]" "$V" | cut -d: -f1)"
	[ -n "$d" ] && [ -n "$u" ] && [ "$d" -lt "$u" ]
}
checkdesc="verify.sh defines in_image before its first use"
check defined_before_use in_image
checkdesc="and in_deb, which a file missing from the package makes return nothing (set -e)"
check defined_before_use in_deb
# the helper itself, as verify.sh has it, on a small image: a file, a directory, and what is not there
d="$W/in-image"; rm -rf "$d"; mkdir -p "$d/dir"; echo x >"$d/file"; echo y >"$d/dir/dirfile"
rimg="$W/in-image.img"
truncate -s 8M "$rimg" && mkfs.ext4 -q -F -d "$d" "$rimg" 2>/dev/null
eval "$(grep -m1 -E '^[[:space:]]*in_image\(\)' "$V")"
export rimg
checkdesc="in_image finds a file of the image as a regular file"
check in_image /file regular
checkdesc="a directory as a directory"
check in_image /dir directory
# the two that must find nothing, each with a find in the same shell before it,
# so that a helper that finds nothing at all does not pass them
helper="$(declare -f in_image)"
checkdesc="and a file not as a directory"
check sh -c "$helper; in_image /file regular && ! in_image /file directory"
checkdesc="nor what is not in the image as a file"
check sh -c "$helper; in_image /file regular && ! in_image /nope regular"
# several files as one command for t: `t "..." in_image a && in_image b` has its second half outside t,
# and under set -e a missing first file ended verify.sh there (2026-11-29, an image without the tools)
eval "$(grep -m1 -E '^[[:space:]]*in_images\(\)' "$V")"
checkdesc="in_images finds each of them"
check in_images regular /file /dir/dirfile
# under set -e, as in verify.sh: a missing file is a failure for t to report, not the end of the run
checkdesc="in_images fails when one of them is missing, and the shell goes on"
sh -c "$(declare -f in_images); set -e; export rimg; $(declare -f in_image); if in_images regular /file /nope; then exit 3; fi; echo went-on" >"$W/out.txt" 2>&1
rc_is 0 "$?"
expect "went-on"
checkdesc="or has the wrong type"
sh -c "$(declare -f in_images); set -e; export rimg; $(declare -f in_image); if in_images directory /dir /file; then exit 3; fi; echo went-on" >"$W/out.txt" 2>&1
rc_is 0 "$?"
expect "went-on"
# every line of a content: the input is read once (two greps in a row on it left the second nothing, 2026-11-29)
eval "$(grep -m1 -E '^has_lines\(\)' "$V")"
hl="$(declare -f has_lines)"
checkdesc="has_lines finds each of the lines asked for, in any order"
check bash -c "$hl; printf 'Name=keyboard-us\nName=pinyin\n' | has_lines 'Name=pinyin' 'Name=keyboard-us'"
checkdesc="as whole lines: a part of a line is not the line"
check bash -c "$hl; printf 'Exec=/bin/prog %u\n' | has_lines 'Exec=/bin/prog' && exit 3; true"
checkdesc="and fails when one is not there"
check bash -c "$hl; printf 'Name=keyboard-us\n' | has_lines 'Name=keyboard-us' 'Name=pinyin' && exit 3; true"
checkdesc="verify.sh defines has_lines before its first use"
check defined_before_use has_lines
# a line of the image's status file with each of the words in it: `sh -c "grep -q a && grep -q b" <<< line`
# left the second grep nothing to read (2026-11-29: two packages' dependencies looked missing in a new image)
eval "$(grep -m1 -E '^has_words\(\)' "$V")"
checkdesc="has_words finds each of the words in what it reads"
check bash -c "$(declare -f has_words); printf 'Depends: libc6, libegl1, libgles2\n' | has_words libgles2 libegl1"
checkdesc="and fails when one is not there"
check bash -c "$(declare -f has_words); printf 'Depends: libc6, libegl1\n' | has_words libegl1 libgles2 && exit 3; true"
checkdesc="verify.sh defines has_words and depends_of before their first uses"
check defined_before_use has_words
check defined_before_use depends_of
# and no check of verify.sh is written that way any more: outside quotes and $(...), what follows t "..."
# is one command, without &&, || or ;
checkdesc='no check of verify.sh chains a second command outside t (t "..." a && b: under set -e the run ends where a fails)'
check python3 - "$V" <<'PY'
import re, sys
bad, cur = [], ""
for line in open(sys.argv[1]).read().split("\n") + [""]:
	cur += line
	if cur.endswith("\\"):
		cur = cur[:-1] + " "
		continue
	stmt, cur = cur, ""
	m = re.match(r'\s*t "((?:[^"\\]|\\.)*)"', stmt)
	if not m:
		continue
	rest, out, i, n = stmt[m.end():], [], 0, len(stmt[m.end():])
	while i < n:
		c = rest[i]
		if c == "\\":
			i += 2
		elif c in "\"'":
			q, i = c, i + 1
			while i < n and rest[i] != q:
				i += 2 if rest[i] == "\\" else 1
			i += 1
			out.append("Q")
		elif rest.startswith("$(", i):
			depth = 0
			while i < n:
				if rest.startswith("$(", i):
					depth, i = depth + 1, i + 2
					continue
				if rest[i] == "(":
					depth += 1
				elif rest[i] == ")":
					depth, i = depth - 1, i + 1
					if depth == 0:
						break
					continue
				i += 1
			out.append("S")
		else:
			out.append(c)
			i += 1
	if re.search(r"(&&|\|\||;)", "".join(out)):
		bad.append(stmt.strip()[:110])
	# two commands on one standard input in a sh -c: the first leaves the second nothing
	if re.search(r'sh -c "[^"]*&&[^"]*"\s*<<<', stmt):
		bad.append(stmt.strip()[:110])
for b in bad:
	print("  " + b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY

echo
echo "== 32. diting-vulkan-tools: diting-vulkan-test (2026-11-29: the owner asked for a program to test Vulkan)"
VT="$SRC/ubuntu-diting/packages/diting-vulkan-tools/src"
checkdesc="the sources are in the package: the program and the script that makes the shaders a header"
present "$VT/vulkan-test.c"
present "$VT/spv2h.py"
for s in fullscreen.vert triangle.vert solid.frag texture.frag fill.comp loop.frag; do
	checkdesc="and the shader shaders/$s"
	present "$VT/shaders/$s"
done
glsl="$(command -v glslang || command -v glslangValidator)"
checkdesc="glslang is in this image (glslang-tools in the Dockerfile)"
check test -n "$glsl"
# The build's shader step for real, as scripts/build-nvtop.sh runs it in the chroot: the
# real Vulkan headers are in the image too (libvulkan-dev), so the program compiles against
# them here, not against stubs as the NPU and GPU programs do: 280 names of the API.
VD="$W/vulkan"; rm -rf "$VD"; mkdir -p "$VD/spv"
for s in fullscreen.vert triangle.vert solid.frag texture.frag fill.comp; do
	checkdesc="shaders/$s compiles to SPIR-V"
	"$glsl" -V -o "$VD/spv/$s.spv" "$VT/shaders/$s" >"$W/out.txt" 2>&1
	rc_is 0 "$?"
done
for n in 10 100 1000 10000; do
	checkdesc="loop.frag compiles with ITER=$n"
	"$glsl" -V -DITER=$n -o "$VD/spv/loop$n.frag.spv" "$VT/shaders/loop.frag" >"$W/out.txt" 2>&1
	rc_is 0 "$?"
done
checkdesc="four counts of turns, four different programs"
check test "$(sha256sum "$VD"/spv/loop*.spv | cut -c1-64 | sort -u | wc -l)" = 4
checkdesc="spv2h.py: each a uint32_t array named after its file"
python3 "$VT/spv2h.py" "$VD/spv" >"$VD/shaders.h" 2>"$W/out.txt"
rc_is 0 "$?"
check grep -q '^static const uint32_t loop10000_frag\[\] = {' "$VD/shaders.h"
checkdesc="nine arrays, each opening with the SPIR-V magic"
check test "$(grep -c 'static const uint32_t' "$VD/shaders.h")" = 9
check test "$(grep -c '0x07230203' "$VD/shaders.h")" = 9
checkdesc="the program compiles and links against the real Vulkan headers with that header, every warning an error: the build's step for the program, with the host's compiler"
gcc -O2 -Wall -Wextra -Werror -Wno-unused-function -I"$VD" -o "$VD/vulkan-test" "$VT/vulkan-test.c" -lvulkan >"$W/out.txt" 2>&1
rc_is 0 "$?"
# The program, built for the host here, on a host that has no Vulkan driver: what there is to see without a GPU.
checkdesc="-h says what it does and the commands to test with"
"$VD/vulkan-test" -h >"$W/out.txt" 2>&1
rc_is 0 "$?"
expect "Usage: diting-vulkan-test"
expect "diting-vulkan-test bench 20"
expect "VULKAN_TEST_TRACE"
checkdesc="a count of turns it has no shader for is refused with the usage, before anything is made of Vulkan"
"$VD/vulkan-test" bench 10 1280 720 500 >"$W/out.txt" 2>&1
rc_is 2 "$?"
expect "iterations: 10, 100, 1000 or 10000"
checkdesc="an unknown check too"
"$VD/vulkan-test" check nope >"$W/out.txt" 2>&1
rc_is 2 "$?"
expect "there is no check 'nope'"
checkdesc="--gpu without a number too"
"$VD/vulkan-test" --gpu >"$W/out.txt" 2>&1
rc_is 2 "$?"
expect "usage: diting-vulkan-test"
checkdesc="without a Vulkan driver, as in this image, it says which package is missing"
"$VD/vulkan-test" >"$W/out.txt" 2>&1
rc_is 2 "$?"
expect "mesa-vulkan-drivers"
checkdesc="DEBUGGING.md and BUILD.md say where it is"
check grep -q -F 'diting-vulkan-test' "$SRC/ubuntu-diting/docs/DEBUGGING.md"
check grep -q -F 'diting-vulkan-tools' "$SRC/ubuntu-diting/ci/BUILD.md"

echo
echo "== 39. Read-only pmk8350_rtc offline timekeeping (diting-rtc-sync)"
D="$SRC/ubuntu-diting/packages/device-xiaomi-diting"
checkdesc="diting-rtc-sync is executable"
check test -x "$D/src/diting-rtc-sync"
checkdesc="diting-rtc-sync.service orders before time-set.target and systemd-timesyncd.service"
check grep -q -E '^Before=.*time-set\.target.*systemd-timesyncd\.service' "$D/systemd/diting-rtc-sync.service"
checkdesc="10-diting.preset enables diting-rtc-sync.service and diting-rtc-save.timer"
check grep -qx 'enable diting-rtc-sync.service' "$D/systemd/10-diting.preset"
check grep -qx 'enable diting-rtc-save.timer' "$D/systemd/10-diting.preset"
checkdesc="verify.sh checks diting-rtc-sync"
check grep -q -F 'diting-rtc-sync executable in the package' "$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="diting-rtc-sync restore/save logic handles normal restore, PMIC reset, and NTP-gated save"
python3 - "$D/src/diting-rtc-sync" >"$W/out.txt" 2>&1 <<'PY'
import importlib.machinery
import importlib.util
import tempfile
import time
from pathlib import Path
from unittest import mock

script = Path(__import__("sys").argv[1])
loader = importlib.machinery.SourceFileLoader("diting_rtc_sync", str(script))
spec = importlib.util.spec_from_loader("diting_rtc_sync", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

with tempfile.TemporaryDirectory() as td:
	root = Path(td)
	rtc = root / "since_epoch"
	anchor = root / "rtc-anchor"
	sync_file = root / "synchronized"

	# 1. No anchor -> no-op
	rtc.write_text("1000\n", encoding="utf-8")
	with mock.patch.object(mod.time, "clock_settime", create=True) as m_set:
		assert mod.cmd_restore(rtc_path=rtc, anchor_path=anchor, try_modprobe=False) == 0
		m_set.assert_not_called()

	# 2. Valid anchor, offline elapsed 3600s -> clock_settime called with saved_utc + 3600
	mod.write_anchor(1000, 1764660000, anchor_path=anchor)
	rtc.write_text("4600\n", encoding="utf-8")
	with mock.patch.object(mod.time, "time", return_value=1764660005.0), \
	     mock.patch.object(mod.time, "clock_settime", create=True) as m_set:
		assert mod.cmd_restore(rtc_path=rtc, anchor_path=anchor, try_modprobe=False) == 0
		m_set.assert_called_once_with(mod.time.CLOCK_REALTIME, 1764663600.0)

	# 3. PMIC RTC reset (rtc_now < saved_rtc) -> ignore stale anchor
	rtc.write_text("50\n", encoding="utf-8")
	with mock.patch.object(mod.time, "clock_settime", create=True) as m_set:
		assert mod.cmd_restore(rtc_path=rtc, anchor_path=anchor, try_modprobe=False) == 0
		m_set.assert_not_called()

	# 4. Unsynced save does not overwrite existing anchor
	rtc.write_text("5000\n", encoding="utf-8")
	with mock.patch.object(mod, "is_ntp_synchronized", return_value=False), \
	     mock.patch.object(mod.time, "time", return_value=1764670000.0):
		assert mod.cmd_save(rtc_path=rtc, anchor_path=anchor, sync_file=sync_file) == 0
	assert mod.read_anchor(anchor) == (1000, 1764660000)

	# 5. NTP-synced save updates anchor
	sync_file.write_text("", encoding="utf-8")
	with mock.patch.object(mod, "is_ntp_synchronized", return_value=True), \
	     mock.patch.object(mod.time, "time", return_value=1764670000.0):
		assert mod.cmd_save(rtc_path=rtc, anchor_path=anchor, sync_file=sync_file) == 0
	assert mod.read_anchor(anchor) == (5000, 1764670000)

	# 6. First boot unsynced with sane clock seeds initial anchor
	anchor.unlink()
	sync_file.unlink()
	with mock.patch.object(mod, "is_ntp_synchronized", return_value=False), \
	     mock.patch.object(mod.time, "time", return_value=1764671234.0):
		assert mod.cmd_save(rtc_path=rtc, anchor_path=anchor, sync_file=sync_file) == 0
	assert mod.read_anchor(anchor) == (5000, 1764671234)
PY
rc_is 0 "$?"

echo
echo "== 40. UFS sibling partition read-only protection (BLKROSET)"
checkdesc="diting-ufs-protect and diting-storage-guard are executable"
check test -x "$D/initramfs-tools/scripts/local-bottom/diting-ufs-protect"
check test -x "$D/src/diting-storage-guard"
checkdesc="initramfs hook copies blockdev for BLKROSET"
check grep -q 'copy_exec.*blockdev' "$D/initramfs-tools/hooks/diting"
checkdesc="diting-ufs-protect filters for ufshc and skips backing devices"
check grep -q 'ufshc' "$D/initramfs-tools/scripts/local-bottom/diting-ufs-protect"
check grep -q 'blockdev --setro' "$D/initramfs-tools/scripts/local-bottom/diting-ufs-protect"
checkdesc="diting-storage-guard verifies --getro and remounts / ro on failure"
check grep -q 'blockdev --getro' "$D/src/diting-storage-guard"
check grep -q 'mount -o remount,ro /' "$D/src/diting-storage-guard"
checkdesc="diting-storage-guard.service orders after diting-bt-fixup and before graphical.target"
check grep -q 'After=local-fs.target diting-bt-fixup.service' "$D/systemd/diting-storage-guard.service"
check grep -q 'Before=graphical.target multi-user.target' "$D/systemd/diting-storage-guard.service"
checkdesc="10-diting.preset enables diting-storage-guard.service"
check grep -qx 'enable diting-storage-guard.service' "$D/systemd/10-diting.preset"

echo
echo "== 41. Charging total input power script (charge-status)"
checkdesc="charge-status is executable and checked in verify.sh"
check test -x "$D/src/charge-status"
check grep -q -F 'charge-status executable in the package' "$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="charge-status sums USB + dual charge pumps and zeroes when offline"
python3 - "$D/src/charge-status" >"$W/out.txt" 2>&1 <<'PY'
import importlib.machinery
import importlib.util
import tempfile
from pathlib import Path

script = Path(__import__("sys").argv[1])
loader = importlib.machinery.SourceFileLoader("charge_status", str(script))
spec = importlib.util.spec_from_loader("charge_status", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

with tempfile.TemporaryDirectory() as td:
	root = Path(td)
	psy = root / "power_supply"
	therm = root / "thermal"
	usb = psy / "qcom-battmgr-usb"
	bat = psy / "qcom-battmgr-bat"
	cp1 = psy / "ln8000-master"
	cp2 = psy / "ln8000-slave"
	cd0 = therm / "cooling_device0"
	for d in (usb, bat, cp1, cp2, cd0):
		d.mkdir(parents=True)

	(usb / "type").write_text("USB\n", encoding="utf-8")
	(usb / "online").write_text("1\n", encoding="utf-8")
	(usb / "voltage_now").write_text("20000000\n", encoding="utf-8")  # 20V
	(usb / "current_now").write_text("1000000\n", encoding="utf-8")   # 1A -> 20W

	(cp1 / "online").write_text("1\n", encoding="utf-8")
	(cp1 / "voltage_now").write_text("20000000\n", encoding="utf-8")
	(cp1 / "current_now").write_text("2000000\n", encoding="utf-8")   # 2A -> 40W

	(cp2 / "online").write_text("1\n", encoding="utf-8")
	(cp2 / "current_now").write_text("2000000\n", encoding="utf-8")   # fallback 20V * 2A -> 40W

	(bat / "type").write_text("Battery\n", encoding="utf-8")
	(bat / "status").write_text("Charging\n", encoding="utf-8")
	(bat / "capacity").write_text("55\n", encoding="utf-8")
	(bat / "voltage_now").write_text("4200000\n", encoding="utf-8")
	(bat / "current_now").write_text("-10000000\n", encoding="utf-8")
	(bat / "temp").write_text("365\n", encoding="utf-8")

	(cd0 / "type").write_text("qcom-battmgr-thermal\n", encoding="utf-8")
	(cd0 / "cur_state").write_text("2\n", encoding="utf-8")
	(cd0 / "max_state").write_text("15\n", encoding="utf-8")

	res = mod.collect_status(psy_root=psy, thermal_root=therm)
	assert res["total_input_w"] == 100.0, res
	assert len(res["charge_pumps"]) == 2
	assert res["thermal"]["cur_state"] == 2
	txt = mod.format_status(res)
	assert "100.00 W" in txt and "36.5°C" in txt

	# Unplugged: stale voltage/current must zero out when USB online == 0
	(usb / "online").write_text("0\n", encoding="utf-8")
	res_off = mod.collect_status(psy_root=psy, thermal_root=therm)
	assert res_off["total_input_w"] == 0.0, res_off
PY
rc_is 0 "$?"

echo
echo "== 42. Lock screen power-key DPMS off (diting-lockscreen-powerkey)"
checkdesc="diting-lockscreen-powerkey is executable and preset-enabled"
check test -x "$D/src/diting-lockscreen-powerkey"
check grep -qx 'enable diting-lockscreen-powerkey.service' "$D/systemd/10-diting.preset"
check grep -q -F 'diting-lockscreen-powerkey executable in the package' "$SRC/ubuntu-diting/scripts/verify.sh"
checkdesc="diting-lockscreen-powerkey locks desktop first and turns off display on short press when DPMS On"
python3 - "$D/src/diting-lockscreen-powerkey" >"$W/out.txt" 2>&1 <<'PY'
import importlib.machinery
import importlib.util
from pathlib import Path
from unittest import mock

script = Path(__import__("sys").argv[1])
loader = importlib.machinery.SourceFileLoader("diting_lockscreen_powerkey", str(script))
spec = importlib.util.spec_from_loader("diting_lockscreen_powerkey", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

sess = (1000, 1000, "debian", {"XDG_RUNTIME_DIR": "/run/user/1000"})

# 1. DPMS was Off when pressed (waking press) -> must NOT lock or turn off
with mock.patch.object(mod, "lock_screen") as m_lock, \
     mock.patch.object(mod, "turn_off_display") as m_off:
	assert mod.handle_powerkey_release(10.0, 10.1, False) is False
	m_lock.assert_not_called()
	m_off.assert_not_called()

# 2. Long press (>= 1.0s) -> must NOT trigger
with mock.patch.object(mod, "lock_screen") as m_lock, \
     mock.patch.object(mod, "turn_off_display") as m_off:
	assert mod.handle_powerkey_release(10.0, 11.2, True) is False
	m_lock.assert_not_called()
	m_off.assert_not_called()

# 3. Unlocked desktop + DPMS On + short press -> lock first, wait, then DPMS off
with mock.patch.object(mod, "find_active_wayland_session", return_value=sess), \
     mock.patch.object(mod, "is_screen_locked", return_value=False), \
     mock.patch.object(mod, "lock_screen", return_value=True) as m_lock, \
     mock.patch.object(mod, "wait_for_lock_ready", return_value=True) as m_wait, \
     mock.patch.object(mod, "turn_off_display", return_value=True) as m_off:
	assert mod.handle_powerkey_release(10.0, 10.1, True) is True
	m_lock.assert_called_once_with(1000, 1000, sess[3])
	m_wait.assert_called_once_with(1000, 1000, sess[3], cancel_fd=None)
	m_off.assert_called_once_with(1000, 1000, sess[3])

# 4. Unlocked desktop, cancelled during lock wait -> must NOT turn off display
with mock.patch.object(mod, "find_active_wayland_session", return_value=sess), \
     mock.patch.object(mod, "is_screen_locked", return_value=False), \
     mock.patch.object(mod, "lock_screen", return_value=True) as m_lock, \
     mock.patch.object(mod, "wait_for_lock_ready", return_value=False), \
     mock.patch.object(mod, "turn_off_display") as m_off:
	assert mod.handle_powerkey_release(10.0, 10.1, True) is False
	m_lock.assert_called_once()
	m_off.assert_not_called()

# 5. Locked screen + DPMS On + short press -> still calls lock_screen (guards unlock teardown race) and turns off display
with mock.patch.object(mod, "find_active_wayland_session", return_value=sess), \
     mock.patch.object(mod, "is_screen_locked", return_value=True), \
     mock.patch.object(mod, "lock_screen", return_value=True) as m_lock, \
     mock.patch.object(mod, "turn_off_display", return_value=True) as m_off:
	assert mod.handle_powerkey_release(10.0, 10.1, True) is True
	m_lock.assert_called_once_with(1000, 1000, sess[3])
	m_off.assert_called_once_with(1000, 1000, sess[3])
PY
rc_is 0 "$?"

echo
echo "== 43. Adreno A730 OpenCL / Rusticl configuration"
checkdesc="config/packages-desktop.list names mesa-opencl-icd and clinfo"
check grep -qx 'mesa-opencl-icd' "$SRC/ubuntu-diting/config/packages-desktop.list"
check grep -qx 'clinfo' "$SRC/ubuntu-diting/config/packages-desktop.list"
checkdesc="device-xiaomi-diting installs 60-diting-a730.conf and diting-a730.sh"
check grep -qx 'etc/environment.d/60-diting-a730.conf usr/lib/environment.d' "$D/debian/install"
check grep -qx 'etc/profile.d/diting-a730.sh etc/profile.d' "$D/debian/install"
checkdesc="60-diting-a730.conf sets RUSTICL_ENABLE, IR3_SHADER_DEBUG and MESA_SHADER_CACHE_DIR"
check grep -qx 'RUSTICL_ENABLE=freedreno' "$D/etc/environment.d/60-diting-a730.conf"
check grep -qx 'IR3_SHADER_DEBUG=noearlypreamble' "$D/etc/environment.d/60-diting-a730.conf"
check grep -qxF 'MESA_SHADER_CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/diting-a730-noearly-v1' "$D/etc/environment.d/60-diting-a730.conf"
checkdesc="diting-a730.sh is valid POSIX sh and exports all three variables"
check sh -n "$D/etc/profile.d/diting-a730.sh"
check sh -c "
	set -eu
	unset XDG_CACHE_HOME
	HOME=/home/test
	. '$D/etc/profile.d/diting-a730.sh'
	test \"\$RUSTICL_ENABLE\" = 'freedreno'
	test \"\$IR3_SHADER_DEBUG\" = 'noearlypreamble'
	test \"\$MESA_SHADER_CACHE_DIR\" = '/home/test/.cache/diting-a730-noearly-v1'
	XDG_CACHE_HOME=/tmp/xc
	. '$D/etc/profile.d/diting-a730.sh'
	test \"\$MESA_SHADER_CACHE_DIR\" = '/tmp/xc/diting-a730-noearly-v1'
"
checkdesc="verify.sh checks mesa-opencl-icd, clinfo, libclc, rusticl.icd, spirv-mesa3d-.spv and A730 configs"
check grep -q -F 'mesa-opencl-icd installed (Mesa Rusticl OpenCL ICD)' "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F 'clinfo installed (OpenCL diagnostics)' "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F '/etc/OpenCL/vendors/rusticl.icd' "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F '/usr/lib/clc/spirv-mesa3d-.spv' "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F '60-diting-a730.conf' "$SRC/ubuntu-diting/scripts/verify.sh"
check grep -q -F 'diting-a730.sh' "$SRC/ubuntu-diting/scripts/verify.sh"

echo
echo "passed: $pass, failed: $fail"
[ "$fail" = 0 ]
