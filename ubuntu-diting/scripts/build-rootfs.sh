#!/bin/bash
# Build a genuine Debian (default: 13, "trixie") arm64 root filesystem with
# debootstrap from the official archive, install the Diting kernel and device
# packages, and pack it into an ext4 image file.
#
# Must run as root (debootstrap/chroot). Only writes below work/ and output/.
. "$(dirname "$0")/lib.sh"
need debootstrap chroot mkfs.ext4 e2fsck patch
[ "$(id -u)" = 0 ] || die "build-rootfs.sh must run as root (make rootfs uses sudo)"

# separate trees: a public image must never have seen the local firmware
if [ "$ROOTFS_PROFILE" = public ]; then
	ROOT="$WORK/rootfs-public"
	IMG_SUFFIX=-public
else
	ROOT="$WORK/rootfs"
	IMG_SUFFIX=
fi
IMG="$OUT/ubuntu-diting-rootfs-$DISTRO_SUITE-arm64$IMG_SUFFIX.img"
case "$ROOTFS_PROFILE" in owner|public) ;; *) die "ROOTFS_PROFILE must be owner or public" ;; esac
# newest version of a local package (several revisions pile up in output/debs)
latest() { local f; f="$(ls "$OUT"/debs/$1 2>/dev/null | sort -V | tail -1 || true)"; echo "${f:-$OUT/debs/$1}"; }
DEBS=("$OUT"/debs/linux-image-"$KERNEL_RELEASE"_*-"$KERNEL_DEB_REVISION"_arm64.deb
	"$(latest 'device-xiaomi-diting_*_all.deb')"
	"$(latest 'diting-firmware-setup_*_arm64.deb')"
	"$(latest 'qcom-va-driver_*_arm64.deb')"
	"$(latest 'cellular-settings_*_arm64.deb')")
for d in "${DEBS[@]}"; do [ -f "$d" ] || die "missing $d; run 'make kernel packages qcom-va-driver cellular-settings' first"; done
# Device-signed firmware built locally by 'make firmware': owner images only.
# Public images get it on the phone itself (diting-firmware-setup).
FW_DEBS=("$(latest 'firmware-xiaomi-diting_*_all.deb')")
if [ "$ROOTFS_PROFILE" = public ]; then
	FW_DEBS=()
elif [ ! -f "${FW_DEBS[0]}" ]; then
	warn "no firmware-xiaomi-diting package (make firmware): extracted at first boot instead"
	FW_DEBS=()
fi
RPC_DEBS=("$OUT"/debs/fastrpc-diting_*_arm64.deb)
[ -f "${RPC_DEBS[0]}" ] || { warn "no fastrpc-diting package (make packages): calls without echo/noise cancellation modules"; RPC_DEBS=(); }
HRPC_DEBS=("$OUT"/debs/hexagonrpcd-diting_*_arm64.deb)
[ -f "${HRPC_DEBS[0]}" ] || { warn "no hexagonrpcd-diting package (make packages): no sensors"; HRPC_DEBS=(); }
SSC_DEBS=("$OUT"/debs/libssc-diting_*_arm64.deb "$OUT"/debs/iio-sensor-proxy_*diting*_arm64.deb)
if [ ! -f "${SSC_DEBS[0]}" ] || [ ! -f "${SSC_DEBS[1]}" ]; then
	warn "no libssc-diting/iio-sensor-proxy packages (make sensors): no sensor clients"
	SSC_DEBS=()
fi
# ModemManager with the netlink use-after-free fix (scripts/build-modemmanager.sh)
MM_DEBS=("$OUT"/debs/modemmanager_*diting*_arm64.deb "$OUT"/debs/libmm-glib0_*diting*_arm64.deb)
if [ ! -f "${MM_DEBS[0]}" ] || [ ! -f "${MM_DEBS[1]}" ]; then
	warn "no patched ModemManager (scripts/build-modemmanager.sh): it crashes reconnecting after suspend"
	MM_DEBS=()
fi
# nvtop 3.4.0 on the distribution's packaging (make packages), with
# libqcnpuperf for the Hexagon NPU: names the Adreno GPUs, reports their
# current clock and temperature; diting-npu-tools and diting-gpu-tools,
# which put load on the NPU and on the GPU and read their counters. The
# archive's 3.2.0, which the desktop list brings in first, does none of them.
# And diting-vulkan-tools (diting-vulkan-test), built with them.
NVTOP_DEBS=()
# the newest of each: an older build stays in debs/ beside the newer one (2026-11-29:
# the tools' 0.1-1 beside their 0.1-2 made six files, and a count of four wanted none)
for pattern in 'libqcnpuperf-diting_*_arm64.deb' 'nvtop_*diting*_arm64.deb' 'diting-npu-tools_*_arm64.deb' 'diting-gpu-tools_*_arm64.deb' \
	'diting-vulkan-tools_*_arm64.deb'; do
	# shellcheck disable=SC2086  # the pattern: ls expands it
	f="$(ls "$OUT/debs"/$pattern 2>/dev/null | sort -V | tail -1 || true)"
	[ -n "$f" ] && NVTOP_DEBS+=("$f")
