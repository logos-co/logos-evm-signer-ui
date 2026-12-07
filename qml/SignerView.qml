import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Layouts
import Logos.Theme
import "errors.js" as Errors

// The signing approval surface.
//
// This view renders the signer manager's own lines VERBATIM and collects the vault
// password. It never parses an intent — it has no client for any wallet module
// and could not decode one. Every line on screen came from the manager that will
// have the signature produced.
//
// Rendering rule: every text item in the request region sets
// `textFormat: Text.PlainText` explicitly. LogosText is a bare Text with no
// textFormat, i.e. Qt's AutoText HTML autodetection, so a line containing
// markup would otherwise render as markup. Nothing here elides or reformats.
Item {
    id: root
    objectName: "signerRoot"
    anchors.fill: parent

    // Paint the surface. Without this the QQuickWidget's own (white) clear
    // colour shows through, and LogosText defaults to Theme.palette.text —
    // which is a LIGHT colour under the dark theme, so every label rendered
    // white-on-white and the view looked empty even though it had loaded.
    Rectangle {
        anchors.fill: parent
        color: Theme.palette.background
    }

    readonly property var backend: logos.module("evm_signer_ui")

    // `ready` must be a writable property fed by the bridge's signal, NOT a
    // binding. `logos.isViewModuleReady(...)` is a function call, and a
    // function call is not a reactive dependency: a binding containing one
    // evaluates once, at creation, when the ui-host has not finished handing
    // over yet — so it latches false forever and the view sits on "Connecting…"
    // with a backend that is in fact working.
    property bool ready: false

    // ── wallets ─────────────────────────────────────────────────────────────
    // 0: the requests, 1: the wallets.
    property int page: 0
    // Leaving the Passwords tab (a request or an unlock brings another tab up) closes its sheet.
    onPageChanged: {
        if (tabs.currentIndex !== page) tabs.currentIndex = page
        if (page !== 2) root.pwMode = ""
        root.walletErrorSeen = root.ready ? backend.walletError : ""
    }

    // ── one error, one place ────────────────────────────────────────────────
    // The backend keeps a single walletError for every wallet action, and it stays set until the
    // next action succeeds. A sheet reads it as its own call answers and shows it itself, so the
    // page line behind it shows only what the page did: never while a sheet is up, and never an
    // error already shown before a sheet opened or closed or the tab changed.
    readonly property bool sheetUp: unlockSheet.visible || ruleSheet.visible || pwSheet.visible
    property string walletErrorSeen: ""
    onSheetUpChanged: root.walletErrorSeen = root.ready ? backend.walletError : ""
    // An action on the page itself: its answer shows on the page, even worded as the last one.
    function pageAction() { root.walletErrorSeen = "" }
    readonly property string pageWalletError:
        !ready || sheetUp || backend.walletError === walletErrorSeen ? "" : Errors.human(backend.walletError)
    // The wallet the Unlock sheet is for, and the open that brought the person there, if any.
    property string unlockSeed: ""
    property string unlockOpen: ""
    property string ruleSeed: ""
    property string ruleMode: "rule"
    // The password sheet over the Passwords tab: "" | add | rename | change | remove, plus its target.
    property string pwMode: ""
    property string pwId: ""
    property string pwName: ""
    property int pwWallets: 0
    function openPw(mode, id, name, wallets) {
        root.pwId = id || ""
        root.pwName = name || ""
        root.pwWallets = wallets || 0
        root.pwMode = mode
    }
    // The Unlock sheet is up for a `wallets.unlock` intents_module delivered to the backend, which
    // answers it: `backend.unlockAskJson` names the wallet, and the backend moves through the rest.
    // The view answers no intent itself.
    property bool unlockAsked: false
    readonly property var unlockAsk: ready ? parsed(backend.unlockAskJson, ({})) : ({})
    function takeUnlockAsk() {
        var ask = root.unlockAsk
        if (ask.seed) {
            root.unlockAsked = true
            root.openUnlock(ask.seed, ask.openHandle || "")
        } else if (root.unlockAsked) {
            // The backend answered it: the sheet goes with it.
            root.unlockAsked = false
            root.unlockSeed = ""
            root.unlockOpen = ""
        }
    }
    onUnlockAskChanged: takeUnlockAsk()
    function parsed(raw, empty) {
        try { return JSON.parse(raw) } catch (e) { return empty }
    }
    function openUnlock(seed, openHandle) {
        root.page = 1
        // The wallet first: the sheet starts clean for it, then shows the open it was brought for.
        root.unlockSeed = seed
        root.unlockOpen = openHandle || ""
    }
    function closeUnlock() {
        if (root.unlockAsked) {
            root.unlockAsked = false
            backend.unlockAskClosed(root.unlockSeed)
        }
        root.unlockSeed = ""
        root.unlockOpen = ""
    }
    function openRule(seed, mode) {
        root.ruleMode = mode
        root.ruleSeed = seed
        ruleSheet.prepare()
    }

    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName === "evm_signer_ui") root.ready = isReady && root.backend !== null
        }
    }

    Connections {
        target: root.ready ? root.backend : null
        // The rule or keys sheet closes once its step is done. An asked-for unlock moves on in
        // the backend, which names the next wallet in unlockAskJson.
        function onUnlockEnded(seed, ok) {
            if (ok && seed === root.ruleSeed) root.ruleSeed = ""
        }
        function onWalletErrorChanged() {
            if (root.backend.walletError === "") root.walletErrorSeen = ""
        }
        function onOpenSettled(handle, state) {
            if (handle === root.unlockOpen) root.closeUnlock()
        }
        // intents_module delivered an approval, and the backend put it on screen.
        function onApprovalRequested(handle) {
            root.page = 0
        }
        function onRenderedHandleChanged() {
            root.approving = false
        }
    }

    Component.onCompleted: root.ready = root.backend !== null && logos.isViewModuleReady("evm_signer_ui")
    readonly property var queue: {
        try { return JSON.parse(backend ? backend.pendingJson : "[]") } catch (e) { return [] }
    }
    // Any wallet unlocked that a lock would close — gates the header's "Lock all". An always-unlocked
    // wallet (no secret to its rule) stays open whatever is locked, so it doesn't arm the button.
    readonly property bool anyLockable: {
        if (!ready || backend === null) return false
        var ws = root.parsed(backend.walletsJson, ({})).wallets || []
        return ws.some(function (w) { return w.locked === false && !w.alwaysUnlocked })
    }
    readonly property bool showing: ready && backend.renderedHandle !== ""
    // From Approve's click until its call answers: the request is being decided, and the backend's
    // state about it comes back after the call. No second Approve, and no Reject or Back meanwhile.
    // An answer that never comes (the backend went away) doesn't keep them off: they come back when
    // another request is on screen, the backend is ready again, or the call's budget has passed.
    property bool approving: false
    onReadyChanged: root.approving = false
    Timer {
        objectName: "approvingDeadline"
        // approve() makes at most three signer manager calls of 20 s each, and asks a token list.
        interval: 70000
        running: root.approving
        onTriggered: root.approving = false
    }
    // Approved, and its device signing: the device decides now. Back stays only to stop a QR
    // wallet's codes, which ends its session and so the request.
    readonly property bool deciding: approving || (showing && backend.renderedSigning === true)
    // No secret to type: an unlock covers this request, or its device asks the person itself.
    readonly property bool needsSecret: showing && !backend.renderedUnlocked && backend.renderedCollects !== "nothing"
    readonly property var unattended: {
        try { return JSON.parse(backend ? backend.unattendedJson : "[]") } catch (e) { return [] }
    }
    // A QR wallet's request, once approved: drawn here, where it was approved, as the codes that
    // carry it to the wallet; then how the camera reads its answer. No picture comes here.
    readonly property var qr: {
        try { return JSON.parse(backend ? backend.qrJson : "{}") } catch (e) { return ({}) }
    }
    readonly property var qrFrames: {
        try { return JSON.parse(backend ? backend.qrFramesJson : "[]") } catch (e) { return [] }
    }
    readonly property bool qrDrawing: showing && backend.renderedSigning === true && qr.active === true
    property int qrIndex: 0
    onQrFramesChanged: qrIndex = 0
    Timer {
        interval: Math.max(50, root.qr.interval_ms || 200)
        running: root.qrDrawing && root.qr.step === "show" && root.qrFrames.length > 1
        repeat: true
        onTriggered: root.qrIndex = (root.qrIndex + 1) % root.qrFrames.length
    }
    // Who signs, named as in "Sign with"; a signer the manager doesn't list keeps its module id.
    readonly property string signerLine: {
        if (!showing || backend.renderedSigner === "") return ""
        var h = holders.filter(function (x) { return x.signer === backend.renderedSigner })[0]
        var how = backend.renderedUnlocked ? "no password needed for this request"
                : backend.renderedCollects === "nothing" ? "confirm on the device when it asks"
                : backend.renderedCollects === "pin" ? "asks for the card's PIN"
                : "asks for the account's password"
        return "Signs with: " + (h ? holderName(h) : backend.renderedSigner) + " — " + how
    }

    // Every signer holding the account, ranked by the manager. With more than one, the person picks.
    readonly property var holders: {
        try { return JSON.parse(backend ? backend.renderedSignersJson : "[]") } catch (e) { return [] }
    }
    readonly property bool choosing: showing && holders.length > 1 && backend.renderedSigning !== true
    function holderName(h) {
        if (h.transport === "keystore") return "This device (Keystore)"
        if (h.transport === "reader") return "Keycard · reader"
        if (h.transport === "usb") {
            var named = { keycard_shell: "Keycard Shell", ledger: "Ledger", trezor: "Trezor" }
            return (named[h.kind] || h.model || h.signer) + " · USB"
        }
        if (h.transport === "qr") return h.model && h.model !== "QR wallet" ? "QR · " + h.model : "QR wallet"
        return h.model || h.signer
    }
    function holderState(h) {
        return h.presence === "local" ? "ready" : h.presence === "connected" ? "connected"
             : h.presence === "absent" ? "not connected" : ""
    }
    function holderHow(h) {
        if (h.canTake !== true) return h.why || "It can't sign this request."
        if (h.presence === "absent")
            return h.transport === "reader" ? "Insert the card in a reader to sign with it." : "Connect it to sign with it."
        if (h.signer === backend.renderedSigner && backend.renderedUnlocked) return "No password needed for this request."
        if (h.collects === "password") return "Asks for the account's password."
        if (h.collects === "pin") return "Asks for the card's PIN."
        if (h.transport === "qr") return "Shows the request as codes here, then reads its answer."
        return h.kind === "keycard_shell" ? "Confirm on the Shell when it asks." : "Confirm on the device when it asks."
    }

    component Section: Rectangle {
        id: sec
        property int number: 0
        property string heading: ""
        property string caption: ""
        default property alias content: body.data
        Layout.fillWidth: true
        color: "transparent"
        border.color: Theme.palette.border
        border.width: Theme.size.borderWidth
        radius: Theme.spacing.radiusSmall
        implicitHeight: inner.implicitHeight + 2 * Theme.spacing.medium

        ColumnLayout {
            id: inner
            anchors.fill: parent
            anchors.margins: Theme.spacing.medium
            spacing: Theme.spacing.tiny

            LogosText {
                Layout.fillWidth: true
                text: sec.number + ".  " + sec.heading
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.bold: true
            }
            LogosText {
                Layout.fillWidth: true
                visible: sec.caption !== ""
                text: sec.caption
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.italic: true
                opacity: 0.75
            }
            ColumnLayout {
                id: body
                Layout.fillWidth: true
                Layout.topMargin: Theme.spacing.tiny
                spacing: Theme.spacing.tiny / 2
            }
        }
    }

    // A line of the manager's or the requester's text. Monospace and plain: see
    // the rendering rule at the top of this file.
    component Line: LogosText {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: "monospace"
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: Theme.spacing.large
        anchors.bottomMargin: Theme.spacing.large
        anchors.leftMargin: Theme.pageMargin(root.width)
        anchors.rightMargin: Theme.pageMargin(root.width)
        spacing: Theme.spacing.medium

        // Title, (i) and subtitle; Lock all at the end, under them where the line is short.
        LogosItemLayout {
            objectName: "signerHeader"
            Layout.fillWidth: true
            spacing: Theme.spacing.small
            ColumnLayout {
                spacing: 0
                RowLayout {
                    spacing: Theme.spacing.tiny
                    LogosText {
                        text: "Signer"
                        color: Theme.palette.text
                        font.pixelSize: Theme.typography.titleText
                        font.weight: Theme.typography.weightBold
                    }
                    LogosInfoButton {
                        objectName: "signerInfo"
                        title: "What the Signer does"
                        Accessible.name: "Help: what the Signer does"
                        text: "The Signer keeps your wallets' unlock keys, passwords and rules, and it is the only screen that shows what you are about to sign and takes your vault password. Wallets appear here once a device or key app (Keycard, Keys, a QR wallet) enrolls them; each unlocks by its own rule. Rules and passwords you set here are saved on this computer; a wallet is renamed or removed in the app that holds it."
                    }
                }
                LogosText {
                    Layout.fillWidth: true
                    text: "Signing requests and wallets"
                    wrapMode: Text.Wrap
                    color: Theme.palette.textSecondary
                    font.pixelSize: Theme.typography.secondaryText
                }
            }
            trailing: [
                // "Connecting…" only while the backend is coming up; once ready the view self-updates
                // (backend polls every 1s and refreshes on manager events), so no status line or Refresh.
                LogosText {
                    Layout.alignment: Qt.AlignVCenter
                    visible: !root.ready
                    text: "Connecting…"
                    textFormat: Text.PlainText
                    color: Theme.palette.textSecondary
                    font.pixelSize: Theme.typography.secondaryText
                },
                LogosButton {
                    objectName: "lockAllButton"
                    text: "Lock all"
                    enabled: root.ready && root.anyLockable
                    onClicked: { root.pageAction(); root.backend.lockWallets("[]") }
                }
            ]
        }

        LogosText {
            objectName: "requestError"
            visible: root.ready && (backend.lastError !== "" || backend.approveUnknown === true) && !root.sheetUp
            Layout.fillWidth: true
            // Approve's call got no answer: it may have gone through.
            text: !root.ready ? ""
                : backend.approveUnknown === true
                ? "No answer came about this approval, so it isn't known whether it went through. If it did, the request leaves this screen; if it stays, you can approve it again."
                : Errors.human(backend.lastError)
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.error
        }

        LogosTabBar {
            id: tabs
            objectName: "signerTabs"
            Layout.fillWidth: true
            // Not bound to root.page: a click assigns currentIndex and would break the binding.
            onCurrentIndexChanged: root.page = currentIndex
            LogosTabButton { text: root.queue.length > 0 ? "Requests (" + root.queue.length + ")" : "Requests" }
            LogosTabButton { text: "Wallets" }
            LogosTabButton { text: "Passwords" }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            // Breathing room between the tab bar and the tab content, as in the Keycard app.
            Layout.topMargin: Theme.spacing.medium
            currentIndex: root.page

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Theme.spacing.medium

                // ── what just happened ──────────────────────────────────────────────
                // The backend's status, only when it says something the person waits for: an
                // approval's outcome ("Approved — 3 items signed", held past the next poll), a
                // device at work, or the manager out of reach. The routine "Ready", "Nothing to
                // approve" and "N waiting" are left out: the tab's count and the queue say those.
                LogosText {
                    objectName: "signerStatus"
                    readonly property string status: root.ready ? (backend.statusText || "") : ""
                    visible: status !== "" && status !== "Ready" && status !== "Nothing to approve"
                             && !/^[0-9]+ waiting$/.test(status)
                    Layout.fillWidth: true
                    text: status
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.bold: true
                }

                // ── the queue ───────────────────────────────────────────────────────
                LogosText {
                    visible: !root.showing && root.queue.length > 0
                    text: "Select a request to review:"
                    textFormat: Text.PlainText
                }
                EmptyState {
                    visible: !root.showing && root.queue.length === 0 && root.unattended.length === 0
                    title: "No signing requests"
                    subtitle: "When an app asks you to sign something, it appears here for you to review and approve."
                }

                ListView {
                    visible: !root.showing && root.queue.length > 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: Theme.spacing.small
                    model: root.queue
                    delegate: LogosButton {
                        objectName: "queueRow"
                        width: ListView.view.width
                        // Summary only — the queue never carries leg detail.
                        text: (modelData.requester || "unknown") + " — " +
                              (modelData.purpose || "signature") + "  [" +
                              String(modelData.handle).substring(0, 12) + "]"
                        onClicked: backend.acknowledge(modelData.handle)
                    }
                }

                // ── signed without asking ───────────────────────────────────────────
                // Inside an unlock the person granted without confirmation: listed, so it is never unseen twice.
                LogosText {
                    objectName: "unattendedHeading"
                    visible: !root.showing && root.unattended.length > 0
                    text: "Signed without asking:"
                    textFormat: Text.PlainText
                    font.bold: true
                }
                Repeater {
                    model: root.showing ? [] : root.unattended
                    delegate: LogosText {
                        objectName: "unattendedLine"
                        Layout.fillWidth: true
                        text: (modelData.requester || "unknown") + " — " + modelData.account
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                    }
                }

                // ── the request under review ────────────────────────────────────────
                //
                // Three sections, in this order and never merged: who is asking and what THEY
                // say it is for; what is actually signed; and what this signer makes of that.
                // The first is requester-authored, the second is the manager's, the third is
                // this backend's — and a human has to be able to tell them apart at a glance,
                // because the whole class of attack here is text that looks like it came from
                // somewhere more trustworthy than it did.
                ColumnLayout {
                    visible: root.showing
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Theme.spacing.small

                    ScrollView {
                        id: requestScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth

                        ColumnLayout {
                            width: requestScroll.availableWidth
                            spacing: Theme.spacing.small

                            Section {
                                objectName: "sectionRequester"
                                number: 1
                                // The module id the manager gave, never a name the requester chose.
                                heading: "Requested by: " + (root.ready ? backend.renderedRequester : "")
                                caption: "What that app says this is for. Its own words — this " +
                                         "signer cannot check any of it."

                                Repeater {
                                    model: root.ready ? backend.claimLines : []
                                    delegate: Line {
                                        objectName: "claimLine"
                                        text: modelData
                                    }
                                }
                                Line {
                                    objectName: "noClaimLine"
                                    visible: root.ready && backend.claimLines.length === 0
                                    text: "(it gave no reason)"
                                    font.family: "sans-serif"
                                    font.italic: true
                                }
                            }

                            Section {
                                objectName: "sectionSigned"
                                number: 2
                                heading: "What you are signing"
                                caption: "The signer manager's own reading of the request, shown " +
                                         "in full and never shortened. This is what the signature " +
                                         "will cover."

                                Repeater {
                                    model: root.ready ? backend.renderLines : []
                                    delegate: Line {
                                        objectName: "renderLine"
                                        text: modelData
                                    }
                                }
                            }

                            Section {
                                objectName: "sectionInterpretation"
                                number: 3
                                heading: "What this signer makes of section 2"
                                caption: "Decoded on this device from the lines above. Not part " +
                                         "of what is signed, and every line says how sure it is."

                                Repeater {
                                    // Named so the doc-test can assert the line COUNT: what this
                                    // layer must not do over a verified address is add anything,
                                    // and only a count can catch an absence.
                                    objectName: "interpretationLines"
                                    model: root.ready ? backend.interpretationLines : []
                                    delegate: Line {
                                        objectName: "interpretationLine"
                                        text: modelData
                                    }
                                }
                                Line {
                                    objectName: "noInterpretationLine"
                                    visible: root.ready && backend.interpretationLines.length === 0
                                    text: "(nothing could be decoded — which is normal for a " +
                                          "message, a digest, or a call this signer does not know)"
                                    font.family: "sans-serif"
                                    font.italic: true
                                }
                            }
                        }
                    }

                    LogosText {
                        objectName: "signerLine"
                        visible: root.signerLine !== "" && !root.choosing
                        Layout.fillWidth: true
                        text: root.signerLine
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                    }

                    // Which signer signs: the request and its commitment stay the same whichever is picked,
                    // so only the secret below changes, and a typed one is cleared.
                    ColumnLayout {
                        objectName: "signWith"
                        visible: root.choosing
                        Layout.fillWidth: true
                        spacing: Theme.spacing.tiny

                        LogosText {
                            text: "Sign with"
                            textFormat: Text.PlainText
                            font.bold: true
                        }
                        Repeater {
                            model: root.choosing ? root.holders : []
                            // The signer, then its state and how it signs; under it where the line is short.
                            delegate: Flow {
                                objectName: "signWithRow"
                                Layout.fillWidth: true
                                spacing: Theme.spacing.small
                                enabled: modelData.canTake === true && modelData.presence !== "absent"
                                LogosRadioButton {
                                    objectName: "signWithChoice"
                                    width: Math.min(implicitWidth, parent.width)
                                    // Not checkable: the manager's answer says who signs, not the click.
                                    checkable: false
                                    checked: modelData.signer === backend.renderedSigner
                                    text: root.holderName(modelData)
                                    // The reply is pending until it answers, and a pending reply is
                                    // always truthy: wait for the answer before clearing the secret.
                                    onClicked: logos.watch(backend.chooseSigner(backend.renderedHandle, modelData.signer),
                                                           function (chosen) { if (chosen) pw.text = "" })
                                }
                                LogosText {
                                    objectName: "signWithState"
                                    text: root.holderState(modelData)
                                    textFormat: Text.PlainText
                                    opacity: 0.75
                                }
                                LogosText {
                                    objectName: "signWithHow"
                                    width: Math.min(implicitWidth, parent.width)
                                    text: root.holderHow(modelData)
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    color: Theme.palette.textSecondary
                                }
                            }
                        }
                    }

                    LogosText {
                        objectName: "deviceWaiting"
                        visible: root.showing && backend.renderedSigning === true && !root.qrDrawing
                                 && root.qr.in_window !== true
                        Layout.fillWidth: true
                        text: "Approved here. Now confirm on the device: this request stays until it answers."
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary
                    }

                    LogosText {
                        objectName: "qrInWindow"
                        visible: root.showing && backend.renderedSigning === true && root.qr.in_window === true
                        Layout.fillWidth: true
                        text: "Approved here. Continue in the Logos QR window: it showed this request before this app could."
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary
                    }

                    ColumnLayout {
                        objectName: "qrPanel"
                        visible: root.qrDrawing
                        Layout.fillWidth: true
                        spacing: Theme.spacing.small

                        LogosText {
                            objectName: "qrHint"
                            Layout.fillWidth: true
                            text: root.qr.hint || ""
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                        }

                        // Dark modules on white whatever the theme, with the quiet zone a reader needs, and
                        // whole pixels a module so the edges stay sharp.
                        Canvas {
                            id: qrCanvas
                            objectName: "qrCode"
                            visible: root.qr.step === "show" && root.qrFrames.length > 0
                            // As wide as the panel, up to 420, and square.
                            Layout.alignment: Qt.AlignHCenter
                            Layout.fillWidth: true
                            Layout.maximumWidth: 420
                            Layout.preferredHeight: width
                            property var frame: root.qrFrames.length > 0
                                                ? root.qrFrames[root.qrIndex % root.qrFrames.length] : null
                            onFrameChanged: requestPaint()
                            onVisibleChanged: requestPaint()
                            onPaint: {
                                var ctx = getContext("2d")
                                ctx.fillStyle = "white"
                                ctx.fillRect(0, 0, width, height)
                                if (!frame) return
                                var quiet = 4
                                var side = Math.min(width, height)
                                var m = Math.floor(side / (frame.size + 2 * quiet))
                                var off = Math.floor((side - m * frame.size) / 2)
                                ctx.fillStyle = "black"
                                for (var y = 0; y < frame.size; y++) {
                                    for (var x = 0; x < frame.size; x++) {
                                        if (frame.bits.charAt(y * frame.size + x) === "1")
                                            ctx.fillRect(off + x * m, off + y * m, m, m)
                                    }
                                }
                            }
                        }

                        LogosText {
                            objectName: "qrCamera"
                            visible: root.qr.step === "scan"
                            Layout.fillWidth: true
                            text: root.qr.seeing === true
                                  ? "A code is in view: hold it steady."
                                  : "No code in view yet: hold the wallet's answer up to the camera."
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                        }

                        LogosText {
                            objectName: "qrProgress"
                            visible: (root.qr.expected || 0) > 0
                            text: "Read " + (root.qr.received || 0) + " of " + (root.qr.expected || 0) + " parts"
                            textFormat: Text.PlainText
                        }

                        LogosButtonRow {
                            Layout.fillWidth: true
                            leftActions: [
                                LogosButton {
                                    objectName: "qrStepButton"
                                    visible: (root.qr.label || "") !== ""
                                    text: root.qr.label || ""
                                    onClicked: backend.qrPress()
                                }
                            ]
                            rightActions: [
                                LogosButton {
                                    objectName: "qrCancelButton"
                                    text: "Cancel"
                                    onClicked: backend.qrCancel()
                                }
                            ]
                        }
                    }

                    LogosTextField {
                        id: pw
                        // Addressable by name: the doc-test harness locates fields with
                        // find_by "objectName", and a type name is not stable (QML
                        // decorates it, e.g. LogosTextField_QMLTYPE_18).
                        objectName: "vaultPasswordField"
                        visible: root.needsSecret
                        Layout.fillWidth: true
                        echoMode: TextInput.Password
                        placeholderText: root.showing && backend.renderedCollects === "pin" ? "Card PIN" : "Vault password"

                        // Mask every character immediately. Qt's default reveals the
                        // last character typed for a second, which is exactly the
                        // character an onlooker needs. `passwordMaskDelay` lives on the
                        // inner TextInput -- LogosTextField does not re-expose it, but
                        // it does expose the input itself as a readonly alias, so set
                        // it there. Assigning it on the control fails to compile with
                        // "Cannot assign to non-existent property", which takes the
                        // WHOLE view down: a QML compile error means the plugin never
                        // renders at all.
                        Component.onCompleted: textInput.passwordMaskDelay = 0
                    }

                    // Reject and Back at the start, Approve at the end; stacked on a phone, Approve last.
                    LogosButtonRow {
                        objectName: "signerButtons"
                        Layout.fillWidth: true
                        leftActions: [
                            LogosButton {
                                objectName: "signerRejectButton"
                                text: "Reject"
                                enabled: !root.deciding
                                onClicked: { backend.reject(backend.renderedHandle); pw.text = "" }
                            },
                            LogosButton {
                                objectName: "signerBackButton"
                                text: "Back"
                                enabled: !root.deciding || root.qrDrawing
                                // Walking away without deciding leaves the request queued.
                                onClicked: {
                                    // A QR wallet's codes are drawn only here: leaving stops showing and reading
                                    // them, and so cancels its signature, rather than leave the camera waiting.
                                    if (root.qrDrawing) backend.qrCancel()
                                    backend.dismiss()
                                    pw.text = ""
                                }
                            }
                        ]
                        rightActions: [
                            LogosButton {
                                id: approveBtn
                                objectName: "signerApproveButton"
                                // The dwell flag is owned by C++, so editing this binding
                                // cannot shorten it; the backend refuses early approvals
                                // regardless of what the view believes.
                                enabled: root.ready && backend.dwellElapsed && (!root.needsSecret || pw.text.length > 0)
                                         && !root.deciding
                                text: backend.dwellElapsed ? "Approve" : "Reading…"
                                onClicked: {
                                    root.approving = true
                                    logos.watch(backend.approve(backend.renderedHandle, backend.renderedBundleId,
                                                                root.needsSecret ? pw.text : ""),
                                                function () { root.approving = false },
                                                function () { root.approving = false })
                                    pw.text = ""
                                }
                            }
                        ]
                    }
                }
            }

            WalletsView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                backend: root.ready ? root.backend : null
                error: root.pageWalletError
                onActing: root.pageAction()
                onUnlock: function (seed, openHandle) { root.openUnlock(seed, openHandle) }
                onRule: function (seed) { root.openRule(seed, "rule") }
                onKeys: function (seed) { root.openRule(seed, "keys") }
            }

            PasswordsView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                backend: root.ready ? root.backend : null
                onAddPassword: root.openPw("add", "", "", 0)
                onRenamePassword: function (id, name) { root.openPw("rename", id, name, 0) }
                onChangePassword: function (id, name) { root.openPw("change", id, name, 0) }
                onRemovePassword: function (id, name, wallets) { root.openPw("remove", id, name, wallets) }
            }
        }
    }

    // ── sheets over the view: dialogs, a sheet across the bottom on a phone ─────
    readonly property var sheets: [unlockSheet, ruleSheet, pwSheet]
    UnlockSheet {
        id: unlockSheet
        shown: root.unlockSeed !== ""
        backend: root.ready ? root.backend : null
        seed: root.unlockSeed
        openHandle: root.unlockOpen
        after: root.unlockAsked ? (root.unlockAsk.after || 0) : 0
        onDismissed: root.closeUnlock()
        onSkipped: if (root.unlockAsked) backend.unlockAskSkipped(root.unlockSeed)
    }
    RuleSheet {
        id: ruleSheet
        shown: root.ruleSeed !== ""
        backend: root.ready ? root.backend : null
        seed: root.ruleSeed
        mode: root.ruleMode
        onDismissed: root.ruleSeed = ""
    }
    PasswordSheet {
        id: pwSheet
        shown: root.pwMode !== ""
        backend: root.ready ? root.backend : null
        mode: root.pwMode
        pwId: root.pwId
        pwName: root.pwName
        pwWallets: root.pwWallets
        onDismissed: root.pwMode = ""
        // Cleared both ways: opened fresh, and nothing typed left in hidden fields once closed.
        onVisibleChanged: clearAll()
    }
}
