// intents_module delivers this app's intents to its backend, evm_signer_ui_backend. The fixture
// app signer_intent_probe (tests/fixtures/intent-probe) asks for each from its own backend; the
// chooser offers the Signer, the person picks it, and the probe reads the answer. ui-tests open
// the probe beside this app with --intents-attention immediate (see flake.nix), so a request opens
// without a click. The probe also sets up what the intents name: a wallet in the keystore, and a
// request to the signer manager. Run with `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "evm_signer_ui";
const PROBE = "signer_intent_probe_backend";
const PASSWORD = "intents-test-pw";
const PHRASE = "test test test test test test test test test test test junk";

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}

// Evaluated in the context of the object, so the ids of its file resolve.
async function evalOn(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(res.error);
  return res.result;
}
async function click(app, objectName) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  await app.inspector.send("click", { objectId: match.id });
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

// A set-up call made as the probe module; its reply, parsed.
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

// The probe asks; the chooser offers the Signer, and it is picked. Returns once it is delivered.
async function ask(app, intent, params) {
  await probe(app, `backend.ask(${JSON.stringify(intent)}, ${JSON.stringify(JSON.stringify(params))})`);
  // From the chooser's Open button: an item inside its file, where the file's ids resolve.
  await app.waitFor(async () => {
    const shown = await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`);
    const s = JSON.parse(shown);
    if (!s.visible || s.intent !== intent || !s.offered.includes(APP))
      throw new Error(`${shown}; the probe: ${await probe(app, "backend.outcome")}`);
  }, { timeout: 20000, interval: 250, description: `the chooser for ${intent} offering the Signer` });
  await evalOn(app, "intentChooserConfirm", `d.answer("${APP}")`);
}

// The probe's answer, once there is one.
async function answer(app, intent) {
  let outcome = "";
  await app.waitFor(async () => {
    outcome = await probe(app, "backend.outcome");
    if (outcome === "asking" || outcome === "waiting") throw new Error(outcome);
  }, { timeout: 20000, interval: 250, description: `the answer to ${intent}` });
  return outcome;
}

const wallets = (app) => view(app, "JSON.stringify(root.parsed(root.backend.walletsJson, ({})).wallets || [])").then(JSON.parse);

test("intents: the Signer and the probe are up", async (app) => {
  await until(app, () => view(app, "root.ready"), true, "the Signer's view and backend", 60000);
  await until(app, () => probe(app, "ready"), true, "the probe's view and backend", 60000);
});

test("intents: the probe holds the custodian roles", async (app) => {
  // The probe imports the wallet and unlocks it. configure is total: the approver is named again.
  await setUp(app, "configure_keystore", { custodians: PROBE, managers: "signer_manager_module" });
  await setUp(app, "configure_manager", { approvers: `${APP}_backend`, custodians: ["evm_keystore_ui", PROBE],
                                          signers: ["keystore_module"] });
  await view(app, "root.backend.refresh(); root.backend.refreshWallets()");
  await until(app, () => view(app, "root.backend.statusText"), "Nothing to approve", "the backend still the approver");
});

test("intents: wallets.unlock with no wallet to unlock is a bad request", async (app) => {
  await ask(app, "wallets.unlock", {});
  const outcome = await answer(app, "wallets.unlock");
  if (outcome !== "error: bad_request") throw new Error(`the probe got ${outcome}`);
  if (!sessionLog().includes(`${APP}: wallets.unlock for ${PROBE} names no wallet the manager holds`))
    throw new Error("the backend did not say why it refused");
});

test("intents: evm.signing.approve for a handle the manager never issued is a bad request", async (app) => {
  await ask(app, "evm.signing.approve", { handle: "sm_not_issued" });
  const outcome = await answer(app, "evm.signing.approve");
  if (outcome !== "error: bad_request") throw new Error(`the probe got ${outcome}`);
  if (!sessionLog().includes("names no request the manager holds"))
    throw new Error("the backend did not say why it refused");
  if (await view(app, "root.showing") !== false) throw new Error("a request is on screen");
});

let seed = "";
let address = "";

test("intents: wallets.unlock for a wallet already unlocked answers ok at once", async (app) => {
  // A wallet just added is unlocked for the session.
  address = (await setUp(app, "import_mnemonic", { phrase: PHRASE, password: PASSWORD, groupPassword: PASSWORD,
                                                   groupLabel: "Intents test" })).address;
  await view(app, "root.backend.refreshWallets()");
  await app.waitFor(async () => {
    const ws = await wallets(app);
    if (ws.length !== 1 || ws[0].locked !== false) throw new Error(JSON.stringify(ws));
  }, { timeout: 20000, interval: 250, description: "the imported wallet" });
  seed = (await wallets(app))[0].seed;
  await ask(app, "wallets.unlock", { seeds: [seed] });
  const outcome = await answer(app, "wallets.unlock");
  if (outcome !== "ok") throw new Error(`the probe got ${outcome}`);
  if (!sessionLog().includes(`${APP}: wallets.unlock for ${PROBE} is already met`))
    throw new Error("the backend did not say it was met");
  if (await view(app, "root.unlockSeed") !== "") throw new Error("a sheet came up");
});

test("intents: evm.signing.approve shows the request, and Back answers cancelled", async (app) => {
  const r = await setUp(app, "request_approval", { address, purpose: "Intents test",
                                                   legs: [{ kind: "message", text: "Signed for the intents test" }] });
  await ask(app, "evm.signing.approve", { handle: r.handle });
  await until(app, () => view(app, "root.backend.renderedHandle"), r.handle, "the request on screen");
  await until(app, () => view(app, "root.page"), 0, "the Requests tab in front");
  if (!sessionLog().includes(`${APP}: evm.signing.approve for ${PROBE} is on screen`))
    throw new Error("the backend did not say it showed the request");
  if (await probe(app, "backend.outcome") !== "waiting") throw new Error("answered before the person decided");
  await click(app, "signerBackButton");
  const outcome = await answer(app, "evm.signing.approve");
  if (outcome !== "error: cancelled") throw new Error(`the probe got ${outcome}`);
});

// Every ask's outcome so far, in the order the probe asked.
const outcomes = (app) => probe(app, "backend.outcomesJson").then(JSON.parse);
let waiting = -1;
let handle = "";

test("intents: evm.signing.approve for a handle the manager doesn't hold leaves the request on screen waiting", async (app) => {
  // Back left the request queued: the probe asks for it again, and it is on screen.
  handle = await view(app, "JSON.parse(root.backend.pendingJson)[0].handle");
  await ask(app, "evm.signing.approve", { handle });
  await until(app, () => view(app, "root.backend.renderedHandle"), handle, "the request on screen");
  waiting = (await outcomes(app)).length - 1;
  // Another ask names a request the manager never issued: refused, and nothing else moves.
  await ask(app, "evm.signing.approve", { handle: "sm_not_issued" });
  const outcome = await answer(app, "evm.signing.approve");
  if (outcome !== "error: bad_request") throw new Error(`the probe got ${outcome}`);
  if (await view(app, "root.backend.renderedHandle") !== handle) throw new Error("the request on screen was cleared");
  const first = (await outcomes(app))[waiting];
  if (first !== "waiting") throw new Error(`the ask waiting on the request on screen got ${first}`);
});

test("intents: evm.signing.approve for a request already asked for is refused, and the first ask still waits", async (app) => {
  await ask(app, "evm.signing.approve", { handle });
  const outcome = await answer(app, "evm.signing.approve");
  if (outcome !== "error: bad_request") throw new Error(`the second ask got ${outcome}`);
  if (await view(app, "root.backend.renderedHandle") !== handle) throw new Error("the request left the screen");
  const first = (await outcomes(app))[waiting];
  if (first !== "waiting") throw new Error(`the first ask got ${first}`);
});

test("intents: evm.signing.approve answers ok once the person approves", async (app) => {
  await until(app, () => view(app, "root.backend.renderedHandle === " + JSON.stringify(handle) + " && root.backend.dwellElapsed"),
              true, "the request on screen, read");
  await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, ${JSON.stringify(PASSWORD)})`);
  let first = "";
  await app.waitFor(async () => {
    first = (await outcomes(app))[waiting];
    if (first === "waiting") throw new Error(first);
  }, { timeout: 20000, interval: 250, description: "the answer to the first ask" });
  if (first !== "ok") throw new Error(`the probe got ${first}: ${await view(app, "root.backend.lastError")}`);
});

