import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { webcrypto } from "node:crypto";

const source = await readFile(new URL("../src/background.js", import.meta.url), "utf8");

function setup() {
  const state = { stored: {}, requests: [], sent: [], document: "original-document", activeID: 5,
    url: "https://example.com/login", origin: "https://example.com", canFill: true, credentialWait: null,
    inspectionReason: undefined, injectionError: false, inspectionError: false, mode: "password",
    selectedResult: "ok", selectedUsername: "user", selectedPassword: "synthetic-password", fillResult: { filled: true } };
  let receiver;
  const api = {
    runtime: {
      id: "synthetic-extension", getURL: path => `chrome-extension://synthetic-extension/${path}`,
      onMessage: { addListener: listener => { receiver = listener; } },
      connectNative: name => {
        assert.equal(name, "com.keelocker.browser");
        let onMessage, onDisconnect;
        return {
          onMessage: { addListener: value => { onMessage = value; } },
          onDisconnect: { addListener: value => { onDisconnect = value; } },
          disconnect() { onDisconnect?.(); },
          postMessage(request) {
            state.requests.push(request);
            queueMicrotask(async () => {
              if (request.command === "credential") await state.credentialWait;
              onMessage({ version: 1, id: request.id, result: request.selection ? state.selectedResult : "ok",
                ...(request.command === "find" ? { canViewDetails: !state.oldHost, matches: [{ selection: "synthetic-selection", title: "Synthetic", username: "user" }] } : {}),
                ...(request.command === "username" ? { username: state.selectedUsername } : {}),
                ...(request.command === "credential" ? { credential: { username: state.selectedUsername, password: state.selectedPassword } } : {}),
                ...(["details", "field", "copyField"].includes(request.command) ? { selection: `rotated-${state.requests.length}` } : {}),
                ...(request.command === "details" ? { entry: {title:"Synthetic",fields:[{id:"password",name:"Password",isSensitive:true,canCopy:true}]} } : {}),
                ...(request.command === "field" ? { value: "synthetic-password" } : {}) });
            });
          }
        };
      }
    },
    storage: { local: {
      async get() { return state.stored; }, async set(value) { Object.assign(state.stored, value); },
      async remove(key) { delete state.stored[key]; }
    } },
    tabs: {
      async query() { return [{ id: state.activeID, url: state.url }]; },
      async get() { return { id: 5, url: state.url }; },
      async sendMessage(id, message) {
        assert.equal(id, 5);
        if (message.kind === "inspect") {
          if (state.inspectionError) throw new Error("Synthetic content connection failure");
          return { document: state.document, origin: state.origin, canFill: state.canFill, reason: state.inspectionReason, mode: state.mode };
        }
        state.sent.push(structuredClone(message));
        return state.fillResult;
      }
    },
    scripting: { async executeScript() {
      if (state.injectionError) throw new Error("Synthetic page access failure");
    } },
    windows: {
      async create(options) { state.windowOptions = options; state.windowCreates = (state.windowCreates ?? 0) + 1; return { id: 10 }; },
      async update(id, options) {
        if (state.windowClosed) throw new Error("Closed");
        assert.equal(id, 10);
        state.windowFocus = options.focused;
      }
    }
  };
  vm.runInNewContext(source, { chrome: api, KEELOCKER_HOST: "com.keelocker.browser", crypto: webcrypto,
    URL, Uint8Array, setTimeout, clearTimeout });
  const sender = { id: api.runtime.id, url: api.runtime.getURL("popup.html") };
  async function send(message) {
    const value = await new Promise(resolve => receiver(message, sender, resolve));
    await new Promise(resolve => setImmediate(resolve));
    return JSON.parse(JSON.stringify(value));
  }
  return { state, send, receiver, sender };
}

test("fills only a selected matching document and never returns credentials to the popup", async () => {
  const { state, send } = setup();
  const matches = await send({ kind: "find" });
  assert.equal(matches.matches.length, 1);
  const filled = await send({ kind: "fill", selection: "synthetic-selection" });
  assert.deepEqual(filled, { result: "filled", mode: "password" });
  assert.equal(state.sent[0].credential.password, "synthetic-password");
  assert.equal(state.sent[0].document, "original-document");
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "selectionExpired" });
  assert.deepEqual(Object.keys(state.stored), ["connectionToken"]);
  assert.match(state.stored.connectionToken, /^[a-f0-9]{64}$/);
});

