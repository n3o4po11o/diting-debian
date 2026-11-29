# Debian 13 移植进度与交接（2026-11-29）

给接着做的人：新会话，或过几天的机主。要处理的是已知问题，和 Debian 13 上还没验证过的功能
（Wi-Fi、4G/5G 是机主点名的两个）。

先读这一篇，再读 `AGENTS.md`（怎么干活的硬规矩），再读
`ubuntu-diting/docs/KNOWN_ISSUES.md` 开头"Debian 13 with KDE Plasma"那一节（每一条的全文）。
构建流水线本身在 `docs/BUILD_PIPELINE_OPTIMIZATION.md`，它的附录是那边的交接。

时间一律是 UTC（服务器和镜像里的时间）；Mac 的本地时间要加 8 小时。

## 0. 一页摘要

- **迁移本身是通的**：Debian 13（trixie）+ KDE Plasma 6.3.6 的 owner 镜像在机主的手机上跑着，
  内核、固件、USB 网络、SSH、蓝牙、GPU、声卡、传感器这些底层都在。
- **手机上到了哪一步**（2026-11-28 17:53 UTC 起的那次开机）：机主登录进了 Plasma（Wayland）会话；
  **Wi-Fi 连上了**（5 GHz，DHCP、DNS 通，时钟同步）；**蜂窝数据是通的**——ModemManager 在、也在跑，
  不拨号只是因为新镜像里没有 GSM 连接的配置，手工建一条（APN `ctnet`）就自动拨上了。
- **这一轮修了三处。照机主的规矩（2026-11-29：修复先在手机上测试成功，再合并到镜像），三处都是先在手机上
  装上测过，再合进 19:28 UTC 的 owner 镜像（已被 09:30 UTC 那份取代，见下）。手机上现在就有这三处，是手工装的；镜像没刷。**
  - **`diting-voice-call` 每 2 秒崩一次**（Debian 的 PyGObject 3.50 没有 `GLibUnix.signal_add`）：
    打电话的音频路径起不来，38 分钟重启 1042 次、1.4 万行日志，还白耗电。设备包 0.7.41 起修了；
    手机上装上后服务从 18:48 UTC 起 `active (running)`，一直稳。没打过电话。
  - 普通用户 `ping` 不通（`Operation not permitted`）：镜像缺 `linux-sysctl-defaults`
    （`ping_group_range` 在它的 `50-default.conf` 里）。手机上装了同一个包，验证过。
  - **设备包升级的规则**（机主要求：升级要幂等，只有变了的才动，不能有兼容性问题）。以前每次装包都无条件
    重出 initramfs 和 `/boot/diting` 下的启动镜像文件，却一个服务都不重启。0.7.42 起：preinst 记录旧文件的内容，
    postinst 只对内容变了的文件做事——initramfs 的输入变了才重出，systemd/udev 的文件变了才重读，
    正在跑的常驻服务里只有自己的文件变了的重启。手机上真装、模拟变化都测过；`ci/tests.sh` 第 28 节。
- **11-29 白天又做了这几样，照同一条规矩先在手机上装了、测了；机主随后要求重建 owner 镜像：都在 2026-11-29 09:30 UTC 的
  owner 镜像里了（校验 111 项里 110 项过，不过的是已知那条）。镜像还没刷。**
  - **自动旋转**：蓝牙键鼠一连上 kwin 就退出平板模式，屏幕不再自动转。修法是 kwinrc 的 `[Input] TabletMode=on`，
    构建脚本里有了（`/etc/skel/.config/kwinrc` 和已有账户的 kwinrc），手机上手工设过，机主确认连着鼠标也转。
    另一个原因查清了但**没做，机主说先放下**：见下面"没修"里的一条。
  - **物理键盘打中文、接键盘时不弹虚拟键盘**：有外接键盘时 kwin 的输入法换成 fcitx5（拼音，Ctrl+Space 切换，
    没有虚拟键盘），键盘拔掉换回 Maliit。`diting-input-method`（设备包里的用户服务）。注入按键实测 `nihao` 出"你好"；
    设备包 **0.7.43** 装上了手机，重装同一版报 `changed: nothing`。**机主还没用真键盘试过**（手机已经就绪）。
  - **Maliit 自己的中文**：Maliit 带简体拼音（`zh-hans`），但 Debian 默认只启用英文，所以没得切。手机上给机主启用了；
    设备包 **0.7.44** 起默认就是英文 + 简体拼音（一个 GSettings override）。切换：底行 `?123` 右边那个键变成了地球图标，
    **点一下换下一个布局，长按出菜单**（里面有表情）。**机主触摸打中文还没看过。**
  - **那个菜单里的"设置…"**：原来弹 KIO 的错（它去开 Ubuntu Touch 的 `settings://system/language`，这里没人接）。
    设备包 **0.7.45** 起这个地址由我们接：弹一个布局勾选框（`kdialog`），勾完直接生效；启动器里也有"Maliit Keyboard Layouts"。
  - **nvtop 3.4.0**（机主 2026-11-29：Ubuntu 线上能看，要最新的）：本地包，上游 3.4.0 套 Debian 的打包文件交叉编
    （`scripts/build-nvtop.sh`，`make packages`）。比仓库里的 3.2.0 多了 GPU 型号（`FD730`）、当前频率和温度；
    并且按机主的要求（"本地构建 rootfs，把能加的依赖一起编译"）带上高通的 NPU 指标库 `libqcnpuperf`
    （`libqcnpuperf-diting`，同样本地编），于是还能看 NPU：`Qualcomm Hexagon v69 NPU`，频率和 NPU0 %、NPU0 HMX % 两条曲线。
    GPU/NPU 的温度只有 GPU 有（NPU 的温度区在这个内核里叫 `cdsp*`，nvtop 找的是 `nsp*`）；功耗、风扇没有。
    手机上装了 `nvtop 3.4.0-0diting2` + `libqcnpuperf-diting 1.0.1-0diting1` 并实测。
    **带负载验证过（机主点的项）**：让 DSP 固件里高通自带的基准服务跑 dhrystone，NPU 占用率从空闲的 0% 变成 100%、
    频率从 576 MHz 升到 1497 MHz；HVX 卷积时 38%。负载工具按机主的要求做成了本地包 **`diting-npu-tools`**
    （源码 `packages/diting-npu-tools/src/`，`make packages` 和 nvtop 一起出；`diting-npu-bench`、`diting-npu-metrics`）。
    **只能以普通用户运行，不能 sudo**：root 下调用永不返回，还会把 DSP 的进程堵死，连 nvtop 也跟着卡住，要重启 CDSP 才能恢复
    （机主 2026-11-29 用 sudo 跑时踩到，见 DEBUGGING.md）。手机上装了这个包。
  - **GPU 测试程序 `diting-gpu-tools`**（机主 2026-11-29："再补一套"）：`diting-gpu-bench` 无窗口地在 Adreno 上画离屏帧
    （片元着色器做迭代），报告帧率、GPU 自己计的每帧耗时和画面校验值；`diting-gpu-metrics` 打印 GPU 占用率、频率、温度。
    默认 1280×720×1000 次：每帧约 21 毫秒、44 帧/秒、GPU 忙约 90%；负载下频率 220 → 900 MHz，温度几秒内 33 → 59°C 并开始热限流。
    一个坑：循环次数用 uniform 给出时 Mesa 的着色器编译器会把循环消掉（每帧 0.01 毫秒、画面不变），所以次数在启动时编进着色器。
    手机上装了；`make packages` 出包。这个可以用 root 跑（不涉及 FastRPC）。
    **要以普通用户运行，不要 sudo**：root 能打开 `/dev/dma_heap/system`，FastRPC 库用了它 DSP 就加载不了服务，NPU 不出现
    （对照实验坐实的，见 DEBUGGING.md）；程序升级前开的窗口也还是旧的，要重开。**机主确认（2026-11-29）：普通用户运行，GPU 和 NPU 都能看到。**
    **16:44 UTC 的镜像里带上了这四个包**（09:30 那份里没有）。
  - nvtop 读数的限制：这台 DSP 的监控服务只返回两项（核心占用率、频率），所以 `NPU0 HVX %`、`NPU0 HMX %`
    两条曲线永远是 0；`NPU0 mem%` 显示的其实是手机的内存，不是 NPU 的。
  - `ci/tests.sh`：603 项全过（第 17 节多了 nvtop 的构建脚本）。