async function lockAll(app) {
  await view(app, `root.backend.lockWallets("[]")`);
  await app.waitFor(async () => {
    const ws = await wallets(app);
    if (!ws.length || ws.some((w) => w.locked !== true)) throw new Error(JSON.stringify(ws));
  }, { timeout: 20000, interval: 250, description: "every wallet locked" });
}

test("intents: wallets.unlock brings up the locked wallet's sheet, and unlocking it answers ok", async (app) => {
  await lockAll(app);
  await ask(app, "wallets.unlock", {});
  await until(app, () => view(app, "root.unlockAsked && root.unlockSeed"), seed, "the Unlock sheet for the wallet");
  if (await view(app, "root.page") !== 1) throw new Error("the Wallets tab is not in front");
  if (await probe(app, "backend.outcome") !== "waiting") throw new Error("answered before the person unlocked");
  // The sheet's own call: the wallet's first way, with its keystore password.
  await view(app, `root.backend.unlockWallet(${JSON.stringify(seed)},
    root.parsed(root.backend.walletsJson, ({})).wallets[0].ways[0].id, "", ${JSON.stringify(PASSWORD)}, "{}")`);
  const outcome = await answer(app, "wallets.unlock");
  if (outcome !== "ok") throw new Error(`the probe got ${outcome}: ${await view(app, "root.backend.walletError")}`);
  await until(app, () => view(app, "root.unlockSeed === '' && !root.unlockAsked"), true, "the sheet to close");
});

