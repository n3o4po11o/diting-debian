# Debugging

No UART is known on this phone (vendor cmdline has `msm_geni_serial.con_enabled=0`;
no documented test points). Debug channels, in order of usefulness:

1. **USB gadget** (`diting.debug=usb|hold`): NCM network 172.16.42.1 ↔ host
   172.16.42.2, ACM serial `/dev/ttyACM0` with a root shell. Requires dwc3 +
   eUSB2 PHY + PTN3222 to work.
2. **pstore/ramoops** at the vendor location and layout: `console-ramoops-0` (kernel
   console) and `pmsg-ramoops-0` (dmesg snapshots from the initramfs). Readable from
   Android after a warm reset (`/sys/fs/pstore`), see SAFE_TESTING.md.
3. **Screen** via simpledrm on the ABL splash buffer (`console=tty0`). The panel is a
   DSC command-mode panel; without a panel driver the image may freeze at the last
   splash frame. A black or frozen screen is *not* evidence of a hang.
4. Once the system runs: persistent journal (`/var/log/journal`) and `systemd-pstore`.

Useful kernel args for experiments (add via `--cmdline`/`ROOT_SPEC`):
`ignore_loglevel`, `initcall_debug`, `printk.devkmsg=on`, `panic=0` (keep a panic on
screen), `rd.debug`-style output: `debug`.

## Watching the GPU and the video core

Qualcomm ships no tool for this on Linux, and there is no single
equivalent of `nvidia-smi`. What there is, read on the phone
(2026-11-28, kernel 7.2.10, Mesa 26.0.8, `glmark2-es2-wayland` as the
load):

- **`nvtop`** (3.2.0 from the archive) works. It shows the GPU load
  graph, the clock, and per process the GPU share and memory:
  `glmark2` at 45 per cent in its list against 50 per cent from the
  kernel's counters a moment later, the clock at 220 MHz and the GPU
  suspended when idle and at 900 MHz under load. It names the GPU
  "Unknown Adreno ffff07030001" (its name table has no `0x07030001`),
  prints the system RAM under MEM, and shows no temperature, power or
  fan - nvtop says it does not report those for MSM GPUs yet. Its MSM
  notice asks for Enter at every start.
  The same on Debian 13 (nvtop 3.2.0-1, 2026-11-29): it starts with the
  notice "This version of Nvtop does not yet support reporting all data
  for MSM GPUs, such as power, fan and temperature information", Enter
  goes on to the Adreno at its clock and the GPU memory per process
  (Chromium 425 MiB, plasmashell 245 MiB then); Tab and Enter on "Don't
  Show Again" keeps it from asking. The owner had installed that 3.2.0 by
  hand.
- **nvtop 3.4.0**, the local build for Debian 13 since 2026-11-29: upstream
  3.4.0 on the archive's packaging (`scripts/build-nvtop.sh`, with
  `make packages`; `nvtop_3.4.0-0diting2_arm64.deb`), built with
  **libqcnpuperf**, Qualcomm's NPU metrics library (tag v1.0.1, built
  there too as `libqcnpuperf-diting 1.0.1-0diting1`: no package of it in
  Debian; it links fastrpc-diting's libcdsprpc and, at run time, opens the
  DSP's sysmonquery service, `libsysmonquery_skel.so` of
  firmware-xiaomi-diting, over `/dev/fastrpc-cdsp`, which the device
  package lets the logged-in user open). What it shows on the phone, idle:
  - GPU, "Device 1 [FD730]" (Adreno 730; 3.2.0 said "Unknown Adreno
    ffff07030001"): the current clock from
    `/sys/class/devfreq/3d00000.gpu/cur_freq` (220 MHz) and the temperature,
    the hottest of the `gpu-*` thermal zones (33 °C), both new in 3.4.0.
    Still not reported for MSM GPUs: power, fan, the memory clock.
  - NPU, "Device 0 [Qualcomm Hexagon v69 NPU]": its clock (576 MHz) and
    three plots, NPU0 %, NPU0 mem% and NPU0 HMX % (the matrix extension's
    use). No temperature: nvtop takes it from thermal zones named `nsp*`,
    and this kernel names the compute DSP's `cdsp*-thermal`. No power.
  Both boxes come up stacked; a short window shows the second one only in
  part: F2 picks what is shown, and + and - change the height of the plots.
  **The NPU reading is live** (2026-11-29, with a load put on the DSP, next
  item). What the NPU's monitoring service returns for this DSP is two
  metrics, the cores' utilization and the clock: the plot NPU0 % follows the
  work, 0% idle, 100% under integer work, 38% under an HVX convolution, and
  the clock goes from 576 MHz idle to 1497 MHz under the integer work (the
  convolution ran at 576). What it does not return: HVX and HMX
  utilization, so those two plots stay at 0 whatever runs (the library
  reads 0.0 for both while a convolution with four HVX units is running),
  and the NPU's memory: nvtop shows the system RAM there (NPU0 mem% is
  /proc/meminfo, 40% on this phone). `nvtop -s` prints the same numbers as
  JSON (gpu_util, gpu_clock for each device), for scripts.