- **11-29 16 点（UTC；中国已是 11-30 凌晨）：Vulkan**（机主：`vulkaninfo` 报 `Found no drivers!`）。镜像里有加载器 `libvulkan1` 和 `vulkan-tools`，
  没有驱动包 `mesa-vulkan-drivers`——列表里只写了前者，Debian 的 vulkan-tools 不带驱动，构建又不装 recommends。
  手机上 `apt-get install mesa-vulkan-drivers`（25.0.7-2+deb13u1，仓库原版，没打补丁）当场就好：
  `vulkaninfo --summary` 列出 `Turnip Adreno (TM) 730`（Vulkan 1.4.305）和同一个包里的 llvmpipe；
  一个不开窗口的小程序在 GPU 上清屏、拷回，两项各 65536 个像素全对，每帧 0.11 毫秒（llvmpipe 2.77 毫秒），
  内核日志没有新东西。包列表里加了它，verify.sh 和 `ci/tests.sh`（第 31 节，加第 17 节挑包的那几项，共 662 项）跟上。
  顺带修了 verify.sh 里前一天写错的八处检查（三种样子：`t "…" 甲 && 乙` 的后半截跑在 `t` 外面，缺文件时 `set -e`
  直接终止整个校验——在一台没有那两个工具包的镜像上才暴露；两个 grep 共读一个输入，第二个读到空的；
  `in_image` 定义在第一次调用之后）。现在四个辅助函数各是一条命令，第 31 节把它们按 verify.sh 里的原样跑了一遍，
  还禁止再出现那两种写法。另外修了 build-rootfs.sh 挑 nvtop 那几个包的毛病（数文件个数，旧版本留在旁边就变成 6 个，
  于是"要么 4 个要么不要"什么都没装；第一次重建因此没带上它们，而且那一次我漏了公钥参数，那份作废）。
  在 2026-11-29 16:44 UTC 的 owner 镜像里（构建 6 分 45 秒，续跑的树；`ROOTFS_PROFILE=owner make verify`：134 项里 133 项过，
  不过的是已知那条），没刷。
  **机主在会话里自己跑了 `vkcube` 和 `vkmark`（apt 装的带窗口基准测试），都没问题**——窗口系统那一半补上了。
- **11-29 18 点（UTC）：Vulkan 测试程序 `diting-vulkan-test`**（机主："可以写一个测试程序测试 vulkan 吗"）。本地包
  `diting-vulkan-tools`，`make packages` 和 nvtop 那组一起出（着色器是 GLSL，构建时用 glslang 编成 SPIR-V）。
  不开窗口：8 项检查（内存、图像拷贝、清屏、三角形光栅化、纹理采样、compute、时间戳、dma-buf 导出），每项在单独的子进程里，
  崩了只算那一项 FAIL；`info` 列驱动能力（队列、内存类型、格式能做什么、扩展、dma-buf）；`bench` 和 `diting-gpu-bench`
  同一负载，两条路可比。手机上（`dpkg -i`）：Adreno 8 项全过，bench 21.2 毫秒/帧、46 帧/秒（GLES 是 21、35–44）；
  llvmpipe 上 compute 那项是它自己的非法指令崩溃（LLVM 19.1.7 给这颗 CPU 生成的代码），其余 7 项过。
  为此 builder 镜像加了 `libvulkan-dev` 和 `glslang-tools`（已重建），`ci/tests.sh` 用真实头文件编它、编它的着色器，
  共 714 项全过。在 2026-11-29 18:11 UTC 的 owner 镜像里（构建 6 分 48 秒，续跑的树；`ROOTFS_PROFILE=owner make verify`：
  141 项里 140 项过，不过的是已知那条），没刷。
- **11-29 夜里到 11-30（UTC）：4K 视频掉帧、音画不同步——查了大半，机主叫停，现场记在这里。**
  机主报 mpv、Chromium、Firefox 播一段 4K VP9 都掉帧；换成 OpenGL 后 mpv 看着平滑了，但**声音仍在画面之前**，
  机主要求从源头查（多个程序同一个问题）。查到的：
  - **不是解码器**：Debian 的 ffmpeg 走 VA-API 解 20 秒的 4K 画面只要 3.1 秒、CPU 1.2 秒。打开驱动的调试输出
    （`IRIS_VAAPI_DEBUG=1`）逐帧看，371 帧**没有任何拷贝**，每帧都是解码器的缓冲直接交出去的。
  - **每个播放器内部都认为自己是同步的**：mpv 的 av 是 +0.0002 秒、0 丢帧、0 迟到（硬解、软解、走 PipeWire、
    绕开 PipeWire 直出 ALSA 都这样）；Chromium 用调试接口读，窗口和全屏、60 和 120 Hz 下都是 0 丢帧、
    每帧在它该显示的时刻前后不到一帧。**而机主看到的是声音领先约 100 毫秒**（用 mpv 的 `--audio-delay`
    试出来的）。
  - 所以问题在"播放器之后"：要么是**那个文件本身**音画没对齐，要么是手机上画面上屏晚了约 100 毫秒。
    分辨的办法是手机上的测试片 `/home/debian/synctest.mp4`（每秒一次白屏加一声哔声，文件里精确对齐）：
    播过两遍，机主还没说看到什么。**这是下次的第一步。**
  - 我中途判断错过一次：读驱动源码时把"解码帧每帧都经 CPU 拷贝"当成了根因，还据此给 `qcom-va-driver` 打开了
    GPU 拷贝（编出了 0diting8，装在手机上）。调试输出证明那个拷贝不在播放路径上（只影响编码前导出的表面），
    0diting8 对播放没有影响。相关文档已撤回，包的改动留在工作区没提交。
  - 另一件事（待查）：mpv 默认的 Vulkan 渲染在这台手机上 GPU 占用 65–99%、帧迟到、撕裂；OpenGL 路径 40–60%。
  - 手机上的权宜配置：设备包 0.7.46（没进仓库）带的 `/etc/mpv/mpv.conf`（mpv 硬解 + OpenGL）。机主不认它是修法，去留待定。
  全部的数据和下一步在 `ubuntu-diting/docs/KNOWN_ISSUES.md`（"A 4K film"那一条），方法在 DEBUGGING.md，
  脚本和手机上的日志在 Mac 的 `output/av-20261129/`。
