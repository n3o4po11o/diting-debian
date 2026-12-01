# Plasma 6 托盘/桌面小组件开发与打包指南（以 `org.liuqin.flashlight` 为例）

本文档记录 `org.liuqin.flashlight` 手电筒小组件在 Debian 13 + KDE Plasma 6 上的实现方式与打包约定，供后续开发新的 Plasma 小组件（如 Modem 信息插件）直接复用。

> 手电筒小组件原实现来自 <https://github.com/wkai343/liuqin-linux-kit>。

---

## 1. 整体架构

Plasma 6 小组件（QML 运行在 `plasmashell` 进程内）**不要**在 QML 里阻塞 I/O 或直接操作需要权限的系统接口，推荐拆成三层：

1. **UI 层（Plasmoid QML）**：`/usr/share/plasma/plasmoids/<plugin-id>/`
   - 使用 `PlasmoidItem` 渲染托盘图标（`Plasmoid.icon`、`Plasmoid.status`、`toolTipMainText` / `toolTipSubText`）与弹出面板（`fullRepresentation`）。
   - 通过 `Plasma5Support.DataSource`（`engine: "executable"`）异步调用 `/usr/libexec/` 下的辅助命令读取状态或下发操作，避免阻塞桌面进程。
2. **CLI 辅助脚本**：`/usr/libexec/<helper>`
   - 负责单次快进快出的查询/控制（把结果打印到 `stdout`，通过退出码反馈成功与否）。
3. **可选 D-Bus 会话服务**：`/usr/share/dbus-1/services/<name>.service` + `/usr/libexec/<service>`
   - 当需要跨进程协调、缓存状态或与系统 D-Bus（如 `org.freedesktop.login1`、`org.freedesktop.ModemManager1`）交互时，使用 session D-Bus 按需激活的 Python 服务承接长驻逻辑，CLI 辅助脚本只做轻量转发。

---

## 2. 目录结构与关键文件

以 `ubuntu-diting/packages/device-xiaomi-diting/` 中的手电筒小组件为例：

```text
packages/device-xiaomi-diting/
├── dbus/
│   └── org.liuqin.Flashlight.service            # D-Bus 按需激活声明
├── src/
│   ├── liuqin-flashlight                        # QML 调用的 CLI helper
│   └── liuqin-flashlight-service                # Python GLib/Gio D-Bus 服务
├── plasmoids/org.liuqin.flashlight/
│   ├── metadata.json                            # 插件元信息与托盘注册
│   └── contents/
│       ├── config/main.xml                      # KConfigXT 持久化配置
│       └── ui/main.qml                          # Plasma 6 QML 界面与交互
└── debian/install                               # 打包安装路径映射
```

### 2.1 `metadata.json`（自动出现在系统托盘的关键）

参考 `packages/device-xiaomi-diting/plasmoids/org.liuqin.flashlight/metadata.json`：

```json
{
    "KPackageStructure": "Plasma/Applet",
    "KPlugin": {
        "Id": "org.liuqin.flashlight",
        "Name": "Flashlight",
        "Name[zh_CN]": "手电筒",
        "Description": "Switch the rear flashlight on or off and adjust its brightness",
        "Description[zh_CN]": "开关后置手电筒并调节亮度",
        "Icon": "flashlight-on",
        "Category": "Utilities",
        "EnabledByDefault": true,
        "License": "MIT",
        "Version": "1.4"
    },
    "X-Plasma-API-Minimum-Version": "6.0",
    "X-Plasma-NotificationArea": "true",
    "X-Plasma-NotificationAreaCategory": "Hardware"
}
```

关键字段说明：
- `"KPackageStructure": "Plasma/Applet"` 与 `"X-Plasma-API-Minimum-Version": "6.0"`：声明为 Plasma 6 小组件。
- `"X-Plasma-NotificationArea": "true"`：让小组件**自动出现在系统托盘（System Tray）**中，无需用户手动添加。
- `"X-Plasma-NotificationAreaCategory"`：托盘分类，常用 `"Hardware"` 或 `"SystemServices"`。
- `"EnabledByDefault": true`：默认启用。

### 2.2 `contents/ui/main.qml`（Plasma 6 写法要点）

参考 `packages/device-xiaomi-diting/plasmoids/org.liuqin.flashlight/contents/ui/main.qml`：

