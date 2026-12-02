import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: root
    required property var ctrl
    spacing: Kirigami.Units.largeSpacing

    // Feedback banners
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Error
        visible: ctrl.errorMessage.length > 0
        text: ctrl.errorMessage
        showCloseButton: true
        onLinkActivated: ctrl.clearMessages()
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Positive
        visible: ctrl.infoMessage.length > 0
        text: ctrl.infoMessage
        showCloseButton: true
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Warning
        visible: ctrl.csDomainRejected
        text: i18n("The network rejected circuit-switched service. Switching EPS UE mode to \"PS mode 2 (data-centric, EPS only)\" on the Network tab usually resolves this.")
    }

    Controls.TabBar {
        id: tabBar
        Layout.fillWidth: true
        Controls.TabButton { text: i18n("Status") }
        Controls.TabButton { text: i18n("Network") }
        Controls.TabButton { text: i18n("Mobile Data") }
    }

    StackLayout {
        Layout.fillWidth: true
        currentIndex: tabBar.currentIndex

        // ==================== TAB 0: STATUS ====================
        Kirigami.FormLayout {
            Layout.fillWidth: true

            Controls.Label {
                Kirigami.FormData.label: i18n("Modem:")
                text: ctrl.modemAvailable ? ctrl.modemState : i18n("No modem detected")
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Failure:")
                visible: ctrl.failedReason.length > 0
                text: ctrl.failedReason
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Operator:")
                visible: ctrl.modemAvailable
                text: ctrl.operatorText.length > 0 ? ctrl.operatorText : i18n("—")
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Registration:")
                visible: ctrl.modemAvailable
                text: ctrl.registrationState
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Access technology:")
                visible: ctrl.modemAvailable
                text: ctrl.accessTech
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Signal quality:")
                visible: ctrl.modemAvailable
                text: ctrl.signalQuality + "%"
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Packet service:")
                visible: ctrl.modemAvailable
                text: ctrl.packetState
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("EPS UE mode:")
                visible: ctrl.modemAvailable
                text: ctrl.epsUeModeText
                wrapMode: Text.WordWrap
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Network mode:")
                visible: ctrl.modemAvailable
                text: ctrl.currentModeText
                wrapMode: Text.WordWrap
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Last rejection:")
                visible: ctrl.rejectionText.length > 0
                text: ctrl.rejectionText
                wrapMode: Text.WordWrap
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Power:")
                visible: ctrl.modemAvailable
                text: ctrl.powerState
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Model:")
                visible: ctrl.model.length > 0
                text: ctrl.model
            }
            Controls.Label {
                Kirigami.FormData.label: i18n("Firmware:")
                visible: ctrl.revision.length > 0
                text: ctrl.revision
                wrapMode: Text.WordWrap
            }
        }

        // ==================== TAB 1: NETWORK ====================
        ColumnLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            property int chosenPreset: ctrl.currentPresetIndex
            property int chosenEps: ctrl.currentEpsMode

            Connections {
                target: ctrl
                function onDataChanged() {
                    if (parent.chosenPreset < 0) parent.chosenPreset = ctrl.currentPresetIndex;
                    if (parent.chosenEps === 0) parent.chosenEps = ctrl.currentEpsMode;
                }
            }

            Kirigami.FormLayout {
                Layout.fillWidth: true

                Controls.ComboBox {
                    id: presetCombo
                    Kirigami.FormData.label: i18n("Network mode:")
                    Layout.fillWidth: true
                    model: ctrl.presets
                    textRole: "label"
                    currentIndex: ctrl.currentPresetIndex
                }

                Controls.ComboBox {
                    id: epsCombo
                    Kirigami.FormData.label: i18n("EPS UE mode:")
                    Layout.fillWidth: true
                    textRole: "label"
                    valueRole: "mode"
                    model: [
                        { mode: 1, label: i18n("PS mode 1 (voice-centric, EPS only)") },
                        { mode: 2, label: i18n("PS mode 2 (data-centric, EPS only)") },
                        { mode: 3, label: i18n("CS/PS mode 1 (voice-centric, CS+PS)") },
                        { mode: 4, label: i18n("CS/PS mode 2 (data-centric, CS+PS)") }
                    ]
                    Component.onCompleted: syncEpsIndex()
                    function syncEpsIndex() {
                        for (let i = 0; i < count; ++i) {
                            if (model[i].mode === ctrl.currentEpsMode) {
                                currentIndex = i;
                                return;
                            }
                        }
                    }
                    Connections {
                        target: ctrl
                        function onDataChanged() { epsCombo.syncEpsIndex(); }
                    }
                }

                Controls.CheckBox {
                    id: keepBootCheck
                    Kirigami.FormData.label: i18n("Persistence:")
                    text: i18n("Keep for next boot")
                    visible: ctrl.persistAvailable
                    checked: ctrl.savedBootFileExists
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Controls.Button {
                    text: i18n("Apply")
                    icon.name: "dialog-ok-apply"
                    enabled: !ctrl.busy && ctrl.modemAvailable && presetCombo.currentIndex >= 0
                    onClicked: {
                        const epsVal = epsCombo.currentIndex >= 0 ? epsCombo.model[epsCombo.currentIndex].mode : 0;
                        ctrl.applyNetwork(presetCombo.currentIndex, epsVal, keepBootCheck.checked);
                    }
                }
                Controls.Button {
                    text: i18n("Forget saved boot mode")
                    icon.name: "edit-delete"
                    visible: ctrl.persistAvailable && ctrl.savedBootFileExists
                    enabled: !ctrl.busy
                    onClicked: ctrl.forgetBootMode()
                }
            }
        }

        // ==================== TAB 2: MOBILE DATA ====================
        ColumnLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            Kirigami.FormLayout {
                Layout.fillWidth: true
                Controls.Label {
                    Kirigami.FormData.label: i18n("Device state:")
                    text: ctrl.nmDeviceState
                    wrapMode: Text.WordWrap
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Controls.Button {
                    text: i18n("New connection")
                    icon.name: "list-add"
                    enabled: !ctrl.busy
                    onClicked: connDialog.openNew()
                }
            }

            Repeater {
                model: ctrl.connections
                delegate: Kirigami.AbstractCard {
                    Layout.fillWidth: true
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.smallSpacing
                        ColumnLayout {
                            Layout.fillWidth: true
                            Controls.Label {
                                text: modelData.id
                                font.bold: true
                            }
                            Controls.Label {
                                text: i18n("APN: %1 • %2", modelData.apn, modelData.ipTypeLabel)
                                opacity: 0.75
                            }
                        }
                        Controls.Button {
                            text: modelData.isActive ? i18n("Disconnect") : i18n("Connect")
                            enabled: !ctrl.busy && ctrl.nmDeviceAvailable
                            onClicked: ctrl.toggleConnection(modelData.path, modelData.activePath)
                        }
                        Controls.ToolButton {
                            icon.name: "document-edit"
                            enabled: !ctrl.busy
                            onClicked: connDialog.openEdit(modelData)
                        }
                        Controls.ToolButton {
                            icon.name: "edit-delete"
                            enabled: !ctrl.busy
                            onClicked: ctrl.deleteConnection(modelData.path)
                        }
                    }
                }
            }
        }
    }

    // ==================== CONNECTION EDITOR DIALOG ====================
    Kirigami.Dialog {
        id: connDialog
        title: editPath.length > 0 ? i18n("Edit Connection") : i18n("New Connection")
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel
        preferredWidth: Math.min(root.width - 32, 420)

        property string editPath: ""

        function fillFromBearer() {
            const b = ctrl.initialBearer;
            if (!b || !b.hasBearer) return;
            if (nameField.text.trim().length === 0) {
                nameField.text = b.apn;
            }
            apnField.text = b.apn;
            ipCombo.currentIndex = b.ipType;
            userField.text = b.user;
            if (b.password.length > 0) {
                passField.text = b.password;
            }
        }

        function openNew() {
            editPath = "";
            nameField.text = "";
            apnField.text = "";
            ipCombo.currentIndex = 0;
            autoCheck.checked = true;
            retriesSpin.value = 1;
            homeCheck.checked = false;
            userField.text = "";
            passField.text = "";
            clearPassCheck.checked = false;
            fillFromBearer();
            open();
        }

        function openEdit(item) {
            editPath = item.path;
            nameField.text = item.id;
            apnField.text = item.apn;
            ipCombo.currentIndex = item.ipType;
            autoCheck.checked = item.autoconnect;
            retriesSpin.value = item.retries;
            homeCheck.checked = item.homeOnly;
            userField.text = item.username;
            passField.text = "";
            clearPassCheck.checked = false;
            open();
        }

        onAccepted: {
            ctrl.saveConnection(
                editPath,
                nameField.text,
                apnField.text,
                ipCombo.currentIndex,
                autoCheck.checked,
                retriesSpin.value,
                homeCheck.checked,
                userField.text,
                passField.text,
                clearPassCheck.checked
            );
        }

        Kirigami.FormLayout {
            Controls.Button {
                text: i18n("Read from modem")
                icon.name: "network-cellular"
                visible: ctrl.initialBearer.hasBearer === true
                onClicked: connDialog.fillFromBearer()
            }
            Controls.TextField {
                id: nameField
                Kirigami.FormData.label: i18n("Name:")
            }
            Controls.TextField {
                id: apnField
                Kirigami.FormData.label: i18n("APN:")
            }
            Controls.ComboBox {
                id: ipCombo
                Kirigami.FormData.label: i18n("IP type:")
                model: [
                    i18n("Automatic"),
                    i18n("IPv4 & IPv6"),
                    i18n("IPv4 only"),
                    i18n("IPv6 only")
                ]
            }
            Controls.CheckBox {
                id: autoCheck
                Kirigami.FormData.label: i18n("Autoconnect:")
                text: i18n("Connect automatically")
            }
            Controls.SpinBox {
                id: retriesSpin
                Kirigami.FormData.label: i18n("Dials before giving up:")
                from: 0
                to: 20
            }
            Controls.CheckBox {
                id: homeCheck
                Kirigami.FormData.label: i18n("Roaming:")
                text: i18n("Home network only")
            }
            Controls.TextField {
                id: userField
                Kirigami.FormData.label: i18n("Username:")
            }
            Controls.TextField {
                id: passField
                Kirigami.FormData.label: i18n("Password:")
                echoMode: TextInput.Password
                placeholderText: connDialog.editPath.length > 0 ? i18n("Unchanged") : ""
            }
            Controls.CheckBox {
                id: clearPassCheck
                visible: connDialog.editPath.length > 0
                text: i18n("Clear saved password")
            }
        }
    }
}