- **没修、原因清楚的**：
  - `diting-audiopd` 每次开机失败，不是时序：ADSP 的 FastRPC 只有 3 个会话，`diting-rootpd` 占 2 个，
    audiopd 拿到第 3 个，第二个 open 就 `No session available`。
  - 新镜像没有 GSM 连接的配置（所以不自动拨），也没有 `/etc/diting/modem-mode`（网络模式回落到"2G 优先"，
    这次开机掉过一次注册）。两条都是每台手机自己的设置，后者要机主在 Cellular Settings 里设。
  - **转屏的第二个原因**（11-29 查清，**机主说先放下**）：`iio-sensor-proxy` 只在有人"认领"加速度计时才出读数，
    认领跟着发起它的 D-Bus 连接生死；kwin 只在自己启动时认领一次，`iio-sensor-proxy` 一重启就再没人认领，
    屏幕直到下次登录才转。**会话里不要重启 `iio-sensor-proxy`**（那天是代理为了查第一个原因重启的）。
    做法和坑都记在 KNOWN_ISSUES 的转屏那一条里（`monitor-sensor` 常驻认领；认领来得太早会让代理一直不出读数）。
    手机上现在只有一个本次开机有效的临时单元在认领，重启后就没有了。
- **11-30 凌晨（UTC 11-29 21:24–22:10）：RustDesk 在 Debian 13 上跑通了真实会话**（机主：“在 Debian 下处理 RustDesk”；
  随后定了 **RustDesk 不进镜像**，只留在手机上）。手机上装的是官方 `rustdesk-1.5.3-aarch64.deb`，开机自启、
  没有密码、IP 直连关着。Mac 当控制端：画面通，编码器是 `h264_vaapi`（iris 视频核，2712×1220），Mac 端 VideoToolbox 解；
  鼠标经 uinput 通；第二次连接不弹授权框（portal 0.7 秒把流交回来），连接管理窗口活着时声音服务也起来了。
  **三个毛病**：会话期间手机本地非常卡（机主确认断开会话立刻恢复；CPU、GPU 都没满，原因没有坐实）；
  转屏之后画面定格；第一次连接要在 6 秒内点授权（绕法：连接前 `sudo systemctl restart rustdesk`，授权过一次就没事了）。
  没验的：键盘、声音、重启之后授权令牌还灵不灵。全文在 KNOWN_ISSUES 的 RustDesk 条目和 `docs/VIDEO_ENCODE.md` 12.10。
- **没复现、要机主的信息的**：Chromium 里 YouTube 4K 视频音画不同步（机主 11-29 报的；后来本地文件也这样，
  合并在上面"4K 视频掉帧、音画不同步"那一条里查）。窗口里测的 40 秒
  没问题（978 帧零丢帧，画面落后音频 12–43 毫秒），全屏横屏和长时间播放没测。四个问题（全屏还是窗口、
  一开始就不同步还是播一会儿才不同步、是卡顿跳帧还是平滑但滞后、Chromium 还是 Firefox）记在 KNOWN_ISSUES 里，等机主答。
- **没验证的**：声音播放、摄像头拍照、视频硬解、挂起/唤醒、触摸、Cellular Settings 应用、电话和短信。
- 分支 `debian13`，**没有推送**，没有上游。本轮的改动 2026-11-29 夜里分五个提交提交了（见 §1「代码」），工作区干净。
  `ci/tests.sh`：每个提交的树各跑一遍，全过，末尾 635 项（见 §1「测试」）。
- 规矩里最新的一条：**release 不要轻易重建，默认只重建 owner**（`make owner-release`）；
  刷手机要机主明确要求。

## 1. 现在在哪

### 代码

| 项 | 状态 |
| --- | --- |
| 本地仓库 | `/Users/f/work/redmi-k50ultra/diting-ubuntu`，分支 `debian13` |
| 提交 | 都只在本地（没推 GitHub），没有上游。`c08b522` 之后是 2026-11-29 夜里（本地时间）的五个提交，一个题目一个：
  `3845b9a` 设备包 0.7.42（`diting-voice-call` 在 Debian 13 上起得来、升级只对变了的文件做事、`linux-sysctl-defaults`）；
  `8b7ae28` 转屏的 `TabletMode=on`；`a4b5514` 设备包 0.7.45（输入法按外接键盘切换、Maliit 的中文和"设置…"）；
  `7f35c95` nvtop 3.4.0 + `libqcnpuperf` + `diting-npu-tools` + `diting-gpu-tools`；最后一个是文档（本文件、`KNOWN_ISSUES.md`、`DEBUGGING.md`）。
  2026-11-29 16 点（UTC）又提交了一个：Vulkan 的驱动包进镜像的列表，verify.sh 四处检查的修正和
  build-rootfs.sh 挑 nvtop 那几个包的修正，文档；2026-11-29 18 点（UTC）又一个：`diting-vulkan-tools`（测试程序
  `diting-vulkan-test`）、builder 镜像的两个包、文档（同样写不了它自己的哈希）。工作区干净 |
| 工作区里没提交的（本地和服务器检出相同） | `packages/qcom-va-driver/`（`rules`：`-Dgpu_copy=enabled`；`control`：Build-Depends 加 `libegl-dev`、`libgles-dev`、`libgbm-dev`、`libavcodec-dev`、`libavutil-dev`；`changelog`：0diting8）、`ci/tests.sh` 和 `scripts/verify.sh` 里对应的检查。包在服务器上编得出来（21 秒），装在手机上；对播放没有影响，对编码的作用没量过，`ci/tests.sh` 没在这个树上跑过。提交前：量编码、跑测试 |
| 服务器检出 | `mt8788-build:~/k50ultra/diting-ubuntu-debian13/`，文件和本地工作区相同（rsync 过）；提交历史有没有跟到 `c08b522` 本轮没核对，
  这六个提交只在本地的 git 里（rsync 不送 `.git`），要按 AGENTS.md §3.4 推旁支再快进才跟得上，本轮没做 |
| 测试 | `ci/tests.sh`：2026-11-29 夜里（本地时间）把每个提交的树导出到服务器的临时目录，各跑一遍，全过：509、513、558、635 项；
  2026-11-29 16 点（UTC）之后 714 项（第 31 节：Vulkan 的驱动、verify.sh 的辅助函数；第 17 节挑包和新包的几项；
  第 32 节：`diting-vulkan-test` 用真实头文件编译、着色器用 glslang 编译、在没有驱动的构建机上运行），全过。偶发的两条：
  第 7 节"取消构建" 11 轮里有 1 轮驱动退出码是 2 而不是 130（重跑就过，原因没查到，那次的输出没留下）；
  第 16 节 `lib.sh` 的 `stamp` 那条按秒计时的测试以前时好时坏 |

### 镜像和包

