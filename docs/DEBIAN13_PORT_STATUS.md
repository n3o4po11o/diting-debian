# Debian 13 移植进度与交接（2026-11-29）

给接着做的人：新会话，或过几天的机主。要处理的是已知问题，和 Debian 13 上还没验证过的功能
（Wi-Fi、4G/5G 是机主点名的两个）。

先读这一篇，再读 `AGENTS.md`（怎么干活的硬规矩），再读
`ubuntu-diting/docs/KNOWN_ISSUES.md` 开头"Debian 13 with KDE Plasma"那一节（每一条的全文）。
构建流水线本身在 `docs/BUILD_PIPELINE_OPTIMIZATION.md`，它的附录是那边的交接。

时间一律是 UTC（服务器和镜像里的时间）；Mac 的本地时间要加 8 小时。

## 0. 一页摘要

- **迁移本身是通的**：Debian 13（trixie）+ KDE Plasma 6.3.6 的 owner 镜像已经在机主的手机上
  起来过，起到登录界面；内核、固件、USB 网络、SSH、蓝牙、GPU、声卡、传感器这些底层都在。
- **手机上现在不能用的两样，原因都找到了**：
  - **Wi-Fi**：镜像里没装 `wpasupplicant`（Debian 的 network-manager 只是推荐它）。驱动和固件
    是好的，NetworkManager 等不到 supplicant，放弃。**已修**（`config/packages.list` 加了它，
    最新的 owner 镜像带着它），**还没上手机验证**。
  - **4G/5G**：基带已经注册到网上（CHN-CT 的 LTE），但新镜像里没有蜂窝数据连接的配置文件，
    所以没有数据连接。没修。
- **桌面一次都没登录过**：Plasma 在这块屏上长什么样（缩放、旋转、触摸、Maliit 键盘、挂起）
    全是未知。
- **`diting-audiopd.service` 每次启动失败**（ADSP 的 audio PD，打电话要用的那个），没查。
- 分支 `debian13`，**没有推送**，没有上游。`ci/tests.sh` 458 项全过。
- 规矩里最新的一条：**release 不要轻易重建，默认只重建 owner**（`make owner-release`）；
  刷手机要机主明确要求。

## 1. 现在在哪

### 代码

| 项 | 状态 |
| --- | --- |
| 本地仓库 | `/Users/f/work/redmi-k50ultra/diting-ubuntu`，分支 `debian13`，工作区干净 |
| 提交 | checkpoint `e9b5cb1` 起到分支头，都只在本地（没推 GitHub）。`git log --oneline -8` 就是这两天的全部工作 |
| 服务器检出 | `mt8788-build:~/k50ultra/diting-ubuntu-debian13/`，和本地分支头一致（`liuqin-study/scripts/remote-drift.sh` 报 `远程独有: 0`） |
| 测试 | `ci/tests.sh` 458 项全过（服务器上连续跑两次都是）。第 7 节"取消"那条偶尔因时序抖一下，重跑即过 |

### 镜像和包

| 位置 | 是什么 |
| --- | --- |
| 服务器 `output/owner/` | **最新**的 owner 镜像（2026-11-28 17:33 UTC）：登录用户 `debian`、`wpasupplicant`，带着第 3 节里已修的那几处。**还没上过手机** |
| 服务器 `output/release/ubuntu-diting-20261128/` 和同名 `.tar.xz` | 11-28 白天的 public 归档，**旧的**：没有后面的任何一处修复。按规矩没有重建 |
| Mac `ubuntu-diting/output/owner-20261129-wifi/owner/` | 上面那份最新 owner 镜像的副本，带校验和 |
| Mac `ubuntu-diting/output/owner-20261129-debian/owner/` | 17:07 UTC 的 owner 镜像（`debian`，没有 wpasupplicant），被上一行取代 |
| Mac `ubuntu-diting/output/owner-20261129/owner/` | 11-28 16:05 UTC 的 owner 镜像（用户还是 `ubuntu`）：**手机上现在刷的就是它** |
| Mac `ubuntu-diting/output/release-20261128/` | 11-28 的 public 和 owner 整套、日志、本地包 |

### 手机上是什么（2026-11-29 探查）

- owner 镜像，构建时间 `BUILD_DATE=2026-11-28T16:05:42Z`；登录用户还是 **`ubuntu`**（带 `debian` 的那版还没刷）。
  连接：Mac 先在 USB 网卡上手动设 172.16.42.2（手机不发地址，这是设计），然后
  `ssh -i ~/.ssh/diting_debug_key ubuntu@172.16.42.1`。
