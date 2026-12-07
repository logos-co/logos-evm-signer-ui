// A decision on screen stands while it runs. The view is a replica of the backend, a core module in
// another process, so the backend's state about a click comes back after the click: a second click
// can reach the backend first. A repeated approve or consent changes nothing and says nothing over
// the first, and while a device signs an approved request nothing puts it off or rejects it, so
// its app never hears `cancelled` for a request the device may still sign. The probe app
// (tests/fixtures/intent-probe) sets up the wallets and requests and asks for evm.signing.approve,
// as in tests/intents-module.mjs. Run with `nix run .#ui-tests`.
//
// A decision's call waits for the signer manager in a nested event loop, where a delivery would
// otherwise be taken. One test stops the manager's process (SIGSTOP, Linux) while approve's call
// waits, so a delivery is sure to land inside it.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "evm_signer_ui";
const PROBE = "signer_intent_probe_backend";
const PASSWORD = "guards-test-pw";
const PHRASE = "test test test test test test test test test test test junk";
const BTC_PHRASE = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

async function evalOn(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(res.error);
  return res.result;
}
const probe = (app, expression) => evalOn(app, "probe.root", expression);
const view = (app, expression) => evalOn(app, "signerRoot", expression);

async function until(app, read, expected, description, timeout = 20000) {
  let last;
  await app.waitFor(async () => {
    last = await read();
    if (last !== expected) throw new Error(String(last));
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

const outcomes = (app) => probe(app, "backend.outcomesJson").then(JSON.parse);
// The probe asks for evm.signing.approve of `handle`; the chooser offers the Signer, and it is picked.
// The ask's index in outcomes, once the request is on screen and read.
async function onScreen(app, handle) {
  await probe(app, `backend.ask("evm.signing.approve", ${JSON.stringify(JSON.stringify({ handle }))})`);
  const i = (await outcomes(app)).length - 1;
  await app.waitFor(async () => {
    const s = JSON.parse(await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, offered: d.providers.map(function (p) { return p.moduleName }) })`));
    if (!s.visible || !s.offered.includes(APP)) throw new Error(JSON.stringify(s));
  }, { timeout: 20000, interval: 250, description: "the chooser offering the Signer" });
  await evalOn(app, "intentChooserConfirm", `d.answer("${APP}")`);
  await until(app, () => view(app, `root.backend.renderedHandle === ${JSON.stringify(handle)} && root.backend.dwellElapsed`),
              true, "the request on screen, read");
  return i;
}
async function outcomeOf(app, i, expected, description) {
  await until(app, async () => (await outcomes(app))[i], expected, description);
}

// Two calls in one go, the second as a click that left before the first's answer came back; what
// the backend said when the second answered.
async function twice(app, call) {
  await view(app, `(function () {
    var b = root.backend
    var seen = Qt.createQmlObject('import QtQml; QtObject { objectName: "secondCall"; property string seen: "" }', root, "secondCall")
    ${call}
    logos.watch(${call}, function (ok) {
      seen.seen = JSON.stringify({ ok: ok, lastError: b.lastError, walletError: b.walletError, signing: b.renderedSigning })
    }, function () { seen.seen = JSON.stringify({ lost: true }) })
    return true
  })()`);
  let seen = "";
  await app.waitFor(async () => {
    seen = await evalOn(app, "secondCall", "seen");
    if (!seen) throw new Error("no answer yet");
  }, { timeout: 30000, interval: 250, description: "the second call's answer" });
  await evalOn(app, "secondCall", "destroy(), true");
  return JSON.parse(seen);
}

// Finds an item by objectName under `o`, in an evaluated expression.
const FIND = `function find(o, n) {
  if (!o) return null
  if (o.objectName === n) return o
  var k = o.children || []
  for (var j = 0; j < k.length; ++j) { var x = find(k[j], n); if (x) return x }
  return null
}`;
// The person's buttons on the request, as the view offers them now.
const buttons = (app) => view(app, `(function () { ${FIND}
  return JSON.stringify({ reject: find(root, "signerRejectButton").enabled, back: find(root, "signerBackButton").enabled,
                          approve: find(root, "signerApproveButton").enabled })
})()`).then(JSON.parse);

let address = "";
let device = "";

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// The signer manager's process, by the plugin it maps (Linux /proc).
function managerPid() {
  for (const entry of readdirSync("/proc")) {
    if (!/^\d+$/.test(entry)) continue;
    let maps = "";
    try { maps = readFileSync(`/proc/${entry}/maps`, "utf8"); } catch { continue; }
    if (maps.includes("signer_manager_module_plugin")) return Number(entry);
  }
  return null;
}
// Runs `during` with the signer manager stopped, so every call to it waits; then lets it go on.
async function managerStopped(during) {
  const pid = managerPid();
  if (!pid) throw new Error("no signer_manager_module process");
  process.kill(pid, "SIGSTOP");
  try {
    await during();
  } finally {
    process.kill(pid, "SIGCONT");
  }
}
// The probe asks for evm.signing.approve of `handle`, and the Signer is picked; it isn't waited for
// on screen. The ask's index in outcomes.
async function askFor(app, handle) {
  await probe(app, `backend.ask("evm.signing.approve", ${JSON.stringify(JSON.stringify({ handle }))})`);
  const i = (await outcomes(app)).length - 1;
  await app.waitFor(async () => {
    const s = JSON.parse(await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, offered: d.providers.map(function (p) { return p.moduleName }) })`));
    if (!s.visible || !s.offered.includes(APP)) throw new Error(JSON.stringify(s));
  }, { timeout: 20000, interval: 250, description: "the chooser offering the Signer" });
  await evalOn(app, "intentChooserConfirm", `d.answer("${APP}")`);
  return i;
}
async function pressOnDevice(app) {
  let job = "";
  await app.waitFor(async () => {
    job = (await setUp(app, "device_screen", {})).waiting?.[0]?.job || "";
    if (!job) throw new Error("nothing on the device's screen");
  }, { timeout: 20000, interval: 500, description: "the device's screen" });
  await setUp(app, "device_press", { job, button: "confirm" });
}

