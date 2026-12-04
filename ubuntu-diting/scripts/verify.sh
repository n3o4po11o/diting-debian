#!/bin/bash
# Non-destructive verification of all generated artifacts. Runs only on the
# host; does not need or touch the phone. Exit status != 0 on any FAIL.
. "$(dirname "$0")/lib.sh"
fail=0 n=0
pass() { echo "PASS $*"; n=$((n + 1)); }
bad()  { echo "FAIL $*"; fail=1; n=$((n + 1)); }
skip() { echo "SKIP $*"; }
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else bad "$d"; fi; }
# every one of the lines given, each as a whole line, in what comes on standard input. The
# input is read once: two greps in a row on it would leave the second an empty one
has_lines() { local input f; input="$(cat)"; for f in "$@"; do grep -qxF -- "$f" <<<"$input" || return 1; done; }
# each of the words given somewhere in what comes on standard input, read once (as has_lines)
has_words() { local input w; input="$(cat)"; for w in "$@"; do grep -q -F -- "$w" <<<"$input" || return 1; done; }

echo "== kernel"
t "kernel.lock commit matches tag in checkout" \
	test "$(git -C "$KERNEL_GIT" rev-parse "$KERNEL_TAG^{commit}" 2>/dev/null)" = "$KERNEL_COMMIT"
if [ -f "$KERNEL_SRC/Makefile" ]; then
	v="$(sed -n 's/^VERSION = //p;s/^PATCHLEVEL = //p;s/^SUBLEVEL = //p' "$KERNEL_SRC/Makefile" | paste -sd.)"
	t "source Makefile version $v = $KERNEL_VERSION" test "$v" = "$KERNEL_VERSION"
	t "source tree matches lock+patches+config" test "$(cat "$KERNEL_SRC/.diting-stamp")" = "$(patches_digest)"
fi
img="$OUT/kernel/Image-$KERNEL_RELEASE"
if [ -f "$img" ]; then
	t "Image is arm64 (ARMd magic)" test "$(od -An -tx1 -j56 -N4 "$img" | tr -d ' ')" = 41524d64
	t "kernel release string in Image" grep -qa "Linux version $KERNEL_RELEASE " "$img"
	t "Diting DTB built" test -s "$OUT/kernel/$(basename "$KERNEL_DTB")"
	t "DTB compatible xiaomi,diting" sh -c "fdtget -ts '$OUT/kernel/$(basename "$KERNEL_DTB")' / compatible | grep -q xiaomi,diting"
	# the newest, as build-rootfs.sh installs: versions pile up in output/debs
	deb="$(ls "$OUT"/debs/linux-image-"$KERNEL_RELEASE"_*.deb 2>/dev/null | sort -V | tail -1 || true)"
	if [ -n "$deb" ]; then
		c="$(dpkg-deb -c "$deb")"
		t "linux-image deb has /lib/modules/$KERNEL_RELEASE" grep -q "lib/modules/$KERNEL_RELEASE/kernel/" <<<"$c"
		t "linux-image deb has modules from one release only" test "$(grep -o 'lib/modules/[^/]*/' <<<"$c" | sort -u | wc -l)" = 1
		t "linux-image deb ships the Diting DTB" grep -q "linux-image-$KERNEL_RELEASE/$KERNEL_DTB" <<<"$c"
		t "linux-image deb ships config and System.map" grep -q "boot/config-$KERNEL_RELEASE" <<<"$c"
		t "built-in UFS QCOM driver" grep -qx 'CONFIG_SCSI_UFS_QCOM=y' "$OUT/kernel/config-$KERNEL_RELEASE"
	else bad "linux-image-$KERNEL_RELEASE deb missing"; fi
else skip "kernel not built"; fi

