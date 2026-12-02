# `wkai343/liuqin-linux-kit` 全量提交对比与待核实清单

> 审计日期：2026-12-02
> 对照基线：
> - 上游参考：`liuqin-linux-kit` 中 `wkai343` 的全部 **60 个 commit**（`c9ea5a2` 至 `4142bd5`，2026-10-10 至 2026-12-01）
> - 本地仓库：`diting-ubuntu`，`kernel-7.3.6-clean` 分支（HEAD `9e1e153`）

---

## 一、总体结论

1. **内核与相机/基础多媒体已高度对齐**：`diting-ubuntu` 已同步 `liuqin-linux-kit` 中绝大部分内核补丁（`0001`–`0116`，含 Linux 7.3.6、Iris2 编解码、CAMSS/IFE680/IMX596、Kamoso 联动、手电筒托盘组件等）以及 FFmpeg 全部 7 个 V4L2 补丁。
2. **主要可借鉴方向**集中在以下四类：
   - **内核/DTS 遗漏与门控（第 1–4 项已核实并处理完毕）**：已新增 `0230`（CPU 温区 `cooling-maps`）、`0231`/`0232`（对 `xiaomi,diting` 放开 `0063`/`0079` 门控）、`0233`（由 `voltage_now × current_now` 实时计算 `power_now`）并完成实机编译验证；`0033` 与 `0074` 已分别包含在 `0001` 与 `0072` 中。
   - **KDE Plasma 桌面集成**：`ksystemstats` Adreno GPU 监控插件、睡眠唤醒亮屏补偿服务、Plasma 原生自动亮度曲线、`POWERDEVIL_NO_DDCUTIL=1`、`libpam-kwallet5`、WirePlumber 禁用 Pro Audio 保护等。
   - **多媒体与 GPU 计算**：Firefox `bwrap` + `vp9-filter.c` VP9 硬解与自动回退、OBS V4L2 硬编插件、A730 Rusticl/OpenCL 环境参数、`verify.sh` 的 GStreamer PipeWire 插件校验。
   - **系统服务与安全性**：只读 `pmk8350_rtc` 离线保时、UFS 兄弟分区 `BLKROSET` 只读保护、双电荷泵总功率观测与充电温控。

---

## 二、待逐项核实的可借鉴清单

> 供逐条评估是否需要在 `diting-ubuntu` 中实现。

### 2.1 内核与设备树（DTS）

- [x] **1. 补齐 `diting.dts` CPU 温区限频绑定（#40 `f65f573`）**
  - **对方实现**：`build/kernel/patches/0077-liuqin-cpu-thermal-maps.patch`（将 13 个 CPU TSENS 温区的两级 passive trips 绑定到对应 cpufreq policy 的全部 CPU，并设 `polling-delay-passive = <250>`）。
  - **本地现状**：已新增 `kernel/patches/0230-arm64-dts-qcom-diting-connect-CPU-thermal-cooling.patch`，为 `sm8475-xiaomi-diting.dts` 补齐 13 个 CPU 温区的 `polling-delay-passive = <250>` 与 `cooling-maps`；已编译并在手机实测通过（13 个 CPU 温区均显示 `cdevs=6`）。

- [x] **2. 评估合入 `0033-liuqin-battery-telemetry.patch`（#5 `10f2c16`）**
  - **对方实现**：在 `qcom_battmgr.c` 的 `QCOM_BATTMGR_SM8475` 分支下，绕过 `QCOM_BATTMGR_UNIT_mAh` 门控暴露 `CHARGE_FULL`/`CHARGE_FULL_DESIGN`（uAh），将 `CHARGE_COUNTER`（原厂上报 mAh）乘以 `1000` 转为 uAh，并将固定占位值 `POWER_NOW` 返回 `-ENODATA`。
  - **本地现状**：**已在 `0001-preserve-liuqin-adaptation.patch` 中合入**（仅未保留独立 `0033` 文件名）；另已新增 `kernel/patches/0233-power-supply-qcom_battmgr-compute-sm8475-power_now-f.patch`，改由 `voltage_now × current_now` 实时计算 `power_now`（µW）。手机实测 `charge_counter=4276000`、`charge_full=4341000`、`charge_full_design=5000000`、`power_now=0`（满电 `current_now=0`）。
  - **旁路充电备注**：经核查 `bsp-diting-s-oss` 的 `drivers/power/supply/qti_battery_charger.c`，`diting` 无 AP 侧独立 P1/G1 I2C 驱动，充电与停充控制均走 ADSP `pmic_glink`（私有命令 `BC_XM_STATUS_GET/SET = 0x50/0x51`，含 `XM_PROP_INPUT_SUSPEND`、`XM_PROP_NIGHT_CHARGING`）；当前暂不接入。

