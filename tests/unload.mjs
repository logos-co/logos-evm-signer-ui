// Closing the Signer unloads its backend, which answers every delivery still waiting there with
// what is true: `cancelled` only where nothing more can happen to it, else `failed`, as the
// request may still be decided or signed. Before, nothing was answered, and each app waited for
// intents_module's 10-minute backstop. The probe app (tests/fixtures/intent-probe) sets up and
// asks, as in tests/intents-module.mjs. Runs on its own, as it closes the app. Run with
// `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "evm_signer_ui";
const BACKEND = `${APP}_backend`;
const PROBE = "signer_intent_probe_backend";
const PASSWORD = "unload-test-pw";
const PHRASE = "test test test test test test test test test test test junk";

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}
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
// The probe asks; the chooser offers the Signer, and it is picked. The ask's index in outcomes.
async function ask(app, intent, params) {
  await probe(app, `backend.ask(${JSON.stringify(intent)}, ${JSON.stringify(JSON.stringify(params))})`);
  const i = (await outcomes(app)).length - 1;
  await app.waitFor(async () => {
    const s = JSON.parse(await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`));
    if (!s.visible || s.intent !== intent || !s.offered.includes(APP)) throw new Error(JSON.stringify(s));
  }, { timeout: 20000, interval: 250, description: `the chooser for ${intent} offering the Signer` });
  await evalOn(app, "intentChooserConfirm", `d.answer("${APP}")`);
  return i;
}
async function outcomeOf(app, i, expected, description) {
  await until(app, async () => (await outcomes(app))[i], expected, description);
}
const wallets = (app) => view(app, "JSON.stringify(root.parsed(root.backend.walletsJson, ({})).wallets || [])").then(JSON.parse);

let address = "";
let seed = "";

test("unload: the Signer and the probe are up, with a wallet", async (app) => {
  await until(app, () => view(app, "root.ready"), true, "the Signer's view and backend", 60000);
  await until(app, () => probe(app, "ready"), true, "the probe's view and backend", 60000);
  await setUp(app, "configure_keystore", { custodians: PROBE, managers: "signer_manager_module" });
  await setUp(app, "configure_manager", { approvers: BACKEND, custodians: ["evm_keystore_ui", PROBE],
                                          signers: ["keystore_module"] });
  address = (await setUp(app, "import_mnemonic", { phrase: PHRASE, password: PASSWORD, groupPassword: PASSWORD,
                                                   groupLabel: "Unload test" })).address;
  await view(app, "root.backend.refresh(); root.backend.refreshWallets(); true");
  await app.waitFor(async () => {
    const ws = await wallets(app);
    if (ws.length !== 1) throw new Error(JSON.stringify(ws));
  }, { timeout: 20000, interval: 250, description: "the imported wallet" });
  seed = (await wallets(app))[0].seed;
});

test("unload: closing the Signer answers what waits there, as far as it is known", async (app) => {
  // A request on screen, not decided: the manager keeps it, and the Signer shows it again when it
  // is back, so how it ends isn't known.
  const r = await setUp(app, "request_approval", { address, purpose: "Unload test",
                                                   legs: [{ kind: "message", text: "Waiting when the Signer closes" }] });
  const approval = await ask(app, "evm.signing.approve", { handle: r.handle });
  await until(app, () => view(app, "root.backend.renderedHandle"), r.handle, "the request on screen");
  // An Unlock sheet up, nothing under way: nothing more happens to it.
  await view(app, `root.backend.lockWallets("[]"); true`);
  await app.waitFor(async () => {
    if ((await wallets(app)).some((w) => w.locked !== true)) throw new Error("not locked yet");
  }, { timeout: 20000, interval: 250, description: "the wallet locked" });
  const unlock = await ask(app, "wallets.unlock", { seeds: [seed] });
  await until(app, () => view(app, "root.unlockAsked ? root.unlockSeed : ''"), seed, "the Unlock sheet for the wallet");
  const asked = await outcomes(app);
  if (asked[approval] !== "waiting" || asked[unlock] !== "waiting") throw new Error(`answered early: ${JSON.stringify(asked)}`);
  try {
    // Basecamp's own backend, in the chooser's context.
    await evalOn(app, "intentChooserConfirm", `(backend.unloadUiModule("${APP}"), true)`);
    await outcomeOf(app, approval, "error: failed", "the request on screen answered as not known");
    await outcomeOf(app, unlock, "error: cancelled", "the Unlock sheet's ask answered cancelled");
    if (!sessionLog().includes(`Module unloaded: ${BACKEND}`)) throw new Error("the backend was not unloaded");
  } finally {
    await evalOn(app, "intentChooserConfirm", `(backend.loadUiModule("${APP}"), true)`);
    await app.waitFor(async () => {
      if (await view(app, "root.ready") !== true) throw new Error("not yet");
    }, { timeout: 60000, interval: 500, description: "the Signer to open again" });
  }
  // Back, and its wallet unlocked, the Signer shows the request again: the manager kept it, which
  // is why its app heard `failed`, not `cancelled`.
  await app.waitFor(async () => {
    if (!(await wallets(app)).some((w) => w.seed === seed)) throw new Error("not listed yet");
  }, { timeout: 20000, interval: 250, description: "the wallet listed again" });
  await view(app, `(function () {
    var w = root.parsed(root.backend.walletsJson, ({})).wallets.filter(function (x) { return x.seed === ${JSON.stringify(seed)} })[0]
    root.backend.unlockWallet(w.seed, w.ways[0].id, "", ${JSON.stringify(PASSWORD)}, "{}")
    return true
  })()`);
  await until(app, () => view(app, "root.backend.renderedHandle"), r.handle, "the request on screen again", 30000);
});

run();
