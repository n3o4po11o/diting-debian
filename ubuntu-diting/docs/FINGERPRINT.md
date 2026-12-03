# Redmi K50 Ultra (`diting`) 屏下光学指纹（`goodix_fod` / `gfdit`）移植进度与分析

> 更新时间：2026-12-03  
> 状态：**端到端全链路打通（录入 100% + 验证 `verify-match` + PAM / KDE 锁屏解锁就绪）**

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

---

## 3. 已同步的打包与环境变更
- [control](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/debian/control)：补充 `gir1.2-gtklayershell-0.1` 依赖。
- [install](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/debian/install) & [10-diting.preset](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/device-xiaomi-diting/systemd/10-diting.preset)：注册 `fprintd.service.d/goodix-qsee.conf` 与 `enable qsee-app-loader@gfdit.service`。
- [0001-goodixqsee-add-gfdit-support.patch](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/libfprint/patches/0001-goodixqsee-add-gfdit-support.patch)：已同步最新 `goodix-qsee.c` 变更。
- 手机端已移除临时调试文件 `/run/systemd/system/fprintd.service.d/debug.conf`。

---

## 4. 2026-12-04 已知遗留问题（待后续会话处理）

1. **桌面按电源键锁屏会先暗一下再亮起（约 5 秒后才熄屏）**：
   - `PowerDevil`（`PowerButtonAction=32` + `LockBeforeTurnOffDisplay=true`）触发锁屏并 `DPMS OFF` 后，异步启动的 `kscreenlocker_greet` 窗口映射时会把 KWin DPMS 重新拉回 `On`，需等待 `TurnOffDisplayIdleTimeoutWhenLockedSec=5` 才熄灭。
   - 解锁后立即按电源键时，`kglobalaccel` 尚未完全恢复，偶发 `PowerDevil` 漏掉 `KEY_POWER` 不进锁屏。
   - 在 `diting-lockscreen-powerkey` 中用后台线程定时补发 `dpms off` 会与用户的下一次电源键唤醒冲突，已回退为仅在“已锁屏且亮屏”时单次息屏；后续需从 KWin / PowerDevil / `kscreenlocker` 侧统一处理电源键与 DPMS。
2. **指纹解锁瞬间屏幕闪烁**：
   - 锁屏指纹解锁时（`fod_hbm` 由 `2` 切回 `0` 退出硬件 Local HBM 并恢复普通背光 + `kscreenlocker_greet` 退出恢复桌面），屏幕会出现一次闪烁，需排查 `panel-xiaomi-l12-36-02-0b.c` 退出 LHBM 恢复背光的时序与 KWin 重绘时序。
3. **重启服务依赖注意点**：
   - 单独重启 `fprintd.service` 而不重启 `qsee-app-loader@gfdit.service` 会导致内核 `gf_release()` 给传感器断电但 TA 仍驻留，触发 `1028 (CRC_FAILED)`；操作时需直接重启 `qsee-app-loader@gfdit.service`。
4. **虚拟键盘（桌面 / Terminal）**：
   - `squeekboard` 依赖 `zwp_virtual_keyboard_manager_v1`，在 KWin 6 下无法启动；当前锁屏已改为默认不自动弹键盘且支持点击空白/按钮收起，但桌面与终端仍使用 `maliit-keyboard`（无临时最小化按钮及专用终端布局）。
5. **跨模块安全审计待办（非指纹链路）**：
   - `diting-dcm.py` FIFO `0o666` 权限与 `/tmp` 回退、`config/diting.conf` 在 `DITING_FDE=1` 时默认保留 `diting.debug=usb`、`build-rustdesk.sh` / `build-kamoso.sh` 下载无校验、缺少主机防火墙限制 SSH 监听接口。
