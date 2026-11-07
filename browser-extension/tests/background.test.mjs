import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { webcrypto } from "node:crypto";

const source = await readFile(new URL("../src/background.js", import.meta.url), "utf8");

function setup() {
  const state = { stored: {}, requests: [], sent: [], document: "original-document", activeID: 5,
    url: "https://example.com/login", origin: "https://example.com", canFill: true, credentialWait: null };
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
              onMessage({ version: 1, id: request.id, result: "ok",
                ...(request.command === "find" ? { matches: [{ selection: "synthetic-selection", title: "Synthetic", username: "user" }] } : {}),
                ...(request.command === "credential" ? { credential: { username: "user", password: "synthetic-password" } } : {}) });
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
        if (message.kind === "inspect") return { document: state.document, origin: state.origin, canFill: state.canFill };
        state.sent.push(structuredClone(message));
        return { filled: true };
      }
    },
    scripting: { async executeScript() {} }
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
  assert.deepEqual(filled, { result: "filled" });
  assert.equal(state.sent[0].credential.password, "synthetic-password");
  assert.equal(state.sent[0].document, "original-document");
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "stale" });
  assert.deepEqual(Object.keys(state.stored), ["connectionToken"]);
  assert.match(state.stored.connectionToken, /^[a-f0-9]{64}$/);
});

test("same-origin navigation before selection prevents requesting a password", async () => {
  const { state, send } = setup();
  await send({ kind: "find" });
  state.document = "replacement-document";
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "stale" });
  assert.equal(state.requests.filter(item => item.command === "credential").length, 0);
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
  assert.deepEqual(await pending, { result: "stale" });
  assert.equal(state.sent.length, 0);
});

test("tab switching and ordinary HTTP pages fail closed", async () => {
  const { state, send } = setup();
  await send({ kind: "find" });
  state.activeID = 6;
  assert.deepEqual(await send({ kind: "fill", selection: "synthetic-selection" }), { result: "stale" });
  state.url = "http://example.com/login";
  assert.deepEqual(await send({ kind: "find" }), { result: "unsupportedPage" });
});

test("web pages and other extensions cannot invoke native commands", () => {
  const { receiver, sender, state } = setup();
  for (const untrusted of [{ id: "another-extension", url: sender.url },
    { id: sender.id, url: "https://example.com/" }, { id: sender.id, url: "chrome-extension://synthetic-extension/content.js" }]) {
    assert.equal(receiver({ kind: "find" }, untrusted, () => assert.fail("Untrusted response")), false);
  }
  assert.equal(state.requests.length, 0);
});