- [x] **3. 补回 `0074-liuqin-usb-initial-mux.patch` 与核对 USB Gen1 限制（#38 `95cc33f`）**
  - **对方实现**：`0074` 在初次注册 Type-C 端口且无 partner 时提前设 `TYPEC_STATE_USB`，防止后续通知在 xHCI 训练期间重置 QMP mux；`0071` 为 `liuqin.dts` 设置 `maximum-speed = "super-speed"`。
  - **本地现状**：**`0074` 逻辑已合入 `0072-liuqin-usb-cc-orientation.patch`**（`!con->partner ... typec_set_mode(con->port, TYPEC_STATE_USB)`），仅未保留独立 `0074` 文件名；`0217` 中的 `diting` DTS 已接入 `pmic-glink` `connector@0`（`port@0` 经 `usb_1_dwc3_hs` 接 `usb-role-switch`，`dr_mode = "otg"`），但仅接了 eUSB2（`maximum-speed = "high-speed"`），无 `usb_1_qmpphy` / USB3 / DP mux，`0074` 的 QMP mux 切换与 `0071` 的 Gen1 限速在当前 USB 2.0 OTG 配置下不涉及。

- [x] **4. 解除 `liuqin_board_quirks()` 门控对 `diting` 的影响（#30 `246e33a`、#42 `97e8bde`）**
  - **涉及补丁**：
    - `kernel/patches/0063-liuqin-a730-compute-hangcheck-period.patch`（A730 长计算 `hangcheck_period = 5000` ms，受 `liuqin_board_quirks()` 门控）
    - `kernel/patches/0079-liuqin-retain-charger-log-transport.patch`（保留 `PMIC_LOGS_ADSP_APPS` glink 传输防止解绑中断主充电通信，受 `liuqin_board_quirks()` 门控）
  - **本地现状**：已新增 `kernel/patches/0231-drm-msm-a730-enable-compute-hangcheck-period-on-diti.patch` 与 `kernel/patches/0232-rpmsg-glink-retain-diting-charger-diagnostic-transpo.patch`，通过 `liuqin_board_quirks() || of_machine_is_compatible("xiaomi,diting")` 对 `diting` 放开两项逻辑；已编译并上机启动验证（`3d00000.gpu`、`PMIC_LOGS_ADSP_APPS` 均正常）。

- [ ] **5. 补齐充电温控热敏 DTS 与策略（#41 `c8a447e`）**
  - **对方实现**：`0078` 开放了 `qcom_battmgr` 0–15 热档位，同时在 `liuqin.dts` 接入 ADC7 热敏电阻并配合 `liuqin-charge-thermal.service`（亮/灭屏加权虚拟温度与回差控制）。
  - **本地现状**：`0078` 已在 `kernel/patches/` 中，但 `diting.dts` 未配置对应 ADC7 热敏节点，用户态也无温控服务。
  - **核实点**：确认 `diting` 充电温控是否由固件接管或需补齐 DTS 与用户态策略。

---

### 2.2 KDE Plasma 桌面体验

