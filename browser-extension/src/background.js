/* No page can invoke this channel: only our own popup may initiate requests. */
const api = globalThis.browser ?? globalThis.chrome;
const documents = new Map();
let inFlight = false;
let connectionWindowID;
const formReasons = ["noPasswordField", "multiplePasswordFields", "newPasswordForm", "crossOriginForm"];

async function inspectTab(tabId) {
  try { return await api.tabs.sendMessage(tabId, { kind: "inspect" }, { frameId: 0 }); }
  catch { return null; }
}

async function isSelectedTab(selected) {
  const [active] = await api.tabs.query({ active: true, currentWindow: true });
  return active?.id === selected.tabId && active.url === selected.url;
}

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

async function siteContext() {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  const origin = allowedOrigin(tab?.url);
  if (!tab?.id || !origin) return { result: "unsupportedPage" };
  return { result: "ok", tabId: tab.id, url: tab.url, origin };
}

async function context(site) {
  const current = site ?? await siteContext();
  if (current.result !== "ok") return current;
  const { tabId, origin } = current;
  try {
    await api.scripting.executeScript({ target: { tabId, frameIds: [0] }, files: ["content.js"] });
  } catch { return { result: "pageAccessDenied" }; }
  const inspection = await inspectTab(tabId);
  if (inspection?.origin !== origin || typeof inspection.document !== "string") return { result: "pageInspectionFailed" };
  if (!inspection.canFill) {
    return { result: formReasons.includes(inspection.reason) ? inspection.reason : "pageInspectionFailed" };
  }
  if (!["username", "password"].includes(inspection.mode)) return { result: "pageInspectionFailed" };
  return { ...current, document: inspection.document, mode: inspection.mode };
}

