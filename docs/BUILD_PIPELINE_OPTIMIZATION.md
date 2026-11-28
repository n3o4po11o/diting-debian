# 打包流程优化：构建一次、增量更新、原生 arm64

状态（2026-11-28 晚更新）：**第 0 期已做**——分段计时加进了 `build-rootfs.sh`，在 x86_64 构建服务器上
从零跑通了一遍 owner 的 rootfs（30 分 44 秒，各段的秒数在第 6 节）；**本地包在 x86_64 上改成交叉构建**，Rust 和 ffmpeg 也在内（4.9）；
`sensors` 和 `libcamera` 在 Debian 13 上编出来了，进了 buildd chroot（4.3）。
本地包的**指纹缓存**（4.2）也做了。**晚上（机主定了六条之后）**：`make release` 改成同时出
public 和 owner 两个镜像，public 的从零出过一遍（35 分 12 秒）；PipeWire 的摄像头插件对着
我们重打的 libcamera 0.7.1 编成了本地包，`libcamera-doc` 不再编（4.10）；`ci/tests.sh`
382 项全过。**还没做**：基础 rootfs（4.4）、CI 的并行与缓存（4.7）。

本文写于 2026-11-28 白天，那时在 x86_64 构建服务器上（15 线程，arm64 用户态靠 qemu-user
模拟）做了一次从零构建，在 `rootfs` 阶段因为太慢被机主停掉（已过的是内核和 packages 两个阶段）。
标了"估计"的数字没有测过。第 1 节的事实都读过脚本和日志，第 4 节起是方案，第 4.9 节和
第 6 节是做过的，末尾的附录是交接注意事项。

机主当天的三条指令，都适用于后面的工作：**编译时把服务器的核心全部用上**（15 个线程，
不留余量）；**x86_64 上交叉编译，arm64 上才原生编译**，Rust 也一样；**一次只跑一份构建**，
刷手机要机主明确要求。

## 0. 结论

时间花在三处：**同一件事做三遍**、**在 x86_64 上模拟 arm64**、**一切串行**。

| 现状 | 代价 | 对策（节） |
| --- | --- | --- |
| rootfs 从零装三遍：`rootfs`（owner）、`release`（public）、`owner-release`（owner，又一次从零） | 每遍约 65 分钟（模拟）/ 40 分钟（原生） | 每个发行版只装一遍"基础 rootfs"并保存；在其上只装本地包、做 profile 定稿；owner 与 public 共用同一个基础（4.4） |
| `sensors`、`libcamera` 要在 rootfs 的副本里构建，只能排在 `rootfs` 之后，于是 owner 镜像必须再装一遍 | 多一遍 rootfs，外加两份 5 GB 的整树复制 | 挪进 buildd chroot，与其余本地包一样在 rootfs 之前构建（4.3） |
| 本地包每次重编，内核在 CI 里每次从零编 | 模拟下约 2 小时的包 + 36 分钟内核，改没改都一样 | 按输入指纹缓存产物；内核对象目录进 `actions/cache`（4.2、4.5） |
| 内核一变，整条链从头跑 | 其实内核与 rootfs 的耦合只有 `/lib/modules`、`/boot` 和 initramfs | 内核单独成一条产物线：只换内核时不重装 rootfs（4.5） |
| x86_64 上跑 arm64 的 dpkg 脚本和编译 | cellular-settings 慢 14 倍（44 分钟对 189 秒） | 需要"执行 arm64 程序"的步骤放到原生 arm64；x86_64 只做交叉编译和打包（4.6） |
| **本地包在 x86_64 上用模拟的 arm64 编译器编**（已改） | 每次从零约 2.5 小时 | **交叉构建**：主机的编译器直接产出 arm64 的包，同一套库取 arm64 版；七个包加 ffmpeg 从约 2.7 小时降到约 6 分钟（4.9） |
| PipeWire 的摄像头插件（归档的 `libspa-0.2-libcamera`）链在没打补丁的 libcamera 0.4 上 | 走 PipeWire 取摄像头的程序用不到 diting 的传感器 helper | 对着我们重打的 0.7.1 只重编这一个插件，设备包钉版（4.10，已做） |
| 阶段严格串行 | 模拟下的各步负载只有 4 左右，CPU 大部分闲着 | 阶段并行、CI 拆成并行 job（4.6、4.7）；没做，见第 6 节第 1 期 |

预期（**估计**，要等第 6 节第 0 期的基线来校准）：

| 场景 | 现在（从零，x86_64 + 模拟） | 目标：x86_64 服务器 + 缓存 | 目标：原生 arm64 + 缓存 |
| --- | --- | --- | --- |
| 只改一个内核补丁 | 约 8–9 小时 | 内核增量几分钟到 36 分钟，其余约 20 分钟 | 内核增量几分钟，其余约 5 分钟 |
| 只改一个本地包 | 同上 | 该包的构建时间 + 约 20 分钟 | 该包的构建时间 + 约 5 分钟 |
| 改 rootfs 的包列表或系统配置 | 同上 | 基础 rootfs 仍可用：约 20 分钟 | 约 5 分钟 |
| 归档有更新，或要发布 | 同上 | 约 3–4 小时（本地包重编 + 一遍基础 rootfs + 两份定稿打包，并行） | 约 1 小时 |

## 1. 现状

### 1.1 现在的流程

`make release` / `make owner-release` 没有把全部前置写进 Makefile 的依赖，所以
`ci/build-fromzero.sh` 用固定的阶段顺序来跑（`ubuntu-diting/ci/BUILD.md`）：

```
check-host → sources → kernel → packages → rootfs → sensors → libcamera
          → release (public rootfs) → owner-release (owner rootfs, 从零) → verify
```

- `rootfs`：先跑它的前置——`qcom-va-driver`、`ffmpeg`、`firmware-setup`、
  `mobile-config-firefox`、`cellular-settings`、`modemmanager`——再 `build-rootfs.sh`：
  debootstrap、装归档包、装本地包、装桌面、系统配置、`mkfs.ext4 -d` 出 10 GB 镜像。
- `sensors`、`libcamera`：`rsync -a --delete` 把整棵 `work/rootfs` 复制成
  `work/sensors-chroot`、`work/libcamera-chroot`，在里面 `apt-get source`、`build-dep`、
  `dpkg-buildpackage`。
- `release`：`ROOTFS_PROFILE=public` 再跑一遍 `build-rootfs.sh`（另一个树
  `work/rootfs-public`），这回带上了 sensors、libcamera 的包；转稀疏镜像、xz、切分。
- `owner-release`：`FORCE_ROOTFS=1` 再跑一遍 `build-rootfs.sh`，owner 的树从零重建，
  带全部本地包；转稀疏镜像。

### 1.2 时间

原生 arm64 的参考（`ci/BUILD.md` 的参考运行：托管 arm64 runner，8 核、10 GB，
镜像还是 Ubuntu + Phosh）：

| 阶段 | 时间 |
| --- | --- |
| sources | 1.5 分钟 |
| kernel（`-j6`） | 49 分钟 |
| packages | 41 秒 |
| rootfs（含前置包） | 40 分钟 |
| sensors | 3 分钟 |
| libcamera | 14 分钟 |
| phoc | 4 分钟 |
| release | 29 分钟 |
| owner-release | 没有测（估计与 release 相近） |

本服务器（x86_64，qemu-user，debian13 分支，2026-11-28 实测）：

| 步骤 | 时间 | 备注 |
| --- | --- | --- |
| kernel（交叉，`-j8`） | 36 分钟 | CIX P1 原生 `-j12` 是 25 分钟：交叉并不慢 |
| packages | 10 分钟 | hexagonrpcd 是交叉的；fastrpc 在模拟的 chroot 里 |
| qcom-va-driver | 约 4 分钟 | |
| ffmpeg | 约 55 分钟 | |
| cellular-settings | 40–44 分钟 | 含 16 项测试；**在手机上原生是 189 秒** |
| modemmanager | 20 分钟 | |
| rootfs：debootstrap + 基础包 + 本地包 | 约 10 分钟（估计） | 日志没有时间戳，按几次看进度的位置推的 |
| rootfs：装 KDE Plasma（1857 个包） | 约 42 分钟 | |
| rootfs：其余（校验、配置、清理、mkfs + fsck） | 不超过约 12 分钟（估计） | 续跑那一遍里，Plasma 之后的全部步骤 |
| rootfs 复用已有的树再跑一遍脚本 | 约 20 分钟 | 见 4.4：脚本已经支持，只是没人这么用 |
| sensors、libcamera、release、owner-release | 估计 15–25、60–120、75、70 分钟 | 第一轮从零构建在 `rootfs` 阶段被停掉（机主 2026-11-28：太慢），这四个阶段没有测到 |

libcamera 在手机上原生 `-j8` 约 10 分钟（`docs/BUILD.md`），所以它在模拟下的
60–120 分钟是按同一个倍数估的。

本服务器的第二次会话（debian13，2026-11-28 下午，全部实测，一次一份构建）：

| 步骤 | 时间 | 备注 |
| --- | --- | --- |
| sensors，arm64 chroot 里（模拟） | 3 分 38 秒 | user 时间 11 分；进 buildd chroot 之后的第一次 |
| libcamera，arm64 chroot 里（模拟，15 线程） | 44 分 23 秒 | user 时间 486 分；其中 `dpkg-buildpackage` 2630 秒 |
| libcamera 的构建依赖，冷启动（模拟） | 约 21 分钟 | 大半是 `doxygen-latex` 带进来的 TeX Live：`libcamera-doc` 要的，镜像里不装。热着的时候 2 秒 |
| cellular-settings（模拟，上午的日志） | 编译 36 分 46 秒，测试 4 分 50 秒 | 合计约 44 分钟 |
| 内核（交叉，`-j15`） | 没有重测 | 上午 `-j8` 是 36 分钟 |
| **交叉构建**（4.9，同一个服务器） | | |
| mobile-config-firefox | 8 秒 | |
| diting-firmware-setup | 10 秒 | |
| qcom-va-driver（含测试程序） | 15 秒 | |
| sensors | 51 秒 | |
| cellular-settings（Rust + GTK 4，含 16 项测试） | 1 分 44 秒 | 编译 1 分 27 秒，测试 7 秒 |
| fastrpc + hexagonrpcd + 设备包（`make packages`） | 17 秒 | |
| ffmpeg + ffprobe | 2 分 22 秒 | 15 线程，user 时间 26 分 |
| 建交叉 chroot（debootstrap amd64 + 工具链） | 64 秒 | 只在第一次 |
| `sensors`、`libcamera`、`release`、`owner-release` 在"rootfs 副本里"的模拟耗时 | 没有测 | 那条路已经不用了 |

### 1.3 重复在哪

1. **rootfs 装三遍。** 三遍都做 debootstrap、`apt-get install` 基础包、装桌面
   （约 1850 个归档包，与本地包无关）、`locale-gen`、清缓存、`mkfs.ext4 -d` 10 GB、
   `e2fsck -fn`。三遍的差别只在最后装的本地包和 profile 定稿（账号、SSH、密码、
   固件包、`/etc/diting/cmdline`）——那是几分钟的工作。
2. **顺序倒置。** `sensors`、`libcamera` 需要"一个已存在的 rootfs"，只能排在
   `rootfs` 之后；而 owner 镜像要含它们的包，于是 `owner-release` 把 owner rootfs
   从零再装一遍。其余六个本地包都在 buildd chroot 里构建，没有这个依赖。
3. **整树复制。** `sensors`、`libcamera` 各复制一份 5 GB 的 rootfs；
   `ci/BUILD.md` 记的一次完整运行要约 65 GB 磁盘（`work/` 41 GB）。
4. **改没改都重编。** 本地包的脚本没有"已是最新"的判断（只有 ffmpeg 有按摘要
   的增量）；CI 每次从零编内核。
5. **每次重新下载。** 两个 chroot 和两个 rootfs 树各有自己的 apt 缓存，`apt-get clean`
   在每遍 rootfs 结束时清掉；cellular-settings 的 Cargo.lock 里一百多个 crate 每次重新
   下载。网络不慢，这一项费时不多。
6. **复用模式下也重复。** `build-rootfs.sh` 在已有的树上重跑时，仍然把所有本地包
   `--reinstall` 一遍（内核一重装就重新生成 initramfs 和 boot 镜像）、把整条桌面安装
   命令重跑一遍、对几十万个文件跑 `dpkg --verify`、重新 `mkfs`。

### 1.4 慢的根因

- **x86_64 上没有 arm64 的 CPU。** debootstrap 的第二阶段、每个 deb 的维护脚本、
  `ldconfig`、`fc-cache`、图标缓存、`update-initramfs`、在 chroot 里的编译，全是
  arm64 程序，靠 qemu-user 逐条翻译。线程越多的构建越吃亏：原生 8 核 3 分钟的事，
  模拟下单线程要 40 分钟。
