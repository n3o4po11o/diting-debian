# Build

The whole build also runs from zero in a container built from `ci/Dockerfile`,
with every stage timed and the results packed for upload; that is the
repeatable way and is described in `ci/BUILD.md`. The rest of this page is
about building directly on a host.

For the kernel alone nothing has to be installed on the host at all:
`ci/KERNEL.md` builds the toolchain of this page into an image
(`ci/Dockerfile.kernel`) and runs the kernel targets in it. That is how the
kernel has been built since 2026-11-26, on a Debian 13 x86_64 host with
nothing but git, docker, rsync and tmux on it.

The rest - the packages and the root filesystem - runs on such a host in the
builder image of `ci/Dockerfile`, in a privileged container, the way
`ci/BUILD.md` describes for CI. The kernel is cross-built there. Every
package that has to be compiled is cross-built too, since 2026-11-28: in a
build chroot of the host's own architecture, with the cross toolchain and
the arm64 libraries taken from the same archive (below, and
`docs/BUILD_PIPELINE_OPTIMIZATION.md`, 4.9). What still runs under qemu-user
is what has to be an arm64 program: the root filesystem (dpkg's maintainer
scripts), and two packages that do not cross-build yet, libcamera and
ModemManager. The image has the cross toolchain with the target's libc
headers, and the driver mounts binfmt_misc in the container and registers
the static qemu with the `F` flag (trixie's own entry names a wrapper that
cannot find qemu inside a chroot, `docs/VIDEO_ENCODE.md`, 12.1).

## Host

Tested host: Armbian 26.2.1 (Debian 13 trixie), **native aarch64** (CIX P1, 12
cores, 31 GiB RAM), GCC 14.2.0. On x86_64 hosts the scripts default to
`CROSS_COMPILE=aarch64-linux-gnu-` and debootstrap runs `--foreign` with
`qemu-user-static` (not tested in this session).

Debian host packages (Debian 13 is what the builder image is):

```sh
sudo apt install git gnupg2 make gcc bc flex bison perl python3 python3-venv \
  libssl-dev libelf-dev libdw-dev device-tree-compiler mkbootimg rsync curl \
  dpkg-dev debhelper fakeroot lintian debootstrap debian-archive-keyring sudo \
  e2fsprogs zstd lz4 cpio kmod xz-utils shellcheck yamllint adb fastboot
# x86_64 hosts additionally: gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu
#   libc6-dev-arm64-cross qemu-user-static binfmt-support
python3 -m venv ../tools/venv && ../tools/venv/bin/pip install dtschema   # for make dtbs-check
```

(`mkbootimg`/`unpack_bootimg` come from Debian's `mkbootimg` package;
`fdtput`/`fdtget` from `device-tree-compiler`.)

### openSUSE Tumbleweed x86_64 (the build host from 2026-10-14 until 2026-11-26)

Kernel r37 onward is cross-built on a Ryzen 7 5800X (16 threads, about 14
minutes for a clean kernel build) because the CIX P1 host corrupts memory
under build load (see below).

```sh
sudo zypper install cross-aarch64-gcc14 cross-aarch64-binutils qemu-linux-user \
  debootstrap fakeroot android-tools-mkbootimg debhelper
```

The scripts detect `aarch64-suse-linux-` as cross prefix. On a host without
a dpkg database, `build-kernel.sh` passes an empty `--admindir` to
`dpkg-buildpackage` (build-dependency check skipped), wraps `depmod` with
`-m /lib/modules` (openSUSE's kmod defaults to `/usr/lib/modules`; the
package keeps `/lib/modules` like all earlier revisions) and skips the
`linux-headers` package (its scripts would need an arm64 libc, which the
kernel-only cross compiler lacks; the phone does not install it). The
`linux-image` package is file-for-file identical to the natively built one
(r36 vs r37: 4202 paths).

