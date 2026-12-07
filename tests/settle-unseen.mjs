// A request that settles without its event reaching the Signer leaves the screen, and its app hears
// what is known. Here the signer manager goes down while a device signs, and is loaded again: the
// request went with it, and no settle event comes. Without the backend noticing that the manager no
// longer lists it, "Confirm on the signing device" stayed up for good, and every request delivered
// after it was put off. The probe app (tests/fixtures/intent-probe) sets up and asks, as in
// tests/intents-module.mjs. Runs on its own, as it restarts the manager. Run with `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "evm_signer_ui";
const PROBE = "signer_intent_probe_backend";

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
async function deviceRequest(app, purpose) {
  await setUp(app, "configure_manager", { approvers: `${APP}_backend`, custodians: ["evm_keystore_ui", PROBE],
                                          signers: ["keystore_module", "mock_device_signer"] });
  let device = "";
  await app.waitFor(async () => {
    const r = await setUp(app, "accounts", {});
    device = (r.accounts || []).find((a) => a.signer === "mock_device_signer" && a.family === "evm")?.id || "";
    if (!device) throw new Error(JSON.stringify(r));
  }, { timeout: 30000, interval: 1000, description: "the device's account" });
  return (await setUp(app, "request_approval", { address: device, purpose,
                                                 legs: [{ kind: "message", text: purpose }] })).handle;
}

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

test("settled unseen: the Signer and the probe are up", async (app) => {
  await until(app, () => view(app, "root.ready"), true, "the Signer's view and backend", 60000);
  await until(app, () => probe(app, "ready"), true, "the probe's view and backend", 60000);
});

test("settled unseen: a request whose settle never arrives leaves the screen, and its app hears failed", async (app) => {
  const handle = await deviceRequest(app, "Settled unseen: on the device");
  const i = await onScreen(app, handle);
  await view(app, `root.backend.approve(root.backend.renderedHandle, root.backend.renderedBundleId, ""); true`);
  await until(app, () => view(app, "root.backend.renderedSigning"), true, "the device signing");
  // The manager goes, and its records with it; it is loaded again, knowing none of them.
  const pid = managerPid();
  if (!pid) throw new Error("no signer_manager_module process");
  process.kill(pid, "SIGKILL");
  await until(app, () => view(app, "root.backend.statusText"), "Signer manager unreachable", "the backend to lose the manager");
  // Basecamp's own backend, in the chooser's context.
  await evalOn(app, "intentChooserConfirm", `(backend.loadCoreModule("signer_manager_module"), true)`);
  await until(app, () => view(app, "root.backend.renderedHandle === '' && !root.backend.renderedSigning"), true,
              "the request off the screen", 60000);
  await until(app, async () => (await outcomes(app))[i], "error: failed", "its app to hear the outcome isn't known");
  if (!sessionLog().includes(`${APP}: ${handle} settled without its event reaching the Signer`))
    throw new Error("the backend did not say why it ended the request");
});

test("settled unseen: the next request delivered is taken", async (app) => {
  const handle = await deviceRequest(app, "Settled unseen: the next one");
  const i = await onScreen(app, handle);
  if ((await outcomes(app))[i] !== "waiting") throw new Error(`its app heard ${(await outcomes(app))[i]}`);
  await evalOn(app, "signerBackButton", "clicked(), true");
  await until(app, async () => (await outcomes(app))[i], "error: cancelled", "Back to put it off");
});

run();