- **串行。** 内核（交叉，吃满 CPU）与本地包（模拟，多数时候单线程）本可以同时跑；
  owner 与 public 两个 rootfs 本可以同时装。
- **网络不是瓶颈。** 这台服务器到 `deb.debian.org` 实测约 10 MB/s（一次 15 秒的
  采样），一遍 Plasma 约 1.6 GB 的 deb 一两分钟就下完。早上 debootstrap 慢，是因为
  第二阶段在模拟下解包，不是下载。

### 1.5 哪些慢是必要的

- **dpkg 的维护脚本必须在 arm64 上执行**（或模拟）：Plasma 的安装没有"交叉安装"的
  办法。要快，只能少装、少装几遍，或者去原生 arm64 上做。
- **initramfs 必须在一个装了设备包的 rootfs 里生成。** `initramfs-tools` 的钩子
  （`diting-debug`、USB gadget、fsck）和 boot 镜像钩子（`zz-diting-bootimg`）来自
  `device-xiaomi-diting`，`MODULES=list` 的配置也在那里。这一点决定了我们不能像
  ophub 那样把 initrd 当成内核的附件（第 3 节）。
- **内核编译在 x86_64 上不慢。** 交叉编译 36 分钟，与原生相当，不需要为它找 arm64
  机器（除非要缓存增量，见 4.5）。

## 2. 不能破坏的约束

- **产物不变。** 优化的是怎么得到同一组文件，不是得到另一组文件。每一期的验证
  都以"与从零构建的产物逐字节或逐包对比"为准（第 6 节）。
- **公开镜像不得含设备固件和密钥。** 现在 public 树与 owner 树从 debootstrap 起
  就是两棵树（`build-rootfs.sh` 开头的注释）。4.4 的方案把"含不含本地固件"留在
  profile 定稿那一步，基础 rootfs 本来就不含。
- **"从零"作为发布和校准的路径保留。** 缓存会漂移（归档在更新、包被升级又降级过），
  定期或每次发布都要能不带缓存地跑一遍。
- **手机上升级内核的机制保留。** `apt install ./linux-image-*.deb` 会跑
  `update-initramfs` 和 boot 镜像钩子，这条在手机上验证过。
- **分工不变**（AGENTS.md）：本地编辑，远程只接收 rsync、只构建。缓存放在构建机
  的 `work/`（已在 `.gitignore`）和 CI 的缓存里。
- **服务器是共用的**，上面还有别的会话的容器：**一次只跑一份构建**（机主，
  2026-11-28）；而正在跑的那一份**把 15 个线程全部用上**，不留余量（机主，同一天）。
  前者是硬规矩，后者取代了上午写的"并行度要留余量"。

## 3. ophub/amlogic-s9xxx-armbian 的做法与对照

读的是它 2026-11-28 的 `main`（`rebuild` 脚本和 `.github/workflows/*.yml`）。

它怎么做：

- **内核是另一个仓库的产物。** `ophub/kernel` 的 Releases（`kernel_stable` 等
  标签）里每个内核是一组 tar 包：`boot-<版本>.tar.gz`（含 `vmlinuz-<版本>`、
  `uInitrd-<版本>`）、`dtb-<平台>-<版本>.tar.gz`、`modules-<版本>.tar.gz`、
  `header-<版本>.tar.gz`。
- **一份基础镜像，逐个内核重打包。** `rebuild` 把现成的 Armbian 镜像挂上，
  `rm -rf boot/*`、`rm -rf usr/lib/modules/*`，再把上面四个包分别解进 `/boot`、
  `/boot/dtb/<平台>`、`/usr/lib/modules`、`/usr/src`；然后覆盖自己的文件、改
  配置、重新打包。`-k` 可以给一串内核版本，同一份 rootfs 对每个版本各打一份。
- **全程不执行 arm64 程序。** `rebuild` 里没有 chroot、qemu、`update-initramfs`：
  initrd（`uInitrd`）是随内核发布包一起带过来的，不在 rootfs 里生成。
- **三种构建，三种机器。** "Fresh Build"
  （`build-armbian-arm64-server-image.yml`）从 armbian/build 源码出新镜像，跑在
  `ubuntu-24.04`（x86_64）上，用 `multiarch/qemu-user-static` 容器模拟；"Rebuild"
  （`build-armbian-using-releases-files.yml`）和编内核（`compile-kernel.yml`）跑在
  `ubuntu-26.04-arm` 原生 runner 上。
- **Releases 当缓存。** 重打包时从 Releases 下载已有的 `Armbian_*.img.gz` 和内核
  包，不重新构建。编内核另有 `actions/cache`，键是
  `kernel-<工具链>-<版本>-<源码哈希>`，并以 `kernel-<工具链>-<版本>-` 为前缀回退，
  所以补丁小改时对象目录可以续用。

能借鉴的：

| 它的做法 | 我们这里对应什么 |
| --- | --- |
| 内核与 rootfs 是两条独立的产物线 | 内核 deb 已经是独立产物；再补"不经完整 rootfs 也能出 boot 镜像"（4.5） |
| 基础镜像构建一次，重打包只是挂上改文件 | 基础 rootfs 缓存 + profile 定稿（4.4） |
| 重打包放在原生 arm64 | 需要 arm64 的步骤放原生，x86_64 只做交叉和打包（4.6） |
| Releases / `actions/cache` 当缓存 | 本地包指纹缓存、内核对象缓存（4.2、4.5、4.7） |

不能照搬的：

- **它的内核不是 dpkg 包，initrd 不在 rootfs 里生成。** 我们的 initramfs 带设备包
  的钩子，boot.img / vendor_boot.img 由 rootfs 内的钩子按 `/etc/diting/cmdline`
  生成，`/lib/modules` 由 dpkg 管理。照搬"直接解 tar 进 /boot"会绕开这条在手机上
  验证过的路。我们的等价物是"在基础 rootfs 里 `dpkg -i` 新内核包"：同一个结果，
  只需要一两分钟。
- **它的基础镜像来自 Armbian，自己不装桌面。** 我们的基础 rootfs 得自己装
  （debootstrap + Plasma），这一步正是最慢的，所以"构建一次"对我们更重要。
- **它的 Fresh Build 在 x86_64 上模拟，是因为 armbian/build 只能那样跑。**
  我们不必：需要 arm64 的步骤本来就少，直接放到原生机器上。

## 4. 方案

### 4.1 产物分四条线

```
内核线        源码 + 补丁 + 配置 ──► Image、DTB、linux-image-*.deb ──► boot.img、vendor_boot.img
                （交叉或原生；对象目录带缓存）

本地包线      设备包（all）─ 主机原生 ───────────────────┐
              hexagonrpcd ─ 交叉 ────────────────────────┤
              qcom-va-driver、ffmpeg、modemmanager、       │  各自按输入指纹缓存
              cellular-settings、firmware-setup、         │  output/debs/<包>.stamp
              mobile-config-firefox、sensors、            │
              libcamera（挪进 buildd chroot，4.3）        │  互不依赖，可并行
                                                        ▼
基础 rootfs 线 debootstrap + packages.list + packages-desktop.list
              （只有归档包，与 profile 无关）
              base-<套件>-<指纹>-<日期>.img.zst ──► 低频重建，定期刷新

组装线        基础 rootfs ──► 装本地包 ──► 系统配置 ──► ┌─ owner 定稿 ──► owner 镜像
              （每个 profile 几分钟）                      └─ public 定稿 ──► 发布包
```

依赖关系只剩三条：组装线依赖本地包线和基础 rootfs 线；boot 镜像依赖内核和
initramfs 的输入；其余都独立。

### 4.2 本地包：只构建一次

每个包的指纹 = 输入的哈希：

```
sha256( 上游提交或源码树 | 补丁 | debian/ 打包文件 | 构建脚本本身
       | 构建依赖列表 | DISTRO_SUITE | 构建镜像的 ID )
```

- 构建成功后写 `output/debs/<包>.stamp`（指纹 + 生成的 deb 的文件名与 sha256）；
  下次指纹相同就跳过，`make` 层面也能据此判断目标是否最新。
- ffmpeg 已经这么做了（`work/ffmpeg-src.digest`、`.ffmpeg-packages`），推广到
  其余的包即可。`build-kernel.sh` 对内核源码树也是同样的思路（`.diting-stamp`）。
- 指纹里**不**含归档的快照：构建依赖的新版本会改变产物。所以 stamp 带日期，
  发布构建一律忽略缓存（或超过 TTL 就重编），开发回路接受这个偏差。
- 在 x86_64 + 模拟下，这一条省下的是约 2 小时（ffmpeg 55 + cellular-settings 44 +
  modemmanager 20 + 其余约 10）；在原生 arm64 上约 15 分钟（估计）。

**已做（2026-11-28 晚）。** 实现在 `scripts/lib.sh` 的四个函数里，十个构建脚本各接三行。

- **指纹**（`cache_key`）：套件、构建方式（`build_way`：原生 / 交叉 / 模拟——同一个包，
  两种字节）、三个库文件的内容（`lib.sh`、`lib-buildd.sh`、`lib-cross.sh`，所以动了它们
  所有包都会重编一次），再加每个脚本自己的输入：上游提交（文本）、补丁、`debian/`、
  配置列表、脚本自己。文本和文件分开写，文件按路径和内容哈希。
- **stamp 在 `output/cache/<包>.stamp`**（不是上午写的 `output/debs/`，这样 ffmpeg 那四个
  不在 `debs/` 下的文件也归同一套，删掉这个目录就是"全忘了"）：指纹、日期、上次产出的
  每个文件的路径和 sha256。
- **命中**（`cache_ok`）要三样都成立：指纹相同，stamp 列的每个文件都在，哈希没变。
  stamp 之外多出来的文件不管（旧版本的 deb 留在旁边是正常的）。命中就打印一行
  "built … from these inputs; not built again" 退出，不进 chroot，不动构建日志——只有
  sensors 例外，它有一个输入跟着归档走（iio-sensor-proxy 的打包文件），要先看 chroot 的
  包列表里是哪个版本，所以它的检查在 `buildd_setup` 之后。
- **写 stamp**（`cache_put`）在构建成功之后；模式一个文件都没匹配到就算失败（那是
  构建出了问题，不是成功）。
- `DITING_CACHE=0` 无条件编；`DITING_CACHE_TTL`（小时）让过期的 stamp 不算数。
  从零构建从没有 `output/` 的树开始，自然没有任何 stamp，发布不用另外关它。
- 和上午的设计不一样的两处：没有"构建镜像的 ID"，换成了构建方式；没有 TTL 的默认值
  （要用的人自己给）。

验证（服务器上，全部实测）：

- 七个快包 + ffmpeg 带缓存重编一遍，5 分 14 秒，写下 8 个 stamp；**同样的命令再跑一遍，
  4 秒**，每个包都报"不再编"。
- 逐字节：这一遍编出来的 13 个 deb 里 9 个与下午那次交叉构建的**逐字节相同**
  （`dpkg-buildpackage` 打的：qcom-va-driver 四个、firmware-setup 两个、
  cellular-settings、mobile-config-firefox，加设备包），ffmpeg 的二进制和两个清单也是。
  4 个不同：fastrpc、hexagonrpcd、libssc 是脚本手工用 `dpkg-deb` 打的，deb 里带着构建
  时间；iio-sensor-proxy 每次构建往 changelog 里加一条带当前时间的记录。**文件内容都
  相同**（逐个文件比过哈希，iio-sensor-proxy 只有 `changelog.Debian.gz` 不同）。这四个
  做不到逐字节可重现是原来就有的，不是缓存带来的。
- `DITING_CACHE=0 make qcom-va-driver` 强制重编（17 秒）：stamp 前后只有日期那一行不同，
  四个包的哈希没变。
- libcamera：带缓存编一遍 43 分 29 秒（14 个包进了 stamp），**紧接着再问一次，0 秒跳过**。
  ModemManager：18 分 04 秒，再问一次 0 秒。
- 这两个包**每次重编都是新的字节**，是它们的构建方式决定的，和缓存无关：每次构建都往
  changelog 里加一条带当前时间的记录；libcamera 还每次现生成一对签名密钥，
  `libcamera.so.0.7.1` 里编着公钥，六个 IPA 模块各有一个 `.sign` 文件（IPA 模块本身
  逐字节相同，包括手机相机走的 `ipa_soft_simple.so`），`qcam` 有 116 个字节不同。
  其余每个文件都相同。所以对它们，"产物不变"说的是内容；缓存也让
  `libcamera0.7` 和 `libcamera-ipa` 始终出自同一次构建。
- `ci/tests.sh` 第 19、20 节：公共函数的各种情形，和一个真实脚本（qcom-va-driver，chroot
  用替身）的"编一次、不再编、禁用缓存、改一个字节、产物被动过、库文件变了"。
  第 20 节当场抓到 `cache_put` 的一个 bug：某个模式一个文件都没匹配到时，循环的退出码是 1，
  `set -e` 让脚本在成功构建之后直接退出。

