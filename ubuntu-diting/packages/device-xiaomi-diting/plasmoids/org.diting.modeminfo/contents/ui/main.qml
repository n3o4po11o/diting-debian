// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.plasmoid

PlasmoidItem {
    id: root

    property bool available: false
    property int modemState: 0
    property int failedReason: 0
    property int powerState: 0
    property string accessTech: ""
    property string rat: ""
    property int signalQuality: 0
    property int bars: 0
    property int registrationState: 0
    property int packetServiceState: 0
    property string operatorName: ""
    property string operatorCode: ""
    property bool registered: false
    property bool connected: false
    property int nmState: 0
    property string nmInterface: ""
    property var rsrp: null
    property var sinr: null
    property bool fetching: false
    property bool queryFailed: false

    readonly property bool chinese: Qt.locale().name.startsWith("zh")

    readonly property string stateText: {
        if (queryFailed)
            return chinese ? "读取调制解调器状态失败" : "Failed to read modem status"
        if (!available)
            return chinese ? "未检测到调制解调器" : "No modem detected"
        if (failedReason === 2)
            return chinese ? "未插入 SIM 卡" : "SIM missing"
        if (failedReason === 3)
            return chinese ? "SIM 卡错误" : "SIM error"
        if (modemState === 3 || powerState === 1)
            return chinese ? "调制解调器已关闭" : "Modem disabled"
        if (modemState === 2)
            return chinese ? "SIM 卡已锁定" : "SIM locked"
        if (modemState === 7 || registrationState === 2)
            return chinese ? "正在搜索网络…" : "Searching…"
        if (!registered)
            return chinese ? "无网络服务" : "No service"
        if (connected)
            return chinese ? "已连接" : "Connected"
        if (modemState === 10)
            return chinese ? "正在连接数据…" : "Connecting…"
        return chinese ? "已注册（数据未连接）" : "Registered (data off)"
    }

    readonly property string operatorDisplay: {
        if (operatorName && operatorCode)
            return operatorName + " (" + operatorCode + ")"
        if (operatorName)
            return operatorName
        if (operatorCode)
            return operatorCode
        return chinese ? "无运营商" : "No operator"
    }

    readonly property string registrationText: {
        switch (registrationState) {
        case 0: return chinese ? "空闲" : "Idle"
        case 1: return chinese ? "本地网络" : "Home"
        case 2: return chinese ? "搜索中" : "Searching"
        case 3: return chinese ? "被拒绝" : "Denied"
        case 5: return chinese ? "漫游" : "Roaming"
        case 6: return chinese ? "本地（仅短信）" : "Home (SMS only)"
        case 7: return chinese ? "漫游（仅短信）" : "Roaming (SMS only)"
        case 8: return chinese ? "仅限紧急呼叫" : "Emergency only"
        case 9: return chinese ? "本地（CSFB 非首选）" : "Home (CSFB not preferred)"
        case 10: return chinese ? "漫游（CSFB 非首选）" : "Roaming (CSFB not preferred)"
        case 11: return chinese ? "受限本地附着" : "Restricted local"
        default: return chinese ? "未知" : "Unknown"
        }
    }

    readonly property string packetText: {
        switch (packetServiceState) {
        case 1: return chinese ? "未附着" : "Detached"
        case 2: return chinese ? "已附着" : "Attached"
        default: return chinese ? "未知" : "Unknown"
        }
    }

    readonly property string badgeText: {
        if (!available || !registered)
            return ""
        return rat
    }

    function refresh() {
        if (fetching)
            return
        fetching = true
        querySource.connectSource("/usr/libexec/diting-modem-info")
    }

    function openCellularSettings() {
        actionSource.connectSource("sh -c 'nohup cellular-settings >/dev/null 2>&1 &'")
    }

    function applyPayload(data) {
        if (data["exit code"] !== 0) {
            queryFailed = true
            return
        }
        try {
            const obj = JSON.parse(String(data.stdout).trim())
            queryFailed = false
            available = Boolean(obj.available)
            modemState = Number(obj.state || 0)
            failedReason = Number(obj.failedReason || 0)
            powerState = Number(obj.powerState || 0)
            accessTech = String(obj.accessTech || "")
            rat = String(obj.rat || "")
            signalQuality = Number(obj.signalQuality || 0)
            bars = Number(obj.bars || 0)
            registrationState = Number(obj.registrationState || 0)
            packetServiceState = Number(obj.packetServiceState || 0)
            operatorName = String(obj.operatorName || "")
            operatorCode = String(obj.operatorCode || "")
            registered = Boolean(obj.registered)
            connected = Boolean(obj.connected)
            nmState = Number(obj.nmState || 0)
            nmInterface = String(obj.nmInterface || "")
            rsrp = obj.rsrp !== null && obj.rsrp !== undefined ? Number(obj.rsrp) : null
            sinr = obj.sinr !== null && obj.sinr !== undefined ? Number(obj.sinr) : null
        } catch (e) {
            queryFailed = true
        }
    }

    Timer {
        interval: root.expanded ? 3000 : 8000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Plasma5Support.DataSource {
        id: querySource
        engine: "executable"
        onNewData: (source, data) => {
            disconnectSource(source)
            root.applyPayload(data)
            root.fetching = false
        }
    }

    Plasma5Support.DataSource {
        id: actionSource
        engine: "executable"
        onNewData: (source, data) => {
            disconnectSource(source)
        }
    }

    Plasmoid.status: PlasmaCore.Types.ActiveStatus
    Plasmoid.icon: {
        if (!available || !registered)
            return "network-mobile-0-offline"
        if (bars >= 4) return "network-mobile-100"
        if (bars === 3) return "network-mobile-80"
        if (bars === 2) return "network-mobile-60"
        if (bars === 1) return "network-mobile-20"
        return "network-mobile-0"
    }

    toolTipMainText: {
        if (!available || !registered)
            return (chinese ? "移动网络" : "Cellular") + " · " + stateText
        const gen = badgeText ? badgeText + " " : ""
        return gen + operatorDisplay
    }

    toolTipSubText: {
        if (!available || !registered)
            return operatorName ? operatorDisplay : (chinese ? "点击查看详情或打开设置" : "Click for details")
        let line = stateText + " · " + (chinese ? "信号 " : "Signal ") + signalQuality + "%"
        if (accessTech)
            line += " (" + accessTech + ")"
        return line
    }

    component SignalGlyph: Canvas {
        id: glyph
        property color fgColor: Kirigami.Theme.textColor
        property color errColor: Kirigami.Theme.negativeTextColor
        property bool isRegistered: root.registered && root.available
        property bool isConnected: root.connected
        property int barCount: root.bars
        property string genLabel: root.badgeText

        onFgColorChanged: requestPaint()
        onErrColorChanged: requestPaint()
        onIsRegisteredChanged: requestPaint()
        onIsConnectedChanged: requestPaint()
        onBarCountChanged: requestPaint()
        onGenLabelChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const w = width
            const h = height
            const s = Math.min(w, h)
            if (s <= 0)
                return

            const ox = (w - s) / 2
            const oy = (h - s) / 2
            const pad = Math.max(1.5, s * 0.08)
            const availW = s - 2 * pad
            const availH = s - 2 * pad
            const gap = Math.max(1.5, s * 0.07)
            const barW = Math.max(2, (availW - 3 * gap) / 4)
            const heightFracs = [0.26, 0.45, 0.68, 0.94]
            const yBase = oy + s - pad

            const dimColor = Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.26)

            for (let i = 0; i < 4; i++) {
                const bx = ox + pad + i * (barW + gap)
                const bh = Math.max(2, availH * heightFracs[i])
                const by = yBase - bh
                const active = isRegistered && i < barCount
                ctx.fillStyle = active ? fgColor : dimColor
                const r = Math.min(barW / 2, Math.max(0.8, s * 0.04))
                ctx.beginPath()
                ctx.roundedRect(bx, by, barW, bh, r, r)
                ctx.fill()
            }

            if (!isRegistered) {
                // Carve a clean break across the signal bars for the broken-signal look
                ctx.save()
                ctx.globalCompositeOperation = "destination-out"
                ctx.strokeStyle = "rgba(0,0,0,1)"
                ctx.lineWidth = Math.max(2.5, s * 0.14)
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(ox + pad + s * 0.10, oy + s - pad - s * 0.08)
                ctx.lineTo(ox + s - pad - s * 0.04, oy + pad + s * 0.08)
                ctx.stroke()
                ctx.restore()

                // Draw the broken slash in negative/error color
                ctx.strokeStyle = errColor
                ctx.lineWidth = Math.max(1.4, s * 0.075)
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(ox + pad + s * 0.10, oy + s - pad - s * 0.08)
                ctx.lineTo(ox + s - pad - s * 0.04, oy + pad + s * 0.08)
                ctx.stroke()

                // Small 'x' in top-left corner
                const cx = ox + pad + s * 0.13
                const cy = oy + pad + s * 0.13
                const cr = Math.max(2.0, s * 0.10)
                ctx.lineWidth = Math.max(1.3, s * 0.07)
                ctx.beginPath()
                ctx.moveTo(cx - cr, cy - cr)
                ctx.lineTo(cx + cr, cy + cr)
                ctx.moveTo(cx + cr, cy - cr)
                ctx.lineTo(cx - cr, cy + cr)
                ctx.stroke()
                return
            }

            // Draw 5G / 4G / 3G / 2G badge in top-left corner
            if (genLabel) {
                const fontSize = Math.max(7, Math.round(s * 0.34))
                ctx.fillStyle = fgColor
                ctx.font = "bold " + fontSize + "px sans-serif"
                ctx.textBaseline = "top"
                ctx.textAlign = "left"
                ctx.fillText(genLabel, ox + pad, oy + pad * 0.6)
            }

            // If registered on cellular but mobile data is disconnected, show a small 'x' under the badge
            if (!isConnected) {
                const cx = ox + pad + s * 0.12
                const cy = oy + pad + s * 0.50
                const cr = Math.max(1.8, s * 0.085)
                ctx.strokeStyle = errColor
                ctx.lineWidth = Math.max(1.2, s * 0.065)
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(cx - cr, cy - cr)
                ctx.lineTo(cx + cr, cy + cr)
                ctx.moveTo(cx + cr, cy - cr)
                ctx.lineTo(cx - cr, cy + cr)
                ctx.stroke()
            }
        }
    }

    compactRepresentation: MouseArea {
        Layout.minimumWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.minimumHeight: Kirigami.Units.iconSizes.smallMedium
        Layout.preferredWidth: height > 0 ? height : Kirigami.Units.iconSizes.smallMedium
        Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
        hoverEnabled: true
        onClicked: root.expanded = !root.expanded

        SignalGlyph {
            anchors.fill: parent
        }
    }

    fullRepresentation: ColumnLayout {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 15
        Layout.minimumHeight: Kirigami.Units.gridUnit * 10
        Layout.preferredWidth: Kirigami.Units.gridUnit * 17
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.mediumSpacing

            SignalGlyph {
                Layout.preferredWidth: Kirigami.Units.iconSizes.large
                Layout.preferredHeight: Kirigami.Units.iconSizes.large
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    font.bold: true
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.15
                    elide: Text.ElideRight
                    text: {
                        if (!root.available || !root.registered)
                            return root.stateText
                        return (root.badgeText ? root.badgeText + " · " : "") + root.operatorDisplay
                    }
                }

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    opacity: 0.75
                    elide: Text.ElideRight
                    text: {
                        if (!root.available || !root.registered)
                            return root.operatorName ? root.operatorDisplay : (root.chinese ? "移动网络未就绪" : "Cellular unavailable")
                        return root.stateText
                    }
                }
            }
        }

        Kirigami.Separator {
            Layout.fillWidth: true
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.smallSpacing
            Layout.rightMargin: Kirigami.Units.smallSpacing
            columns: 2
            columnSpacing: Kirigami.Units.largeSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            PlasmaComponents.Label {
                opacity: 0.7
                text: root.chinese ? "网络制式" : "Network"
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                text: root.accessTech ? root.accessTech : "—"
            }

            PlasmaComponents.Label {
                opacity: 0.7
                text: root.chinese ? "信号强度" : "Signal"
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                text: {
                    if (!root.available || !root.registered)
                        return "—"
                    let s = root.signalQuality + "%"
                    if (root.rsrp !== null)
                        s += " · " + root.rsrp + " dBm"
                    return s
                }
            }

            PlasmaComponents.Label {
                visible: root.sinr !== null && root.registered
                opacity: 0.7
                text: "SINR"
            }
            PlasmaComponents.Label {
                visible: root.sinr !== null && root.registered
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                text: root.sinr !== null ? root.sinr + " dB" : "—"
            }

            PlasmaComponents.Label {
                opacity: 0.7
                text: root.chinese ? "注册状态" : "Registration"
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                text: root.available ? root.registrationText : "—"
            }

            PlasmaComponents.Label {
                opacity: 0.7
                text: root.chinese ? "分组业务" : "Packet service"
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                text: root.available ? root.packetText : "—"
            }
        }

        Item { Layout.fillHeight: true }

        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents.Button {
                icon.name: "view-refresh"
                text: root.chinese ? "刷新" : "Refresh"
                enabled: !root.fetching
                onClicked: root.refresh()
            }

            PlasmaComponents.Button {
                Layout.fillWidth: true
                icon.name: "preferences-system-network"
                text: root.chinese ? "蜂窝网络设置" : "Cellular Settings"
                onClicked: {
                    root.expanded = false
                    root.openCellularSettings()
                }
            }
        }
    }
}