| 位置 | 是什么 |
| --- | --- |
| 服务器 `output/owner/` | **最新**的 owner 镜像（**2026-11-29 18:11 UTC**，构建 6 分 48 秒，续跑的树）：16:44 那份加上 `diting-vulkan-tools 0.1-1`（`/usr/bin/diting-vulkan-test`）；设备包仍是 0.7.45，登录公钥是 `output/owner-ssh/owner.pub`（镜像里的 `authorized_keys` 和它的哈希相同）。`ROOTFS_PROFILE=owner make verify`：141 项里 140 项过，不过的那条是已知的（`kernel.lock commit matches tag in checkout`，内核树不在这个检出里）。**还没上过手机** |
| 16:44 UTC 的 owner 镜像 | `mesa-vulkan-drivers` 和四个本地包（nvtop 3.4.0、libqcnpuperf-diting、diting-npu-tools、diting-gpu-tools）；没有 `diting-vulkan-tools`。校验 134 项里 133 项过。没上过手机；副本在 Mac `ubuntu-diting/output/owner-20261129-vulkan/` |
| Mac `ubuntu-diting/output/owner-20261129-fixes/owner/` | 19:28 UTC 那份的副本，带校验和（被取代） |
| Mac `ubuntu-diting/output/owner-20261129-vulkan-tools/` | **最新那份的副本**（`owner/`：boot.img、vendor_boot.img、rootfs.img、BUILD-INFO、PACKAGES.tsv；`SHA256SUMS` 是服务器上算的，取回来逐个核对过），构建、新旧镜像的校验、出包、测试的日志在 `logs/` |
| Mac `ubuntu-diting/output/owner-20261129-vulkan/` | 16:44 那份的副本，带校验和（被上一行取代） |
| Mac `ubuntu-diting/output/vulkan-20261129/` | Vulkan 的验证：`diting-vulkan-tools_0.1-1_arm64.deb` 和出包日志；最早的验证程序 `vulkan-smoke.c` 和它的二进制；手机上的输出（`phone-vulkan.log`、`phone-vulkan-tools.log`） |
| 09:30 UTC 的 owner 镜像 | 设备包 0.7.45、`fcitx5-pinyin`、`TabletMode=on`、`linux-sysctl-defaults`；没有 Vulkan 驱动，也没有那四个本地包。`ROOTFS_PROFILE=owner make verify`（修好 verify.sh 之后在它上面跑）：120 项过、14 项不过，不过的是它没有的那些和已知那条。**没上过手机**。副本在 Mac `ubuntu-diting/output/owner-20261129-input-method/`，另有设备包 0.7.43–0.7.45 的 deb 和那几轮的日志 |
| Mac `ubuntu-diting/output/owner-20261129-wifi/owner/` | 17:33 UTC 的 owner 镜像的副本，带校验和。**手机上刷的就是它** |
| 服务器 `output/release/ubuntu-diting-20261128/` 和同名 `.tar.xz` | 11-28 白天的 public 归档，**旧的**：没有之后的任何一处修复。按规矩没有重建 |
| Mac `ubuntu-diting/output/owner-20261129-debian/owner/` | 17:07 UTC 的 owner 镜像（`debian`，没有 wpasupplicant），被上一行取代 |
| Mac `ubuntu-diting/output/owner-20261129/owner/` | 11-28 16:05 UTC 的 owner 镜像（用户还是 `ubuntu`） |
| Mac `ubuntu-diting/output/release-20261128/` | 11-28 的 public 和 owner 整套、日志、本地包 |

### 手机上是什么

**现在（2026-11-29 21:2x UTC）**：机主 11-29 自己刷了 **2026-11-29 18:11 UTC 的 owner 镜像**，之后关过一次机、又开机，
现在开着，走 Wi-Fi 连得上（`debian@192.168.61.196`；USB 线没接）。之后在手机上装的、建的、改的，重刷就没了：

- NetworkManager 连接 `cellular`（APN `ctnet`，自动连接）：干净镜像没有连接配置，所以新刷后要建一次，之后开机自己拨。
  `/etc/diting/modem-mode` 没有，网络模式回落成"2G 优先"，要机主在 Cellular Settings 里设。
- `qcom-va-driver` **0diting8**（开着 GPU 拷贝的构建，没进仓库；对播放没有影响）。
- 设备包 **0.7.46**（没进仓库的构建）：比 0.7.45 只多一个 `/etc/mpv/mpv.conf`（`hwdec=auto-safe`、`gpu-api=opengl`），
  mpv 的权宜配置，去留待机主定。
- `mesa-vulkan-drivers` 镜像里有；`vkmark` 刷新镜像后没了（机主测 vkcube、vkmark 是在上一份镜像上）。
- `/home/debian/synctest.mp4`：音画同步的测试片（每秒一次白屏加一声哔声），留着给下次用。
- 屏幕刷新率：测的时候切到过 60 Hz，**已经换回 120 Hz**。
- `/tmp` 下的测量脚本和日志（mpv-compare.sh、crav.py 等）重启即无；副本在 Mac 的 `output/av-20261129/`。

**下面是上一份镜像（17:33 UTC，11-28 20:33 UTC 起的开机）时的记录，留着作历史：**

连接：USB `debian@172.16.42.1`，或者 Wi-Fi 上 **`debian@192.168.61.196`**（重启后机主连的是 Wi-Fi），
都是 `ssh -i ~/.ssh/diting_debug_key`。下面先写重启之后的变化，再留着重启之前那份记录。

- **重启之后在手机上做的（都没刷分区）**：
  - `device-xiaomi-diting` **0.7.45**（`dpkg -i`，从 0.7.42 升上来）：多了 `diting-input-method`（用户服务，
    已启用；升级后从下次登录起自己启动，当前会话里是手工启动的）。
  - `apt-get install`：`fcitx5` 5.1.12 和 `fcitx5-pinyin` 5.1.8（以及它们带进来的 `fcitx5-chinese-addons-*`、
    `fcitx5-table`、pinyinhelper、punctuation）。
  - `apt-get install mesa-vulkan-drivers`（2026-11-29 16:1x UTC，25.0.7-2+deb13u1）：Vulkan 驱动。
  - `apt-get install vkmark`（17:54 UTC，2025.01-1）：带窗口的 Vulkan 基准测试，机主要在 GUI 里自己测时装的；
    镜像的包列表里没有它。
  - `dpkg -i diting-vulkan-tools_0.1-1_arm64.deb`（18:0x UTC）：`/usr/bin/diting-vulkan-test`，8 项检查全过。
    先前放在 `/usr/local/bin` 的临时副本已删；`/tmp/vulkan-smoke` 是最早的验证程序（源码在 Mac 的
    `output/vulkan-20261129/`），重启就没有了。
  - Maliit 启用了英文 + 简体拼音（会话里的 gsettings 值）；底行 `?123` 右边的键点一下切布局、长按出菜单。
  - kwinrc：`[Input] TabletMode=on`；`[Wayland] InputMethod` 由 `diting-input-method` 按有没有键盘在
    fcitx5 和 Maliit 之间换。机主的 B.O.W 蓝牙键鼠（`73:17:11:15:00:19`）连着的时候是 fcitx5。
  - 一个本次开机有效的临时单元 `diting-sensor-claim-run.service`（`monitor-sensor --accel`）在认领加速度计，重启即消失。
  - 装测试工具 `ydotool` 又卸掉了；它建议把用户加进 `input` 组，没加。
  - 2026-11-29 21:24 UTC：`apt-get install ./rustdesk-1.5.3-aarch64.deb`（官方包，连同 6 个小依赖）。测试用的临时密码、
    IP 直连和调试用的 drop-in 都已撤掉，现在是开机自启、无密码、直连关；RustDesk 的授权令牌留在
    `~/.config/rustdesk/RustDesk_local.toml` 和权限库里（见 §3 第 11 条）；deb 在 `~/rustdesk-dl/`。
- **下面是重启之前（17:53 UTC 那次开机）的记录，包的版本已被上面的取代**：

- **17:33 UTC 的 owner 镜像**（`BUILD_DATE=2026-11-28T17:32:53Z`）：登录用户 **`debian`**，带 `wpasupplicant`。
  连接：Mac 先在 USB 网卡上手动设 172.16.42.2（手机不发地址，这是设计），然后
  `ssh -i ~/.ssh/diting_debug_key debian@172.16.42.1`。