### 4.3 `sensors`、`libcamera` 脱离 rootfs

它们在 rootfs 的副本里构建，只是因为需要 `apt-get source` / `build-dep` 的那个
发行版环境——buildd chroot（`scripts/lib-buildd.sh`）正是这个环境，`modemmanager`
已经在里面做同样的事（把 chroot 的源改成 `deb deb-src`，取源码，打补丁，构建）。

- 改法：`build-sensors.sh`、`build-libcamera.sh` 改用 `buildd_setup`，不再
  `rsync` rootfs；Makefile 里它们不再是 rootfs 之后的目标。
- 验证：在 chroot 里构建出的 deb 与"在 rootfs 副本里构建"的 deb 对比文件列表和
  关键文件（libcamera 的 IPA 模块带签名，要确认同一构建内的各包仍配套）。
- 受益：少一遍 rootfs；少两份 5 GB 的复制；八个本地包可以并行；从零构建的阶段
  顺序变成 `kernel → packages（全部）→ rootfs × profile → 打包`。

**它们也只编译一次（4.2 落到这两个包上）。** 没有改动时根本不编：模拟下省的是估计
1–2 小时。两个包的"有没有更新"依据不一样：

| 包 | 输入 | 指纹里要有什么 |
| --- | --- | --- |
| libcamera（同一构建的五个运行时包） | 归档的源码包，**版本钉死**（`LIBCAMERA_VERSION`，现在是 `0.7.1-1~bpo13+1`）+ `packages/libcamera/*.patch` | 源码版本、补丁、构建脚本、套件。stamp 必须覆盖整组包：IPA 模块在构建时签名，同一构建的包要配套，不能和另一次构建的混 |
| libssc-diting | 上游 `libssc`，提交钉死 | 提交、构建脚本、套件 |
| iio-sensor-proxy | 上游 3.9，提交钉死；**打包文件从归档现取**（`apt-get source --download-only iio-sensor-proxy`，现在是 3.7-3，没有钉版本） | 提交、取到的三个源码文件的哈希（`.dsc`、orig、`debian.tar`）、构建脚本、套件、libssc-diting 的版本 |

iio-sensor-proxy 是唯一一个输入会跟着归档走的：Debian 哪天给 3.7-3 上一个安全修订，
取到的 `debian.tar` 就变了。所以它的指纹要把取到的文件的哈希算进去，而不是只看
上游提交。

现在两个脚本都是每次先删掉旧 deb 再重编（`rm -f "$OUT/debs/libcamera/*.deb"`、
`rm -f "$OUT"/debs/libssc-diting_*.deb …`），没有任何"已是最新"的判断。

要注意的一点：缓存命中的包，版本号不变。改了补丁却忘了升 `LIBCAMERA_DITING_REV`，
缓存会正确地重编，但产出的 deb 版本号和旧的一样，手机上 `apt` 会因为"已是最新"
而不装——这个坑现在就有（仓库靠手动升版本号来避开）。4.4 里"按文件哈希而不是
版本号比较"正是为了它。

**已做（2026-11-28 下午）。** 两个脚本都进了 buildd chroot，不需要 rootfs；
`sensors` 顺带也交叉了（4.9）。几件做的时候才知道的事：

- **libcamera 的对焦补丁在 0.7.1 上编不过。** 补丁 0002（上游 Doylov 的）和 0004
  （对比度检测自动对焦）是照 Ubuntu 那版 libcamera 的 `YamlObject` 写的；0.7.1 把这个
  类改名成了 `ValueNode`（`include/libcamera/internal/value_node.h`），
  `Algorithm::init()` 的签名跟着变。上午只验证过补丁能打上去。加了一个只改两行的
  0006（`YamlObject` → `ValueNode`，其余接口一样），编过了；0002–0005 原样不动。
- **`libcamera-doc` 是模拟构建里最贵的一部分的来源。** 它要 `doxygen-latex`，
  于是装一整套 TeX Live，冷启动约 21 分钟，而镜像里不装这个包。
- **验证用的是和归档自己比。** "在 rootfs 副本里构建"的 deb 在 Debian 13 上从来没有
  存在过，没法比；改为和归档里同版本（`0.7.1-1~bpo13+1`）的 8 个二进制包比文件列表：
  7 个逐项相同，`libcamera-doc` 多一个导航索引文件（我们的补丁多了 API 条目，
  文档多一页）。IPA 模块的签名在构建里逐个校验通过。`iio-sensor-proxy` 的文件列表
  与归档的 3.7-3 逐项相同，并且链上了 `libssc.so.2`。

### 4.4 基础 rootfs：构建一次，增量更新

这是用户提的核心，脚本里已经有一半：`build-rootfs.sh` 只在
`FORCE_ROOTFS=1` 或没有 `.debootstrap-done` 时才 debootstrap，否则在已有的树上继续
（今天验证 rootfs 脚本时就是这样续跑的：20 分钟对 62 分钟）。要把它变成正规的
"基础包 + 更新"，缺四样：**分层、指纹、只动变化的部分、校验**。

**分层。** 把 `build-rootfs.sh` 拆成三段，现在的脚本按顺序已经差不多是这个形状：

| 段 | 做什么 | 多久做一次 |
| --- | --- | --- |
| 基础 | debootstrap、`packages.list`、`packages-desktop.list`、`/etc/skel` 里的桌面默认值（它们只依赖桌面包） | 列表变了，或 TTL 到了 |
| 组装 | 装本地包（设备包先于内核，内核的 postinst 生成 initramfs 和 boot 镜像）、放 ffmpeg 二进制 | 本地包有变 |
| 定稿 | 账号/密码/SSH/sudo（profile）、`/etc/diting/cmdline`（profile，随后重出 boot 镜像）、本地固件包（owner 且构建了 `make firmware` 才有）、主机名、locale、时区、`machine-id`、清缓存 | 每次 |

基础段与 profile 无关，所以 owner 和 public **共用同一份基础**；public 不含固件和
密钥，是由定稿段保证的，现有的"公开树不得含固件"检查原样保留在 public 的定稿里。

**包列表：就是现在那两份，按需增减。** 基础 rootfs 由两个文件决定：

| 文件 | 内容 | 安装策略 |
| --- | --- | --- |
| `config/packages.list` | 基础系统（systemd、NetworkManager、ssh、固件包……） | `--no-install-recommends`，列什么装什么 |
| `config/packages-desktop.list` | 桌面（KDE Plasma、sddm、屏幕键盘、电话应用、浏览器……） | 带推荐依赖；一行 `名字-` 表示排除 |

想加一个包（比如 `kate`），往列表里加一行；想减，删掉那一行，或者（它只是被别的包
推荐进来的时候）加一行 `名字-`。今天改了这两个文件，下一次 rootfs 就按新的装，这一点
不变。变的是对基础镜像的处理：**改列表不必重建基础，对账就够了**，几分钟。

对账（在挂载好的基础镜像里，chroot 执行）：

1. `apt-get update`；
2. 新加的包，按各自列表的策略 `apt-get install`；
3. 先 `apt-mark manual` 两个列表里的所有包，再 `apt-get purge` 删掉的包和排除项，
   然后 `apt-get autoremove --purge`——只带走当初因它们而装、现在没人依赖的；
4. `dpkg --audit`、`apt-get check`，并确认列表里的每个包都已装、排除项都没装；
5. 写下新的指纹。

两点容易踩的：

- **桌面列表是带推荐装的**：21 个包名（另有 4 行排除项）装出 1857 个包。要减掉一个被推荐进来的包，
  得写 `名字-`（或对账时 purge）；只在列表里不写它，别的包照样把它带进来。想要一份
  真正可控的基础，可以改成不带推荐、把要的显式列出（4.6 第 3 条的"桌面减肥"），
  代价是 sddm、powerdevil、plasma-nm 这些都得自己列。
- **`autoremove` 靠 dpkg 的"自动安装"标记。** 一个包最初是被推荐带进来的，后来才
  加进列表，它的标记还是"自动"：不先 `apt-mark manual`，删别的包时它会被一起带走。

本地包（设备包、内核、VA-API 驱动、ModemManager……）现在写在 `build-rootfs.sh` 的
数组里，不在列表文件里。它们属于组装段，不进基础；要不要也改成列表文件是另一个
决定（有顺序约束：设备包要先于内核装）。

**指纹与失效。**

```
指纹 = sha256( DISTRO_SUITE | 镜像 | 两个包列表 | apt 源 | 基础段用到的脚本内容 )
```

- 列表变了：对账，不重建。
- 套件、镜像、apt 源变了：重建。
- 指纹没变但超过 TTL（例如 7 天）：`apt-get update && full-upgrade` 刷新——归档的
  安全更新不在指纹里。
- 发布构建，或对账次数到了上限：重建。装过又卸的包会留下触发器生成的缓存、别名
  链接这类痕迹，对功能无害，但树不再逐文件等于从零构建；这是漂移的主要来源。
- 手动开关 `FORCE_BASE=1`：无条件重建。

**怎么复用这份基础。** 三种形式，推荐第一种，因为它和"挂上 rootfs 以后更新"
是同一个动作，而且没有任何特殊文件系统的坑：

| 形式 | 起步 | 改动后出镜像 | 风险 |
| --- | --- | --- | --- |
| **一份 ext4 基础镜像**（`base-<套件>-<指纹>-<日期>.img`，另存一份 `.img.zst`） | 拷贝镜像（10 GB，估计几十秒；镜像可先缩到 7 GB 左右，首次开机本来就 `growfs`），`mount -o loop`，chroot 进去更新 | 内容多了就 `truncate` + `resize2fs` 扩一点；卸载后 `e2fsck -f`，直接就是产物 | 几乎没有：和手机上 `apt upgrade` 是同一件事 |
| 目录树 + overlayfs（lower = 基础，只读；upper = 本次） | 秒级 | `mkfs.ext4 -d` 读合并挂载点 | chroot + apt 在 overlayfs 上有已知的坑（capability 的 xattr、硬链接、白障），要先试 |
| 目录树，每次 `cp -a` | 几十万个文件，一两分钟（估计） | 同现在 | 无 |

**2026-11-29 的实测，为这一节补的。** overlayfs 这条路在这台服务器上是通的，三步都试过：

- 成品的树 bind 挂载后 `remount,ro` 当下层，一次性的 upper，chroot 进合并视图
  `apt-get update` 加装一个包：通（预览环境里装 xvfb，模拟下 41 秒，含 apt update）。
- `mkfs.ext4 -d` 读合并视图出镜像：通，`e2fsck -fn` 干净。上层删掉的文件在镜像里确实没有
  （白障生效：这正是续跑的树做不到的"卸干净"）；属主、suid 位、符号链接、硬链接、设备节点都对。
- 表里给 overlayfs 列的三个坑，在这棵树上不存在：带 capability 的 xattr 一个也没有
  （`getcap -r`），硬链接只有 12 个（`/usr/lib/klibc/bin/`，initramfs 用的那组）。
- 一个限制：upper 和 work 目录要在真正的文件系统上（检出里 bind 挂载进来的 `work/`），
  容器自己的层不行（`/tmp`：`not supported as upperdir`）。

所以开发回路建议用第二种形式（目录树 + overlayfs）：起得快、一份基础两个 profile 共用、
每次一个干净的上层；发布和 CI 从零。

**只动变化的部分。** 现在的复用模式仍然全量 `--reinstall`，改成：

- 本地包：把 `output/debs` 里每个 deb 的版本和 sha256 与树里已装的（dpkg 的
  `Status` + `md5sums`）比较，相同的跳过。内核包没变就不重装，
  `update-initramfs` 和 boot 镜像钩子就不会白跑一遍（模拟下这两步要几分钟）。
  但 initramfs 的输入不止内核包：设备包的钩子、busybox、initramfs-tools 都算（11-28
  夜里第一次挂载前的检查就是设备包带进 initramfs 的）。所以定稿时总是重出一次
  initramfs 和 boot 镜像，不靠内核包的 postinst 顺带。
- 归档包：`apt-get update` 后 `apt-get -y upgrade`，不重复那条桌面安装命令；
  只有包列表变了才重新 `install`。
- `dpkg --verify`：发布时保留（它是防构建机损坏的）；开发回路给一个开关跳过。
- 出镜像：基础镜像就地更新时不再 `mkfs`，只做 `e2fsck`。

**校验。** 更新式构建和从零构建应当给出同一组包：

- 包列表对比：`dpkg-query -W` 的结果与同日的一次从零构建逐行比较，差异只允许是
  归档里更新了的包；
- `dpkg --audit` 为空、`apt-get check` 通过、没有 `rc`（已删未清）的包；
- 第 1 期先把"从零"和"更新一次"的两个树做一次全量文件对比，把差异分类，定下
  哪些是允许的（时间戳、日志），作为以后的回归门。

**漂移。** 更新多少次之后，树和从零构建不再一样（升级又降级留下的 conffile、
被移除的包留下的配置）。对策就是 TTL + 发布从零，不追求无限次更新。

