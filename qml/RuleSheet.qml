import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Theme
import "errors.js" as Errors

// A wallet's rule, or new keys for it. Each rule says what it gains and what it gives up, so the
// convenient choice is always there and never the silent default. A sheet across the bottom on a
// phone.
LogosDialog {
    id: dlg
    objectName: "ruleSheet"
    property var backend
    property string seed: ""
    // `rule` to choose how the wallet unlocks, `keys` for new keys.
    property string mode: "rule"
    // Up while the view names a wallet for it.
    property bool shown: false
    onShownChanged: shown ? open() : close()
    // The person closed it: Close, Cancel, Escape, a press outside or a drag down.
    signal dismissed()

    preferredWidth: 640
    // Escape or Close: a press beside it doesn't close it, so a stray click cancels no device step
    // and keeps what was typed. Neither does while Apply's call runs: a step that starts on the
    // device, closed before it showed, would go on unseen.
    closePolicy: dlg.calling ? Popup.NoAutoClose : Popup.CloseOnEscape
    onRejected: dismiss()
    function dismiss() {
        if (dlg.working) dlg.backend.cancelUnlock()
        dlg.error = ""
        dlg.calling = false
        dlg.attempt++
        inputs.clear()
        dlg.dismissed()
    }

    function parse(raw, empty) {
        try { return JSON.parse(raw) } catch (e) { return empty }
    }
    readonly property var settings: parse(backend ? backend.walletsJson : "{}", ({}))
    readonly property var wallet: {
        var ws = settings.wallets || []
        for (var i = 0; i < ws.length; i++)
            if (ws[i].seed === seed) return ws[i]
        return null
    }
    readonly property var passwords: settings.passwords || []
    readonly property bool keystoreOnly: {
        var hs = wallet ? wallet.holders || [] : []
        return hs.length > 0 && hs.every(function (h) { return h.kind === "keystore" })
    }
    readonly property string deviceWord: keystoreOnly ? "its keystore password" : "the device"

    // The rules on offer. A wallet whose holders give no unlock key takes a password alone.
    readonly property var choices: wallet && wallet.device ? [
        { key: "device", label: keystoreOnly ? "Its keystore password only" : "The device only",
          gain: keystoreOnly ? "Nothing more to remember: the password you sign with unlocks it."
                             : "Nothing to remember: any holder of this seed unlocks it, a card restored from the phrase too.",
          giveUp: "Whoever has " + deviceWord + " and this computer sees this wallet." },
        { key: "and", label: (keystoreOnly ? "Its keystore password" : "The device") + " and a password",
          gain: "A stolen device alone doesn't show this wallet on this computer.",
          giveUp: "Forget the password and this wallet's data here is lost: you add the wallet again." },
        { key: "or", label: (keystoreOnly ? "Its keystore password" : "The device") + ", or a password alone",
          gain: "You can unlock it without " + deviceWord + ".",
          giveUp: "Whoever guesses the password on this computer sees this wallet." },
        { key: "always", label: "Always unlocked",
          gain: "Nothing to unlock: its accounts show from the moment Basecamp starts, and Lock leaves it open.",
          giveUp: "No protection: anyone with this computer's files reads this wallet's data here. Protecting it again later gives it new keys." }
    ] : [
        { key: "password", label: "A password",
          gain: "The wallet's accounts are kept here between sessions.",
          giveUp: "Forget the password and this wallet's data here is lost: you add the wallet again." },
        { key: "always", label: "Always unlocked",
          gain: "Nothing to unlock: its accounts show from the moment Basecamp starts, and Lock leaves it open.",
          giveUp: "No protection: anyone with this computer's files reads this wallet's data here. Protecting it again later gives it new keys." }
    ]
    property int choice: 0
    // An existing password's id, or `new`.
    property string passwordId: ""
    // What went wrong with this sheet's own change, as it answered: never the backend's live
    // walletError, which other views share. Cleared on open, on apply and on close.
    property string error: ""
    property int attempt: 0
    // From Apply's click until its last call answers: one rule change, or one set of new keys, at a
    // time. An answer that never comes (the backend went away) holds Apply only until the call's
    // budget has passed.
    property bool calling: false
    readonly property alias callDeadline: deadline
    Timer {
        id: deadline
        // A new password and a step: up to six signer manager calls of 20 s each.
        interval: 130000
        running: dlg.calling
        onTriggered: {
            dlg.calling = false
            dlg.error = "The Signer did not answer, so it may have been done. Check before trying again."
        }
    }
    // Start from the wallet's rule as it is.
    // Not reset(): a Dialog has a reset signal.
    function prepare() {
        error = ""
        calling = false
        attempt++
        inputs.clear()
        nextIndex.checked = false
        passwordId = ""
        var ws = currentWays
        var and = ws.some(function (w) { return w.length === 2 && w.indexOf("device") >= 0 })
        var device = ws.some(function (w) { return w.length === 1 && w[0] === "device" })
        var alone = ws.some(function (w) { return w.length === 1 && w[0].indexOf("password:") === 0 })
        var always = ws.some(function (w) { return w.length === 0 })
        choice = always ? choices.length - 1 : !(wallet && wallet.device) ? 0 : and ? 1 : device && alone ? 2 : 0
        var pw = [].concat.apply([], ws).filter(function (f) { return f.indexOf("password:") === 0 })
        if (pw.length > 0) passwordId = pw[0].substring("password:".length)
    }
    readonly property var current: choices.length > choice ? choices[choice] : null
    readonly property bool needsPassword: current !== null && current.key !== "device" && current.key !== "always"
    readonly property string chosenPassword: !needsPassword ? "" : passwordId !== "" ? passwordId
                                           : passwords.length > 0 ? passwords[0].id : "new"

    function waysFor(key, pid) {
        var p = "password:" + pid
        if (key === "device") return [["device"]]
        if (key === "always") return [[]]
        if (key === "and") return [["device", p]]
        if (key === "or") return [["device"], [p]]
        return [[p]]
    }
    function sameWay(a, b) {
        return JSON.stringify(a.slice().sort()) === JSON.stringify(b.slice().sort())
    }
    function labelOf(f) {
        return f.kind === "device" ? "device" : "password:" + f.id
    }
    // The wallet's ways now, as factor labels.
    readonly property var currentWays: wallet ? (wallet.ways || []).map(function (w) { return w.factors.map(dlg.labelOf) }) : []
    // A way the new rule adds that takes the device needs the device again.
    readonly property bool newDeviceWay: {
        if (mode === "keys") return currentWays.some(function (w) { return w.indexOf("device") >= 0 })
        if (current === null) return false
        var next = waysFor(current.key, chosenPassword)
        return next.some(function (w) {
            return w.indexOf("device") >= 0 && !dlg.currentWays.some(function (c) { return dlg.sameWay(c, w) })
        })
    }
    // Only a QR wallet's answer leaves this computer, as a code someone could photograph; a new
    // unlock key gains nothing for a card, a Shell or the keystore.
    readonly property bool offersNewUnlockKey: mode === "keys" && newDeviceWay && wallet !== null
        && (wallet.holders || []).some(function (h) { return h.kind === "qr" })
    // New keys wrap every way again, so each password in the rule is typed.
    readonly property var stepPasswords: {
        if (mode === "keys") {
            var seen = {}, out = []
            var ws = wallet ? wallet.ways || [] : []
            for (var i = 0; i < ws.length; i++)
                for (var j = 0; j < ws[i].factors.length; j++) {
                    var f = ws[i].factors[j]
                    if (f.kind === "password" && !seen[f.id]) { seen[f.id] = true; out.push({ id: f.id, name: f.name || "?" }) }
                }
            return out
        }
        if (!needsPassword || chosenPassword === "new") return []
        for (var k = 0; k < passwords.length; k++)
            if (passwords[k].id === chosenPassword) return [{ id: passwords[k].id, name: passwords[k].name }]
        return []
    }
    readonly property bool newPasswordReady: chosenPassword !== "new"
        || (newName.text.trim().length > 0 && newPassword.text.length >= 8 && newPassword.text === newAgain.text)

    function apply() {
        if (dlg.calling) return
        var holder = inputs.holder ? inputs.holder.signer : ""
        var secret = dlg.newDeviceWay ? inputs.secret : ""
        var be = backend
        dlg.error = ""
        dlg.calling = true
        var mine = ++dlg.attempt
        // A refusal names why in walletError as the call answers; it is read then, and only here.
        // What was typed is cleared once the change is made, so a refused one can be tried again.
        var answered = function (ok) {
            if (mine !== dlg.attempt) return
            dlg.calling = false
            if (ok) inputs.clear()
            else dlg.error = Errors.human(be.walletError) || "That did not work. Try again."
        }
        var lost = function () {
            if (mine !== dlg.attempt) return
            dlg.calling = false
            dlg.error = "The Signer did not answer. Try again."
        }
        if (mode === "keys") {
            logos.watch(be.changeKeys(seed, dlg.offersNewUnlockKey && nextIndex.checked, dlg.newDeviceWay ? holder : "", secret,
                                      inputs.passwordsJson(), dlg.wallet ? dlg.wallet.generation || 0 : 0),
                        answered, lost)
            return
        }
        var run = function (pid, typed) {
            logos.watch(be.setRule(seed, JSON.stringify(dlg.waysFor(dlg.current.key, pid)),
                                   dlg.newDeviceWay ? holder : "", secret, typed),
                        answered, lost)
        }
        if (needsPassword && chosenPassword === "new") {
            var name = newName.text.trim(), pw = newPassword.text
            newPassword.text = ""
            newAgain.text = ""
            logos.watch(be.createPassword(name, pw), function (id) {
                if (!id) { answered(false); return }
                var typed = {}
                typed[id] = pw
                run(id, JSON.stringify(typed))
                pw = ""
            }, lost)
            return
        }
        run(chosenPassword, inputs.passwordsJson())
    }

    readonly property var step: parse(backend ? backend.unlockJson : "{}", ({}))
    readonly property bool working: step.seed === seed && step.state === "device"

    body: ColumnLayout {
        spacing: Theme.spacing.small

        LogosText {
            objectName: "ruleTitle"
            Layout.fillWidth: true
            text: (dlg.mode === "keys" ? "New keys for " : "How ") + (dlg.wallet ? dlg.wallet.privateName || dlg.wallet.name : "")
                  + (dlg.mode === "keys" ? "" : " unlocks")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.pixelSize: Theme.typography.panelTitleText
            font.weight: Theme.typography.weightBold
        }
        LogosText {
            objectName: "ruleSubtitle"
            Layout.fillWidth: true
            text: dlg.mode === "keys"
                  ? "Every app that keeps data for this wallet gets a new key for it, and re-encrypts the data the next time it reads it. Do this if you think someone may have seen one of the current keys."
                  : "Choose how this wallet unlocks. Each option says what it gains and what it gives up."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.textSecondary
        }

        // ── the rule ───────────────────────────────────────────────────────
        Repeater {
            model: dlg.mode === "rule" ? dlg.choices : []
            delegate: ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                LogosRadioButton {
                    id: choiceButton
                    objectName: "ruleChoice"
                    // Wraps on a phone; ends where its label does, so the rest of the line isn't it.
                    Layout.fillWidth: true
                    Layout.maximumWidth: Math.ceil(implicitWidth)
                    checkable: false
                    checked: index === dlg.choice
                    text: modelData.label
                    onClicked: dlg.choice = index
                }
                LogosText {
                    Layout.fillWidth: true
                    // Under the choice's label, past its indicator.
                    Layout.leftMargin: choiceButton.indicator ? choiceButton.indicator.width + choiceButton.spacing : 0
                    text: "Gains: " + modelData.gain
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.palette.textSecondary
                }
                LogosText {
                    Layout.fillWidth: true
                    Layout.leftMargin: choiceButton.indicator ? choiceButton.indicator.width + choiceButton.spacing : 0
                    text: "Gives up: " + modelData.giveUp
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.palette.textSecondary
                }
            }
        }

        // ── which password ─────────────────────────────────────────────────
        ColumnLayout {
            visible: dlg.mode === "rule" && dlg.needsPassword
            Layout.fillWidth: true
            spacing: Theme.spacing.tiny
            LogosText {
                text: "Password"
                textFormat: Text.PlainText
                font.bold: true
            }
            Repeater {
                model: dlg.passwords
                delegate: LogosRadioButton {
                    objectName: "rulePassword"
                    Layout.fillWidth: true
                    Layout.maximumWidth: Math.ceil(implicitWidth)
                    checkable: false
                    checked: dlg.chosenPassword === modelData.id
                    text: "“" + modelData.name + "”" + (modelData.wallets.length > 0
                          ? " · unlocks " + modelData.wallets.length + " wallet" + (modelData.wallets.length === 1 ? "" : "s") : "")
                    onClicked: dlg.passwordId = modelData.id
                }
            }
            LogosRadioButton {
                objectName: "ruleNewPassword"
                Layout.fillWidth: true
                Layout.maximumWidth: Math.ceil(implicitWidth)
                checkable: false
                checked: dlg.chosenPassword === "new"
                text: "A new password"
                onClicked: dlg.passwordId = "new"
            }
            LogosTextField {
                id: newName
                objectName: "ruleNewPasswordName"
                visible: dlg.chosenPassword === "new"
                Layout.fillWidth: true
                placeholderText: "Its name, shown when you unlock (e.g. Home)"
            }
            LogosTextField {
                id: newPassword
                objectName: "ruleNewPasswordField"
                visible: dlg.chosenPassword === "new"
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: "The password, 8 characters or more"
                Component.onCompleted: textInput.passwordMaskDelay = 0
            }
            LogosTextField {
                id: newAgain
                objectName: "ruleNewPasswordAgain"
                visible: dlg.chosenPassword === "new"
                Layout.fillWidth: true
                echoMode: TextInput.Password
                placeholderText: "The password again"
                Component.onCompleted: textInput.passwordMaskDelay = 0
            }
        }

        // ── new keys ───────────────────────────────────────────────────────
        // (The "what new keys does" explanation now sits under the title as the subtitle.)
        LogosCheckbox {
            id: nextIndex
            objectName: "keysNextIndex"
            visible: dlg.offersNewUnlockKey
            Layout.fillWidth: true
            Layout.maximumWidth: Math.ceil(implicitWidth)
            text: "Also change the wallet's unlock key, in case someone photographed a code your QR wallet showed"
        }

        LogosText {
            visible: dlg.newDeviceWay || dlg.stepPasswords.length > 0
            Layout.fillWidth: true
            text: dlg.mode === "keys" ? "To make the new keys:" : "To set it, this needs:"
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.bold: true
        }
        StepInputs {
            id: inputs
            Layout.fillWidth: true
            wallet: dlg.wallet
            needsDevice: dlg.newDeviceWay
            passwords: dlg.stepPasswords
        }
        LogosText {
            objectName: "ruleWorking"
            visible: dlg.working
            Layout.fillWidth: true
            text: "Confirm on the device."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }
        QrCodes {
            visible: dlg.working && dlg.backend !== null && dlg.parse(dlg.backend.qrJson, ({})).active === true
            Layout.fillWidth: true
            backend: dlg.backend
        }
        LogosText {
            objectName: "ruleError"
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
            objectName: "ruleClose"
            enabled: !dlg.calling
            text: dlg.working ? "Cancel" : "Close"
            onClicked: dlg.dismiss()
        }
    ]
    rightActions: [
        LogosButton {
            objectName: "ruleApply"
            variant: LogosButton.Variant.Primary
            enabled: !dlg.working && !dlg.calling && inputs.complete
                     && (dlg.mode === "keys" || (dlg.current !== null && dlg.newPasswordReady))
            text: dlg.mode === "keys" ? "Make new keys" : "Use this rule"
            onClicked: dlg.apply()
        }
    ]
}