- **之后在手机上手工装了两个包，都留着**（没刷分区）：
  - `device-xiaomi-diting 0.7.42`（`dpkg -i`）：`diting-voice-call` 的修复和升级的规则。
  - `linux-sysctl-defaults 4.12.1`（`apt-get install`）：普通用户的 `ping`，重启后也管用。
- 机主在开机 350 秒左右登录进 Plasma（Wayland）会话，之后会话一直在：`kwin_wayland`、`plasmashell`、
  `maliit-keyboard`、PipeWire 1.4.2（sink、source 都在）。`kwinoutputconfig.json`：DSI-1 1220×2712 @60 Hz，
  缩放 1.5，不旋转。登录后 `plasma-discover` 段错误过一次，没查。
- Wi-Fi：`fc_5G`，5 GHz 信道 161，信号 72，DHCP + DNS 通。时钟在开机 547 秒同步（Debian 的 NTP 池三个
  服务器都超时，`ntp.aliyun.com` 应答的）；**在那之前手机时钟慢 18 分 56 秒**，读那段时间的日志按开机秒数算。
- 蜂窝：手工建的连接 `cellular`（GSM，APN `ctnet`，`autoconnect-retries 1`，自动连接）**留在手机上了**：
  数据通（IPv4 + IPv6），默认路由 metric 700，排在 Wi-Fi（600）后面。`/etc/diting/modem-mode` 不存在。
- `systemctl --failed` 里只有 `diting-audiopd.service`。`diting-voice-call.service` 现在是 `active (running)`；
  它出问题时也不在 `--failed` 里（一直是 `activating (auto-restart)`），要看它用 `systemctl status diting-voice-call`。
- 蓝牙 hci0 已起，地址 `96:D3:31:49:57:72`。传感器：`iio-sensor-proxy` 报方向 `normal`。摄像头：
  `cam -l` 列出两个后摄。`vainfo` 能打开驱动、列出 H.264 的解码和编码 profile（没解码）。
- 分区、内核、模块都没动。删过一个 coredump（我在手机上跑 `plasmashell --version` 弄出来的）。
  装设备包时 `/boot` 下的 initramfs 和 `/boot/diting` 的两个启动镜像文件被重出过几次（只是文件，没写分区）。

## 2. 迁移进度，按功能

"编了/起得来"的意思是：包在 Debian 13 上编出来了、服务是 active，但没有在手机上用过。

| 功能 | 状态 | 说明 |
| --- | --- | --- |
| 内核 | 已验证 | 和 Ubuntu 线同一个内核 7.2.10-diting，在 Debian 13 的 chroot 里交叉编出。手机上连续启动多次；这次开机的内核日志里没有 oops、hung task、存储和 GPU 错误 |
| 首次启动的固件提取 | 已验证 | `diting-firmware-setup` 0.1.5：读分区、编包、安装、重启，82 秒 |
| USB 网络（NCM）+ SSH | 已验证 | 手机 172.16.42.1，Mac 手动 172.16.42.2 |
| 显示、触摸、按键 | 起得来，转屏修了一半 | 会话跑着，屏是 1220×2712、缩放 1.5。自动旋转：`TabletMode=on` 之后连着鼠标也转（机主确认）；`iio-sensor-proxy` 重启后会停，原因查清、没做，见 §3。触摸、电源键没细看 |
| **输入法：物理键盘打中文、虚拟键盘** | **已验证（手机上，注入的按键）；机主用真键盘确认待做** | 有外接键盘 → fcitx5（拼音，Ctrl+Space 切换），没有 → Maliit；`diting-input-method` 用户服务，设备包 0.7.43。实测 `nihao` 出"你好"；切换单向约 2 秒 |
| 登录界面（sddm） | 已验证 | 机主从它登录进去了。`breeze-diting` 的键盘用没用上没问 |
| **Plasma 桌面会话** | **起得来，没细看** | 登录后一个多小时一直在。`plasma-discover` 崩过一次。缩放合不合适、触摸、Maliit 键盘、息屏、锁屏都没看 |
| Wi-Fi | **已验证** | 扫描、连接 5 GHz、DHCP、DNS、时钟同步。没装 `wireless-regdb`（同 Ubuntu 线） |
| 蜂窝：基带、注册 | 已验证 | 注册在 CHN-CT 的 LTE（信号 81–84），ModemManager 1.24.0（diting3，md5 对得上）。没有 modem-mode 时掉过一次注册 |
| **蜂窝：数据** | **已验证（手工建的连接）** | 通：IPv4 + IPv6，16 MB 用了 2.7 秒，6 分钟没掉线，看门狗没动作。新镜像不带连接的配置，所以不自动拨 |
| Cellular Settings 应用 | 编了 | 0.1.1（Rust，交叉编的）。没在 Plasma 上打开过 |
| 电话、短信（GNOME Calls、Chatty） | 起得来一半 | `diting-voice-call` 起得来了（修了，手机上在跑）；`diting-audiopd` 起不来（电话的回声和降噪模块）。没打过电话，短信没试 |
| 设备包的升级（`dpkg -i` 新版） | **已验证（手机上）** | 0.7.42 起：只对内容变了的文件做事，见 §3。dpkg 自己每次安装都会把包里的文件重写一遍（内容不变） |
| 蓝牙 | 起得来 | hci0 UP，地址由 `diting-bt-setup` 设好。配对、音频没试 |
| GPU | 起得来 | 同前（`a730_sqe.fw`、`card1-DSI-1`）。Plasma 会话在它上面跑着 |
| 音频 | 起得来，没听 | PipeWire 1.4.2 有 sink 和 source；`diting-audio-mixer`、`diting-speaker-protection` 是 active；`diting-audiopd` 失败。**没放过声音** |
| 摄像头 | 列得出 | `cam -l`：两个后摄（`s5k4h7`、`s5khm6`，简单流水线，未标定）。没拍 |
| 传感器 | 起得来 | `iio-sensor-proxy`、`diting-sensors` 是 active。读数只看了方向（`normal`） |
| 视频编解码（iris） | **硬解实测通；播放的音画同步有问题，在查** | Debian 的 ffmpeg 走 VA-API 解 4K VP9：20 秒的画面 3.1 秒解完，CPU 1.2 秒（软解要 36.6 秒）。驱动交帧不经过拷贝（调试输出逐帧看过）。但播放器播 4K 时机主看到掉帧和声音领先约 100 毫秒，原因没查完，见 KNOWN_ISSUES "A 4K film" |
| 时间同步 | 已验证 | Wi-Fi 上同步了。Debian 的 NTP 池没应答，`ntp.aliyun.com` 应答 |
| 普通用户的 `ping` | **已验证（手机上装的包）** | 缺 `linux-sysctl-defaults`；装上就通 |
| 挂起、唤醒、自动亮屏 | 没做 | `diting-always-online` 是 enabled/active（所以不会自动挂起）。`diting-resuspend` 在 Plasma 下的行为没看过 |
| GPU、NPU 监控（nvtop） | **已验证（手机上装的本地包）** | nvtop 3.4.0 + libqcnpuperf-diting：GPU `FD730` 的当前频率和温度；NPU `Hexagon v69` 的频率和核心占用曲线，带负载验证过（0% → 100%，576 → 1497 MHz）；HVX/HMX 曲线这台 DSP 不提供，功耗、风扇没有。09:30 UTC 的镜像里还没有，下次重建带上 |
| Vulkan（Turnip） | **已验证**（机主在会话里跑过 `vkcube` 和 `vkmark`；测试程序 8 项全过） | 镜像里有 `vulkan-tools` 没有 `mesa-vulkan-drivers`，所以 `vulkaninfo` 报 "Found no drivers!"（机主，2026-11-29 16:05 UTC）。装上仓库的 `mesa-vulkan-drivers` 25.0.7-2+deb13u1 即好：`Turnip Adreno (TM) 730`，Vulkan 1.4.305，另有一个 llvmpipe 软件设备；不开窗口的清屏、拷回测试 65536 个像素全对，0.11 毫秒/帧（llvmpipe 2.77）。包列表里加了，2026-11-29 16:44 UTC 的镜像里带上 |
| 浏览器的硬件解码 | **硬解实测通；音画不同步在查** | Chromium（Debian 的包）播 YouTube 4K VP9 走 `VaapiVideoDecoder`：窗口里 40 秒 978 帧零丢帧。机主报音画不同步，没复现，四个问题等机主答（§3）。Firefox 是 Mozilla 的包，没测 |
| 远程桌面（RustDesk） | **真实会话通，有三个毛病** | 手机上装的官方 1.5.3（机主定了不进镜像）。画面 + `h264_vaapi` 硬件编码，Mac 端 VideoToolbox 解；鼠标经 uinput 通；第二次连接不弹框。会话期间手机本地很卡（原因没坐实）、转屏后画面定格、第一次连接要在 6 秒内点授权。键盘、声音、重启后的令牌没验。KNOWN_ISSUES 的 RustDesk 条目、`docs/VIDEO_ENCODE.md` 12.10 |
| Waydroid、WINE/Box64 | 没做 | 文档在仓库里，都是 Ubuntu 线上的；Debian 上没碰 |
| 构建流水线 | 已验证 | 本地包交叉构建、指纹缓存、`make release` 出两个镜像。见 `docs/BUILD_PIPELINE_OPTIMIZATION.md` |

