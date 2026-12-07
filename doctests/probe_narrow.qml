// The Signer at a phone's width, LOADED and DRIVEN with no shell, no host and no signer manager:
// the states the e2e and the UI tests can't reach without devices or other apps (the queue, a
// request several signers hold, a QR wallet's codes, an app's open beside its wallet and one that
// names no wallet), and the sheets over them. Nothing may pass the view's right edge, and every
// sheet is a bottom sheet.
import QtQuick
import QtQuick.Controls

Item {
    id: probe
    // What the app gets of a 390 px window beside Basecamp's sidebar.
    width: 290
    height: 844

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

    // The outermost visible items whose right edge passes the view's, on the page and on every
    // sheet that is open. Not inside a wallet card: that is logos-account-kit's WalletCard, whose
    // action rows don't fit a phone, and its fix belongs in the kit.
    function pastTheEdge() {
        var root = view.item, out = []
        function walk(it, parentRight) {
            if (!it || !it.visible || it.width <= 0 || it.objectName === "walletCard") return
            var right = it.mapToItem(root, 0, 0).x + it.width
            if (right > root.width + 1 && parentRight <= root.width + 1) {
                out.push((it.objectName || String(it).replace(/\(0x.*$/, "")) + " to " + Math.round(right))
                return
            }
            for (var i = 0; i < it.children.length; i++) walk(it.children[i], right)
        }
        walk(root, 0)
        var sheets = root.sheets || []
        sheets.forEach(function (s) { if (s.visible && s.contentItem) walk(s.contentItem.parent, 0) })
        return out.join(", ")
    }

    // ── the fabricated shell ──────────────────────────────────────────────────
    QtObject {
        id: shell
        signal intentRequested(string requestId, string intent, var params, string requesterName)
        signal viewModuleReadyChanged(string moduleName, bool isReady)
        function module(n) { return fake }
        function isViewModuleReady(n) { return true }
        function watch(value, cb) { if (cb) cb(value) }
        function request(intent, params, cb) {}
        function respond(requestId, ok, data, error) {}
    }
    property var logos: shell

    readonly property string longName: "A wallet with a name long enough to wrap on a phone"
    readonly property var holders: [
        { signer: "keystore_module", accountId: "0xabc", kind: "keystore", model: "", transport: "keystore",
          presence: "local", available: true, collects: "password", showsRequest: false, canTake: true },
        { signer: "keycard_shell_module", accountId: "0xabc", kind: "keycard_shell", model: "Keycard Shell",
          transport: "usb", presence: "connected", available: true, collects: "nothing", showsRequest: true,
          canTake: true },
        { signer: "keycard_module", accountId: "0xabc", kind: "keycard", model: "", transport: "reader",
          presence: "absent", available: false, collects: "pin", showsRequest: false, canTake: true }
    ]

    // ── the fabricated backend ────────────────────────────────────────────────
    QtObject {
        id: fake

        property string statusText: "Ready"
        property string lastError: ""
        property string pendingJson: "[]"
        property string renderedHandle: ""
        property string renderedBundleId: "bundle"
        property string renderedRequester: ""
        property string renderedSigner: ""
        property string renderedCollects: ""
        property string renderedSignersJson: "[]"
        property bool renderedSignerExplicit: false
        property bool renderedUnlocked: false
        property bool renderedSigning: false
        property string unattendedJson: "[]"
        property var claimLines: []
        property var renderLines: []
        property var interpretationLines: []
        property bool dwellElapsed: true
        property string qrJson: "{}"
        property string qrFramesJson: "[]"

        property string walletsJson: JSON.stringify({
            wallets: [{ seed: "s_card", name: probe.longName, locked: true, device: true, index: 0, generation: 0,
                        holders: [{ signer: "keycard_module", seed: "uid", kind: "keycard" }],
                        ways: [{ id: "w_dev", factors: [{ kind: "device" }] },
                               { id: "w_pw", factors: [{ kind: "password", id: "p_home", name: "Home" }] }] }],
            passwords: [{ id: "p_home", name: "A password with a rather long name for a phone", wallets: ["s_card"] }]
        })
        property string rosterJson: JSON.stringify([
            { seed: "s_btc", family: "bitcoin", chain: "test", path: "m/84'/1'/0'", label: "Savings",
              holders: [{ signer: "keystore_module", accountId: "g_1" }] }
        ])
        property string walletError: ""
        property string unlockJson: "{}"
        property string opensJson: JSON.stringify([
            { handle: "sma_open", requester: "bitcoin_wallet_core_module", kind: "open", state: "offered", ageMs: 1, seed: "s_card" },
            { handle: "sma_pick", requester: "bitcoin_wallet_core_module", kind: "open", state: "offered", ageMs: 1, seed: "" }
        ])
        property string openJson: "{}"
        property string unlockAskJson: "{}"

        signal settled(string handle, string state)
        signal unlockEnded(string seed, bool ok)
        signal openSettled(string handle, string state)
        signal approvalRequested(string handle)

        function refresh() {}
        function refreshUnattended() {}
        function refreshWallets() {}
        function acknowledge(handle) { return true }
        function chooseSigner(handle, signer) { return true }
        function approve(handle, bundleId, password) { return true }
        function reject(handle) { return true }
        function dismiss() {}
        function qrPress() { return true }
        function qrCancel() { return true }
        function unlockWallet(seed, way, holder, secret, passwords) { return true }
        function retryUnlock(passwords) { return true }
        function cancelUnlock() { return true }
        function lockWallets(seeds) { return true }
        function setRule(seed, ways, holder, secret, passwords) { return true }
        function changeKeys(seed, newIndex, holder, secret, passwords, generation) { return true }
        function setNames(seed, name, privateName) { return true }
        function createPassword(name, password) { return "p_new" }
        function renamePassword(id, name) { return true }
        function changePassword(id, o, n) { return true }
        function removePassword(id) { return true }
        // An open the person reviews: the one naming no wallet asks for a Bitcoin account.
        function showOpen(handle) {
            fake.openJson = JSON.stringify({ handle: handle, bundle_id: "bundle_open", requester: "bitcoin_wallet_core_module",
                kind: "open", seed: handle === "sma_pick" ? "" : "s_card", asked: { family: "bitcoin", network: "test" },
                lines: ["bitcoin_wallet_core_module asks to open a Bitcoin wallet on the test networks, for its sends and its balance"] })
            return true
        }
        function consentOpen(handle, bundleId, group) { return true }
        function rejectOpen(handle) { return true }
        function unlockAskClosed(seed) {}
        function unlockAskSkipped(seed) {}
    }

    function fits(label) { check(label + ": nothing past the edge", probe.pastTheEdge(), "") }

    // The visible ones of that name: a sheet's second StepInputs, for a password typed again, is hidden.
    function shownAll(name) {
        var all = []
        function walk(o) {
            if (!o) return
            if (o.objectName === name && o.visible) all.push(o)
            var kids = o.data !== undefined ? o.data : probe.popupParts(o)
            for (var i = 0; i < kids.length; ++i) walk(kids[i])
        }
        walk(view.item)
        return all
    }
    function shown(name) { var all = probe.shownAll(name); return all.length ? all[0] : null }
    // A tap on the empty rest of a control's line, past its label, reaches none of them: each ends
    // where its label does. "none shown" when there is none to tap.
    function tapsPastTheLabel(name) {
        var all = probe.shownAll(name), hits = []
        all.forEach(function (c) {
            var end = c.parent.width - 2
            if (end > c.x + Math.ceil(c.implicitWidth) + 2 && c.contains(c.mapFromItem(c.parent, end, c.y + c.height / 2)))
                hits.push(c.objectName + " at " + Math.round(end))
        })
        return all.length ? hits.join(", ") : "none shown"
    }
    function tapsMiss(name) { check(name + ": a tap past its label reaches nothing", probe.tapsPastTheLabel(name), "") }
    function signRows() {
        var all = []
        function walk(o) {
            if (!o) return
            if (o.objectName === "signWithRow") all.push(o)
            var kids = o.data !== undefined ? o.data : []
            for (var i = 0; i < kids.length; ++i) walk(kids[i])
        }
        walk(view.item)
        return all
    }
    function at(item) { return item.mapToItem(view.item, 0, 0) }
    // `b` is on `a`'s line, a spacing after what `a` shows: not at the far end of the line, not
    // under it.
    function rightAfter(a, b) {
        var pa = probe.at(a), pb = probe.at(b)
        var gap = pb.x - (pa.x + Math.min(a.width, a.implicitWidth))
        return gap >= 0 && gap <= 12 && Math.abs(pb.y + b.height / 2 - (pa.y + a.height / 2)) < Math.max(a.height, b.height) / 2
    }
    // `b` starts on a line under `a`, where `a` starts.
    function under(a, b) {
        var pa = probe.at(a), pb = probe.at(b)
        return pb.y >= pa.y + a.height && Math.abs(pb.x - pa.x) <= 1
    }
    function say(line) { return function () { console.log(""); console.log(line) } }

    function bits() {
        var b = ""
        for (var i = 0; i < 21 * 21; i++) b += (i * 7 % 3 === 0) ? "1" : "0"
        return b
    }

    // Each step sets a state or checks the one before it. The view lays itself out on the next
    // frame, so a check never runs in the step that set its state.
    readonly property var steps: [
        say("the queue, and what was signed without asking"),
        function () {
            view.item.page = 0
            fake.pendingJson = JSON.stringify([
                { handle: "smh_1", requester: "uniswap_backend_with_a_long_module_name", purpose: "Swap 1.5 WETH for USDC on Uniswap", legs: 1 },
                { handle: "smh_2", requester: "eth_wallet_backend", purpose: "Send 0.1 ETH", legs: 1 }
            ])
            fake.unattendedJson = JSON.stringify([
                { handle: "smh_0", requester: "bitcoin_wallet_core_module", account: "0x9858EfFD232B4033E47d90003D41EC34EcaEda94", ageMs: 1 }
            ])
        },
        function () { probe.fits("the queue") },

        say("a request three signers hold, with its three sections"),
        function () {
            fake.pendingJson = "[]"
            fake.unattendedJson = "[]"
            fake.renderedRequester = "uniswap_backend_with_a_long_module_name"
            fake.claimLines = ["Swap 1.5 WETH for at least 4,000 USDC on Uniswap, the route through the 0.05% pool"]
            fake.renderLines = ["Account: 0x9858EfFD232B4033E47d90003D41EC34EcaEda94",
                                "To: 0x3fC91A3afd70395Cd496C647d5a6CC9D4B2b7FAD",
                                "Data: 0x3593564c000000000000000000000000000000000000000000000000000000000000006000000000"]
            fake.interpretationLines = ["Uniswap Universal Router — execute(bytes,bytes[],uint256) — UNVERIFIED: a 4-byte match"]
            fake.renderedSigner = "keystore_module"
            fake.renderedCollects = "password"
            fake.renderedSignersJson = JSON.stringify(probe.holders)
            fake.renderedHandle = "smh_1"
        },
        function () {
            check("Sign with is shown", probe.find(view.item, "signWith").visible, true)
            probe.fits("the request")
            check("its buttons stack", probe.find(view.item, "signerButtons").stacked, true)
        },

        say("a QR wallet's codes, drawn where the request was approved"),
        function () {
            fake.renderedSigner = "qr_signer_module"
            fake.renderedCollects = "nothing"
            fake.renderedSigning = true
            fake.qrFramesJson = JSON.stringify([{ size: 21, bits: probe.bits() }])
            fake.qrJson = JSON.stringify({ active: true, step: "show", in_window: false, seeing: false,
                                           hint: "Scan these codes with the QR wallet, then press Next", label: "Next",
                                           interval_ms: 200 })
        },
        function () {
            check("the codes are drawn", probe.find(view.item, "qrCode").visible, true)
            check("...no wider than the view", probe.find(view.item, "qrCode").width <= view.item.width, true)
            probe.fits("the QR codes")
        },

        say("an app's open beside its wallet, and one that names no wallet"),
        function () {
            fake.qrJson = "{}"
            fake.qrFramesJson = "[]"
            fake.renderedSigning = false
            fake.renderedHandle = ""
            view.item.page = 1
            fake.showOpen("sma_pick")
        },
        function () {
            check("the open naming no wallet is listed", probe.find(view.item, "pickOpen").visible, true)
            probe.fits("the Wallets tab with its opens")
        },

        say("the Unlock sheet with an app's open beside it"),
        function () {
            fake.openJson = "{}"
            view.item.openUnlock("s_card", "sma_open")
        },
        function () {
            var sheet = probe.find(view.item, "unlockSheet")
            check("it is up", sheet.visible, true)
            check("...a bottom sheet", sheet.sheet, true)
            check("...with the open", probe.find(view.item, "unlockOpen").visible, true)
            probe.fits("the Unlock sheet")
            view.item.closeUnlock(false)
        },
        // A sheet slides away on a phone.
        function () {},
        function () { check("...and it goes", probe.find(view.item, "unlockSheet").visible, false) },

        say("the Passwords tab, and a password's sheet"),
        function () { view.item.page = 2 },
        function () {
            probe.fits("the Passwords tab")
            view.item.openPw("change", "p_home", "A password with a rather long name for a phone", 0)
        },
        function () {
            var sheet = probe.find(view.item, "passwordSheet")
            check("the password sheet is a bottom sheet", sheet.visible && sheet.sheet, true)
            probe.fits("the password sheet")
            view.item.pwMode = ""
        },

        say("what a signer takes goes under it on a phone, and follows it on its line on a desktop, as before"),
        function () { view.item.openUnlock("s_card", "") },
        function () {
            check("the card's way: what it asks, under the card", probe.under(probe.shown("stepHolderLabel"), probe.shown("stepHolderHow")), true)
            view.item.closeUnlock(false)
            view.item.page = 0
            fake.renderedSigner = "keystore_module"
            fake.renderedCollects = "password"
            fake.renderedSignersJson = JSON.stringify(probe.holders)
            fake.renderedHandle = "smh_1"
        },
        function () {
            var shell = probe.signRows()[1]
            check("the Shell's way of signing, under it", probe.under(probe.find(shell, "signWithChoice"), probe.find(shell, "signWithHow")), true)
            probe.width = 1180
        },
        function () {
            for (var r = 0; r < 2; ++r) {
                var row = probe.signRows()[r]
                check("desktop, signer " + r + ": its state right after it", probe.rightAfter(probe.find(row, "signWithChoice"), probe.find(row, "signWithState")), true)
                check("...and how it signs right after that", probe.rightAfter(probe.find(row, "signWithState"), probe.find(row, "signWithHow")), true)
            }
            fake.renderedHandle = ""
            view.item.openUnlock("s_card", "")
        },
        function () {
            check("desktop: what the card asks, right after it", probe.rightAfter(probe.shown("stepHolderLabel"), probe.shown("stepHolderHow")), true)
            view.item.closeUnlock(false)
        },

        say("while a device works, a sheet keeps its buttons, so it doesn't jump"),
        function () {
            probe.width = 290
            view.item.openUnlock("s_card", "")
        },
        function () {
            probe.footer = probe.find(view.item, "unlockSheet").footerItem.height
            fake.unlockJson = JSON.stringify({ handle: "smu_1", seed: "s_card", holder: "keycard_module", state: "device" })
        },
        function () {
            var sheet = probe.find(view.item, "unlockSheet")
            check("the Unlock sheet is working", sheet.working, true)
            check("...its buttons as high as before", sheet.footerItem.height + " of " + probe.footer,
                  probe.footer + " of " + probe.footer)
            check("...and some", probe.footer > 0, true)
            fake.unlockJson = "{}"
            view.item.closeUnlock(false)
            view.item.openRule("s_card", "rule")
        },
        function () {
            probe.footer = probe.find(view.item, "ruleSheet").footerItem.height
            fake.unlockJson = JSON.stringify({ handle: "smu_2", seed: "s_card", holder: "keycard_module", state: "device" })
        },
        function () {
            var sheet = probe.find(view.item, "ruleSheet")
            check("the rule sheet is working", sheet.working, true)
            check("...its buttons as high as before", sheet.footerItem.height + " of " + probe.footer,
                  probe.footer + " of " + probe.footer)
            check("...and some", probe.footer > 0, true)
            fake.unlockJson = "{}"
            view.item.ruleSeed = ""
        },

        say("a press beside a sheet, or a drag on a phone, doesn't close it: what was typed stays"),
        function () {
            probe.width = 290
            view.item.openUnlock("s_card", "")
            view.item.openPw("add", "", "", 0)
        },
        function () {
            ["unlockSheet", "passwordSheet"].forEach(function (name) {
                var sheet = probe.find(view.item, name)
                check(name + ": up, a bottom sheet", sheet.visible && sheet.sheet, true)
                check(name + ": no close on a press beside it", (sheet.closePolicy & Popup.CloseOnPressOutside) === 0, true)
                check(name + ": no drag to close it", sheet.dragToClose, false)
            })
            view.item.pwMode = ""
            view.item.closeUnlock(false)
            view.item.openRule("s_card", "rule")
        },
        function () {
            var sheet = probe.find(view.item, "ruleSheet")
            check("ruleSheet: up, a bottom sheet", sheet.visible && sheet.sheet, true)
            check("ruleSheet: no close on a press beside it", (sheet.closePolicy & Popup.CloseOnPressOutside) === 0, true)
            check("ruleSheet: no drag to close it", sheet.dragToClose, false)
            view.item.ruleSeed = ""
            probe.width = 1180
        },

        say("a choice ends where its label does, so the rest of its line is no tap on it"),
        function () { view.item.openRule("s_card", "rule") },
        function () {
            probe.tapsMiss("ruleChoice")
            // A rule that takes a password, so the passwords are offered.
            var sheet = probe.find(view.item, "ruleSheet")
            for (var i = 0; i < sheet.choices.length; ++i)
                if (sheet.choices[i].key !== "device" && sheet.choices[i].key !== "always") { sheet.choice = i; break }
        },
        function () {
            probe.tapsMiss("rulePassword")
            probe.tapsMiss("ruleNewPassword")
            view.item.ruleSeed = ""
            // A QR wallet, offered a new unlock key, and an unlocked one whose Bitcoin account an app can open.
            fake.walletsJson = JSON.stringify({ wallets: [
                { seed: "s_qr", name: "Keystone", locked: false, device: true, index: 0, generation: 0,
                  holders: [{ signer: "qr_signer_module", seed: "fp", kind: "qr" }],
                  ways: [{ id: "w_dev", factors: [{ kind: "device" }] }] },
                { seed: "s_btc", name: "Savings", locked: false, device: false, index: 0, generation: 0,
                  holders: [{ signer: "keystore_module", seed: "g_1", kind: "keystore" }],
                  ways: [{ id: "w_ks", factors: [{ kind: "keystore" }] }] }], passwords: [] })
        },
        function () { view.item.openRule("s_qr", "keys") },
        function () {
            probe.tapsMiss("keysNextIndex")
            view.item.ruleSeed = ""
            view.item.page = 1
            fake.showOpen("sma_pick")
        },
        function () {
            probe.tapsMiss("pickOpenAccount")
            fake.openJson = "{}"
            probe.width = 290
        }
    ]
    property int step: 0
    // A sheet's buttons' height before its working phase.
    property real footer: 0
    Timer {
        id: stepper
        interval: 150
        repeat: true
        onTriggered: {
            if (probe.step < probe.steps.length) {
                // A step that throws (an item it needs is missing) is a failure, not a skipped step.
                try {
                    probe.steps[probe.step++]()
                } catch (e) {
                    check("step " + probe.step + " ran", String(e), "no error")
                }
                return
            }
            stop()
            console.log("")
            console.log(probe.failures ? "RESULT: FAILURES" : "RESULT: ALL PASS")
            Qt.exit(probe.failures ? 1 : 0)
        }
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
            stepper.start()
        }
    }

    // Once the window is up: the sheets are dialogs, which open only in a window.
    Timer {
        running: true
        interval: 0
        onTriggered: view.source = Qt.resolvedUrl("../qml/SignerView.qml")
    }
}
