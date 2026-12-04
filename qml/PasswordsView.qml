import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Layouts
import Logos.Theme

// The vault passwords, on their own tab. A password can unlock several wallets, as each wallet's
// rule says; its name shows when you unlock. Add, rename, change or remove them in a sheet, the
// same way the Keycard app edits a wallet: a pencil by the name renames, and Change password and
// Remove sit on the right, in a ⋯ menu where they don't fit.
ColumnLayout {
    id: view
    objectName: "passwordsView"
    property var backend
    // The host opens the add/rename/change/remove sheet.
    signal addPassword()
    signal renamePassword(string id, string name)
    signal changePassword(string id, string name)
    signal removePassword(string id, string name, int wallets)
    spacing: Theme.spacing.small

    readonly property url pencilIcon: Qt.resolvedUrl("assets/edit.svg")

    function parse(raw, empty) {
        try { return JSON.parse(raw) } catch (e) { return empty }
    }
    readonly property var settings: parse(backend ? backend.walletsJson : "{}", ({}))
    readonly property var passwords: settings.passwords || []

    // Content is capped and centred at 560, matching the Wallets tab.
    readonly property int contentWidth: 560

    // No error line here: every password action happens in the sheet, which shows its own error.

    // The add action sits on top of the list, full column width. The empty state offers its own
    // button instead, so this one is only shown once there are passwords.
    LogosButton {
        objectName: "passwordAddTop"
        visible: view.passwords.length > 0
        Layout.fillWidth: true
        Layout.maximumWidth: view.contentWidth
        Layout.alignment: Qt.AlignHCenter
        variant: LogosButton.Variant.Primary
        text: "Add password"
        onClicked: view.addPassword()
    }

    ScrollView {
        id: passwordScroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: availableWidth

        ColumnLayout {
            width: Math.min(passwordScroll.availableWidth, view.contentWidth)
            x: Math.max(0, (passwordScroll.availableWidth - width) / 2)
            spacing: Theme.spacing.small

            // Empty state, matching the Keycard app: a centred block with a small Add button.
            EmptyState {
                visible: view.passwords.length === 0
                Layout.fillWidth: true
                title: "No passwords yet"
                subtitle: "A password can unlock several wallets, as each wallet's rule says. Add one, then set it as a wallet's unlock rule."
                actionText: "Add password"
                onAction: view.addPassword()
            }

            Repeater {
                model: view.passwords
                delegate: Rectangle {
                    id: pwRow
                    objectName: "passwordRow"
                    required property var modelData
                    Layout.fillWidth: true
                    radius: Theme.spacing.radiusMedium
                    color: Theme.palette.backgroundMuted
                    border.color: Theme.palette.border
                    border.width: Theme.size.borderWidth
                    implicitHeight: pwBody.implicitHeight + 2 * Theme.spacing.medium

                    // Name + a secondary line (what it unlocks), with the rename pencil beside the name;
                    // Change password and Remove at the end, under them where the line is short.
                    LogosItemLayout {
                        id: pwBody
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.spacing.medium
                        spacing: Theme.spacing.small

                        ColumnLayout {
                            spacing: 0
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spacing.tiny
                                LogosText {
                                    objectName: "passwordName"
                                    // Hugs the name so the pencil sits right after it; a very long
                                    // name elides instead of pushing the pencil away.
                                    Layout.fillWidth: true
                                    Layout.maximumWidth: implicitWidth
                                    text: pwRow.modelData.name
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.weight: Theme.typography.weightBold
                                    font.pixelSize: Theme.typography.subtitleText
                                }
                                LogosIconButton {
                                    id: renameButton
                                    objectName: "passwordRename"
                                    Accessible.name: "Rename password"
                                    flat: true
                                    size: Theme.size.controlSmall
                                    iconSize: Theme.size.iconSmall
                                    iconSource: view.pencilIcon
                                    iconColor: hovered ? Theme.palette.text : Theme.palette.textTertiary
                                    onClicked: view.renamePassword(pwRow.modelData.id, pwRow.modelData.name)
                                    LogosToolTip { text: "Rename"; visible: renameButton.hovered; delay: 400 }
                                }
                                // Absorbs the rest of the row so the pencil stays beside the name.
                                Item { Layout.fillWidth: true }
                            }
                            LogosText {
                                Layout.fillWidth: true
                                text: pwRow.modelData.wallets.length === 0
                                      ? "Not a wallet's unlock rule yet"
                                      : "Unlocks " + pwRow.modelData.wallets.length + " wallet" + (pwRow.modelData.wallets.length === 1 ? "" : "s")
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                color: Theme.palette.textSecondary
                                font.pixelSize: Theme.typography.secondaryText
                            }
                        }

                        // In words, not two pencils told apart by a tooltip; folded into ⋯ where they
                        // don't fit, the menu saying the same.
                        meta: LogosOverflowRow {
                            objectName: "passwordActions"
                            Layout.fillWidth: true
                            spacing: Theme.spacing.small
                            LogosButton {
                                objectName: "passwordChange"
                                compact: true
                                text: "Change password"
                                onClicked: view.changePassword(pwRow.modelData.id, pwRow.modelData.name)
                            }
                            LogosButton {
                                objectName: "passwordRemove"
                                compact: true
                                text: "Remove"
                                // Always opens the sheet: when the password unlocks wallets, the sheet
                                // explains why it can't be removed yet instead of failing silently.
                                onClicked: view.removePassword(pwRow.modelData.id, pwRow.modelData.name, pwRow.modelData.wallets.length)
                            }
                            menu: LogosMenu {
                                objectName: "passwordMenu"
                                LogosMenuItem {
                                    objectName: "passwordChangeItem"
                                    text: "Change password…"
                                    onTriggered: view.changePassword(pwRow.modelData.id, pwRow.modelData.name)
                                }
                                LogosMenuItem {
                                    objectName: "passwordRemoveItem"
                                    text: "Remove…"
                                    onTriggered: view.removePassword(pwRow.modelData.id, pwRow.modelData.name, pwRow.modelData.wallets.length)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