echo "== device package"
# the newest: versions pile up in output/debs (0.7.39 beside 0.7.40 on 2026-11-28, and the old one was looked at)
dp="$(ls "$OUT"/debs/device-xiaomi-diting_*_all.deb 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$dp" ]; then
	t "device package metadata" dpkg-deb -I "$dp"
	c="$(dpkg-deb -c "$dp")"
	# A file missing from the package must cost one FAIL, not abort the run
	# (verify.sh runs under set -euo pipefail).
	in_deb() { dpkg-deb --fsys-tarfile "$dp" | tar -xO "./$1" 2>/dev/null || true; }
	for f in usr/sbin/diting-mkbootimg etc/kernel/postinst.d/zz-diting-bootimg \
		usr/share/initramfs-tools/scripts/init-top/diting-debug etc/diting/bootimg.conf \
		usr/lib/diting/diting-bt-setup usr/lib/systemd/system/diting-bt-setup.service \
		usr/share/initramfs-tools/scripts/local-premount/diting-first-mount; do
		t "device package contains $f (executable or config)" grep -q "\./$f" <<<"$c"
	done
	# Every boot image built on the server leaves the Bluetooth controller
	# unconfigured; only the service bound to hci0 gives it its address then.
	t "diting-bt-setup.service executable in the package" grep -q "^-rwxr-xr-x.*\./usr/lib/diting/diting-bt-setup\$" <<<"$c"
	# KWin's input method follows the keyboards attached (2026-11-29): the
	# program, its user unit, the user preset that enables it, and the default
	# profile of fcitx5
	for f in usr/lib/systemd/user/diting-input-method.service \
		usr/lib/systemd/user-preset/10-diting-user.preset etc/xdg/fcitx5/profile \
		usr/lib/diting/diting-maliit-settings usr/share/applications/diting-maliit-settings.desktop; do
		t "device package contains $f" grep -q "\./$f\$" <<<"$c"
	done
	up="$(in_deb usr/lib/systemd/user-preset/10-diting-user.preset)"
	t "the user preset enables diting-input-method.service" grep -qx 'enable diting-input-method.service' <<<"$up"
	uu="$(in_deb usr/lib/systemd/user/diting-input-method.service)"
	t "the unit runs the program, and belongs to the graphical session" \
		has_lines 'ExecStart=/usr/lib/diting/diting-input-method' 'WantedBy=graphical-session.target' <<<"$uu"
	fp="$(in_deb etc/xdg/fcitx5/profile)"
	t "the default profile of fcitx5 has the English layout and pinyin" has_lines 'Name=keyboard-us' 'Name=pinyin' <<<"$fp"
	# and the Maliit keyboard (the input method without a keyboard) has Chinese: Debian's default is English only
	t "device package contains the GSettings override of the Maliit keyboard" grep -q "\./usr/share/glib-2.0/schemas/10-diting-maliit.gschema.override\$" <<<"$c"
	gs="$(in_deb usr/share/glib-2.0/schemas/10-diting-maliit.gschema.override)"
	t "it enables simplified Chinese typed as pinyin beside English" grep -qxF "enabled-languages=['en', 'zh-hans']" <<<"$gs"
	# The "Settings…" item of the keyboard's language menu opens settings://system/language
	t "diting-maliit-settings executable in the package" grep -q "^-rwxr-xr-x.*\./usr/lib/diting/diting-maliit-settings\$" <<<"$c"
	t "device package contains the desktop file of that settings page" grep -q "\./usr/share/applications/diting-maliit-settings.desktop\$" <<<"$c"
	ms="$(in_deb usr/share/applications/diting-maliit-settings.desktop)"
	t "it claims the scheme the menu opens, for the script, and runs it" \
		has_lines 'MimeType=x-scheme-handler/settings;' 'Exec=/usr/lib/diting/diting-maliit-settings %u' <<<"$ms"
	pt="$(in_deb usr/lib/systemd/system-preset/10-diting.preset)"
	un="$(in_deb usr/lib/systemd/system/diting-bt-setup.service)"
	t "preset enables diting-bt-setup.service" grep -qx 'enable diting-bt-setup.service' <<<"$pt"
	t "diting-bt-setup.service is bound to the hci0 device unit" \
		grep -qx 'BindsTo=sys-subsystem-bluetooth-devices-hci0.device' <<<"$un"
	t "diting-bt-setup.service has a start timeout" grep -qx 'TimeoutStartSec=[0-9][0-9a-z.]*' <<<"$un"
	# The phone has no usable RTC, so the clock is only as good as NTP: the
	# drop-in names servers that answer in China after the distribution's own
	# (2026-11-27)
	ts="$(in_deb usr/lib/systemd/timesyncd.conf.d/10-diting-timesyncd.conf)"
	t "timesyncd drop-in is in the package, two servers of the distribution's pool, then two that answer in China" \
		grep -qx 'NTP=0.debian.pool.ntp.org 1.debian.pool.ntp.org ntp.aliyun.com cn.pool.ntp.org' <<<"$ts"
	t "diting-rtc-sync executable in the package" grep -q "^-rwxr-xr-x.*\./usr/lib/diting/diting-rtc-sync\$" <<<"$c"
	t "preset enables diting-rtc-sync.service and diting-rtc-save.timer" \
		has_lines 'enable diting-rtc-sync.service' 'enable diting-rtc-save.timer' <<<"$pt"
	rtc_u="$(in_deb usr/lib/systemd/system/diting-rtc-sync.service)"
	t "diting-rtc-sync.service runs before time-set.target and systemd-timesyncd.service" \
		grep -q 'Before=.*time-set\.target.*systemd-timesyncd\.service' <<<"$rtc_u"
	t "UFS protection script in initramfs local-bottom" \
		grep -q "^-rwxr-xr-x.*\./usr/share/initramfs-tools/scripts/local-bottom/diting-ufs-protect\$" <<<"$c"
	t "diting-storage-guard executable in the package" \
		grep -q "^-rwxr-xr-x.*\./usr/lib/diting/diting-storage-guard\$" <<<"$c"
	t "preset enables diting-storage-guard.service" \
		grep -qx 'enable diting-storage-guard.service' <<<"$pt"
	t "charge-status executable in the package" \
		grep -q "^-rwxr-xr-x.*\./usr/bin/charge-status\$" <<<"$c"
	t "preset enables diting-lockscreen-powerkey.service" \
		grep -qx 'enable diting-lockscreen-powerkey.service' <<<"$pt"
	# Adreno A730 OpenCL / Rusticl workaround: disable IR3 early preamble and isolate shader cache
	t "device package contains A730 environment.d and profile.d configs" \
		has_words './usr/lib/environment.d/60-diting-a730.conf' './etc/profile.d/diting-a730.sh' <<<"$c"
	a730_env="$(in_deb usr/lib/environment.d/60-diting-a730.conf)"
	t "60-diting-a730.conf enables Rusticl on freedreno and sets IR3_SHADER_DEBUG and MESA_SHADER_CACHE_DIR" \
		has_lines 'RUSTICL_ENABLE=freedreno' 'IR3_SHADER_DEBUG=noearlypreamble' 'MESA_SHADER_CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/diting-a730-noearly-v1' <<<"$a730_env"
	a730_sh="$(in_deb etc/profile.d/diting-a730.sh)"
	t "diting-a730.sh exports RUSTICL_ENABLE, IR3_SHADER_DEBUG and MESA_SHADER_CACHE_DIR" \
		has_lines 'export RUSTICL_ENABLE=freedreno' 'export IR3_SHADER_DEBUG=noearlypreamble' 'export MESA_SHADER_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/diting-a730-noearly-v1"' <<<"$a730_sh"
	# The desktop on this branch is Plasma: the pin of the locally rebuilt phoc went with it
	t "no apt pin for phoc in the package" sh -c "! dpkg-deb -c '$dp' | grep -q phoc-diting.pref"
	# Debian 13 has no package with the GPU's GMU and SQE firmware: the first
	# boot takes them from the vendor partition with the rest (firmware 0.9.6).
	# The builder is what does it, and what runs on the phone at that boot.
	t "the firmware builder takes the GPU's GMU and SQE firmware from the vendor partition" \
		sh -c "grep -q 'updates/qcom/gmu_gen70000.bin' '$DITING_TOP/tools/firmware/diting-build-firmware' && grep -q 'updates/qcom/a730_sqe.fw' '$DITING_TOP/tools/firmware/diting-build-firmware'"
	if command -v lintian >/dev/null; then
		lintian --no-tag-display-limit "$dp" > "$OUT/logs/lintian-device.txt" 2>&1 || true
		echo "INFO lintian: $(grep -c '^E:' "$OUT/logs/lintian-device.txt") errors, $(grep -c '^W:' "$OUT/logs/lintian-device.txt") warnings (output/logs/lintian-device.txt)"
	fi
