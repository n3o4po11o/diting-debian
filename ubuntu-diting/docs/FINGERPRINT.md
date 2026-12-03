# Redmi K50 Ultra (`diting`) 屏下光学指纹（`goodix_fod` / `gfdit`）移植进度与分析

> 更新时间：2026-12-04  
> 状态：**端到端全链路打通（录入 100% + 验证 `verify-match` + PAM / KDE 锁屏解锁 + 无闪烁 LHBM + 电源键 DPMS + 4 方向 FOD 引导全就绪）**

---

## 1. 当前总体状态

| 模块 | 状态 | 说明 |
|---|---|---|
| 内核驱动 `/dev/goodix_fp` + netlink 25 | **已通** | 电源、复位、IRQ、SPI 时钟初始化正常（`0237`–`0239`） |
| 面板硬件 Local HBM (`fod_hbm` sysfs) | **已通** | 新增补丁 `0240-drm-panel-xiaomi-l12-36-02-0b-add-fod_hbm-sysfs.patch`，支持 `mode=2` 硬件 1000 nit Local HBM 纯白圆圈（圆心 `(610, 2444)`，来自原厂 `dtbo_b.img`） |
| `qsee-supplicant`（FS / GPFS / RPMB） | **已通** | GPFS 单次读写上限由 500 KB 扩至 2 MB，`gfdit` 正常加载 `caliParamsInfo.so` 与 `cali_data.so` |
| `libfprint` (`goodixqsee` / `gfdit`) | **已通** | 触摸屏按压/抬手门控、`captureImage(+28/+32)`、`eimg+40` 剩余次数、`aimg+44/+48` 匹配 `gid/fid`、常开 `/dev/goodix_fp` + `fprintd --no-timeout`、`fod_hbm=2` 自动开关 |
| KDE FOD 圆圈遮罩 (`diting-fod-overlay`) | **已通** | 实时读取 `kscreen-doctor -o` 旋转角（支持 `Rotation: 1/2/4/8`），圆心对齐 `(610, 2444)` 半径 `114px` |
| 端到端录入 + 验证 + PAM | **已实测通过** | KDE 录入 `right-thumb` 100% 完成（`remaining 15 → 0`），`fprintd-verify` 实测 `Verify result: verify-match (done)`，`pam-auth-update --enable fprintd` 已启用 |

---

## 2. 关键根因与修复汇总

### 2.1 `enrollImage (1001,1)` 恒报 `1060`（`base is not ready!`）
- **根因**：`caliParamsInfo.so`（675,732 B）与 `cali_data.so`（524,340 B）均超过 `qsee-supplicant` 原先 500 KB 的 `QS_GPFS_DATA_SIZE` 上限，导致 GPFS 返回 `EINVAL`。
- **修复**：在 [qsee_protocol.h](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/qsee-supplicant/include/qsee_protocol.h) 与 [qsee_supplicant.h](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/qsee-supplicant/include/qsee_supplicant.h) 将上限扩至 2 MB。

