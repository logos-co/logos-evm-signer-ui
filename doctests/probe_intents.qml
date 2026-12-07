// The view answers no intent itself, LOADED and DRIVEN, with no shell, no host and no signer
// manager. intents_module delivers this app's intents to its backend (tests/intents-module.mjs
// drives that path); Basecamp's QML intent path still reaches every app's view, so `logos` is
// fabricated here as a QtObject with a REAL `intentRequested` signal — a plain JS object has no
// signals, and a stray `Connections { target: logos }` handler would bind to nothing and quietly
// measure nothing.
//
// What is asserted: a QML-path request is neither answered nor acted on, and what the backend
// puts on screen for a delivered request is what the view shows.
import QtQuick

Item {
    id: probe
    width: 900
    height: 700

    readonly property string handleA: "apr_aaa111"
    readonly property string handleB: "apr_bbb222"
    readonly property string bundleA: "bundle_aaa"

    property int failures: 0

    function check(label, got, want) {
        var ok = String(got) === String(want)
        if (!ok)
            probe.failures++
        console.log((ok ? "  PASS  " : "  FAIL  ") + label + "   got=" + got
                    + (ok ? "" : "  want=" + want))
    }

    // A popup (a sheet, a menu) keeps its items under its content item, header and footer.
    function popupParts(o) {
        return o.contentItem !== undefined ? [o.header, o.contentItem, o.footer].filter(function (x) { return !!x }) : []
    }
    function find(o, name) {
        if (!o)
            return null
        if (o.objectName === name)
            return o
        var kids = o.data !== undefined ? o.data : probe.popupParts(o)
        for (var i = 0; i < kids.length; ++i) {
            var hit = find(kids[i], name)
            if (hit)
                return hit
        }
        return null
    }

    // ── the fabricated shell ──────────────────────────────────────────────────
    //
    // A QtObject so `intentRequested` is a real signal a handler in the view would bind to,
    // and so a `respond` would be recorded rather than routed.
    property var responses: []

    QtObject {
        id: shell

        signal intentRequested(string requestId, string intent, var params, string requesterName)
        signal viewModuleReadyChanged(string moduleName, bool isReady)

        function module(n) { return fake }
        function isViewModuleReady(n) { return true }

        // The real bridge hands a pending call to a callback. Nothing here is asynchronous,
        // so the value is delivered straight through — what is under test is what the view
        // DOES with the answer, not how it waits for one. `hold` keeps the next answer back, as
        // a backend that went away mid-call would: it never comes.
        property bool hold: false
        function watch(value, cb) {
            if (shell.hold) { shell.hold = false; return }
            if (cb) cb(value)
        }

        function respond(requestId, ok, data, error) {
            var r = probe.responses
            r.push({ requestId: requestId, ok: ok, error: error })
            probe.responses = r
        }
    }

    property var logos: shell

    // ── the fabricated manager-facing backend ────────────────────────────────
    //
    // `acknowledge` is the one with a decision in it: false for a handle the manager does
    // not hold, which is what the view has to be able to tell from a serviceable one.
    QtObject {
        id: fake

        property string statusText: "Ready"
        property string lastError: ""
        property string pendingJson: "[]"
        property string renderedHandle: ""
        property string renderedBundleId: ""
        property string renderedRequester: ""
        property string renderedSigner: ""
        property string renderedCollects: ""
        property string renderedSignersJson: "[]"
        property bool renderedSignerExplicit: false
        property bool renderedUnlocked: false
        property string unattendedJson: "[]"
        property var claimLines: []
        property var renderLines: []
        property var interpretationLines: []
        property bool dwellElapsed: true
        property bool approveUnknown: false

        // Handles the manager holds. Anything else is unknown to it.
        property var known: [probe.handleA, probe.handleB]
        property var acknowledged: []

        property string unlockAskJson: "{}"

        signal settled(string handle, string state)
        signal approvalRequested(string handle)

        function refresh() {}

        function acknowledge(handle) {
            var a = fake.acknowledged
            a.push(handle)
            fake.acknowledged = a
            if (fake.known.indexOf(handle) < 0) {
                fake.lastError = "could not open that request"
                fake.renderedHandle = ""
                return false
            }
            fake.lastError = ""
            fake.renderedHandle = handle
            fake.renderedBundleId = probe.bundleA
            fake.renderedRequester = "eth_wallet_backend"
            fake.claimLines = ["Purpose (claimed by the requester): Send 0.1 ETH to Alice"]
            fake.renderLines = ["Account: 0xf39F…2266", "Commitment: abcd", "Send 0.1 ETH"]
            return true
        }

        function chooseSigner(handle, signer) { return false }

        function approve(handle, bundleId, password) { return true }
        function reject(handle) { return true }
        function dismiss() { fake.renderedHandle = "" }
    }

    function requestOnTheQmlPath(requestId, intent, params) {
        shell.intentRequested(requestId, intent, params, "eth_wallet_ui")
    }

    function assertTheQmlPathIsNotAnswered() {
        console.log("")
        console.log("an app asks on Basecamp's QML path. The view answers nothing and opens nothing:")
        console.log("intents reach this app through its backend only")
        probe.requestOnTheQmlPath("req-1", "evm.signing.approve", { handle: probe.handleB })
        check("nothing was opened", fake.acknowledged.length, 0)
        check("...nothing is on screen", fake.renderedHandle, "")
        probe.requestOnTheQmlPath("req-2", "wallets.unlock", {})
        check("no Unlock sheet", view.item.unlockSeed, "")
        check("...the tab stays", view.item.page, 0)
        check("nothing was answered", probe.responses.length, 0)
    }

    function assertADeliveredRequestBringsTheRequestsTabUp() {
        console.log("")
        console.log("intents_module delivered an approval and the backend put it on screen: the")
        console.log("Requests tab comes up for it")
        view.item.page = 1
        fake.acknowledge(probe.handleA)
        fake.approvalRequested(probe.handleA)
        check("the Requests tab", view.item.page, 0)
        check("...with that request", fake.renderedHandle, probe.handleA)
        check("nothing was answered on the QML path", probe.responses.length, 0)
    }

    function assertBackOnlyDismisses() {
        console.log("")
        console.log("Back closes the request without deciding: the backend dismisses it, and the")
        console.log("view answers nobody")
        var backBtn = find(view.item, "signerBackButton")
        if (!backBtn) {
            probe.failures++
            console.log("  FAIL  signerBackButton is not in the tree")
            return
        }
        backBtn.clicked()
        check("dismissed", fake.renderedHandle, "")
        check("nothing was answered", probe.responses.length, 0)
    }

    function assertApproveWithoutAnAnswerDoesNotHoldTheButtons() {
        console.log("")
        console.log("Approve's call never answers (the backend went away): Reject and Back come back once")
        console.log("another request is on screen, the backend is ready again, or the call's budget has passed")
        var approveBtn = find(view.item, "signerApproveButton")
        var rejectBtn = find(view.item, "signerRejectButton")
        var pw = find(view.item, "vaultPasswordField")
        var deadline = find(view.item, "approvingDeadline")
        check("a deadline for Approve's call", deadline !== null, true)
        if (!approveBtn || !rejectBtn || !pw)
            return
        var clickApprove = function () {
            pw.text = "pw"
            shell.hold = true
            approveBtn.clicked()
        }
        fake.acknowledge(probe.handleA)
        clickApprove()
        check("Approve's call runs: Reject is off", rejectBtn.enabled, false)
        fake.acknowledge(probe.handleB)
        check("another request on screen: Reject is back", rejectBtn.enabled, true)

        clickApprove()
        check("again: Reject is off", rejectBtn.enabled, false)
        view.item.ready = false
        view.item.ready = true
        check("the backend ready again: Reject is back", rejectBtn.enabled, true)

        clickApprove()
        check("again: Reject is off", rejectBtn.enabled, false)
        check("...and the deadline runs", deadline !== null && deadline.running, true)
        if (deadline)
            deadline.triggered()
        check("past the call's budget: Reject is back", rejectBtn.enabled, true)
        check("...and Back", find(view.item, "signerBackButton").enabled, true)
        fake.dismiss()
    }

    function assertAnApproveWithNoAnswerSaysItIsNotKnown() {
        console.log("")
        console.log("Approve's call got no answer: the view says it isn't known whether it was approved,")
        console.log("never to check the password")
        var line = find(view.item, "requestError")
        fake.acknowledge(probe.handleA)
        fake.lastError = ""
        fake.approveUnknown = true
        check("said under the request", line !== null && line.visible, true)
        check("...in the view's words", line ? line.text : "",
              "No answer came about this approval, so it isn't known whether it went through. If it did, the request leaves this screen; if it stays, you can approve it again.")
        fake.approveUnknown = false
        check("gone once it is known", line !== null && line.visible, false)
        fake.dismiss()
    }

    Loader {
        id: view
        anchors.fill: parent
        onStatusChanged: {
            if (status === Loader.Error) {
                console.log("  FAIL  the view did not load")
                Qt.exit(1)
            }
            if (status !== Loader.Ready)
                return
            item.ready = true

            probe.assertTheQmlPathIsNotAnswered()
            probe.assertADeliveredRequestBringsTheRequestsTabUp()
            probe.assertBackOnlyDismisses()
            probe.assertApproveWithoutAnAnswerDoesNotHoldTheButtons()
            probe.assertAnApproveWithNoAnswerSaysItIsNotKnown()

            console.log("")
            console.log(probe.failures ? "RESULT: FAILURES" : "RESULT: ALL PASS")
            Qt.exit(probe.failures ? 1 : 0)
        }
    }

    Component.onCompleted: view.source = Qt.resolvedUrl("../qml/SignerView.qml")
}