### 4.5 内核线：与 rootfs 解耦

内核与 rootfs 的耦合只有三样：`/lib/modules/<版本>`、`/boot` 里的副本、以及由
内核 postinst 触发生成的 initramfs 和 boot 镜像。所以"只换内核"有三种做法，
由快到慢：

1. **initramfs 的输入没变时（绝大多数内核改动），不碰 rootfs。**
   `initramfs-tools/conf.d/diting` 是 `MODULES=list`，存储和 USB 驱动都内建，
   initramfs 的内容不随内核版本变。`ci/KERNEL.md` 的"Boot images from a kernel
   alone"已经是这个流程：新 Image + 新 DTB + 已知能用的 initramfs + `diting.conf`
   的命令行 → `diting-mkbootimg` → boot.img / vendor_boot.img。分钟级，在 x86_64
   主机上就能做（不需要 arm64）。要做的只是把"initramfs 的输入"显式化成一个
   小集合（设备包、initramfs-tools、busybox、e2fsprogs、内核的 `/lib/modules`
   目录名），输入变了就先在一个小 chroot 里重新生成一份。
2. **在基础 rootfs 上 `dpkg -i` 新内核包。** postinst 会跑 `depmod`、
   `update-initramfs`、boot 镜像钩子，与手机上升级内核是同一条路。原生一两分钟，
   模拟下五到八分钟。
3. **整条链重跑。** 只有内核改了 initramfs 依赖的东西（比如把存储驱动改成模块）时
   才需要。

CI 的内核：`actions/cache` 存 `work/kernel-obj`，键是补丁系列 + 配置片段 +
`kernel.lock` 的摘要（`patches_digest` 已经算好了），前缀回退；改一个补丁时从
几十分钟降到几分钟。在 x86_64 服务器上 `make kernel` 本来就是增量的。

### 4.6 构建环境：原生 arm64 与 x86_64 各做什么

按"要不要执行 arm64 程序"来分：

| 工作 | x86_64 原生 | 原生 arm64 | 备注 |
| --- | --- | --- | --- |
| 内核（交叉） | 36 分钟 | 25–49 分钟 | x86_64 够用 |
| hexagonrpcd（交叉编译）；设备包和 `mobile-config-firefox`（Architecture: all） | 可以 | 可以 | 现在只有前两个在主机上做 |
| 镜像打包、校验（`img2simg`、xz、`debugfs`） | 可以 | 可以 | |
| debootstrap、装归档包、dpkg 维护脚本、`update-initramfs` | 只能模拟 | 原生 | 慢 10 倍以上 |
| 在 chroot 里编译本地包 | **交叉**（4.9，2026-11-28 起） | 原生 | 模拟慢约 14 倍；交叉不慢 |

原生 arm64 的机器，手边就有三种：

| 机器 | 现状 | 适合做什么 |
| --- | --- | --- |
| GitHub Actions 的 `ubuntu-24.04-arm`（工作流已经在用） | 公开仓库可用 | 发布构建：并行 job + 缓存（4.7） |
| 手机本身（SM8475，8 核，docker 已装） | `ci/ffmpeg.sh`、`ci/cellular-settings.sh` 就是给它写的；cellular-settings 189 秒，libcamera 约 10 分钟 | 调试回路里最贵的几个包：ffmpeg、cellular-settings、libcamera、modemmanager。在容器里编，不动手机的系统 |
| 这台 Mac（Apple M1 Max，8 个性能核 + 2 个能效核，64 GiB） | 装了 Docker Desktop 和 UTM，Docker 没在运行；`/Users/f/work` 只剩 28 GiB | 值得试一次：`ci/Dockerfile` 没有 `--platform`，在 arm64 的 Docker 上会原生构建 arm64 版，整条流水线不需要模拟。要先解决磁盘（一轮要 25 GB 以上）、并在容器自己的卷里构建而不是 macOS 的绑定挂载（文件名大小写不敏感、属主不对） |

只能用 x86_64 时，在不改产物的前提下能做的。**第 0 条是下午做的交叉构建（4.9）**：
它让"在 chroot 里编译"这一行在 x86_64 上不再需要模拟，下面几条里和它重叠的部分
（第 2 条的 cargo 缓存）收益因此变小：


1. **并行。** 内核（交叉，8 线程）与本地包（模拟，各包一个 chroot，互不干扰）同时
   跑；owner 与 public 的组装同时跑。15 个线程的机器上，模拟下的各步负载只有 4 左右。
2. **缓存 chroot。** buildd chroot 已经留着了；cargo 的缓存目录也可以放进 `work/`。
   apt 的下载不是瓶颈（约 10 MB/s），不值得再花工夫。
3. **少装。** 桌面现在带着推荐依赖装（1857 个包，5.2 GB）。去掉推荐依赖、显式列出
   要的，大概能少一半的包和体积，安装时间大致按比例降。这是会改变产物的改动，
   单独作为一期，逐项核对。
4. 不去动 dpkg 的触发器和 ldconfig 之类的"跳过慢步骤"的花招：那些步骤就是产物
   的一部分。

### 4.7 CI：fan-out / fan-in 与缓存

把 `.github/workflows/build.yml` 的一个长 job 拆成并行的 job（都在原生 arm64
runner 上）：

```
kernel ──────────────┐
packages-qcom-va-driver ─┤
packages-ffmpeg ─────┤   每个带 actions/cache，键里放指纹，前缀回退
packages-modemmanager ┤   产物（deb）上传为 artifact
packages-cellular-settings ┤
packages-sensors、packages-libcamera …  ┘
                     ▼
        base rootfs（刷新或重建，1 个 job）
                     ▼
        assemble-owner ──┐   assemble-public ──┐   两个 profile 并行，各自定稿、出镜像
                     ▼                     ▼
                  pack-owner              pack-release
                     └──────────┬──────────┘
                           verify（用 artifact 里的东西）
```

- 每个包一个 job 后，4.2 的指纹缓存可以直接用 `actions/cache`，键就是指纹。
- 基础 rootfs 有 5 GB 左右，GitHub 的缓存有容量上限（10 GB 的量级，以官方文档
  为准），放不进去又想跨次复用的话，ophub 的办法可用：当作 Releases 的资产，或者
  推成容器镜像放到 registry。也可以不跨次复用，每次发布都重建基础（原生约
  20–30 分钟，估计），只靠并行拿收益。
- `lint` job 不变。`ci/tests.sh` 里关于阶段顺序的断言（十个阶段、一步一阶段）随
  新的 workflow 一起改。
- 现有的 `ci/build-fromzero.sh` 保留为"单机、串行、从零"的路径：本地和校准都用它。

### 4.8 打包与下载的零碎

- 镜像大小 `ROOTFS_IMAGE_SIZE` 现在是 10 GB，内容 5.2 GB：`mkfs.ext4 -d` 要写的零、
  `e2fsck -fn` 要读的盘、每次拷贝的量都跟着大。改成 7 GB 左右，首次开机由
  `x-systemd.growfs` 长满（现有的 fstab 就是这样）。
- release 和 owner-release 各做一次 `img2simg`，公开的再做一次 `xz`：这些是流式的，
  各几分钟到十几分钟，排在并行 job 里就不在关键路径上。
- `make sources` 的内核树 2.1 GB，本地留着即可（已经是这样）。

### 4.9 交叉构建：x86_64 上让主机的编译器直接出 arm64 的包（已做，2026-11-28）

模拟慢的根因（1.4）是"在 x86_64 上执行 arm64 的编译器"。编译器本身不必是 arm64 的：
要的只是产出的包是 arm64 的、并且链接的是发行版给 arm64 的那些库。Debian 的归档里
amd64 和 arm64 的包在同一个池子里，所以有第三条路，比 4.6 的"挪到原生机器"更省事，
也不占手机：

**一个 amd64 的 chroot，里面把 arm64 加成第二个架构**（`dpkg --add-architecture arm64`）。
`apt` 把 `libfoo-dev:arm64` 装在主机的包旁边，各自在自己的多架构目录下
（`/usr/lib/aarch64-linux-gnu`、`/usr/include/aarch64-linux-gnu`）；Debian 的交叉编译器
`aarch64-linux-gnu-gcc` 的默认搜索路径本来就是这几个目录，所以它直接就用上了；
`dpkg-buildpackage -a arm64` 让 debhelper 照常打包。除了"必须是 arm64 程序"的东西
（测试、目标的工具，它们在 qemu 下跑），没有任何东西被模拟。

实现在 `scripts/lib-cross.sh`，由 `lib-buildd.sh` 在主机不是 arm64 时调入：

- 每个构建脚本自己声明走哪条路：`buildd_setup cross` 是"这个包能交叉"，平的
  `buildd_setup` 是"还在 arm64 chroot 里模拟"。在 arm64 主机上两者都是原生的，什么
  都不变。`DITING_CROSS=0` 让所有包都回模拟的路（对比、排查用）。
- 交叉 chroot 在 `work/cross-chroot-<套件>-amd64`，第一次用时 debootstrap 出来
  （原生，42 秒），带 `crossbuild-essential-arm64`、`equivs`、arm64 的 `libc6`、
  `libgcc-s1`、`libstdc++6`，一份 apt 配置 `no-remove`，一份 meson 的 cross 文件。
- `inch`（进 chroot 执行）在交叉模式下多给两个环境变量：`PKG_CONFIG_LIBDIR` 指向
  arm64 的 `.pc` 目录，`DH_MESON_CROSS_FILE` 指向那份 cross 文件。
- 构建依赖不再"装一串名字"，而是读源码包自己的 `debian/control`（`mk-build-deps
  --host-arch arm64`，即 `buildd_deps`）：库取 arm64 的，工具取主机的。
- 交叉模式下 `dpkg-buildpackage` 带 `-d`（`$BP`），原因见下。

现在交叉的包，和各自还需要的一点东西：

| 包 | 要的 | 模拟 → 交叉 |
| --- | --- | --- |
| mobile-config-firefox | 无（`Architecture: all`） | 约 1 分钟 → 8 秒 |
| diting-firmware-setup | `rules` 里 `$(CC)` 写成 `$(DEB_HOST_GNU_TYPE)-gcc` | 约 2 分钟 → 10 秒 |
| qcom-va-driver | `control` 里工具标 `:native` | 约 4 分钟 → 15 秒 |
| sensors | libssc 的 meson 调用带 `--cross-file`；iio-sensor-proxy 走 `$BP -d` | 3 分 38 秒 → 51 秒 |
| cellular-settings | `rules` 认交叉（4.9.1）；`control` 里工具标 `:native` | 44 分钟 → 1 分 44 秒 |
| fastrpc | `./configure --host=aarch64-linux-gnu`，两个库取 arm64 的 | 约 2 分钟 → 十几秒 |
| ffmpeg、ffprobe | configure 加 `--enable-cross-compile --cross-prefix=…`；运行时库清单用目标的加载器读 | 约 55 分钟 → 2 分 22 秒 |
| hexagonrpcd、内核 | 本来就是交叉的 | — |
| libcamera、ModemManager | 没做，仍在 arm64 chroot 里模拟 | 44 分钟、20 分钟；先靠指纹缓存（4.2） |

#### 4.9.1 Rust 的交叉

`cargo build --target aarch64-unknown-linux-gnu`，链接器是 `aarch64-linux-gnu-gcc`。
Rust 的工具链全部来自 Debian 自己的包，不装 rustup：

- **标准库**：rustc 只带主机构架的 std。Debian 把 std 的 rlib 放在 `libstd-rust-dev`
  里（`libstd-rust-<系列>` 只是编译器自己的驱动库，别认错），于是给 arm64 装同一个
  包、**同一个版本**，它会落在 rustc 给目标架构找库的地方（`<sysroot>/lib/rustlib/
  aarch64-unknown-linux-gnu/lib`）。主机用的是哪个版本，是拿 rustc 实际读的那个 rlib
  文件用 `dpkg-query -S` 反查出来的，不写死（`buildd_rust_target`）。
- **GTK 4 这些系统库**：`-sys` crate 用 pkg-config 找。pkg-config crate 在交叉时
  默认拒绝工作，要用 `TARGET_PKG_CONFIG_ALLOW_CROSS=1` 明确告诉它"已经配好了"
  （注意是小写的目标名那套变量之外的一个，与架构无关），库的位置由
  `PKG_CONFIG_LIBDIR` 给。这里不需要 sysroot：arm64 的库就装在同一个根里。
- **测试**：`cargo test --target …`，测试程序是 arm64 的，在 qemu 下跑，16 项照常通过。

#### 4.9.2 怎么验证的，结果

交叉编出来的二进制做不到与原生逐字节相同：编译器是同一个源码包的交叉版
（14.2.0-19cross1 对原生的 14.2.0-19），构建修订不同。所以验收不是字节，而是
拿每个包和**同一天在 arm64 chroot 里模拟编出来的参照**比：