- 固件包 `firmware-xiaomi-diting 0.9.6` 已装（第一次启动自己提取的）；`diting-firmware-setup 0.1.5`、
  `device-xiaomi-diting 0.7.40`；内核 7.2.10-diting。
- 失败的服务只有一个：`diting-audiopd.service`。
- 时钟没同步（没有外网；USB 那边不做 NAT），所以手机上的日志时间还停在构建时刻附近。

## 2. 迁移进度，按功能

"编了/起得来"的意思是：包在 Debian 13 上编出来了、服务是 active，但没有在手机上用过。

| 功能 | 状态 | 说明 |
| --- | --- | --- |
| 内核 | 已验证 | 和 Ubuntu 线同一个内核 7.2.10-diting（r52），在 Debian 13 的 chroot 里交叉编出。手机上连续启动多次 |
| 首次启动的固件提取 | 已验证 | `diting-firmware-setup` 0.1.5：读分区、编包、安装、重启，82 秒 |
| USB 网络（NCM）+ SSH | 已验证 | 手机 172.16.42.1，Mac 手动 172.16.42.2 |
| 显示、触摸、按键 | 起得来 | 登录界面显示在屏上；触摸屏（STM FTM5）、电源键的输入设备在。触摸本身没试 |
| 登录界面（sddm） | 起得来 | 手机上看到过登录页。主题 `breeze-diting`（键盘在登录页的大按钮一排里）只在预览环境里验证过；手机上刷到了，没看过 |
| **Plasma 桌面会话** | **没做** | 一次都没登录过。缩放、旋转、电源键、自动挂起、锁屏、Maliit 键盘，全是未知 |
| Wi-Fi | 修了，没验证 | 驱动 ath11k 和固件都好；手机上那份镜像缺 `wpasupplicant`，NetworkManager 放弃。最新的 owner 镜像里有 wpasupplicant 2:2.10，刷上去才能看扫描和连接 |
| 蜂窝：基带、注册 | 已验证 | 基带起来，注册在 CHN-CT 的 LTE 上（信号 84），ModemManager 1.24.0（diting3） |
| **蜂窝：数据** | **不行** | NetworkManager 里只有 `diting-usb0` 一条连接，没有 GSM 的配置文件；`rmnet_ipa0` 是 DOWN |
| Cellular Settings 应用 | 编了 | 0.1.1（Rust，交叉编的）。没在手机上打开过；它是设置网络模式和数据连接的地方 |
| 电话、短信（GNOME Calls、Chatty） | 没做 | 在 Plasma 上是别的工具包的应用，没试 |
| 蓝牙 | 起得来 | hci0 UP，地址由 `diting-bt-setup` 设好。配对、音频没试 |
| GPU | 起得来 | adreno 加载了 `a730_sqe.fw`（vendor 的），DRM 设备 `card1-DSI-1` 在。桌面里什么样没看 |
| 音频 | 一半 | 2 个声卡；`diting-audio-mixer`、`diting-speaker-protection` 是 active；`diting-audiopd` 失败。播放没试 |
| 摄像头 | 编了 | libcamera 0.7.1（六个补丁，`libcamera-doc` 不编）、PipeWire 的摄像头插件、libssc + iio-sensor-proxy。都没试 |
| 传感器 | 起得来 | `iio-sensor-proxy`、`diting-sensors` 是 active。读数没看 |
| 视频编解码（iris） | 起得来 | 固件加载了，19 个 `/dev/video*`；`qcom-va-driver` 重编了。解码没试 |
| 时间同步 | 没同步 | timesyncd 装了，没有外网 |
| 挂起、唤醒、自动亮屏 | 没做 | `diting-always-online` 是 enabled/active（所以不会自动挂起）。`diting-resuspend` 在 Plasma 下的行为没看过 |
| 浏览器的硬件解码 | 没做 | Chromium 是 Debian 的包（走宿主的 VA-API 驱动）；Firefox 是 Mozilla 的包 |
| Waydroid、WINE/Box64 | 没做 | 文档在仓库里，都是 Ubuntu 线上的；Debian 上没碰 |
| 构建流水线 | 已验证 | 本地包交叉构建、指纹缓存、`make release` 出两个镜像。见 `docs/BUILD_PIPELINE_OPTIMIZATION.md` |

## 3. 已知问题，和从哪儿下手

