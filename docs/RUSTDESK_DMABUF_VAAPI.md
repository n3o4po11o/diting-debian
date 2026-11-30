# RustDesk 1.5.3 PipeWire DMA-BUF Zero-Copy + VA-API VPP

## 1. 背景与问题

在 Redmi K50 Ultra (`diting`, Debian 13 + KDE Plasma 6.3.6 Wayland) 上，官方 `rustdesk-1.5.3-aarch64.deb` 存在以下瓶颈：

1. `libs/scrap/src/wayland/pipewire.rs` 强制 `always-copy=true`，并在管道中使用 `pipewiresrc ! videoconvert ! appsink`（仅协商系统内存 `BGRx`/`RGBx`）。
2. `kwin_wayland` 因此被迫把每帧 GPU 合成画面读回 CPU 内存（`glReadPixels` / 线性拷出），导致远程桌面期间 `kwin_wayland` CPU 长期高于 90%，帧率低且卡顿。
3. `hwcodec` 的 `FFmpegRamEncoder` 虽然支持 `h264_vaapi`，但只接受 CPU YUV 帧再 `av_hwframe_transfer_data` 上传，无法直接消费 PipeWire DMA-BUF。
4. 手机横屏/缩放时 KWin portal 报告的逻辑尺寸可能是奇数（如 `1808x813`），`hwcodec` 因 `height % 2 == 1` 直接拒绝创建 `h264_vaapi` 并清除硬件编码配置，回退到软件 VP9。

## 2. 零拷贝方案架构

利用 `qcom-va-driver`（`0diting9`）已补齐的 `VAEntrypointVideoProc`（Vulkan VPP `BGRA`/`BGRx` → `NV12`）和 `DRM_PRIME_2` 零拷贝导入能力，打通端到端 GPU 零拷贝链路：

```
kwin_wayland (DMA-BUF BGRA/BGRx, linear)
  └─▶ libpipewire-0.3 (pw_dmabuf.c: pw_thread_loop + pw_stream, 协商 SPA_DATA_DmaBuf)
        └─▶ pw_dmabuf_acquire()
              ├─ 帧龄补齐 (>= 16.5ms) + poll(POLLIN|POLLOUT) 等待 GPU dma_fence
              └─ 返回 Frame::Texture(DmaBufFrame*) (含 fd / stride / offset / fourcc)
                    └─▶ HwRamEncoder::encode_dmabuf()
                          └─▶ FFmpegRamEncoder::encode_dmabuf()
                                ├─ vaCreateSurfaces(VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2)
                                ├─ VAEntrypointVideoProc (Vulkan VPP: BGRA/BGRx -> NV12, 含 2712x1220 -> 1808x812 缩放)
                                └─ avcodec_send_frame(hw_frame_) -> h264_vaapi / hevc_vaapi (V4L2 M2M Venus 硬编)
```

### 关键细节

- **直连 `libpipewire-0.3`（`pw_dmabuf.c`）替代 GStreamer `pipewiresrc`**：绕过 `gstpipewiresrc` 的状态机重连报错和缓冲池死锁，直接通过 `pw_stream` 协商 `DRM_FORMAT_MOD_LINEAR` 的 `SPA_DATA_DmaBuf`（并保留 `SPA_DATA_MemFd` 回退），在 `libs/scrap/build.rs` 中通过 `pkg-config` + `cargo:rerun-if-changed=src/wayland/pw_dmabuf.c` 编译。
- **GPU `dma_fence` 与 VSync flush 同步**：`kwin_wayland`（`freedreno`）在 `60Hz` 下部分帧的 GL 命令会在下一个合成周期（`16.67ms`）才从用户态 flush 到内核。`pw_dmabuf_acquire()` 在 `on_process` 帧龄 `< 16.5ms` 时补齐等待并执行 `poll(POLLIN | POLLOUT, 50)`，避免读取未提交的旧缓冲（消除画面回退），同时保持 `< 16.67ms` 不触发丢帧（实测稳定 **55–60 fps**）。
- **帧率上限与生命周期转发**：`src/server/video_qos.rs` 将 `FPS` 提升至 `120`、`INIT_FPS` 提升至 `60`；`scrap::common::linux::Capturer` 与 `src/server/wayland.rs` 的 `CapturerPtr` 均转发 `set_output_texture` 和 `release_frame`（编码完成后再将 `pw_buffer` 归还 PipeWire）。
- **奇数分辨率兼容**：`HwRamEncoder::new` 将编码器目标宽高向下取偶（`width & !1`、`height & !1`），VPP 硬件缩放自动处理 `src_rect (2712x1220)` → `dst_rect (1808x812)`。
- **非零拷贝回退**：当不使用 VA-API 编码器（如 VP9/AV1 或截图）时，通过 `pw_dmabuf_copy_cpu()`（支持 `MemFd` 与 `DMA_BUF_IOCTL_SYNC` + `mmap`）按行步长拷贝。
- **H.265 (`hevc_vaapi`) 支持**：`qcom-va-driver` 已支持 `VAProfileHEVCMain : VAEntrypointEncSlice`，取消 `hwcodec/src/ffmpeg_ram/encode.rs` 中 `hevc_vaapi` 的注释即可与 `h264_vaapi` 共用同一条 DMA-BUF + Vulkan VPP 零拷贝硬编链路。

