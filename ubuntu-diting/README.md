# ubuntu-diting

Debian 13 ("trixie") arm64 with KDE Plasma for the Xiaomi 12T Pro / Redmi K50
Ultra (`diting`, SM8475) on the upstream **stable** Linux kernel (locked:
**7.2.10**) plus the Diting patch series in `../kernel/patches`. The
directory is still called ubuntu-diting: that is what it built until
2026-11-28, and `main` still does (Ubuntu 26.04, `resolute`, with Phosh).

Status of the `debian13` branch: **nothing of it has run on a phone yet**, and
it has not been built from zero end to end (the from-zero build on the x86_64
server was stopped in its rootfs stage as too slow). What has been done there,
with the arm64 steps emulated: every local package but the sensors and libcamera
ones built on Debian 13; the rootfs script run through, its checks passing on
that image (`docs/KNOWN_ISSUES.md`, at the top, has the list). The kernel and the device
integration are those of `main`, which runs as a daily-usable phone there
(calls, SMS, mobile data, Wi-Fi, audio, sensors, two rear cameras, hardware
video decoding and encoding); what changed is everything around them — the
distribution, the desktop and the packages rebuilt for it. What is known to
be open is in `docs/KNOWN_ISSUES.md`, at the top; the evidence of the
subsystems is in `../docs/BRINGUP_STATUS.md` and is from the Ubuntu images.
Installing a released image: `release/INSTALL.md`.

## Layout

```
linux-diting/
├── docs/                    SOURCES, HARDWARE, BRINGUP_STATUS, KERNEL_PORTING, DECISIONS
├── kernel/
│   ├── patches/             patch series on top of the signed stable tag
│   └── config/diting.config config fragment on top of arm64 defconfig
├── tools/                   firmware builder, super/lp parser, ACDB/topology, camera, DSP diag, IMS tools
├── references/              upstream and community trees, each fetched by the build that needs it (git-ignored)
├── device-data/             PRIVATE dumps from the owner's phone (git-ignored, never published)
└── ubuntu-diting/
    ├── Makefile, config/    diting.conf, kernel.lock, package lists, apt keys
    ├── scripts/             build, inspect and verify scripts
    ├── packages/            device-xiaomi-diting, diting-firmware-setup, qcom-va-driver,
    │                        hexagonrpc, libcamera, modemmanager, audio-topology (debian/ + patches),
    │                        cellular-settings (a GTK 4 app in Rust, its own sources)
    ├── release/             flash script and install guide shipped with images; add-ssh-key.sh (local only)
    ├── docs/
    ├── work/                temporary (git-ignored)
    └── output/              debs, images, logs (git-ignored)
```

## Build

```sh
cd linux-diting/ubuntu-diting
make check-host            # host tools (docs/BUILD.md lists the packages)
make sources               # clone + signature-check v7.2.10 (the kernel alone)
make kernel packages       # linux-image-*.deb, device-xiaomi-diting, fastrpc, hexagonrpcd
make qcom-va-driver firmware-setup   # VA-API driver, first-boot firmware extraction (arm64 chroot)
make ffmpeg               # ffmpeg + ffprobe for /usr/local/bin of the rootfs (ci/FFMPEG.md)
make cellular-settings    # Cellular Settings, the app for the modem's network settings
make sensors libcamera     # the phone's sensors and cameras, with their patches (packages/)
make pipewire-libcamera    # PipeWire's camera plugin against that libcamera (after make libcamera)
make release               # both images (sudo): the public one, packed for download, then the owner one
make public-release        # the public one alone
make owner-release        # the owner one alone
```

`make release` makes both images in turn. Its public half, `make
public-release`, builds the root filesystem with `ROOTFS_PROFILE=public`:
no device firmware, a default PIN (147147), no SSH keys and no debug shell on
the kernel command line. It then packs `output/release/ubuntu-diting-<date>/`
(boot.img, vendor_boot.img, sparse rootfs.img, flash script, checksums) into
`.tar.xz` parts. `make rootfs` (default `ROOTFS_PROFILE=owner`) builds the
developer image instead: the local `firmware-xiaomi-diting` if `make firmware`
built it, a password-less account (`debian`) with the build user's SSH key. Both have
the desktop unless `ROOTFS_DESKTOP=` is empty: KDE Plasma, started by sddm
(`config/packages-desktop.list`).