test("guards: the Signer and the probe are up, with a wallet and a device", async (app) => {
  await until(app, () => view(app, "root.ready"), true, "the Signer's view and backend", 60000);
  await until(app, () => probe(app, "ready"), true, "the probe's view and backend", 60000);
  await setUp(app, "configure_keystore", { custodians: PROBE, managers: "signer_manager_module" });
  await setUp(app, "configure_manager", { approvers: `${APP}_backend`, custodians: ["evm_keystore_ui", PROBE],
                                          signers: ["keystore_module", "mock_device_signer"] });
  // A wallet just added is unlocked for the session.
  address = (await setUp(app, "import_mnemonic", { phrase: PHRASE, password: PASSWORD, groupPassword: PASSWORD,
                                                   groupLabel: "Guards test" })).address;
  await app.waitFor(async () => {
    const r = await setUp(app, "accounts", {});
    device = (r.accounts || []).find((a) => a.signer === "mock_device_signer" && a.family === "evm")?.id || "";
    if (!device) throw new Error(JSON.stringify(r));
  }, { timeout: 30000, interval: 1000, description: "the device's account" });
  await view(app, "root.backend.refresh(); root.backend.refreshWallets(); true");
});

test("guards: a second approve before the first's answer changes nothing, and says nothing over it", async (app) => {
  const r = await setUp(app, "request_approval", { address, purpose: "Guards test: twice",
                                                   legs: [{ kind: "message", text: "Approved twice" }] });
  const i = await onScreen(app, r.handle);
  const second = await twice(app, `b.approve(${JSON.stringify(r.handle)}, b.renderedBundleId, ${JSON.stringify(PASSWORD)})`);
  await outcomeOf(app, i, "ok", "the ask answered ok");
  if (second.ok !== true || second.lastError !== "")
    throw new Error(`the second approve answered ${JSON.stringify(second)}`);
});

let signing = "";
let signingAsk = -1;