- [x] **6. 移植 Adreno `ksystemstats` GPU 监控插件（#2 `26c83aa`、#21 `02d48e1`、#58 `6a26514`）**
  - **对方实现**：仅从 `ksystemstats` 编译 `ksystemstats_plugin_gpu.so`（打入 `device/ksystemstats/0001-adreno-platform-gpu.patch` 读取 Adreno sysfs busy 与 devfreq 频率），安装到私有目录，通过 `systemd/user/plasma-ksystemstats.service.d/` 注入 `QT_PLUGIN_PATH` 覆盖官方插件，不改动系统 `ksystemstats` 包。
  - **本地现状**：已新增 `ubuntu-diting/packages/ksystemstats-adreno-gpu/`（`AdrenoSysfs.h`、`LinuxAdrenoGpu.{h,cpp}`、`50-diting-gpu.conf`、适配 Debian 13 `ksystemstats 6.3.4-1` 的 `0001-adreno-platform-gpu.patch` 及预置 GPU 卡片的 `pages/{overview,history}.page`）与 `scripts/build-ksystemstats-gpu.sh`，并接入 `Makefile`（`make ksystemstats-gpu`）、`build-rootfs.sh` 与 `verify.sh`。已在 `mt8788-build` `diting-builder:debian13` 容器内编译产出 `ksystemstats-adreno-gpu_6.3.4-1+diting2_arm64.deb`（安装 `/usr/lib/aarch64-linux-gnu/diting/qt6/plugins/ksystemstats/ksystemstats_plugin_gpu.so`、`plasma-ksystemstats.service.d/50-diting-gpu.conf` 及 `/usr/local/share/plasma-systemmonitor/{overview,history}.page`），**并已部署至手机实测通过**：`plasma-ksystemstats.service` 从私有目录加载 GPU 插件（其余插件仍走系统目录），D-Bus 暴露 `gpu/all/usage`、`gpu/gpu0/name`（`Adreno 730.1`）、`gpu/gpu0/usage` 与 `gpu/gpu0/coreFrequency`（无伪造显存传感器），空闲 `0% / 220.0 MHz`，`diting-gpu-bench 3` 负载下升至 `75%–100% / 900.0 MHz`，结束后回落至 `0% / 220.0 MHz`；Plasma System Monitor 概览页与历史页均正常显示 GPU 卡片。

- [ ] **7. 增加 Plasma 睡眠唤醒亮屏补偿服务（#31 `f75db66`、#55 `35c45c9`）**
  - **对方实现**：纯用户态 Python 服务 `liuqin-resume-display.service`，监听 `logind` `PrepareForSleep`，仅在完整睡眠（`suspend_stats/success` +1）、`pm_wakeup_irq` 为按键唤醒、活跃本地 Wayland 会话且仅内屏连接时，补发 1 次 `kscreen-doctor --dpms on`，解决 PowerDevil 与 KWin 重建输出的 DPMS 竞态。
  - **本地现状**：有 `diting-resuspend` 处理 ADSP 误唤醒，且默认启用 `diting-always-online.service` 阻止自动休眠；尚无亮屏补偿。
  - **核实点**：若未来允许休眠或手动挂起，可接入该补偿服务。

- [ ] **8. 接入 Plasma 原生自动亮度与原厂参考曲线（#39 `9362e53`）**
  - **对方实现**：从原厂 `FrameworksResTarget_Vendor.apk` 提取 `config_autoBrightnessLevels` 与 `config_autoBrightnessLcdBacklightValues`，归一化后写入 `/etc/xdg/kwinoutputconfig.json`（KWin 默认曲线仅为 `[0, 1]`，不预置会始终 100% 亮度）。
  - **本地现状**：已接入 SLPI 光感（`81-diting-ssc-sensors.rules`），未配置 `kwinoutputconfig.json` 曲线。
  - **核实点**：提取 Redmi K50 Ultra 原厂亮度曲线；注意 Debian 13 trixie 当前自带 Plasma 6.3，KWin 原生自动亮度需 Plasma 6.6+ 才生效。

- [ ] **9. PowerDevil 与 KWallet 的 1 行配置优化（#24 `c1bfb29`、#35 `6ba4d07`）**
  - `POWERDEVIL_NO_DDCUTIL=1`：通过 `plasma-powerdevil.service.d/` 跳过内屏不必要的 I2C DDC 探测，加速桌面启动。
  - `libpam-kwallet5`：加入 `ubuntu-diting/config/packages-desktop.list`，SDDM 登录时自动解锁 KWallet，避免浏览器/Wi-Fi 弹窗索要密码。

- [ ] **10. WirePlumber 禁用 Pro Audio 保护（#2 `26c83aa`）**
  - **对方实现**：`51-liuqin-audio.conf` 对内置声卡设置 `api.acp.disable-pro-audio = true`，防止用户误切 Pro Audio 绕过 UCM 扬声器保护初始化。
  - **本地现状**：检查 `ubuntu-diting/packages/device-xiaomi-diting/` 下的 WirePlumber 配置是否已禁用 Pro Audio。

- [ ] **11. 若后续引入 `plasma-setup`（OOBE）和 greeter 守卫（#20 `5978692`、#47 `86a6b96`、#58 `6a26514`）**
  - OOBE 临时账号需配置 `plasma-setup.service.d/` 写入 `LockBeforeTurnOffDisplay=false`，防止首次设置期间灭屏后无密码锁死。
  - 登录界面可参考 `20-liuqin-login-lifecycle.conf` 绑定 PowerDevil 与 `kwin_wayland` 生命周期。