### 2.2 连续操作报 `1007` 与 `1028 (GF_ERROR_SPI_RAW_DATA_CRC_FAILED)`
- **根因**：`qsee-app-loader@gfdit` 让 TA 常驻内存，重跑 `bring_up()` 会报 `1007`；但内核 `gf_release()` / `gf_open()` 会在关闭/重开 `/dev/goodix_fp` 时给传感器断电复位，导致后续 `captureImage` 报 `1028`。
- **修复**：
  - [goodix-qsee.c](file:///Users/f/work/redmi-k50ultra/fingerprint-study/wrobelda-libfprint/libfprint/drivers/goodixqsee/goodix-qsee.c)：`bring_up()` 先发 `enumerate (1000,7)` 探测，已初始化则跳过；`gfdit` 在 `WORK_CLOSE` 中保持 `/dev/goodix_fp` 与 QSEE 会话常开（仅在 `finalize()` 关闭）。
  - [goodix-qsee.conf](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/systemd/fprintd.service.d/goodix-qsee.conf)：为 `fprintd` 启用 `--no-timeout`、`DeviceAllow=char-input r`，并绑定 `After=/Wants=/PartOf=qsee-app-loader@gfdit.service`。

### 2.3 录入进度、采集参数与验证偏移
- **`captureImage (1002,3)` 参数布局**：反汇编 `libgf_hal.so` `Sensor::captureImage`（`0x33100`）与 `onEnrollDownEvt`/`onAuthDownEvt` 确认：`+28 = retry_count`、`+32 = mode`（`1 = enroll`、`2 = auth`）。
- **`enrollImage (1001,1)` 进度字段**：反汇编 `FingerprintCore::notifyEnrollProgress`（`0x39eb8`）确认 `eimg + 40` 的 `uint16_t` 为剩余次数（`15 → 0`，`0` 表示完成）。
- **`authImage (1001,2)` 匹配结果偏移**：反汇编 `FingerprintCore::notifyAuthSuccess`（`0x3aaac`）确认 `aimg + 44` 为 `gid`、`aimg + 48` 为 `fid`。
- **触摸屏门控**：监听 `/dev/input/event2`（`STM FTM5 Touchscreen`，ABS `12199x27119`）在 FOD 区域 `(610, 2444)` 的按下（稳定 `180ms` 后采集）与抬手事件，消除空转与连采触发 `1168`。

### 2.4 真实硬件 FOD 坐标与面板 1000 nit Local HBM
- **根因**：原厂 `dtbo_b.img` 中 `fts,fod-lx/ly`（`0x1360`/`0x5b04`，宽高 `0x8e8`）与面板 DDIC 硬件 Local HBM 命令（`88 01 02 62 09 8c`）一致确认真实传感器中心为 **`(610, 2444)`**、半径 **`114px`**（而非早期假设的 `2075`）；且普通最大背光 `2047`（~500 nit）下光学信噪比不足，反复报 `1014 (IMAGER_DIRTY)`。
- **修复**：
  - 新增内核补丁 [0240-drm-panel-xiaomi-l12-36-02-0b-add-fod_hbm-sysfs.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/kernel/patches/0240-drm-panel-xiaomi-l12-36-02-0b-add-fod_hbm-sysfs.patch)，在 `/sys/class/backlight/ae94000.dsi.0/device/fod_hbm` 暴露 `0`（关）/ `1`（全局 4095 HBM）/ `2`（原厂 1000 nit 硬件 Local HBM 白圈）。
  - `goodix-qsee.c` 在采集开始时写 `fod_hbm=2`，结束/取消时写 `0` 自动恢复原亮度；`diting-fod-overlay.py` 同步对齐 `(610, 2444)` 并支持 `kscreen-doctor -o` 动态旋转重定位。

### 2.5 指纹解锁瞬间屏幕闪烁（已修复，实测消除）
- **根因**：对照原厂 `dtbo_b.img` 与小米 SM8450 `mi_dsi_panel.c`（`L12_PANEL_PB`），旧版 `0240` 补丁存在三处差异：
  1. 进入 LHBM 时 `0xdf` 写死了 `0x05 0x20`（仅适用 `bl ≤ 328`；`bl > 328` 应为 `bl * 4`），导致中高亮度下进入 LHBM 整屏骤暗、退出骤亮；
  2. `0x87` 写死了 DTBO 占位符 `0x25 0x11 0x11`（溢出 12-bit），原厂在 `bl > 327` 时应为 `0x25 0x0f 0xff`，`bl ≤ 327` 时应查 `aa_alpha_L12_PANEL_PB[bl]` 表匹配 AA 区亮度；
  3. 退出 LHBM 时顺序写反，原厂应为 `0x53 0x20` → **`0x51 <normal_bl>`** → `0x87 0x00`，且 LHBM 激活期间应跳过非零普通背光 `0x51` 写入。
- **修复**：更新 [0240-drm-panel-xiaomi-l12-36-02-0b-add-fod_hbm-sysfs.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/kernel/patches/0240-drm-panel-xiaomi-l12-36-02-0b-add-fod_hbm-sysfs.patch) 并在手机端同步更新 rootfs 与 `vendor_boot_a` LUKS initramfs 中的 `panel-xiaomi-l12-36-02-0b.ko`，低/中高亮度下指纹解锁闪烁均已消除。

### 2.6 电源键 DPMS 竞争、5 分钟自动锁屏死锁与 4 方向 FOD 引导（已修复，实测通过）
- **电源键 DPMS 竞争与刚解锁漏锁**：
  - 根因：PowerDevil 6.3 的 `DPMS::lockScreen()` 延迟 `dimAnimationTime()` 后才调用 `ScreenSaver.Lock()`，而 `m_dpms->switchMode(Off)` 立即执行导致先暗再亮等 5 秒；同时解锁瞬间 `kscreenlocker_greet` 尚未完全退出时 KWin 会忽略首次 `Lock()`。
  - 修复：将亮屏态短按 `KEY_POWER` 统一交由 `diting-lockscreen-powerkey` 接管（[diting-lockscreen-powerkey.service](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/systemd/diting-lockscreen-powerkey.service) 提前至 `After=systemd-udevd.service` / `WantedBy=multi-user.target` 随开机就绪），每次亮屏短按均调用 `ScreenSaver.Lock()` 并在等待期间每 `200ms` 重试直至 `GetActive=true` 后稳定 `50ms` 再 `dpms off`（期间再次按键立即取消）；[build-rootfs.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/scripts/build-rootfs.sh) 设为 `PowerButtonAction=0` 并解绑 `kglobalshortcutsrc` 中 `org_kde_powerdevil` 的 `PowerOff` / `Turn Off Screen`。
  - **C 原生重写提速**：新增 [packages/diting-powerkey/src/](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/diting-powerkey/src/Makefile)（`diting-lockscreen-powerkey.c` + `dpms-client.c` + `diting-dpms.c`），以 `libsystemd` `sd-bus` 长连接替代 `busctl`、以直连 Wayland `org_kde_kwin_dpms` 协议替代 `kscreen-doctor`；内存降至 660 KB（RSS 1.8 MB），空闲 0% CPU，手机端已部署实测响应极快。
- **5 分钟自动锁屏（`--graceTime 5000`）指纹与密码均卡死**：
  - 根因：`uiVisible` 固定为 `true` 导致 `graceLocked` 5 秒结束后不再触发 `onUiVisibleChanged`，认证器永久停在 `Idle`。
  - 修复：在 [lockscreen-diting.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/kscreenlocker/lockscreen-diting.patch) 增加 `authStartTimer`（仅在 `authenticator.state === 0 && !graceLockTimer.running` 时每秒调用 `startAuthenticating()`）并在 `onPressed` 补调。
- **锁屏 FOD 圆圈 4 方向旋转适配**：
  - 修复：[lockscreen-diting.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/kscreenlocker/lockscreen-diting.patch) 引入 `QtQuick.Window`，按 `Screen.orientation` 分别映射正立、倒立、左旋 90°、右旋 90° 四个方向的物理坐标 `(610, 2444)`，四个方向实测均准确对齐指纹传感器。

### 2.7 锁屏亮屏触发 `kwin_wayland` 崩溃（已修复，实测稳定）
- **根因**：`coredumpctl` 显示 `KWin::Workspace::wakeUp()` → `QSensor::start()` → `libqtsensors_iio-sensor-proxy.so` 的 `IIOSensorProxyOrientationSensor::start()` 同步阻塞 `ClaimAccelerometer().waitForFinished()` 并在方向未变时重复触发 `newReadingAvailable()`，导致 `QObject::doActivate` 段错误。
- **修复**：在 [0001-iio-sensor-proxy-guard-callbacks-and-inactive-sensor.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/qt6-sensors/0001-iio-sensor-proxy-guard-callbacks-and-inactive-sensor.patch) 与 [build-qt6-sensors.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/scripts/build-qt6-sensors.sh)（`libqt6sensors6 6.8.2-3diting3`）中改为 `QDBusPendingCallWatcher` 异步 `ClaimAccelerometer()`、在 `stop()`/`start()` 中取消旧 watcher、非阻塞 `ReleaseAccelerometer()`，且方向未变时跳过 `newReadingAvailable()`。

---

## 3. 已同步的打包与环境变更
- [control](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/debian/control)：补充 `gir1.2-gtklayershell-0.1` 依赖。
- [install](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/debian/install) & [10-diting.preset](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/systemd/10-diting.preset)：注册 `fprintd.service.d/goodix-qsee.conf` 与 `enable qsee-app-loader@gfdit.service`。
- [0001-goodixqsee-add-gfdit-support.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/libfprint/patches/0001-goodixqsee-add-gfdit-support.patch)：已同步最新 `goodix-qsee.c` 变更。
- [verify.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/scripts/verify.sh) & [tests.sh](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/ci/tests.sh)：同步更新 `powerdevilrc`、`kglobalshortcutsrc` 与第 42 节 `diting-lockscreen-powerkey` 单元测试。
- 手机端已移除临时调试文件 `/run/systemd/system/fprintd.service.d/debug.conf`。

---

## 4. 2026-12-04 剩余待办（非指纹核心链路）

1. **重启服务依赖注意点**：
   - 单独重启 `fprintd.service` 而不重启 `qsee-app-loader@gfdit.service` 会导致内核 `gf_release()` 给传感器断电但 TA 仍驻留，触发 `1028 (CRC_FAILED)`；操作时需直接重启 `qsee-app-loader@gfdit.service`。
2. **虚拟键盘（桌面 / Terminal）**：
   - `squeekboard` 依赖 `zwp_virtual_keyboard_manager_v1`，在 KWin 6 下无法启动；当前锁屏已改为默认不自动弹键盘且支持点击空白/按钮收起，但桌面与终端仍使用 `maliit-keyboard`（无临时最小化按钮及专用终端布局）。
3. **跨模块安全审计待办（非指纹链路）**：
   - `diting-dcm.py` FIFO `0o666` 权限与 `/tmp` 回退、`config/diting.conf` 在 `DITING_FDE=1` 时默认保留 `diting.debug=usb`、`build-rustdesk.sh` / `build-kamoso.sh` 下载无校验、缺少主机防火墙限制 SSH 监听接口。