1. 包里的文件：路径、权限、大小逐项相同（只有编译出来的文件差几十到一百来个字节）；
2. control 里的 `Depends` 等字段相同；
3. 每个 ELF：机器是 AArch64，`NEEDED` 的库相同；
4. 加固标记相同：fortify 符号数、栈保护、RELRO、`BIND_NOW`——相同就说明
   `dpkg-buildflags` 的那套选项在交叉里原样生效了；
5. 在 qemu 下真的运行：`--help` 能答（iio-sensor-proxy 的两个程序正是 Debian 给这个包
   写的 autopkgtest；cellular-settings 起得来，加载的是发行版自己的 arm64 版 GTK 4）。

七个包全部通过这五条。另外：mobile-config-firefox 与参照**逐字节相同**（它没有编译）；
ffmpeg 的编码器、解码器、封装、滤镜、协议清单与参照逐行相同，40 个共享库相同，
用 libx264 编同一段测试视频，两边的 H.264 码流逐字节相同。

参照和现在的产物各存了一份在 Mac 的 `ubuntu-diting/output/` 下：
`debs-emulated-20261128/`、`ffmpeg-emulated-20261128/`，和 `debs-cross-20261128/`、
`ffmpeg-cross-20261128/`。

#### 4.9.3 踩过的坑（都改在代码里了）

1. **`mk-build-deps` 要 `equivs`**，devscripts 只是推荐它。
2. **构建依赖里的工具没标 `:native`，就会被当成 arm64 的包。** `build-essential`、
   `cargo`、`rustc` 都是。而 arm64 自己的"原生 gcc"包名恰好也叫
   `gcc-14-aarch64-linux-gnu`，和交叉 gcc 撞路径——apt 带 `-y` 就自作主张把交叉工具链、
   主机的 gcc、rustc 全卸了去换成 arm64 的，交叉 chroot 被它当场拆掉。两道防线：
   我们自己的 control 文件里工具一律 `:native`（Debian 对可交叉构建的包的标准写法，
   原生构建时等价）；交叉 chroot 里 apt 设 `no-remove`，装不上就报错，永远不许卸。
   另外，这类步骤的输出不要再丢进 `/dev/null`——这次是因为藏了输出才没第一时间看见。
3. **`dpkg-checkbuilddeps` 不认 `:native`**（连 `quilt:native` 都报不满足；`mk-build-deps`
   倒是会正确翻译）。所以交叉模式下 `dpkg-buildpackage -d`，依赖已经由
   `mk-build-deps` 按正确语义装好。
4. **`dpkg-shlibdeps` 要在包数据库里找到目标的 `libc6`。** 交叉工具链自带的 libc 不算数。
   交叉 chroot 一开始就装 arm64 的 `libc6`、`libgcc-s1`、`libstdc++6`。
5. **`Multi-Arch: same` 的包在两个架构上必须同版本。** 主机的 cargo 来自 backports，
   顺带把 `libcurl4t64`、`libnghttp3-9`、`libngtcp2-16` 带成了 backports 版本；arm64 的
   同名包默认只能取 trixie 的版本，对不上，apt 就装不进任何依赖它们的 arm64 库
   （整个 GTK 4 都卡在这）。办法是主机从 backports 取了哪些这类包，就给目标也装同版本
   的（`cross_sync_archs`）。
6. **debhelper 交叉 meson 包时用的 `debcrossgen` 已经过期**：它写的键是
   `pkgconfig = …`，meson 1.7 不认，于是"找不到给目标架构用的 pkg-config"，它自己还
   打印 "this tool is deprecated"。用 `DH_MESON_CROSS_FILE` 给 debhelper 我们自己的
   cross 文件。加固选项不受影响（验证过）。
7. **在别的架构的根里 `ldd` 不认 arm64 的二进制**：读运行时库清单改用目标自己的加载器
   `ld-linux-aarch64.so.1 --list`（它在 qemu 下跑）。
8. 小的：`time` 在 dash 里不存在（容器里用 `bash -c`，别用 `sh -c`）；Rust 的 sysroot
   布局是 `<sysroot>/lib/rustlib/…`，Debian 的 sysroot 是 `/usr`，别多写一层 `usr/`。

#### 4.9.4 还没有交叉的，和不能交叉的

- **libcamera、ModemManager** 没做。它们是从归档取源码包来重打的，control 不是我们写的：
  libcamera 的 Python 绑定要 `libpython3-dev:arm64`（多半和主机的 python3 不能共存），
  还有 Qt 的工具；ModemManager 有 GObject introspection。要试了才知道，而它们的输入
  是钉死的（补丁 + 归档版本），加了指纹缓存之后从头到尾只编一次，所以排在缓存后面。
- **rootfs 本身不能交叉**：dpkg 的维护脚本必须在 arm64 上执行。那一段靠 4.4 的基础
  rootfs 缓存，不靠交叉。

### 4.10 摄像头插件与 libcamera-doc（已做，2026-11-28 晚）

机主当晚定的两条：PipeWire 的摄像头插件要对着我们重打的 libcamera 0.7.1 重编；
`libcamera-doc` 暂时不编。

**PipeWire 的摄像头插件。** Debian 13 的 PipeWire（1.4.2）把它的摄像头插件
（`libspa-0.2-libcamera`，一个共享库）链在 libcamera 0.4 上，而我们的补丁打在 backports 的
0.7.1 上（soname 不同，两个库并存）：直接用 libcamera 的程序走打过补丁的 0.7.1，走 PipeWire
的程序（浏览器里的网页摄像头）走没打补丁的 0.4.0。1.4.2 的插件源码对 0.7 编不过（libcamera
的 API 变了），PipeWire 自己重写了一遍，1.4.9 的能编。所以有了
`scripts/build-pipewire-libcamera.sh`（`make pipewire-libcamera`，要先 `make libcamera`）：

- **源码**：trixie 的 1.4.2 一整棵树，只把 `spa/plugins/libcamera` 换成 trixie-backports 的
  1.4.9 的（两个都 `apt-get source`，Debian 自己的补丁都打上）。插件是对着镜像里那个
  PipeWire 的 spa 头文件编的（1.4.2 与 1.4.9 是同一个 1.4 分支，接口相同）。
- **构建**：用 PipeWire 自己的 meson；`meson_options.txt` 里的 feature 选项全部关掉，只留
  插件要的四个（`spa-plugins`、`support`、`audioconvert`、`libcamera`），只编这一个目标。
  加固选项是 `dpkg-buildflags` 给目标架构的那套，从命令行传给 meson（交叉时 meson 不认
  `CFLAGS` 这些）。在交叉 chroot 里编，11 秒。
- **包**：`libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb`——归档的那个包的文件、名字和
  严格的依赖（`libspa-0.2-modules (= 1.4.2-1)`），版本高于归档的，`Breaks`、`Replaces`、
  `Provides` 了 `pipewire-libcamera`。设备包（0.7.39 起）带一份 apt 钉版
  （`etc/libspa-libcamera-diting.pref`，`Pin: version *diting*`，优先级 1001），归档的同名包
  替换不了它。
- **核对**：AArch64；`NEEDED` 里是 `libcamera.so.0.7`，没有 0.4；导出 spa 插件的入口
  `spa_handle_factory_enum`；在 qemu 下 `dlopen` 并枚举，三个 factory 都在
  （`api.libcamera.enum.manager`、`api.libcamera.device`、`api.libcamera.source`）。
- **接进了哪里**：`build-rootfs.sh` 和 libcamera 那组包一起装；`verify.sh` 查镜像里插件的
  版本带 `diting`、并且没有归档的 `libcamera0.4`；从零构建的 `libcamera` 阶段
  （`ci/build-fromzero.sh`）连它一起出。从零构建之外，`make release` 之前要自己先跑
  `make libcamera pipewire-libcamera`（两个目标都没有前提）。

不重打整个 PipeWire 的原因：要五十个构建依赖，还会换掉整条音频栈的包；这里只换其中一个
包的一个文件。**没测的**：走 PipeWire 取摄像头在手机上能不能出图——今天没有刷机。

**libcamera-doc 不编。** 没有镜像装它，而冷启动时它那一套构建依赖（TeX Live 等）在模拟下要
21 分钟才装完，文档本身另算。`build-libcamera.sh` 改了三处：构建依赖只装架构相关的
（`apt-get build-dep --arch-only`）；在归档的 `debian/rules` 里、meson 选项的前面加一行
`-Ddocumentation=disabled`；`dpkg-buildpackage -B`，只出架构相关的包。改 rules 的那一步是
一个写进 chroot 的小脚本（带引号的 here-document，只有一层引号）：rules 里没有它要找的那一行
就以非零退出，构建停在那里。脚本变了指纹就变，libcamera 因此重编一次：**35 分 14 秒，13 个包**（之前 14 个），其中编译 2080 秒、
装构建依赖 2 秒。和之前带文档的 43 分 29 秒比，文档本身省了约 8 分钟；这台服务器的 chroot 里
TeX Live 早就装着，冷 chroot 上另外省的是装它的那 21 分钟。第一次跑 36 秒就停了：模拟那条路的
`$BP` 已经带 `-b`，不能再加 `-B`（A.3 第 23 条），改完通过。插件跟着对着新的 `libcamera-dev` 重编，12 秒。

## 5. 目标流程

**开发回路**（x86_64 服务器，或任一台 arm64 机器）：

```
改补丁/配置 → make kernel（增量）
           → make packages（指纹没变的跳过）
           → make rootfs-update PROFILE=owner（基础镜像：拷贝、挂载、对账列表、装变化的本地包、定稿、fsck）
           → make owner-release（稀疏镜像）→ 刷机
```

**发布回路**（GitHub Actions，原生 arm64）：第 4.7 节的并行 job；基础 rootfs 每次刷新
或重建；`ROOTFS_FORCE_FROMZERO=1` 时所有缓存都绕开，用来校准。

两套回路用同一批脚本，差别只在"缓存开不开"和"在哪台机器上跑"，避免两套实现漂移。

## 6. 实施顺序与验证

每一期单独可以停，都以"产物不变"为验收标准。第 0 期先拿到基线，否则后面说不出
省了多少。

**第 0 期：基线与计时（不改任何行为）——已做（2026-11-28 下午）**

- **阶段秒数**：`output/fromzero/status.tsv` 里仍然只有上午那轮的前四个阶段
  （check-host 2 秒、sources 2 秒、kernel 2156 秒、packages 575 秒）——按机主的指令
  没有再跑旧的从零构建，其余阶段的秒数只能由新流水线自己来补。各包单独构建的
  秒数在 1.2。
- **`build-rootfs.sh` 的分段计时**：加上了。每个段结束打一行 `[timing]`，结束时整张
  表进 `output/logs/rootfs-timing.log`。Plasma 那一步的 apt 输出每行带脚本开始以来的
  秒数（`stamp`，`lib.sh`），写进 `output/logs/rootfs-desktop.log`；下载、解包、配置
  三段由最后一条 `Get:`/`Fetched`、最后一条 `Unpacking` 的时间分出来。
  在 x86_64 服务器上从零跑一遍 owner profile（全部本地包都在，`verify` 的 73 项里
  除了"内核树不在这个检出里"那一项都过）：

  | 层 | 段 | 秒 | 占比 |
  | --- | --- | --- | --- |
  | 基础 | debootstrap | 80 | 4% |
  | 基础 | 基础包（update、full-upgrade、`packages.list`） | 246 | 13% |
  | 组装 | 本地包 | 307 | 17% |
  | 组装 | ffmpeg 的库和两个二进制 | 16 | 1% |
  | 基础 | 桌面的源（`apt-get update`） | 13 | 1% |
  | 基础 | Plasma：下载（1338 个包，1007 MB，11.5 MB/s） | 119 | 6% |
  | 基础 | Plasma：解包 | **690** | **37%** |
  | 基础 | Plasma：配置（含触发器） | 307 | 17% |
  | 基础 | 桌面其余（mobile-config-firefox、sddm、kwinrc） | 12 | 1% |
  | 检查 | `dpkg --verify` | 23 | 1% |
  | 定稿 | 系统配置 | 10 | 1% |
  | 定稿 | 清理 | 0 | |
  | 检查 | 包列表（和 public 树的检查） | 1 | |
  | 定稿 | mkfs（10 GB 镜像） | 19 | 1% |
  | 检查 | fsck | 1 | |
  | | **合计** | **1844（30 分 44 秒）** | |

  镜像里 1794 个包（其中 16 个是本地构建）、15 万个文件和目录、5.58 GB 数据，
  放在 10 GB 的镜像里。读法：

  - **解包是最大的一段**（37%），不是上午以为的下载或配置；配置其次（17%）。
    两者都是 dpkg 在模拟下逐包干活，没有并行可讲：要么少装（桌面减肥），要么
    不重装（4.4）。
  - **基础层合计 1467 秒（24.5 分钟，80%）**：这就是基础 rootfs 缓存命中之后能省掉
    的，之后一遍从零只要组装加定稿的 6 分多钟。
  - **本地包那 5 分钟**（307 秒）偏多。是哪个包花的没有量（那一段的输出没有时间戳），
    猜是内核包的 postinst（`update-initramfs` 和 boot 镜像钩子）。4.4 里"本地包没变
    就不重装"针对的就是它。
  - mkfs 加 fsck 一共 20 秒：4.8 里"把镜像缩到 7 GB"省不了什么时间，只是少占磁盘。
