# Firmware

| Component | Needed for | Linux path (expected) | Source | Status |
| --- | --- | --- | --- | --- |
| none | stages C–F (kernel, initramfs, UFS, USB, headless rootfs) | – | – | not needed |
| GPU A730 (`a730_sqe.fw`, `gmu_gen70000.bin`, zap shader) | stage G | `updates/qcom/a730_sqe.fw`, `updates/qcom/gmu_gen70000.bin` on Debian 13 (`firmware-xiaomi-diting` 0.9.6: the phone's own, from `/vendor/firmware`; on the Ubuntu images the archive's `qcom/a730_sqe.fw.zst`, `qcom/gmu_gen70000.bin.zst`) + `qcom/sm8475/xiaomi/diting/a730_zap.mbn` (`firmware-xiaomi-diting`, local) | sqe/gmu: on Debian 13 the vendor partition's, taken at first boot - no package of Debian 13 has them (firmware-qcom-soc stops at a660 for the a6xx and has `a702_sqe.fw`; linux-firmware got the a730's after its snapshot of 20250410) - the GMU firmware being byte for byte linux-firmware's on the owner's unit and `a730_sqe.fw` another version there (74676 against 75924 bytes; not on a phone yet); on Ubuntu linux-firmware 20260319 (distributable); zap: owner's `/vendor/firmware/a730_zap.mbn`, sha256 `1cc7c7f4…6310` (differs from linux-firmware's sm8450 zap) | DEVICE-TESTED 2026-10-12 (FD730/Turnip, phoc on GPU) |
| ADSP | audio, battery via pmic_glink | `qcom/sm8475/xiaomi/diting/adsp.mbn` | owner's firmware_mnt `adsp.mdt`+`bNN`, squashed by `tools/mdt-squash.py` (sha256 in package MANIFEST) | DEVICE-TESTED (running) |
| CDSP (compute DSP, Hexagon v69) | FastRPC compute, HTP | `qcom/sm8475/xiaomi/diting/cdsp.mbn`; process shells and vendor CDSP libraries in `/usr/share/qcom/sm8475/Xiaomi/diting/dsp/cdsp/` | owner's firmware_mnt `cdsp.mdt`+`bNN` (squashed) and `/vendor/dsp/cdsp` (`firmware-xiaomi-diting` 0.9.5, local) | DEVICE-TESTED 2026-10-21 (running, FastRPC unsigned PD tests pass) |
| CS35L41 amplifiers | loudspeakers | `cirrus/cs35l41-dsp1-spk-prot-diting{.wmfw,-b.bin,-t.bin}` | owner's `/vendor/firmware` | packaged; DSP protection not yet used |
| MPSS (modem) | cellular | `qcom/sm8475/xiaomi/diting/modem.mbn` + `modem_pr/` (carrier MBNs, served by tqftpserv) | owner's firmware_mnt `modem.mdt`+`bNN` (squashed), `modem_pr/` tree | DEVICE-TESTED (registers, SMS) |
| IPA GSI (`ipa_fws`, PAS 15) | mobile data | `qcom/sm8475/xiaomi/diting/ipa_fws.mbn` | owner's firmware_mnt `ipa_fws.mdt`+`b00..b04` (squashed), sha256 `47e8a3d1…a6b9`; loaded into `ipa_gsi_mem` like the vendor DT | DEVICE-TESTED (IPA setup completed, data flows) |
| Video codec IRIS2 (`vpu20_4v`, PAS 9) | video decode and encode | `qcom/sm8475/xiaomi/diting/vpu20_4v.mbn` (`firmware-xiaomi-diting` 0.9.2, local) | owner's `/vendor/firmware/vpu20_4v.mbn` (the file Android loads; same video-firmware.2.4 build as the split `.mdt`), sha256 `fbae62c0…f473` | DEVICE-TESTED 2026-10-13 (HEVC/H.264 decode); H.264/HEVC encode with driver-fix patches 0119–0129, 2026-11-26 |
| WLAN (QCA6490 = WCN6855 hw2.1) / BT | Wi-Fi/BT | `updates/ath11k/WCN6855/hw2.1/nfa765/{amss,m3}.bin` (owner's `qca6490/amss20.bin`, WLAN.HSP.2.0.c2, and `m3.bin`; directory selected by patch 0087; the archive's nfa765 files as fallback: `firmware-atheros` on Debian 13, the package `firmware-xiaomi-diting` depends on there, Ubuntu's `linux-firmware-qualcomm-wireless` before) + `updates/ath11k/WCN6855/hw2.1/board-2.bin` (owner's `bd_l12gl.elf`, the file Android loads, with the MAC from `persist/qca6490/wlan_mac.bin`, built by `tools/ath11k-board2.py`); `qca/diting/hpbtfw21.tlv`, `qca/diting/hpnv21*` (owner's bt_firmware) | Ubuntu + owner's phone | DEVICE-TESTED (Wi-Fi 2.4 + 5 GHz, BT up); the default HSP.1.1-03125 firmware rejects the Xiaomi board data; the vendor `amss.bin` (other chip revision) does not boot, `amss20.bin` does |

Rules: Diting blobs come only from the owner's own phone (or a verified Diting
firmware for the same region), with path, sha256 and version recorded; nothing from
Nothing/Motorola/Realme. Blobs are never committed (`device-data/` is git-ignored);
`make firmware` builds the local-only `firmware-xiaomi-diting` package (manifest with sha256 in `/usr/share/doc/firmware-xiaomi-diting/MANIFEST`). The listing of the vendor firmware
directories is in `device-data/info/firmware-listing.txt`.