test("same-origin navigation before selection prevents requesting a password", async () => {
  const { state, send } = setup();
  await send({ kind: "find" });
  state.document = "replacement-document";
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "pageChanged" });
  assert.equal(state.requests.filter(item => item.command === "credential").length, 0);
});

test("username-first fills the selected username without requesting a password", async () => {
  const { state, send } = setup();
  state.mode = "username";
  assert.equal((await send({ kind: "find" })).mode, "username");
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "filled", mode: "username" });
  assert.deepEqual(state.sent[0].credential, { username: "user" });
  assert.equal(state.sent[0].mode, "username");
  assert.equal(state.requests.filter(item => item.command === "credential").length, 0);
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "selectionExpired" });
});

test("a changed form step invalidates the selection before requesting a password", async () => {
  for (const mode of ["username", "password"]) {
    const { state, send } = setup();
    state.mode = mode;
    await send({ kind: "find" });
    state.mode = mode === "username" ? "password" : "username";
    assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "pageChanged" });
    assert.equal(state.requests.filter(item => item.command === "credential").length, 0);
    assert.equal(state.sent.length, 0);
  }
});

test("navigation while the native request runs suppresses the credential", async () => {
  const { state, send } = setup();
  await send({ kind: "find" });
  let release;
  state.credentialWait = new Promise(resolve => { release = resolve; });
  const pending = send({ kind: "fill", selection: "synthetic-selection" });
  await new Promise(resolve => setImmediate(resolve));
  state.url = "https://evil.example/";
  release();
  assert.deepEqual(await pending, { result: "pageChanged" });
  assert.equal(state.sent.length, 0);
});

test("tab switching and ordinary HTTP pages fail closed", async () => {
  const { state, send } = setup();
  await send({ kind: "find" });
  state.activeID = 6;
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "pageChanged" });
  state.url = "http://example.com/login";
  assert.deepEqual(await send({ kind: "find" }), { result: "unsupportedPage" });
});

test("distinguishes a disappeared form, native selection failure and a broken content connection", async () => {
  const { state, send } = setup();
  const fill = { kind: "fill", selection: "synthetic-selection" };
  await send({ kind: "find" });
  state.canFill = false;
  state.inspectionReason = "noPasswordField";
  assert.deepEqual(await send(fill), { result: "noPasswordField" });
  assert.equal(state.requests.filter(request => request.command === "credential").length, 0);

  state.canFill = true;
  await send({ kind: "find" });
  state.selectedResult = "stale";
  assert.deepEqual(await send(fill), { result: "vaultSelectionChanged" });
  assert.equal(state.sent.length, 0);

  await send({ kind: "find" });
  state.inspectionError = true;
  assert.deepEqual(await send(fill), { result: "pageInspectionFailed" });
});

test("never sends an empty username to a username step or an empty password to a password step", async () => {
  const { state, send } = setup();
  const fill = { kind: "fill", selection: "synthetic-selection" };
  state.mode = "username";
  state.selectedUsername = "";
  await send({ kind: "find" });
  assert.deepEqual(await send(fill), { result: "missingUsername" });
  state.mode = "password";
  state.selectedPassword = "";
  await send({ kind: "find" });
  assert.deepEqual(await send(fill), { result: "missingPassword" });
  assert.equal(state.sent.length, 0);
});

test("web pages and other extensions cannot invoke native commands", () => {
  const { receiver, sender, state } = setup();
  for (const untrusted of [{ id: "another-extension", url: sender.url },
    { id: sender.id, url: "https://example.com/" }, { id: sender.id, url: "chrome-extension://synthetic-extension/content.js" }]) {
    assert.equal(receiver({ kind: "find" }, untrusted, () => assert.fail("Untrusted response")), false);
  }
  assert.equal(state.requests.length, 0);
});

test("connection uses a compact reusable window and leaves the website alone", async () => {
  const { state, send } = setup();
  assert.deepEqual(await send({ kind: "connect" }), { result: "ok" });
  assert.equal(state.windowOptions.url, "chrome-extension://synthetic-extension/connect.html");
  assert.equal(state.windowOptions.type, "popup");
  assert.equal(state.windowOptions.width, 480);
  assert.equal(state.windowOptions.height, 600);
  assert.deepEqual(await send({ kind: "connect" }), { result: "ok" });
  assert.equal(state.windowCreates, 1);
  assert.equal(state.windowFocus, true);
  state.windowClosed = true;
  assert.deepEqual(await send({ kind: "connect" }), { result: "ok" });
  assert.equal(state.windowCreates, 2);
  assert.equal(state.url, "https://example.com/login");
  assert.equal(state.requests.length, 0, "Opening the window alone must not approve the native connection");
});

