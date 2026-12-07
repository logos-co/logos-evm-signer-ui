// The Wallets view and the Unlock sheet, LOADED and DRIVEN, with no shell, no host and no
// signer manager: what each wallet says, what unlocking asks for by its rule and holder, a
// password typed again after the device answered, an app's open shown beside its wallet, a rule
// change with a new password, and the `wallets.unlock` intent ending once the wallet unlocks.
// The Signer is read-only about the wallets themselves: renaming and removing happen in the app
// that holds each one, and the card says which.
import QtQuick
import QtQuick.Controls

Item {
    id: probe
    width: 1000
    height: 900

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
    function findAll(o, name, out) {
        out = out || []
        if (!o)
            return out
        if (o.objectName === name)
            out.push(o)
        var kids = o.data !== undefined ? o.data : probe.popupParts(o)
        for (var i = 0; i < kids.length; ++i)
            findAll(kids[i], name, out)
        return out
    }
    function visibleAll(name) {
        return probe.findAll(view.item, name).filter(function (o) { return o.visible })
    }

    // ── the fabricated shell ──────────────────────────────────────────────────
    property var responses: []
    QtObject {
        id: shell
        signal intentRequested(string requestId, string intent, var params, string requesterName)
        signal viewModuleReadyChanged(string moduleName, bool isReady)
        function module(n) { return fake }
        function isViewModuleReady(n) { return true }
        // `lose` makes the next call fail as a lost QtRO call would: the error callback, not the answer.
        property bool lose: false
        // `hold` keeps the next call's answer back, as a backend that restarted mid-call would:
        // `held` answers it late.
        property bool hold: false
        property var held: null
        function watch(value, cb, err) {
            if (shell.lose) { shell.lose = false; if (err) err("call failed"); return }
            if (shell.hold) { shell.hold = false; shell.held = function () { if (cb) cb(value) }; return }
            if (cb) cb(value)
        }
        function request(intent, params, cb) {}
        function respond(requestId, ok, data, error) {
            var r = probe.responses
            r.push({ requestId: requestId, ok: ok, error: error })
            probe.responses = r
        }
    }
    property var logos: shell

    // A card held in a reader and a Shell, "device only"; a QR wallet behind the device and the
    // password "Home"; and the password itself.
    readonly property var settings: ({
        wallets: [
            { seed: "s_card", name: "Card", locked: true, device: true, index: 0, generation: 0,
              holders: [{ signer: "keycard_module", seed: "uid", kind: "keycard" },
                        { signer: "keycard_shell_module", seed: "mkid", kind: "keycard_shell" }],
              ways: [{ id: "w_dev", factors: [{ kind: "device" }] }] },
            { seed: "s_qr", name: "Keystone", locked: true, device: true, index: 0, generation: 2,
              holders: [{ signer: "qr_signer_module", seed: "fp", kind: "qr" }],
              ways: [{ id: "w_both", factors: [{ kind: "device" }, { kind: "password", id: "p_home", name: "Home" }] }] }
        ],
        passwords: [{ id: "p_home", name: "Home", wallets: ["s_qr"] }]
    })

    // ── the fabricated backend ────────────────────────────────────────────────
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
        property string qrJson: "{}"
        property string qrFramesJson: "[]"

        property string walletsJson: JSON.stringify(probe.settings)
        property string rosterJson: "[]"
        property string walletError: ""
        property string unlockJson: "{}"
        property string opensJson: "[]"
        property string openJson: "{}"
        property string unlockAskJson: "{}"

        property var calls: []
        function record(name, args) {
            var c = fake.calls
            c.push({ name: name, args: args })
            fake.calls = c
        }
        function last(name) {
            for (var i = fake.calls.length - 1; i >= 0; i--)
                if (fake.calls[i].name === name) return fake.calls[i].args
            return null
        }

        signal settled(string handle, string state)
        signal unlockEnded(string seed, bool ok)
        signal openSettled(string handle, string state)

        function refresh() {}
        function refreshUnattended() {}
        function refreshWallets() {}
        function acknowledge(handle) { return false }
        function dismiss() {}
        // A password typed as "wrongpw" is refused, as the manager words it, code and all.
        function unlockWallet(seed, way, holder, secret, passwords) {
            fake.record("unlockWallet", [seed, way, holder, secret, passwords])
            var wrong = passwords.indexOf("wrongpw") >= 0
            fake.walletError = wrong ? "WrongSecret: the password for this account is not correct" : ""
            return !wrong
        }
        function retryUnlock(passwords) { fake.record("retryUnlock", [passwords]); return true }
        function cancelUnlock() { fake.record("cancelUnlock", []); fake.unlockJson = "{}"; return true }
        property bool failLock: false
        function lockWallets(seeds) {
            fake.record("lockWallets", [seeds])
            fake.walletError = fake.failLock ? "Could not lock." : ""
            return !fake.failLock
        }
        function setRule(seed, ways, holder, secret, passwords) {
            fake.record("setRule", [seed, ways, holder, secret, passwords])
            return true
        }
        function changeKeys(seed, newIndex, holder, secret, passwords, generation) {
            fake.record("changeKeys", [seed, newIndex, holder, secret, passwords, generation])
            return true
        }
        function setNames(seed, name, privateName) { fake.record("setNames", [seed, name, privateName]); return true }
        function createPassword(name, password) {
            fake.record("createPassword", [name, password])
            fake.walletError = name === "Taken" ? "A password named “Taken” already exists." : ""
            return name === "Taken" ? "" : "p_new"
        }
        // A password named "Taken", or a wrong current password, fails as the manager would.
        function renamePassword(id, name) {
            fake.record("renamePassword", [id, name])
            fake.walletError = name === "Taken" ? "A password named “Taken” already exists." : ""
            return name !== "Taken"
        }
        function changePassword(id, o, n) {
            fake.record("changePassword", [id, o, n])
            fake.walletError = o === "wrong" ? "The current password is not correct." : ""
            return o !== "wrong"
        }
        function removePassword(id) { fake.record("removePassword", [id]); return true }
        function showOpen(handle) {
            fake.record("showOpen", [handle])
            fake.openJson = JSON.stringify({ handle: handle, bundle_id: "bundle_open", requester: "bitcoin_wallet_core_module",
                                             kind: "open", seed: "s_card",
                                             lines: ["bitcoin_wallet_core_module asks to open a Bitcoin wallet"] })
            return true
        }
        function consentOpen(handle, bundleId, group) { fake.record("consentOpen", [handle, bundleId, group]); return true }
        function rejectOpen(handle) { fake.record("rejectOpen", [handle]); return true }
        function qrPress() { return true }
        function qrCancel() { return true }
        // The real backend ends the ask on a close, and moves to the next wallet on a skip.
        function unlockAskClosed(seed) { fake.record("unlockAskClosed", [seed]); fake.unlockAskJson = "{}" }
        function unlockAskSkipped(seed) { fake.record("unlockAskSkipped", [seed]) }
    }

    function sheet() { return probe.find(view.item, "unlockSheet") }
    function unlockFor(seed) {
        view.item.openUnlock(seed, "")
    }
    function setUnlocked(seed, locked) {
        var s = JSON.parse(fake.walletsJson)
        s.wallets.forEach(function (w) { if (w.seed === seed) w.locked = locked })
        fake.walletsJson = JSON.stringify(s)
    }
    function type(objectName, text) {
        var fields = probe.visibleAll(objectName)
        if (fields.length === 0) { check("a visible " + objectName, "none", "one"); return }
        fields[0].text = text
    }
    function click(objectName) {
        var b = probe.visibleAll(objectName)
        if (b.length === 0) { check("a visible " + objectName, "none", "one"); return }
        b[0].clicked()
    }

    function assertEachWalletSaysHowItUnlocks() {
        console.log("")
        console.log("the Wallets tab lists every wallet with its holders and its rule, locked or not")
        view.item.page = 1
        var names = probe.findAll(view.item, "walletTitle").map(function (t) { return t.text })
        check("both wallets are listed", JSON.stringify(names), JSON.stringify(["Card", "Keystone"]))
        var rules = probe.findAll(view.item, "walletLine_0").map(function (t) { return t.text })
        check("its holders, and device only", rules[0], "Held by Keycard, Keycard Shell · Unlocks with the device.")
        check("device and a password", rules[1], "Held by QR wallet · Unlocks with the device and the password “Home”.")
        check("locked: no Wallet ID, no accounts", probe.visibleAll("walletWalletId").length + probe.visibleAll("walletAccount_0").length, 0)
        check("...and Unlock… on each", probe.visibleAll("walletAction_unlock").length, 2)
        check("nothing to lock yet", probe.find(view.item, "lockAllButton").enabled, false)
        var owners = probe.findAll(view.item, "walletLine_1").map(function (t) { return t.text })
        check("each says where it is renamed or removed", JSON.stringify(owners),
              JSON.stringify(["Rename or remove it in the Keycard app.", "Rename or remove it in QR Wallets."]))
        check("...and offers no rename or remove here",
              ["Edit", "Forget", "Action_rename", "Action_names", "Action_forget"].map(function (a) {
                  return probe.visibleAll("wallet" + a).length }).join(), "0,0,0,0,0")
    }

    function assertAnUnlockedWalletShowsItsIdAndAccounts() {
        console.log("")
        console.log("unlocked, a wallet shows its Wallet ID and one row per account: path, and address or")
        console.log("first receiving address, as the Keycard and Keys apps show them")
        fake.rosterJson = JSON.stringify([
            { key: "btc_1", seed: "s_card", family: "bitcoin", chain: "test", address: null, path: "m/84'/1'/0'", label: "",
              firstAddress: "tb1q6rz28mcfaxtmd6v789l9rrlrusdprr9pqcpvkl", wallet: { fingerprint: "73c5da0a", name: "Card" }, holders: [] },
            { key: "0x9858effd232b4033e47d90003d41ec34ecaeda94", seed: "s_card", family: "evm", chain: null,
              address: "0x9858EfFD232B4033E47d90003D41EC34EcaEda94", path: "m/44'/60'/0'/0/0", label: "Savings",
              wallet: { fingerprint: "73c5da0a", name: "Card" }, holders: [] },
            { key: "0xother", seed: "s_qr", family: "evm", address: "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266", path: "m/44'/60'/0'/0/0",
              wallet: { fingerprint: "deadbeef" }, holders: [] }
        ])
        probe.setUnlocked("s_card", false)
        check("its Wallet ID, the master fingerprint", probe.visibleAll("walletWalletId").map(function (o) { return o.text }).join(), "73c5da0a")
        check("Ethereum first", probe.visibleAll("walletAccount_0_Name")[0].text + " " + probe.visibleAll("walletAccount_0_Path")[0].text,
              "Savings m/44'/60'/0'/0/0")
        check("...its address", probe.visibleAll("walletAccount_0_Address")[0].text, "0x9858…da94")
        // The account number isn't a separate label: the name carries it, and the path below.
        check("then Bitcoin, unnamed, named with its number", probe.visibleAll("walletAccount_1_Name")[0].text, "Bitcoin 0")
        check("...its script type and network as tags",
              [0, 1].map(function (i) { return probe.visibleAll("walletAccount_1_Badge_" + i)[0].text }).join(" · "),
              "Native SegWit · Test networks")
        check("...its first receiving address", probe.visibleAll("walletAccount_1_AddressLabel")[0].text + " " + probe.visibleAll("walletAccount_1_Address")[0].text,
              "First address tb1q6r…pvkl")
        check("the locked wallet's accounts stay hidden", probe.visibleAll("walletAccount_2").length, 0)
        check("Lock, Rule… and New keys… once unlocked",
              ["lock", "rule", "keys"].map(function (a) { return probe.visibleAll("walletAction_" + a).length }).join(), "1,1,1")
        check("...and still no rename, edit or remove on the card or its rows",
              ["walletEdit", "walletForget", "walletAction_rename", "walletAccount_0_Edit", "walletAccount_0_Remove",
               "walletAccount_1_Edit", "walletAccount_1_Remove"].map(function (a) { return probe.visibleAll(a).length }).join(),
              "0,0,0,0,0,0,0")
        check("the unlocked wallet's Lock all is armed", probe.find(view.item, "lockAllButton").enabled, true)
        probe.click("walletAction_lock")
        check("Lock locks this one", JSON.stringify(fake.last("lockWallets")), JSON.stringify([JSON.stringify(["s_card"])]))
        probe.setUnlocked("s_card", true)
        fake.rosterJson = "[]"
    }

    function assertACardAsksForItsPinAndTheShellForAPress() {
        console.log("")
        console.log("unlocking the card's wallet asks which holder, and the card's PIN; the Shell asks nothing here")
        probe.unlockFor("s_card")
        check("the sheet is up", probe.sheet().visible, true)
        check("the device alone isn't named twice: the holder row says it", probe.visibleAll("unlockWayLine").length, 0)
        check("the unlock button waits for the PIN", probe.find(view.item, "unlockButton").enabled, false)
        probe.type("stepSecretField", "123456")
        check("...and arms once typed", probe.find(view.item, "unlockButton").enabled, true)
        probe.click("unlockButton")
        var args = fake.last("unlockWallet")
        check("the card is asked with its PIN", JSON.stringify(args),
              JSON.stringify(["s_card", "w_dev", "keycard_module", "123456", "{}"]))
        check("the PIN is cleared from the field", probe.find(view.item, "stepSecretField").text, "")

        var holders = probe.visibleAll("stepHolder")
        check("two holders to pick from", holders.length, 2)
        holders[1].clicked()
        check("no secret for the Shell", probe.visibleAll("stepSecretField").length, 0)
        probe.click("unlockButton")
        check("the Shell is asked, with nothing typed", JSON.stringify(fake.last("unlockWallet")),
              JSON.stringify(["s_card", "w_dev", "keycard_shell_module", "", "{}"]))
        fake.unlockJson = JSON.stringify({ handle: "smu_1", seed: "s_card", holder: "keycard_shell_module",
                                           state: "device", step: "confirm_on_device" })
        check("it says to confirm on the Shell", probe.find(view.item, "unlockWorking").text,
              "Confirm on the Shell: it asks to unlock this wallet.")
        probe.click("unlockClose")
        check("closing while it works cancels the step", fake.last("cancelUnlock") !== null, true)
        check("...and the sheet goes", probe.sheet().visible, false)
    }

    function assertAMistypedPasswordIsTypedAgainWithoutTheDevice() {
        console.log("")
        console.log("the QR wallet's way takes its device and the password Home; a wrong password, once")
        console.log("the device answered, is typed again without another round trip")
        probe.unlockFor("s_qr")
        check("a way with the device and a password names the password",
              probe.visibleAll("unlockWayLine").map(function (o) { return o.text }).join(),
              "Unlocks with the device and the password “Home”.")
        probe.type("stepPasswordField", "hunter2")
        check("...still named once its field is typed into", probe.visibleAll("unlockWayLine").length, 1)
        probe.click("unlockButton")
        check("the QR wallet is asked, with the password by its id", JSON.stringify(fake.last("unlockWallet")),
              JSON.stringify(["s_qr", "w_both", "qr_signer_module", "", JSON.stringify({ p_home: "hunter2" })]))
        fake.unlockJson = JSON.stringify({ handle: "smu_2", seed: "s_qr", holder: "qr_signer_module",
                                           state: "needs_password", error: "the password \"Home\" is not correct" })
        check("it says the device answered", probe.find(view.item, "unlockRetype").visible, true)
        check("...in a sentence that starts with a capital", probe.find(view.item, "unlockRetype").text,
              "The password \"Home\" is not correct. The device has answered: type the password again.")
        probe.type("stepPasswordField", "hunter22")
        probe.click("unlockRetry")
        check("only the password goes again", JSON.stringify(fake.last("retryUnlock")),
              JSON.stringify([JSON.stringify({ p_home: "hunter22" })]))
        fake.unlockJson = "{}"
        view.item.closeUnlock(false)
    }

    function assertAnOpenWaitsBesideItsWalletForConsent() {
        console.log("")
        console.log("an app's open is listed under its wallet; reviewing it shows it in the sheet, and")
        console.log("consent is armed only once the wallet is unlocked")
        fake.opensJson = JSON.stringify([{ handle: "sma_1", requester: "bitcoin_wallet_core_module", kind: "open",
                                           state: "offered", ageMs: 10, seed: "s_card" }])
        check("listed under the card's wallet", probe.visibleAll("walletStrip_0").length, 1)
        check("...as who asks", probe.visibleAll("walletStrip_0_Text")[0].text, "bitcoin_wallet_core_module asks to open this wallet")
        probe.click("walletStrip_0_Action_review")
        check("shown in the sheet", JSON.stringify(fake.last("showOpen")), JSON.stringify(["sma_1"]))
        check("the request's own lines", probe.findAll(view.item, "unlockOpenLine")[0].text,
              "bitcoin_wallet_core_module asks to open a Bitcoin wallet")
        check("no consent while locked", probe.find(view.item, "unlockOpenConsent").enabled, false)
        check("no Close beside Refuse and Open", probe.visibleAll("unlockClose").length, 0)
        fake.unlockJson = JSON.stringify({ handle: "smu_3", seed: "s_card", holder: "keycard_module", state: "device" })
        check("...but a device step can be cancelled", probe.visibleAll("unlockClose").length, 1)
        fake.unlockJson = "{}"
        probe.setUnlocked("s_card", false)
        check("consent once unlocked", probe.find(view.item, "unlockOpenConsent").enabled, true)
        check("...still with no Close", probe.visibleAll("unlockClose").length, 0)
        probe.click("unlockOpenConsent")
        check("consent for that request", JSON.stringify(fake.last("consentOpen")),
              JSON.stringify(["sma_1", "bundle_open", ""]))
        fake.openSettled("sma_1", "approved")
        check("the sheet closes once it's open", probe.sheet().visible, false)
        fake.opensJson = "[]"
        fake.openJson = "{}"
    }

    function assertARuleWithANewPasswordCreatesItFirst() {
        console.log("")
        console.log("the card's rule moves to the device and a new password: the password is made first,")
        console.log("then the rule, which takes the device again for its new way")
        view.item.openRule("s_card", "rule")
        var choices = probe.visibleAll("ruleChoice")
        check("four rules on offer for a device", choices.length, 4)
        choices[1].clicked()
        probe.click("ruleNewPassword")
        probe.type("ruleNewPasswordName", "Work")
        probe.type("ruleNewPasswordField", "longenough")
        probe.type("ruleNewPasswordAgain", "longenough")
        probe.type("stepSecretField", "123456")
        probe.click("ruleApply")
        check("the password is made", JSON.stringify(fake.last("createPassword")), JSON.stringify(["Work", "longenough"]))
        var args = fake.last("setRule")
        check("then the rule, device and that password", args ? args[1] : "", JSON.stringify([["device", "password:p_new"]]))
        check("...through the card, with its PIN", args ? args[2] + " " + args[3] : "", "keycard_module 123456")
        check("...and the new password's typed value", args ? args[4] : "", JSON.stringify({ p_new: "longenough" }))
        fake.unlockEnded("s_card", true)
        check("the rule sheet closes once done", probe.find(view.item, "ruleSheet").visible, false)
    }

    function assertAWalletCanBeLeftAlwaysUnlocked() {
        console.log("")
        console.log("the card's rule moves to always unlocked: no device, no password, and no Lock")
        view.item.openRule("s_card", "rule")
        var choices = probe.visibleAll("ruleChoice")
        check("the last choice", choices[3].text, "Always unlocked")
        choices[3].clicked()
        check("no password asked", probe.visibleAll("ruleNewPassword").length, 0)
        probe.click("ruleApply")
        var args = fake.last("setRule")
        check("a way that takes nothing", args ? args[1] : "", JSON.stringify([[]]))
        check("...without the device", args ? args[2] + args[3] : "x", "")
        fake.unlockEnded("s_card", true)

        var s = JSON.parse(fake.walletsJson)
        s.wallets.forEach(function (w) {
            if (w.seed === "s_card") { w.locked = false; w.alwaysUnlocked = true; w.ways = [{ id: "w_free", factors: [] }] }
        })
        fake.walletsJson = JSON.stringify(s)
        var states = probe.findAll(view.item, "walletState").map(function (o) { return o.text })
        check("shown as always unlocked", states.indexOf("Always unlocked") >= 0, true)
        var rules = probe.findAll(view.item, "walletLine_0").map(function (o) { return o.text })
        check("...and why", rules.indexOf("Held by Keycard, Keycard Shell · Always unlocked: its data here isn't protected.") >= 0, true)
        check("...with no Lock", probe.visibleAll("walletAction_lock").length, 0)
        check("...and Lock all stays off: locking wouldn't close it", probe.find(view.item, "lockAllButton").enabled, false)
        view.item.openRule("s_card", "rule")
        check("its rule sheet starts on it", probe.visibleAll("ruleChoice")[3].checked, true)
        probe.click("ruleClose")

        // Back to the card's rule as the other checks expect it.
        s = JSON.parse(fake.walletsJson)
        s.wallets.forEach(function (w) {
            if (w.seed === "s_card") { w.alwaysUnlocked = false; w.ways = [{ id: "w_dev", factors: [{ kind: "device" }] }] }
        })
        fake.walletsJson = JSON.stringify(s)
    }

    function assertOnlyAQrWalletIsOfferedANewUnlockKey() {
        console.log("")
        console.log("new keys: only a QR wallet's answer leaves this computer, so only it is offered a new unlock key")
        view.item.openRule("s_qr", "keys")
        var next = probe.visibleAll("keysNextIndex")
        check("offered for a QR wallet", next.length, 1)
        var label = probe.visibleAll("stepHolderLabel")
        check("its one holder, named apart from what it does", label.length ? label[0].text : "", "QR wallet")
        if (next.length) next[0].checked = true
        probe.type("stepPasswordField", "homepass")
        probe.click("ruleApply")
        var args = fake.last("changeKeys")
        check("...and taken when ticked", args ? args[1] : "", true)
        check("...from the key generation the sheet shows, so a repeat makes them once", args ? args[5] : "", 2)
        probe.click("ruleClose")

        view.item.openRule("s_card", "keys")
        check("not offered for a card, even after a tick elsewhere", probe.visibleAll("keysNextIndex").length, 0)
        probe.type("stepSecretField", "123456")
        probe.click("ruleApply")
        args = fake.last("changeKeys")
        check("new keys through the card, same unlock key", args ? JSON.stringify(args.slice(0, 4)) : "",
              JSON.stringify(["s_card", false, "keycard_module", "123456"]))
        probe.click("ruleClose")
    }

    function assertLockAllLocksEveryWallet() {
        console.log("")
        console.log("Lock all, once something is unlocked, locks every wallet")
        check("armed", probe.find(view.item, "lockAllButton").enabled, true)
        probe.click("lockAllButton")
        check("every wallet", JSON.stringify(fake.last("lockWallets")), JSON.stringify(["[]"]))
        probe.setUnlocked("s_card", true)
    }

    function ask(seed, after) {
        fake.unlockAskJson = JSON.stringify({ seed: seed, openHandle: "", after: after })
    }
    function assertAnAskedUnlockFollowsTheBackend() {
        console.log("")
        console.log("an app asks the backend to unlock wallets: the sheet shows the wallet the backend")
        console.log("names, and tells it what the person did; the view answers nobody itself")
        probe.setUnlocked("s_card", true)
        probe.setUnlocked("s_qr", true)
        fake.calls = []
        shell.intentRequested("req-u", "wallets.unlock", { seeds: ["s_qr"] }, "eth_wallet_ui")
        check("a request on the QML path opens no sheet", probe.sheet().visible, false)
        check("...and is not answered", probe.responses.length, 0)

        view.item.page = 0
        probe.ask("s_card", 1)
        check("the sheet is up for the wallet the backend names", probe.sheet().visible && probe.sheet().seed === "s_card", true)
        check("...on the Wallets tab", view.item.page, 1)
        check("...says one more follows", probe.find(view.item, "unlockAfter").text, "Then 1 more wallet.")
        check("...and can skip this one", probe.visibleAll("unlockSkip").length, 1)
        probe.click("unlockSkip")
        check("a skip goes to the backend", JSON.stringify(fake.last("unlockAskSkipped")), JSON.stringify(["s_card"]))

        probe.ask("s_qr", 0)
        check("the sheet moves to the next the backend names", probe.sheet().visible && probe.sheet().seed === "s_qr", true)
        check("...the last", probe.find(view.item, "unlockAfter").visible, false)
        check("...has no skip", probe.visibleAll("unlockSkip").length, 0)
        probe.click("unlockClose")
        check("a close goes to the backend", JSON.stringify(fake.last("unlockAskClosed")), JSON.stringify(["s_qr"]))
        check("...and the sheet goes", probe.sheet().visible, false)

        probe.ask("s_card", 0)
        fake.calls = []
        fake.unlockAskJson = "{}"
        check("the backend ended the ask: the sheet goes", probe.sheet().visible, false)
        check("...with nothing told back", fake.last("unlockAskClosed"), null)

        probe.unlockFor("s_card")
        check("a sheet the person opened has no skip", probe.visibleAll("unlockSkip").length, 0)
        probe.click("unlockClose")
        check("...and closing it tells the backend nothing", fake.last("unlockAskClosed"), null)
        check("nothing was answered on the QML path", probe.responses.length, 0)
        probe.setUnlocked("s_card", true)
        probe.setUnlocked("s_qr", false)
    }

    function pwSheet() { return probe.find(view.item, "passwordSheet") }
    function assertAPasswordSheetClosesOnlyOnceTheBackendSaysYes() {
        console.log("")
        console.log("the Passwords tab's sheet waits for the backend: a failure keeps what was typed and")
        console.log("shows why; only a success clears it and closes")
        view.item.page = 2
        probe.click("passwordAddTop")
        check("the add sheet is up", probe.pwSheet().visible && probe.pwSheet().mode === "add", true)
        probe.type("passwordAddName", "Taken")
        probe.type("passwordAddField", "longenough")
        probe.type("passwordAddAgain", "longenough")
        probe.click("passwordSheetSubmit")
        check("asked to add it", JSON.stringify(fake.last("createPassword")), JSON.stringify(["Taken", "longenough"]))
        check("refused: the sheet stays", probe.pwSheet().visible, true)
        check("...with what was typed", probe.find(view.item, "passwordAddName").text + " " + probe.find(view.item, "passwordAddField").text,
              "Taken longenough")
        check("...and the reason", probe.visibleAll("passwordSheetError").map(function (o) { return o.text }).join(),
              "A password named “Taken” already exists.")
        probe.type("passwordAddName", "Work")
        probe.click("passwordSheetSubmit")
        check("accepted: the sheet closes", probe.pwSheet().visible, false)
        check("...and its fields are empty", probe.find(view.item, "passwordAddName").text + probe.find(view.item, "passwordAddField").text, "")

        probe.click("passwordChange")
        probe.type("passwordOld", "wrong")
        probe.type("passwordNew", "newenough")
        probe.type("passwordNewAgain", "newenough")
        probe.click("passwordSheetSubmit")
        check("a wrong current password: the sheet stays", probe.pwSheet().visible, true)
        check("...with what was typed", probe.find(view.item, "passwordOld").text + " " + probe.find(view.item, "passwordNew").text,
              "wrong newenough")
        check("...and the reason", probe.visibleAll("passwordSheetError").map(function (o) { return o.text }).join(),
              "The current password is not correct.")
        view.item.page = 1
        check("leaving the tab closes the sheet", probe.pwSheet().visible, false)
        check("...and leaves nothing typed behind", probe.find(view.item, "passwordOld").text + probe.find(view.item, "passwordNew").text, "")

        view.item.page = 2
        probe.click("passwordRename")
        probe.type("passwordRenameField", "Taken")
        probe.click("passwordSheetSubmit")
        check("a rename refused: the sheet stays with the name typed", probe.pwSheet().visible + " " + probe.find(view.item, "passwordRenameField").text,
              "true Taken")
        probe.click("passwordSheetCancel")
        check("Cancel closes it", probe.pwSheet().visible, false)
        fake.walletError = ""
        view.item.page = 1
    }

    // The sheet's call-budget timer, fired now, as if its call never answered.
    function pastTheBudget(sheet) {
        var d = sheet ? sheet.callDeadline : null
        check("a deadline for the sheet's call", !!d, true)
        if (d) d.triggered()
    }
    function closesOnEscape(sheet) { return (sheet.closePolicy & Popup.CloseOnEscape) !== 0 }

    function assertAPasswordSheetStaysWhileItsCallRuns() {
        console.log("")
        console.log("a password call holds its sheet until it answers: Cancel and Escape wait for it, as")
        console.log("what it asked for may be done; one that never answers lets go after its budget")
        view.item.page = 2
        probe.click("passwordAddTop")
        probe.type("passwordAddName", "Late")
        probe.type("passwordAddField", "longenough")
        probe.type("passwordAddAgain", "longenough")
        var idle = probe.pwSheet().footerItem.height
        shell.hold = true
        probe.click("passwordSheetSubmit")
        check("waiting for the backend", probe.pwSheet().awaiting, true)
        check("...its buttons as high as before", probe.pwSheet().footerItem.height === idle && idle > 0, true)
        check("...Cancel is off", probe.find(view.item, "passwordSheetCancel").enabled, false)
        check("...Escape doesn't close it", probe.closesOnEscape(probe.pwSheet()), false)
        var late = shell.held
        shell.held = null
        if (late) late()
        check("the answer, yes: it closes", probe.pwSheet().visible, false)

        probe.click("passwordAddTop")
        probe.type("passwordAddName", "Never")
        probe.type("passwordAddField", "longenough")
        probe.type("passwordAddAgain", "longenough")
        shell.hold = true
        probe.click("passwordSheetSubmit")
        probe.pastTheBudget(probe.pwSheet())
        check("no answer past its budget: Cancel is back", probe.find(view.item, "passwordSheetCancel").enabled, true)
        check("...Escape closes it again", probe.closesOnEscape(probe.pwSheet()), true)
        check("...and it says it may have been done", probe.texts("passwordSheetError"),
              "The Signer did not answer, so it may have been done. Check before trying again.")
        probe.click("passwordSheetCancel")
        check("Cancel closes it", probe.pwSheet().visible, false)
        late = shell.held
        shell.held = null
        if (late) late()
        check("the late answer neither reopens it nor leaves an error",
              probe.pwSheet().visible + " " + probe.pwSheet().error + " " + probe.pwSheet().awaiting, "false  false")
        view.item.page = 1
    }

    function assertAnUnlockSheetStaysWhileItsCallRuns() {
        console.log("")
        console.log("Unlock's call holds its sheet: a device step it starts can't be left running unseen")
        view.item.page = 1
        probe.unlockFor("s_card")
        probe.visibleAll("stepHolder")[0].clicked()
        probe.type("stepSecretField", "123456")
        shell.hold = true
        probe.click("unlockButton")
        check("Unlock's call runs: Close is off", probe.find(view.item, "unlockClose").enabled, false)
        check("...Escape doesn't close it", probe.closesOnEscape(probe.sheet()), false)
        fake.unlockJson = JSON.stringify({ handle: "smu_9", seed: "s_card", holder: "keycard_module", state: "device" })
        var late = shell.held
        shell.held = null
        if (late) late()
        check("answered, the device works: its Cancel is on", probe.find(view.item, "unlockClose").enabled, true)
        probe.click("unlockClose")
        check("...and cancels the step", fake.last("cancelUnlock") !== null && probe.sheet().visible === false, true)

        probe.unlockFor("s_card")
        probe.visibleAll("stepHolder")[0].clicked()
        probe.type("stepSecretField", "123456")
        shell.hold = true
        probe.click("unlockButton")
        probe.pastTheBudget(probe.sheet())
        check("no answer past its budget: Close is back", probe.find(view.item, "unlockClose").enabled, true)
        check("...and it says it may have been done", probe.texts("unlockError"),
              "The Signer did not answer, so it may have been done. Check before trying again.")
        probe.click("unlockClose")
        check("Close closes it", probe.sheet().visible, false)
        shell.held = null
    }

    function assertMakeNewKeysRunsOnce() {
        console.log("")
        console.log("Make new keys runs once until its call answers: a second click asks nothing, and the")
        console.log("sheet stays")
        view.item.openRule("s_qr", "keys")
        probe.type("stepPasswordField", "homepass")
        var count = function () { return fake.calls.filter(function (c) { return c.name === "changeKeys" }).length }
        var before = count()
        shell.hold = true
        probe.click("ruleApply")
        check("its call runs: Make new keys is off", probe.find(view.item, "ruleApply").enabled, false)
        probe.click("ruleApply")
        check("...a second click asks nothing", count() - before, 1)
        check("...Close is off", probe.find(view.item, "ruleClose").enabled, false)
        check("...Escape doesn't close it", probe.closesOnEscape(probe.find(view.item, "ruleSheet")), false)
        var late = shell.held
        shell.held = null
        if (late) late()
        check("answered: Close is on", probe.find(view.item, "ruleClose").enabled, true)
        probe.click("ruleClose")
    }

    function texts(name) { return probe.visibleAll(name).map(function (o) { return o.text }).join() }
    function assertAnErrorStaysInTheSheetThatCausedIt() {
        console.log("")
        console.log("one backend error, one place: a refused unlock shows in its sheet only, in words")
        console.log("(no machine code), and is gone once the sheet closes, on the page and in other sheets")
        view.item.page = 1
        probe.setUnlocked("s_qr", true)
        probe.unlockFor("s_qr")
        probe.type("stepPasswordField", "wrongpw")
        probe.click("unlockButton")
        check("refused: the reason in the sheet, without its code", probe.texts("unlockError"),
              "The password for this account is not correct")
        check("...and not on the page behind it", probe.texts("walletError"), "")
        probe.click("unlockClose")
        check("closed: not on the page either", probe.texts("walletError"), "")
        probe.unlockFor("s_qr")
        check("reopened: the sheet starts clean", probe.texts("unlockError"), "")
        probe.click("unlockClose")

        view.item.page = 2
        check("the Passwords tab shows nothing stale", probe.texts("passwordSheetError"), "")
        probe.click("passwordChange")
        check("...nor its sheet", probe.texts("passwordSheetError") + probe.texts("passwordSheetHint"), "")
        var submit = probe.find(view.item, "passwordSheetSubmit")
        probe.type("passwordNew", "short")
        check("a short new password says why Change is off", probe.texts("passwordSheetHint"), "At least 8 characters.")
        check("...and Change is off", submit.enabled, false)
        probe.type("passwordNew", "newenough")
        probe.type("passwordNewAgain", "newenougX")
        check("two copies that differ say so", probe.texts("passwordSheetHint"), "The two new passwords don't match.")
        probe.type("passwordNewAgain", "newenough")
        check("no current password says so", probe.texts("passwordSheetHint"), "Type the current password too.")
        probe.type("passwordOld", "oldpass")
        check("all typed: no hint, Change is on", probe.texts("passwordSheetHint") + submit.enabled, "true")
        shell.lose = true
        probe.click("passwordSheetSubmit")
        check("a call lost on the way: the sheet is usable again", submit.enabled + " " + probe.pwSheet().visible, "true true")
        check("...and says so", probe.texts("passwordSheetError"), "The Signer did not answer. Try again.")
        probe.click("passwordSheetCancel")
        probe.click("passwordChange")
        check("reopened: no error, no hint", probe.texts("passwordSheetError") + probe.texts("passwordSheetHint"), "")
        probe.click("passwordSheetCancel")

        console.log("")
        console.log("a page action's error shows on the page, hides while a sheet is up, and stays gone after")
        view.item.page = 1
        probe.setUnlocked("s_card", false)
        fake.failLock = true
        probe.click("walletAction_lock")
        check("Lock refused: said on the page", probe.texts("walletError"), "Could not lock.")
        probe.unlockFor("s_qr")
        check("...not while a sheet is up", probe.texts("walletError"), "")
        probe.click("unlockClose")
        check("...nor once it closes", probe.texts("walletError"), "")
        probe.click("walletAction_lock")
        check("the same refusal again: said again", probe.texts("walletError"), "Could not lock.")
        view.item.page = 2
        view.item.page = 1
        check("gone after a tab switch", probe.texts("walletError"), "")
        fake.failLock = false
        probe.click("walletAction_lock")
        probe.setUnlocked("s_card", true)
        check("a success clears it", fake.walletError, "")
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

            probe.assertEachWalletSaysHowItUnlocks()
            probe.assertAnUnlockedWalletShowsItsIdAndAccounts()
            probe.assertACardAsksForItsPinAndTheShellForAPress()
            probe.assertAMistypedPasswordIsTypedAgainWithoutTheDevice()
            probe.assertAnOpenWaitsBesideItsWalletForConsent()
            probe.assertARuleWithANewPasswordCreatesItFirst()
            probe.assertAWalletCanBeLeftAlwaysUnlocked()
            probe.assertOnlyAQrWalletIsOfferedANewUnlockKey()
            probe.assertLockAllLocksEveryWallet()
            probe.assertAnAskedUnlockFollowsTheBackend()
            probe.assertAPasswordSheetClosesOnlyOnceTheBackendSaysYes()
            probe.assertAPasswordSheetStaysWhileItsCallRuns()
            probe.assertAnUnlockSheetStaysWhileItsCallRuns()
            probe.assertMakeNewKeysRunsOnce()
            probe.assertAnErrorStaysInTheSheetThatCausedIt()

            console.log("")
            console.log(probe.failures ? "RESULT: FAILURES" : "RESULT: ALL PASS")
            Qt.exit(probe.failures ? 1 : 0)
        }
    }

    // Once the window is up: the sheets are dialogs, which open only in a window.
    Timer {
        running: true
        interval: 0
        onTriggered: view.source = Qt.resolvedUrl("../qml/SignerView.qml")
    }
}