每一条的全文在 `ubuntu-diting/docs/KNOWN_ISSUES.md` 开头那一节，这里只写原因和第一步。

### 要修的

1. **Wi-Fi：缺 `wpasupplicant`。** 手机上那份镜像的 NetworkManager 日志：
   `device (wlp1s0): Couldn't initialize supplicant interface: Failed to D-Bus activate wpa_supplicant service`，
   五次之后 `giving up`。**已修**：`config/packages.list` 里加了 `wpasupplicant`，`verify.sh` 查镜像里
   有没有它；17:33 UTC 的 owner 镜像里有 wpasupplicant 2:2.10-24。**下一步是刷上去验证**：扫得到、
   连得上。连不上再看的两样：`wireless-regdb` 没装（`cfg80211: failed to load regulatory.db`；
   Ubuntu 的镜像也没装，照样能用），和 `diting-wifi-band-steer.service` 是 inactive（它该不该在这时跑，
   看它的单元文件）。手机上没有 `iw`，查驱动用 `dmesg | grep ath11k` 和
   `nmcli -f GENERAL.STATE,GENERAL.REASON dev show wlp1s0`。
2. **蜂窝数据：没有连接的配置文件。** 基带是好的。一个新的镜像从来不带它：网络模式和数据连接
   每台手机自己设（Cellular Settings 应用），没有包带着它们。第一步：在手机上手工建一条，看通不通：
   `nmcli con add type gsm ifname '*' con-name cellular apn <运营商的 APN>`，然后
   `nmcli con up cellular`。机主的卡是电信（CHN-CT）：电信的 APN 是 `ctnet`。相关的已知问题
   （电信的 LTE-only、IMS、网络模式回落到 2G）在 KNOWN_ISSUES 里有几条，是 Ubuntu 上的结论，
   `ModemManager` diting3 和 `diting-modem-mode.service` 带着那几个修复； `/etc/diting/modem-mode`
   现在不存在（那个服务因此不跑）。通了以后再想：镜像要不要带一条默认的配置，或者首次启动怎么引导。
3. **`diting-audiopd.service` 每次启动失败。** `adsprpcd audiopd` 在 10 秒左右退出：
   `remote_init failed for domain 0, Device or resource busy`（`adsp_default_listener` 打不开，0x72）；
   同一时刻 `diting-rootpd.service` 在往同一块 DSP 上挂。11-28 16:05 之前的镜像没有 ADSP 固件，
   所以这个问题那时看不到。第一步：启动完以后手工 `sudo systemctl restart diting-audiopd.service`
   看行不行（行的话是启动时序；不行的话要看两个 daemon 用的 listener 是不是冲突）。它管的是打电话
   时的音频模块。
4. **Plasma 会话没登录过。** owner 镜像的账户没有密码，登录界面进不去：先 SSH 上去
   `sudo passwd debian`（手机上现在是 `ubuntu`）。上去以后先看：屏的缩放和方向对不对、触摸、
  `~/.config/kwinrc` 里 Maliit 有没有起来、按电源键和闲置后会不会正常息屏/唤醒。

### 已经修了、但手机上还没有的

这些都在分支里，在最新的 owner 镜像里（`output/owner/`，17:33 UTC 那份），手机上刷的那版没有：

- `wpasupplicant`（Wi-Fi，见上面第 1 条）。
- 登录用户从 `ubuntu` 改成 `debian`（`ROOTFS_USER` 的默认值；续跑的树会把原来的账户改名）。
- `diting-firmware-setup`：重启改用 `systemctl reboot --no-block`。16:05 那份镜像的第一次启动里，
  服务被它自己请求的重启杀掉，显示为 `signal` 失败（只是难看，功能是好的）。

手机上刷的那版已经带着的：固件提取的修复（0.1.5，没有 `fsck.erofs --path` 时只读挂载）、
镜像第一次挂载前的 `e2fsck`（设备包 0.7.40）、登录主题 `breeze-diting`、没有 smartd。

### 挂着的

- **EXT4 第一次挂载的那条错误的原因没有坐实**（11-28 的第一份镜像：第 79 组的块位图在盘上是全 1，
  镜像里是对的）。内核的扩容三次复现都不出，所以最可能是刷写。现在镜像第一次挂载前会先检查，
  下一份镜像三次启动都没有这条。要是以后刷完还在同一个位置出现：`tools/ext4-bitmap-csums.py /dev/sda37`
  能在挂载着的分区上逐组核对位图的校验和，然后该查的是 `fastboot flash userdata` 这一步。