## First-boot extraction (public images)

Public images (`make release`) contain none of the device firmware. The
`diting-firmware-setup` package (first boot, `diting-firmware-setup.service`,
before the login screen) builds `firmware-xiaomi-diting` on the phone from
its own Android partitions of the active slot (`diting-mark-boot-successful
--print-slot`), all read-only:

| Android path | Source on the phone |
| --- | --- |
| `/vendor/firmware_mnt` | `modem_<slot>` (vfat, `shortname=lower` as on Android) |
| `/vendor/bt_firmware` | `bluetooth_<slot>` (vfat) |
| `/vendor/dsp` | `dsp_<slot>` (ext4, `ro,noload`) |
| `/mnt/vendor/persist` | `persist` (ext4, `ro,noload`) |
| `/vendor/{firmware,etc/acdbdata/ukee_mtp,etc/sensors,lib64/camera}` | `vendor_<slot>` in `super`: extents from the liblp metadata (`tools/lpmeta.py`, metadata slot = A/B slot), read-only dm-linear map; the four directories come out of the EROFS image with `fsck.erofs --path` where erofs-utils has it (Ubuntu 26.04), else through a read-only mount by the kernel's erofs (Debian 13, whose erofs-utils 1.8 has no `--path`: the first image of 2026-11-28 stopped there), else by extracting the whole image |

The tree is passed to `tools/firmware/diting-build-firmware` (`FW_TREE`), the
same builder `make firmware` runs on the tar backups (`FW_SRC`). Validated on
the owner's phone (2026-10-14, HyperOS OS3.0.5.0.VLFEUXM, slot b): all 875
files byte-identical to the package built from the Android-side backups,
including the voice topology and the vendor modification times of the
sensor configuration; about 2 minutes. The service then installs the package
and reboots once. On failure it leaves `/var/lib/diting-firmware-setup/failed`
and the system boots without firmware (software rendering, no audio/modem).
Since 0.1.5 the marker names the version of the package whose attempt failed,
and the unit (`ExecCondition`, the script's `--pending`) tries no more until
the package is another version.

alsa-lib 1.2.16 accepts at most 16 KiB per `bytes` list, so `voice-tplg.py`
splits the calibration blobs into several data sections (alsatplg
concatenates them; the topology binary is unchanged).
