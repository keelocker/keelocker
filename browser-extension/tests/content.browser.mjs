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
const popupIcons = new Map(await Promise.all([32, 64].map(async size => {
  const file = `icons/keelocker-${size}.png`;
  return [`/${file}`, await readFile(new URL(`../src/${file}`, import.meta.url))];
})));
const server = createServer((request, response) => {
  const icon = popupIcons.get(request.url);
  response.setHeader("Content-Type", icon ? "image/png" : "text/html");
  response.end(icon ?? fixture);
});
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
  const fill = { kind: "fill", mode: "password", origin, url: `${origin}/`, document: inspected.document, credential: { username: "synthetic-user", password: "synthetic-password" } };
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(fill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), true);
  assert.equal(await evaluate('document.querySelector("input").value === "synthetic-user" && document.querySelector("input[type=password]").value === "synthetic-password"'), true);
  const sendFill = request => evaluate(`new Promise(resolve => receive(${JSON.stringify(request)}, {id:"synthetic-extension"}, resolve))`, executionContextId);
  // Simulate a controlled form rendering its previous password state during the username update.
  await evaluate(`{
    const user = document.querySelector('input[autocomplete=username]');
    const pass = document.querySelector('input[type=password]');
    user.value = ''; pass.value = '';
    user.addEventListener('input', () => {
      pass.value = '';
      queueMicrotask(() => {
        const replacement = pass.cloneNode();
        replacement.addEventListener('input', () => { document.body.dataset.passwordNotified = String(replacement.value === 'synthetic-password'); });
        pass.replaceWith(replacement);
      });
    }, {once:true});
  }`);
  assert.equal((await sendFill(fill)).filled, true);
  assert.equal(await evaluate(`document.querySelector('input[autocomplete=username]').value === 'synthetic-user' &&
    document.querySelector('input[type=password]').value === 'synthetic-password' &&
    document.body.dataset.passwordNotified === 'true' && document.getElementById('result').textContent === ''`), true,
    "One selection must fill both fields and notify the live password input after a render");
  await evaluate(`{
    const user = document.querySelector('input[autocomplete=username]');
    const pass = document.querySelector('input[type=password]');
    pass.value = '';
    user.addEventListener('input', () => { document.body.dataset.userNotifiedAgain = 'true'; }, {once:true});
    pass.addEventListener('input', () => queueMicrotask(() => { pass.value = ''; }), {once:true});
  }`);
  assert.deepEqual(await sendFill(fill), { filled: false, reason: "fieldsNotFilled" });
  assert.equal(await evaluate('document.body.dataset.userNotifiedAgain === undefined'), true, "An unchanged username must not trigger another render");
  await evaluate(`{
    const user = document.querySelector('input[autocomplete=username]');
    user.value = '';
    user.addEventListener('input', () => queueMicrotask(() => { user.form.action = 'https://other.example/submit'; }), {once:true});
  }`);
  assert.deepEqual(await sendFill(fill), { filled: false, reason: "crossOriginForm" });
  assert.equal(await evaluate('document.querySelector("input[type=password]").value === ""'), true, "A changed destination must not receive the password");
  await evaluate('document.querySelector("form").action = location.href');
  await evaluate(`{
    const user = document.querySelector('input[autocomplete=username]');
    user.value = '';
    user.addEventListener('input', () => history.pushState(null, '', '/changed'), {once:true});
  }`);
  assert.deepEqual(await sendFill(fill), { filled: false, reason: "pageChanged" });
  assert.equal(await evaluate('document.querySelector("input[type=password]").value === ""'), true, "Same-document navigation must stop before writing the password");
  await evaluate("history.replaceState(null, '', '/')");
  assert.equal(await evaluate('typeof globalThis.__keeLockerDocument'), "undefined", "Document binding must stay in the isolated world");
  fill.document = "old-document";
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(fill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), false);
  await evaluate(`document.querySelector('input[type=password]').setAttribute('aria-hidden', 'true');
    document.querySelector('input[type=password]').tabIndex = -1;
    document.querySelector('input[type=password]').style.cssText = 'position:absolute;left:-9999px;';
    document.querySelector('input').autocomplete = 'username webauthn';`);
  const hidden = await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId);
  assert.equal(hidden.canFill, true);
  assert.equal(hidden.mode, "username");
  fill.document = inspected.document;
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(fill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), false, "A password-step selection cannot fill the username step");
  await evaluate('document.querySelector("input").value = ""; document.querySelector("input[type=password]").value = "hidden-sentinel"; document.querySelector("input").autocomplete = "username webauthn"');
  const usernameFill = { kind: "fill", mode: "username", origin, url: `${origin}/`, document: inspected.document, credential: { username: "synthetic-user" } };
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(usernameFill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), true);
  assert.equal(await evaluate('document.querySelector("input").value === "synthetic-user" && document.querySelector("input[type=password]").value === "hidden-sentinel" && document.getElementById("result").textContent === ""'), true);
  await evaluate('document.querySelector("input").autocomplete = "email"');
  assert.equal((await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId)).reason, "noPasswordField", "Generic email and search fields are not login steps");
  await evaluate('document.querySelector("input").autocomplete = "username"; document.querySelector("form").action = "https://other.example/submit"');
  assert.equal((await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId)).reason, "crossOriginForm");
  await evaluate('document.querySelector("input[type=password]").removeAttribute("aria-hidden"); document.querySelector("input[type=password]").removeAttribute("style"); document.querySelector("input[type=password]").removeAttribute("tabindex"); document.querySelector("form").action = "https://other.example/submit"');
  const crossOrigin = await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId);
  assert.equal(crossOrigin.canFill, false);
  assert.equal(crossOrigin.reason, "crossOriginForm");
  const inspectForm = () => evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId);
  await evaluate(`document.querySelector("form").insertAdjacentHTML("beforeend", '<input type="hidden" name="action">')`);
  assert.equal((await inspectForm()).reason, "crossOriginForm", "Named controls cannot override the action check");
  await evaluate(`document.querySelector("[name=action]").remove();
    document.querySelector("form").action = location.href;
    document.querySelector("button").setAttribute("formaction", "https://other.example/")`);
  assert.equal((await inspectForm()).reason, "crossOriginForm", "Submit overrides count as form destinations");
  await evaluate(`document.querySelector("button").removeAttribute("formaction");
    document.querySelector("form").id = "login";
    document.querySelector("form").insertAdjacentHTML("afterend", '<input form="login" hidden autocomplete="new-password">')`);
  assert.equal((await inspectForm()).reason, "newPasswordForm");
  await evaluate('document.querySelector("[form=login]").remove()');
  await evaluate('document.querySelector("form").action = location.href');
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(usernameFill)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), false, "A username-step selection cannot fill the password step");
  await evaluate('document.querySelector("input").value = "already-typed"');
  const passwordOnly = { ...fill, credential: { username: "", password: "synthetic-password" } };
  assert.equal(await evaluate(`new Promise(resolve => receive(${JSON.stringify(passwordOnly)}, {id:"synthetic-extension"}, result => resolve(result.filled)))`, executionContextId), true);
  assert.equal(await evaluate('document.querySelector("input").value'), "already-typed", "A password-only entry must not clear the existing username");
  await evaluate('document.querySelector("form").action = location.href; document.querySelector("input[type=password]").autocomplete = "new-password"');
  assert.equal((await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId)).reason, "newPasswordForm");
  await evaluate('document.querySelector("input[type=password]").autocomplete = "current-password"; document.querySelector("form").insertAdjacentHTML("beforeend", \'<input type="password">\')');
  assert.equal((await evaluate('new Promise(resolve => receive({kind:"inspect"}, {id:"synthetic-extension"}, resolve))', executionContextId)).reason, "multiplePasswordFields");
  console.log("PASS: real Chromium DOM fill, username-first step, hidden-password preservation, document/step binding and cross-origin rejection");

  // Exercise browsing, protected fields and explicit filling in the real popup markup.
  const popup = await readFile(new URL("../src/popup.html", import.meta.url), "utf8");
  const css = await readFile(new URL("../src/popup.css", import.meta.url), "utf8");
  const popupJS = await readFile(new URL("../src/popup.js", import.meta.url), "utf8");
  await call("Page.setDocumentContent", { frameId: tree.frameTree.frame.id,
    html: popup.replace('<link rel="stylesheet" href="popup.css">', `<style>${css}</style>`).replace('<script src="popup.js"></script>', "") });
  await evaluate(`globalThis.popupFind = { result:"ok",origin:location.origin,canFill:false,canViewDetails:true,fillReason:"noPasswordField",
      matches:[{selection:"synthetic",title:"Synthetic account",username:"synthetic-user"}] };
    globalThis.popupRequests = [];
    globalThis.compact = false;
    globalThis.popupAuth = "ok";
    globalThis.chrome = { runtime: { sendMessage: async ({kind,field}) => {
      popupRequests.push({kind,field});
      if(kind === "status") return {result:popupAuth};
      if(kind === "find") return popupFind;
      if(kind === "details") return {result:"ok",canFill:popupFind.canFill,expires:Date.now()+30000,entry:{title:"Synthetic account",fields:[
        {id:"username",name:"Username",value:"synthetic-user",isSensitive:false,canCopy:true},
        {id:"password",name:"Password",isSensitive:true,canCopy:true},
        {id:"website",name:"Website",value:popupFind.origin,canCopy:true},
        {id:"group",name:"Group",value:"Personal",canCopy:true},
        {id:"modified",name:"Modified",value:"2026-08-23T12:34:56Z",canCopy:true},
        {id:"custom-0",name:"Private PIN",isSensitive:true,canCopy:true},
        {id:"notes",name:"Notes",value:"Synthetic note with whitespace.\\nSecond line.",canCopy:true}
      ].filter(field => !compact || !["custom-0","notes"].includes(field.id))}};
      if(kind === "field") return {result:"ok",value:field === "password" ? "synthetic-browser-secret" : "synthetic-pin"};
      if(kind === "copyField") return {result:"copied"};
      if(kind === "fill") return {result:"filled",mode:"password"};
      throw new Error("Unexpected popup action");
    } } }; ${popupJS}`);
  const popupState = () => evaluate(`({ heading: document.getElementById("heading").textContent,
    hidden: document.getElementById("primary").hidden, matches: document.getElementById("matches").childElementCount })`);
  assert.deepEqual(await popupState(), { heading: "Logins for this site", hidden: true, matches: 1 });
  assert.equal(await evaluate('document.querySelector(".login-fill") === null && !popupRequests.some(request => ["details","credential","field"].includes(request.kind))'), true);
  await evaluate('document.querySelector(".login-open").click(); window.dispatchEvent(new Event("blur")); void 0');
  assert.equal(await evaluate('document.getElementById("details").childElementCount'), 0);
  await evaluate('refresh()');
  await evaluate('document.querySelector(".login-open").onclick()');
  assert.deepEqual(await popupState(), { heading: "Synthetic account", hidden: true, matches: 0 });
  assert.equal(await evaluate('!document.getElementById("details").hidden && !document.body.textContent.includes("synthetic-browser-secret")'), true);
  assert.equal(await evaluate('document.querySelectorAll(".entry-field").length'), 7);
  assert.equal(await evaluate('!document.querySelector("details").open && document.querySelector("details .field-value").textContent === "Personal"'), true);
  await evaluate('document.querySelector("summary").click()');
  assert.equal(await evaluate('document.querySelector("details").open'), true);
  await evaluate('document.querySelector("summary").click()');
  const cardHeight = await evaluate("document.body.offsetHeight");
  await evaluate('document.querySelector(\'[aria-label="Copy Password"]\').onclick()');
  assert.equal(await evaluate('document.body.offsetHeight'), cardHeight);
  assert.equal(await evaluate('document.querySelector(".copied use").getAttribute("href")'), "#check");
  assert.equal(await evaluate('document.getElementById("feedback").textContent === "Password copied." && !document.body.textContent.includes("synthetic-browser-secret")'), true);
  await evaluate('document.querySelector(\'[aria-label="Show Password"]\').onclick()');
  assert.equal(await evaluate('document.body.textContent.includes("synthetic-browser-secret")'), true);
  await evaluate('document.querySelector(\'[aria-label="Hide Password"]\').onclick()');
  assert.equal(await evaluate('document.body.textContent.includes("synthetic-browser-secret")'), false);
  assert.equal(await evaluate('popupRequests.some(request => request.kind === "fill")'), false, "Viewing fields never fills a website");
  await evaluate('document.getElementById("back").onclick()');
  await evaluate('popupFind.canFill = true; refresh()');
  assert.equal(await evaluate('document.querySelector(".login-fill").textContent'), "Fill");
  await evaluate('document.querySelector(".login-open").onclick()');
  assert.equal(await evaluate('document.getElementById("primary").textContent'), "Fill login");
  await evaluate('document.getElementById("primary").onclick()');
  assert.equal((await popupState()).heading, "Ready to sign in");
  assert.equal(await evaluate('popupRequests.filter(request => request.kind === "fill").length'), 1);
  await evaluate('refresh()');
  await evaluate('document.querySelector(".login-open").onclick()');
  await evaluate('document.querySelector(\'[aria-label="Show Password"]\').onclick()');
  await evaluate('popupAuth = "locked"; new Promise(resolve => setTimeout(resolve, 1200))');
  assert.equal((await popupState()).heading, "Unlock your vault");
  assert.equal(await evaluate('document.getElementById("details").childElementCount === 0 && !document.body.textContent.includes("synthetic-browser-secret")'), true);
  // Capture only synthetic, masked values at the popup's intrinsic height.
  await call("Emulation.setDeviceMetricsOverride", { width: 360, height: 600, deviceScaleFactor: 2, mobile: false });
  await evaluate('document.querySelector(".mark").decode()');
  const capture = async (name, theme) => {
    await call("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: theme }] });
    const height = await evaluate("document.body.offsetHeight");
    assert.ok(height <= 600 && await evaluate("document.documentElement.scrollWidth === 360"));
    const screenshot = await call("Page.captureScreenshot", { format: "png", clip: { x:0, y:0, width:360, height, scale:1 } });
    const imagePath = path.join(tmpdir(), `keelocker-popup-${name}-${theme}.png`);
    await writeFile(imagePath, Buffer.from(screenshot.data, "base64"));
    console.log(`Popup screenshot: ${imagePath}`);
  };
  await capture("locked", "light");
  await evaluate(`popupAuth = "ok"; popupFind.origin = "https://example.org";
    popupFind.matches.push({selection:"second", title:"Work", username:"dev@example.org"});
    refresh()`);
  for (const theme of ["light", "dark"]) {
    await evaluate("document.activeElement.blur()");
    await capture("list", theme);
    await evaluate('document.querySelector(".login-open").click()');
    await capture("card", theme);
    await evaluate('document.getElementById("back").onclick()');
  }
  await evaluate('document.querySelectorAll(".login-open")[1].onclick()');
  await evaluate('document.getElementById("back").onclick()');
  assert.equal(await evaluate('document.activeElement === document.querySelectorAll(".login-open")[1]'), true);
  await evaluate('document.activeElement.blur()');
  await evaluate('compact = true; popupFind.canFill = false; refresh()');
  await evaluate('document.querySelector(".login-open").onclick()');
  await capture("no-form", "light");
  await evaluate('document.querySelector(\'[aria-label="Copy Password"]\').onclick()');
  await capture("copied", "dark");
  await evaluate('document.getElementById("connection").click()');
  assert.equal(await evaluate('document.getElementById("session").matches(":popover-open")'), true);
  await capture("session", "light");
  await evaluate('document.getElementById("connection").click()');
  await evaluate('popupFind.canFill = true; popupFind.mode = "username"; refresh()');
  await evaluate('document.querySelector(".login-open").onclick()');
  assert.equal(await evaluate('document.getElementById("primary").textContent'), "Fill username");
  await evaluate('document.querySelector(".field-value").textContent = "x".repeat(500)');
  assert.equal(await evaluate('document.getElementById("details").scrollWidth === document.getElementById("details").clientWidth && document.getElementById("primary").getBoundingClientRect().bottom <= 600'), true);
  await evaluate('popupFind.matches = []; refresh()');
  await capture("empty", "dark");
  await evaluate('popupAuth = "unpaired"; refresh()');
  assert.equal(await evaluate('document.getElementById("connection").hidden'), true);
  await capture("unpaired", "light");
  await evaluate('clearDetails()');
} finally {
  socket?.close();
  processHandle.kill("SIGTERM");
  await new Promise(resolve => processHandle.exitCode !== null ? resolve() : processHandle.once("exit", resolve));
  await new Promise(resolve => server.close(resolve));
  await rm(profile, { recursive: true, force: true });
}