- 根分区扩容之后续跑一遍 `make release`（现成的树）要 22 分钟，其中 6 分半是重装本地包、
  一分半是基础层——这是第 2 期"基础 rootfs"要省的，没做。
- `ci/build-fromzero.sh` 没有从头到尾跑完过；GitHub Actions 上这个分支一次都没跑过（没推送）。

### 增量构建：在成品 rootfs 上叠加，而不是一轮一轮重装（2026-11-29 的结论）

机主问：以后会有很多 `apt install`、追加包的操作，能不能在成品 rootfs 上直接 chroot 安装，
像 Docker 的 overlayfs 那样分层，老包就不用每轮重装。**能，而且下面的三步都在这台服务器上试过了**
（全文和方案在 `docs/BUILD_PIPELINE_OPTIMIZATION.md` 4.4，那是排好的第 2 期）：

- 成品的 rootfs 树只读挂成下层，这一轮的改动写进上层（overlayfs），chroot 进合并视图跑 apt：通。
  装一个新包（连同 `apt-get update`）在模拟下约 41 秒。
- `mkfs.ext4 -d` 直接读合并视图出镜像：通，`e2fsck -fn` 干净；上层删掉的文件在镜像里确实没有
  （这正是续跑的树做不到的：它只装不卸）；属主、suid 位、符号链接、硬链接、设备节点都对。
- 现在这棵树里没有带 capability 的文件，硬链接只有 12 个（initramfs 用的 `/usr/lib/klibc/bin/`），
  overlayfs 常说的坑在这棵树上不存在。一个限制：上层目录要在检出里 bind 挂载进来的 `work/` 下，
  容器自己的层（`/tmp`）不行。

时间上的意思：现在重建一次 owner 镜像是 10 分钟（续跑的树；其中 6 分半是把没变的本地包又
`--reinstall` 了一遍），从零是 32 分钟。分层之后，改一个包大约是"装它的时间 + 定稿 1–2 分钟"。

要做的（新会话第一件值得做的事，因为后面每个修复都要重建镜像）：

1. `build-rootfs.sh` 拆成三段：**基础**（debootstrap + 两个包列表，和 profile 无关，owner 和 public
   共用）、**组装**（本地包、ffmpeg）、**定稿**（账号、密钥、PIN、检查、清缓存、出镜像）。现在脚本
   的顺序已经差不多是这个形状。
2. 基础和组装各带一份指纹，树里记下"已装的本地包是哪些文件"：没变的跳过，只装变了的。注意
   initramfs 的隐藏输入：内核包没变，但设备包的 initramfs 钩子变了，initramfs 也得重出——所以
   定稿时总是重出一次 initramfs 和 boot 镜像，别靠内核包的 postinst。
3. 每次构建在基础（或组装后的树）上开一个干净的上层，定稿只写上层，出完镜像就丢：public 镜像
   绝不会带着上一轮 owner 的密钥。列表里减掉的包要对账卸掉（4.4 的对账五步）。
4. 从零构建留着：发布和 CI 走它（增量树多少会漂移，4.4 的"漂移"一节）；两种方式各出一份镜像，
   比包列表和文件，定下回归门再切过去。

## 4. 下一步，建议的顺序

1. 刷最新的 owner 镜像（`debian` 账户、带 `wpasupplicant`），验证 Wi-Fi：扫描、连接。
   （刷之前记得连接的用户名变成 `debian` 了。）
2. 增量构建（上一节）。
3. 蜂窝数据：手工建连接看通不通；再把 Cellular Settings 应用在 Plasma 上打开一次，设网络模式。
4. 第一次登录桌面：看缩放、旋转、触摸、键盘、息屏。
5. `diting-audiopd`。
6. 然后：声音播放、摄像头（直接用 libcamera 的，和走 PipeWire 的）、视频硬解码、挂起/唤醒。
7. 这些都稳了以后再出 public 镜像和 release 归档（要机主点头），再推送分支。

每一条都照老规矩：本地改 → rsync → 服务器上只重建 owner → 机主刷 → 验证 → 才提交。

## 5. 怎么干活

规矩的全文在 `AGENTS.md`（§3、§5），这里是最要紧的几条：