## 3. 已知问题，和从哪儿下手

每一条的全文在 `ubuntu-diting/docs/KNOWN_ISSUES.md` 开头那一节，这里只写原因和第一步。
那次开机的内核日志逐条怎么看，也在那一节的最后一条。

### 要修的

0. **4K 视频的音画不同步：先看测试片**（机主 11-30 说"暂时不处理了"，停在这里）。在手机上播
   `/home/debian/synctest.mp4`（每秒一次白屏加一声哔声，文件里精确对齐）：
   - 哔声和白屏同时 → 手机是同步的，是那个 4K 文件本身音画差约 100 毫秒；再拿一两个别的视频确认一下就能收。
   - 哔声先于白屏 → 是手机的问题：先用 mpv 的 `--audio-delay=+0.040/+0.080/+0.120` 在测试片上量出大小，
     然后把"声音出来的真实时刻"（手机自己的麦克风录哔声，对照送进声卡的时间）和"画面真正上屏的时刻"
     （Wayland 的呈现反馈，或用另一台设备拍屏幕）分开量，定位是声音早了还是画面晚了。
   - Firefox 从没量过（它实际用没用上硬解不知道）；mpv 默认的 Vulkan 路径为什么 GPU 65–99% 也没查。
   - 工作区里有 `qcom-va-driver` 的未提交改动（见 §1「代码」）：补了 `libavcodec-dev`、`libavutil-dev` 两个
     构建依赖（没它们这台服务器编不出这个包，这一条是对的），并打开了 `gpu_copy`（对播放无影响，对编码的作用
     没量过）。提交前要在服务器上跑一遍 `ci/tests.sh`，这一轮两次都被打断没跑成。
1. **手机上是 2026-11-29 18:11 UTC 的 owner 镜像**（机主 11-29 自己刷的）。刷后看过的：固件提取和重启正常；
   Vulkan 能用（`vulkaninfo` 认出 Turnip，机主在上一份镜像上跑过 `vkcube`、`vkmark`，`diting-vulkan-test` 8 项全过）；
   蜂窝要手工建连接才拨（已建，见上）。还没看的（刷之前手机上一样都有，是手工装的；刷是为了让干净的镜像从一开始就带着它们）：
   - `systemctl status diting-voice-call`：开机后就是 `active (running)`，日志里一行 `waiting for calls`。
   - 普通用户 `ping 223.5.5.5`：通（`/proc/sys/net/ipv4/ping_group_range` 是 `0 2147483647`）。
   - 开机后蜂窝自己拨上：连接 `cellular` 已建（11-29），开机一分钟左右自己拨上；重刷新镜像后要再建一次
     （`sudo nmcli con add type gsm ifname '*' con-name cellular apn ctnet connection.autoconnect-retries 1`）。
   - 设备包：镜像里是 0.7.45；手机上现在是没进仓库的 0.7.46（见上）。
   - 登录后 `systemctl --user is-active diting-input-method` 是 active；连上键盘 kwin 换成 fcitx5，拔掉换回 Maliit。
   - Maliit 底行 `?123` 右边的键是地球图标，点一下切到拼音。
   - 连着蓝牙鼠标，转一下手机，屏幕跟着转。
   - 以普通用户跑 `nvtop`：GPU（`FD730`）和 NPU 都在；`diting-npu-bench`、`diting-gpu-bench` 在 `/usr/bin`。
   - `vulkaninfo --summary` 第一项是 `Turnip Adreno (TM) 730`；会话里 `vkcube --c 120` 转一个方块，120 帧后自己关。
   - `diting-vulkan-test`：8 项全过；`diting-vulkan-test bench 10` 约 21 毫秒/帧。
2. **`diting-audiopd.service`：ADSP 的 FastRPC 会话不够两个 daemon 分。** 开机失败，启动后手工重启
   同样失败，每次内核报三条 `No session available`。ADSP 的 FastRPC 节点只有 `compute-cb@3`、`@4`、`@5`
   三个会话；`diting-rootpd` 占两个（`/dev/fastrpc-adsp` 上两个描述符），audiopd 的第一个 open
   （`createstaticpd:audiopd`）拿到第三个，第二个 open 就没有了。Ubuntu 线上同样的两个单元在冷启动能把
   声音带起来（`docs/AUDIO-SPF.md`），差别在哪不知道。第一步（会停掉手机上正在跑的 daemon，要机主点头）：
   停 `diting-rootpd`、再起 `diting-audiopd`，看各要几个会话。候选的修法：设备树里给 ADSP 加 compute-cb，
   或者 audio PD 起来以后才跑 rootpd。PipeWire 的 sink 和 source 不依赖它。
3. **新镜像的蜂窝缺两条每台手机自己的设置**，所以不自动拨、网络模式也不对：
   - GSM 连接的配置。手工建的一条已经留在机主的手机上（`cellular`，APN `ctnet`），数据通。
     机主定了（2026-11-29）：**镜像不带默认的蜂窝连接**，每台手机自己设。
   - `/etc/diting/modem-mode`。机主在 Ubuntu 线上的值在 `docs/CN-ADAPTATION.md`；在 Plasma 上该由
     Cellular Settings 写，那个应用还没在 Plasma 上打开过。没有它时这次开机掉过一次注册。
   - **APN 其实在基带里，连接里不写也能拨**（2026-11-28 在手机上试的）。基带自己的配置里存着初始 EPS 承载用的那条
     profile（`ctnet`，连用户名和密码），ModemManager 读得到（`InitialEpsBearerSettings`、`mmcli -b 0`），跟 rootfs 无关，
     重刷系统也在。没有任何东西拿它去建连接；但连接里不写 APN 时，基带就用它：手工建了一条不写 APN 的连接，2 秒拨通，
     IPv4 + IPv6 都有。所以镜像可以带一条**不写 APN** 的默认连接：不含机主的运营商，每台基带用自己存的 APN 拨，
     基带里没有的再在 Cellular Settings 里填。只在电信这张卡上试过一次，没跨过重启和挂起。
