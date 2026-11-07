/* No page can invoke this channel: only our own popup may initiate requests. */
const api = globalThis.browser ?? globalThis.chrome;
const documents = new Map();
let inFlight = false;

if (api.storage.local.setAccessLevel) {
  api.storage.local.setAccessLevel({ accessLevel: "TRUSTED_CONTEXTS" }).catch(() => {});
}

function allowedOrigin(text) {
  try {
    const url = new URL(text);
    if (url.username || url.password) return null;
    if (url.protocol === "https:" || (url.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname))) {
      return url.origin;
    }
  } catch { /* Invalid or privileged tab. */ }
  return null;
}

async function token() {
  const stored = (await api.storage.local.get("connectionToken")).connectionToken;
  if (typeof stored === "string" && /^[a-f0-9]{64}$/.test(stored)) return stored;
  const value = [...crypto.getRandomValues(new Uint8Array(32))].map(x => x.toString(16).padStart(2, "0")).join("");
  await api.storage.local.set({ connectionToken: value });
  return value;
}

async function native(command, extra = {}) {
  const request = { version: 1, id: crypto.randomUUID(), command, token: await token(), ...extra };
  const response = await new Promise(resolve => {
    let port;
    let finished = false;
    const finish = value => {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      try { port?.disconnect(); } catch { /* Already closed. */ }
      resolve(value);
    };
    const timer = setTimeout(() => finish({ result: "unavailable" }), command === "pair" ? 65_000 : 15_000);
    try {
      port = api.runtime.connectNative(KEELOCKER_HOST);
      port.onMessage.addListener(finish);
      port.onDisconnect.addListener(() => {
        void api.runtime.lastError;
        finish({ result: "unavailable" });
      });
      port.postMessage(request);
    } catch { finish({ result: "unavailable" }); }
  });
  if (response.result === "unavailable" && response.version == null) return response;
  if (response?.version !== 1 || response.id?.toLowerCase() !== request.id.toLowerCase()) return { result: "invalidRequest" };
  return response;
}

async function context() {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  const origin = allowedOrigin(tab?.url);
  if (!tab?.id || !origin) return null;
  await api.scripting.executeScript({ target: { tabId: tab.id, frameIds: [0] }, files: ["content.js"] });
  const document = await api.tabs.sendMessage(tab.id, { kind: "inspect" }, { frameId: 0 });
  if (document?.origin !== origin || typeof document.document !== "string" || !document.canFill) return null;
  return { tabId: tab.id, url: tab.url, origin, document: document.document };
}

async function handle(message) {
  if (message.kind === "pairingCode") return { result: "ok", code: (await token()).slice(0, 8).toUpperCase() };
  if (message.kind === "pair") return native("pair");
  if (message.kind === "status") {
    const response = await native("status");
    return { result: response.result };
  }
  if (message.kind === "disconnect") {
    documents.clear();
    const response = await native("disconnect");
    await api.storage.local.remove("connectionToken");
    return { result: response.result };
  }
  if (message.kind === "find") {
    documents.clear();
    let current;
    try { current = await context(); } catch { return { result: "unsupportedPage" }; }
    if (!current) return { result: "unsupportedPage" };
    const response = await native("find", { origin: current.origin });
    if (response.result !== "ok") return { result: response.result };
    const matches = Array.isArray(response.matches) ? response.matches.slice(0, 100) : [];
    for (const match of matches) documents.set(match.selection, { ...current, expires: Date.now() + 30_000 });
    return { result: "ok", origin: current.origin, matches };
  }
  if (message.kind === "fill") {
    const selected = documents.get(message.selection);
    documents.delete(message.selection);
    if (!selected || selected.expires < Date.now()) return { result: "stale" };
    const [active] = await api.tabs.query({ active: true, currentWindow: true });
    const tab = await api.tabs.get(selected.tabId);
    if (active?.id !== selected.tabId || tab.url !== selected.url) return { result: "stale" };
    const before = await api.tabs.sendMessage(tab.id, { kind: "inspect" }, { frameId: 0 });
    if (before?.document !== selected.document || before.origin !== selected.origin || !before.canFill) return { result: "stale" };
    const response = await native("credential", { origin: selected.origin, selection: message.selection });
    if (response.result !== "ok") return { result: response.result };
    try {
      const [nowActive] = await api.tabs.query({ active: true, currentWindow: true });
      const now = await api.tabs.get(selected.tabId);
      if (nowActive?.id !== selected.tabId || now.url !== selected.url) return { result: "stale" };
      const result = await api.tabs.sendMessage(selected.tabId, { kind: "fill", origin: selected.origin,
        document: selected.document, credential: response.credential }, { frameId: 0 });
      return { result: result?.filled ? "filled" : "stale" };
    } finally {
      // The popup only receives the outcome, never a credential object.
      response.credential = null;
      documents.clear();
    }
  }
  return { result: "invalidRequest" };
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  const ownPage = ["popup.html", "connect.html"].some(page => sender.url === api.runtime.getURL(page));
  if (sender.id !== api.runtime.id || !ownPage) return false;
  if (inFlight) { sendResponse({ result: "busy" }); return false; }
  inFlight = true;
  handle(message).then(sendResponse, () => sendResponse({ result: "stale" })).finally(() => { inFlight = false; });
  return true;
});