else skip "device package not built"; fi

echo "== diting-npu-tools"
tp="$(ls "$OUT"/debs/diting-npu-tools_*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$tp" ]; then
	t "diting-npu-tools metadata" dpkg-deb -I "$tp"
	tc="$(dpkg-deb -c "$tp")"
	for p in diting-npu-bench diting-npu-metrics; do
		t "it has /usr/bin/$p, executable" grep -q "^-rwxr-xr-x.*\./usr/bin/$p\$" <<<"$tc"
	done
	t "it depends on fastrpc-diting and libqcnpuperf-diting" \
		sh -c "dpkg-deb -f '$tp' Depends | grep -q fastrpc-diting && dpkg-deb -f '$tp' Depends | grep -q libqcnpuperf-diting"
	# as root the call into the DSP never returns, and the DSP's process hangs for every client (2026-11-29)
	t "both programs refuse to run as root" \
		sh -c "grep -q -F 'geteuid() == 0' '$DITING_TOP/ubuntu-diting/packages/diting-npu-tools/src/npu-bench.c' && grep -q -F 'geteuid() == 0' '$DITING_TOP/ubuntu-diting/packages/diting-npu-tools/src/npu-metrics.c'"
else skip "diting-npu-tools not built"; fi

echo "== diting-gpu-tools"
gp="$(ls "$OUT"/debs/diting-gpu-tools_*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$gp" ]; then
	t "diting-gpu-tools metadata" dpkg-deb -I "$gp"
	gc="$(dpkg-deb -c "$gp")"
	for p in diting-gpu-bench diting-gpu-metrics; do
		t "it has /usr/bin/$p, executable" grep -q "^-rwxr-xr-x.*\./usr/bin/$p\$" <<<"$gc"
	done
	# what the binary loads at run time: the archive's EGL and GLES libraries
	t "it depends on libegl1 and libgles2" \
		sh -c "dpkg-deb -f '$gp' Depends | grep -q libegl1 && dpkg-deb -f '$gp' Depends | grep -q libgles2"
	t "the counters script parses" bash -n "$DITING_TOP/ubuntu-diting/packages/diting-gpu-tools/src/diting-gpu-metrics"
else skip "diting-gpu-tools not built"; fi

echo "== diting-daemons"
dp="$(ls "$OUT"/debs/diting-daemons_*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$dp" ]; then
	t "diting-daemons metadata" dpkg-deb -I "$dp"
	dc="$(dpkg-deb -c "$dp")"
	for p in \
		./usr/bin/diting-dpms \
		./usr/lib/diting/diting-lockscreen-powerkey \
		./usr/lib/diting/diting-input-method \
		./usr/libexec/liuqin-flashlight-service \
		./usr/libexec/diting/diting-fod-overlay \
		./usr/libexec/diting/diting-callaudio \
		./usr/libexec/diting/diting-voice-call \
		./usr/libexec/diting/diting-imshelper \
		./usr/libexec/diting/diting-wifi-band-steer; do
		t "it has $p, executable" grep -q "^-rwxr-xr-x.*$p\$" <<<"$dc"
	done
else skip "diting-daemons not built"; fi

echo "== diting-vulkan-tools"
vp="$(ls "$OUT"/debs/diting-vulkan-tools_*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$vp" ]; then
	t "diting-vulkan-tools metadata" dpkg-deb -I "$vp"
	vc="$(dpkg-deb -c "$vp")"
	t "it has /usr/bin/diting-vulkan-test, executable" grep -q "^-rwxr-xr-x.*\./usr/bin/diting-vulkan-test\$" <<<"$vc"
	# what the binary loads at run time: the archive's loader
	t "it depends on libvulkan1" sh -c "dpkg-deb -f '$vp' Depends | grep -q libvulkan1"
	# the shaders are GLSL in the package, compiled to SPIR-V as it is built
	t "the sources: the program, the script that makes the shaders a header, and the shaders" \
		sh -c "test -f '$DITING_TOP/ubuntu-diting/packages/diting-vulkan-tools/src/vulkan-test.c' && test -f '$DITING_TOP/ubuntu-diting/packages/diting-vulkan-tools/src/spv2h.py' && ls '$DITING_TOP/ubuntu-diting/packages/diting-vulkan-tools/src/shaders/'*.vert '$DITING_TOP/ubuntu-diting/packages/diting-vulkan-tools/src/shaders/'*.frag '$DITING_TOP/ubuntu-diting/packages/diting-vulkan-tools/src/shaders/'*.comp >/dev/null"
else skip "diting-vulkan-tools not built"; fi