test("site matches remain available even when fields are absent or inaccessible", async () => {
  const { state, send } = setup();
  state.injectionError = true;
  assert.equal((await send({ kind: "find" })).fillReason, "pageAccessDenied");
  state.injectionError = false;
  state.inspectionError = true;
  assert.equal((await send({ kind: "find" })).fillReason, "pageInspectionFailed");
  state.inspectionError = false;
  state.canFill = false;
  for (const reason of ["noPasswordField", "multiplePasswordFields", "newPasswordForm", "crossOriginForm"]) {
    state.inspectionReason = reason;
    const found = await send({ kind: "find" });
    assert.equal(found.result, "ok");
    assert.equal(found.matches.length, 1);
    assert.equal(found.canFill, false);
    assert.equal(found.fillReason, reason);
  }
  state.inspectionReason = "untrusted-page-text";
  assert.equal((await send({ kind: "find" })).fillReason, "pageInspectionFailed");
  assert.equal(state.requests.every(request => request.command === "find"), true, "Listing does not read credentials");
  state.canFill = true;
  assert.equal((await send({ kind: "find" })).result, "ok", "The successful path must still request matches");
  assert.equal((await send({ kind: "find" })).canFill, true);
});

test("details without a form rotate native grants while fill stays unavailable", async () => {
  const { state, send } = setup();
  state.canFill = false;
  state.inspectionReason = "noPasswordField";
  await send({ kind: "find" });
  const details = await send({ kind: "details", selection: "synthetic-selection" });
  assert.equal(details.result, "ok");
  assert.equal(details.canFill, false);
  assert.equal(details.entry.fields[0].value, undefined);
  assert.deepEqual(await send({kind:"field", selection:"synthetic-selection", field:"password"}), {result:"ok",value:"synthetic-password"});
  assert.equal(state.requests.at(-1).selection, "rotated-2");
  assert.deepEqual(await send({kind:"copyField", selection:"synthetic-selection",field:"password"}), {result:"copied"});
  assert.equal(state.requests.at(-1).selection, "rotated-3");
  assert.deepEqual(await send({kind:"fill",selection:"synthetic-selection"}), {result:"noPasswordField"});
  assert.equal(state.requests.some(request => request.command === "credential"), false);
  assert.equal(state.sent.length, 0);
});

test("card status follows grant rotation and stops on stale sessions", async () => {
  const { state, send } = setup();
  const selection = "synthetic-selection";
  await send({kind:"find"});
  await send({kind:"details", selection});
  assert.equal((await send({kind:"status", selection})).result, "ok");
  assert.equal(state.requests.at(-1).selection, "rotated-2");
  state.selectedResult = "stale";
  assert.equal((await send({kind:"status", selection})).result, "vaultSelectionChanged");
  assert.equal((await send({kind:"field", selection, field:"password"})).result, "selectionExpired");
});

test("page changes prevent detail reads and connection pages cannot request fields", async () => {
  const { state, send, receiver, sender } = setup();
  await send({kind:"find"});
  state.url = "https://other.example/";
  assert.deepEqual(await send({kind:"details",selection:"synthetic-selection"}), {result:"pageChanged"});
  assert.equal(state.requests.length, 1);
  assert.equal(receiver({kind:"field"}, {...sender,url:"chrome-extension://synthetic-extension/connect.html"}, () => assert.fail()), false);
});

test("older hosts still fill but do not receive the new detail command", async () => {
  const { state, send } = setup();
  state.oldHost = true;
  assert.equal((await send({kind:"find"})).canViewDetails, false);
  assert.deepEqual(await send({kind:"details",selection:"synthetic-selection"}), {result:"invalidRequest"});
  assert.deepEqual(await send({kind:"fill",selection:"synthetic-selection"}), {result:"filled",mode:"password"});
  assert.deepEqual(state.requests.map(request => request.command), ["find","credential"]);
});