4. **电话没打过。** `diting-voice-call` 起来了，但一条电话都没打过；有没有声音取决于上面第 2、3 条。
5. **声音没放过。** 内核日志里 `soundwire … clock stop deprepare wait failed:-110` 和
   `cs35l41 … Legacy support not available` 出现在声卡挂起和交接的时候，我认为无害，但没人放过声音。
   第一步：放一段音乐，看 `wpctl status` 和 `dmesg` 的末尾。
6. **桌面登录过一次，没细看。** 没看的：屏的缩放（现在是 1.5）和方向合不合适、触摸、Maliit 键盘、
   按电源键和闲置后会不会正常息屏/唤醒。`plasma-discover` 在登录后段错误过一次，没查。
7. **自动旋转：第二个原因查清了，机主说先放下**（2026-11-29）。`iio-sensor-proxy` 只在有人认领加速度计时才出读数，
   认领跟着 D-Bus 连接生死；kwin 只在启动时认领一次，`iio-sensor-proxy` 一重启（那天是代理重启的）就再没人认领，
   屏幕直到下次登录才转。**会话里不要重启 `iio-sensor-proxy`。** 做法是让 `monitor-sensor --accel` 常驻认领，但必须等
   代理打开传感器之后才认领（早到的认领会让代理一直不出读数），也不能把代理提前拉起来；细节在 KNOWN_ISSUES 的转屏条目里。
   重启手机后转屏会正常，直到下一次有人重启 `iio-sensor-proxy`。
8. **YouTube 4K 音画不同步**（机主 2026-11-29 报的，Chromium，VP9 硬解）：没复现。要机主先答四个问题（全屏还是窗口、
   一开始就不同步还是播一会儿才不同步、卡顿跳帧还是平滑但滞后、Chromium 还是 Firefox），再按那个条件测。
   测量结果和测法在 KNOWN_ISSUES 的"YouTube in Chromium"条目里。
9. **输入法等机主确认**：连上蓝牙键盘，Ctrl+Space 切到拼音打几个字；不连键盘时 Maliit 底行 `?123` 右边那个键
   （启用了两种布局后是地球图标）点一下切到拼音，长按出菜单。要改默认（比如默认就是拼音、换触发键、皮肤），
   用 `fcitx5-config-qt`（镜像里没装，`apt-get install` 就有）或改 `~/.config/fcitx5/profile`；Maliit 的布局是
   `gsettings set org.maliit.keyboard.maliit enabled-languages "['en', 'zh-hant']"` 这样改。
10. **内核日志里其余的"报错"都不是缺陷**：`adreno … dummy regulator`、`fb0 … not in virtual address
   space`、上游声卡驱动的告警、`Timed out. Forcing sync_state()` 等。
   `failed to load regulatory.db` 是真的缺 `wireless-regdb`（同 Ubuntu 线），Wi-Fi 不受影响；要补就加进包列表。
11. **RustDesk 的三个毛病**（2026-11-30，全文在 KNOWN_ISSUES 的 RustDesk 条目和 `docs/VIDEO_ENCODE.md` 12.10）：
    - 会话期间手机本地非常卡，断开立刻恢复。已排除 CPU 和 GPU 算力（整机 95% 空闲；GPU 钉在最低的 220 MHz，
      定到 862 MHz 抓屏帧率不变）；KWin 主线程在逐秒采样里几乎全在睡。下一步该量的是 KWin 的出帧节奏
      （有会话和没有会话各一次），再决定是去动 KWin 的抓屏路径，还是换一条要 DMA-BUF 的路（KRdp）。
    - 转屏之后 KWin 的流协商失败、画面定格：会话期间别转手机；要治的话得让 RustDesk 重建流，或者会话期间锁住自动旋转。
    - 第一次连接的 6 秒：RustDesk 自己的机制，授权过一次之后不再出现。手机上的授权令牌已经存下，**所以 RustDesk
      以后连这台手机不再弹框**，直到在系统设置的“权限”里撤销。
    - 还没验的：键盘输入、声音、重启之后的令牌、锁屏或灭屏时连接。要再连：手机上 RustDesk 窗口里设密码；
      按 IP 连要先 `sudo rustdesk --option direct-server Y`。

### 已经修了的（都提交了；手机上手工装了，也在 09:30 UTC 的 owner 镜像里，那份还没刷；nvtop 和两个测试工具包是那之后编的，不在那份镜像里）

- **`diting-voice-call`**：import 在 PyGObject 3.50 上回落到 `GLib.unix_signal_add`；单元加了启动限流
  （两分钟十次之后停在 failed，看得见）。设备包 0.7.41 起。手机上 18:48 UTC 起在跑。没打过电话。
- **普通用户的 `ping`**：`linux-sysctl-defaults` 加进了包列表。它那个文件也把 Debian 其余的内核默认值带上了
  （`fs.protected_*`、`rp_filter 2`、`kernel.sysrq` 438 等），手机上看过，都在。刷上以后留意有没有别的变化。
- **自动旋转**：蓝牙鼠标一连上，kwin 就退出平板模式，屏幕不再自动转（重启后键鼠自动重连，所以重启后才发现）。修法是 kwinrc 里 `[Input] TabletMode=on`。手机上已手工设置（备份 `kwinrc.before-tabletmode`），机主确认连着鼠标也会转。构建脚本里：`/etc/skel/.config/kwinrc` 带上这一组，续跑的树里已存在的账户也补上（`build-rootfs.sh`），verify.sh 两处都查，`ci/tests.sh` 第 29 节。在 09:30 UTC 的 owner 镜像里。
- **输入法按外接键盘切换**（设备包 0.7.43，机主 2026-11-29 的要求："有指点设备时不要出现虚拟键盘"、
  "鼠标键盘下也要能打中文"）：`diting-input-method` 用户服务盯着 udev，有 `ID_INPUT_KEYBOARD` 的设备就写 fcitx5，
  没有就写 Maliit（`kwriteconfig6 --notify`，kwin 当场换输入法，不用重启）。鼠标单独连着不改（否则没法打字；kwin 只在
  触摸时弹 Maliit，鼠标点不弹）。默认配置在 `/etc/xdg/fcitx5/profile`（英文 + 拼音）。手机上注入按键实测通，
  包 0.7.43 装上手机并验证（启用、重装幂等）；`ci/tests.sh` 第 30 节。在 09:30 UTC 的 owner 镜像里。
- **Maliit 键盘的中文**（设备包 0.7.44）：Debian 默认只启用英文，所以没得切。GSettings override 默认英文 + 简体拼音（`zh-hans`）。
  切换是底行 `?123` 右边的键：点一下换布局，长按出菜单。手机上手工装 override 验证过默认值，0.7.44 装上手机、重装幂等。
  dpkg 自己的文件触发器每次安装都会重新编译一次 schema 缓存（约一秒），无害。在 09:30 UTC 的 owner 镜像里。
- **Maliit 菜单里的"设置…"**（设备包 0.7.45）：原来弹 KIO 的错（去开 `settings://system/language`，没人接）。现在由一个声明了
  `x-scheme-handler/settings` 的桌面文件接住，弹布局勾选框（`kdialog`）。手机上会话环境里验证过能调起，重装幂等。在 09:30 UTC 的 owner 镜像里。
