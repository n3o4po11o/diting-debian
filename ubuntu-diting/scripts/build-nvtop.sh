#!/bin/bash
# Build nvtop, the GPU monitor, and the tools that put load on the NPU and
# on the GPU and read their counters, as local Debian packages. nvtop: the
# distribution's packaging (Debian 13: 3.2.0) on upstream 3.4.0, which
# names more Adreno GPUs and reports their current clock (devfreq) and
# temperature (the gpu-* thermal zones), and shows Qualcomm's Hexagon NPU
# (the compute DSP) through libqcnpuperf. 3.2.0 shows the Adreno of this
# phone as "Unknown Adreno ffff07030001" and none of the rest.
#
# libqcnpuperf (Qualcomm's NPU metrics library, BSD-3-Clause-Clear; Debian
# has no package of it) is built and installed in the chroot first, as a
# package of its own: nvtop needs its library, headers and pkg-config file.
# It links the FastRPC client library (libcdsprpc) and compiles against the
# FastRPC headers, both of fastrpc-diting (make packages), which ships the
# library only: the headers come from the fastrpc source tree at its pinned
# commit, and the package is installed into the chroot with the link name
# (libcdsprpc.so) added, as its pkg-config file makes nvtop link -lcdsprpc
# too. At run time the library opens the NPU's sysmonquery service on
# the DSP (libsysmonquery_skel.so of firmware-xiaomi-diting) over
# /dev/fastrpc-cdsp.
#
# diting-npu-tools (packages/diting-npu-tools) is built after libqcnpuperf
# is in the chroot, since its diting-npu-metrics links that library and its
# diting-npu-bench links libcdsprpc: both against what the chroot has then.
# diting-gpu-tools (packages/diting-gpu-tools) is built there too: its
# diting-gpu-bench is an OpenGL ES program on EGL's surfaceless platform,
# compiled against the archive's libegl-dev and libgles-dev.
#
# diting-vulkan-tools (packages/diting-vulkan-tools): diting-vulkan-test, on
# the archive's libvulkan-dev. Its shaders are GLSL in the package, compiled
# to SPIR-V by glslang (glslang-tools, a tool of the host's architecture) as
# the package is built - the bench's loop four times, for its four counts of
# turns - and made a C header by the package's spv2h.py.
#
# In the build chroot (lib-buildd.sh): on an arm64 host natively, elsewhere
# cross-built; no rootfs is needed either way, so it comes before any rootfs
# is. Needs sudo.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/lib-buildd.sh"
need git

need_ref nvtop "$NVTOP_URL" "$NVTOP_COMMIT"
need_ref libqcnpuperf "$QCNPU_PERF_URL" "$QCNPU_PERF_COMMIT"
need_ref fastrpc "$FASTRPC_URL" "$FASTRPC_COMMIT"
# (|| true: with pipefail an ls that finds nothing ends the script, at set -e, without a word)
fastrpc_deb="$(ls "$OUT"/debs/fastrpc-diting_*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
[ -n "$fastrpc_deb" ] || die "no fastrpc-diting package in $OUT/debs (make packages builds it before this)"

buildd_setup cross
buildd_src

# Built before from the same inputs, the packages still there: not built
# again (the fingerprint cache, lib.sh). One input follows the archive: the
# packaging nvtop takes from it, so its version is part of the fingerprint -
# which is why this check comes after the chroot, whose package lists say it.
deb="$(LC_ALL=C inch apt-cache policy "nvtop:$TARGET" | sed -n 's/^  Candidate: //p')"
[ -n "$deb" ] || die "the archive has no nvtop for $TARGET in $CH"
# -0diting2: with the NPU part (the first build had none)
nvtop_version="$NVTOP_VERSION-0diting2"
NPU_TOOLS_VERSION="0.1-2"
GPU_TOOLS_VERSION="0.1-2"
VULKAN_TOOLS_VERSION="0.1-1"
files=("debs/nvtop_${nvtop_version}_arm64.deb" "debs/libqcnpuperf-diting_${QCNPU_PERF_VERSION}_arm64.deb" "debs/diting-npu-tools_${NPU_TOOLS_VERSION}_arm64.deb"
	"debs/diting-gpu-tools_${GPU_TOOLS_VERSION}_arm64.deb" "debs/diting-vulkan-tools_${VULKAN_TOOLS_VERSION}_arm64.deb")