echo "== qcom-va-driver"
qd="$(ls "$OUT"/debs/qcom-va-driver_*_arm64.deb 2>/dev/null | grep -v dbgsym | sort -V | tail -1 || true)"
if [ -n "$qd" ]; then
	t "qcom-va-driver metadata" dpkg-deb -I "$qd"
	# Built with the GPU surface copy (2026-11-29): for it the driver loads EGL, GLES and GBM.
	# Only a frame going into a surface exported before it was decoded is copied (a GPU
	# producer's, for the encoder); decoded frames exported afterwards are handed out as they are.
	t "built with the GPU copy: the driver loads EGL, GLES and GBM" \
		has_words libegl1 libgles2 libgbm1 <<<"$(dpkg-deb -f "$qd" Depends)"
else skip "qcom-va-driver not built"; fi

echo "== rootfs"
rimg="$OUT/ubuntu-diting-rootfs-$DISTRO_SUITE-arm64.img"
# prefer the public image: it is the artifact that gets flashed, unless the
# owner image is the one that was built (ROOTFS_PROFILE=owner make verify)
if [ "${ROOTFS_PROFILE:-}" != owner ] && [ -f "${rimg%.img}-public.img" ]; then rimg="${rimg%.img}-public.img"; fi
if [ -f "$rimg" ]; then
if command -v cryptsetup >/dev/null 2>&1 && cryptsetup isLuks "$rimg" 2>/dev/null; then
	skip "rootfs image is LUKS2-encrypted (FDE); skipping unencrypted debugfs checks"