- **两份 `rootfs-packages-*.tsv`**：owner 的有了（和计时日志、带时间戳的 Plasma 日志、
  `verify` 的日志一起存在 Mac 的 `ubuntu-diting/output/rootfs-baseline-20261128/`）；
  public 的在 2026-11-28 晚有了：`make release` 的 public 那一半从零跑了一遍，
  `build-rootfs.sh` 1940 秒（32 分 20 秒），连同出稀疏镜像、xz 压缩、切分，整个目标
  35 分 12 秒。1793 个包，15 万个文件和目录，5.58 GB 数据。各段和 owner 那一遍几乎一样
  （debootstrap 83、基础包 253、本地包 342、ffmpeg 16、Plasma 的下载 168 / 解包 688 /
  配置 308、`dpkg --verify` 23、mkfs 24 秒）：差出来的 96 秒在下载（网络）和本地包那一段
  （多了 libcamera 那组和摄像头插件）。基础层合计 1524 秒（25.4 分钟，78%）。
  owner 镜像（`make owner-release`，同样从零）同一晚也跑了一遍：`build-rootfs.sh` 1887 秒
  （31 分 27 秒），整个目标 31 分 42 秒，1793 个包。所以完整的 `make release`（两个镜像，
  各装一遍）在这台机器上约 67 分钟，其中约 50 分钟是两遍基础层——这就是第 2 期要省的。
- **原生 arm64 的基线**：没有做。要么在 Actions 上手工触发（得先把工作区提交、推送），
  要么用手机（占它两三个小时和 25 GB 以上的空间），都得机主定。

**第 1 期：不改变产物的重排**

| 改动 | 状态（2026-11-28） | 验证 |
| --- | --- | --- |
| **交叉构建**（4.9，上午的方案里没有） | **已做**：七个包和 ffmpeg | 与模拟编的参照比文件、依赖、加固标记，在 qemu 下运行（4.9.2） |
| `sensors`、`libcamera` 进 buildd chroot（4.3） | **已做** | 与归档的同版本二进制包比文件列表（rootfs 副本那条路在 Debian 13 上从来没有产物可比） |
| 本地包指纹缓存（4.2） | **已做** | 连续构建两次，第二次全部跳过（4 秒）；强制重编的产物与 stamp 的哈希相同（4.2） |
| PipeWire 的摄像头插件重编、钉版（4.10） | **已做** | 交叉 chroot 里编出；ELF 的机器、`NEEDED`、导出的入口核对过，qemu 下 `dlopen` 枚举出三个 factory；public 镜像的 `PACKAGES.tsv` 里是 `1.4.2-1+diting1` |
| `libcamera-doc` 不编（4.10） | **已做** | **已做，真跑通过**：35 分 14 秒，13 个包（之前 14 个，少的是 `libcamera-doc`）；第一次跑 36 秒就停在 `-b` 和 `-B` 不能并存上，改了之后通过 |
| `make release` 同时出 public 和 owner 两个镜像（机主 2026-11-28 晚定的） | **已做**：`release: public-release owner-release`，public 那一半有了自己的目标，从零构建的 release 阶段只跑它 public 那一半 35 分 12 秒，owner 那一半（从零，`FORCE_ROOTFS=1`，带公钥）31 分 42 秒；这次是分两步起的，两步和新的 `make release` 相同 |
| 阶段并行、owner/public 并行（4.6） | 没做，而且优先级降了：本地包全部加起来从约 2.7 小时降到了约 6 分钟，并行能省的所剩不多；真正的剩余在 rootfs 的那 25 分钟，那是 4.4 的事。另外"一次只跑一份构建"是机主的规矩，阶段并行要重新和机主确认 | 产物与串行时相同 |
| cargo 的缓存目录放进 `work/`（4.6） | 没做，收益也小了：cellular-settings 交叉编一共 1 分 44 秒 | 产物相同；记下省下的时间 |
| `mobile-config-firefox` 在主机上构建 | 没单独做：交叉构建只要 8 秒，与参照逐字节相同 | — |

做完这一期里已做的两项，x86_64 服务器上从头出全部本地包的时间：内核约 36 分钟 +
本地包约 6 分钟 + libcamera 35 分钟 + ModemManager 20 分钟。上午的估计是内核之外
约 2.7 小时。

**完整的 `make release`（两个镜像）作为一条命令跑了两遍**（2026-11-28 夜；两棵树都是现成的，
走续跑；owner 那一半带 `ROOTFS_SSH_PUBKEYS`）：

| | 第一遍 | 第二遍（libcamera 那组、插件、ModemManager 改成重装之后） |
| --- | --- | --- |
| public：`build-rootfs.sh` | 560 秒 | 569 秒 |
| public：稀疏镜像、xz、切分 | 约 2.5 分钟 | |
| owner：`build-rootfs.sh` + 稀疏镜像 | 556 秒 + 十几秒 | 570 秒 + 十几秒 |
| 整个 `make release` | 21 分 38 秒 | 22 分 10 秒 |

续跑时各段（第一遍，两半几乎一样）：基础包 50 秒、**本地包 380 秒**、ffmpeg 4、桌面的源 33、
桌面的下载/解包/配置 0、桌面其余 12、`dpkg --verify` 44、系统配置 10、mkfs 23。读法：

- **基础层从 25 分钟降到了一分半钟**（从零时 1524 秒）：这是 4.4 的基础 rootfs 能省下多少的
  实测——续跑就是这样一件事，只是它靠"那棵树还在"，没有对账，也不能复用给别的树。
- **本地包那一段成了大头（380 秒，68%）**：每个本地包都 `--reinstall`，内核包的 postinst
  （`update-initramfs`、boot 镜像的钩子）这些在模拟下慢。4.4 里"本地包没变就不重装"针对的
  就是它。
- 续跑出的镜像比从零的多约 5100 个文件（155253 对 150085）、多 43 MB：几乎全是
  `/var/lib/swcatalog/icons`（AppStream 的图标缓存，5119 个）。为什么从零的那两份里没有
  它们，没有查。4.4 的对账要把这类差异分清楚。
- 第一遍之后改的：libcamera 那组和 ModemManager 的安装行原来没有 `--reinstall`（其他本地包
  都有），续跑时同版本的新包——改了补丁没升修订号——进不了镜像。第二遍是带着这个改动跑的：
  日志里两半都是 libcamera 那组和插件 6 个包 `reinstalled`、ModemManager 2 个 `reinstalled`，
  第一遍是 `already the newest version`。两个镜像里现在是 20:06 那次编的 libcamera（不编文档的）
  和对着它重编的插件。

**第 2 期：基础 rootfs（4.4）**

- 新目标 `make base`、`make rootfs-update`；`build-rootfs.sh` 拆成基础/组装/定稿三段，
  从零路径仍然走同三段（基础段从 debootstrap 开始）；基础段带对账（4.4）。
- 从零构建不再装三遍：`release` 和 `owner-release` 共用一份基础，各自定稿。
- 验证：同一输入下，"从零"与"基础 + 更新一次"的包列表逐行相同；往列表里加一行、
  删一行、改一行排除后，对账出的树与从零构建的包列表逐行相同；全量文件对比，
  差异分类后写成回归门；public 树的固件/密钥检查不变；`make verify` 全过。
- 风险：更新式构建与从零的差异需要人工看一遍才能定下允许清单，这一步不能省。

**第 3 期：CI 并行与内核线（4.5、4.7）**

- workflow 拆 job，加 `actions/cache`；`ci/tests.sh` 的断言跟着改。
- "只换内核出 boot 镜像"做成一个目标，并写明 initramfs 的输入集合和它变了的信号。
- 验证：一次只改内核补丁的手工触发，看哪些 job 命中缓存、总时长是多少。

**可选的一期：桌面减肥（4.6 第 3 条）**——会改变产物，单独做，逐项核对。

## 7. 不建议做的

- **把内核从 deb 改成裸文件塞进 `/boot`。** 会丢掉手机上 `apt` 升级内核、postinst
  重生成 initramfs 和 boot 镜像这条验证过的路；我们的 initramfs 离不开 rootfs。
- **跳过 dpkg 的触发器、ldconfig、图标缓存来换速度。** 那些就是产物的一部分。
- **在 x86_64 上想办法让 qemu 变快。** 换版本能得一点，但倍数是结构性的
  （14 倍），不如把这几步挪到原生机器，或者用缓存不做。
- **追求"无限次增量更新永远等于从零"。** 做 TTL 和发布从零就够。

## 8. 待核实

- `release`、`owner-release`、`verify` 三个阶段：2026-11-28 晚在 x86_64 服务器上各跑过一遍
  （单独起的目标，不是从零构建的那条链，见第 6 节）。GitHub Actions 上的从零构建仍然没有
  走到过它们。
- Plasma 的安装在模拟下，下载、解包、配置、触发器各占多少（`build-rootfs.sh` 现在会
  把这三段分别打出来，见第 6 节第 0 期的结果）。
- 手机上做完整的一遍 rootfs（含 Plasma）要多久，内存和存储够不够（一轮要
  25 GB 以上）。
- Mac 上 Docker 原生跑 `ci/Dockerfile` 与 `build-rootfs.sh` 是否可行：磁盘、
  绑定挂载、`--privileged`、`mkfs.ext4 -d`。
- 在 buildd chroot 里生成的 initramfs 与在完整 rootfs 里生成的，文件列表是否相同
  （决定 4.5 的第 1 种做法能不能覆盖更多情况）。
- overlayfs 方案（4.4 的第二种形式）到底有哪些坑；如果基础镜像方案够用，可以不试。
- GitHub 缓存与 artifact 的容量上限、托管 arm64 runner 的核数和磁盘（决定 4.7
  里基础 rootfs 放哪、能不能每个包一个 job）。
- 交叉构建只在 x86_64 服务器上跑过。在 arm64 主机上，改过的这些脚本走的还是原来的
  原生路径（`buildd_setup cross` 在 arm64 上等于平的 `buildd_setup`），但**改完之后
  没有在 arm64 上重跑过**：手机上或 CIX 主机上的下一次构建就是它的第一次验证。
- 交叉构建出来的包上过手机一次：2026-11-28 夜里那份 owner 镜像（16 个本地包都在，其中交叉编的
  十来个），起得到登录界面。上面那五条验证都是静态的和 qemu 下的；这些包在手机上除了启动
  （内核、设备包、ffmpeg）都还没有被用到。
- **走 PipeWire 取摄像头在手机上能不能出图，没有测过。** 归档的插件链在
  `libcamera0.4`（没打补丁）上的问题已经解决了：对着 0.7.1 重编的插件进了镜像（4.10），
  镜像上了手机（2026-11-28 夜），摄像头没有试过。
- 本地包那一段（307 秒）里时间花在哪个包上，没有量。

## 附录：交接注意事项（2026-11-28，晚更新）

给接着做这件事的人：新会话、或过几天的机主。

### A.1 这一天的成果停在哪儿

- 迁移本身（Ubuntu 26.04 + Phosh → Debian 13 + KDE Plasma）在分支 `debian13` 上：
  **checkpoint `e9b5cb1`**（机主 2026-11-28 晚定的；没有推送，分支没有上游），晚上的这一轮
  在它之后是 `60b84c6`、`a334433`（代码和测试）和各自紧随的文档提交，以及 2026-11-29 的一对（账户改成
  `debian`、交接文档 `docs/DEBIAN13_PORT_STATUS.md`）；都还没推送。夜里机主刷了 12:56 UTC
  的那份 owner 镜像（见下），之后的修复还没有上手机。
- 上午（模拟）做到的：
  - 内核从零交叉编译通过（36 分钟）。设备包、fastrpc、hexagonrpcd、qcom-va-driver、
    diting-firmware-setup、mobile-config-firefox、modemmanager（1.24.0，三个补丁原样
    适用）、ffmpeg、cellular-settings 0.1.1（0 警告，16 项测试）都在 Debian 13 上编出来了。
  - `build-rootfs.sh`：debootstrap、装基础包和本地包、装 KDE Plasma 这一段从零跑过；
    后半段（Maliit、sddm、校验、配置、出镜像）是在续跑的树上跑通的（退出码 0）。
    `verify.sh` 对那份镜像 57 项通过，失败的 7 项都是因为那次用的是替身包
    （`output/logs/verify-scratch-rootfs.log`，在服务器上）。
