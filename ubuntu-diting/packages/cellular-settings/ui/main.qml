import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: kcmRoot
    actions: [
        Kirigami.Action {
            icon.name: "view-refresh"
            text: i18n("Refresh")
            enabled: !kcm.controller.busy
            onTriggered: kcm.controller.refresh(true)
        }
    ]

    CellularRoot {
        width: parent.width
        ctrl: kcm.controller
    }
}