key="$(cache_key "@$UD/scripts/build-nvtop.sh" "@$UD/packages/diting-npu-tools/src" "@$UD/packages/diting-gpu-tools/src" "@$UD/packages/diting-vulkan-tools/src" "$NVTOP_COMMIT" "$QCNPU_PERF_COMMIT" "$FASTRPC_COMMIT" "$deb" "$(build_way cross)")"
if cache_ok nvtop "$key" "${files[@]}"; then
	log "nvtop: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi

# gcc, cmake and pkg-config are the host's; what nvtop's packaging builds
# with, and what the tools compile with.
# libyaml and libbsd are what fastrpc-diting runs with: the package goes
# into the chroot whole (below), and apt refuses anything in a chroot that
# has a dependency unmet. libegl-dev and libgles-dev: what diting-gpu-bench
# compiles against; libvulkan-dev: what diting-vulkan-test compiles against.
# glslang-tools is the host's, whatever the target: it compiles the shaders.
libs="libyaml-0-2 libbsd0 libegl-dev libgles-dev libvulkan-dev"
[ -z "$cross" ] || libs="libyaml-0-2:$TARGET libbsd0:$TARGET libegl-dev:$TARGET libgles-dev:$TARGET libvulkan-dev:$TARGET"
# shellcheck disable=SC2086 # the libraries are words, one package each
inch apt-get -y -q install --no-install-recommends devscripts gcc cmake pkg-config glslang-tools $libs > /dev/null
buildd_deps nvtop

log "preparing the build trees"
sudo rm -rf "$CH/build/qcnpuperf" "$CH/build/fastrpc-dev" "$CH/build/nvtop-$NVTOP_VERSION" "$CH/build/diting-npu-tools" &&
	sudo mkdir -p "$CH/build/qcnpuperf" "$CH/build/fastrpc-dev" "$CH/build/nvtop-$NVTOP_VERSION" "$CH/build/diting-npu-tools"
