# Redmi K50 Ultra (`diting`) 内存占用与响应速度优化计划

> 基线采集时间：2026-12-04（Debian 13 + KDE Plasma 6.3 Wayland，内核 `7.3.6-diting`）  
> 目标：以 `diting-lockscreen-powerkey` 原生 C 重写为样板，系统性削减常驻内存占用、消除高频 `fork+exec` 延迟，并保持空闲 0 额外功耗。

---

## 1. 当前手机内存基线（实测）

`free -h`：
- 总内存：`10 GiB`，已用：`2.6 GiB`，可用：`8.1 GiB`，**`Swap: 0 B`**（未启用 zram）。

### 1.1 已验证样板：`diting-lockscreen-powerkey`（Python → C）
- **原实现**：Python3 + `subprocess.run("busctl")` + `subprocess.run("kscreen-doctor --dpms off")`
  - 常驻 RSS：**~15.6 MB**
  - 按键到熄屏延迟：**~200–300 ms**（多次 `fork+exec` + Qt6 客户端冷启动）
- **C 原生实现**（[packages/diting-powerkey/src/](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/diting-powerkey/src/Makefile)，提交 `76894bf`）：
  - `libsystemd`（`sd-bus` 长连接）替代 `busctl`（`< 1 ms`）
  - 直连 Wayland `org_kde_kwin_dpms` 协议替代 `kscreen-doctor`（`~2 ms`）
  - 常驻内存：**cgroup 660 KB / RSS 1.8–2.9 MB**（降幅 > 80%），空闲 `poll()` 0% CPU、0 额外唤醒。

---

## 2. 优化目标与优先级清单

### P0：裁剪冗余桌面与系统常驻服务（零代码改动，立省 ~600–800 MB RSS）

实测常驻但手机日常不需要（或可改为按需/手动启动）的大内存进程：

| 进程 / 服务 | 实测 RSS | 说明与建议 |
|---|---:|---|
| `DiscoverNotifier` (`app-org.kde.discover.notifier@autostart.service`) | **221.5 MB** | 应用商店更新托盘，常驻吃 220 MB；手机端建议 `Hidden=true` 禁用自启 |
| `kdeconnectd` (`app-org.kde.kdeconnect.daemon@autostart.service`) | **117.2 MB** | 若不常用 KDE Connect，可禁自启改为手动开 |
| `xwaylandvideobridge` (`app-org.kde.xwaylandvideobridge@autostart.service`) | **109.9 MB** | 仅 X11 应用录屏共享用，手机端可禁用自启 |
| `kaccess` (`plasma-kaccess.service`) | **102.2 MB** | 键盘无障碍辅助守护，手机端可屏蔽/禁用 |
| `Xorg`（SDDM 后台残留） | **90.6 MB** | SDDM 当前用 X11 greeter，切到 Wayland greeter（`DisplayServer=wayland`）可省掉整套 Xorg |
| `evolution-*`（`alarm-notify` 57 MB + `source-registry` 42 MB + `addressbook`/`calendar`） | **~130 MB** | GNOME Evolution 后台全家桶，KDE 手机端不需要；可卸载或屏蔽 autostart/D-Bus activation |
| `fwupd` | **46.5 MB** | 桌面 UEFI/LVFS 固件更新守护，手机无对应固件，建议 disable/mask |
| `gnome-keyring-daemon` / `gcr-ssh-agent` / `geoclue-demo-agent` | **~25 MB** | 与 `kwalletd6` 重复或演示代理，建议清理自启 |

> 注意：`maliit-keyboard`（148 MB）、`plasmashell`（467 MB）、`kwin_wayland`（189 MB）、`kded6`（134 MB）、`kscreenlocker_greet`（仅锁屏时存在）属于核心桌面组件，不盲目裁撤；`diting-always-online.service` 为明确设计，**不要禁用**。

---

### P1：将自研 Python 常驻守护进程改为 C 或按需拉起（合计 ~135 MB → < 10 MB）

当前手机上仍在运行的 5 个自研 Python 常驻进程：