test("guards: a second approve while its device signs changes nothing", async (app) => {
  const r = await setUp(app, "request_approval", { address: device, purpose: "Guards test: on the device",
                                                   legs: [{ kind: "message", text: "Signed on the device" }] });
  signing = r.handle;
  signingAsk = await onScreen(app, r.handle);
  const second = await twice(app, `b.approve(${JSON.stringify(r.handle)}, b.renderedBundleId, "")`);
  if (second.ok !== true || second.lastError !== "" || second.signing !== true)
    throw new Error(`the second approve answered ${JSON.stringify(second)}`);
});

test("guards: while its device signs, nothing rejects or puts the request off", async (app) => {
  await until(app, () => view(app, "root.backend.renderedSigning"), true, "the device signing");
  const offered = await buttons(app);
  if (offered.reject || offered.back || offered.approve)
    throw new Error(`while the device signs the view offers ${JSON.stringify(offered)}`);
  // The backend's slots too, as a click that left before the view knew.
  await view(app, `root.backend.dismiss(); root.backend.reject(${JSON.stringify(signing)}); true`);
  await new Promise((r) => setTimeout(r, 2500));
  if ((await outcomes(app))[signingAsk] !== "waiting")
    throw new Error(`its app heard ${(await outcomes(app))[signingAsk]} while the device signed`);
  if (await view(app, "root.backend.renderedHandle") !== signing || await view(app, "root.backend.renderedSigning") !== true)
    throw new Error("the request left the screen while its device signed");
  // The device decides: its app hears that.
  const job = (await setUp(app, "device_screen", {})).waiting?.[0]?.job;
  if (!job) throw new Error("nothing on the device's screen");
  await setUp(app, "device_press", { job, button: "confirm" });
  await outcomeOf(app, signingAsk, "ok", "the ask answered once the device signed");
});

// The device signs nothing usable (here it signs with another key): the manager puts the request
// back on screen, saying why. Without the backend noticing, "Confirm on the signing device" stayed
// up for good, Approve off; a second try must not be taken for a repeat of the first.
test("guards: a device step that ends without a signature puts the request back, to approve again", async (app) => {
  await setUp(app, "device_doctor", { mode: "other_key" });
  const r = await setUp(app, "request_approval", { address: device, purpose: "Guards test: spoilt on the device",
                                                   legs: [{ kind: "message", text: "Spoilt on the device" }] });
  const i = await onScreen(app, r.handle);
  const press = async () => {
    const job = (await setUp(app, "device_screen", {})).waiting?.[0]?.job;
    if (!job) throw new Error("nothing on the device's screen");
    await setUp(app, "device_press", { job, button: "confirm" });
  };
  await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, ""); true`);
  await until(app, () => view(app, "root.backend.renderedSigning"), true, "the device signing");
  await press();
  await until(app, () => view(app, `!root.backend.renderedSigning && root.backend.renderedHandle === ${JSON.stringify(r.handle)}`),
              true, "the request back on screen");
  if (!(await view(app, "root.backend.lastError"))) throw new Error("the sheet doesn't say why it is back");
  if ((await outcomes(app))[i] !== "waiting") throw new Error(`its app heard ${(await outcomes(app))[i]}`);
  // A new try: approved again, and signed this time.
  await setUp(app, "device_doctor", { mode: "none" });
  await until(app, () => view(app, "root.backend.dwellElapsed"), true, "the request read again");
  await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, ""); true`);
  await until(app, () => view(app, "root.backend.renderedSigning"), true, "the device signing again");
  await press();
  await outcomeOf(app, i, "ok", "the ask answered once the device signed");
});

test("guards: from Approve's click until its call answers, Reject and Back are off", async (app) => {
  const r = await setUp(app, "request_approval", { address, purpose: "Guards test: the click",
                                                   legs: [{ kind: "message", text: "Approved by the button" }] });
  const i = await onScreen(app, r.handle);
  await evalOn(app, "vaultPasswordField", `(text = ${JSON.stringify(PASSWORD)}, true)`);
  // The click, and what the view offers right after it, before any answer.
  const during = JSON.parse(await evalOn(app, "signerApproveButton", `(function () { ${FIND}
    clicked()
    return JSON.stringify({ again: enabled, reject: find(root, "signerRejectButton").enabled,
                            back: find(root, "signerBackButton").enabled })
  })()`));
  if (during.again || during.reject || during.back)
    throw new Error(`while Approve's call ran the view offered ${JSON.stringify(during)}`);
  await outcomeOf(app, i, "ok", "the ask answered ok");
});