- **一切编辑只在本地做**，远程只收 rsync；未经手机验证的不提交。
- **一次只跑一份构建**，把 15 个线程用满；长任务放 tmux。
- **默认只重建 owner**（`make owner-release`）；`make release` 要机主明确要求。
- **刷手机要机主明确要求。** 没上过手机的东西，汇报时就说没上过。
- 不切分支、不 stash；服务器上别的会话的容器（`diting-kernel`、`diting-ffmpeg`）和检出不要动。

常用的几条：

```bash
# 把本地的改动送过去
cd ~/work/redmi-k50ultra/diting-ubuntu
{ git diff --name-only --diff-filter=AMRT HEAD; git ls-files -o --exclude-standard; } | sort -u > /tmp/d13-sync.list
rsync -a --files-from=/tmp/d13-sync.list ./ mt8788-build:'k50ultra/diting-ubuntu-debian13/'

# 只重建 owner 镜像（tmux 里一个 builder 容器，完整命令在 AGENTS.md §5；公钥文件是现成的）
#   ... time ROOTFS_SSH_PUBKEYS=/src/ubuntu-diting/output/owner-ssh/owner.pub make owner-release
# 包改了就先跑对应的 make 目标（packages / firmware-setup / libcamera ...），它们都有指纹缓存

# 查 owner 镜像（verify 默认查 public 镜像，只重建了 owner 时要指明）
ssh mt8788-build 'cd ~/k50ultra/diting-ubuntu-debian13 && sudo -n docker run --rm --privileged --name diting-d13-run \
  -v $HOME/k50ultra/diting-ubuntu-debian13:/src -w /src/ubuntu-diting diting-builder:debian13 \
  bash -c "mountpoint -q /proc/sys/fs/binfmt_misc || mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc; ROOTFS_PROFILE=owner make verify"'
#   不过的那条 "kernel.lock commit matches tag in checkout" 是已知的：内核树不在这个检出里

# 测试（几秒钟到一两分钟，不是构建，可以和构建同时跑）
ssh mt8788-build 'cd ~/k50ultra/diting-ubuntu-debian13 && sudo -n docker run --rm --name diting-d13-tests \
  -v "$PWD:/src" -w /src diting-builder:debian13 ubuntu-diting/ci/tests.sh /src /tmp/ci-tests'

# 让远程检出的历史跟到分支头（本地提交之后；步骤在 AGENTS.md §3.4）
cd ~/work/redmi-k50ultra && CHECKOUT=k50ultra/diting-ubuntu-debian13 liuqin-study/scripts/remote-drift.sh
git -C diting-ubuntu push mt8788-build:k50ultra/diting-ubuntu-debian13 debian13:refs/heads/debian13-incoming
```

手机上只读探查的几样（都是这次用过的）：

- `nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev status`、`mmcli -m 0 --output-keyvalue`、
  `journalctl -b -u <服务>`、`dmesg | grep -i <驱动>`。
- 登录界面长什么样：`ci/preview-login-screen.sh` 在服务器上开一个一次性的预览环境（Xvfb +
  sddm 的 test mode + 截图），不用手机。要在真机的登录界面上截图，那个脚本里的 `shots.py`
  拿出来，以 root 带上 greeter 的 `XAUTHORITY` 对 `:0` 跑。
- 位图校验和：`tools/ext4-bitmap-csums.py`。
- 手机上没有 `iw`、`strings`；`dpkg --verify` 能查文件有没有被刷坏，约一分钟。

## 6. 文件索引

| 文件 | 内容 |
| --- | --- |
| `AGENTS.md`（仓库外，`/Users/f/work/redmi-k50ultra/`） | 硬规矩、服务器、怎么起构建 |
| `docs/BUILD_PIPELINE_OPTIMIZATION.md` | 构建流水线：为什么慢、做成了什么、每一项怎么验证的；附录是那边的交接 |
| `ubuntu-diting/docs/KNOWN_ISSUES.md` | 开头一节是 Debian 13 上的已知问题（手机上那份镜像的每一处，全文）；后面是 Ubuntu 线积累下来的 |
| `ubuntu-diting/docs/FIRMWARE.md`、`OWNER_IMAGE.md`、`CAMERA.md`、`AUDIO*.md`、`CN-ADAPTATION.md` | 各个功能在 Ubuntu 线上的结论，Debian 上多半还适用，要重新验 |
| `ubuntu-diting/ci/BUILD.md`、`ci/FFMPEG.md` | 从零构建和 CI 的说明 |
| `ubuntu-diting/release/INSTALL.md` | public 镜像的安装说明 |
