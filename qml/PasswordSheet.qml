import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Theme
import "errors.js" as Errors

// Add, rename, change or remove a vault password, in a sheet over the Passwords tab. Matches the
// unlock and rule sheets: a title, a one-line explanation, the inputs, then Cancel and a primary
// action. `mode` selects which of the four it is; the host sets the target before showing it.
// A sheet across the bottom on a phone.
LogosDialog {
    id: dlg
    objectName: "passwordSheet"
    property var backend
    property string mode: ""        // "" | add | rename | change | remove
    property string pwId: ""
    property string pwName: ""
    property int pwWallets: 0
    // Up while the view names a mode.
    property bool shown: false
    onShownChanged: shown ? open() : close()
    // The person closed it, or its action succeeded.
    signal dismissed()

    preferredWidth: 640
    // Escape and Cancel close it, but not while its call runs: what it asked for may be done, and
    // only the answer says so. A press beside it doesn't, so a stray click keeps what was typed.
    closePolicy: dlg.awaiting ? Popup.NoAutoClose : Popup.CloseOnEscape
    onRejected: { dlg.clearAll(); dlg.dismissed() }

    function parse(raw, empty) { try { return JSON.parse(raw) } catch (e) { return empty } }
    readonly property var settings: parse(backend ? backend.walletsJson : "{}", ({}))
    readonly property int pwCount: (settings.passwords || []).length
    readonly property bool blocked: mode === "remove" && pwWallets > 0

    readonly property string titleText:
          mode === "add"    ? "Add a password"
        : mode === "rename" ? "Rename password"
        : mode === "change" ? "Change password"
        : mode === "remove" ? (blocked ? "Can’t remove this password yet" : "Remove password?")
        : ""
    readonly property string descText:
          mode === "add"
            ? "A password can unlock several wallets, as each wallet's rule says. Its name shows when you unlock. Use 8 characters or more."
        : mode === "rename"
            ? "The name shows when you unlock. This does not change the password itself."
        : mode === "change"
            ? "Set a new password for “" + pwName + "”. Wallets that use it keep working with the new one. Use 8 characters or more."
        : mode === "remove" && blocked
            ? "“" + pwName + "” unlocks " + pwWallets + " wallet" + (pwWallets === 1 ? "" : "s")
              + ". Change those wallets' unlock rules in the Wallets tab to another way in first. A wallet whose only way in is this password would otherwise have no way to unlock."
        : mode === "remove"
            ? "This removes “" + pwName + "” from this computer. It is not a wallet's unlock rule, so no wallet depends on it. This can't be undone."
        : ""

    function clear() {
        addName.text = ""; addPw.text = ""; addPw2.text = ""
        renameName.text = pwName
        oldPw.text = ""; newPw.text = ""; newPw2.text = ""
    }
    // Called by the host whenever the sheet shows or hides: it never reopens pre-filled, and what
    // was typed doesn't stay behind in hidden fields once it closes. An answer still on its way
    // for the sheet as it was is ignored.
    // Not reset(): a Dialog has a reset signal.
    function clearAll() { awaiting = false; attempt++; error = ""; clear() }

    readonly property bool canSubmit:
          mode === "add"    ? (addName.text.trim().length > 0 && addPw.text.length >= 8 && addPw.text === addPw2.text)
        : mode === "rename" ? (renameName.text.trim().length > 0)
        : mode === "change" ? (oldPw.text.length > 0 && newPw.text.length >= 8 && newPw.text === newPw2.text)
        : mode === "remove" ? (pwWallets === 0)
        : false

    // Why the primary action is still off, once something is typed: the rules are otherwise
    // only in the description, and a button that stays grey says nothing.
    readonly property string hint: {
        if (mode === "add") {
            if (addPw.text.length > 0 && addPw.text.length < 8) return "At least 8 characters."
            if (addPw2.text.length > 0 && addPw2.text !== addPw.text) return "The two passwords don't match."
            if (addPw.text.length > 0 && addName.text.trim().length === 0) return "Give it a name."
        } else if (mode === "rename") {
            if (renameName.text.trim().length === 0) return "Give it a name."
        } else if (mode === "change") {
            if (newPw.text.length > 0 && newPw.text.length < 8) return "At least 8 characters."
            if (newPw2.text.length > 0 && newPw2.text !== newPw.text) return "The two new passwords don't match."
            if (newPw.text.length > 0 && oldPw.text.length === 0) return "Type the current password too."
        }
        return ""
    }

    // Every action waits for the backend's own answer. Only a success clears the fields and closes
    // the sheet; a failure keeps what was typed and shows why here: the backend's walletError, read
    // as this sheet's own call answers, never the live property other views share.
    property bool awaiting: false
    property int attempt: 0
    property string error: ""
    // An answer that never comes (the backend went away) holds the sheet only until the call's
    // budget has passed; an answer after it still counts.
    readonly property alias callDeadline: deadline
    Timer {
        id: deadline
        // Up to four signer manager calls of 20 s each.
        interval: 90000
        running: dlg.awaiting
        onTriggered: {
            dlg.awaiting = false
            dlg.error = "The Signer did not answer, so it may have been done. Check before trying again."
        }
    }
    function answered(ok) {
        dlg.awaiting = false
        if (ok) { dlg.clear(); dlg.dismissed() }
        else dlg.error = Errors.human(dlg.backend ? dlg.backend.walletError : "") || "That did not work. Try again."
    }

    function submit() {
        if (!dlg.canSubmit || dlg.awaiting) return
        dlg.awaiting = true
        dlg.error = ""
        var mine = ++dlg.attempt
        var done = function (ok) { if (mine === dlg.attempt) dlg.answered(!!ok) }
        // The call itself failed (no answer from the backend): the sheet is usable again.
        var lost = function () {
            if (mine !== dlg.attempt) return
            dlg.awaiting = false
            dlg.error = "The Signer did not answer. Try again."
        }
        if (dlg.mode === "add")
            // The new password's id, or "" when it wasn't made.
            logos.watch(dlg.backend.createPassword(addName.text, addPw.text), function (id) { done(id && id.length > 0) }, lost)
        else if (dlg.mode === "rename")
            logos.watch(dlg.backend.renamePassword(dlg.pwId, renameName.text), done, lost)
        else if (dlg.mode === "change")
            logos.watch(dlg.backend.changePassword(dlg.pwId, oldPw.text, newPw.text), done, lost)
        else if (dlg.mode === "remove")
            logos.watch(dlg.backend.removePassword(dlg.pwId), done, lost)
    }

    body: ColumnLayout {
        spacing: Theme.spacing.small

        LogosText {
            objectName: "passwordSheetTitle"
            Layout.fillWidth: true
            text: dlg.titleText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.pixelSize: Theme.typography.panelTitleText
            font.weight: Theme.typography.weightBold
        }
        LogosText {
            Layout.fillWidth: true
            text: dlg.descText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.textSecondary
        }

        // add
        LogosTextField {
            id: addName; objectName: "passwordAddName"; visible: dlg.mode === "add"
            Layout.fillWidth: true; placeholderText: "Name (e.g. Home)"
        }
        LogosTextField {
            id: addPw; objectName: "passwordAddField"; visible: dlg.mode === "add"
            Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: "Password, 8 characters or more"
            Component.onCompleted: textInput.passwordMaskDelay = 0
        }
        LogosTextField {
            id: addPw2; objectName: "passwordAddAgain"; visible: dlg.mode === "add"
            Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: "Password again"
            Component.onCompleted: textInput.passwordMaskDelay = 0
        }

        // rename
        LogosTextField {
            id: renameName; objectName: "passwordRenameField"; visible: dlg.mode === "rename"
            Layout.fillWidth: true; placeholderText: "Name"
        }

        // change
        LogosTextField {
            id: oldPw; objectName: "passwordOld"; visible: dlg.mode === "change"
            Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: "Current password"
            Component.onCompleted: textInput.passwordMaskDelay = 0
        }
        LogosTextField {
            id: newPw; objectName: "passwordNew"; visible: dlg.mode === "change"
            Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: "New password, 8 characters or more"
            Component.onCompleted: textInput.passwordMaskDelay = 0
        }
        LogosTextField {
            id: newPw2; objectName: "passwordNewAgain"; visible: dlg.mode === "change"
            Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: "New password again"
            Component.onCompleted: textInput.passwordMaskDelay = 0
        }

        LogosText {
            objectName: "passwordSheetHint"
            visible: dlg.hint !== ""
            Layout.fillWidth: true
            text: dlg.hint
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.textSecondary
        }
        LogosText {
            objectName: "passwordSheetError"
            visible: dlg.error !== ""
            Layout.fillWidth: true
            text: dlg.error
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.error
        }
    }

    leftActions: [
        LogosButton {
            objectName: "passwordSheetCancel"
            enabled: !dlg.awaiting
            text: dlg.blocked ? "Close" : "Cancel"
            onClicked: { dlg.clearAll(); dlg.dismissed() }
        }
    ]
    rightActions: [
        LogosButton {
            objectName: "passwordSheetSubmit"
            // When removal is blocked there is nothing to do but close, so hide the action.
            visible: !dlg.blocked
            enabled: dlg.canSubmit && !dlg.awaiting
            variant: LogosButton.Variant.Primary
            text: dlg.mode === "add" ? "Add password"
                : dlg.mode === "rename" ? "Save"
                : dlg.mode === "change" ? "Change it"
                : "Remove"
            onClicked: dlg.submit()
        }
    ]
}