test("intents: closing the Unlock sheet answers cancelled", async (app) => {
  await lockAll(app);
  await ask(app, "wallets.unlock", { seeds: [seed] });
  await until(app, () => view(app, "root.unlockAsked && root.unlockSeed"), seed, "the Unlock sheet for the wallet");
  await click(app, "unlockClose");
  const outcome = await answer(app, "wallets.unlock");
  if (outcome !== "error: cancelled") throw new Error(`the probe got ${outcome}`);
  if (await view(app, "root.unlockSeed") !== "") throw new Error("the sheet stayed up");
});

const sheetSeed = (app) => view(app, "root.unlockAsked ? root.unlockSeed : ''");
// The sheet's own call: the wallet's first way, with its keystore password.
async function unlockFromTheSheet(app, walletSeed) {
  await view(app, `(function () {
    var w = root.parsed(root.backend.walletsJson, ({})).wallets.filter(function (x) { return x.seed === ${JSON.stringify(walletSeed)} })[0]
    root.backend.unlockWallet(w.seed, w.ways[0].id, "", ${JSON.stringify(PASSWORD)}, "{}")
  })()`);
}
async function outcomeOf(app, i, expected, description) {
  await until(app, async () => (await outcomes(app))[i], expected, description);
}

const SECOND_PHRASE = "legal winner thank year wave sausage worth useful legal winner thank yellow";
let second = "";
let secondAddress = "";

test("intents: wallets.unlock takes every locked wallet in turn, and one can be skipped", async (app) => {
  secondAddress = (await setUp(app, "import_mnemonic", { phrase: SECOND_PHRASE, password: PASSWORD, groupPassword: PASSWORD,
                                                         groupLabel: "Intents test, second" })).address;
  await view(app, "root.backend.refreshWallets()");
  await app.waitFor(async () => {
    const ws = await wallets(app);
    if (ws.length !== 2) throw new Error(JSON.stringify(ws));
  }, { timeout: 20000, interval: 250, description: "the second wallet" });
  second = (await wallets(app)).find((w) => w.seed !== seed).seed;
  await lockAll(app);
  const order = (await wallets(app)).map((w) => w.seed);
  await ask(app, "wallets.unlock", {});
  await until(app, () => sheetSeed(app), order[0], "the Unlock sheet for the first locked wallet");
  if (await view(app, "root.unlockAsk.after") !== 1) throw new Error("the sheet doesn't say one more follows");
  await click(app, "unlockSkip");
  await until(app, () => sheetSeed(app), order[1], "the sheet on the next wallet");
  if (await probe(app, "backend.outcome") !== "waiting") throw new Error("answered on the skip");
  await unlockFromTheSheet(app, order[1]);
  const outcome = await answer(app, "wallets.unlock");
  if (outcome !== "ok") throw new Error(`the probe got ${outcome}: ${await view(app, "root.backend.walletError")}`);
  await until(app, () => view(app, "root.unlockSeed"), "", "the sheet to close");
  const skipped = (await wallets(app)).find((w) => w.seed === order[0]);
  if (skipped.locked !== true) throw new Error("the skipped wallet was unlocked");
});

test("intents: wallets.unlock names a wallet by its signer's own name for it", async (app) => {
  await lockAll(app);
  const w = (await wallets(app)).find((x) => x.seed === second);
  const own = (w.holders || []).find((h) => h.signer === "keystore_module")?.seed;
  if (!own) throw new Error(`no keystore name for the wallet: ${JSON.stringify(w)}`);
  await ask(app, "wallets.unlock", { seeds: [own], signer: "keystore_module" });
  await until(app, () => sheetSeed(app), second, "the Unlock sheet for that wallet");
  if (await view(app, "root.unlockAsk.after") !== 0) throw new Error("more wallets than the one named");
  await click(app, "unlockClose");
  const outcome = await answer(app, "wallets.unlock");
  if (outcome !== "error: cancelled") throw new Error(`the probe got ${outcome}`);
});

