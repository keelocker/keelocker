// Real DOM smoke check in a disposable Chromium profile; no account websites or vaults.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import path from "node:path";

const executable = process.argv[2] ?? "/Applications/Chromium.app/Contents/MacOS/Chromium";
const profile = await mkdtemp(path.join(tmpdir(), "keelocker-browser-smoke-"));
const content = await readFile(new URL("../src/content.js", import.meta.url), "utf8");
const fixture = await readFile(new URL("fixtures/login.html", import.meta.url));
const server = createServer((_, response) => { response.setHeader("Content-Type", "text/html"); response.end(fixture); });
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
const processHandle = spawn(executable, ["--headless=new", "--no-first-run", "--no-default-browser-check",
  "--remote-debugging-port=0", `--user-data-dir=${profile}`, "about:blank"], { stdio: "ignore" });
let socket;
try {
  let port;
  for (let attempt = 0; attempt < 200; attempt++) {
    try { port = (await readFile(path.join(profile, "DevToolsActivePort"), "utf8")).split("\n")[0]; break; }
    catch { await new Promise(resolve => setTimeout(resolve, 50)); }
  }
  assert.ok(port, "Chromium did not expose a debugging endpoint");
  const tabs = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  const target = tabs.find(item => item.type === "page");
  socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  let sequence = 0;
  const pending = new Map();
  socket.onmessage = event => {
    const response = JSON.parse(event.data);
    if (response.id && pending.has(response.id)) {
      const { resolve, reject } = pending.get(response.id);
      pending.delete(response.id);
      if (response.error) reject(new Error(response.error.message)); else resolve(response.result);
    }
  };
  const call = (method, params = {}) => new Promise((resolve, reject) => {
    const id = ++sequence;
    pending.set(id, { resolve, reject });
    socket.send(JSON.stringify({ id, method, params }));
  });
  const evaluate = async (expression, contextId) => {
    const result = await call("Runtime.evaluate", { expression, ...(contextId ? { contextId } : {}), returnByValue: true, awaitPromise: true });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.text);
    return result.result.value;
  };
  await call("Page.enable");
  await call("Page.navigate", { url: origin });
  for (let attempt = 0; attempt < 100; attempt++) {
    if (await evaluate('document.querySelectorAll("input").length === 2')) break;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  const tree = await call("Page.getFrameTree");
  const { executionContextId } = await call("Page.createIsolatedWorld", { frameId: tree.frameTree.frame.id, worldName: "keelocker-smoke" });
  await evaluate(`globalThis.chrome = { runtime: { id: "synthetic-extension", onMessage: { addListener(fn) { globalThis.receive = fn; } } } }; ${content}`, executionContextId);
  const inspected = await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId);
  assert.equal(inspected.canFill, true);
  const fill = { kind: "fill", origin, document: inspected.document, credential: { username: "synthetic-user", password: "synthetic-password" } };
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(fill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), true);
  assert.equal(await evaluate('document.querySelector("input").value === "synthetic-user" && document.querySelector("input[type=password]").value === "synthetic-password"'), true);
  assert.equal(await evaluate('typeof globalThis.__keeLockerDocument'), "undefined", "Document binding must stay in the isolated world");
  fill.document = "old-document";
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(fill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), false);
  await evaluate('document.querySelector("input[type=password]").hidden = true');
  assert.equal((await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId)).canFill, false);
  await evaluate('document.querySelector("input[type=password]").hidden = false; document.querySelector("form").action = "https://other.example/submit"');
  assert.equal((await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId)).canFill, false);
  console.log("PASS: real Chromium DOM fill, isolated document binding, stale document, hidden field and cross-origin form rejection");

  // Render the real popup markup with a synthetic unavailable-state API for visual QA.
  const popup = await readFile(new URL("../src/popup.html", import.meta.url), "utf8");
  const css = await readFile(new URL("../src/popup.css", import.meta.url), "utf8");
  const popupJS = await readFile(new URL("../src/popup.js", import.meta.url), "utf8");
  await call("Page.setDocumentContent", { frameId: tree.frameTree.frame.id,
    html: popup.replace('<link rel="stylesheet" href="popup.css">', `<style>${css}</style>`).replace('<script src="popup.js"></script>', "") });
  await evaluate(`globalThis.chrome = { runtime: { sendMessage: async () => ({ result: "unavailable" }) } }; ${popupJS}`);
  await call("Emulation.setDeviceMetricsOverride", { width: 360, height: 370, deviceScaleFactor: 2, mobile: false });
  const screenshot = await call("Page.captureScreenshot", { format: "png" });
  const imagePath = path.join(tmpdir(), "keelocker-browser-popup.png");
  await writeFile(imagePath, Buffer.from(screenshot.data, "base64"));
  console.log(`Popup screenshot: ${imagePath}`);
} finally {
  socket?.close();
  processHandle.kill("SIGTERM");
  await new Promise(resolve => processHandle.exitCode !== null ? resolve() : processHandle.once("exit", resolve));
  await new Promise(resolve => server.close(resolve));
  await rm(profile, { recursive: true, force: true });
}
