import QtQuick
import QtQuick.Controls as Controls
import org.kde.kirigami as Kirigami

Kirigami.ApplicationWindow {
    id: root
    title: i18n("Cellular Settings")
    width: 480
    height: 760

    pageStack.initialPage: Kirigami.ScrollablePage {
        title: i18n("Cellular Settings")
        actions: [
            Kirigami.Action {
                icon.name: "view-refresh"
                text: i18n("Refresh")
                enabled: !cellularCtrl.busy
                onTriggered: cellularCtrl.refresh(true)
            }
        ]

        CellularRoot {
            width: parent.width
            ctrl: cellularCtrl
        }
    }
}