test("intents: a wallets.unlock that shows no sheet leaves another ask's sheet up", async (app) => {
  await lockAll(app);
  await unlockFromTheSheet(app, second);
  await app.waitFor(async () => {
    if ((await wallets(app)).find((w) => w.seed === second)?.locked !== false) throw new Error("locked");
  }, { timeout: 20000, interval: 250, description: "the second wallet unlocked" });
  await ask(app, "wallets.unlock", { seeds: [seed] });
  await until(app, () => sheetSeed(app), seed, "the Unlock sheet for the wallet");
  const first = (await outcomes(app)).length - 1;
  // Names no wallet: refused, and the sheet stays.
  await ask(app, "wallets.unlock", { seeds: ["no_such_wallet"] });
  let outcome = await answer(app, "wallets.unlock");
  if (outcome !== "error: bad_request") throw new Error(`the probe got ${outcome}`);
  if (await sheetSeed(app) !== seed) throw new Error("a refused ask closed the sheet");
  if ((await outcomes(app))[first] !== "waiting") throw new Error(`the first ask got ${(await outcomes(app))[first]}`);
  // Already met: ok at once, and the sheet stays.
  await ask(app, "wallets.unlock", { seeds: [second] });
  outcome = await answer(app, "wallets.unlock");
  if (outcome !== "ok") throw new Error(`the probe got ${outcome}`);
  if (await sheetSeed(app) !== seed) throw new Error("an ask already met closed the sheet");
  if ((await outcomes(app))[first] !== "waiting") throw new Error(`the first ask got ${(await outcomes(app))[first]}`);
  await click(app, "unlockClose");
  await outcomeOf(app, first, "error: cancelled", "the first ask answered when its sheet closed");
});

test("intents: evm.signing.approve while a device signs the request on screen is put off, and nothing moves", async (app) => {
  await setUp(app, "configure_manager", { approvers: `${APP}_backend`, custodians: ["evm_keystore_ui", PROBE],
                                          signers: ["keystore_module", "mock_device_signer"] });
  let device = "";
  await app.waitFor(async () => {
    const r = await setUp(app, "accounts", {});
    device = (r.accounts || []).find((a) => a.signer === "mock_device_signer" && a.family === "evm")?.id || "";
    if (!device) throw new Error(JSON.stringify(r));
  }, { timeout: 30000, interval: 1000, description: "the device's account" });
  const a = await setUp(app, "request_approval", { address: device, purpose: "Intents test: on the device",
                                                   legs: [{ kind: "message", text: "Signed on the device" }] });
  await ask(app, "evm.signing.approve", { handle: a.handle });
  const onDevice = (await outcomes(app)).length - 1;
  await until(app, () => view(app, `root.backend.renderedHandle === ${JSON.stringify(a.handle)} && root.backend.dwellElapsed`),
              true, "the device's request on screen, read");
  await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, "")`);
  await until(app, () => view(app, "root.backend.renderedSigning"), true, "the device signing");

  // The second wallet, which the test before left unlocked: a locked wallet's keys offer no account.
  const h = await setUp(app, "request_approval", { address: secondAddress, purpose: "Intents test: while the device signs",
                                                   legs: [{ kind: "message", text: "Asked while the device signs" }] });
  await ask(app, "evm.signing.approve", { handle: h.handle });
  // Not final: `cancelled`, which a requester reads as "keep waiting", not `bad_request`.
  const outcome = await answer(app, "evm.signing.approve");
  if (outcome !== "error: cancelled") throw new Error(`the probe got ${outcome}`);
  if (!sessionLog().includes(`${APP}: evm.signing.approve for ${PROBE} arrived while a device signs the request on screen`))
    throw new Error("the backend did not say why it refused");
  if (await view(app, "root.backend.renderedHandle") !== a.handle) throw new Error("the signing request left the screen");
  if (await view(app, "root.backend.renderedSigning") !== true) throw new Error("the screen no longer says the device signs");
  if ((await outcomes(app))[onDevice] !== "waiting") throw new Error(`the device's ask got ${(await outcomes(app))[onDevice]}`);

  // The person confirms on the device: its ask is answered ok, and the next request comes up to decide.
  const screen = await setUp(app, "device_screen", {});
  const job = screen.waiting?.[0]?.job;
  if (!job) throw new Error(`nothing on the device's screen: ${JSON.stringify(screen)}`);
  await setUp(app, "device_press", { job, button: "confirm" });
  await outcomeOf(app, onDevice, "ok", "the device's ask answered once it signed");
  await until(app, () => view(app, "root.backend.renderedHandle"), h.handle, "the next request on screen");
  if (await view(app, "root.backend.renderedSigning") !== false) throw new Error("the next request shows as signing");
});

run();