### 实测性能（`2712x1220`, `hevc_vaapi`, 60Hz 显示）

- Vulkan VPP（`BGRA` → `NV12`）：~5–7 ms/帧
- Venus 硬件编码（`hevc_vaapi`）：~3.5–4.5 ms/帧
- 端到端帧率：稳定 **55–60 fps**（60Hz 屏幕上限）
- 手机端 CPU 占用：`kwin_wayland` **~7.5%**、`rustdesk` **~3.4%**

## 3. 文件与补丁清单

位于 `ubuntu-diting/packages/rustdesk-dmabuf/`：

- [Dockerfile](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/rustdesk-dmabuf/Dockerfile)：基于 `debian:trixie` 的 `arm64` 构建镜像（`rustdesk-builder:trixie`），包含 FFmpeg / GStreamer / PipeWire / libva / libdrm / Rust 工具链、`flutter_rust_bridge_codegen 1.80.1` 以及 `/opt/vcpkg/installed/arm64-linux` 符号链接和 `libyuv.pc`。
- [build.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/rustdesk-dmabuf/build.sh)：自动构建镜像、拉取 `rustdesk 1.5.3` 与 `hwcodec ec38eba`、应用补丁并编译 `liblibrustdesk.so`。
- [patches/hwcodec-dmabuf-vaapi.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/rustdesk-dmabuf/patches/hwcodec-dmabuf-vaapi.patch)：
  - `build.rs`：Linux 下链接 `libva`。
  - `cpp/ffmpeg_ram/ffmpeg_ram_ffi.h`、`ffmpeg_ram_encode.cpp`：新增 `ffmpeg_ram_encode_dmabuf`，使用 `VAEntrypointVideoProc` 将 `DRM_PRIME_2` RGB32 表面零拷贝转码到编码器 `hw_frame_`（NV12）。
  - `src/ffmpeg_ram/encode.rs`：暴露 `Encoder::encode_dmabuf`。
- [patches/rustdesk-dmabuf-vaapi.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/rustdesk-dmabuf/patches/rustdesk-dmabuf-vaapi.patch)：
  - `Cargo.toml`、`libs/scrap/Cargo.toml`、`libs/scrap/build.rs`：将 `hwcodec` patch 到本地路径 `/hwcodec`，并用 `cc` + `pkg-config` 编译 `pw_dmabuf.c`。
  - `libs/scrap/src/common/{mod,codec,linux,wayland,hwcodec}.rs` 与 `src/server/{wayland,video_service,video_qos}.rs`：打通 `DmaBufFrame`、`set_output_texture`、`release_frame` 与 `input_texture`（对 `vaapi` 编码器开启），并将 `FPS`/`INIT_FPS` 提升至 `120`/`60`。
  - `libs/scrap/src/wayland/{pw_dmabuf.c,pipewire.rs}`：直连 `libpipewire-0.3` 协商 `SPA_DATA_DmaBuf`，含 `16.5ms` 帧龄同步、`poll(POLLIN|POLLOUT)` 与 CPU 回退拷贝。

## 4. 构建步骤

由于官方 `rustdesk-1.5.3-aarch64.deb` 将 Flutter UI（`/usr/share/rustdesk/rustdesk` + `libapp.so`）与 Rust 核心（`/usr/share/rustdesk/lib/librustdesk.so`）分离，只需重编 `liblibrustdesk.so`，**无需 Flutter SDK**。

在 `arm64` 主机（或配好 QEMU binfmt 的构建机）执行：

```bash
cd ubuntu-diting/packages/rustdesk-dmabuf
./build.sh
```

注：`flutter_rust_bridge_codegen` 在仅生成 `src/bridge_generated.rs` 后因缺少 Dart `pubspec.lock` 会返回非零退出码，脚本中用 `|| true` 放行并检查 `src/bridge_generated.rs` 是否已生成。

## 5. 整合进 rootfs 打包流程

已通过 [build-rustdesk.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/scripts/build-rustdesk.sh)、[Makefile](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/Makefile)（`make rustdesk`）与 [build-rootfs.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/scripts/build-rootfs.sh) 接入构建流水线：

1. `make rustdesk` 拉取 `rustdesk-1.5.3-aarch64.deb` 并通过 `packages/rustdesk-dmabuf/build.sh`（`lld` 链接器）编译 `liblibrustdesk.so`，产出到 `output/rustdesk/`（带 `lib.sh` 指纹缓存）。
2. `build-rootfs.sh` 若检测到 `output/rustdesk/rustdesk-1.5.3-aarch64.deb` 与 `output/rustdesk/liblibrustdesk.so`，自动 `apt-get install` 安装官方 deb（解析运行时依赖）并用 `install -m 755` 替换 `/usr/share/rustdesk/lib/librustdesk.so`；未执行 `make rustdesk` 时则打印提示并跳过，不影响无 Docker 环境的常规 rootfs 构建。

（若后续打包为独立覆盖包或 hook，注意保持与官方 deb 相同的 `1.5.3` 版本，并在 `dpkg` 升级时用 `dpkg-divert` 或在 rootfs 收尾阶段覆盖。）