done
if [ ${#NVTOP_DEBS[@]} -ne 5 ]; then
	warn "no local nvtop with libqcnpuperf and the NPU, GPU and Vulkan tools (make packages): the image keeps the archive's 3.2.0"
	NVTOP_DEBS=()
fi
DAEMONS_DEB="$(ls "$OUT"/debs/diting-daemons_*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
DAEMONS_DEBS=()
[ -f "${DAEMONS_DEB:-}" ] && DAEMONS_DEBS=("$DAEMONS_DEB")
# RustDesk 1.5.3 + PipeWire DMA-BUF zero-copy / VA-API VPP core library (make rustdesk)
RUSTDESK_DITING_DEB="$(ls "$OUT"/rustdesk/rustdesk-*-diting-arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
RUSTDESK_DEB="$OUT/rustdesk/rustdesk-1.5.3-aarch64.deb"
RUSTDESK_SO="$OUT/rustdesk/liblibrustdesk.so"
RUSTDESK_DEBS=()
if [ -f "$RUSTDESK_DITING_DEB" ]; then
	RUSTDESK_DEBS=("$RUSTDESK_DITING_DEB")
elif [ -f "$RUSTDESK_DEB" ] && [ -f "$RUSTDESK_SO" ]; then
	RUSTDESK_DEBS=("$RUSTDESK_DEB")
else
	warn "no local rustdesk-dmabuf (make rustdesk): skipping rustdesk"
fi
# libcamera with the diting sensor support: the runtime packages only
LIBCAMERA_DEBS=()
for p in libcamera0.7 libcamera-ipa libcamera-tools libcamera-v4l2 gstreamer1.0-libcamera; do
	for f in "$OUT"/debs/libcamera/"$p"_*diting*_arm64.deb; do
		[ -f "$f" ] && LIBCAMERA_DEBS+=("$f")
	done
done
[ ${#LIBCAMERA_DEBS[@]} -gt 0 ] || warn "no patched libcamera (scripts/build-libcamera.sh): cameras without sensor helpers"
# PipeWire's camera plugin, built against that libcamera
# (scripts/build-pipewire-libcamera.sh): the archive's plugin is linked to
# libcamera 0.4, without the diting sensor helpers, and is what a program
# that takes the camera through PipeWire would get otherwise
SPA_CAM_DEBS=()
if [ ${#LIBCAMERA_DEBS[@]} -gt 0 ]; then
	for f in "$OUT"/debs/libspa-0.2-libcamera_*diting*_arm64.deb; do
		[ -f "$f" ] && SPA_CAM_DEBS+=("$f")
	done
	[ ${#SPA_CAM_DEBS[@]} -gt 0 ] ||
		warn "no libspa-0.2-libcamera package (scripts/build-pipewire-libcamera.sh): programs that take the camera through PipeWire get the archive's plugin, for libcamera 0.4"
fi

mounts=()
cleanup() {
	local m
	for ((i = ${#mounts[@]} - 1; i >= 0; i--)); do
		m="${mounts[$i]}"
		if mountpoint -q "$m"; then umount -l "$m" || true; fi
	done
}
trap cleanup EXIT
bind() { mount --bind "$1" "$2"; mounts+=("$2"); }
in_root() { chroot "$ROOT" /usr/bin/env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin \
	LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive "$@"; }

# Where the time goes (docs/BUILD_PIPELINE_OPTIMIZATION.md, phase 0): each
# segment says its seconds as it ends, and the list, with what the image
# holds, goes to output/logs/rootfs-timing.log at the end of a build. The
# layer is the one the segment belongs to once the script is split (4.4):
# base is the same for every profile, assemble is the local packages,
# finalize is what differs per profile, check is what only looks.
t0=$SECONDS seg_start=$SECONDS seg="" layer=""
timing=()
add_timing() { timing+=("$1"$'\t'"$2"$'\t'"$3"$'\t'"$(( $4 - t0 ))"); }
seg() { # seg LAYER NAME: the segment before is closed, this one opens
	[ -z "$seg" ] || seg_end
	seg="$2" layer="$1" seg_start=$SECONDS
}
seg_end() {
	local d=$((SECONDS - seg_start))
	printf '   [timing] %-20s %-9s %5d s   (at %d s)\n' "$seg" "$layer" "$d" "$((seg_start - t0))" >&2
	add_timing "$layer" "$seg" "$d" "$seg_start"
	seg=""
}

# The debootstrap script of the suite (a Debian 13 host has it; the builder
# image of ci/Dockerfile is Debian 13)
script="/usr/share/debootstrap/scripts/$DISTRO_SUITE"
[ -e "$script" ] || die "this host's debootstrap has no script for $DISTRO_SUITE ($script)"

if [ "${FORCE_ROOTFS:-0}" = 1 ] || [ ! -f "$ROOT/.debootstrap-done" ]; then
	rm -rf "$ROOT"
	mkdir -p "$ROOT"
	seg base debootstrap
	log "debootstrap $DISTRO_SUITE arm64 from $DISTRO_MIRROR"
	foreign=()
	[ "$(uname -m)" = aarch64 ] || foreign=(--foreign)
	debootstrap --arch=arm64 --variant=minbase --components="$DISTRO_COMPONENTS" \
		--keyring="$DISTRO_KEYRING" "${foreign[@]}" \
		"$DISTRO_SUITE" "$ROOT" "$DISTRO_MIRROR" "$script"
	if [ ${#foreign[@]} -gt 0 ]; then
		# a binfmt entry with the F flag works in the chroot as it is;
		# otherwise the static interpreter has to be inside
		if ! grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null; then
			need qemu-aarch64-static
			cp /usr/bin/qemu-aarch64-static "$ROOT/usr/bin/"
		fi
		chroot "$ROOT" /debootstrap/debootstrap --second-stage
	fi
	touch "$ROOT/.debootstrap-done"
fi

for m in proc sys dev dev/pts; do bind "/$m" "$ROOT/$m"; done
cp /etc/resolv.conf "$ROOT/etc/resolv.conf.build"
mount --bind "$ROOT/etc/resolv.conf.build" "$ROOT/etc/resolv.conf" 2>/dev/null ||
	{ rm -f "$ROOT/etc/resolv.conf"; cp /etc/resolv.conf "$ROOT/etc/resolv.conf"; }
mounts+=("$ROOT/etc/resolv.conf")

seg base "base packages"
log "configuring apt sources (deb822, signed official archive)"
rm -f "$ROOT/etc/apt/sources.list" "$ROOT"/etc/apt/sources.list.d/*.sources "$ROOT"/etc/apt/sources.list.d/*.list
distro_sources > "$ROOT/etc/apt/sources.list.d/debian.sources"
[ -f "$ROOT$DISTRO_KEYRING_FILE" ] ||
	die "no archive keyring in the rootfs: $DISTRO_KEYRING_FILE"
# Keep systemd services from starting inside the build chroot.
printf '#!/bin/sh\nexit 101\n' > "$ROOT/usr/sbin/policy-rc.d"
chmod 755 "$ROOT/usr/sbin/policy-rc.d"

mapfile -t pkgs < <(grep -v '^\s*#' "$UD/config/packages.list" | sed '/^\s*$/d')
in_root apt-get update
# update returning 0 is not enough (lib.sh, distro_sources): a package of
# main has to be known
known="$(in_root apt-cache policy vainfo)"
grep -q " $DISTRO_SUITE/main " <<<"$known" ||
	die "the rootfs has no package lists of $DISTRO_SUITE/main (its apt sources: /etc/apt/sources.list.d/debian.sources)"
in_root apt-get -y full-upgrade
in_root apt-get -y install --no-install-recommends "${pkgs[@]}"

seg assemble "local packages"
log "installing local Diting packages"
# Kernel command line for the on-device boot image hook (zz-diting-bootimg);
# written before the kernel package so its postinst already uses it.
# Public images: no diting.debug (its initramfs USB serial shell has no login).
if [ "$ROOTFS_PROFILE" = public ]; then
	DITING_ROOT_CMDLINE="$(echo "$DITING_ROOT_CMDLINE" | sed 's/ *diting\.debug=[^ ]*//')"
fi
if [ -n "${DITING_ROOT_CMDLINE:-}" ]; then
	mkdir -p "$ROOT/etc/diting"
	echo "$DITING_ROOT_CMDLINE" > "$ROOT/etc/diting/cmdline"
else
	rm -f "$ROOT/etc/diting/cmdline"
fi

mkdir -p "$ROOT/tmp/debs"
cp "${DEBS[@]}" "${FW_DEBS[@]}" "${RPC_DEBS[@]}" "${HRPC_DEBS[@]}" "${SSC_DEBS[@]}" "${MM_DEBS[@]}" "${NVTOP_DEBS[@]}" "${DAEMONS_DEBS[@]}" "${LIBCAMERA_DEBS[@]}" "${SPA_CAM_DEBS[@]}" "${RUSTDESK_DEBS[@]}" $ROOT/tmp/debs/
# Device package first, so its initramfs config and hooks are in place
# when the kernel postinst runs update-initramfs.
in_root apt-get -y install --reinstall --no-install-recommends "/tmp/debs/${DEBS[1]##*/}"
in_root apt-get -y install --reinstall --no-install-recommends "/tmp/debs/${DEBS[0]##*/}"
in_root apt-get -y install --reinstall --no-install-recommends "/tmp/debs/${DEBS[2]##*/}" "/tmp/debs/${DEBS[3]##*/}" "/tmp/debs/${DEBS[4]##*/}"
[ ${#FW_DEBS[@]} -eq 0 ] ||
	in_root apt-get -y install --reinstall --no-install-recommends "/tmp/debs/${FW_DEBS[0]##*/}"
[ ${#RPC_DEBS[@]} -eq 0 ] ||
	in_root sh -c 'apt-get -y install --reinstall --no-install-recommends /tmp/debs/fastrpc-diting_*_arm64.deb'
[ ${#HRPC_DEBS[@]} -eq 0 ] ||
	in_root sh -c 'apt-get -y install --reinstall --no-install-recommends /tmp/debs/hexagonrpcd-diting_*_arm64.deb'
[ ${#SSC_DEBS[@]} -eq 0 ] ||
	in_root sh -c 'apt-get -y install --reinstall --allow-downgrades --no-install-recommends /tmp/debs/libssc-diting_*_arm64.deb /tmp/debs/iio-sensor-proxy_*diting*_arm64.deb'
if [ ${#LIBCAMERA_DEBS[@]} -gt 0 ]; then
	lc=()
	for f in "${LIBCAMERA_DEBS[@]}" "${SPA_CAM_DEBS[@]}"; do lc+=("/tmp/debs/${f##*/}"); done
	# --reinstall as for the other local packages: a build of the same version
	# again (a patch added without the revision raised) reaches a resumed tree
	in_root apt-get -y install --reinstall --allow-downgrades --no-install-recommends "${lc[@]}"
fi
[ ${#MM_DEBS[@]} -eq 0 ] ||
	in_root sh -c 'apt-get -y install --reinstall --allow-downgrades --no-install-recommends /tmp/debs/modemmanager_*diting*_arm64.deb /tmp/debs/libmm-glib0_*diting*_arm64.deb'
[ ${#NVTOP_DEBS[@]} -eq 0 ] ||
	in_root sh -c 'apt-get -y install --reinstall --no-install-recommends /tmp/debs/libqcnpuperf-diting_*_arm64.deb /tmp/debs/nvtop_*diting*_arm64.deb /tmp/debs/diting-npu-tools_*_arm64.deb /tmp/debs/diting-gpu-tools_*_arm64.deb /tmp/debs/diting-vulkan-tools_*_arm64.deb'
[ ${#DAEMONS_DEBS[@]} -eq 0 ] ||
	in_root sh -c 'apt-get -y install --reinstall --no-install-recommends /tmp/debs/diting-daemons_*_arm64.deb'
if [ -f "${RUSTDESK_DITING_DEB:-}" ]; then
	in_root apt-get -y install --reinstall --no-install-recommends "/tmp/debs/${RUSTDESK_DITING_DEB##*/}"
elif [ ${#RUSTDESK_DEBS[@]} -gt 0 ]; then
	repack="$WORK/rustdesk-repack"
	rm -rf "$repack"
	dpkg-deb -R "$RUSTDESK_DEB" "$repack"
	install -m 755 "$RUSTDESK_SO" "$repack/usr/share/rustdesk/lib/librustdesk.so"
	(cd "$repack" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' | xargs -0 md5sum > DEBIAN/md5sums)
	dpkg-deb -b "$repack" "$ROOT/tmp/debs/rustdesk-1.5.3-diting-arm64.deb"
	rm -rf "$repack"
	in_root apt-get -y install --reinstall --no-install-recommends /tmp/debs/rustdesk-1.5.3-diting-arm64.deb
fi
rm -rf "$ROOT/tmp/debs"

# The ffmpeg and ffprobe of `make ffmpeg` (FFmpeg n9.1 with the V4L2
# patches of packages/ffmpeg-diting), built in the arm64 buildd chroot
# against this release's libraries. Those the binaries need are installed
# first - the list is what `make ffmpeg` read off them with ldd - then the
# two files go into /usr/local/bin, which is ahead of /usr/bin on every
# PATH: they are what "ffmpeg" and "ffprobe" run. The archive's ffmpeg
# stays installed for what links its libraries (Firefox, GStreamer's libav
# plugin, ...). Not a package: dpkg does not know these two files.
FFMPEG_BIN=("$OUT/ffmpeg/ffmpeg" "$OUT/ffmpeg/ffprobe")
for f in "${FFMPEG_BIN[@]}" "$OUT/ffmpeg/runtime-packages.txt"; do [ -f "$f" ] || die "missing $f; run 'make ffmpeg' first"; done
seg assemble ffmpeg
log "the libraries the ffmpeg needs, and the ffmpeg and ffprobe in /usr/local/bin"
mapfile -t FFMPEG_RUNTIME < <(grep -v '^\s*$' "$OUT/ffmpeg/runtime-packages.txt")
in_root apt-get -y install --no-install-recommends "${FFMPEG_RUNTIME[@]}"
install -d -m 755 "$ROOT/usr/local/bin"
install -m 755 "${FFMPEG_BIN[@]}" "$ROOT/usr/local/bin/"
# Run once where they will run: a library that is missing shows here. The
# output is read into a variable, not piped on: with pipefail a head that
# closes early would count as a failure.
ff_version="$(in_root /usr/local/bin/ffmpeg -version 2>/dev/null | sed -n 1p)" ||
	die "the ffmpeg does not run in the rootfs: a library it needs is missing"
[ -n "$ff_version" ] || die "the ffmpeg prints no version in the rootfs: a library it needs is missing"
echo "   $ff_version"
in_root /usr/local/bin/ffprobe -version >/dev/null 2>&1 ||
	die "the ffprobe does not run in the rootfs: a library it needs is missing"

# Optional desktop stage (config/packages-desktop.list).
case "${ROOTFS_DESKTOP:-}" in
"") ;;
plasma)
	seg base "desktop sources"
	log "installing KDE Plasma and the phone's desktop (config/packages-desktop.list)"
	install -d -m 755 "$ROOT/etc/apt/keyrings"
	install -m 644 "$UD/config/apt/packages.mozilla.org.asc" "$ROOT/etc/apt/keyrings/"
	install -m 644 "$UD/config/apt/mozilla.sources" "$ROOT/etc/apt/sources.list.d/"
	install -m 644 "$UD/config/apt/mozilla.pref" "$ROOT/etc/apt/preferences.d/mozilla"
	in_root apt-get update
	mapfile -t dpkgs < <(grep -v '^\s*#' "$UD/config/packages-desktop.list" | sed '/^\s*$/d')
	# Every line of the install with the seconds since the script started
	# (lib.sh, stamp): apt on a pipe prints plain lines, and the download,
	# the unpacking and the configuring are told apart afterwards by their
	# last lines (lib.sh, stamp_last). The log is kept with the build logs.
	seg_end
	[ -d "$OUT/logs" ] || { mkdir -p "$OUT/logs"; created_logs=1; }
	desk_log="$OUT/logs/rootfs-desktop.log"
	desk_start=$SECONDS
	in_root apt-get -y install "${dpkgs[@]}" 2>&1 | stamp | tee "$desk_log"
	download="$(stamp_last "$desk_log" 'Get:[0-9]+ |Fetched ')"
	unpacked="$(stamp_last "$desk_log" 'Preparing to unpack|Unpacking |Removing |Purging ')"
	download="${download:-$desk_start}"
	unpacked="${unpacked:-$download}"
	add_timing base "desktop: download" $((download - desk_start)) "$desk_start"
	add_timing base "desktop: unpack" $((unpacked - download)) "$download"
	add_timing base "desktop: configure" $((SECONDS - unpacked)) "$unpacked"
	# plasma-disks brings smartd, which fails on every boot of a phone: no
	# SMART in its storage. Left out of the list since 2026-11-28; a tree
	# that goes on from a build before that still has the two.
	if in_root dpkg-query -W plasma-disks >/dev/null 2>&1; then
		in_root apt-get -y purge plasma-disks smartmontools 2>&1 | stamp | tee -a "$desk_log"
	fi
	seg base "desktop setup"
	# postmarketOS' mobile Firefox UI, not in the distribution (make mobile-config-firefox)
	mcf="$(latest 'mobile-config-firefox_*_all.deb')"
	[ -f "$mcf" ] || die "missing $mcf (scripts/build-mobile-config-firefox.sh)"
	cp "$mcf" "$ROOT/tmp/"
	in_root apt-get -y install --reinstall "/tmp/${mcf##*/}"
	rm -f "$ROOT/tmp/${mcf##*/}"
	# KSystemStats Adreno GPU plugin (make ksystemstats-gpu): private Qt6 plugin + drop-in
	ksgpu="$(latest 'ksystemstats-adreno-gpu_*_arm64.deb')"
	if [ -f "$ksgpu" ]; then
		cp "$ksgpu" "$ROOT/tmp/"
		in_root apt-get -y install --no-install-recommends "/tmp/${ksgpu##*/}"
		rm -f "$ROOT/tmp/${ksgpu##*/}"
	else
		warn "no ksystemstats-adreno-gpu package (make ksystemstats-gpu): Plasma System Monitor will not show the Adreno GPU"
	fi
	# Plasma Camera (make plasma-camera): Qt6 / Kirigami camera app with VPU NV12 encode
	pcam="$(latest 'plasma-camera_*_arm64.deb')"
	if [ -f "$pcam" ]; then
		cp "$pcam" "$ROOT/tmp/"
		in_root apt-get -y install --no-install-recommends "/tmp/${pcam##*/}"
		rm -f "$ROOT/tmp/${pcam##*/}"
	else
		warn "no plasma-camera package (make plasma-camera): skipping plasma-camera"
	fi
	in_root dpkg-query -W -f '${Version} ${source:Package}\n' firefox >/dev/null 2>&1 || die "firefox is not installed"
	# Mozilla's has to be the installed one: Debian's own is firefox-esr, but
	# another source could win (on Ubuntu the firefox package was a snap wrapper)
	pol="$(in_root apt-cache policy firefox)"
	inst="$(sed -n 's/^  Installed: //p' <<<"$pol")"
	grep -q 'packages.mozilla.org/apt ' <<<"$pol" && [ -n "$inst" ] && [ "$inst" = "$(sed -n 's/^  Candidate: //p' <<<"$pol")" ] ||
		die "firefox did not come from packages.mozilla.org: $(tr '\n' ' ' <<<"$pol" | cut -c1-200)"
	# A phone has no keyboard before it is unlocked, and the screen is the
	# only one it will ever have: the two on-screen keyboards. sddm loads
	# the one its greeter can use; in the session kwin runs Maliit as its
	# input method, which the lock screen gets too. The kwin default goes
	# to /etc/skel: kwin's own /etc/xdg/kwinrc is a conffile of its package,
	# and the account is created after this, from the skeleton.
	# The theme is named because the keyboard is shown by a button of the
	# theme: breeze (KDE's) and debian-breeze have one, and sddm's compiled
	# default is nothing to rely on.
	theme="$ROOT/usr/share/sddm/themes/breeze/Main.qml"
	grep -q 'virtualKeyboardButton' "$theme" ||
		die "sddm's breeze theme has no virtual keyboard button: $theme"
	# breeze-diting: breeze with the on-screen keyboard among the big buttons
	# of the login page. breeze keeps it in the footer, as a ToolButton that
	# asks for an icon the breeze icon theme does not have, so there it is a
	# line of small text in the corner of the screen, where nobody found the
	# keyboard (2026-11-28, the first image on the phone). It is copied from
	# the breeze installed here, and the patch has to apply to that exactly:
	# a theme that changed stops the build here, rather than a fork of it
	# quietly going out of date.
	patch_file="$UD/packages/device-xiaomi-diting/sddm/breeze-diting.patch"
	[ ! -e "$ROOT/usr/share/sddm/themes/breeze-diting" ] || rm -rf "$ROOT/usr/share/sddm/themes/breeze-diting"
	cp -a "$ROOT/usr/share/sddm/themes/breeze" "$ROOT/usr/share/sddm/themes/breeze-diting"
	(cd "$ROOT/usr/share/sddm/themes/breeze-diting" && patch -p1 --fuzz=0) < "$patch_file" ||
		die "breeze-diting.patch does not apply to sddm's breeze theme: the theme changed, or the patch did"
	grep -q '^Theme-Id=breeze-diting$' "$ROOT/usr/share/sddm/themes/breeze-diting/metadata.desktop" ||
		die "breeze-diting has no Theme-Id of its own"
	install -d "$ROOT/etc/sddm.conf.d"
	cat > "$ROOT/etc/sddm.conf.d/10-diting.conf" <<'S'
[General]
# No keyboard on this device: Qt's virtual keyboard at the login screen
InputMethod=qtvirtualkeyboard

[Theme]
# breeze with the on-screen keyboard among the big buttons of the login page
Current=breeze-diting
S
	# The desktop file of Maliit's keyboard, as its package names it here
	# (Debian 13: com.github.maliit.keyboard.desktop): kwin starts what it
	# Exec= as its input method, and needs the path.
	kbd="$(in_root sh -c 'dpkg -L maliit-keyboard 2>/dev/null | grep -m1 "^/usr/share/applications/.*\.desktop$"')"
	[ -n "$kbd" ] ||
		die "maliit-keyboard installs no .desktop file under /usr/share/applications: kwin's InputMethod would name nothing"
	install -d -m 700 "$ROOT/etc/skel/.config"
	cat > "$ROOT/etc/skel/.config/kwinrc" <<S
[Wayland]
# The on-screen keyboard of the session and of the lock screen: Maliit,
# as Plasma Mobile runs it (Plasma 6.3 has no keyboard of its own)
InputMethod=$kbd
VirtualKeyboardEnabled=true

[Input]
# A tablet always. KWin takes the device for a tablet only while no pointing
# device is connected, and the built-in screen auto-rotates only in the tablet
# mode: a Bluetooth mouse that reconnected after a boot left the screen from
# turning (2026-11-29). On with this, the mouse or not.
TabletMode=on
S
	cat > "$ROOT/etc/skel/.config/powerdevilrc" <<'S'
# Power button is handled directly by diting-lockscreen-powerkey (avoids
# PowerDevil 6.3's LockBeforeTurnOffDisplay DPMS race and kglobalaccel
# suppression on/after lock screen). PowerButtonAction: 0 = NoAction.
[AC][Display]
LockBeforeTurnOffDisplay=true
TurnOffDisplayIdleTimeoutWhenLockedSec=5

[AC][SuspendAndShutdown]
PowerButtonAction=0

[Battery][Display]
LockBeforeTurnOffDisplay=true
TurnOffDisplayIdleTimeoutWhenLockedSec=5

[Battery][SuspendAndShutdown]
PowerButtonAction=0

[LowBattery][Display]
LockBeforeTurnOffDisplay=true
TurnOffDisplayIdleTimeoutWhenLockedSec=5

[LowBattery][SuspendAndShutdown]
PowerButtonAction=0
S
	cat > "$ROOT/etc/skel/.config/kglobalshortcutsrc" <<'S'
# Prevent PowerDevil's PowerOff / Turn Off Screen shortcuts (the latter auto-bound
# under TabletMode=on) from racing with diting-lockscreen-powerkey.
[org_kde_powerdevil]
PowerOff=none,Power Off,Power Off
Turn Off Screen=none,none,Turn Off Screen
S
	cat > "$ROOT/etc/skel/.config/kwinoutputconfig.json" <<'S'
[
    {
        "data": [
            {
                "autoRotation": "InTabletMode",
                "connectorName": "DSI-1",
                "mode": {
                    "height": 2712,
                    "refreshRate": 60000,
                    "width": 1220
                },
                "scale": 1.5,
                "transform": "Normal"
            }
        ],
        "name": "outputs"
    },
    {
        "data": [
            {
                "lidClosed": false,
                "outputs": [
                    {
                        "enabled": true,
                        "outputIndex": 0,
                        "position": {
                            "x": 0,
                            "y": 0
                        },
                        "priority": 0
                    }
                ]
            }
        ],
        "name": "setups"
    }
]
S
	# sddm is what starts Plasma: display-manager.service is its alias
	[ -e "$ROOT/etc/systemd/system/display-manager.service" ] ||
		in_root systemctl enable sddm.service >/dev/null 2>&1
	dm="$(in_root readlink -e /etc/systemd/system/display-manager.service)"
	[ "${dm##*/}" = sddm.service ] ||
		die "display-manager.service does not lead to sddm.service: ${dm:-nothing}"
	;;
*) die "unknown ROOTFS_DESKTOP '$ROOTFS_DESKTOP' (supported: plasma)" ;;
esac

if [ "$ROOTFS_DESKTOP" = plasma ] && [ -n "$(in_root dpkg --verify plasma-desktop-data 2>&1 || true)" ]; then
	in_root apt-get -y install --reinstall plasma-desktop-data
fi

seg check "dpkg --verify"
log "integrity check of all installed files (dpkg --verify)"
# Only conffiles may differ from the packaged md5sums.
if bad="$(in_root dpkg --verify 2>&1 | grep -v ' c /' || true)" && [ -n "$bad" ]; then
	echo "$bad" | head -20
	die "dpkg --verify found modified packaged files (host corruption?)"
fi

if [ "$ROOTFS_DESKTOP" = plasma ]; then
	# Plasma 6.3's kscreenlocker_greet loads LockScreenUi.qml from the plasma
	# desktop shell directly. Patch it after dpkg --verify so the integrity
	# check above still verifies all packaged files unmodified.
	lock_dir="$ROOT/usr/share/plasma/shells/org.kde.plasma.desktop/contents/lockscreen"
	grep -q 'virtualKeyboardButton' "$lock_dir/LockScreenUi.qml" ||
		die "plasma lockscreen has no virtual keyboard button: $lock_dir/LockScreenUi.qml"
	(cd "$lock_dir" && patch -p1 --fuzz=0) < "$UD/packages/device-xiaomi-diting/kscreenlocker/lockscreen-diting.patch" ||
		die "lockscreen-diting.patch does not apply to plasma's LockScreenUi.qml"

	# Let KWin manage Wayland input methods (maliit-keyboard / fcitx5) via
	# text-input-v3 rather than im-config exporting QT_IM_MODULE=fcitx, which
	# prevents maliit-keyboard from appearing on the lock screen.
	if [ -f "$ROOT/etc/default/im-config" ]; then
		sed -i 's/^IM_CONFIG_DEFAULT_MODE=.*/IM_CONFIG_DEFAULT_MODE=none/' "$ROOT/etc/default/im-config"
	fi
	install -d "$ROOT/etc/xdg/plasma-workspace/env"
	cat > "$ROOT/etc/xdg/plasma-workspace/env/00-diting-wayland-im.sh" <<'S'
unset QT_IM_MODULE GTK_IM_MODULE SDL_IM_MODULE CLUTTER_IM_MODULE
S
	chmod 644 "$ROOT/etc/xdg/plasma-workspace/env/00-diting-wayland-im.sh"
fi

seg finalize configuration
log "system configuration"
echo "$ROOTFS_HOSTNAME" > "$ROOT/etc/hostname"
cat > "$ROOT/etc/hosts" <<H
127.0.0.1	localhost
127.0.1.1	$ROOTFS_HOSTNAME
::1		localhost ip6-localhost ip6-loopback
H
sed -i "s/^# *\($ROOTFS_LOCALE\)/\1/" "$ROOT/etc/locale.gen"
in_root locale-gen
echo "LANG=$ROOTFS_LOCALE" > "$ROOT/etc/default/locale"
ln -sf "/usr/share/zoneinfo/$ROOTFS_TIMEZONE" "$ROOT/etc/localtime"
echo "$ROOTFS_TIMEZONE" > "$ROOT/etc/timezone"
cat > "$ROOT/etc/fstab" <<F
# Root is selected by the kernel command line (root=PARTLABEL=... or
# root=LABEL=...), see docs/SAFE_TESTING.md.
F
if [ "${DITING_FDE:-0}" = 1 ]; then
	need cryptsetup
	echo "/dev/mapper/diting-root	/	ext4	defaults,noatime,x-systemd.growfs	0	1" >> "$ROOT/etc/fstab"
	cat > "$ROOT/etc/crypttab" <<C
# <target name>	<source device>		<key file>	<options>
diting-root	PARTLABEL=userdata	none		luks,discard,initramfs,keyscript=/usr/share/initramfs-tools/scripts/unl0kr-keyscript
C
	if [ -f "$ROOT/etc/cryptsetup-initramfs/conf-hook" ]; then
		sed -i 's/^#\?CRYPTSETUP=.*/CRYPTSETUP=y/' "$ROOT/etc/cryptsetup-initramfs/conf-hook"
	fi
	if [ -f "$ROOT/etc/unl0kr.conf" ]; then
		sed -i -e 's/^#\[quirks\]/[quirks]/' -e 's/^#fbdev_force_refresh=true/fbdev_force_refresh=true/' "$ROOT/etc/unl0kr.conf"
	fi
	in_root update-initramfs -u -k "$KERNEL_RELEASE"
else
	echo "LABEL=diting-root	/	ext4	defaults,noatime,x-systemd.growfs	0	1" >> "$ROOT/etc/fstab"
fi
mkdir -p "$ROOT/var/log/journal"   # persistent journal for post-mortem logs

# The usb0 NetworkManager profile comes with device-xiaomi-diting.

# User: no password (locked); key-based SSH only. Keys come from the build
# host (ROOTFS_SSH_PUBKEYS, default ~/.ssh/id_*.pub of the invoking user).
# debian since 2026-11-29 (the owner's decision; the images had ubuntu until
# then, and ROOTFS_USER still names another). A tree that goes on from a
# build before that has that account: it is renamed, its home moved along.
user="${ROOTFS_USER:-debian}"
old_user="ubuntu"
if [ "$user" != "$old_user" ] && in_root id "$old_user" >/dev/null 2>&1 && ! in_root id "$user" >/dev/null 2>&1; then
	log "the account of the earlier build, $old_user: renamed to $user"
	# its own group, when it has one (the name is free, else this does nothing)
	in_root groupmod -n "$user" "$old_user" 2>/dev/null || true
	in_root usermod -l "$user" -d "/home/$user" -m "$old_user"
fi
# video/render: cameras (media/video/v4l-subdev nodes, udmabuf) and the GPU
# at login already; the session's uaccess ACLs arrive too late for
# WirePlumber's libcamera monitor, which then finds no camera.
in_root id "$user" >/dev/null 2>&1 || in_root useradd -m -s /bin/bash -G sudo,adm,video,render "$user"
in_root usermod -aG video,render "$user"
# The account's session settings are the skeleton's, copied when it was made. A
# tree that goes on from an earlier build has the account already, so it does
# not see what the skeleton gained since: the kwinrc it lacks is copied, and
# a tablet always is set where the kwinrc is there without it.
if [ -e "$ROOT/etc/skel/.config/kwinrc" ]; then
	if [ ! -e "$ROOT/home/$user/.config/kwinrc" ]; then
		install -d -m 700 "$ROOT/home/$user/.config"
		install -m 600 "$ROOT/etc/skel/.config/kwinrc" "$ROOT/home/$user/.config/kwinrc"
	elif ! grep -qx 'TabletMode=on' "$ROOT/home/$user/.config/kwinrc"; then
		in_root kwriteconfig6 --file "/home/$user/.config/kwinrc" --group Input --key TabletMode on
	fi
	in_root chown "$user:$user" "/home/$user/.config" "/home/$user/.config/kwinrc"
fi
if [ -e "$ROOT/etc/skel/.config/kwinoutputconfig.json" ]; then
	install -d -m 700 "$ROOT/home/$user/.config"
	install -m 600 "$ROOT/etc/skel/.config/kwinoutputconfig.json" "$ROOT/home/$user/.config/kwinoutputconfig.json"
	in_root chown "$user:$user" "/home/$user/.config" "/home/$user/.config/kwinoutputconfig.json"
fi
if [ "$ROOTFS_PROFILE" = public ]; then
	# A known default password (the PIN of the login screen), documented for
	# users to change with passwd. sshd accepts keys only, so it is not
	# usable over the network.
	echo "$user:${ROOTFS_PASSWORD:-147147}" | in_root chpasswd
else
	in_root passwd -l "$user" >/dev/null
fi
in_root passwd -l root >/dev/null
if [ "$ROOTFS_PROFILE" = owner ]; then
	# the account has no password, so sudo cannot ask for one
	echo "$user ALL=(ALL) NOPASSWD:ALL" > "$ROOT/etc/sudoers.d/90-diting-user"
	chmod 440 "$ROOT/etc/sudoers.d/90-diting-user"
else
	rm -f "$ROOT/etc/sudoers.d/90-diting-user"
fi
keys="${ROOTFS_SSH_PUBKEYS:-$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6)/.ssh/id_ed25519.pub}"
[ "$ROOTFS_PROFILE" = owner ] || keys=""
install -d -m 700 "$ROOT/home/$user/.ssh"
: > "$ROOT/home/$user/.ssh/authorized_keys"
for k in $keys; do
	[ -f "$k" ] && grep -E '^(ssh-|ecdsa-)' "$k" >> "$ROOT/home/$user/.ssh/authorized_keys"
done
[ -s "$ROOT/home/$user/.ssh/authorized_keys" ] || [ "$ROOTFS_PROFILE" = public ] ||
	warn "no SSH public key installed; set ROOTFS_SSH_PUBKEYS"
in_root chown -R "$user:$user" "/home/$user/.ssh"
chmod 600 "$ROOT/home/$user/.ssh/authorized_keys"
cat > "$ROOT/etc/ssh/sshd_config.d/10-diting.conf" <<C
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
C
# No build-time SSH host keys: openssh-server's sshd-keygen.service creates
# them on first boot (ConditionFirstBoot: the machine-id is empty then).
# sshd is socket-activated here (ssh.socket); Debian's own default for a new
# installation is ssh.service instead, which is therefore disabled: the two
# would both bind port 22.
rm -f "$ROOT"/etc/ssh/ssh_host_*
in_root systemctl enable ssh.socket >/dev/null
in_root systemctl disable ssh.service >/dev/null 2>&1 || true
rm -rf "$ROOT/etc/systemd/system/ssh.service.d"
# All accounts are password-locked, so a getty on the USB ACM port is useless;
# access is SSH over the NCM gadget (diting-usb-gadget.service, via udev).
in_root systemctl disable serial-getty@ttyGS0.service >/dev/null 2>&1 || true

# Build metadata
cat > "$ROOT/etc/diting-build" <<B
BUILD_DATE=$(date -u +%FT%TZ)
DISTRO_ID=$DISTRO_ID
DISTRO_SUITE=$DISTRO_SUITE
DESKTOP=${ROOTFS_DESKTOP:-none}
KERNEL_RELEASE=$KERNEL_RELEASE
KERNEL_COMMIT=$KERNEL_COMMIT
PATCHES_DIGEST=$(patches_digest)
FFMPEG=$FFMPEG_TAG ($FFMPEG_COMMIT), in /usr/local/bin
STATUS=UNTESTED ON DEVICE
B

seg finalize cleanup
log "cleanup"
rm -f "$ROOT/usr/sbin/policy-rc.d"
in_root apt-get clean
rm -rf "$ROOT"/var/lib/apt/lists/* "$ROOT"/tmp/* "$ROOT/etc/resolv.conf.build"
# First boot must be detected (sshd-keygen.service, presets): "uninitialized"
# is systemd's explicit marker; the D-Bus copy must not seed an old ID.
echo uninitialized > "$ROOT/etc/machine-id"
rm -f "$ROOT/var/lib/dbus/machine-id"
ln -s /etc/machine-id "$ROOT/var/lib/dbus/machine-id"
# Clock floor for the first boot: no usable RTC (the PMIC RTC is read-only
# for the AP), so a fresh image would start at the RTC's 1972 epoch.
# systemd advances the clock to this file's mtime at boot; created with the
# build time it is a sane floor until NTP takes over (it also keeps working
# across reboots: updated on sync and on clean shutdowns).
install -d -m 755 "$ROOT/var/lib/systemd/timesync"
install -m 644 /dev/null "$ROOT/var/lib/systemd/timesync/clock"
cleanup
mounts=()
ln -sf ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"

seg check "package list"
# shellcheck disable=SC2016 # dpkg-query format string
in_root_pkglist() { chroot "$ROOT" dpkg-query -W -f '${Package}\t${Version}\t${Architecture}\n'; }
in_root_pkglist > "$OUT/rootfs-packages-$DISTRO_SUITE$IMG_SUFFIX.tsv"

if [ "$ROOTFS_PROFILE" = public ]; then
	log "checking that no device firmware or private data is in the public tree"
	# (a Recommends makes dpkg list the name as "un", not installed)
	[ "$(chroot "$ROOT" dpkg-query -W -f '${db:Status-Abbrev}' firmware-xiaomi-diting 2>/dev/null)" != "ii " ] ||
		die "firmware-xiaomi-diting is installed in the public tree"
	leaks="$(cd "$ROOT" && find usr/lib/firmware/qcom/sm8475 usr/lib/firmware/qca/diting \
		usr/lib/firmware/cirrus/*diting* usr/lib/firmware/updates \
		usr/share/qcom/sm8475 -type f 2>/dev/null || true)"
	[ -z "$leaks" ] || { echo "$leaks" | head; die "device firmware files in the public tree"; }
	[ ! -s "$ROOT/home/$user/.ssh/authorized_keys" ] || die "SSH keys in the public tree"
	! ls "$ROOT"/etc/NetworkManager/system-connections/* >/dev/null 2>&1 ||
		die "NetworkManager connections in the public tree"
fi

seg finalize mkfs
rm -f "$IMG"
truncate -s "$ROOTFS_IMAGE_SIZE" "$IMG"
if [ "${DITING_FDE:-0}" = 1 ]; then
	luks_name="diting-fde-build-$$"
	log "creating LUKS2 + ext4 image $IMG ($ROOTFS_IMAGE_SIZE)"
	if [ -n "${DITING_FDE_KEYFILE:-}" ]; then
		[ -r "$DITING_FDE_KEYFILE" ] || die "DITING_FDE_KEYFILE '$DITING_FDE_KEYFILE' is not readable"
		cryptsetup luksFormat --batch-mode --type luks2 \
			--cipher aes-xts-plain64 --key-size 256 --sector-size 4096 \
			--pbkdf argon2id --pbkdf-memory 1048576 --pbkdf-parallel 4 \
			--label diting-root --key-file "$DITING_FDE_KEYFILE" "$IMG"
		cryptsetup open "$IMG" "$luks_name" --key-file "$DITING_FDE_KEYFILE"
	else
		if [ -z "${DITING_FDE_PASSWORD:-}" ]; then
			DITING_FDE_PASSWORD="147147"
		fi
		printf '%s' "$DITING_FDE_PASSWORD" | cryptsetup luksFormat --batch-mode --type luks2 \
			--cipher aes-xts-plain64 --key-size 256 --sector-size 4096 \
			--pbkdf argon2id --pbkdf-memory 1048576 --pbkdf-parallel 4 \
			--label diting-root "$IMG" -
		printf '%s' "$DITING_FDE_PASSWORD" | cryptsetup open "$IMG" "$luks_name" --key-file=-
	fi
	fs_dev="/dev/mapper/$luks_name"
	mkfs.ext4 -q -L diting-root -b 4096 -d "$ROOT" "$fs_dev" || { cryptsetup close "$luks_name" || true; exit 1; }
	seg check fsck
	e2fsck -fn "$fs_dev" >/dev/null || { cryptsetup close "$luks_name" || true; exit 1; }
	usage="$(image_usage "$fs_dev")" || { cryptsetup close "$luks_name" || true; die "cannot read the superblock of $fs_dev with dumpe2fs"; }
	cryptsetup close "$luks_name"
else
	log "creating ext4 image $IMG ($ROOTFS_IMAGE_SIZE)"
	mkfs.ext4 -q -L diting-root -b 4096 -d "$ROOT" "$IMG"
	seg check fsck
	e2fsck -fn "$IMG" >/dev/null
	usage="$(image_usage "$IMG")" || die "cannot read the superblock of $IMG with dumpe2fs"
fi
[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$IMG" "$OUT/rootfs-packages-$DISTRO_SUITE$IMG_SUFFIX.tsv"
seg_end
# what the image holds: its files and directories, and its data (lib.sh)
read -r inodes_used data_bytes <<<"$usage"
{
	echo "# $(date -u +%FT%TZ) build-rootfs.sh, profile $ROOTFS_PROFILE, desktop ${ROOTFS_DESKTOP:-none}, $(uname -m): layer, segment, seconds, at second"
	printf '%s\n' "${timing[@]}"
	echo "# packages: $(wc -l <"$OUT/rootfs-packages-$DISTRO_SUITE$IMG_SUFFIX.tsv"); in the image: $inodes_used files and directories, $data_bytes bytes of data in $(stat -c %s "$IMG")"
	echo "# total: $((SECONDS - t0)) s"
} | tee -a "$OUT/logs/rootfs-timing.log" >&2
# the logs root wrote are the user's, as the image is
if [ -n "${SUDO_UID:-}" ]; then
	chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$OUT/logs/rootfs-timing.log" ${created_logs:+"$OUT/logs"}
	[ -z "${desk_log:-}" ] || chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$desk_log"
fi
log "rootfs image: $IMG (UNTESTED ON DEVICE)"
