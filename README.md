# Debian 13 on the Redmi K50 Ultra / Xiaomi 12T Pro (diting)

Debian 13 ("trixie") arm64 with KDE Plasma for the Redmi K50 Ultra / Xiaomi 12T
Pro (`diting`, Snapdragon 8+ Gen 1, SM8475), on the upstream stable Linux
kernel (**7.3.6**, `ubuntu-diting/config/kernel.lock`) with a device patch
series (`kernel/patches/`).

## Supported Device & Firmware

- **Supported phone:** **China version** (Redmi K50 Ultra, `diting`).
- **Base firmware:** **`diting_images_OS3.0.3.0.VLFCNXM_20260612.0000.00_15.0_cn_e1371470c2`** (HyperOS 3 / Android 15 CN).
  > Early Linux 7.2.10 + Ubuntu 26.04 bring-up also ran on the global Xiaomi 12T Pro (`22081212UG`); current Debian 13 + Linux 7.3.6 development, camera/modem/fingerprint integration, and testing target the **China version** on the `OS3.0.3.0.VLFCNXM` firmware above.

## Status

On `main`, the port builds **Debian 13 ("trixie") + KDE Plasma** on **Linux
7.3.6** and runs on the phone (boot, UFS, USB gadget/OTG, display 60/90/120 Hz
with hardware Local HBM, touch, A730 GPU with Vulkan 1.4 / OpenCL, Wi-Fi,
Bluetooth, AudioReach stereo speakers & mics, sensors, rear `S5K4H7`/`S5KHM6`
and front `IMX596` cameras with `IFE680` HW ISP, `iris` VPU hardware
decode/encode, 5G SA/LTE data, VoLTE/VoNR + SMS + call audio, under-display
Goodix fingerprint unlock, and optional LUKS2 + `unl0kr` full-disk encryption).
See [docs/BRINGUP_STATUS.md](docs/BRINGUP_STATUS.md) and
[ubuntu-diting/docs/KNOWN_ISSUES.md](ubuntu-diting/docs/KNOWN_ISSUES.md) for
verified hardware status and open items.

- **Install a released image:** [ubuntu-diting/release/INSTALL.md](ubuntu-diting/release/INSTALL.md)
  (images under Releases).
- **Build it yourself:** [ubuntu-diting/README.md](ubuntu-diting/README.md).
- **Owner image from the build workflow, with your SSH key in it**
  (for the maintainer): [ubuntu-diting/docs/OWNER_IMAGE.md](ubuntu-diting/docs/OWNER_IMAGE.md).
- **Hardware status:** [docs/BRINGUP_STATUS.md](docs/BRINGUP_STATUS.md),
  [ubuntu-diting/docs/KNOWN_ISSUES.md](ubuntu-diting/docs/KNOWN_ISSUES.md).
- **Comparison with the SM8475 sibling port** (Xiaomi Pad 6 Pro, liuqin):
  [docs/liuqin-study/](docs/liuqin-study/README.md).
- **Kernel tree** (v7.2.10 + the patches in `kernel/patches` as commits):
  https://github.com/royka1/linux-diting

## Default Encryption, Passwords, and Flashing (GitHub Actions Artifacts)

> [!CAUTION]
> **DATA LOSS & RISK WARNING:**
> GitHub Actions build artifacts (`boot.img`, `vendor_boot.img`, `rootfs.img`, `flash.sh`, and `flash.bat`) flash directly to the device partitions (`boot_<slot>`, `vendor_boot_<slot>`, `dtbo_<slot>`, and `userdata`).
> Flashing `rootfs.img` to `userdata` **permanently erases all Android apps, personal data, and photos** on your phone, and improper flashing or incompatible firmware may cause data loss or render the device unbootable. **Back up your data beforehand. You proceed entirely at your own risk and responsibility.**

Because GitHub Actions cannot embed a maintainer SSH public key, CI release builds ship with **LUKS2 full-disk encryption (FDE)** enabled by default and password login for the `debian` user:

- **Default LUKS2 FDE passphrase** (entered via the `unl0kr` on-screen keyboard at boot): `147147`
- **Default `debian` user password** (login screen and `sudo`): `147147`

### Change Both Default Passwords Immediately After First Boot

For security, **you must change both default passwords immediately after your first boot**:

1. **Change the `debian` user password:**
   ```bash
   passwd
   ```
2. **Change the LUKS2 full-disk encryption (FDE) passphrase:**
   ```bash
   sudo cryptsetup luksChangeKey /dev/disk/by-partlabel/userdata
   ```
   *(Enter the current passphrase `147147`, then enter and confirm your new passphrase.)*

### Flashing Scripts