`make owner-release` makes the owner image to flash: the rootfs built again
after `make sensors libcamera`, so with every local package, and
`output/owner/` (boot.img, vendor_boot.img, sparse rootfs.img). Every rootfs
of this tree also has its own ffmpeg and ffprobe in `/usr/local/bin`
(`make ffmpeg`, `ci/FFMPEG.md`): ahead of the archive's ffmpeg on every
PATH, so they are what `ffmpeg` runs there. The account of every image is
`debian` (since 2026-11-29; `ROOTFS_USER` names another): it
has no password and SSH accepts keys only, so the image needs a key before
it can be logged in to: the build user's (`ROOTFS_SSH_PUBKEYS`) when there
is one, else `release/add-ssh-key.sh` puts one in. That is a local step on
the machine the CI artifact is downloaded to, done in a container (docker:
nothing runs as root on the machine and nothing is mounted there); the
workflow neither runs the script nor ships it. `docs/OWNER_IMAGE.md` has
the steps, `ci/BUILD.md` the artifacts.

Every rootfs also has Cellular Settings (`make cellular-settings`,
`packages/cellular-settings/README.md`), the app in which the modem's
network mode, network preference and mobile data connections are set and
kept for the next boot. Those settings are each phone's own and no package
carries them: a rootfs installed again starts without them, and a modem on
a network with no 2G/3G of its own then drops off every few minutes until
they are set again (`docs/KNOWN_ISSUES.md`).

`make sensors` and `make libcamera` build in the arm64 buildd chroot, like
the other local packages, and need no rootfs (until 2026-11-28 they built
inside a copy of it): natively on an arm64 host, under qemu-user elsewhere
(slower). Their patches are in `packages/`; the libcamera ones are carried
on the 0.7.1 of trixie-backports (trixie itself has 0.4.0). `make libcamera`
makes no `libcamera-doc`: no image installs it.

PipeWire's camera plugin as the archive ships it (`libspa-0.2-libcamera`) is
linked to libcamera 0.4, so a program that reaches the camera through
PipeWire would use the library without the diting sensor helpers.
`make pipewire-libcamera`, after `make libcamera`, builds that one plugin
against the libcamera rebuilt here (the plugin of PipeWire 1.4.9, the first
that compiles against 0.7, on the spa headers of trixie's 1.4.2), as a
package of the same name; the device package pins it, so the archive's does
not replace it. It cross-builds in seconds.

Nothing here flashes the phone; `release/flash-diting.sh` is run by the user.

## Firmware

The phone needs Xiaomi/Qualcomm firmware that is signed for the device and
may not be redistributed (ADSP, modem, IPA, SLPI, GPU zap shader, video,
Bluetooth NVM, Wi-Fi board data, speaker amplifier tuning, the ACDB voice
calibration, camera register tables). Images never contain it:
`diting-firmware-setup` reads it at first boot from the phone's own Android
partitions (read-only) and builds `firmware-xiaomi-diting` locally, with the
same builder (`tools/firmware/diting-build-firmware`) that `make firmware`
uses on the owner's backups. On Debian 13 the GPU's GMU and SQE firmware
are among what it takes: no package of the distribution has them, and the
kernel does not bind the GPU without them. Details: `docs/FIRMWARE.md`.

## Updating the kernel

```sh
make check-latest-kernel   # read-only comparison with kernel.org
make update-kernel         # verify new signed tag, rebase patches, rewrite kernel.lock
```

No build target changes the locked version.

## Verify without the phone

`make verify` checks the kernel release string, DTB, deb contents, the rootfs
(`os-release`, arm64 dpkg, systemd, signed sources, the desktop and its
on-screen keyboards, no Phosh and no snapd, initramfs, the ffmpeg in
`/usr/local/bin`) and compares the boot images field by field with the stock
images. Passing it says nothing about whether the phone boots.