---

### 2.3 多媒体与 GPU 计算

- [ ] **12. Firefox VP9 硬解方案与自动回退（#57 `24a266a`、#58 `6a26514`）**
  - **对方实现**：编译极简 `build/firefox/vp9-filter.c`（`LD_PRELOAD` 拦截 Firefox 内置 `libmozavcodec.so` 的 `vp9`/`libvpx-vp9` 使 `av_codec_is_decoder` 返回 0，放行 `opus`），通过 `bwrap` 只读视图替换并配合 `check-vp9.py` 启动前自检，强制走系统 `libavcodec` `vp9_v4l2m2m` 硬解，升级不兼容时自动回退原生启动。
  - **本地现状**：使用 Mozilla 官方 `firefox` + `mobile-config-firefox`，无此过滤包装器。
  - **核实点**：测试当前 Debian 13 Firefox 播放 YouTube/B站 VP9 是否仍在软解，决定是否引入 `vp9-filter` + `bwrap`。

- [ ] **13. OBS V4L2 硬件编码插件与播放器配置（#34 `1fc1578`）**
  - **对方实现**：`build/obs-v4l2/liuqin-v4l2.c`（约 370 行 C，直接基于 FFmpeg `h264_v4l2m2m` / `hevc_v4l2m2m` 处理 `HEADER_MODE_SEPARATE` 参数集与 NV12 stride），以及 `mpv.conf` / `haruna.conf` 默认硬解配置。
  - **本地现状**：`packages/ffmpeg-diting/` 已包含全部 7 个 V4L2 补丁，尚无 `obs-v4l2` 插件。

- [x] **14. A730 OpenCL / Rusticl 环境配置（#30 `246e33a`、#58 `6a26514`）**
  - **对方实现**：设置 `IR3_SHADER_DEBUG=noearlypreamble` 与独立 `MESA_SHADER_CACHE_DIR`，安装 `mesa-opencl-icd`（确保 `libclc` `spirv-mesa3d-.spv` 就绪），规避 A730 Rusticl 共享内存计算花屏/错误。
  - **本地现状**：已在 `ubuntu-diting/config/packages-desktop.list` 加入 `mesa-opencl-icd` 与 `clinfo`（Debian 13 仓库的 `mesa-opencl-icd 25.0.7-2+deb13u1` 依赖 `libclc-19`，提供 `/etc/OpenCL/vendors/rusticl.icd` 与 `/usr/lib/clc/spirv-mesa3d-.spv`），并在 `device-xiaomi-diting` 新增 `usr/lib/environment.d/60-diting-a730.conf` 与 `etc/profile.d/diting-a730.sh` 设置 `RUSTICL_ENABLE=freedreno`（实测 Debian 13 Mesa 25.0.7 需显式启用，否则 `clinfo` 报 0 设备）、`IR3_SHADER_DEBUG=noearlypreamble` 与独立缓存目录 `MESA_SHADER_CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/diting-a730-noearly-v1`；`verify.sh` 与 `ci/tests.sh` 第 43 节已补充对应校验，且 #4（`0231`）已解锁 `hangcheck_period = 5000` ms。真机实测 `clinfo` 识别 `rusticl / FD730`（OpenCL 3.0），`pyopencl` 全局向量加法与 `__local float4` 归约计算均通过。

- [ ] **15. 增强 `verify.sh` 的 Snapshot/GStreamer 检查（#48 `2f8b7bd`）**
  - **本地现状**：`verify.sh` 对 `gnome-snapshot` 仅检查包安装；可补充 `gst-inspect-1.0` 校验 `pipewiredeviceprovider` 与 `pipewiresrc` 插件可用性。

---

### 2.4 系统服务、安全与构建细节

