# Debian 13 for the Xiaomi 12T Pro (diting)

Debian 13 "trixie" (arm64) with KDE Plasma, on a mainline Linux 7.2 kernel.
Experimental, and newer than it looks: **this image has not been run on a
phone yet** (2026-11-28). It has the kernel, the device integration and the
firmware extraction of the Ubuntu images, which run as a daily phone on one
unit (22081212UG, EEA, HyperOS OS3.0.5.0.VLFEUXM); the distribution, the
desktop and the packages rebuilt for them are new. Sources:
https://github.com/royka1/diting-ubuntu (the `debian13` branch).

## What works

The table is what was measured on the Ubuntu images (26.04 with Phosh), on
that one unit. The Debian image has the same kernel, device package and
phone-extracted firmware for each of these; none of it has been measured on
it yet.

| Function | State |
| --- | --- |
| Display 60/90/120 Hz, touch, GPU (Turnip/freedreno, GPU-rendered desktop) | works |
| Wi-Fi, Bluetooth | works |
| Loudspeakers (with Xiaomi's speaker protection and this phone's calibration), microphones | works |
| Calls (3G, earpiece and speaker, echo cancellation), SMS, mobile data (LTE/5G) | works; no VoLTE, calls fall back to 3G |
| Battery level, charging status | works |
| Rotation, proximity (screen off at the ear), light, compass | works |
| Rear main camera (200 MP) and ultrawide | work in GNOME Snapshot; no colour tuning yet, autofocus slow |
| Hardware video decoding (H.264, HEVC, VP9) in Firefox and Chromium | works; 4K YouTube plays smoothly |

Not working or not tested: front and macro cameras, the video encoder, AV1,
VoLTE, fingerprint sensor, NFC, IR blaster, USB host mode, vibration.
The phone's vendor partition also carries drivers for a Samsung HM6 main
camera; if your unit has that sensor instead of the HP1, the main camera
does not work. Details: `docs/KNOWN_ISSUES.md` in the source repository;
what is open on the Debian image is at its top.

What is different on the Debian image, and is checked there first:

- **The desktop is KDE Plasma**, not Phosh. The login screen is sddm, with
  Qt's virtual keyboard; in the session and at the lock screen the keyboard
  is Maliit. Scaling, rotation, the power key, blanking and suspend as a
  desktop behaves them on a phone: not tuned yet.
- **The GPU firmware** (`gmu_gen70000.bin`, `a730_sqe.fw`) comes from the
  phone's own vendor partition with the rest: Debian 13 ships no package
  with it. The SQE firmware is then the vendor's version, not the one of
  linux-firmware the Ubuntu images ran.
- **Chromium is Debian's package**, in the image; it was a snap on Ubuntu.

## Before you start

- **This erases Android's data** (userdata: apps, photos, everything). Back
  up first.
- The **bootloader must be unlocked** (Xiaomi's unlock tool, which takes a
  waiting period).
- Android should be a recent HyperOS/MIUI for this phone. The first Debian
  boot copies the phone's own firmware (modem, audio DSP, GPU, Wi-Fi/BT
  calibration, cameras) from the Android partitions of the active slot, so
  that slot must hold a complete, booting Android. Other firmware versions
  than the tested one should work but are untested.
- A computer with `fastboot` (Android platform-tools) and a USB cable.

## Install

1. Download the release archive (`ubuntu-diting-<date>.tar.xz`, or all
   `.tar.xz.NNN` parts if it is split) and its `.SHA256SUMS`, and check:
   `sha256sum -c ubuntu-diting-*.SHA256SUMS`
2. Unpack:
   - Linux/macOS: `cat ubuntu-diting-*.tar.xz* | tar -xJ`
   - Windows: open the `.tar.xz` (or `.tar.xz.000`) file with 7-Zip and
     extract it twice (xz, then tar).
3. Phone off, then hold **power + volume down** until FASTBOOT shows;
   connect USB.
4. In the unpacked directory run `./flash-diting.sh` (Linux/macOS). It
   checks the phone, shows the active slot and asks before writing. On
   Windows run the same commands by hand, with `<slot>` from
   `fastboot getvar current-slot`:

   ```
   fastboot flash boot_<slot> boot.img
   fastboot flash vendor_boot_<slot> vendor_boot.img
   fastboot erase dtbo_<slot>
   fastboot flash userdata rootfs.img
   fastboot reboot
   ```

5. First boot: the screen shows text while the phone copies its firmware
   (about 2 minutes), then it **reboots by itself once**. The root
   filesystem grows to the whole userdata partition. Then the login screen
   (sddm) comes up.
6. Tap the screen once for the password field: the account is **debian**,
   and its PIN is **147147**, typed on the login screen's virtual keyboard
   (the keyboard button is the first of the row under the password field).
   Then change the PIN: open Konsole and run `passwd`.

## After installing

- Connect to Wi-Fi in the network applet. Updates:
  `sudo apt update && sudo apt upgrade` (Debian packages; the kernel and
  device packages come from the release).
- The clock: the phone has no clock of its own that survives a power off,
  so the time comes from the network. Where the time servers of the rest of
  the world get no answer (as on the networks of China) the clock stays
  behind and HTTPS fails. The image has systemd-timesyncd try two servers
  that answered there, after Debian's own (device 0.7.38).
- Mobile data: set the APN with NetworkManager
  (`nmcli c add type gsm ifname '*' con-name mobile gsm.apn <your-apn>`),
  or on the Mobile data page of the Cellular Settings app.
- Network mode and network preference: the Network page of Cellular
  Settings. Turn on "Keep for next boot" there, or the choice lasts only
  until the next boot. On a carrier with no 2G/3G network of its own
  (China Telecom, for one) choose "EPS only, data-centric": without it the
  network refuses the modem ("CS domain not available") and it drops off
  the network every few minutes.
- SSH is installed but accepts keys only: the account is `debian`; put your
  key into its `~/.ssh/authorized_keys` first. Over USB the phone appears as a network
  adapter; it is 172.16.42.1, the computer takes 172.16.42.2.
- If the firmware copy failed (no sound, no modem, no GPU, slow graphics),
  `/var/lib/diting-firmware-setup/failed` exists; see
  `journalctl -u diting-firmware-setup` and retry with
  `sudo diting-firmware-setup --reboot`.
- Android apps (Waydroid): not preinstalled. Waydroid's own images need two
  fixes on this phone (no storage, no internet with kernels before r44); see
  https://github.com/royka1/diting-ubuntu/blob/main/ubuntu-diting/docs/WAYDROID.md

## Back to Android

Flash `boot`, `vendor_boot` and `dtbo` of the same slot from the stock
fastboot ROM of your HyperOS version (or the full fastboot ROM with Xiaomi's
flash script), then `fastboot -w` to format userdata.

## Licences

The kernel (GPL-2.0), the build system and packages (GPL-2.0-or-later) and
all patches are in https://github.com/royka1/diting-ubuntu and
https://github.com/royka1/linux-diting. Debian packages come from the
Debian archive (sources via `apt source`); Firefox from Mozilla's package
repository. The image contains no Xiaomi or Qualcomm firmware: it is read
from each phone's own partitions at first boot.
