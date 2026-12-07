import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Theme
import "errors.js" as Errors

// Unlocking one wallet, once, for every app. It offers the wallet's ways in and asks for what the
// chosen one takes. When an app asked to open the wallet, that request is shown here beside it,
// in the signer manager's words, and opening it is the person's consent. A sheet across the
// bottom on a phone.
LogosDialog {
    id: dlg
    objectName: "unlockSheet"
    property var backend
    property string seed: ""
    // The open that brought the person here, if any.
    property string openHandle: ""
    // How many more wallets the ask that brought the person here unlocks after this one.
    property int after: 0
    // Up while the view names a wallet to unlock.
    property bool shown: false
    onShownChanged: shown ? open() : close()
    // The person closed it: Close, Cancel, Escape, a press outside or a drag down.
    signal dismissed()
    // Leave this wallet locked and go on to the next one asked for.
    signal skipped()

    preferredWidth: 640
    // An app's open is answered by Refuse or Open, as the buttons say: nothing else closes it.
    // A press beside it doesn't close it either, so a stray click cancels no ask and no device step.
    // Nor does anything while its own call runs: an unlock that starts a device step, closed before
    // the step showed, would go on unseen, and the app that asked would hear it was cancelled.
    closePolicy: closable ? Popup.CloseOnEscape : Popup.NoAutoClose
    readonly property bool closable: (dlg.appOpen === null || dlg.working || dlg.retyping) && !dlg.calling
    onRejected: dismiss()
    function dismiss() {
        if (dlg.working || dlg.retyping) dlg.backend.cancelUnlock()
        inputs.clear()
        retype.clear()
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
    // Not `title`: the dialog's own header would show it, as rich text.
    readonly property string walletTitle: wallet ? (wallet.privateName || wallet.name) : ""
    readonly property var step: parse(backend ? backend.unlockJson : "{}", ({}))
    readonly property bool mine: step.seed === seed
    readonly property bool working: mine && step.state === "device"
    readonly property bool retyping: mine && step.state === "needs_password"
    readonly property bool failed: tried && mine && step.state === "failed"
    readonly property bool unlocked: wallet !== null && wallet.locked === false
    // The app's open shown beside the wallet. Not `open`: a Dialog has open().
    readonly property var appOpen: {
        var o = parse(backend ? backend.openJson : "{}", ({}))
        return o.handle && o.handle === openHandle ? o : null
    }

    // What went wrong with this sheet's own unlock, as it answered: never the backend's live
    // walletError, which other views share. Cleared whenever the sheet opens, closes, moves to
    // another wallet or tries again, so nothing from an earlier attempt or another view shows.
    property string error: ""
    // An unlock was started from this opening of the sheet: only then is a failed step its own.
    property bool tried: false
    property int attempt: 0
    // From a call's start until it answers: the sheet stays, and its buttons wait. An answer that
    // never comes (the backend went away) holds them only until the call's budget has passed.
    property bool calling: false
    readonly property alias callDeadline: deadline
    Timer {
        id: deadline
        // A step makes up to five signer manager calls of 20 s each.
        interval: 110000
        running: dlg.calling
        onTriggered: {
            dlg.calling = false
            dlg.error = "The Signer did not answer, so it may have been done. Check before trying again."
        }
    }
    // Not reset(): a Dialog has a reset signal.
    function clearAll() { error = ""; tried = false; calling = false; attempt++; inputs.clear(); retype.clear() }
    onVisibleChanged: clearAll()
    onUnlockedChanged: if (unlocked) error = ""
    // Ask the backend, and keep its refusal here as this sheet's own error.
    function ask(reply, fallback) {
        var backend = dlg.backend
        dlg.error = ""
        dlg.calling = true
        var mine = ++dlg.attempt
        logos.watch(reply,
                    function (ok) {
                        if (mine !== dlg.attempt) return
                        dlg.calling = false
                        if (!ok) dlg.error = Errors.human(backend.walletError) || fallback
                    },
                    function () {
                        if (mine !== dlg.attempt) return
                        dlg.calling = false
                        dlg.error = "The Signer did not answer. Try again."
                    })
    }

    property int wayIndex: 0
    onSeedChanged: { wayIndex = 0; clearAll() }
    onOpenHandleChanged: if (openHandle !== "" && backend) ask(backend.showOpen(openHandle), "Could not show that request.")
    readonly property var ways: wallet ? wallet.ways || [] : []
    readonly property var way: ways.length > wayIndex ? ways[wayIndex] : null
    readonly property bool takesDevice: way !== null && way.factors.some(function (f) { return f.kind === "device" })
    readonly property var wayPasswords: way === null ? [] : way.factors
        .filter(function (f) { return f.kind === "password" })
        .map(function (f) { return { id: f.id, name: f.name || "?" } })

    function wayText(w) {
        var parts = w.factors.map(function (f) {
            return f.kind === "device" ? (dlg.keystoreOnly() ? "its keystore password" : "the device")
                                       : "the password “" + (f.name || "?") + "”"
        })
        return parts.join(" and ")
    }
    // A keystore wallet's device is the keystore: its own password unlocks it.
    function keystoreOnly() {
        var hs = wallet ? wallet.holders || [] : []
        return hs.length > 0 && hs.every(function (h) { return h.kind === "keystore" })
    }
    function workingText() {
        var kind = ""
        var hs = wallet ? wallet.holders || [] : []
        for (var i = 0; i < hs.length; i++)
            if (hs[i].signer === step.holder) kind = hs[i].kind
        if (kind === "keycard_shell") return "Confirm on the Shell: it asks to unlock this wallet."
        if (kind === "keycard") return "The card is working: keep it in the reader."
        if (kind === "qr") return "Scan these codes with the QR wallet, then show its answer to the camera."
        if (step.step === "confirm_on_device") return "Confirm on the device."
        return "Working…"
    }

    body: ColumnLayout {
        spacing: Theme.spacing.small

        LogosText {
            objectName: "unlockTitle"
            Layout.fillWidth: true
            text: (dlg.unlocked ? "Unlocked: " : "Unlock ") + dlg.walletTitle
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.pixelSize: Theme.typography.panelTitleText
            font.weight: Theme.typography.weightBold
        }
        LogosText {
            objectName: "unlockAfter"
            visible: dlg.after > 0
            Layout.fillWidth: true
            text: dlg.after === 1 ? "Then 1 more wallet." : "Then " + dlg.after + " more wallets."
            color: Theme.palette.textSecondary
        }
        LogosText {
            Layout.fillWidth: true
            text: dlg.unlocked
                  ? "This wallet's accounts are available to apps. Each request needs your approval unless you've given that app an allowance. It stays unlocked until you lock it or quit."
                  : "Makes this wallet's accounts available so apps can ask to use it. Each request needs your approval unless you've given that app an allowance. It stays unlocked until you lock it or quit."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.textSecondary
        }
        LogosText {
            objectName: "unlockNoWay"
            visible: !dlg.unlocked && dlg.wallet !== null && dlg.ways.length === 0
            Layout.fillWidth: true
            text: "This wallet has no way in yet: it was added this session and needs a password before it can be unlocked again."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        // ── how ─────────────────────────────────────────────────────────────
        ColumnLayout {
            visible: !dlg.unlocked && !dlg.working && !dlg.retyping
            Layout.fillWidth: true
            spacing: Theme.spacing.tiny
            LogosText {
                visible: dlg.ways.length > 1
                text: "Unlock with"
                textFormat: Text.PlainText
                font.bold: true
            }
            Repeater {
                model: dlg.ways.length > 1 ? dlg.ways : []
                delegate: LogosRadioButton {
                    objectName: "unlockWay"
                    checkable: false
                    checked: index === dlg.wayIndex
                    text: dlg.wayText(modelData)
                    onClicked: { dlg.wayIndex = index; inputs.clear() }
                }
            }
            // One way in: named unless it is the device alone, which the holder row below
            // (StepInputs) already spells out. A way that also takes a password names it here, so
            // the password's name stays on screen once its field is typed into.
            LogosText {
                objectName: "unlockWayLine"
                visible: dlg.ways.length === 1 && (!dlg.takesDevice || dlg.wayPasswords.length > 0)
                Layout.fillWidth: true
                text: dlg.way ? "Unlocks with " + dlg.wayText(dlg.way) + "." : ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
            }
            StepInputs {
                id: inputs
                Layout.fillWidth: true
                wallet: dlg.wallet
                needsDevice: dlg.takesDevice
                passwords: dlg.wayPasswords
            }
        }

        // ── the device at work ──────────────────────────────────────────────
        LogosText {
            objectName: "unlockWorking"
            visible: dlg.working
            Layout.fillWidth: true
            text: dlg.workingText()
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }
        QrCodes {
            visible: dlg.working && dlg.backend !== null && dlg.parse(dlg.backend.qrJson, ({})).active === true
            Layout.fillWidth: true
            backend: dlg.backend
        }

        // ── the device answered, a password didn't ──────────────────────────
        LogosText {
            objectName: "unlockRetype"
            visible: dlg.retyping
            Layout.fillWidth: true
            text: (Errors.human(dlg.step.error) || "A password is not correct.").replace(/([^.!?])$/, "$1.")
                  + " The device has answered: type the password again."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.error
        }
        StepInputs {
            id: retype
            visible: dlg.retyping
            Layout.fillWidth: true
            wallet: dlg.wallet
            needsDevice: false
            passwords: dlg.retyping ? dlg.wayPasswords : []
        }

        LogosText {
            objectName: "unlockFailed"
            visible: dlg.failed && !dlg.unlocked
            Layout.fillWidth: true
            text: Errors.human(dlg.step.error) || "The wallet was not unlocked."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.error
        }
        LogosText {
            objectName: "unlockError"
            visible: dlg.error !== ""
            Layout.fillWidth: true
            text: dlg.error
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.error
        }

        // ── an app asked to open it ─────────────────────────────────────────
        ColumnLayout {
            objectName: "unlockOpen"
            visible: dlg.appOpen !== null
            Layout.fillWidth: true
            spacing: Theme.spacing.tiny
            LogosText {
                text: "An app asks to open this wallet"
                textFormat: Text.PlainText
                font.bold: true
            }
            Repeater {
                model: dlg.appOpen ? dlg.appOpen.lines || [] : []
                delegate: LogosText {
                    objectName: "unlockOpenLine"
                    Layout.fillWidth: true
                    text: modelData
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.family: "monospace"
                }
            }
            LogosText {
                visible: !dlg.unlocked
                Layout.fillWidth: true
                text: "Unlock the wallet first: then you can open it for that app."
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.palette.textSecondary
            }
            LogosButtonRow {
                Layout.fillWidth: true
                stackOnPhone: false
                leftActions: [
                    LogosButton {
                        objectName: "unlockOpenRefuse"
                        enabled: !dlg.calling
                        text: "Refuse"
                        onClicked: dlg.ask(dlg.backend.rejectOpen(dlg.appOpen.handle), "Could not refuse it.")
                    }
                ]
                rightActions: [
                    LogosButton {
                        objectName: "unlockOpenConsent"
                        enabled: dlg.unlocked && !dlg.calling
                        text: "Open it for that app"
                        onClicked: dlg.ask(dlg.backend.consentOpen(dlg.appOpen.handle, dlg.appOpen.bundle_id, ""), "Could not open it for that app.")
                    }
                ]
            }
        }
    }

    leftActions: [
        LogosButton {
            objectName: "unlockClose"
            // An app's open is answered by Refuse or Open; a device step keeps its Cancel.
            visible: dlg.appOpen === null || dlg.working || dlg.retyping
            enabled: !dlg.calling
            text: dlg.working ? "Cancel" : "Close"
            onClicked: dlg.dismiss()
        },
        LogosButton {
            objectName: "unlockSkip"
            visible: dlg.after > 0 && !dlg.unlocked
            enabled: !dlg.calling
            text: "Skip"
            onClicked: {
                if (dlg.working || dlg.retyping) dlg.backend.cancelUnlock()
                inputs.clear()
                retype.clear()
                dlg.skipped()
            }
        }
    ]
    rightActions: [
        LogosButton {
            objectName: "unlockRetry"
            visible: dlg.retyping
            enabled: retype.complete && !dlg.calling
            variant: LogosButton.Variant.Primary
            text: "Try again"
            onClicked: {
                // A wrong password comes back in the step itself (unlockRetype above).
                dlg.error = ""
                dlg.calling = true
                var mine = ++dlg.attempt
                logos.watch(dlg.backend.retryUnlock(retype.passwordsJson()),
                            function () { if (mine === dlg.attempt) dlg.calling = false },
                            function () {
                                if (mine !== dlg.attempt) return
                                dlg.calling = false
                                dlg.error = "The Signer did not answer. Try again."
                            })
                retype.clear()
            }
        },
        LogosButton {
            objectName: "unlockButton"
            // Kept, off, while the device works, so the sheet's buttons don't change under the person.
            visible: !dlg.unlocked && !dlg.retyping && dlg.way !== null
            enabled: inputs.complete && !dlg.working && !dlg.calling
            variant: LogosButton.Variant.Primary
            text: dlg.working ? "Unlocking…" : dlg.takesDevice && inputs.asks === "" ? "Unlock with the device" : "Unlock"
            onClicked: {
                var holder = dlg.takesDevice && inputs.holder ? inputs.holder.signer : ""
                dlg.tried = true
                // Its own answer, read as it comes: a refusal names why in walletError then.
                dlg.ask(dlg.backend.unlockWallet(dlg.seed, dlg.way.id, holder,
                                                     dlg.takesDevice ? inputs.secret : "", inputs.passwordsJson()),
                          "The wallet was not unlocked.")
                inputs.clear()
            }
        }
    ]
}