- **Putting load on the NPU: diting-npu-tools** (`packages/diting-npu-tools`,
  built by `make packages` with nvtop, since 2026-11-29; the owner asked for
  the source and the way it is built to be in packages). Debian has nothing
  that runs on the compute DSP, so the load is Qualcomm's own benchmark
  service in the DSP's firmware (libbenchmark_skel.so, in
  firmware-xiaomi-diting), called over FastRPC: its dhrystone (integer work
  on the cores) and its convolutions (HVX). The interface is not published;
  it was read from the DSP binary, which carries its debug information: the
  method numbers and arguments are in the comment at the top of the program.
  Two things found the hard way: the URI of a service of that DSP has to
  name the domain (`&_dom=cdsp`): without it every open fails with EFAULT
  (14); and the service's method 0 is not to be called (78, ENOTCONN).
  - Each program's `-h` prints its arguments and the commands to test with,
    the load with the counters beside it (since 0.1-2; the owner asked).
  - `/usr/bin/diting-npu-bench [seconds] [kernel] [a] [b] [c]` calls until
    the time is up, saying each call before it and what the DSP answered
    after (the time, the cycles): `diting-npu-bench 20 dhrystone 20000000 1`
    is 20 s of integer work (about 5 s a call), `diting-npu-bench 20
    convdw_hmx_hvx 0 4 30000` 20 s of an HVX convolution with four HVX units.
  - `/usr/bin/diting-npu-metrics [samples] [seconds]` prints the counters
    nvtop shows, one line a sample.
  - They are built in the cross chroot (lib-buildd.sh) by
    `scripts/build-nvtop.sh`, after libqcnpuperf is installed there: with the
    cross gcc against fastrpc-diting's libcdsprpc and the headers of the
    fastrpc source tree (as nvtop's library), and against libqcnpuperf. The
    package depends on both.
  - **As the user only, never with sudo** (the programs refuse root): as
    root the FastRPC library takes its buffers from /dev/dma_heap/system,
    the DSP reads them stale, and the call never returns. Worse, the DSP's
    process is stuck with it: every other client of the NPU hangs too, nvtop
    stops refreshing (its refresh thread sits in fastrpc_internal_invoke),
    and SIGKILL on such a process takes a while. Seen once, 2026-11-29; the
    kernel logs nothing. The way out is to restart the compute DSP, which
    nothing else on this phone uses: `echo stop`, then `echo start`, into
    `/sys/class/remoteproc/*/state` of the one named cdsp: the driver
    completes the pending calls with EPIPE when the channel goes away. The
    device node comes back with its access for the logged-in user.
- **Putting load on the GPU: diting-gpu-tools** (`packages/diting-gpu-tools`,
  built by `make packages` with nvtop and the NPU tools, since 2026-11-29).
  - Each program's `-h` prints its arguments and the commands to test with
    (the same as the NPU tools').
  - `/usr/bin/diting-gpu-bench [seconds] [width] [height] [iterations]`
    draws offscreen frames on the Adreno without a window (EGL's surfaceless
    platform, an OpenGL ES 3 context) with a fragment shader that turns a
    chaotic map `iterations` times for every pixel, and reports each second
    the frames, the rate, the GPU's own time a frame (GL_EXT_disjoint_timer_query)
    and a checksum of the frame (sixteen small blocks of it, read back and
    hashed). Defaults: 10 s, 1280 x 720, 1000 turns: about 21 ms a frame on
    the GPU, 44 frames/s, the GPU busy 90%. With 0 seconds it draws one
    frame. The shader is compiled at the start with the count in its source:
    **with the count a uniform, Mesa's shader compiler folded the loop away**
    - every count gave 0.01 ms a frame and the same picture (2026-11-29) -
    and a loop whose state decays to nothing is not safe either; as a
    constant in the source the time is in proportion to the work (320 x 180:
    10 turns 0.01 ms, 100 0.16, 1000 1.39, 10000 15.1).
  - `/usr/bin/diting-gpu-metrics [samples] [seconds]` prints the GPU's busy
    time (the kernel's accounting per GPU client, each client once, between
    two samples), its clock (devfreq) and its temperature, as nvtop has
    them. As the user, whose programs are the GPU's clients.
  - Seen with both: idle 0%, 220 MHz, 33 °C; under the default load 87%,
    900 MHz, and the GPU warms from 33 to 59 °C in a few seconds while the
    rate falls from 44 to 26 frames/s (the hot GPU throttles); after it, 0%
    and 220 MHz again within seconds, the temperature slower.
  - The package depends on libegl1 and libgles2 (found with dpkg-shlibdeps);
    built against the archive's libegl-dev and libgles-dev in the same
    chroot as nvtop. Unlike the NPU tools these may run as root: no FastRPC.
  **Run it as the user, not with sudo: as root the NPU is missing** (the
  owner, 2026-11-29, `sudo nvtop`: the GPU alone). The cause, shown by a
  controlled run: libcdsprpc takes its shared buffers from
  `/dev/dma_heap/system` when the process can open it, and the compute DSP
  then does not load the library's DSP-side service; the same buffers
  without cache maintenance that `70-diting-cdsp.rules` of the device
  package keeps from the logged-in user ("bad elf magic" there). Root can
  open the node (0600 root), the user cannot. With the node at 000 and
  root without CAP_DAC_OVERRIDE the NPU came up as root; with it, not.
  Nothing of it is in the kernel log. So root gets the GPU alone, and
  dropping the capability is no way round for root: without it root reads
  no process of another user. The fix would be in the kernel (cache
  maintenance for dma-heap buffers in fastrpc), not here.
  The NPU utilization under load has not been seen (nothing was run on the
  NPU): only that the library reaches the DSP. The notice comes at every
  start ("such as power and fan information" now). The first build of the
  day (3.4.0-0diting1) had no NPU part: the library was not there yet.
- **Vulkan: Turnip, the Adreno's Vulkan driver** (`mesa-vulkan-drivers`,
  25.0.7-2+deb13u1 of the archive, unpatched; in the images since
  2026-11-29). `vulkaninfo --summary` lists "Turnip Adreno (TM) 730",
  Vulkan 1.4.305, and llvmpipe, the software rasterizer that comes in the
  same package (GPU0 is the Adreno). With a window, on the session: the
  owner ran `vkcube` (a rotating cube; `--c 120` closes after 120 frames,
  `--gpu_number 1` is llvmpipe) and `vkmark` (`apt-get install vkmark`,
  2025.01-1: scene after scene for ten seconds each, a frame rate for each
  and a score), both without a problem (2026-11-29). Without a window, a
  small program that clears an image and copies it back into memory, pixel
  by pixel, ran on the phone as the user: both of its checks 65536 pixels
  right, 0.11 ms a frame against 2.77 on llvmpipe; nothing in the kernel
  log. The proper tool for the rest is below.
  **"Found no drivers!" from vulkaninfo means the driver package is not
  installed**: the first images had `vulkan-tools` and not
  `mesa-vulkan-drivers` (Debian's vulkan-tools brings no driver, and
  recommends are not installed; the owner, 2026-11-29).
  `apt-get install mesa-vulkan-drivers` is the whole cure on such an
  image. The device node is the render node, `/dev/dri/renderD128`: the
  account is in the `render` group, as for OpenGL.
- **Testing Vulkan: `diting-vulkan-test`** (`packages/diting-vulkan-tools`,
  built by `make packages` with nvtop and the other tools, since 2026-11-29;
  the owner asked for a program to test Vulkan). No window; as the user or as
  root, unlike the NPU tools (no FastRPC in it). Its `-h` names the commands.
  - `diting-vulkan-test [check name...]`: eight checks on GPU0, PASS or FAIL
    each, the program ending with 0 when all passed:
    `memory` (32 MiB the CPU wrote, copied by the GPU A -> B -> C, read
    back; the copy's rate), `image-copy` (a buffer into a tiled image and
    back), `clear`, `draw` (a red triangle over half of a blue 256 x 256
    frame: 32640 red pixels as the top-left rule gives, centre and corners
    looked at), `texture` (a frame from a texture through a nearest sampler),
    `compute` (a compute shader writing a storage buffer it is bound to),
    `timestamps` (the GPU's clock around a draw) and `dmabuf` (device memory
    handed out as a dma-buf; skipped by a driver without the extension).
    Each check runs in a child of its own, which opens the device itself: one
    that crashes the process is FAIL, with the signal, and the others still
    run. A GPU that does not come back in 30 s is reported, not waited for.
  - `diting-vulkan-test info`: queues, memory heaps and types, limits, what
    each common format can be used for, the extensions that matter on a
    phone, and whether an image can be a dma-buf.
  - `diting-vulkan-test bench [seconds] [width] [height] [iterations]`: the
    load of diting-gpu-bench (same map, same defaults), for a comparison of
    Vulkan and OpenGL ES on one GPU; the GPU's time a frame from timestamp
    queries. `iterations` is 10, 100, 1000 or 10000: fixed when the shaders
    are compiled, as in diting-gpu-bench.
  - `--gpu 1`: llvmpipe, the software device of the same package.
  - `VULKAN_TEST_TRACE=1`: every Vulkan call named on stderr as it is made;
    the last one named is where a run that stops early stopped.
  - Seen on the phone (Turnip 25.0.7): 8 of 8 passed. The copy of buffers
    1.8-3.3 GB/s; a triangle 6-18 us on the GPU; timestamps of 48 bits, 52.1 ns
    a tick; one queue (graphics, compute, transfer); one heap of 7.59 GiB,
    three types, all device-local and host-visible, two of them host-cached;
    NV12 and I420 sampled, P010 nothing; 149 extensions, dma-buf of an
    R8G8B8A8 image exportable and importable with dedicated memory only.
    The bench, 1280 x 720 and 1000 turns: 21.08 ms a frame on the GPU, 46
    frames/s, where diting-gpu-bench has 21 ms and 35-44 frames/s.
  - On llvmpipe 7 of 8 pass: its compute shader kills the process with an
    illegal instruction (LLVM 19.1.7's code for this CPU), reported as FAIL
    with the signal. The graphics of llvmpipe work.
  - Two things learned writing it, both cost a crash first: the command
    buffer is allocated from the command pool, so the pool comes first (a
    null pool is a segmentation fault in the driver); and a storage buffer
    the shader names is nothing until a descriptor set binds it - with an
    empty pipeline layout the dispatch ran and wrote nothing. A check that
    inherits an opened device into a child process and exits leaves the
    GPU's memory taken (`MSM_INFO_SET_IOVA failed! -28` for the ones after
    it): the child opens the device itself.
- **A video that loses frames, or whose sound runs ahead of the picture**
  (2026-11-29; what it found is the entry of that date in
  KNOWN_ISSUES.md). In this order, each step without a window where it
  can be:
  - The decoder: `/usr/bin/ffmpeg -hwaccel vaapi -hwaccel_device
    /dev/dri/renderD128 -hwaccel_output_format vaapi -t 20 -i FILE -an
    -f null -`, and the same without the three `-hwaccel` options, reading
    the `bench:` lines. Debian's ffmpeg: our /usr/local/bin/ffmpeg has no
    VA-API and says "Device creation failed: -12", which means nothing.
    20 s of a 4K VP9 film: 3.1 s and 1.2 s of CPU on the decoder, 36.6 s of
    CPU in software.
  - The driver's view: `IRIS_VAAPI_DEBUG=1` before the player prints a
    line an event (VP9 frame, submit, CAPTURE, decoded token).
    `persistent GEM export (copy if later decoded)` marks a surface
    exported before it was decoded; `surface copy mode=gpu` or `cpu` with
    a time in microseconds is printed only for those. mpv's probe surfaces
    (128 x 128) are such; decoded frames are not: 371 of a film, none
    copied. Read the source of a driver with this beside it: a first
    reading of that copy was wrong.
  - mpv's own numbers: `--term-status-msg=$'\n${time-pos} av=${avsync}
    drop=${frame-drop-count} late=${vo-delayed-frame-count}'` into a file
    gives a line a frame. Or its control socket: `mpv
    --input-ipc-server=/tmp/mpv-ipc ...`, then JSON lines each ended with
    a newline (`{"command":["get_property","time-pos"],"request_id":1}`),
    asking for `mpv-version` until it answers. With `vo=gpu` there is no
    `video-pts`, `mistimed-frame-count` or `vsync-jitter` here: a script
    that waits for one of them prints nothing. Scripts:
    `output/av-20261129/mpgav.py` (the counters once a second),
    `mpvprobe.py`, `mpv-compare.sh` (three ways to the screen, with the
    GPU's load beside each).
  - From ssh, the session's environment first (the line at the top of
    these notes). Without it mpv fell back to `vo=sdl` and software
    decoding, which measured nothing.
  - mpv's ways to the screen: `--gpu-api=opengl`; the default, which is
    Vulkan here (`Initializing GPU context 'waylandvk'`); and
    `--vo=dmabuf-wayland`. `diting-gpu-metrics 16 1` beside each.
  - Chromium, a copy of one's own so that its numbers can be read:
    `chromium --user-data-dir=/tmp/cr-av --no-first-run --disable-extensions
    --autoplay-policy=no-user-gesture-required --remote-debugging-port=9334
    --window-size=1000,700 "file://FILE#t=90"` (a window on the owner's
    screen), then `requestVideoFrameCallback` through the DevTools
    protocol: each frame's mediaTime against `video.currentTime` when it
    is shown, the intervals between frames, `droppedVideoFrames`.
    `output/av-20261129/crav.py PORT`. The client has to mask what it
    sends and drop the handshake's answer before the first frame. A
    headless Chromium loads SwiftShader here and measures nothing, and
    chrome://gpu does not render in a headless tab.
  - The size of a desync, by the owner's eye: mpv `--audio-delay=+0.040`,
    `+0.080`, `+0.120`, on a part that is easy to judge.
  - PipeWire out of the way: `mpv --ao=alsa --audio-device=alsa/hw:0,0`.
    **That bypasses the system's volume: pass `--volume=20` or so**
    (the owner: "音量太大").
  - The file or the phone: a clip with a white flash and a beep on the
    same instant every second -
    `ffmpeg -f lavfi -i "color=c=black:s=1280x720:r=30:d=15" -f lavfi -i
    "aevalsrc=exprs='0.45*sin(2*PI*880*t)*lt(mod(t\,1)\,0.06)':s=48000:d=15"
    -vf "drawbox=x=0:y=0:w=iw:h=ih:color=white:t=fill:enable='lt(mod(t,1),0.034)'"
    -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest out.mp4`. The beep
    with the flash: the phone is in sync and the other file is not.
  - The refresh rate: `kscreen-doctor -o` lists the modes of DSI-1 (60,
    120 and 90 Hz here), `kscreen-doctor output.DSI-1.mode.1` takes the
    first of them. Put it back after.
  - A package that installs a file under /etc makes dpkg ask what to do
    when a file of another origin is in its place: a hand-made
    /etc/mpv/mpv.conf made `dpkg -i` stop at that question over ssh (no
    answer to be had) and leave the device package unpacked, not
    configured. Remove such a file first, or install with
    `--force-confnew`.
- **`btop`** (1.4.6) shows no GPU on this kernel. It does not recognise
  the upstream driver's interfaces; probably it reads Qualcomm's
  downstream kgsl one, `/sys/class/kgsl`, which is absent here.
- **By hand**: `/proc/<pid>/fdinfo/<fd>` of any process holding the
  render node - `drm-cycles-gpu` (GPU cycles spent for that client; its
  growth over time against `drm-maxfreq-gpu` is the client's share),
  `drm-engine-gpu` (nanoseconds), `drm-total-memory` and its kind; the
  clock and power state under `/sys/class/devfreq/3d00000.gpu/`
  (`cur_freq`, `device/power/runtime_status`; the `load` file stays
  empty); the driver's own view under `/sys/kernel/debug/dri/128/`
  (`gpu`, `clients`, `client-*/proc_info`; root).
- **The video core** has nothing of the kind. Its load is the growth of
  the `video-codec` line in `/proc/interrupts` (about 60 a second for
  1080p30 decoded in hardware, zero for software decoding; the line
  appears with the first session), whether the decoder device is held
  open, and whether the core is awake
  (`/sys/bus/platform/devices/aa00000.video-codec/power/runtime_status`).