openSUSE ships no Debian archive keyring: `config/keyrings/debian-archive-keyring.gpg`
(debian-archive-keyring 2025.1, the file of the builder image's base) is used
for debootstrap so that the Release signature is checked. `img2simg`
(android-tools) makes the sparse image for `make release` — flashing a raw
`output/ubuntu-diting-rootfs-*.img` directly with `fastboot flash userdata`
must go through `img2simg` first (macOS `fastboot` fails with
`Failed reading from userdata` on unsparsed 10 GiB raw images).

The package builds that need a chroot (`build-qcom-va-driver.sh`, the default
VA-API driver; `build-firmware-setup.sh`, `build-modemmanager.sh`,
`build-mobile-config-firefox.sh`, `build-sensors.sh`, `build-libcamera.sh`,
`build-pipewire-libcamera.sh`, `build-cellular-settings.sh` without docker,
`build-fastrpc.sh` and `build-ffmpeg.sh`) use `lib-buildd.sh`, which has a
chroot for each way:

- On an arm64 host, every one of them builds in the arm64 buildd chroot
  (`work/build-chroot-<suite>-arm64`, created with
  `debootstrap --variant=buildd`), natively. Its apt sources are those of the
  rootfs, backports included; for the packages whose source comes from the
  archive (`apt-get source`, `build-dep`) it has the archive's source
  packages too (`buildd_src`).
- On a host of another architecture, a script that calls
  `buildd_setup cross` builds in a chroot of the host's own architecture
  instead (`lib-cross.sh`, `work/cross-chroot-<suite>-amd64`), where arm64 is
  added as a second architecture: the cross compiler builds for arm64
  against the arm64 packages of the same archive, and debhelper packs the
  result. Nothing runs under qemu-user there but the tests and a tool of the
  target. `DITING_CROSS=0` takes the arm64 chroot under qemu-user on such a
  host too (registered by `qemu-linux-user`; the `F` flag makes the
  interpreter usable inside the chroot).

All of them take the cross way but `build-modemmanager.sh` and
`build-libcamera.sh`, which still build in the arm64 chroot under qemu-user
(`docs/BUILD_PIPELINE_OPTIMIZATION.md`, 4.9.4, says what they would need).

`build-ffmpeg.sh` builds in a chroot too: the ffmpeg and ffprobe that
`build-rootfs.sh` puts in `/usr/local/bin` of the rootfs, with the packages
of `config/packages-ffmpeg.list` (`ci/FFMPEG.md`). That is the point of
building it there: the binaries are linked against the libraries and the
glibc of the release the rootfs is built from, and `build-rootfs.sh`
installs the ones they need.

Times on the build server (x86_64, 15 threads, one build at a time,
2026-11-28), the emulated build of the arm64 chroot against the cross one:
cellular-settings 44 minutes against 1 minute 44 seconds, ffmpeg about 55
minutes against 2 minutes 22 seconds, sensors 3.5 minutes against 51
seconds; libcamera, still emulated, 44 minutes, 35 since `libcamera-doc` is
not built. The rest are a matter of seconds either way.

No package is built twice from the same inputs. Since 2026-11-28 every
build script asks the cache of `lib.sh` before it builds: the fingerprint of
the package's inputs (upstream commit, patches, packaging, the script, the
way of building, the three libraries) against `output/cache/<name>.stamp`,
and whether everything the last build wrote is still there with its hash.
When both hold the script prints `built … from these inputs; not built
again` and exits, without a chroot. `DITING_CACHE=0` builds anyway,
`DITING_CACHE_TTL` (hours) says how old a stamp may be, and a tree without
`output/` builds everything - the from-zero build (`ci/BUILD.md`) starts
that way, so a release never uses a stamp. Not cached: the device package (a
second) and the kernel (which keeps its own, `.diting-stamp`).
`docs/BUILD_PIPELINE_OPTIMIZATION.md`, 4.2, has what a fingerprint holds
and how it was verified.

`make libcamera` makes no `libcamera-doc` (the owner's decision of
2026-11-28): no image installs it, and its build dependencies alone (TeX
Live) took 21 minutes to install under qemu-user. The build dependencies
installed are the architecture-dependent ones, the documentation is switched
off in the archive's `debian/rules`, and only the architecture-dependent
packages are made.