- 下午做到的：
  - `ci/tests.sh` 307 项全过（上午 225 项）。
  - **`sensors` 和 `libcamera` 在 Debian 13 上编出来了**（4.3），libcamera 需要补丁
    0006（对焦补丁的 `YamlObject` 在 0.7.1 里叫 `ValueNode`）。
  - **七个包和 ffmpeg 改成了交叉构建**（4.9），每个都和模拟编的参照核对过。
  - **本地包的指纹缓存**（4.2）：十个构建脚本各接了三行；同样的输入第二次不再编
    （七个快包 + ffmpeg：5 分 14 秒 → 4 秒；libcamera 43 分 29 秒 → 0 秒；
    ModemManager 18 分 04 秒 → 0 秒）。
  - `build-rootfs.sh` 有了分段计时，并且**从零跑通了一遍 owner 的 rootfs**：30 分 44 秒，
    1794 个包，16 个本地包都在，`verify` 73 项里只有"内核树不在这个检出里"那一项不过
    （第 6 节第 0 期）。这份镜像和上午的一样，没有上过手机，也没有 SSH 密钥。
  - `make packages` 里的 ffmpeg 运行时包列表是齐的（66 个包）、`build-info.txt` 在——
    上午留下的那份 `runtime-packages.txt` 是空的，见 A.3 第 13 条。
- **晚上做到的**（机主定了六条：建 checkpoint、`make release` 要的、`libcamera-doc` 暂不编、
  PipeWire 的摄像头插件要重编、AGENTS.md 补上、解释"阶段并行"；随后又定了一条：`make release`
  同时出 owner 和 public 两个镜像）：
  - checkpoint `e9b5cb1`；AGENTS.md 补上了 debian13 分支、两个远程检出、builder 镜像和
    三条规矩（§5）。
  - **PipeWire 的摄像头插件**对着我们重打的 libcamera 0.7.1 编成了本地包（4.10），设备包
    0.7.39 钉版；交叉 chroot 里 11 秒；两个镜像里都是它，归档的 `libcamera0.4` 不再进镜像。
  - **`make release` 同时出两个镜像**：`release: public-release owner-release`，public 那一半
    有了自己的目标。
  - **public 镜像从零出了一遍**：35 分 12 秒，`output/release/ubuntu-diting-20261128/`。
  - **owner 镜像从零出了一遍**：31 分 42 秒（`build-rootfs.sh` 1887 秒），带机主的两把公钥，
    `output/owner/`（boot.img、vendor_boot.img、5.3 GB 的稀疏 rootfs.img）。
  - **`make release` 作为一条命令完整跑了两遍**（续跑模式，两个镜像；第 6 节）：21 分 38 秒和
    22 分 10 秒。第二遍之后 `make verify` 还是 76 项里 75 过。
  - **`libcamera-doc` 不编了**：真跑通过，35 分 14 秒、13 个包（`libcamera-doc` 没有了）；
    插件跟着对着新的 `libcamera-dev` 重编，12 秒。
  - `make verify`：76 项里 75 过。不过的是"内核树不在这个检出里"，跳过的是主机侧的 boot
    镜像（这个流程不产出它们）。第一次跑时新加的两条摄像头检查不过，是检查本身写错了
    （以为 `status` 里 `Version:` 紧跟在 `Package:` 后面），已改；改完三条摄像头检查都过。
  - `ci/tests.sh` 382 项全过。
- **夜里：owner 镜像第一次上了手机**（机主刷的，12:56 UTC 那份），起到了登录界面。USB 网络按设计
  由 Mac 手动用 172.16.42.2（手机不发地址）。顺着它修了四处，全文在
  `ubuntu-diting/docs/KNOWN_ISSUES.md` 开头那一条：
  - 首次启动的固件提取失败（Debian 13 的 `fsck.erofs` 没有 `--path`），所以没有固件、没有重启：
    diting-firmware-setup 0.1.5 改成只读挂载 vendor 镜像，并让服务在包版本变化后自己再试；
    在手机上用 `--build-only` 只读干跑过。
  - 根分区第一次挂载报了一条 ext4 错误：盘上有一块不是镜像里的样子（最可能是刷写所致，内核扩容
    三次复现均不出）。设备包 0.7.40 让 initramfs 在镜像的第一次挂载前先 `e2fsck -f -p`。
  - 登录界面的键盘按钮成了角落里的小字（breeze 主题要的图标不存在）：镜像里换成改过的
    `breeze-diting`，键盘在登录页的大按钮一排里；`ci/preview-login-screen.sh` 在服务器上预览过。
  - smartd 每次启动失败（手机的存储没有 SMART）：桌面列表里去掉 plasma-disks。
  - `ci/tests.sh` 435 项全过；只重建了 owner 镜像（10 分 12 秒），`ROOTFS_PROFILE=owner make verify`
    81 项里 80 过。机主随后刷了它：固件在第一次启动就提取、安装、重启（82 秒），之后三次启动
    没有 ext4 错误。新暴露的：`diting-audiopd.service` 每次启动失败（ADSP 的 audio PD）。
  - **登录用户改成 `debian`**（机主 2026-11-29）：`ROOTFS_USER` 的默认值；续跑的树里原来的
    `ubuntu` 被改名、家目录跟着搬。`add-ssh-key.sh`、`qemu-test.sh`、文档和 AGENTS.md 跟着改；
    `ci/tests.sh` 458 项。
- **没做到的**：基础 rootfs（4.4）；libcamera、ModemManager 的交叉；Plasma 会话一次都没登录过
  （Maliit 键盘、桌面在手机上的样子都还没看到）。

### A.2 服务器上现在有什么（`ssh mt8788-build`）

| 位置 / 名字 | 是什么 | 谁的 |
| --- | --- | --- |
| `~/k50ultra/diting-ubuntu-debian13/` | debian13 工作树的检出（与本地一致，未提交的改动也同步了）。`output/debs/`：现在的一套本地包——**交叉编的**：device-xiaomi-diting、fastrpc、hexagonrpcd、qcom-va-driver（含 tests 和 dbgsym）、diting-firmware-setup、mobile-config-firefox、libssc-diting、iio-sensor-proxy、cellular-settings；**模拟编的**：linux-image、modemmanager 那一组、`libcamera/` 里那 14 个。`output/ffmpeg/`：交叉编的 ffmpeg、ffprobe、`runtime-packages.txt`、`build-info.txt`。`output/cache/`：指纹缓存的 stamp（4.2），每个包一个；删掉这个目录，下一次每个包都重编。`output/logs/`：各包的构建日志、`rootfs-timing.log`、`cross-deps.log`、会话日志 `d13-*.log`（`d13-<包>-cross.log` 是交叉那几轮，`d13-afcheck.log` 是补丁 0006 的单文件试编、`ci-tests-20261128b.log`；晚上：`d13-release.log` 是 public 镜像那一轮、`d13-owner-release.log` 是 owner 镜像、`d13-libcamera-doc.log` 是不编文档之后的 libcamera、`d13-release-both.log` 和 `d13-release-both2.log` 是完整的 `make release` 那两遍、`d13-owner-fix.log` 是带着手机上那几处修复重建的 owner 镜像、
`d13-verify.log`）。`output/debs/` 里还有 `libspa-0.2-libcamera_1.4.2-1+diting1_arm64.deb`（4.10）。晚上出的两个镜像：`output/release/ubuntu-diting-20261128/`（boot.img、vendor_boot.img、稀疏的 rootfs.img、刷机脚本、安装说明、包列表、校验和）和同名 `.tar.xz`（一个 1.4 GB 的分卷）；`output/owner/`（同样三样加 BUILD-INFO、PACKAGES.tsv，不带压缩；2026-11-28 16:06 UTC 那份带着
夜里那几处修复）。`output/debs/` 里 diting-firmware-setup 是 0.1.5、device-xiaomi-diting 是 0.7.40
（旧版本的包还并排放着）。`output/owner-ssh/owner.pub`：owner 镜像里放的两把公钥（Mac 上的 `diting_debug_key` 和 `id_rsa`），在 `.gitignore` 范围内。`work/rootfs-public/`：public 那棵树。`work/build-chroot-trixie-arm64`：arm64 buildd chroot（libcamera、ModemManager 在这里编）；`work/cross-chroot-trixie-amd64`：交叉 chroot；`work/rootfs`：晚上从零装出来的一棵完整的 owner 树——**带着 "debootstrap 已完成" 的标记，再跑 `build-rootfs.sh` 会在它上面续跑而不从零**（要从零就 `FORCE_ROOTFS=1`）；`output/ubuntu-diting-rootfs-trixie-arm64.img`（10 GB）、`rootfs-packages-trixie.tsv` | 本会话，留给后续用 |
| `~/k50ultra/scratch/debs-emulated-20261128/`、`scratch/ffmpeg*` | 从 Mac 推回去做对比用的参照副本（服务器的 `output/debs` 里已经没有模拟编的那几个包了） | 本会话 |
| `~/k50ultra/diting-ubuntu-debian13-fz/` | 被停掉的从零构建。`output/debs/`：那一轮编的内核包等；`output/logs/kernel-build.log`；`output/fromzero/status.tsv` 和各阶段日志；`work/kernel-obj`（5.3 GB，增量内核构建可以续用）、`work/kernel-src`、`kernel/upstream`（2.1 GB）。装到一半的 rootfs 树已删：它带着"debootstrap 已完成"的标记，留着的话不加 `FORCE_ROOTFS` 跑 rootfs 脚本会在它上面静默续跑 | 本会话 |
| 镜像 `diting-builder:debian13` | 按修好的 `ci/Dockerfile` 重建的 builder 镜像 | 本会话 |
| 容器 `diting-kernel`、`diting-ffmpeg`，镜像 `diting-kernel:*`、`diting-ffmpeg:*`、`diting-builder:driver-fix`，检出 `~/k50ultra/diting-ubuntu/`、`~/k50ultra/diting-ubuntu-driver-fix/` | 别的会话的 | **不要动**（AGENTS.md §1、§3.1） |

Mac 上的存档（都在 `diting-ubuntu/ubuntu-diting/output/` 下，`.gitignore` 里）：
`debs-emulated-20261128/`（35 个模拟编的参照包，带 `SHA256SUMS`）、
`ffmpeg-emulated-20261128/`、`debs-cross-20261128/`（现在服务器上的那一套）、
`ffmpeg-cross-20261128/`，以及 `release-20261128/`：2026-11-28 夜两个镜像的整套（`release/` 是
public，`owner/` 是 owner，各带 boot.img、vendor_boot.img 和约 5.3 GB 的 `rootfs.img`，共 10 GB），
各轮日志，新的 libcamera 那组和插件、设备包 0.7.39。镜像文件的校验和逐个和服务器上算的对过
（owner 那份的 `SHA256SUMS` 是归档时补的，`build-owner-release.sh` 自己不出）。

- 构建怎么起的（主机 tmux 里跑一个 `--rm --privileged` 的 `diting-builder:debian13`
  容器，检出挂在 `/src`，容器里先挂 binfmt_misc 再 `make <目标>`，输出进
  `output/logs/d13-<名字>.log`，末行 `EXIT=`）。容器统一叫 `diting-d13-run`：
  同名容器不能并存，这就是"一次一份"的保险。会话名 `k50ultra-d13-<名字>`。
- 那两个别人的容器里只有 `sleep infinity`。
- 检出的 `work/`、`output/` 里很多文件是 root 的（容器以 root 跑）：删要
  `sudo -n`。fallen 不在 docker 组：`sudo -n docker`。
- qemu 的 binfmt 登记（`qemu-aarch64` → `/usr/bin/qemu-aarch64-static`，`F` 标志）是
  在容器里做的，主机重启后失效。`ci/build-fromzero.sh` 会自己做这一步；单独起容器
  时要自己做（`docs/VIDEO_ENCODE.md` 12.1）。交叉 chroot 也靠它跑测试和 arm64 的工具。
- 这台服务器到 `deb.debian.org` 约 10 MB/s（多次看到 11 MB/s）：网络不是瓶颈。
- 26 GB 内存、27 GB swap；15 线程全开编 libcamera 时内存用了不到 10 GB。

### A.3 这两天踩过的坑（前 12 条是上午的，都已改在分支里）

1. **deb822 的 `Components:` 是空格分隔。** 写成逗号，apt 会去找一个叫
   `main,non-free-firmware` 的组件，`apt-get update` 只给警告、照样返回 0，之后什么都
   装不了。现在更新之后会检查 `apt-cache policy vainfo`。
2. **`ci/Dockerfile` 的交叉分支没有 `libc6-dev-arm64-cross`**（Debian 的交叉 gcc 包不
   依赖它），交叉编译器会捡到主机的 `/usr/include`。已补上。在任何新的镜像或 chroot 里
   做交叉构建之前，确认 `/usr/aarch64-linux-gnu/include/errno.h` 存在。
3. **容器里看不见 binfmt_misc**，要先挂载并登记（见 A.2）。
4. **Debian 13 的 `/lib` 是指向 `/usr/lib` 的链接，dpkg 把库记在 `/usr/lib` 下**，`ldd`
   却报 `/lib/…`：`dpkg -S` 之前先 `readlink -f`（ffmpeg 的运行时包列表就是这么空掉的）。
   Ubuntu 没有这个问题，它的 dpkg 记的就是 `/lib/…`，所以这段代码以前一直好用。
