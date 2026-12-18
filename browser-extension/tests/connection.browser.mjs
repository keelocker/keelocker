// Real extension UI and message routing; native approval is synthetic and never opens a user vault.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { cp, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";

const temporary = await mkdtemp(path.join(tmpdir(), "keelocker-connection-"));
const extension = path.join(temporary, "extension");
await cp(new URL("../src/", import.meta.url), extension, { recursive: true });
await writeFile(path.join(extension, "manifest.json"), JSON.stringify({
  manifest_version: 3, name: "KeeLocker synthetic connection", version: "0.0.1",
  permissions: ["storage"], background: { service_worker: "background.js" }
}));
const background = await readFile(path.join(extension, "background.js"), "utf8");
await writeFile(path.join(extension, "background.js"), `${background}
globalThis.nativeState = "unpaired";
globalThis.commands = [];
globalThis.finishPair = null;
token = async () => "a1b2c3d4".repeat(8);
native = async command => {
  commands.push(command);
  if(command === "status") return {result:nativeState};
  if(command !== "pair") throw new Error("Connection UI requested vault data");
  return new Promise(resolve => {
    globalThis.finishPair = result => { globalThis.finishPair = null; resolve({result}); };
  });
};
handle({kind:"connect"});
`);
const browser = spawn(process.argv[2] ?? "/Applications/Chromium.app/Contents/MacOS/Chromium", [
  "--headless=new", "--no-first-run", "--no-default-browser-check", "--remote-debugging-port=0",
  `--user-data-dir=${path.join(temporary, "profile")}`, `--disable-extensions-except=${extension}`,
  `--load-extension=${extension}`, "about:blank"
], { stdio: "ignore" });
const sockets = [];
try {
  let port;
  for (let attempt = 0; attempt < 200 && !port; attempt++) {
    try { port = (await readFile(path.join(temporary, "profile/DevToolsActivePort"), "utf8")).split("\n")[0]; }
    catch { await new Promise(resolve => setTimeout(resolve, 50)); }
  }
  assert.ok(port, "Missing isolated Chromium debugging endpoint");
  const targets = () => fetch(`http://127.0.0.1:${port}/json/list`).then(response => response.json());
  let worker, page;
  for (let attempt = 0; attempt < 200 && (!worker || !page); attempt++) {
    const list = await targets();
    page = list.find(target => target.url.endsWith("/connect.html"));
    worker = page && list.find(target => target.type === "service_worker" &&
      target.url === new URL("background.js", page.url).href);
    if (!worker || !page) await new Promise(resolve => setTimeout(resolve, 50));
  }
  assert.ok(worker && page, "The compact connection window must open");
  async function connect(target) {
    const socket = new WebSocket(target.webSocketDebuggerUrl);
    sockets.push(socket);
    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
    let sequence = 0;
    const pending = new Map();
    socket.onmessage = event => {
      const response = JSON.parse(event.data);
      if (response.id) { pending.get(response.id)?.(response); pending.delete(response.id); }
    };
    async function call(method, params = {}) {
      const response = await new Promise(resolve => {
        pending.set(++sequence, resolve);
        socket.send(JSON.stringify({ id: sequence, method, params }));
      });
      assert.ok(!response.error, JSON.stringify(response.error));
      return response.result;
    }
    const evaluate = async expression => {
      const result = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
      assert.ok(!result.exceptionDetails, JSON.stringify(result.exceptionDetails));
      return result.result.value;
    };
    return { call, evaluate };
  }
  const native = await connect(worker);
  const ui = await connect(page);
  const element = id => `document.getElementById(${JSON.stringify(id)})`;
  async function waitFor(expression) {
    for (let attempt = 0; attempt < 100; attempt++) {
      if (await ui.evaluate(`Boolean(document.getElementById("heading")) && (${expression})`)) return;
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    assert.fail(`Connection UI did not reach ${expression}`);
  }
  async function screenshot(name) {
    const screenshot = await ui.call("Page.captureScreenshot", { format: "png" });
    await writeFile(path.join(tmpdir(), `keelocker-connect-${name}.png`), Buffer.from(screenshot.data, "base64"));
  }
  const approval = `${element("heading")}.textContent === "Approve in KeeLocker" && !${element("pairing")}.hidden`;
  await waitFor(approval);
  assert.equal(await ui.evaluate(`${element("code")}.textContent`), "A1B2 C3D4");
  assert.equal(await ui.evaluate(`${element("primary")}.hidden`), true);
  assert.equal(await ui.evaluate("document.body.scrollWidth <= innerWidth && document.body.scrollHeight <= innerHeight"), true);
  await ui.evaluate("Promise.all([...document.images].map(image => image.decode()))");
  const bounds = await ui.evaluate("({width:innerWidth,height:innerHeight,panel:document.querySelector('.connection').getBoundingClientRect().width})");
  for (const theme of ["light", "dark"]) {
    await ui.call("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: theme }] });
    await screenshot(theme);
  }
  await native.evaluate("handle({kind:'connect'})");
  assert.equal((await targets()).filter(target => target.url.endsWith("/connect.html")).length, 1);
  await native.evaluate("finishPair('denied')");
  await waitFor(`${element("heading")}.textContent === "Connection cancelled"`);
  assert.equal(await ui.evaluate(`${element("code")}.textContent`), "");
  await ui.evaluate(`${element("primary")}.click()`);
  await waitFor(approval);
  // The pending request is created on the next task after the code is shown.
  for (let attempt = 0; attempt < 100 && !await native.evaluate("Boolean(finishPair)"); attempt++) {
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  await native.evaluate("finishPair('ok')");
  await waitFor(`${element("heading")}.textContent === "Browser connected"`);
  assert.equal(await ui.evaluate(`${element("primary")}.textContent`), "Done");
  await screenshot("connected");
  const commands = await native.evaluate("commands");
  assert.deepEqual(commands, ["status", "pair", "status", "pair"]);
  await native.evaluate("nativeState = 'unavailable'");
  await ui.call("Page.reload");
  await waitFor(`${element("heading")}.textContent === "Open KeeLocker"`);
  await screenshot("unavailable");
  await ui.call("Emulation.setDeviceMetricsOverride", { width: 320, height: 640, deviceScaleFactor: 1, mobile: false });
  assert.equal(await ui.evaluate("document.body.scrollWidth <= innerWidth"), true);
  await native.evaluate("nativeState = 'ok'");
  await ui.call("Page.reload");
  await waitFor(`${element("heading")}.textContent === "Browser connected"`);
  await ui.evaluate(`setTimeout(() => ${element("primary")}.click(), 0)`);
  let remaining;
  for (let attempt = 0; attempt < 100; attempt++) {
    remaining = (await targets()).filter(target => target.url.endsWith("/connect.html")).length;
    if (!remaining) break;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  assert.equal(remaining, 0, "Done must close the connection window");
  console.log(`PASS: compact window ${bounds.width}×${bounds.height}, ${bounds.panel}px panel; approval, cancellation, retry, success, unavailable app, no vault reads`);
  console.log(`Screenshots: ${path.join(tmpdir(), "keelocker-connect-{light,dark,connected,unavailable}.png")}`);
} finally {
  for (const socket of sockets) socket.close();
  if (browser.exitCode === null && browser.signalCode === null) {
    const closed = new Promise(resolve => browser.once("exit", resolve));
    browser.kill("SIGTERM");
    await closed;
  }
  await rm(temporary, { recursive: true, force: true, maxRetries: 3, retryDelay: 100 });
}