- **设备包升级的规则**（设备包 0.7.42，机主 2026-11-29 的要求）：
  - `preinst` 把旧版每个文件的内容记在 `/run` 里；`postinst` 比出内容变了的文件（文档不算），只对它们做事。
  - initramfs 只在它的输入（hook、脚本、hook 拷进去的两个程序）变了，或者首次安装时才重出；dpkg 之下走
    `dpkg-trigger`，手工跑就直接执行。debhelper 原来加的那个每次安装都触发的 trigger 去掉了
    （`debian/rules` 里 `dh_installinitramfs --noscripts`）。
  - systemd 的文件变了才 `daemon-reload`；udev 规则变了才重读。
  - 只有**正在跑或 failed 的常驻服务**、且它自己的 unit 或它运行的脚本（含脚本调用的包内文件，三层）变了才重启。
    oneshot 单元不在升级时重跑，下次开机生效。
  - `diting-usb-gadget`、`diting-audiopd` 永不重启（前者是升级走的链路，后者一个 ADSP 周期只能建一次 audio PD）。
  - 记录丢了而版本确实变了，按"全变了"处理；同版本重装、`dpkg-reconfigure` 什么都不做。
  - 手机上测过的：装 0.7.42 "changed: nothing"，启动镜像和服务都没动；手工让记录里 voice-call 的哈希不同，
    只重启了 `diting-voice-call`；换成 usb-gadget 的，重出了 initramfs、重启了 `diting-hardware-recovery`，
    usb-gadget 没动。`ci/tests.sh` 第 28 节在假根目录里把这些场景都断言了一遍。
  - 包管不了的两件事：dpkg 自己每次安装都会把包里的文件重写一遍（换 inode，没变的内容不变）；
    从 0.7.42 之前的版本升上来，initramfs 会因为旧版本的触发器最后再重出一次。

- **Vulkan 的驱动**（2026-11-29，UTC；机主报 `vulkaninfo` "Found no drivers!"）：`config/packages-desktop.list` 只有
  `vulkan-tools`，加了 `mesa-vulkan-drivers`（Debian 的 vulkan-tools 不带驱动，构建不装 recommends）。
  手机上 `apt-get install` 同一个包，验证过：`Turnip Adreno (TM) 730`、Vulkan 1.4.305；不开窗口的清屏、拷回测试全对，
  0.11 毫秒/帧。**机主在会话里跑了 `vkcube` 和 `vkmark`，都没问题。**
  测试程序 `diting-vulkan-test`（本地包 `diting-vulkan-tools`，`make packages` 出，手机上装了）：8 项不开窗口的检查全过，
  `info` 列驱动能力，`bench` 和 `diting-gpu-bench` 可比。
  verify.sh 查包和镜像里的 ICD、库；`ci/tests.sh` 第 31 节。同一节还堵住了 verify.sh 的坑：
  前一天写的八处检查，`&&` 的后半截跑在 `t` 外面（缺东西时 `set -e` 让整个校验停在那里）、两个 grep 共读一个输入、
  `in_image` 定义在调用之后。
  驱动在 2026-11-29 16:44 UTC 的 owner 镜像里，测试程序在 18:11 UTC 的那份里。

手机上刷的那版已经带着的：`wpasupplicant`、登录用户 `debian`、`diting-firmware-setup` 的重启修复、
固件提取的修复（0.1.5）、镜像第一次挂载前的 `e2fsck`（设备包 0.7.40）、登录主题 `breeze-diting`、没有 smartd。

### 挂着的

- **出 owner 镜像时的两条警告**（机主 2026-11-29：不影响使用，暂时不碰）。它们都能解决，原因相同：构建服务器上缺一样
  只存在于别处的东西。**别再把它们当成"预期内"的。**
  - `no firmware-xiaomi-diting package … extracted at first boot instead`：脚本的本意是 owner 镜像带上固件包
    （只有 public 镜像靠手机首次开机自己提取），但服务器上没有这个包。手机首次开机自己打的那个还在
    `/var/lib/diting-firmware-setup/firmware-xiaomi-diting_0.9.6_all.deb`（84.6 MB，905 个文件，就是手机上装着的）；
    放到服务器的 `output/debs/` 再重建，镜像就带着固件，第一次开机不用提取、不用为它重启。`make firmware` 那条路
    要 Mac 上的 `device-data/firmware`（采集的固件 tar），Mac 上没有。
  - `no stock images … header comparison skipped`：出镜像前要拿生成的 boot 镜像头和原厂的比对（头版本、页大小、
    各段地址、DTB 数量、分区大小、DTB 里的 compatible 和 msm-id、board-id），不一致就中止构建。服务器上没有
    `device-data/images/`，这个检查在服务器上一直没执行过。原厂的在 Mac 的工作区根目录 `device-data/images/`
    （`boot_b.img`、`vendor_boot_b.img`，带 `SHA256SUMS.hm6`）；送到服务器检出的 `device-data/images/`
    （`.gitignore` 里已有这个目录）它就会执行。
  - 2026-11-29 18:20 UTC 试着做过一次（两样都送上了服务器，起了重建），机主叫停：构建在装本地包那一步停掉，
    输入撤回，续跑的树补完了配置（`dpkg --audit` 无遗留），镜像仍是 18:11 那份。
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
- 带 capability 的文件只有 4 个（`kwin_wayland`、powerdevil 和 ksgrd 的两个 helper、`gst-ptp-helper`，都是普通的
  v2 `security.capability`，没有带 uid 的那种），另有 `/var/log/journal` 的 POSIX ACL（2026-11-28 数的）；
  `mkfs.ext4 -d` 把它们带进镜像了（三个文件和 ACL 在手机上核过）。硬链接只有 12 个（initramfs 用的
  `/usr/lib/klibc/bin/`）。overlayfs 应当能带住 v2 capability 和 POSIX ACL，但那条路没有拿这几个文件试过。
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

1. 机主在手机上确认三样（都装好了，不用再做什么）：连蓝牙键盘用 Ctrl+Space 打中文；不连键盘时 Maliit 底行
   `?123` 右边的地球键切到拼音打中文（§3 第 9 条）；回答 YouTube 音画不同步的四个问题（§3 第 8 条），然后按那个条件去测。
2. 转屏的常驻认领（§3 第 7 条）：机主说先放下，要做时 KNOWN_ISSUES 里有做法和坑。在那之前别重启 `iio-sensor-proxy`。
3. 刷 09:30 UTC 的 owner 镜像（机主来刷），验证 §3 第 1 条的那几样。
4. 增量构建（上一节）。
5. 蜂窝收尾：机主在 Plasma 上打开 Cellular Settings，设网络模式（"Keep for next boot"），顺手看它列不列得出
   `cellular` 这条连接。默认连接配置的事机主已定：**不要**（2026-11-29）。
6. 声音：放一段音乐；然后 `diting-audiopd`（§3 第 2 条的实验）；然后打一个电话。
7. 桌面：缩放、触摸、息屏。
8. 摄像头（直接用 libcamera 的，和走 PipeWire 的）、挂起/唤醒。
9. 这些都稳了以后再出 public 镜像和 release 归档（要机主点头），再推送分支。

每一条都照老规矩：本地写 → rsync → 手机上先装上测（`dpkg -i` 设备包，或对应的包）→ 测过了再重建 owner 镜像 →
机主刷 → 验证 → 才提交。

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
