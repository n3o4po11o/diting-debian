# Debian 13 on the Xiaomi 12T Pro (diting)

Debian 13 ("trixie") arm64 with KDE Plasma for the Xiaomi 12T Pro / Redmi K50
Ultra (`diting`, Snapdragon 8+ Gen 1, SM8475), on the upstream stable Linux
kernel with a device patch series.

This is the `debian13` branch. It replaced Ubuntu 26.04 with Phosh on
2026-11-28; the `main` branch still builds that. Status of this branch:
**not yet run on a phone, and not yet built from zero end to end**. On an
x86_64 host, with the arm64 steps emulated, every local package but the
sensors and libcamera ones was built on Debian 13, and the rootfs script ran
through on a tree built up in steps; the from-zero build was stopped in its
rootfs stage as too slow. Everything the documents say was *tested on the
device* was tested on the Ubuntu images (`ubuntu-diting/docs/KNOWN_ISSUES.md`
has what is open here; `docs/BUILD_PIPELINE_OPTIMIZATION.md` has the state of
the build and what is to change in it).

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

## Sources in this repository

| Path | What | Licence |
| --- | --- | --- |
| `kernel/patches/`, `kernel/config/` | Linux 7.2.10 patch series and config fragment | GPL-2.0 (kernel) |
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
