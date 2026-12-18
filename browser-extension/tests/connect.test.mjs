import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../src/connect.js", import.meta.url), "utf8");

function setup({ status = "unpaired", code = "A1B2C3D4", result = "ok", pending = false } = {}) {
  const elements = Object.fromEntries(["heading", "status", "pairing", "waiting", "code", "primary"]
    .map(id => [id, { textContent: "", hidden: true, onclick: null }]));
  const state = { status, code, result, commands: [], closed: false };
  let release;
  const wait = pending ? new Promise(resolve => { release = resolve; }) : Promise.resolve();
  const context = vm.createContext({
    document: { getElementById: id => elements[id] }, setTimeout,
    window: { close() { state.closed = true; } },
    chrome: { runtime: { async sendMessage({ kind }) {
      state.commands.push(kind);
      if (kind === "status") return { result: state.status };
      if (kind === "pairingCode") return { result: "ok", code: state.code };
      assert.equal(kind, "pair", "Connection UI must never request entries or passwords");
      assert.equal(elements.code.textContent, "A1B2 C3D4");
      assert.equal(elements.pairing.hidden, false, "Show the code before requesting native approval");
      await wait;
      return { result: state.result };
    } } }
  });
  vm.runInContext(source, context);
  return { elements, state, release, context };
}

async function until(predicate) {
  for (let attempt = 0; attempt < 50 && !predicate(); attempt++) {
    await new Promise(resolve => setTimeout(resolve, 2));
  }
  assert.ok(predicate(), "Connection did not reach the expected state");
}

test("starts one approval automatically, keeps the code visible and finishes without inspecting a website", async () => {
  const { elements, state, release, context } = setup({ pending: true });
  await until(() => state.commands.includes("pair"));
  assert.equal(elements.heading.textContent, "Approve in KeeLocker");
  assert.equal(elements.primary.hidden, true);
  assert.equal(elements.waiting.hidden, false);
  await vm.runInContext("connect()", context);
  assert.deepEqual(state.commands, ["status", "pairingCode", "pair"]);
  release();
  await until(() => elements.primary.textContent === "Done");
  assert.equal(elements.heading.textContent, "Browser connected");
  assert.equal(elements.pairing.hidden, true);
  assert.equal(elements.code.textContent, "");
  assert.equal(state.closed, false);
  elements.primary.onclick();
  assert.equal(state.closed, true);
});

test("cancellation clears the code and allows an explicit retry", async () => {
  const { elements, state } = setup({ result: "denied" });
  await until(() => elements.primary.textContent === "Try again");
  assert.equal(elements.heading.textContent, "Connection cancelled");
  assert.equal(elements.code.textContent, "");
  assert.equal(elements.waiting.hidden, true);
  state.result = "ok";
  await elements.primary.onclick();
  assert.equal(elements.heading.textContent, "Browser connected");
  assert.equal(state.commands.filter(command => command === "pair").length, 2);
});

test("an unavailable app offers retry and an existing connection needs no pairing", async () => {
  const { elements, state } = setup({ status: "unavailable" });
  await until(() => elements.primary.textContent === "Try again");
  assert.equal(elements.heading.textContent, "Open KeeLocker");
  assert.deepEqual(state.commands, ["status"]);
  state.status = "locked";
  await elements.primary.onclick();
  assert.equal(elements.heading.textContent, "Browser connected");
  assert.deepEqual(state.commands, ["status", "status"]);
});

test("a vault locked before approval requires an unlock and a retry", async () => {
  const { elements } = setup({ result: "locked" });
  await until(() => elements.primary.textContent === "Try again");
  assert.equal(elements.heading.textContent, "Unlock your vault");
  assert.equal(elements.code.textContent, "");
});

test("invalid code cannot start native pairing", async () => {
  const { elements, state } = setup({ code: "not-a-code" });
  await until(() => elements.primary.textContent === "Try again");
  assert.equal(elements.heading.textContent, "Update KeeLocker");
  assert.deepEqual(state.commands, ["status", "pairingCode"]);
});
