// Exercise real extension scripting/messaging in a disposable profile on a local fixture.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { cp, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import path from "node:path";

const root = new URL("../", import.meta.url);
const fixture = await readFile(new URL("tests/fixtures/login.html", root));
const source = await readFile(new URL("src/background.js", root), "utf8");
const identity = JSON.parse(await readFile(new URL("identity.json", root), "utf8"));
const id = [...createHash("sha256").update(Buffer.from(identity.chromePublicKey, "base64")).digest().subarray(0, 16)]
  .flatMap(byte => [byte >> 4, byte & 15]).map(value => String.fromCharCode(97 + value)).join("");
const temporary = await mkdtemp(path.join(tmpdir(), "keelocker-runtime-"));
const extension = path.join(temporary, "extension");
const server = createServer((_, response) => {
  response.writeHead(200, { "Content-Type": "text/html" });
  response.end(fixture);
});
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
await cp(new URL("src/", root), extension, { recursive: true });
await writeFile(path.join(extension, "manifest.json"), JSON.stringify({
  manifest_version: 3, name: "KeeLocker synthetic runtime test", version: "0.0.1", key: identity.chromePublicKey,
  permissions: ["scripting", "storage", "tabs"],
  host_permissions: [`${origin}/*`], background: { service_worker: "background.js" }
}));
await writeFile(path.join(extension, "background.js"), `${source}
globalThis.probe = {state:"starting"};
(async () => {
  try {
    const tab = await chrome.tabs.create({url:${JSON.stringify(origin)}, active:true});
    await new Promise(resolve => {
      chrome.tabs.onUpdated.addListener(function ready(id, change) {
        if(id === tab.id && change.status === "complete") { chrome.tabs.onUpdated.removeListener(ready); resolve(); }
      });
    });
    await chrome.tabs.update(tab.id, {active:true});
    // Substitute only native I/O; run the real selection, tab and content-message path.
    const nativeCommands = [];
    native = async command => {
      nativeCommands.push(command);
      if(command === "find") return {result:"ok", canViewDetails:true, matches:[{selection:"synthetic", title:"Synthetic"}]};
      if(command === "username") return {result:"ok", username:"synthetic-user"};
      if(command === "credential") return {result:"ok", credential:{username:"synthetic-user", password:"synthetic-password"}};
      if(command === "details") return {result:"ok",selection:"detail-grant",entry:{title:"Synthetic",fields:[{id:"password",name:"Password",isSensitive:true,canCopy:true}]}};
      if(command === "field") return {result:"ok",selection:"field-grant",value:"synthetic-password"};
      if(command === "copyField") return {result:"ok",selection:"copy-grant"};
      throw new Error("Unexpected native command");
    };
    const current = await context();
    if(current.result !== "ok") throw new Error("Synthetic form inspection: " + current.result);
    const repeated = await context();
    if(repeated.result !== "ok" || repeated.document !== current.document) throw new Error("Repeated injection lost the document binding");
    if((await handle({kind:"find"})).mode !== "password") throw new Error("Password selection was not issued");
    await chrome.scripting.executeScript({target:{tabId:tab.id},world:"MAIN",func:() => {
      document.querySelector('input[autocomplete=username]').addEventListener("input", () => {
        const previous = document.querySelector('input[type=password]');
        queueMicrotask(() => {
          const replacement = previous.cloneNode();
          replacement.value = "";
          previous.replaceWith(replacement);
        });
      }, {once:true});
    }});
    const filled = await handle({kind:"fill", selection:"synthetic"});
    const [values] = await chrome.scripting.executeScript({target:{tabId:tab.id},func:() =>
      document.querySelector('input[autocomplete=username]').value === "synthetic-user" &&
      document.querySelector('input[type=password]').value === "synthetic-password"});
    await handle({kind:"find"});
    await chrome.scripting.executeScript({target:{tabId:tab.id},func:() => {
      document.querySelector('input[autocomplete=username]').value = "";
      document.querySelector('input[autocomplete=username]').autocomplete = "email";
      document.querySelector('input[type=password]').setAttribute("aria-hidden", "true");
      document.querySelector('input[type=password]').value = "hidden-sentinel";
    }});
    const disappeared = await handle({kind:"fill", selection:"synthetic"});
    await chrome.scripting.executeScript({target:{tabId:tab.id},func:() => {
      document.querySelector('input[autocomplete=email]').autocomplete = "username webauthn";
    }});
    const usernameStep = await handle({kind:"find"});
    if(usernameStep.mode !== "username") throw new Error("Username step was not detected");
    const usernameFilled = await handle({kind:"fill", selection:"synthetic"});
    const [usernameValues] = await chrome.scripting.executeScript({target:{tabId:tab.id},func:() =>
      document.querySelector('input[autocomplete="username webauthn"]').value === "synthetic-user" &&
      document.querySelector('input[type=password]').value === "hidden-sentinel" &&
      document.getElementById("result").textContent === ""});
    await chrome.scripting.executeScript({target:{tabId:tab.id},func:() => {
      for(const input of document.querySelectorAll("input")) input.hidden = true;
    }});
    const withoutForm = await handle({kind:"find"});
    const details = await handle({kind:"details",selection:"synthetic"});
    const revealed = await handle({kind:"field",selection:"synthetic",field:"password"});
    const copied = await handle({kind:"copyField",selection:"synthetic",field:"password"});
    globalThis.probe = {state:"done", filled:filled.result === "filled", valuesMatch:values.result,
      usernameFilled:usernameFilled.result === "filled", usernameValuesMatch:usernameValues.result,
      disappeared:disappeared.result, nativeCommands,
      browsesWithoutForm:withoutForm.result === "ok" && !withoutForm.canFill && withoutForm.matches.length === 1,
      detailsMasked:details.result === "ok" && details.entry.fields[0].value === undefined,
      fieldRevealed:revealed.result === "ok" && revealed.value === "synthetic-password",copied:copied.result === "copied"};
  } catch(error) { globalThis.probe = {state:"failed", error:String(error)}; }
})();
`);
const processHandle = spawn(process.argv[2] ?? "/Applications/Chromium.app/Contents/MacOS/Chromium", [
  "--headless=new", "--no-first-run", "--no-default-browser-check", "--remote-debugging-port=0",
  `--user-data-dir=${path.join(temporary, "profile")}`, `--disable-extensions-except=${extension}`,
  `--load-extension=${extension}`, "about:blank"
], { stdio: "ignore" });
let socket;
try {
  let port;
  for (let attempt = 0; attempt < 200; attempt++) {
    try { port = (await readFile(path.join(temporary, "profile/DevToolsActivePort"), "utf8")).split("\n")[0]; break; }
    catch { await new Promise(resolve => setTimeout(resolve, 50)); }
  }
  assert.ok(port, "Missing Chromium debugging endpoint");
  let worker;
  for (let attempt = 0; attempt < 200; attempt++) {
    const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
    worker = targets.find(target => target.type === "service_worker" && target.url.startsWith(`chrome-extension://${id}/`));
    if (worker) break;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  assert.ok(worker, "Extension service worker did not start");
  let sequence = 0;
  const pending = new Map();
  async function connect(target) {
    socket = new WebSocket(target.webSocketDebuggerUrl);
    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
    socket.onmessage = event => {
      const response = JSON.parse(event.data);
      if (pending.has(response.id)) {
        const { resolve, reject } = pending.get(response.id);
        pending.delete(response.id);
        if (response.error) reject(new Error(response.error.message)); else resolve(response.result);
      }
    };
  };
  await connect(worker);
  const call = (method, params = {}) => new Promise((resolve, reject) => {
    const requestID = ++sequence;
    pending.set(requestID, { resolve, reject });
    socket.send(JSON.stringify({ id: requestID, method, params }));
  });
  async function verify() {
    let probe;
    for (let attempt = 0; attempt < 200; attempt++) {
      probe = (await call("Runtime.evaluate", { expression: "globalThis.probe", returnByValue: true })).result.value;
      if (probe?.state === "done" || probe?.state === "failed") break;
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    console.log(JSON.stringify(probe));
    assert.equal(probe?.state, "done", "Real extension rejected the synthetic form");
    assert.equal(probe.filled, true);
    assert.equal(probe.valuesMatch, true);
    assert.equal(probe.usernameFilled, true);
    assert.equal(probe.usernameValuesMatch, true);
    assert.equal(probe.disappeared, "noPasswordField");
    assert.deepEqual(probe.nativeCommands, ["find", "credential", "find", "find", "username", "find", "details", "field", "copyField"]);
    assert.equal(probe.browsesWithoutForm, true);
    assert.equal(probe.detailsMasked, true);
    assert.equal(probe.fieldRevealed, true);
    assert.equal(probe.copied, true);
  }
  await verify();
  console.log("PASS: real extension scripting, repeated injection, content messaging and both sign-in steps without submission");
} finally {
  socket?.close();
  processHandle.kill("SIGTERM");
  await new Promise(resolve => processHandle.exitCode !== null ? resolve() : processHandle.once("exit", resolve));
  await new Promise(resolve => server.close(resolve));
  await rm(temporary, { recursive: true, force: true });
}