`make pipewire-libcamera`, after `make libcamera`, is PipeWire's camera
plugin built against that libcamera. The archive's plugin is linked to
libcamera 0.4, which has no diting sensor helper: a program that reaches the
camera through PipeWire would use the library without the patches. The
plugin of PipeWire 1.4.9, the first that compiles against 0.7, is built on
the spa headers of trixie's 1.4.2 into a package of the archive's name,
and the device package pins it. Cross-built in the buildd chroot of the
host's architecture, in seconds; `build-rootfs.sh` installs it with the
libcamera packages (`docs/BUILD_PIPELINE_OPTIMIZATION.md`, 4.10).

## Known host issue: compiler crashes with transparent huge pages

On the build host (CIX P1, kernel `7.1.8-edge-cix-p1`, THP `always`) parallel
GCC runs crashed randomly (segfaults, `pop_scope` ICEs, and once a bogus syntax
error in an unmodified file), at -j12, -j8 and -j4 alike. Measurements:

| Test | Failures |
| --- | --- |
| same compile, 20x sequential | 0/20 |
| same compile, 12 parallel x 6, THP on | 6/72 |
| same compile, 12 parallel x 6, THP off (`prctl(PR_SET_THP_DISABLE)`) | 0/72 |
| sha256 of a 192 MiB file on all cores | 0 mismatches |

THP under concurrent load is the main trigger on this host kernel (not the
source code, not a single core), but not the only one: with THP disabled, a full
-j12 build had 0 crashes, yet crashes returned when a QEMU TCG guest ran
alongside the build (load ≈ 15). The host is therefore marginal under very heavy
load and its output must be checked, not trusted. The build therefore runs make under `work/tools/nothp`
(built from `tools/src/nothp.c`), which disables THP for the build processes only;
no host setting is changed. Disable with `DITING_NOTHP=0`. A retry on ICE remains
as a safety net (`output/logs/kernel-ice.log`), and `scripts/check-reproducible.sh`
rebuilds everything and compares Image, DTB and all modules bit for bit to detect
silent miscompiles.

Owner action suggested (outside this project): report/upgrade the host kernel, or
set `transparent_hugepage=madvise` on the host.

2026-10-13 (host up 24 days): even with THP disabled, one kernel link (ld
segfault, BFD assertion) and one `dpkg-deb` (SIGPIPE) failed and the libcamera
C++ build hit gcc internal compiler errors three times in a row (-j12 and -j6),
while the same builds had been clean before. A host reboot was not tried.
libcamera was then built natively on the phone instead (Ubuntu 26.04 arm64,
same compiler, about 10 minutes):

    # on the phone, in ~/build/libcamera with the Ubuntu source + packages/libcamera/*.patch
    dpkg-source -x libcamera_*.dsc src && cd src
    cp ../*.patch debian/patches/ && ls ../*.patch | xargs -n1 basename >> debian/patches/series
    QUILT_PATCHES=debian/patches quilt push -a
    dch -v "$(dpkg-parsechangelog -S Version)diting1" -D resolute "..."
    sudo mk-build-deps -i -r -t "apt-get -y --no-install-recommends" debian/control
    DEB_BUILD_OPTIONS="nocheck parallel=8" dpkg-buildpackage -b -us -uc
    # afterwards: purge libcamera-build-deps and remove exactly the packages it
    # pulled in (not a plain autoremove, which also takes unrelated orphans)

The packages go to `output/debs/libcamera/`, which `build-rootfs.sh` installs.

## Targets

See `make help`. Timing on the host above: kernel ≈ 25 min at -j12 (`defconfig` + fragment
builds all arm64 modules), rootfs ≈ 10 min, everything else seconds.

## Reproducibility

- kernel: locked tag object + commit + signer fingerprint (`config/kernel.lock`);
  `KBUILD_BUILD_USER/HOST/TIMESTAMP` fixed; source exported without `.git`
- patches/fragment/lock digest stored in `work/kernel-src/.diting-stamp`; any
  change re-exports the tree and wipes kernel objects
- the distribution: suite and mirror in `config/diting.conf`; installed versions recorded in
  `output/rootfs-packages-<suite>.tsv` (archive contents change over time, so the
  rootfs is reproducible in configuration, not bit-for-bit)