test("guards: a second consent before the first's answer changes nothing, and says nothing over it", async (app) => {
  await setUp(app, "import_bitcoin", { phrase: BTC_PHRASE, family: "bitcoin", chain: "test", password: PASSWORD,
                                       label: "Guards test, Bitcoin" });
  const open = (await setUp(app, "request_open", { family: "bitcoin", network: "signet" })).handle;
  await view(app, "root.backend.refreshWallets(); true");
  let group = "";
  await app.waitFor(async () => {
    group = await view(app, `(function () {
      var a = JSON.parse(root.backend.rosterJson).filter(function (x) { return x.family === "bitcoin" })[0]
      return a && (a.holders || []).length ? a.holders[0].accountId : ""
    })()`);
    if (!group) throw new Error("no Bitcoin account yet");
  }, { timeout: 30000, interval: 500, description: "the Bitcoin account" });
  await view(app, `root.backend.showOpen(${JSON.stringify(open)}); true`);
  await until(app, () => view(app, "JSON.parse(root.backend.openJson).handle || ''"), open, "the open shown");
  const second = await twice(app, `b.consentOpen(${JSON.stringify(open)}, JSON.parse(b.openJson).bundle_id || "", ${JSON.stringify(group)})`);
  if (second.ok !== true || second.walletError !== "")
    throw new Error(`the second consent answered ${JSON.stringify(second)}`);
});