sudo cp "$UD"/packages/diting-npu-tools/src/*.c "$CH/build/diting-npu-tools/"
sudo mkdir -p "$CH/build/diting-gpu-tools"
sudo cp "$UD"/packages/diting-gpu-tools/src/* "$CH/build/diting-gpu-tools/"
sudo rm -rf "$CH/build/diting-vulkan-tools" && sudo mkdir -p "$CH/build/diting-vulkan-tools" && sudo cp -a "$UD"/packages/diting-vulkan-tools/src/. "$CH/build/diting-vulkan-tools/"
git -C "$DITING_TOP/references/libqcnpuperf" archive "$QCNPU_PERF_COMMIT" | sudo tar -x -C "$CH/build/qcnpuperf"
git -C "$DITING_TOP/references/fastrpc" archive "$FASTRPC_COMMIT" inc | sudo tar -x -C "$CH/build/fastrpc-dev"
git -C "$DITING_TOP/references/nvtop" archive "$NVTOP_COMMIT" | sudo tar -x -C "$CH/build/nvtop-$NVTOP_VERSION"
sudo cp "$fastrpc_deb" "$CH/build/fastrpc-diting.deb"
# The cross build takes a CMake toolchain file of its own (not lib-cross.sh:
# its content is in the fingerprint of every package). Under /etc, where the
# cleaning of /build does not reach it. cmake runs for the host.
toolchain=/etc/diting/cmake-cross.cmake
if [ -n "$cross" ]; then
	sudo mkdir -p "$CH/etc/diting"
	sudo tee "$CH$toolchain" > /dev/null <<TOOLCHAIN
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR $TARGET)
set(CMAKE_C_COMPILER $TRIPLET-gcc)
TOOLCHAIN
fi
cmake="cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib/$TRIPLET -DQCNPU_PERF_BUILD_CLI=OFF -DFASTRPC_INCLUDE_DIR=/build/fastrpc-dev/inc -DFASTRPC_LIBRARY=/usr/lib/$TRIPLET/libcdsprpc.so"
[ -z "$cross" ] || cmake="$cmake -DCMAKE_TOOLCHAIN_FILE=$toolchain"

# the compiler's and dpkg's output goes to the log, not to standard output
mkdir -p "$OUT/logs"

log "building libqcnpuperf $QCNPU_PERF_COMMIT"
# A runtime library package with shlibs; the headers, the link name and the
# pkg-config file stay in the chroot for nvtop. fastrpc-diting has no shlibs
# entry for libcdsprpc, so Depends is written here rather than found with
# dpkg-shlibdeps. fastrpc-diting itself is installed into the chroot first,
# with the link name added: nvtop links -lcdsprpc through the pkg-config
# file of libqcnpuperf.
# shellcheck disable=SC2016 # the inner shell's variables are escaped
inch sh -ec "
	dpkg -i /build/fastrpc-diting.deb &&
	ln -sf libcdsprpc.so.1.0.0 /usr/lib/$TRIPLET/libcdsprpc.so &&
	cd /build/qcnpuperf && $cmake &&
	cmake --build build &&
	DESTDIR=/build/qcnpuperf-root cmake --install build &&
	cd /build/qcnpuperf-root &&
	mkdir -p /build/pkg/DEBIAN /build/pkg/usr/lib/$TRIPLET /build/pkg/usr/share/doc/libqcnpuperf-diting &&
	cp -a usr/lib/$TRIPLET/libqcnpuperf.so.* /build/pkg/usr/lib/$TRIPLET/ &&
	cp /build/qcnpuperf/LICENSE.txt /build/pkg/usr/share/doc/libqcnpuperf-diting/copyright &&
	echo '$QCNPU_PERF_URL $QCNPU_PERF_COMMIT' > /build/pkg/usr/share/doc/libqcnpuperf-diting/SOURCE &&
	echo 'libqcnpuperf 1 libqcnpuperf-diting (>= $QCNPU_PERF_VERSION)' > /build/pkg/DEBIAN/shlibs &&
	printf 'activate-noawait ldconfig\n' > /build/pkg/DEBIAN/triggers &&
	cat > /build/pkg/DEBIAN/control <<C
Package: libqcnpuperf-diting
Version: $QCNPU_PERF_VERSION
Architecture: arm64
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: libc6, fastrpc-diting
Section: libs
Priority: optional
Homepage: $QCNPU_PERF_URL
Description: Qualcomm NPU metrics library (local build)
 libqcnpuperf at commit ${QCNPU_PERF_COMMIT:0:12}: collects metrics of the
 Hexagon NPU (the compute DSP) over FastRPC, from the sysmonquery service
 of the DSP. What nvtop's Qualcomm NPU part is built with, on the Xiaomi
 diting.
C
	mkdir -p /build/debs &&
	dpkg-deb --root-owner-group -Zxz --build /build/pkg /build/debs/libqcnpuperf-diting_${QCNPU_PERF_VERSION}_arm64.deb &&
	dpkg -i /build/debs/libqcnpuperf-diting_${QCNPU_PERF_VERSION}_arm64.deb &&
	cp -a usr/include/. /usr/include/ &&
	ln -sf libqcnpuperf.so.1 /usr/lib/$TRIPLET/libqcnpuperf.so &&
	cp -a usr/lib/$TRIPLET/pkgconfig/. /usr/lib/$TRIPLET/pkgconfig/
" > "$OUT/logs/nvtop-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/nvtop-build.log"; die "the libqcnpuperf build failed (log: $OUT/logs/nvtop-build.log)"; }

log "building nvtop $nvtop_version on the packaging of nvtop $deb, with libqcnpuperf"
# shellcheck disable=SC2016 # expanded inside the chroot
inch sh -ec '
	cd /build
	apt-get source --download-only nvtop
	mkdir packaged && tar -xf nvtop_*.debian.tar.* -C packaged
	cp -a packaged/debian nvtop-'"$NVTOP_VERSION"'/
	cd nvtop-'"$NVTOP_VERSION"'
	# patches of the packaged version that this one does not take
	if [ -s debian/patches/series ]; then
		for p in $(cat debian/patches/series); do
			patch -p1 -N --dry-run -s < debian/patches/$p >/dev/null 2>&1 || {
				echo "dropping debian/patches/$p"; sed -i "\|^$p\$|d" debian/patches/series; }
		done
	fi
	sed -i "s/^Build-Depends:/Build-Depends: libqcnpuperf-diting,/" debian/control
	DEBFULLNAME="ubuntu-diting local build" DEBEMAIL="ubuntu-diting@localhost" \
		dch -v '"$nvtop_version"' -D '"$DISTRO_SUITE"' "Upstream $NVTOP_VERSION on the packaging of 3.2.0: names more Adreno GPUs and reports their current clock and temperature; built with libqcnpuperf for the Hexagon NPU."
	'"$BP"' -d
' >> "$OUT/logs/nvtop-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/nvtop-build.log"; die "the nvtop build failed (log: $OUT/logs/nvtop-build.log)"; }
grep -q "Found qcnpuperf" "$OUT/logs/nvtop-build.log" ||
	{ tail -30 "$OUT/logs/nvtop-build.log"; die "nvtop was built without libqcnpuperf: its pkg-config file was not found (log: $OUT/logs/nvtop-build.log)"; }
# diting-npu-tools: the two programs of packages/diting-npu-tools. Depends is
# written here: fastrpc-diting has no shlibs entry (as for libqcnpuperf-diting).
log "building diting-npu-tools $NPU_TOOLS_VERSION"
# the cross compiler in the cross chroot, the native one in the arm64 chroot
cc="gcc"
strip="strip"
[ -z "$cross" ] || { cc="$TRIPLET-gcc"; strip="$TRIPLET-strip"; }
# shellcheck disable=SC2016 # the inner shell's variables are escaped
inch sh -ec "
	mkdir -p /build/tools/DEBIAN /build/tools/usr/bin /build/tools/usr/share/doc/diting-npu-tools &&
	cd /build/diting-npu-tools &&
	$cc -O2 -Wall -I/build/fastrpc-dev/inc -o /build/tools/usr/bin/diting-npu-bench npu-bench.c -lcdsprpc &&
	$cc -O2 -Wall -o /build/tools/usr/bin/diting-npu-metrics npu-metrics.c -lqcnpuperf &&
	$strip /build/tools/usr/bin/diting-npu-bench /build/tools/usr/bin/diting-npu-metrics &&
	echo '$UD/packages/diting-npu-tools' > /build/tools/usr/share/doc/diting-npu-tools/SOURCE &&
	cat > /build/tools/DEBIAN/control <<C
Package: diting-npu-tools
Architecture: arm64
Version: $NPU_TOOLS_VERSION
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: libc6, fastrpc-diting, libqcnpuperf-diting
Section: utils
Priority: optional
Description: Load and counters of the compute DSP (NPU) of the Xiaomi diting
 diting-npu-bench puts integer or vector work on the compute DSP through
 the benchmark service of its firmware, over FastRPC; diting-npu-metrics
 prints the counters nvtop shows for the NPU. For the user to run, not
 root (the programs say why).
C
	mkdir -p /build/debs &&
	dpkg-deb --root-owner-group -Zxz --build /build/tools /build/debs/diting-npu-tools_${NPU_TOOLS_VERSION}_arm64.deb
" >> "$OUT/logs/nvtop-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/nvtop-build.log"; die "the diting-npu-tools build failed (log: $OUT/logs/nvtop-build.log)"; }
# diting-gpu-tools: diting-gpu-bench (the binary) and diting-gpu-metrics (a
# script). What the binary needs at run time is found with dpkg-shlibdeps,
# from the shlibs of the chroot's arm64 packages.
log "building diting-gpu-tools $GPU_TOOLS_VERSION"
# shellcheck disable=SC2016 # the inner shell's variables are escaped
inch sh -ec "
	mkdir -p /build/gpu/DEBIAN /build/gpu/usr/bin /build/gpu/usr/share/doc/diting-gpu-tools /build/shl/debian &&
	cd /build/diting-gpu-tools &&
	$cc -O2 -Wall -o /build/gpu/usr/bin/diting-gpu-bench gpu-bench.c -lEGL -lGLESv2 &&
	$strip /build/gpu/usr/bin/diting-gpu-bench &&
	install -m 755 diting-gpu-metrics /build/gpu/usr/bin/diting-gpu-metrics &&
	echo '$UD/packages/diting-gpu-tools' > /build/gpu/usr/share/doc/diting-gpu-tools/SOURCE &&
	printf 'Source: diting-gpu-tools\\n\\nPackage: diting-gpu-tools\\nArchitecture: arm64\\n' > /build/shl/debian/control &&
	deps=\$(cd /build/shl && dpkg-shlibdeps -O /build/gpu/usr/bin/diting-gpu-bench | sed 's/^shlibs:Depends=//') &&
	[ -n \"\$deps\" ] &&
	cat > /build/gpu/DEBIAN/control <<C
Package: diting-gpu-tools
Architecture: arm64
Version: $GPU_TOOLS_VERSION
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: \$deps
Section: utils
Priority: optional
Description: Load and counters of the GPU (the Adreno) of the Xiaomi diting
 diting-gpu-bench draws offscreen frames with a fragment shader that does
 arithmetic, without a window, and reports the GPU's own time a frame;
 diting-gpu-metrics prints the GPU's busy time, clock and temperature.
C
	mkdir -p /build/debs &&
	dpkg-deb --root-owner-group -Zxz --build /build/gpu /build/debs/diting-gpu-tools_${GPU_TOOLS_VERSION}_arm64.deb
" >> "$OUT/logs/nvtop-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/nvtop-build.log"; die "the diting-gpu-tools build failed (log: $OUT/logs/nvtop-build.log)"; }
# diting-vulkan-tools: diting-vulkan-test. The shaders are compiled with
# glslang, which is glslang since 15.1 and was glslangValidator; what the
# program needs at run time is found with dpkg-shlibdeps, as above.
log "building diting-vulkan-tools $VULKAN_TOOLS_VERSION"
glsl="$(inch sh -c 'command -v glslang || command -v glslangValidator')"
[ -n "$glsl" ] || die "no glslang in $CH (the package glslang-tools)"
# One command a line, none in a && list: under set -e a command that is not
# the last of a && list does not end the shell when it fails (2026-11-29: with
# the shaders' directory missing, glslang failed five times and the build went
# on to dpkg-deb, which said only that the control file was not there).
# shellcheck disable=SC2016 # the inner shell's variables are escaped
inch sh -ec "
	rm -rf /build/vulkan
	mkdir -p /build/vulkan/DEBIAN /build/vulkan/usr/bin /build/vulkan/usr/share/doc/diting-vulkan-tools /build/shl/debian
	cd /build/diting-vulkan-tools
	mkdir -p spv
	for s in fullscreen.vert triangle.vert solid.frag texture.frag fill.comp; do $glsl -V -o spv/\$s.spv shaders/\$s; done
	for n in 10 100 1000 10000; do $glsl -V -DITER=\$n -o spv/loop\$n.frag.spv shaders/loop.frag; done
	python3 spv2h.py spv > shaders.h
	$cc -O2 -Wall -I. -o /build/vulkan/usr/bin/diting-vulkan-test vulkan-test.c -lvulkan
	$strip /build/vulkan/usr/bin/diting-vulkan-test
	echo '$UD/packages/diting-vulkan-tools' > /build/vulkan/usr/share/doc/diting-vulkan-tools/SOURCE
	printf 'Source: diting-vulkan-tools\\n\\nPackage: diting-vulkan-tools\\nArchitecture: arm64\\n' > /build/shl/debian/control
	deps=\$(cd /build/shl && dpkg-shlibdeps -O /build/vulkan/usr/bin/diting-vulkan-test | sed 's/^shlibs:Depends=//')
	[ -n \"\$deps\" ]
	cat > /build/vulkan/DEBIAN/control <<C
Package: diting-vulkan-tools
Architecture: arm64
Version: $VULKAN_TOOLS_VERSION
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Depends: \$deps
Section: utils
Priority: optional
Description: Does Vulkan work on the GPU (the Adreno) of the Xiaomi diting, and how fast
 diting-vulkan-test runs checks on the GPU's Vulkan driver without a window
 (memory, image copies, clearing, drawing, texturing, compute, timestamps,
 dma-buf), shows what the driver can do, and puts the load of
 diting-gpu-bench on the GPU, for a comparison of the two.
C
	mkdir -p /build/debs
	dpkg-deb --root-owner-group -Zxz --build /build/vulkan /build/debs/diting-vulkan-tools_${VULKAN_TOOLS_VERSION}_arm64.deb
" >> "$OUT/logs/nvtop-build.log" 2>&1 ||
	{ tail -30 "$OUT/logs/nvtop-build.log"; die "the diting-vulkan-tools build failed (log: $OUT/logs/nvtop-build.log)"; }
mkdir -p "$OUT/debs"
rm -f "$OUT"/debs/nvtop_*diting*.deb "$OUT"/debs/libqcnpuperf-diting_*.deb "$OUT"/debs/diting-npu-tools_*.deb "$OUT"/debs/diting-gpu-tools_*.deb
rm -f "$OUT"/debs/diting-vulkan-tools_*.deb
cp "$CH"/build/nvtop_*diting2_arm64.deb "$CH"/build/debs/libqcnpuperf-diting_*_arm64.deb "$CH"/build/debs/diting-npu-tools_*_arm64.deb \
	"$CH"/build/debs/diting-gpu-tools_*_arm64.deb "$CH"/build/debs/diting-vulkan-tools_*_arm64.deb "$OUT/debs/"
log "wrote $OUT/debs/nvtop_${nvtop_version}_arm64.deb, libqcnpuperf-diting_${QCNPU_PERF_VERSION}_arm64.deb, diting-npu-tools_${NPU_TOOLS_VERSION}_arm64.deb, diting-gpu-tools_${GPU_TOOLS_VERSION}_arm64.deb and diting-vulkan-tools_${VULKAN_TOOLS_VERSION}_arm64.deb ($((SECONDS / 60))m $((SECONDS % 60))s)"
cache_put nvtop "$key" "${files[@]}"
