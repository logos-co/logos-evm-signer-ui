// At a phone's width nothing on the Signer's pages or sheets reaches past the view's right edge,
// every sheet is a bottom sheet and every menu opens as one; widened again, they are dialogs and
// menus. Every test file shares one window size, so this narrows the view itself. The probe app
// (tests/fixtures/intent-probe) sets up a wallet, passwords and a request. Run with
// `nix run .#ui-tests`.
import { resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "evm_signer_ui";
const PROBE = "signer_intent_probe_backend";
const PASSWORD = "narrow-test-pw";
const PHRASE = "test test test test test test test test test test test junk";
// What the app gets of a 390 px window beside Basecamp's sidebar.
const PHONE = 290;

// Evaluated in the context of the object, so the ids of its file resolve.
async function evalOn(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(res.error);
  return res.result;
}
const view = (app, expression) => evalOn(app, "signerRoot", expression);
const probe = (app, expression) => evalOn(app, "probe.root", expression);

async function until(app, expression, description, timeout = 30000) {
  await app.waitFor(async () => {
    if (await view(app, expression) !== true) throw new Error(`${expression}: ${await view(app, "root.backend.walletError || root.backend.lastError")}`);
  }, { timeout, interval: 250, description });
}

async function setUp(app, method, arg) {
  const before = await probe(app, "backend.replies");
  await probe(app, `backend.call(${JSON.stringify(method)}, ${JSON.stringify(JSON.stringify(arg))})`);
  let reply;
  await app.waitFor(async () => {
    if (await probe(app, "backend.replies") <= before) throw new Error("no answer yet");
    reply = await probe(app, "backend.reply");
  }, { timeout: 30000, interval: 250, description: `${method} to answer` });
  const r = JSON.parse(reply);
  if (!r.ok) throw new Error(`${method}: ${reply}`);
  return r;
}

// The outermost visible items whose right edge passes the view's, on the page and on every
// sheet that is open (a sheet is a popup, outside the view's own children). Not inside a wallet
// card: that is logos-account-kit's WalletCard (qml/accountkit, VERSION 1b9715f), whose action
// rows don't fit a phone, and its fix belongs in the kit.
const PAST_THE_EDGE = `(function () {
  var out = [];
  function walk(it, parentRight) {
    if (!it || !it.visible || it.width <= 0 || it.objectName === "walletCard") return;
    var right = it.mapToItem(root, 0, 0).x + it.width;
    if (right > root.width + 1 && parentRight <= root.width + 1) {
      out.push((it.objectName || String(it).replace(/\\(0x.*$/, "")) + " to " + Math.round(right));
      return;
    }
    for (var i = 0; i < it.children.length; i++) walk(it.children[i], right);
  }
  walk(root, 0);
  var sheets = root.sheets || [];
  sheets.forEach(function (s) { if (s.visible && s.contentItem) walk(s.contentItem.parent, 0) });
  return JSON.stringify(out);
})()`;

async function nothingPastTheEdge(app, what) {
  await app.waitFor(async () => {
    const past = JSON.parse(await view(app, PAST_THE_EDGE));
    if (past.length) throw new Error(past.join(", "));
  }, { timeout: 5000, interval: 250, description: `${what} inside the view` });
}

let seed = "";
let address = "";

test("narrow width: the Signer and the probe are up", async (app) => {
  await until(app, "root.ready", "the view and its backend", 60000);
  await app.waitFor(async () => { if (await probe(app, "ready") !== true) throw new Error("the probe"); },
                    { timeout: 60000, interval: 500, description: "the probe" });
});

test("narrow width: a wallet, two passwords and a request", async (app) => {
  // The probe imports the wallet and unlocks it, so it holds the custodian roles. configure is
  // total: the approver, the Signer's backend, is named again.
  await setUp(app, "configure_keystore", { custodians: PROBE, managers: "signer_manager_module" });
  await setUp(app, "configure_manager", { approvers: `${APP}_backend`, custodians: ["evm_keystore_ui", PROBE],
                                          signers: ["keystore_module"] });
  address = (await setUp(app, "import_mnemonic", { phrase: PHRASE, password: PASSWORD, groupPassword: PASSWORD,
                                                   groupLabel: "An everyday wallet with a long name" })).address;
  await view(app, "root.backend.refresh(); root.backend.refreshWallets()");
  await until(app, "(root.parsed(root.backend.walletsJson, ({})).wallets || []).length === 1", "the wallet");
  seed = await view(app, "root.parsed(root.backend.walletsJson, ({})).wallets[0].seed");
  await view(app, `root.backend.createPassword("Home", "password-home-1");
                   root.backend.createPassword("A password with a rather long name for a phone", "password-long-1")`);
  await until(app, "(root.parsed(root.backend.walletsJson, ({})).passwords || []).length === 2", "the passwords");
});

test("narrow width: at a phone's width every page fits", async (app) => {
  // The view fills the app's area: let go of that first.
  await view(app, `root.anchors.fill = undefined; root.width = ${PHONE}`);
  // A wallet just added is unlocked for the session.
  for (const [page, what] of [[0, "Requests"], [1, "Wallets, unlocked"], [2, "Passwords"]]) {
    await view(app, `root.page = ${page}`);
    await nothingPastTheEdge(app, what);
  }
  await view(app, `root.backend.lockWallets("[]")`);
  await until(app, "root.parsed(root.backend.walletsJson, ({})).wallets[0].locked === true", "the wallet locked");
  await view(app, "root.page = 1");
  await nothingPastTheEdge(app, "Wallets, locked");
});

test("narrow width: a password's actions are words, under its name, and fold into ⋯ where they don't fit", async (app) => {
  await view(app, "root.page = 2");
  // At a phone's width Change password and Remove fit under the name (the page check above), once
  // the tab is laid out.
  await app.waitFor(async () => {
    if (await evalOn(app, "passwordActions", "folded") !== false) throw new Error("folded with room to spare");
  }, { timeout: 5000, interval: 250, description: "the password's actions as words" });
  // Narrower still, they fold, and the menu says both.
  await view(app, "root.width = 220");
  try {
    await app.waitFor(async () => {
      const state = await evalOn(app, "passwordActions", "JSON.stringify({ folded: folded, more: moreButtonItem.visible, items: menu.count })");
      const s = JSON.parse(state);
      if (!s.folded || !s.more || s.items !== 2) throw new Error(state);
    }, { timeout: 5000, interval: 250, description: "the password's actions folded into ⋯" });
  } finally {
    await view(app, `root.width = ${PHONE}`);
  }
});

// The view's own functions open each one as its buttons do.
const SHEETS = {
  "unlock a wallet": [`root.openUnlock(${"SEED"}, "")`, "unlockSheet", "root.closeUnlock(false)"],
  "its rule": [`root.openRule(${"SEED"}, "rule")`, "ruleSheet", `root.ruleSeed = ""`],
  "new keys": [`root.openRule(${"SEED"}, "keys")`, "ruleSheet", `root.ruleSeed = ""`],
  "add a password": [`root.openPw("add", "", "", 0)`, "pwSheet", `root.pwMode = ""`],
  "rename a password": [`root.openPw("rename", "p", "Home", 0)`, "pwSheet", `root.pwMode = ""`],
  "change a password": [`root.openPw("change", "p", "Home", 0)`, "pwSheet", `root.pwMode = ""`],
  "remove a password": [`root.openPw("remove", "p", "Home", 2)`, "pwSheet", `root.pwMode = ""`],
};

for (const [what, [open, sheet, close]] of Object.entries(SHEETS)) {
  test(`narrow width: ${what} is a bottom sheet that fits`, async (app) => {
    await view(app, open.replace("SEED", JSON.stringify(seed)));
    await until(app, `${sheet}.opened`, `${what} open`);
    if (await view(app, `${sheet}.sheet`) !== true) throw new Error(`${what} is not a sheet`);
    await nothingPastTheEdge(app, what);
    await view(app, close);
    await until(app, `!${sheet}.visible`, `${what} closed`);
  });
}

test("narrow width: a request on screen fits, its buttons stacked", async (app) => {
  // Only an unlocked wallet's accounts can be asked to sign.
  await view(app, `root.backend.unlockWallet(${JSON.stringify(seed)},
    root.parsed(root.backend.walletsJson, ({})).wallets[0].ways[0].id, "", ${JSON.stringify(PASSWORD)}, "{}")`);
  await until(app, "root.parsed(root.backend.walletsJson, ({})).wallets[0].locked === false", "the wallet unlocked");
  const r = await setUp(app, "request_approval", { address, purpose: "Pay the invoice",
    legs: [{ kind: "message", text: "I agree to pay invoice #4512 of 2026-12-03 to Example Supplies Ltd." }] });
  await until(app, `root.backend.renderedHandle === ${JSON.stringify(r.handle)}`, "the request on screen");
  await view(app, "root.page = 0");
  await nothingPastTheEdge(app, "the request");
  // Reject, Back and Approve stack, Approve last.
  if (await evalOn(app, "signerButtons", "stacked") !== true) throw new Error("the request's buttons are not stacked");
  await view(app, "root.backend.reject(root.backend.renderedHandle)");
});

// Opened from the menu's own context, read, and closed again.
async function menuSheet(app, overlayWidth) {
  await evalOn(app, "passwordMenu", `Overlay.overlay.width = ${overlayWidth}`);
  const sheet = await evalOn(app, "passwordMenu", "popup(), sheet");
  await evalOn(app, "passwordMenu", "close()");
  await app.waitFor(async () => {
    if (await evalOn(app, "passwordMenu", "visible") !== false) throw new Error("still open");
  }, { timeout: 5000, interval: 100, description: "the menu closed" });
  return sheet;
}

test("narrow width: the password menu opens as a sheet in a phone-wide window, a menu otherwise", async (app) => {
  await view(app, "root.page = 2");
  // The window's overlay, narrowed to a phone's and then given back.
  const width = await evalOn(app, "passwordMenu", "Overlay.overlay.width");
  const narrow = await menuSheet(app, 360);
  const wide = await menuSheet(app, width);
  if (narrow !== true) throw new Error("not a sheet in a phone-wide window");
  if (wide !== false) throw new Error(`a sheet in a window ${width} px wide`);
});

test("narrow width: widened again, the sheets are dialogs and the password actions are buttons", async (app) => {
  await view(app, "root.width = root.parent.width; root.anchors.fill = root.parent");
  await view(app, `root.openUnlock(${JSON.stringify(seed)}, "")`);
  await until(app, "unlockSheet.opened", "the Unlock sheet");
  if (await view(app, "unlockSheet.sheet") !== false) throw new Error("still a bottom sheet on a desktop");
  await view(app, "root.closeUnlock(false)");
  await view(app, "root.page = 2");
  if (await evalOn(app, "passwordActions", "folded") !== false) throw new Error("still folded on a desktop");
});

run();