- [x] **16. 只读 `pmk8350_rtc` 离线保时服务（#16 `130c4ca`、#20 `5978692`）**
  - **对方实现**：不写硬件 RTC/NVMEM，仅读取 `/sys/class/rtc/rtc0/since_epoch` 作为单调基准，将 `(rtc_epoch, utc_epoch)` 锚点保存在 `/var/lib/`，开机早于 `time-set.target` 恢复时间并定期刷新；使用原生 UDP socket 查询 NTP/chrony 同步状态。
  - **本地现状**：已移植实现（`diting-rtc-sync` + `diting-rtc-sync.service` + `diting-rtc-save.timer`，`device-xiaomi-diting 0.7.47+`），在 `time-set.target` 与 `systemd-timesyncd.service` 前恢复时钟并在 NTP 同步后刷新 `/var/lib/diting/rtc-anchor`，真机重启实测通过。

- [x] **17. UFS 兄弟分区只读保护（#46 `9b8e38f`）**
  - **对方实现**：在 initramfs 阶段识别当前 rootfs 所在 UFS 块设备，将同一 UFS 上的其他 Android 分区（`modem`、`persist`、`abl`、`xbl`、`super` 等）通过 `BLKROSET` ioctl 设为只读；进桌面前由 `storage-guard` 服务二次核验，失败则将 `/` remount 为只读。
  - **本地现状**：已移植实现（`initramfs-tools/scripts/local-bottom/diting-ufs-protect` + `diting-storage-guard.service`，`device-xiaomi-diting 0.7.49`），匹配 `*ufshc*` 排除承载 `/` 的底层分区（含 LUKS `dm-crypt`）后将 133 个兄弟分区设为只读，并修复 `diting-mark-boot-successful` 避免 `O_RDWR` 重扫清除 `sde` 分区只读标志；真机重启实测 133 个兄弟分区全部 `ro=1`。

- [x] **18. 充电总输入观测脚本 `charge-status`（#28 `09db9fe`）**
  - **对方实现**：汇总 USB 与双电荷泵三路电流及电压估算总输入功率（拔线归零），方便实测快充功率与温控降流行为。
  - **本地现状**：已移植实现 `/usr/bin/charge-status`（`device-xiaomi-diting 0.7.47+`），支持 USB、电荷泵（若暴露）、电池状态及 `qcom-battmgr-charge` 温控档位输出，支持 `--watch` 与 `--json`，真机实测通过。

- [ ] **19. 其他低频/特定场景工程经验**
  - **Btrfs UFS 优化（#3 `3d0aa0b`）**：若未来支持 Btrfs，建分区用 `mkfs.btrfs -K` 跳过整盘同步 TRIM，只读恢复挂载用 `ro,rescue=nologreplay,subvolid=5`。
  - **`s2idle` 统一配置（#18 `52bfbac`、#26 `c1f361b`）**：若关闭 `always-online` 测试常规睡眠，通过 `sleep.conf.d` 设 `SuspendState=freeze` 及 `tmpfiles.d` 写 `/sys/power/mem_sleep` 为 `s2idle`。
  - **休眠固件隔离原则（#53 `e92766c`）**：未来适配指纹 TA 时，勿在运行时修改 `/sys/module/firmware_class/parameters/path`，应把固件或相对软链放在标准 `/lib/firmware` 目录，防止休眠 `fw_cache` 找不到固件。
  - **`qemu-user` ABI 兼容补丁（#20 `5978692`）**：`build/devbox/patches/0001-linux-user-name-to-handle-mount-id.patch` 修复 `systemd >= 260` `name_to_handle_at(..., AT_HANDLE_MNT_ID_UNIQUE)` 在 `qemu-user` 下的 64 位 `mount_id` 兼容问题。
  - **非特权隔离构建 `binfmt_misc`（#19 `eb7aaf6`）**：不在宿主机 `/proc/sys/fs/binfmt_misc` 触发 systemd automount，改为临时目录独立挂载。

---

## 三、全部 60 个 Commit 逐一对比总表