else
	rd() { debugfs -R "cat $1" "$rimg" 2>/dev/null; }
	# a file of the image is there, of a type debugfs names (regular, directory)
	in_image() { sh -c "debugfs -R 'stat $1' '$rimg' 2>&1 | grep -q 'Type: $2'"; }
	# every one of them. One command for t: `t "..." in_image a && in_image b` runs its
	# second half outside t, and under set -e that ends the run where the first is missing
	# (2026-11-29: the image without the tools stopped the checks there)
	in_images() { local type="$1"; shift; local f; for f in "$@"; do in_image "$f" "$type" || return 1; done; }
	# debugfs does not follow symlinks, and /etc/os-release is one
	osr="$(rd /usr/lib/os-release)"
	t "os-release ID=$DISTRO_ID" grep -qx "ID=$DISTRO_ID" <<<"$osr"
	t "os-release VERSION_CODENAME=$DISTRO_SUITE" grep -qx "VERSION_CODENAME=$DISTRO_SUITE" <<<"$osr"
	t "os-release VERSION_ID=$DISTRO_VERSION_ID" grep -qx "VERSION_ID=\"$DISTRO_VERSION_ID\"" <<<"$osr"
	st="$(rd /var/lib/dpkg/status)"
	dpkg_arch="$(awk '/^Package: dpkg$/{f=1;next} f&&/^Package:/{f=0} f&&/^Architecture:/{print;exit}' <<<"$st")"
	t "dpkg architecture arm64 (dpkg itself)" test "$dpkg_arch" = "Architecture: arm64"
	t "systemd-sysv installed (systemd is init)" grep -qx 'Package: systemd-sysv' <<<"$st"
	# the initramfs fsck hook copies these from the rootfs; a missing
	# e2fsprogs here means the next initramfs silently loses root fsck
	t "e2fsprogs installed (root fsck binaries source)" grep -qx 'Package: e2fsprogs' <<<"$st"
	t "local linux-image-$KERNEL_RELEASE installed" grep -qx "Package: linux-image-$KERNEL_RELEASE" <<<"$st"
	t "device-xiaomi-diting installed" grep -qx 'Package: device-xiaomi-diting' <<<"$st"
	t "cellular-settings installed" grep -qx 'Package: cellular-settings' <<<"$st"
	# Cellular Settings: its program, the helper that writes the file for the
	# next boot (polkit runs it as root: it must stay executable), its launcher,
	# its polkit action, and the Chinese catalog
	t "/usr/bin/cellular-settings is in the image, mode 755" sh -c "debugfs -R 'stat /usr/bin/cellular-settings' '$rimg' 2>&1 | grep -q 'Type: regular.*Mode:  *0755 '"
	t "/usr/libexec/cellular-settings-write-modem-mode is in the image, mode 755" sh -c "debugfs -R 'stat /usr/libexec/cellular-settings-write-modem-mode' '$rimg' 2>&1 | grep -q 'Type: regular.*Mode:  *0755 '"
	t "cellular-settings launcher is in the image" sh -c "debugfs -R 'stat /usr/share/applications/io.github.n3o4po11o.cellular-settings.desktop' '$rimg' 2>&1 | grep -q 'Type: regular'"
	t "cellular-settings polkit action is in the image" sh -c "debugfs -R 'stat /usr/share/polkit-1/actions/io.github.n3o4po11o.cellular-settings.policy' '$rimg' 2>&1 | grep -q 'Type: regular'"
	t "cellular-settings Chinese catalog is in the image" sh -c "debugfs -R 'stat /usr/share/locale/zh_CN/LC_MESSAGES/cellular-settings.mo' '$rimg' 2>&1 | grep -q 'Type: regular'"
	t "no generic kernel of the distribution installed" sh -c '! grep -qE "^Package: linux-image-.*(-generic|-arm64)$"' <<<"$st"
	t "no apk/OpenRC in rootfs" sh -c '! grep -qE "^Package: (apk-tools|openrc)$"' <<<"$st"
	t "no snapd and no Phosh in the image" sh -c '! grep -qE "^Package: (snapd|phosh|phoc|libva-v4l2-stateful)$"' <<<"$st"
	t "busybox installed (the initramfs's shell; only a recommend of initramfs-tools on Debian)" grep -qx 'Package: busybox' <<<"$st"
	t "wpa_supplicant installed: NetworkManager brings it only as a recommend on Debian, and without it no Wi-Fi" grep -qx 'Package: wpasupplicant' <<<"$st"
	t "linux-sysctl-defaults installed: Debian's ping has no capability and needs its ping_group_range (a recommend of procps)" grep -qx 'Package: linux-sysctl-defaults' <<<"$st"
	t "firmware-atheros installed (the ath11k and Bluetooth firmware)" grep -qx 'Package: firmware-atheros' <<<"$st"
	# the Depends line of a package, as the image's status file has it
	depends_of() { awk -v p="$1" '/^Package: /{on = ($2 == p)} on && /^Depends: /{print; exit}' <<<"$st"; }
	t "qcom-va-driver installed (the default VA-API driver)" grep -qx 'Package: qcom-va-driver' <<<"$st"
	t "built with the GPU copy: it depends on EGL, GLES and GBM" has_words libegl1 libgles2 libgbm1 <<<"$(depends_of qcom-va-driver)"
	# Vulkan: the loader and the tools were in the first images, the driver was not (2026-11-29: vulkaninfo said "Found no drivers!").
	# Debian's vulkan-tools brings no driver, and recommends are not installed
	t "mesa-vulkan-drivers installed: Turnip, the Adreno's Vulkan driver" grep -qx 'Package: mesa-vulkan-drivers' <<<"$st"
	# OpenCL: Mesa Rusticl + libclc SPIR-V builtins + A730 early preamble workaround
	t "mesa-opencl-icd installed (Mesa Rusticl OpenCL ICD)" grep -qx 'Package: mesa-opencl-icd' <<<"$st"
	t "clinfo installed (OpenCL diagnostics)" grep -qx 'Package: clinfo' <<<"$st"
	t "libclc installed (SPIR-V builtins for Rusticl)" grep -qE '^Package: libclc-[0-9]+$' <<<"$st"
	t "Rusticl ICD, libclc SPIR-V builtins and A730 environment configs are in the image" \
		in_images regular /etc/OpenCL/vendors/rusticl.icd /usr/lib/clc/spirv-mesa3d-.spv /usr/lib/clc/spirv64-mesa3d-.spv /usr/lib/environment.d/60-diting-a730.conf /etc/profile.d/diting-a730.sh
	# the libcamera this tree rebuilds (with the diting sensor helpers), and
	# PipeWire's camera plugin built against it: the archive's plugin is linked
	# to libcamera 0.4, which then has no reason to be in the image
	# (a stanza's Version is not the line after its Package: Status and the
	# rest are between)
	v() { awk -v p="$1" '/^Package: /{on = ($2 == p)} on && /^Version: /{print $2; exit}' <<<"$st"; }
	t "libcamera with the diting patches installed" grep -q diting <<<"$(v libcamera-ipa)"
	t "PipeWire's camera plugin is the one built against that libcamera" grep -q diting <<<"$(v libspa-0.2-libcamera)"
	t "no libcamera 0.4 of the archive in the image" sh -c '! grep -qx "Package: libcamera0.4$"' <<<"$st"
	# nvtop: the archive's package is 3.2.0, which shows neither the name, the
	# clock nor the temperature of the Adreno; the image should have the local build
	t "nvtop in the image" grep -qx 'Package: nvtop' <<<"$st"
	t "nvtop is the local build on $NVTOP_VERSION (names Adreno GPUs, reports their clock and temperature)" grep -q "^$(printf '%s' "$NVTOP_VERSION" | sed 's/\./\\./g')-0diting" <<<"$(v nvtop)"
	# and its Qualcomm NPU part: nvtop links the local libqcnpuperf, which links fastrpc-diting's
	t "libqcnpuperf-diting in the image" grep -q diting <<<"$(v libqcnpuperf-diting)"
	t "nvtop is built with it: nvtop depends on libqcnpuperf-diting" grep -q "libqcnpuperf-diting" <<<"$(depends_of nvtop)"
	t "and the library on fastrpc-diting" grep -q "fastrpc-diting" <<<"$(depends_of libqcnpuperf-diting)"
	# the tools that put load on the NPU and read its counters (packages/diting-npu-tools)
	t "diting-npu-tools in the image" grep -qx 'Package: diting-npu-tools' <<<"$st"
	t "with diting-npu-bench and diting-npu-metrics" in_images regular /usr/bin/diting-npu-bench /usr/bin/diting-npu-metrics
	t "the package depends on fastrpc-diting and libqcnpuperf-diting" \
		has_words fastrpc-diting libqcnpuperf-diting <<<"$(depends_of diting-npu-tools)"
	# and the tools that put load on the GPU and read its counters (packages/diting-gpu-tools)
	t "diting-gpu-tools in the image" grep -qx 'Package: diting-gpu-tools' <<<"$st"
	t "with diting-gpu-bench and diting-gpu-metrics" in_images regular /usr/bin/diting-gpu-bench /usr/bin/diting-gpu-metrics
	t "the package depends on libegl1 and libgles2" \
		has_words libegl1 libgles2 <<<"$(depends_of diting-gpu-tools)"
	# and the Vulkan test tool (packages/diting-vulkan-tools)
	t "diting-vulkan-tools in the image" grep -qx 'Package: diting-vulkan-tools' <<<"$st"
	t "with diting-vulkan-test" in_images regular /usr/bin/diting-vulkan-test
	t "the package depends on libvulkan1" has_words libvulkan1 <<<"$(depends_of diting-vulkan-tools)"
	# and the native C daemons (packages/diting-powerkey + packages/diting-daemons)
	t "diting-daemons in the image" grep -qx 'Package: diting-daemons' <<<"$st"
	t "with all native C daemons" in_images regular \
		/usr/bin/diting-dpms \
		/usr/lib/diting/diting-lockscreen-powerkey \
		/usr/lib/diting/diting-input-method \
		/usr/libexec/liuqin-flashlight-service \
		/usr/libexec/diting/diting-fod-overlay \
		/usr/libexec/diting/diting-callaudio \
		/usr/libexec/diting/diting-voice-call \
		/usr/libexec/diting/diting-imshelper \
		/usr/libexec/diting/diting-wifi-band-steer
	# and what the Vulkan loader loads for the Adreno: the driver's ICD and its library
	t "the Adreno's Vulkan driver is there for the loader: its ICD and its library" \
		in_images regular /usr/share/vulkan/icd.d/freedreno_icd.json /usr/lib/aarch64-linux-gnu/libvulkan_freedreno.so
	sources="$(debugfs -R 'cat /etc/apt/sources.list.d/debian.sources' "$rimg" 2>/dev/null)"
	t "apt sources: the suite with its updates" grep -qx "Suites: $DISTRO_SUITE $DISTRO_SUITE-updates" <<<"$sources"
	t "apt sources: the security suite" grep -qx "Suites: $DISTRO_SUITE-security" <<<"$sources"
	t "apt sources: signed with the archive keyring, three stanzas" test "$(grep -cx "Signed-By: $DISTRO_KEYRING_FILE" <<<"$sources")" = 3
	t "apt sources: nothing of Ubuntu in them" sh -c '! grep -qi ubuntu' <<<"$sources"
	case "${ROOTFS_DESKTOP:-}" in
	plasma)
		cat_image() { debugfs -R "cat $1" "$rimg" 2>/dev/null; }
		t "Plasma (Wayland) session in the image" in_image /usr/share/wayland-sessions/plasma.desktop regular
		t "sddm in the image" grep -qx 'Package: sddm' <<<"$st"
		t "display-manager.service leads to sddm" sh -c "debugfs -R 'stat /etc/systemd/system/display-manager.service' '$rimg' 2>&1 | grep -E 'Fast link dest|SYMLINK' | grep -q 'sddm.service'"
		sddm_conf="$(cat_image /etc/sddm.conf.d/10-diting.conf)"
		t "the login screen has a virtual keyboard (sddm.conf.d)" grep -qx 'InputMethod=qtvirtualkeyboard' <<<"$sddm_conf"
		# breeze-diting: breeze with the on-screen keyboard among the big buttons
		# of the login page (in breeze it is small text in a corner)
		t "the login screen's theme is named there: breeze-diting" grep -qx 'Current=breeze-diting' <<<"$sddm_conf"
		t "that theme is the installed breeze with the patch: its own Theme-Id" grep -qx 'Theme-Id=breeze-diting' <<<"$(cat_image /usr/share/sddm/themes/breeze-diting/metadata.desktop)"
		t "the keyboard is one of the big buttons there, with an icon the breeze icon theme has" grep -qF 'icon.name: inputPanel.keyboardActive ? "input-keyboard-virtual-hide" : "input-keyboard-virtual-show"' <<<"$(cat_image /usr/share/sddm/themes/breeze-diting/Main.qml)"
		t "the lock screen keyboard is one of the big buttons there, with an icon the breeze icon theme has" grep -qF 'icon.name: inputPanel.keyboardActive ? "input-keyboard-virtual-hide" : "input-keyboard-virtual-show"' <<<"$(cat_image /usr/share/plasma/shells/org.kde.plasma.desktop/contents/lockscreen/LockScreenUi.qml)"
		t "plasma-workspace env unsets QT_IM_MODULE so lockscreen uses KWin Wayland IM" grep -qF 'unset QT_IM_MODULE' <<<"$(cat_image /etc/xdg/plasma-workspace/env/00-diting-wayland-im.sh)"
		t "powerdevilrc delegates power button to diting-lockscreen-powerkey" grep -qx 'PowerButtonAction=0' <<<"$(cat_image /etc/skel/.config/powerdevilrc)"
		t "default desktop scaling is 150% at 60Hz" has_words '"scale": 1.5' '"refreshRate": 60000' <<<"$(cat_image /etc/skel/.config/kwinoutputconfig.json)"
		t "account kwinoutputconfig.json also has 150% at 60Hz" has_words '"scale": 1.5' '"refreshRate": 60000' <<<"$(cat_image /home/debian/.config/kwinoutputconfig.json)"
		t "timezone is Asia/Shanghai" grep -qx 'Asia/Shanghai' <<<"$(cat_image /etc/timezone)"
		t "kglobalshortcutsrc unbinds PowerDevil power-key shortcuts" has_lines 'PowerOff=none,Power Off,Power Off' 'Turn Off Screen=none,none,Turn Off Screen' <<<"$(cat_image /etc/skel/.config/kglobalshortcutsrc)"
		t "default CLI tools (adb, vim, btop) in the image" has_words 'Package: adb' 'Package: vim' 'Package: btop' <<<"$st"
		t "no smartd in the image: the phone's storage has no SMART, so it fails on every boot" sh -c '! grep -qx "Package: smartmontools"' <<<"$st"
		t "Maliit keyboard in the image" grep -qx 'Package: maliit-keyboard' <<<"$st"
		# the account of the image is debian since 2026-11-29
		t "the account of the image: the home directory of debian" in_image /home/debian directory
		t "and no ubuntu beside it" sh -c '! debugfs -R "stat /home/ubuntu" "$1" 2>&1 | grep -q "Type: directory"' _ "$rimg"
		kbd="$(sed -n 's/^InputMethod=//p' < <(cat_image /etc/skel/.config/kwinrc))"
		t "the skeleton's kwinrc names a Maliit keyboard that is in the image" sh -c "[ -n '$kbd' ] && debugfs -R 'stat $kbd' '$rimg' 2>&1 | grep -q 'Type: regular'"
		# A tablet always (2026-11-29): KWin auto-rotates only in the tablet mode, and a pointing device takes it out of that
		t "the skeleton's kwinrc keeps KWin in the tablet mode: the screen turns with a mouse connected" grep -qx 'TabletMode=on' <<<"$(cat_image /etc/skel/.config/kwinrc)"
		t "the account's kwinrc does too (a tree that goes on from an earlier build has the account already)" grep -qx 'TabletMode=on' <<<"$(cat_image /home/debian/.config/kwinrc)"
		t "Qt's virtual keyboard in the image (for the login screen)" grep -qx 'Package: qt6-virtualkeyboard-plugin' <<<"$st"
		# KWin's input method follows the keyboards attached (2026-11-29):
		# fcitx5 while a keyboard is attached, Maliit without one
		for p in fcitx5 fcitx5-pinyin; do
			t "$p in the image (Chinese from a physical keyboard)" grep -qx "Package: $p" <<<"$st"
		done
		t "diting-input-method in the image: it switches KWin's input method" in_image /usr/lib/diting/diting-input-method regular
		t "its user unit in the image" in_image /usr/lib/systemd/user/diting-input-method.service regular
		t "enabled for every user: graphical-session.target wants it" sh -c "debugfs -R 'stat /etc/systemd/user/graphical-session.target.wants/diting-input-method.service' '$rimg' 2>&1 | grep -E 'Fast link dest|SYMLINK' | grep -q 'diting-input-method.service'"
		t "the default profile of fcitx5 has pinyin" grep -qx 'Name=pinyin' <<<"$(cat_image /etc/xdg/fcitx5/profile)"
		t "the Maliit keyboard's Chinese layout is enabled by default (a GSettings override)" grep -qxF "enabled-languages=['en', 'zh-hans']" <<<"$(cat_image /usr/share/glib-2.0/schemas/10-diting-maliit.gschema.override)"
		# and its "Settings…" menu item opens a chooser of its layouts instead of an error
		t "diting-maliit-settings in the image: the chooser of the keyboard's layouts" in_image /usr/lib/diting/diting-maliit-settings regular
		t "and the desktop file that answers settings: in its place" in_image /usr/share/applications/diting-maliit-settings.desktop regular
		t "Chromium in the image (the archive's package)" grep -qx 'Package: chromium' <<<"$st"
		t "ksystemstats Adreno GPU plugin in the image" grep -qx 'Package: ksystemstats-adreno-gpu' <<<"$st"
		t "its plugin binary in the private Qt6 plugin directory" in_image /usr/lib/aarch64-linux-gnu/diting/qt6/plugins/ksystemstats/ksystemstats_plugin_gpu.so regular
		t "its systemd user drop-in sets QT_PLUGIN_PATH for plasma-ksystemstats" grep -qx 'Environment=QT_PLUGIN_PATH=/usr/lib/aarch64-linux-gnu/diting/qt6/plugins' <<<"$(cat_image /usr/lib/systemd/user/plasma-ksystemstats.service.d/50-diting-gpu.conf)"
		t "System Monitor default overview/history pages include the GPU card" in_images regular /usr/local/share/plasma-systemmonitor/overview.page /usr/local/share/plasma-systemmonitor/history.page
		for p in plasma-dialer spacebar kaddressbook plasma-camera firefox; do
			t "$p in the image" grep -qx "Package: $p" <<<"$st"
		done
		;;
	"") t "no desktop in a headless image" sh -c '! grep -qx "Package: kde-plasma-desktop"' <<<"$st" ;;
	*) bad "unknown ROOTFS_DESKTOP '$ROOTFS_DESKTOP' (supported: plasma)" ;;
	esac
	t "initramfs for $KERNEL_RELEASE present" sh -c "debugfs -R 'stat /boot/initrd.img-$KERNEL_RELEASE' '$rimg' 2>&1 | grep -q 'Type: regular'"
	# What is in it matters: the first mount of an image is checked before
	# the kernel mounts it (scripts/local-premount/diting-first-mount of the
	# device package), and that takes dumpe2fs and e2fsck.
	ivf="$(mktemp -d)"
	if debugfs -R "dump /boot/initrd.img-$KERNEL_RELEASE $ivf/initrd" "$rimg" >/dev/null 2>&1 && zstd -dc "$ivf/initrd" 2>/dev/null | cpio -it >"$ivf/list" 2>/dev/null; then
		t "the initramfs checks the first mount of an image" grep -q '^scripts/local-premount/diting-first-mount$' "$ivf/list"
		t "with dumpe2fs and e2fsck in it" sh -c "grep -q '^usr/sbin/dumpe2fs\$' '$ivf/list' && grep -q '^usr/sbin/e2fsck\$' '$ivf/list'"
	else bad "the initramfs in the image could not be unpacked for content checks"; fi
	rm -rf "$ivf"
	t "modules.dep for $KERNEL_RELEASE present" sh -c "debugfs -R 'stat /usr/lib/modules/$KERNEL_RELEASE/modules.dep' '$rimg' 2>&1 | grep -q 'Type: regular'"
	# (The udev rule that named the iris decoder /dev/video-dec0 went with
	# libva-v4l2-stateful, the driver kept for snap Chromium: qcom-va-driver
	# finds the video devices by their driver name itself.)
	t "timesyncd drop-in is in the image" sh -c "debugfs -R 'stat /usr/lib/systemd/timesyncd.conf.d/10-diting-timesyncd.conf' '$rimg' 2>&1 | grep -q 'Type: regular'"
	t "on-device boot images generated by hook" sh -c "debugfs -R 'ls /boot/diting' '$rimg' 2>/dev/null | grep -q 'vendor_boot-$KERNEL_RELEASE.img'"
	# The ffmpeg and ffprobe (make ffmpeg) are files, not a package: dpkg's
	# status does not list them. They are linked against the libraries of
	# the release; every package of those has to be installed in the image.
	for b in ffmpeg ffprobe; do
		# debugfs prints the mode as a four-digit octal number: "Mode:  0755"
		t "/usr/local/bin/$b is in the image, mode 755" sh -c "debugfs -R 'stat /usr/local/bin/$b' '$rimg' 2>&1 | grep -q 'Type: regular.*Mode:  *0755 '"
	done
	vf="$(mktemp -d)"
	if debugfs -R "dump /usr/local/bin/ffmpeg $vf/ffmpeg" "$rimg" >/dev/null 2>&1 && [ -s "$vf/ffmpeg" ]; then
		# an ELF executable for AArch64 with an interpreter: dynamically linked
		t "/usr/local/bin/ffmpeg is an arm64 executable" python3 - "$vf/ffmpeg" <<'PY'