async function handle(message) {
  if (message.kind === "connect") {
    if (connectionWindowID !== undefined) {
      try {
        await api.windows.update(connectionWindowID, { focused: true });
        return { result: "ok" };
      } catch { connectionWindowID = undefined; }
    }
    const created = await api.windows.create({ url: api.runtime.getURL("connect.html"),
      type: "popup", width: 480, height: 600 });
    connectionWindowID = created.id;
    return { result: "ok" };
  }
  if (message.kind === "pairingCode") return { result: "ok", code: (await token()).slice(0, 8).toUpperCase() };
  if (message.kind === "pair") return native("pair");
  if (message.kind === "status") {
    if (message.selection !== undefined) {
      const selected = documents.get(message.selection);
      if (!selected || selected.expires <= Date.now()) return { result: "selectionExpired" };
      if (!await isSelectedTab(selected)) return { result: "pageChanged" };
      const response = await native("status", { selection: selected.nativeSelection, origin: selected.origin });
      if (response.result !== "ok") documents.delete(message.selection);
      return { result: response.result === "stale" ? "vaultSelectionChanged" : response.result };
    }
    const response = await native("status");
    if (response.result !== "ok") documents.clear();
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
    try { current = await siteContext(); } catch { return { result: "pageInspectionFailed" }; }
    if (current.result !== "ok") return { result: current.result };
    const response = await native("find", { origin: current.origin });
    if (response.result !== "ok") return { result: response.result };
    const inspection = await context(current);
    if (!await isSelectedTab(current)) return { result: "pageChanged" };
    const matches = Array.isArray(response.matches) ? response.matches.slice(0, 100) : [];
    const canFill = inspection.result === "ok";
    for (const match of matches) documents.set(match.selection, { ...current,
      document: inspection.document, mode: inspection.mode, canFill,
      canViewDetails: response.canViewDetails === true,
      fillReason: canFill ? undefined : inspection.result,
      nativeSelection: match.selection, expires: Date.now() + 30_000 });
    return { result: "ok", origin: current.origin, matches, canFill, canViewDetails: response.canViewDetails === true,
      fillReason: canFill ? undefined : inspection.result, mode: inspection.mode };
  }
  if (["details", "field", "copyField"].includes(message.kind)) {
    const selected = documents.get(message.selection);
    if (!selected || selected.expires <= Date.now()) return { result: "selectionExpired" };
    if (!selected.canViewDetails) return { result: "invalidRequest" };
    if (!await isSelectedTab(selected)) { documents.delete(message.selection); return { result: "pageChanged" }; }
    const response = await native(message.kind, { origin: selected.origin, selection: selected.nativeSelection,
      ...(message.kind !== "details" ? { field: message.field } : {}) });
    try {
      if (response.result !== "ok") {
        documents.delete(message.selection);
        return { result: response.result === "stale" ? "vaultSelectionChanged" : response.result };
      }
      if (!await isSelectedTab(selected)) { documents.delete(message.selection); return { result: "pageChanged" }; }
      if (selected.expires <= Date.now()) { documents.delete(message.selection); return { result: "selectionExpired" }; }
      if (typeof response.selection !== "string") { documents.delete(message.selection); return { result: "invalidRequest" }; }
      selected.nativeSelection = response.selection;
      if (message.kind === "details") {
        if (typeof response.entry?.title !== "string" || !Array.isArray(response.entry.fields)) return { result: "invalidRequest" };
        return { result: "ok", entry: response.entry, canFill: selected.canFill, fillReason: selected.fillReason, expires: selected.expires };
      }
      if (message.kind === "field") {
        if (typeof response.value !== "string") return { result: "invalidRequest" };
        return { result: "ok", value: response.value, expiresAt: response.expiresAt };
      }
      return { result: "copied" };
    } finally {
      response.entry = null;
      response.value = null;
    }
  }
  if (message.kind === "fill") {
    const selected = documents.get(message.selection);
    documents.delete(message.selection);
    if (!selected || selected.expires <= Date.now()) return { result: "selectionExpired" };
    if (!selected.canFill) return { result: selected.fillReason ?? "noPasswordField" };
    if (!await isSelectedTab(selected)) return { result: "pageChanged" };
    const before = await inspectTab(selected.tabId);
    if (!before) return { result: "pageInspectionFailed" };
    if (before.document !== selected.document || before.origin !== selected.origin) return { result: "pageChanged" };
    if (!before.canFill && formReasons.includes(before.reason)) return { result: before.reason };
    if (!before.canFill || before.mode !== selected.mode) return { result: "pageChanged" };
    const response = await native(selected.mode === "username" ? "username" : "credential", { origin: selected.origin, selection: selected.nativeSelection });
    if (response.result === "stale") return { result: "vaultSelectionChanged" };
    if (response.result !== "ok") return { result: response.result };
    try {
      const credential = selected.mode === "username" ? { username: response.username } : response.credential;
      if (typeof credential?.username !== "string" ||
          (selected.mode === "password" && typeof credential.password !== "string")) return { result: "invalidRequest" };
      if (selected.mode === "username" && !credential.username) return { result: "missingUsername" };
      if (selected.mode === "password" && !credential.password) return { result: "missingPassword" };
      if (!await isSelectedTab(selected)) return { result: "pageChanged" };
      let result;
      try {
        result = await api.tabs.sendMessage(selected.tabId, { kind: "fill", origin: selected.origin,
          document: selected.document, url: selected.url, mode: selected.mode, credential }, { frameId: 0 });
      } catch { return { result: "pageInspectionFailed" }; }
      if (result?.filled) return { result: "filled", mode: selected.mode };
      const fillReasons = [...formReasons, "pageChanged", "fieldsNotFilled", "invalidRequest"];
      return { result: fillReasons.includes(result?.reason) ? result.reason : "pageInspectionFailed" };
    } finally {
      // The popup only receives the outcome, never a credential object.
      response.credential = null;
      response.username = null;
      documents.clear();
    }
  }
  return { result: "invalidRequest" };
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  const ownPage = ["popup.html", "connect.html"].some(page => sender.url === api.runtime.getURL(page));
  if (sender.id !== api.runtime.id || !ownPage) return false;
  if (sender.url === api.runtime.getURL("connect.html") &&
      (!["status", "pairingCode", "pair"].includes(message.kind) || message.selection !== undefined)) return false;
  if (inFlight) { sendResponse({ result: "busy" }); return false; }
  inFlight = true;
  handle(message).then(sendResponse, () => sendResponse({ result: "unexpectedFailure" })).finally(() => { inFlight = false; });
  return true;
});