| # | Commit | 日期 | 标题 | `diting-ubuntu` 现状 | 分类结论 |
|---|---|---|---|---|---|
| 1 | `c9ea5a2` | 2026-10-10 | 整合单根分区修复与 QML 安装助手，默认中文文档 | 无桌面 GUI 安装器，采用 `build-rootfs.sh` + fastboot | 架构差异 |
| 2 | `26c83aa` | 2026-10-15 | 重构构建与安装流程，默认支持 Fedora Plasma | 已有 `kwinrc`/`breeze-diting.patch`；缺 Adreno `ksystemstats` 插件、Pro Audio 禁用等 | **值得借鉴** |
| 3 | `3d0aa0b` | 2026-10-15 | 修复 Btrfs 安装与启动，完善安装器和构建流程 | `diting.config` 已开 Btrfs，默认用 ext4 | 值得借鉴（若用 Btrfs） |
| 4 | `98e119d` | 2026-10-16 | 修复开机灰闪并集成轻量启动画面与 Zstd | initramfs 已用 Zstd；OLED 屏无 KTZ8866，暂无 Plymouth | 已有(Zstd) / 硬件特有 |
| 5 | `10f2c16` | 2026-10-19 | 优化启动等待与原厂显示适配，修正电池容量接口 | 已有显示通用补丁与 `0210`/`0211`；**缺 `0033`** | **强烈建议借鉴 `0033`** |
| 6 | `2e812aa` | 2026-10-19 | 完善 Fedora 开关机画面与方向跟随 | 无 Plymouth 与关机方向缓存服务 | 值得借鉴（若用 Plymouth） |
| 7 | `9c456f3` | 2026-10-19 | 启用 Fedora 桌面弱依赖并精简 rootfs 清单 | 使用 Debian/Ubuntu `apt` 体系 | 发行版差异 |
| 8 | `a7477e6` | 2026-10-20 | 升级默认内核至 Linux 7.3 并修复磁吸键盘 Caps Lock 指示灯 | `kernel/patches/` 已合入 `0001`–`0006` | 已有 / 硬件特有 |
| 9 | `c94b040` | 2026-10-20 | 优化显示调度与面板点亮等待，更新至 0.3.3 | 已有 `0008`；单 DSI 屏无需双 DSI `0007` | 硬件特有 / `plymouth-guard` 可参考 |
| 10 | `7565796` | 2026-10-20 | 更新 Fedora 源地址为清华镜像，并添加网络超时处理说明 | 已有 apt 镜像配置 | 发行版差异 |
| 11 | `c70e0ff` | 2026-10-20 | 添加最低亮度支持，更新相关测试与文档 | `0034` 文件存在，KTZ8866 为 liuqin 硬件 | 已有(文件) / 硬件特有 |
| 12 | `dca14b6` | 2026-10-21 | 修正天马屏首次唤醒顺序并补齐触摸校准保护 | 已有 `0011`；diting 触摸为 ST FTM5（`0201`） | 已有 / 硬件特有 |
| 13 | `55d42b4` | 2026-10-21 | 添加 devbox 命令帮助与输出功能，更新构建指南以反映新命令 | 已有 `ubuntu-diting/Makefile` | 构建工具差异 |
| 14 | `90caa30` | 2026-10-21 | 在默认 Fedora 镜像中预置已校验的指纹固件 | diting 为 Goodix 屏下指纹（暂不支持） | 硬件特有（FPC1264） |
| 15 | `562265c` | 2026-10-21 | 支持磁吸键盘合盖熄屏和背折防误触 | 已有 `0012` 与 `LockBeforeTurnOffDisplay=true` | 已有 / 硬件特有 |
| 16 | `130c4ca` | 2026-10-21 | 增加基于只读 RTC 计数的离线保时 | `0217` DTS 同为只读 `pmk8350_rtc`，**无恢复服务** | **强烈值得借鉴** |
| 17 | `5fd3d6f` | 2026-10-22 | 支持 90/120/144 Hz 刷新率并隔离低频实验 | 已有 `0024`，`0202` 已支持 60/90/120 Hz | 硬件特有 |
| 18 | `52bfbac` | 2026-10-22 | 拆分板级覆盖层并默认使用 s2idle | 已有 `device-xiaomi-diting`；用 `always-online` 禁休眠 | **值得借鉴**（`SuspendState=freeze`） |
| 19 | `eb7aaf6` | 2026-10-26 | `fix(build): avoid host binfmt automount in isolated builds` | 使用 Docker + `qemu-user-static` | 构建参考 |
| 20 | `5978692` | 2026-11-09 | 集成原生 Rec、多系统安装与 Fedora 45 构建 | 已有 `0014`–`0018`、`0021`–`0023`；无 Buildroot Rec | **部分值得借鉴**（greeter 守卫、`qemu-user` 补丁） |
| 21 | `02d48e1` | 2026-11-09 | 独立打包 Adreno GPU 插件并升级至 6.8.2 | 无 `ksystemstats` Adreno GPU 插件 | **强烈值得借鉴** |
| 22 | `c8e1e88` | 2026-11-09 | Merge branch 'codex/fix-binfmt-automount' into main | 同 #19 | 同 #19 |
| 23 | `cbeb6f6` | 2026-11-11 | 统一 7.3.4 公共内核并迁移 Rec 到 Buildroot | 内核已升至 7.3.6（`ccd0ac2`）；无 Buildroot Rec | 已有(内核) / 架构差异 |
| 24 | `c1bfb29` | 2026-11-12 | 优化 7.3.4 启动时序并适配多系统引导更新 | 已有 `0035`/`0036`；无 `POWERDEVIL_NO_DDCUTIL=1` | **值得借鉴** |
| 25 | `23cf9f2` | 2026-11-12 | 记录现有 Linux 系统的临时启动校验要求 | 已有 `AGENTS.md` | 工作流差异 |
| 26 | `c1f361b` | 2026-11-12 | 统一开机时的 s2idle 默认选择 | 未设 `tmpfiles.d` 写 `/sys/power/mem_sleep` | **值得借鉴**（若启用睡眠） |
| 27 | `e5b0e82` | 2026-11-12 | 修复电量刷新、快充认证与 UCSI 恢复 | 已有 `0037`–`0044`；无用户态 `mipps-auth` | 内核已有 / 视快充需求参考 |
| 28 | `09db9fe` | 2026-11-12 | 补齐充电总输入观测并复用认证服务进程 | 无 `charge-status` 脚本 | **值得借鉴** |
| 29 | `5881d1c` | 2026-11-13 | 完善 DP 音频、四路麦克风和睡眠恢复 | 已有 `0045`–`0060`；diting 双麦无 DP UCM | 内核已有 / DP UCM 可参考 |
| 30 | `246e33a` | 2026-11-14 | 补齐 SM8475 GPU 电源档位与 OpenCL 兼容配置 | 已有 `0061`–`0063`（**`0063` 受 quirk 门控**）；无 `noearlypreamble` | **强烈值得借鉴** |
| 31 | `f75db66` | 2026-11-14 | 增加独立的 Plasma 睡眠唤醒亮屏补偿服务 | 仅有 `diting-resuspend`，无亮屏补偿 | **强烈值得借鉴** |
| 32 | `8a3510c` | 2026-11-14 | 修复双路 DSI 共享 CTL 的重复提交超时 | 已有 `0064-drm-msm-dpu-single-flush-bonded-video.patch` | 已有 |
| 33 | `8ee7218` | 2026-11-14 | 修复 Iris2 视频编解码并补齐验证文档 | 已有 `0065`–`0070` | 已有 |
| 34 | `1fc1578` | 2026-11-14 | 完善 V4L2 视频软件接口并集成 OBS 硬件编码 | 已有 FFmpeg 7 个补丁；无 `obs-v4l2` | **值得借鉴** |
| 35 | `6ba4d07` | 2026-11-14 | 增加 pam-kwallet 包到 Fedora Plasma 配置中 | `packages-desktop.list` 未含 `libpam-kwallet5` | **值得借鉴** |
| 36 | `c529223` | 2026-11-15 | 完善关机充电界面并并行准备 Rec 界面与触控 | 无 Linux 关机充电 UI 与 Buildroot Rec | 架构差异 |
| 37 | `1893ee2` | 2026-11-15 | 修复充电画面首次失败后的自动重试 | 同上 | 架构差异 |
| 38 | `95cc33f` | 2026-11-15 | 补齐 USB-C 方向与 Gen1 限制并修复连接失败重试 | 有 `0071`–`0073`/`0075`–`0076`；**缺 `0074`** | **强烈注意** |
| 39 | `9362e53` | 2026-11-15 | 接入 Plasma 原生自动亮度并加入原厂参考曲线 | 已接光感，无 `/etc/xdg/kwinoutputconfig.json` 曲线 | **强烈值得借鉴** |
| 40 | `f65f573` | 2026-11-16 | 补齐 CPU 温区限频绑定并验证 CPU/GPU 降温恢复 | `0077` 只改了 `liuqin.dts`，**`diting.dts` 无绑定** | **强烈值得借鉴** |
| 41 | `c8a447e` | 2026-11-16 | 接入原厂充电温控接口与 normal 策略并明确 USB 限流边界 | 已有 `0078`；缺 diting 热敏 DTS 与用户态温控 | **值得借鉴** |
| 42 | `97e8bde` | 2026-11-16 | 修复诊断通道解绑中断主充电通信并加入安全日志采集 | 已有 `0079`（**受 `liuqin_board_quirks()` 门控**） | **值得注意** |
| 43 | `0a91067` | 2026-11-25 | 为 Fedora 接入前后摄硬件 ISP、三曝光 HDR 和桌面硬编录像 | `0080`–`0096`、`libcamera`、`kamoso`、`pipewire-libcamera` 已合入 | 基本已有 |
| 44 | `cd588f7` | 2026-11-27 | 完善关机充电和四扬声器调音，对齐板级供电与休眠恢复时序 | 已有 `0097`–`0112` 与 `hexagonrpc` 补丁；音频硬件不同 | 已有 / 硬件特有 |
| 45 | `a0ac08d` | 2026-11-27 | `test`: 按功能重组测试目录并清理过时用例 | 使用 `ci/tests.sh` 与 `scripts/verify.sh` | 架构差异 |
| 46 | `9b8e38f` | 2026-11-28 | 清理 Fedora 与 Recovery 的遗留配置，迁移 UFS 存储保护接口 | **无 UFS 兄弟分区只读保护** | **强烈值得借鉴** |
| 47 | `86a6b96` | 2026-11-28 | 修复 Plasma 首次设置合盖后无法解锁的问题，并修复 Fedora 构建问题 | 未用 `plasma-setup`；FFmpeg 基于上游 git | 参考（若引入 `plasma-setup`） |
| 48 | `2f8b7bd` | 2026-11-28 | 修复 Fedora 新镜像中 Snapshot 无预览和 Kamoso 重开后显示错镜头的问题 | 已装 `gnome-snapshot`/`gstreamer1.0-pipewire` 与 `kamoso` `0011` | 已有（可补 `verify.sh` 检查） |
| 49 | `b318949` | 2026-11-29 | 升级 Linux 至 7.3.6，修复 Liuqin 前摄偶发探测超时 | 已升至 7.3.6，已有 `0113` | 已有 |
| 50 | `3f2fcab` | 2026-11-29 | 修复 Kamoso 后摄闪光拍照，并为 Fedora Plasma 添加手电筒托盘组件 | 已有 `kamoso/0012` 与 `org.liuqin.flashlight` | 已有 |
| 51 | `6b1f21c` | 2026-11-29 | 完善磁吸键盘型号识别，在 Fedora 中加入 Fn 模式切换和离线固件刷写 | 已有 `0114`–`0116` 内核补丁 | 硬件特有 |
| 52 | `907f1bb` | 2026-11-29 | 修复 M81 电池缺少 `charge_now` 剩余电量读数的问题 | `0078` 第 228/280 行已含 `CHARGE_NOW` 映射 | 已有 |
| 53 | `e92766c` | 2026-11-29 | 隔离指纹固件加载，修复休眠时找不到 `fpcliu.mdt` 的问题 | 指纹暂不支持 | **设计值得借鉴** |
| 54 | `a4de304` | 2026-11-29 | 修复退出后摄取景后 GT9764 持续供电的问题 | 已有 `libcamera/0020-liuqin-stream-lens-power.patch` | 已有 |
| 55 | `35c45c9` | 2026-11-29 | 拆分板级设备配置，将唤醒亮屏补偿限定在 Plasma Wayland | 已开 `CONFIG_PM_DEBUG=y`；无亮屏补偿服务 | 见 #31 |
| 56 | `916ef46` | 2026-11-29 | 修正显示文档中登录就绪脚本的链接 | 文档链接修正 | 无需移植 |
| 57 | `24a266a` | 2026-11-30 | 新增 Arch Linux ARM Plasma 构建配方，支持 Firefox 升级后继续使用 VP9 硬解 | 无 Firefox VP9 硬解过滤包装器 | **强烈值得借鉴** |
| 58 | `6a26514` | 2026-12-01 | 新增 Debian testing ARM64 Plasma 构建配方，接入板级硬件支持 | 已有 Debian 13 构建体系 | **值得借鉴**（`plasma-setup/debian/` 等） |
| 59 | `902f390` | 2026-12-01 | 将预置账号的默认随机密码缩短为 8 位 | 预置账号逻辑不同 | 参考即可 |
| 60 | `4142bd5` | 2026-12-01 | 同步 Debian 配方更新后的 NOTICE 校验值 | CI 校验同步 | 无需移植 |