import struct, sys
try:
    f = open(sys.argv[1], 'rb'); eh = f.read(64)
    ok = eh[:6] == b'\x7fELF\x02\x01' and struct.unpack_from('<H', eh, 18)[0] == 183
    phoff = struct.unpack_from('<Q', eh, 32)[0]
    size, num = struct.unpack_from('<HH', eh, 54)
    f.seek(phoff); ph = f.read(size * num)
    types = {struct.unpack_from('<I', ph, i * size)[0] for i in range(num)}
    sys.exit(0 if ok and 3 in types else 1)   # PT_INTERP
except (struct.error, OSError):
    sys.exit(1)
PY
		[ ! -f "$OUT/ffmpeg/ffmpeg" ] ||
			t "/usr/local/bin/ffmpeg is the one make ffmpeg built" cmp -s "$vf/ffmpeg" "$OUT/ffmpeg/ffmpeg"
		if [ -f "$OUT/ffmpeg/runtime-packages.txt" ]; then
			ff_missing=0
			while read -r p; do grep -qx "Package: $p" <<<"$st" || ff_missing=$((ff_missing + 1)); done <"$OUT/ffmpeg/runtime-packages.txt"
			t "every package the ffmpeg needs at run time is installed ($(grep -c . "$OUT/ffmpeg/runtime-packages.txt"))" test "$ff_missing" = 0
		fi
	else bad "/usr/local/bin/ffmpeg could not be read from the image"; fi
	rm -rf "$vf"
	t "ext4 filesystem clean" e2fsck -fn "$rimg"