- 导入模块（Plasma 6）：
  ```qml
  pragma ComponentBehavior: Bound
  import QtQuick
  import QtQuick.Layouts
  import org.kde.kirigami as Kirigami
  import org.kde.plasma.components as PlasmaComponents
  import org.kde.plasma.core as PlasmaCore
  import org.kde.plasma.plasma5support as Plasma5Support
  import org.kde.plasma.plasmoid
  ```
- 根节点为 `PlasmoidItem`：
  - `Plasmoid.status`：设为 `PlasmaCore.Types.ActiveStatus` 时在托盘常驻显示；设为 `PassiveStatus` 时收进折叠区（可用状态不可用时自动折叠）。
  - `Plasmoid.icon`、`toolTipMainText`、`toolTipSubText`：控制托盘图标与悬停摘要。
  - `fullRepresentation`：展开后的弹窗/面板内容（使用 `Kirigami.Units.gridUnit` 适配手机 DPI）。
- 执行外部命令并防止并发重入：
  ```qml
  Plasma5Support.DataSource {
      id: commandSource
      engine: "executable"
      onNewData: (source, data) => {
          disconnectSource(source)
          // data["exit code"], data.stdout, data.stderr
      }
  }
  ```
  - 每次执行前用 `busy`/`writing` 排队防重入，收到 `onNewData` 后务必 `disconnectSource(source)`。
  - 定期刷新使用 `Timer { interval: ...; repeat: true; triggeredOnStart: true }`。

### 2.3 `contents/config/main.xml`（持久化配置）

如需记忆用户设置（如上次亮度、刷新间隔等），使用 KConfigXT XML，在 QML 中直接通过 `Plasmoid.configuration.<key>` 读写。

### 2.4 `debian/install` 打包映射

在 `packages/device-xiaomi-diting/debian/install` 中注册：

```text
plasmoids/org.liuqin.flashlight usr/share/plasma/plasmoids
src/liuqin-flashlight usr/libexec
src/liuqin-flashlight-service usr/libexec
dbus/org.liuqin.Flashlight.service usr/share/dbus-1/services
```

---

## 3. 手机端热调试方法

修改 QML 或辅助脚本时，可以直接推送到手机并重启 `plasmashell` 立即验证，无需每次重编整包：

```bash
# 1. 推送 plasmoid 与 helper 到手机
scp -i ~/.ssh/diting_debug_key -r packages/device-xiaomi-diting/plasmoids/org.diting.modeminfo debian@172.16.42.1:/tmp/
ssh -i ~/.ssh/diting_debug_key debian@172.16.42.1 'sudo -n rm -rf /usr/share/plasma/plasmoids/org.diting.modeminfo && sudo -n mv /tmp/org.diting.modeminfo /usr/share/plasma/plasmoids/'

# 2. 在完整会话环境下重启 plasmashell 生效
ssh -i ~/.ssh/diting_debug_key debian@172.16.42.1 'bash -c '\''while IFS= read -r l; do [ -n "$l" ] && export "$l"; done < <(systemctl --user show-environment); systemctl --user restart plasma-plasmashell'\'''
```

查看 QML 报错日志：
```bash
ssh -i ~/.ssh/diting_debug_key debian@172.16.42.1 'journalctl --user -u plasma-plasmashell -n 50 --no-pager'
```

---

## 4. 新建 Modem 信息小组件时的建议设计

1. **命名与位置**：
   - 插件目录：`packages/device-xiaomi-diting/plasmoids/org.diting.modeminfo/`
   - 辅助脚本：`packages/device-xiaomi-diting/src/diting-modem-info`（安装到 `/usr/libexec/diting-modem-info`）
2. **数据源**：
   - 辅助脚本直接调用 `mmcli -m any -J`（JSON 输出）或 `busctl` 查询 `org.freedesktop.ModemManager1`（5G NR / LTE 制式、RSRP/RSRQ/SINR、运营商、注册状态、SIM/IMEI/IP 等），整理为单行 JSON 打印到 `stdout`。
   - QML 收到 `data.stdout` 后 `JSON.parse()` 更新绑定属性，在 `toolTipSubText` 与 `fullRepresentation` 中展示。
3. **注意事项**：
   - 不要在 QML 里高频轮询（建议 5~10 秒一次，或在弹窗展开 `Plasmoid.expanded` 时加密刷新、收起时降频）。
   - 遵守 `AGENTS.md` 中的工作流：所有文件在本地编辑，验证无误后再打包/提交。