Unpack/assemble `boot.img`, `vendor_boot.img`, and `rootfs.img` into the same directory, boot the phone into `fastboot` mode (`Power + Volume Down`), and run:
- **Linux / macOS:** `./flash.sh` (or `./flash-diting.sh`)
- **Windows:** `flash.bat` (requires `fastboot.exe` from Android SDK Platform-Tools in `PATH`)

## Sources in this repository

| Path | What | Licence |
| --- | --- | --- |
| `kernel/patches/`, `kernel/config/` | Linux 7.3.6 patch series and config fragment | GPL-2.0 (kernel) |
| `ubuntu-diting/` | build system, Debian packaging, device package, install scripts. The directory keeps the name it had when the tree built Ubuntu | GPL-2.0-or-later |
| `ubuntu-diting/packages/qcom-va-driver/` | patches for [qcom-va-driver](https://github.com/radxa-pkg/qcom-va-driver) (VA-API over V4L2: iris encoder and decoders; the default VA-API driver) | MIT (upstream) |
| `ubuntu-diting/packages/libcamera/`, `hexagonrpc/` | patches for Debian's libcamera (0.7.1, trixie-backports) and for hexagonrpc | upstream licences (LGPL-2.1+, GPL-3.0+) |
| `ubuntu-diting/packages/modemmanager/` | patches for Debian's ModemManager (1.24.0) | upstream licences |
| `ubuntu-diting/packages/audio-topology/` | AudioReach topology for the speakers | BSD-3-Clause macros from linux-msm/audioreach-topology |
| `tools/` | firmware builder, Android super parser, ACDB/topology, camera, DSP and IMS tools | GPL-2.0-or-later |

Upstream projects are fetched at pinned commits by the build that needs them
(`ubuntu-diting/config/diting.conf`); Debian packages come from the Debian
archive.

No Xiaomi or Qualcomm firmware is in this repository or in the images: each
phone extracts its own at first boot (`ubuntu-diting/packages/diting-firmware-setup`).
That includes the GPU's GMU and SQE firmware: Debian 13 has no package with
them.

This is a personal, experimental port, written with the help of an AI coding
assistant (Claude). It is not affiliated with Xiaomi, Qualcomm, Debian or KDE,
and the patches have not been submitted upstream.

## References

External projects, repositories, and documentation referenced across this
repository (see [docs/SOURCES.md](docs/SOURCES.md),
[docs/liuqin-study/](docs/liuqin-study/README.md), and
[ubuntu-diting/config/diting.conf](ubuntu-diting/config/diting.conf) for pinned
commits and details):

### Diting & Upstream Base

- [royka1/diting-ubuntu](https://github.com/royka1/diting-ubuntu) — upstream `diting-ubuntu` project
- [royka1/linux-diting](https://github.com/royka1/linux-diting) — kernel tree (`v7.2.10` + `kernel/patches` as commits)
- [Linux stable (`linux.git`)](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git) — upstream Linux 7.3.6 kernel (previously 7.2.10)

### SM8450 / SM8475 Mainline & Sibling Ports

- [sm8450-mainline/linux](https://github.com/sm8450-mainline/linux) — community SM8450/SM8475 mainline kernel and device tree work
- [sm8450-mainline/fdt](https://github.com/sm8450-mainline/fdt) — extracted vendor device trees (`diting.dts`, `pong.dts`)
- [sm8450-mainline/pmaports](https://github.com/sm8450-mainline/pmaports) — archived postmarketOS packaging for `device-xiaomi-diting` and `device-nothing-pong`
- [sm8450-mainline/firmware-nothing-pong](https://github.com/sm8450-mainline/firmware-nothing-pong) — firmware packaging layout reference
- [postmarketOS/pmaports](https://gitlab.postmarketos.org/postmarketOS/pmaports) — current postmarketOS pmaports
- [yzddmr6/xiaomipad-6pro-mainline](https://github.com/yzddmr6/xiaomipad-6pro-mainline) — Xiaomi Pad 6 Pro (`liuqin`, SM8475) mainline rootfs and device repository
- [yzddmr6/linux-sm8450-liuqin](https://github.com/yzddmr6/linux-sm8450-liuqin) — Xiaomi Pad 6 Pro (`liuqin`) 6.17 kernel repository
- [wkai343/liuqin-linux-kit](https://github.com/wkai343/liuqin-linux-kit) — `liuqin` Linux 7.3 patch kit (reference for `qcom_iris` H.264/HEVC hardware encoding and power/reset sequences)
- [Xlie-Electronic-Customs/linux](https://github.com/Xlie-Electronic-Customs/linux) — XEC kernel (`oneplus-negroni` 7.2 port; IPA v5.1 driver data and SM8450 IPA node)
- [aaronsb/sm-x800-linux](https://github.com/aaronsb/sm-x800-linux) — Galaxy Tab S8+ (SM8450) mainline camera/CAMSS patches

### Android Device Trees & Vendor Kernel Sources

- [LineageOS/android_device_xiaomi_diting](https://github.com/LineageOS/android_device_xiaomi_diting) — LineageOS `diting` device tree (partition sizes, `BoardConfig`)
- [LineageOS/android_device_xiaomi_sm8450-common](https://github.com/LineageOS/android_device_xiaomi_sm8450-common) — LineageOS SM8450 common device tree (boot header v4, offsets, page size)
- [LineageOS/android_kernel_xiaomi_sm8450-modules](https://github.com/LineageOS/android_kernel_xiaomi_sm8450-modules) — vendor kernel modules (CSIPHY v2.1.3 C-PHY tables, SDE DSC helper)
- [LineageOS/android_kernel_xiaomi_sm8450](https://github.com/LineageOS/android_kernel_xiaomi_sm8450) — LineageOS Xiaomi SM8450 kernel (panel/touch reference)
- [Xiaomi-SM8475-Development/android_device_xiaomi_diting](https://github.com/Xiaomi-SM8475-Development/android_device_xiaomi_diting) — older Xiaomi SM8475 Android device tree

### Userspace, Drivers & Subsystems

- [radxa-pkg/qcom-va-driver](https://github.com/radxa-pkg/qcom-va-driver) (mirror: [strongtz/libva-v4l2](https://github.com/strongtz/libva-v4l2)) — VA-API over V4L2 driver for Qualcomm `iris`
- [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) — `hexagonrpcd` file server for the SLPI sensor DSP
- [z3ntu/hexagonrpc](https://github.com/z3ntu/hexagonrpc) — `apps_std_fwrite` / sensor registry commits ported into `packages/hexagonrpc/patches`
- [DylanVanAssche/libssc](https://codeberg.org/DylanVanAssche/libssc) — QMI client for the Qualcomm SLPI sensor core
- [hadess/iio-sensor-proxy](https://gitlab.freedesktop.org/hadess/iio-sensor-proxy) — sensor proxy with SSC support
- [linux-msm/audioreach-topology](https://github.com/linux-msm/audioreach-topology) — AudioReach loudspeaker topology macros
- [AudioReach/audioreach-graphservices](https://github.com/AudioReach/audioreach-graphservices) — AudioReach graph services / ACDB parser for voice call topology
- [qualcomm/fastrpc](https://github.com/qualcomm/fastrpc) — Qualcomm FastRPC userspace (`adsprpcd`)
- [tui/libcamera](https://gitlab.com/tui/libcamera) — `millicam_af_6` branch (software ISP focus control and AF prototype)
- [sdm845/linux](https://codeberg.org/sdm845/linux) — `b4/qcom-cphy` WIP C-PHY patch series (consulted)
- [wrobelda/goodix-fp-spi-linux](https://github.com/wrobelda/goodix-fp-spi-linux) ([wrobelda/linux](https://github.com/wrobelda/linux), [wrobelda/libfprint](https://github.com/wrobelda/libfprint)) — Goodix fingerprint and QSEECOM TEE driver reference
- [postmarketOS/mobile-config-firefox](https://gitlab.postmarketos.org/postmarketOS/mobile-config-firefox) — mobile Firefox configuration
- [Syllo/nvtop](https://github.com/Syllo/nvtop) — GPU/NPU monitor
- [qualcomm/libqcnpuperf](https://github.com/qualcomm/libqcnpuperf) — Qualcomm NPU metrics library (used by `nvtop`)
- [FFmpeg (`ffmpeg.git`)](https://git.ffmpeg.org/ffmpeg.git) — upstream FFmpeg (base for `packages/ffmpeg-diting` V4L2 patches)

### Specifications & Documentation

- [Qualcomm `iris` dynamic encode RFC/patch series](https://lore.kernel.org/linux-media/20260723-dynamic_encode-v4-0-5fd6bd549ead@oss.qualcomm.com/) — `linux-media` mailing list
- [Linux V4L2 stateful encoder documentation](https://www.kernel.org/doc/html/latest/userspace-api/media/v4l/dev-encoder.html)
- [Chromium `branch-heads/8127`](https://chromium.googlesource.com/chromium/src/+/refs/branch-heads/8127/) — Chromium VA-API / V4L2 encoder reference
- [linux-firmware](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git) — RTL8156B USB-Ethernet firmware (`rtl8156b-2.fw`)
- [Waydroid](https://docs.waydro.id) ([repo.waydro.id](https://repo.waydro.id)) — Android container documentation and repository
- [Debian cryptsetup initramfs](https://cryptsetup-team.pages.debian.net/cryptsetup/README.initramfs.html) & [`crypttab(5)`](https://manpages.debian.org/trixie/cryptsetup/crypttab.5.en.html) — full-disk encryption references