fi
else skip "rootfs image not built"; fi

echo "== boot images"
found=0
for b in "$OUT"/boot/boot-diting-*.img; do
	[ -f "$b" ] || continue
	found=1
	v="${b/\/boot-/\/vendor_boot-}"
	if "$UD/scripts/verify-boot-image.sh" "$b" "$v" > "$OUT/logs/verify-$(basename "$b").txt" 2>&1; then
		pass "boot pair $(basename "$b")"
	else
		bad "boot pair $(basename "$b") (see output/logs/verify-$(basename "$b").txt)"
	fi
	# Ramdisk content: the root fstab demands a pass-1 fsck and the boot
	# relies on the serial rescue hook, so both must be inside the
	# vendor_boot ramdisk. This catches the build flake where the fsck
	# hook cannot resolve the LABEL=diting-root fstab entry and silently
	# ships an initramfs that dies waiting for a root fsck it cannot run.
	if [ -f "$v" ]; then
		rdlist="$OUT/logs/ramdisk-list-$(basename "$b").txt"
		tmp="$(mktemp -d)"
		if python3 - "$v" "$tmp/rd.zst" <<'PY' 2>/dev/null && zstd -dc "$tmp/rd.zst" 2>/dev/null | cpio -it > "$rdlist" 2>/dev/null