| 进程 | 实测 RSS | 当前实现 | 优化方案 | 预计降后 RSS |
|---|---:|---|---|---:|
| `diting-fod-overlay.py` | **47.8 MB** | Python3 + GTK3 + GtkLayerShell 常驻（99.9% 时间隐藏） | **方案 A（最快）**：极小 C 守护监听 `fprintd` `finger-needed` 信号，需要显示时再拉起/绘制；**方案 B（最干净）**：纯 C + `libwayland-client` + `wlr-layer-shell` + `shm` 画圆圈，零 GTK3 依赖 | **< 2 MB** |
| `liuqin-flashlight-service` | **26.5 MB** | Python3 + GLib/D-Bus，只控制手电筒 LED sysfs | 用 C (`sd-bus`) 重写，或配置 D-Bus activation 按需启动、空闲退出 | **< 1.5 MB**（按需时 0） |
| `diting-callaudio` | **25.3 MB** | Python3 + D-Bus/Audio | C (`sd-bus`) 重写或与通话链路整合 | **< 2 MB** |
| `diting-voice-call` | **19.3 MB** | Python3 + D-Bus/ALSA | C (`sd-bus`) 重写 | **< 2 MB** |
| `diting-imshelper.py` | **16.5 MB** | Python3 辅助脚本 | 并入 C/原生工具或 C 重写 | **< 2 MB** |

> 交叉编译方式与 [packages/diting-powerkey/src/](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/diting-powerkey/src/Makefile) 完全一致：在 `mt8788-build` 的 `cross-chroot-trixie-amd64` 中用 `aarch64-linux-gnu-gcc -O2 -Wall -Wextra -Werror` 直接交叉编译（< 2 秒），无需 qemu 模拟。

---

### P2：清理常驻 Shell 脚本与子进程开销（省 ~18 MB + 减少周期唤醒）

| 进程 | 实测 RSS | 说明与建议 |
|---|---:|---|
| `diting-input-method`（2 个 bash 进程） | **9.2 MB** | `udevadm monitor` + bash 管道；改 C (`libudev` / netlink) 单进程 `< 1.5 MB`，且切换输入法无 `fork+exec` 延迟 |
| `diting-wifi-band-steer` | **5.2 MB** | bash 守护；若仍需要可改为事件驱动 C 或 `systemd` timer |
| `diting-modem-redial` / `diting-hardware-recovery` | **3.1 MB** | `/bin/sh` 轻量，优先级较低，可顺手检查是否有高频轮询唤醒 |

---

### P3：打包收尾与系统级内存策略

1. **打包收尾（接续 `76894bf`）**：
   - 将 [packages/diting-powerkey/](file:///Users/f/work/redmi-k50ultra/diting-ubuntu/ubuntu-diting/packages/diting-powerkey/src/Makefile) 纳入正式 `.deb` 构建（如独立 `diting-powerkey` arm64 包，或随 `diting-gpu-tools` 同类脚本交叉构建）并同步 `verify.sh` / `build-rootfs.sh`，取代镜像里 `device-xiaomi-diting` 的 Python 版脚本。
2. **启用 zram 压缩交换**（`systemd-zram-generator`）：
   - 当前 `Swap: 0 B`，建议配置 2–4 GB `zstd` zram（`vm.swappiness=60`），防止打开浏览器/多标签时直接触发 OOM killer。
3. **验证 `kwin_wayland` / `plasmashell` 内存增长**：
   - 关注长时间运行后 `plasmashell`（467 MB）与 `kwin_wayland`（189 MB）是否存在纹理/QML 缓存增长；禁用不必要的 Plasma 插件与后台索引（如 `baloo` 如已启用）。

---

## 3. 新会话执行建议（验收标准）

1. **先做基线对比脚本**：在手机上固定记录开机登录桌面 2 分钟后的 `free -m`、Top 25 RSS、总进程数、以及所有 `diting-*` 服务的 `MemoryCurrent`。
2. **按 P0 → P1 → P2 → P3 分批实施，每批单独在手机实测功能回归**：
   - P0：禁用冗余自启后确认锁屏、指纹、通话、短信、通知、Wi-Fi、蓝牙、相机全部不受影响；目标 `used` 内存从 **2.6 GiB 降至 ≤ 1.8 GiB**。
   - P1：逐个替换 Python 守护为 C（优先 `diting-fod-overlay` 与 `liuqin-flashlight-service`），每换一个测一次对应功能与 `MemoryCurrent`。
   - P3：补齐 `.deb` 打包、`verify.sh` 与 `ci/tests.sh` 检查，最后统一提交。
3. **硬约束备忘**（遵循 `AGENTS.md`）：
   - 所有编辑只在本地 `diting-ubuntu/` 做，远程只 rsync 和编译；
   - 交叉编译优先（`cross-chroot-trixie-amd64`）；
   - 不禁用 `diting-always-online.service`，不在会话中重启 `iio-sensor-proxy`，不擅自刷写 boot/vendor_boot 分区。