// A delivery taken inside approve's call put its request on screen in the place of the one being
// approved, whose app heard `cancelled` while its device signed; the device's signing then showed
// on the other request.
test("guards: a request delivered while approve's call waits is taken once that call has returned", async (app) => {
  const a = await setUp(app, "request_approval", { address: device, purpose: "Guards test: approved while another comes",
                                                   legs: [{ kind: "message", text: "Approved while another comes" }] });
  const b = await setUp(app, "request_approval", { address, purpose: "Guards test: delivered meanwhile",
                                                   legs: [{ kind: "message", text: "Delivered meanwhile" }] });
  const i = await onScreen(app, a.handle);
  let j = -1;
  await managerStopped(async () => {
    await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, ""); true`);
    j = await askFor(app, b.handle);
    await sleep(3000);
  });
  await until(app, () => view(app, `root.backend.renderedHandle === ${JSON.stringify(a.handle)} && root.backend.renderedSigning`),
              true, "the approved request on screen, its device signing");
  // Taken after: it arrived while a device signs the request on screen, so it is put off.
  await outcomeOf(app, j, "error: cancelled", "the request delivered meanwhile, put off");
  if ((await outcomes(app))[i] !== "waiting")
    throw new Error(`the approved request's app heard ${(await outcomes(app))[i]} while its device signed`);
  if (!sessionLog().includes(`${APP}: evm.signing.approve for ${PROBE} waits until the decision under way has returned`))
    throw new Error("the backend did not say the delivery waited");
  await pressOnDevice(app);
  await outcomeOf(app, i, "ok", "the approved request answered once its device signed");
});

// approve's call can time out after the manager took it, and the device signs; the sheet still
// offered Back, which answered `cancelled` for it. Here a second approver (the probe) approves it
// behind the Signer's back, which leaves the Signer just as uninformed.
test("guards: a request the manager lists as signing is shown as signing, though no approve here said so", async (app) => {
  const roles = (approvers) => ({ approvers, custodians: ["evm_keystore_ui", PROBE],
                                  signers: ["keystore_module", "mock_device_signer"] });
  const r = await setUp(app, "request_approval", { address: device, purpose: "Guards test: signing unannounced",
                                                   legs: [{ kind: "message", text: "Signing unannounced" }] });
  const i = await onScreen(app, r.handle);
  await setUp(app, "configure_manager", roles([`${APP}_backend`, PROBE]));
  try {
    const ack = await setUp(app, "acknowledge", { handle: r.handle });
    const ap = await setUp(app, "approve", { handle: r.handle, bundle_id: ack.bundle_id, password: "" });
    if (ap.state !== "signing") throw new Error(`the probe's approve answered ${JSON.stringify(ap)}`);
  } finally {
    await setUp(app, "configure_manager", roles(`${APP}_backend`));
  }
  await until(app, () => view(app, `root.backend.renderedHandle === ${JSON.stringify(r.handle)} && root.backend.renderedSigning`),
              true, "the request shown as signing", 10000);
  const offered = await buttons(app);
  if (offered.reject || offered.back || offered.approve)
    throw new Error(`while the device signs the view offers ${JSON.stringify(offered)}`);
  await view(app, "root.backend.dismiss(); true");
  await sleep(1500);
  if ((await outcomes(app))[i] !== "waiting") throw new Error(`its app heard ${(await outcomes(app))[i]} while the device signed`);
  await pressOnDevice(app);
  await outcomeOf(app, i, "ok", "the ask answered once the device signed");
});

// approve's call timed out and said "Could not approve. Check the password and try again.", for a
// request the manager may have approved all the same, and for a device that takes no password.
test("guards: an approve that gets no answer says it isn't known whether it went through", async (app) => {
  const r = await setUp(app, "request_approval", { address, purpose: "Guards test: no answer",
                                                   legs: [{ kind: "message", text: "Approved with no answer" }] });
  const i = await onScreen(app, r.handle);
  await managerStopped(async () => {
    await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, ${JSON.stringify(PASSWORD)}); true`);
    // The call's 20 s budget passes with the manager stopped.
    await until(app, () => evalOn(app, "requestError", "visible ? text : ''"),
                "No answer came about this approval, so it isn't known whether it went through. If it did, the request leaves this screen; if it stays, you can approve it again.",
                "the sheet to say it isn't known", 40000);
  });
  // The manager took it all the same: its app hears ok, and the line goes with the request.
  await outcomeOf(app, i, "ok", "the ask answered ok once the manager went on");
  await until(app, () => view(app, "root.backend.approveUnknown"), false, "the line gone with the request");
});

// A second Make new keys made new keys twice. The view's calls reach the backend one at a time, so
// the second comes once the first has made them: from the generation the person saw, it changes
// nothing.
test("guards: new keys asked twice from the same generation are made once", async (app) => {
  await view(app, "root.backend.refreshWallets(); true");
  let seed = "";
  await app.waitFor(async () => {
    seed = await view(app, `(JSON.parse(root.backend.rosterJson).filter(function (a) {
      return (a.address || "").toLowerCase() === ${JSON.stringify(address.toLowerCase())} })[0] || {}).seed || ""`);
    if (!seed) throw new Error("not in the roster yet");
  }, { timeout: 20000, interval: 500, description: "the keystore wallet's seed" });
  const generation = () => view(app, `root.parsed(root.backend.walletsJson, ({})).wallets
    .filter(function (w) { return w.seed === ${JSON.stringify(seed)} })[0].generation`);
  const before = await generation();
  await view(app, `(function () {
    var b = root.backend
    var seen = Qt.createQmlObject('import QtQml; QtObject { objectName: "keysCalls"; property var answers: [] }', root, "keysCalls")
    for (var k = 0; k < 2; ++k)
      logos.watch(b.changeKeys(${JSON.stringify(seed)}, false, "keystore_module", ${JSON.stringify(PASSWORD)}, "{}", ${before}),
                  function (ok) { seen.answers = seen.answers.concat([ok]) },
                  function () { seen.answers = seen.answers.concat(["lost"]) })
    return true
  })()`);
  let answers = [];
  await app.waitFor(async () => {
    answers = JSON.parse(await evalOn(app, "keysCalls", "JSON.stringify(answers)"));
    if (answers.length < 2) throw new Error(JSON.stringify(answers));
  }, { timeout: 30000, interval: 250, description: "both calls answered" });
  await evalOn(app, "keysCalls", "destroy(), true");
  await until(app, () => view(app, "root.backend.unlockJson"), "{}", "no step left under way");
  await view(app, "root.backend.refreshWallets(); true");
  await sleep(2000);
  const after = await generation();
  if (after !== before + 1 || JSON.stringify(answers) !== "[true,true]")
    throw new Error(`the keys changed ${after - before} times (answers ${JSON.stringify(answers)})`);
});

run();