import struct, sys
d = open(sys.argv[1], 'rb').read()
rdsz = struct.unpack('<I', d[0x18:0x1c])[0]
open(sys.argv[2], 'wb').write(d[4096:4096 + rdsz])
PY
		then
			t "ramdisk $(basename "$b") has root fsck binaries" \
				sh -c "grep -q '^usr/sbin/e2fsck\$' '$rdlist' && grep -q '^usr/sbin/fsck\$' '$rdlist'"
			t "ramdisk $(basename "$b") has serial rescue hook" \
				grep -q '^scripts/init-top/diting-debug$' "$rdlist"
		else
			bad "ramdisk $(basename "$b") could not be unpacked for content checks"
		fi
		rm -rf "$tmp"
	fi
done
[ "$found" = 1 ] || skip "no boot images built"

# Manifest: checksums and a human-readable build report
(cd "$OUT" && find . -type f \( -name '*.deb' -o -name '*.img' -o -path './kernel/*' \) \
	-printf '%P\n' | sort | xargs -r sha256sum > MANIFEST.sha256)
# the ffmpeg of the rootfs is in the manifest too when it was built here
[ ! -d "$OUT/ffmpeg" ] || (cd "$OUT" && find ffmpeg -type f | sort | xargs -r sha256sum >> MANIFEST.sha256)
{
	echo "ubuntu-diting build report, $(date -u +%FT%TZ)"
	echo "kernel: $KERNEL_VERSION ($KERNEL_TAG, commit $KERNEL_COMMIT, signer $KERNEL_TAG_SIGNER_FPR)"
	echo "release: $KERNEL_RELEASE; patches:"
	for p in "$KERNEL_PATCHES"/*.patch; do echo "  $(basename "$p") $(sha256_of "$p")"; done
	echo "config fragment: $(sha256_of "$KERNEL_FRAGMENT")"
	echo "distribution: $DISTRO_ID $DISTRO_SUITE from $DISTRO_MIRROR"
	echo "ffmpeg: $FFMPEG_TAG (commit $FFMPEG_COMMIT) with packages/ffmpeg-diting, linked against $DISTRO_SUITE, in /usr/local/bin of the rootfs"
	echo "verify: $n checks, $([ $fail = 0 ] && echo all passed || echo FAILURES)"
	echo "device status: UNTESTED ON DEVICE"
} > "$OUT/MANIFEST.txt"

echo "== result: $n checks, $([ $fail = 0 ] && echo all passed || echo FAILURES)"
echo "Note: these are host-side checks only; nothing here proves the phone boots."
exit $fail