5. **`lib-buildd.sh` 的 `buildd_build` 每次清空 chroot 的 `/build`**，所有包共用一个
   chroot：既让并行不可能，也会删掉上一个包留在那里的东西（今天 ffmpeg 的目标目录就是
   这样没的）。第 4.6、4.7 节的并行化要先改这里。交叉 chroot 的 meson cross 文件
   因此放在 `/etc/diting/`，不放 `/build`。
6. **带推荐依赖的安装会把意想不到的东西带进来**：`ark` → `unar` → GNUstep →
   `dpkg-dev` → `build-essential` → 整套编译器（约 250 MB）。加了包之后，用
   `apt-cache rdepends --installed <包>` 核对，或沿 Depends/Recommends 走一遍
   `/var/lib/dpkg/status`；排除用一行 `名字-`。
7. **名字从包里查，不要写死**：Plasma 的会话文件是 `plasma.desktop`，Maliit 的是
   `com.github.maliit.keyboard.desktop`，都和凭印象写的不一样。
8. **`sh -c '… <<<…'`**：dash 不认识 bash 的 here-string。`verify.sh` 里差点留下一个
   永远失败的断言。
9. **一次只跑一份相同的构建**：今天有一阵同时跑了两份 ffmpeg，纯粹互相拖慢。
10. **往正在构建的检出里 rsync 是安全的**（rsync 写临时文件再改名，运行中的 bash 读的
    是旧的 inode），但要清楚构建的下一步会读到新的东西。
11. **同步的方法**（远程只接收 rsync，AGENTS.md §3）：
    `{ git diff --name-only --diff-filter=AMRT HEAD; git ls-files -o --exclude-standard; }`
    生成文件列表给 `rsync -a --files-from`，删除的文件另外在远程 `rm`。
12. **rootfs 脚本的续跑模式会把上一轮的东西留着**（它只装、不卸）：今天续跑出来的树里
    还有上一轮带进来的编译器。做基础镜像的对账时，这正是要处理的事（4.4）。

下午的（交叉构建的那一串在 4.9.3，这里只列通用的）：

13. **上午的 ffmpeg 产物是半截的。** `output/ffmpeg/` 里只有两个二进制，
    `runtime-packages.txt` 是空的、`build-info.txt` 没有——脚本死在第 4 条那个坑上，
    修完没有重跑。`build-rootfs.sh` 拿到空的运行时包列表不会当场报错：它照样往下走，
    最早也要到在 rootfs 里跑 `ffmpeg -version` 那一步才可能发现少了库。教训：
    **"脚本修好了"和"产物是全的"是两件事**，改完脚本看一眼产物齐不齐。
14. **`time` 在 dash 里不存在。** 容器里要用 `bash -c`，不是 `sh -c`。
15. **别把 apt、mk-build-deps 这类步骤的输出丢进 `/dev/null`。** 交叉 chroot 被拆掉
    那一次，就是因为输出被藏了（4.9.3 第 2 条）。现在写进 `output/logs/cross-deps.log`。
16. **`grep a || true | tail` 的优先级是 `grep a || (true | tail)`。** `stamp_last` 第一版
    这么写，匹配到多行时返回多行，放到 `build-rootfs.sh` 里会在 Plasma 装完 40 分钟之后
    才崩。是单元测试抓到的，不是跑出来的。要写 `{ grep a || true; } | tail`。
17. **多架构下 `apt-cache policy vainfo` 只报主机架构的候选**，要查另一个架构写
    `vainfo:arm64`。
18. **测试的替身也会出错，而且错得很像被测代码的错。** 下午至少三次以为找到了真 bug，
    其实是替身里多了一个空格、变量名大小写、`case` 分支互斥。先单独把替身跑一遍再下结论。
19. **补丁"能打上去"不等于"能编过"。** libcamera 的对焦补丁 fuzz 0 打在 0.7.1 上，
    编到第 282 个目标才报 `YamlObject` 不存在——模拟下那是 19 分钟之后的事。
    当时是只重编那一个目标文件验的补丁（16 秒）。下次大改版本的移植，值得先用
    交叉 chroot 里的交叉编译器对改过的文件做 `-fsyntax-only`（不用模拟），只是这个
    还没有试过。

晚上的：

20. **引号套引号里的 sed 不可靠。** 往 chroot 里下一条 `sh -c "… sed -i '…\\…'"`，反斜杠要
    过两层引号，写错了在真跑之前看不出来：关文档那一步的第一版就是这样，换行会变成字面的
    `\n`，meson 会收到一个不存在的选项。是补测试的时候发现并改掉的，没有在构建里出过事。
    做法改成插件脚本的那样：chroot 里的步骤用**带引号的 here-document 原样写进 chroot 里的
    一个脚本文件**再执行；并且让测试拿归档真实的 `debian/rules` 把这一步实跑一遍、和期望
    的结果逐字节比（`ci/tests.sh` 第 17 节）。
21. **`case` 的模式要匹配整串。** 替身里的 `*"dpkg-buildpackage -b -us -uc"` 只在命令以此
    结尾时才中；被测的命令末尾多了 ` -B`，就不中了——于是替身"没编出包"，看上去像脚本的
    错（第 18 条的又一例）。单独把替身跑一遍才看清。
22. **`set -e -o pipefail` 下，`x="$(ls 可能不存在的通配 2>/dev/null | … | tail -1)"` 在没匹配时
    让脚本静默退出**，后面那句 `die` 永远到不了。`lib.sh` 开着这两个选项，所以这种赋值要带
    `|| true`。是给插件脚本补测试时抓到的（没有 libcamera 的包时它什么都不说就退出）；
    `verify.sh` 里同样形状的两处（内核包、设备包不在时本该跳过那一项）、`build-rootfs.sh` 的
    `latest`、`build-cellular-settings.sh` 的一处一起改了。
23. **`$BP` 里已经有 `-b`**（它出架构无关和架构相关两种二进制包）；要只出架构相关的包，不能在它
    后面再加 `-B`，dpkg-buildpackage 会拒绝（`cannot combine -b and -B`）。关文档之后第一次真跑，
    36 秒就停在这里——替身不认识 dpkg-buildpackage 的参数，这种错只有真跑能抓到。libcamera 现在
    显式用 `dpkg-buildpackage -B -us -uc`。
24. **新加的 verify 检查要先对着真镜像跑一次。** 两条摄像头检查第一次跑都不过：把 `status` 文件里
    字段的顺序想错了（`Version:` 不紧跟 `Package:`）。事实是对的，错的是检查；按 stanza 取字段之后
    三条都过。
25. **本地包的安装行要一致地带 `--reinstall`。** libcamera 那组和 ModemManager 那两行原来没有
    （其他本地包都有）：续跑时同版本的新包——改了补丁没升修订号——进不了镜像。第一遍完整的
    `make release` 之后发现的，改了之后跑了第二遍。
26. **通配符没匹配上时是原样的字符串。** 收集插件包的那几行第一版把没展开的通配符交给了 `cp`，
    插件包不在时构建会停在那里，而不是像想要的那样只警告。看代码时发现的，没有在构建里出过事；
    现在那几行在 `ci/tests.sh` 里照原样跑一遍（有包、没有包两种）。

### A.4 下一步从哪儿开始

- **libcamera、ModemManager 交叉的可行性**（4.9.4）：有了缓存，它们只在输入变了的时候
  才编，所以这件事不那么急了；要改相机或模组的补丁时每改一次就是 44 分钟或 20 分钟，
  那时候值得试一次，编不出来就保持模拟。
- 内核还没有接进指纹缓存（它有自己的 `.diting-stamp`，只管源码树的导出；`make kernel`
  在输入没变时到底做多少事，没有量过）。
- **基础 rootfs（第 2 期）**：先看第 6 节第 0 期量出来的分段，再决定先动哪一段。
- `make release`（两个镜像）和 `make verify` 在 x86_64 服务器上跑通了（2026-11-28 晚）；
  改 rootfs 的任何一期都要把它们再跑通一次当作验收——一次是两遍 rootfs，约 70 分钟模拟，
  这正是第 2 期（基础 rootfs）要省的。
- 4.4 的第一次试验其实已经有了数：续跑一遍，基础层从 25 分钟降到一分半钟，剩下的是本地包
  那 6 分多钟（第 6 节）。所以第 2 期真正要做的是两件事：把"基础"变成可以对账、可以给两棵树
  用的东西；本地包没变就不重装。`work/rootfs`、`work/rootfs-public` 两棵续跑过的树都在。
- 续跑和从零的树的差异（多出来的 AppStream 图标缓存那 5100 个文件之类）要分清楚哪些是正常的
  系统状态、哪些是上一轮留下的——4.4 的对账靠这个。
- **下一步在手机上**：12:56 UTC 那份 owner 镜像上过（见 A.1），带着修复的那份还没有。两条路：
  重新刷 `output/owner/` 的新镜像；或者不刷，在手机上装 `output/debs/` 里的
  `diting-firmware-setup_0.1.5` 和 `device-xiaomi-diting_0.7.40`（内核包要跟着重装才会重出
  initramfs），重启一次让固件提取跑起来。刷机要机主明确要求。
- 上去之后先看的是：首次启动有没有出固件包并重启、那条 ext4 错误还在不在（在的话该查刷机这一步
  了，`fastboot flash userdata`）、登录页的键盘按钮、然后才是 Plasma 会话本身（一次都没登录过）
  和摄像头（直接用 libcamera 的，和走 PipeWire 的，4.10）。
- verify 的 `rimg` 默认挑 public 镜像；只重建了 owner 时要 `ROOTFS_PROFILE=owner make verify`。
- 每一步以"产物不变"验收；发布前保留一条不带缓存的路。
- 手机：刷机要机主明确要求。今天只做过只读探测。
- 机主的三条指令见本文开头：核心全用上、x86_64 交叉 / arm64 原生、一次一份。

### A.5 要机主定的

2026-11-28 晚已经定了、也做完了的：建 checkpoint（`e9b5cb1`）；AGENTS.md 补上；`libcamera-doc`
暂不编；PipeWire 的摄像头插件重编；`make release` 同时出两个镜像。

还开着的：

- **Wi-Fi 用不了、4G/5G 用不了**（机主 2026-11-29 报的），原因都找到了，都没修：镜像里没装
  `wpasupplicant`（Debian 的 network-manager 只是推荐它）；新镜像里没有蜂窝数据连接的配置文件
  （基带是好的，注册在 CHN-CT 的 LTE 上）。全文和第一步在 `docs/DEBIAN13_PORT_STATUS.md` 第 3 节。
- **手机上现在还是 `ubuntu`**（16:05 UTC 那份镜像）：要改成 `debian`，刷带新账户的 owner 镜像，
  或者在手机上改名（要没有以 ubuntu 身份运行的进程时做）。由机主定。
- **`diting-audiopd.service` 每次启动失败**：没查。先试启动一次（过了启动阶段行不行），再看它和
  `diting-rootpd` 的先后。
- **release 不轻易重建**（机主 2026-11-28 夜）：默认只重建 owner（`make owner-release`），
  `make release` 要机主明确要求。已记进 AGENTS.md §5。
- **修过之后的镜像怎么上手机**：重刷 owner 镜像，还是先在现有系统上装两个包再重启，由机主定。
- **推送**：`debian13` 分支没有上游，`e9b5cb1` 和晚上的提交都只在本地。要不要推 GitHub、
  推到哪个远端，由机主定。
- **上手机**：12:56 UTC 的 owner 镜像上过一次（public 没有）；带着修复的 owner 镜像
  （16:06 UTC）还没有。刷机要机主明确要求。
  owner 镜像里放的是 Mac 上 `diting_debug_key`（AGENTS.md 里连手机用的那把）和 `id_rsa` 的
  公钥——构建服务器上没有密钥，这是代理选的两把；要换，用 `release/add-ssh-key.sh`。
- **`make release` 的时间**：两个镜像各装一遍 rootfs，模拟下约 70 分钟。第 2 期（基础 rootfs）
  之后两份共用一个基础；在那之前要不要让 owner 那一半默认续跑已有的树（不从零，快十来分钟，
  但带着上一轮的东西），由机主定。
- **阶段并行**（4.6 第 1 条）是什么、做不做：在服务器上**不建议做**——和"一次只跑一份"冲突，
  而且交叉构建之后每一步都把 15 个线程用满了，没有闲着的核可填（本地包全部加起来约 6 分钟，
  剩下的大头是 rootfs 基础层那 25 分钟的 dpkg，那不是并行能解决的，是第 2 期的事）。
  GitHub Actions 上的并行 job（4.7）各在自己的 runner 上，不占这台服务器，是第 3 期的事。
- 本地工作区停在 `debian13` 分支上：切到别的分支之前，要先处理未提交的改动。
