const api = globalThis.browser ?? globalThis.chrome;
const element = id => document.getElementById(id);
let connecting = false;

async function send(kind) {
  try { return await api.runtime.sendMessage({ kind }); }
  catch { return { result: "unavailable" }; }
}

function connected() {
  element("heading").textContent = "Browser connected";
  element("status").textContent = "Return to your sign-in page and open KeeLocker from the toolbar to fill a login.";
  element("pairing").hidden = true;
  element("waiting").hidden = true;
  element("code").textContent = "";
  element("primary").textContent = "Done";
  element("primary").hidden = false;
  element("primary").onclick = () => window.close();
}

function showMessage(result) {
  const messages = {
    unavailable: ["Open KeeLocker", "Open the app on this Mac and enable Browser integration in Settings, then try again."],
    noVault: ["Open a vault", "Open a vault in KeeLocker, then try connecting again."],
    locked: ["Unlock your vault", "Unlock a vault in KeeLocker, then try connecting again."],
    denied: ["Connection cancelled", "Nothing was connected. Try again when you are ready to approve in KeeLocker."],
    busy: ["KeeLocker is busy", "Finish the current action in the app, then try again."],
    stale: ["Connection changed", "Check that the intended vault is open in KeeLocker, then try again."],
    invalidRequest: ["Update KeeLocker", "Check that the app and browser extension are both up to date."]
  };
  const [heading, description] = Object.hasOwn(messages, result) ? messages[result] : messages.unavailable;
  element("heading").textContent = heading;
  element("status").textContent = description;
  element("pairing").hidden = true;
  element("waiting").hidden = true;
  element("code").textContent = "";
  element("primary").textContent = "Try again";
  element("primary").hidden = false;
  element("primary").onclick = connect;
}

async function connect() {
  if (connecting) return;
  connecting = true;
  element("primary").hidden = true;
  element("pairing").hidden = true;
  element("waiting").hidden = true;
  element("heading").textContent = "Connecting to KeeLocker";
  element("status").textContent = "Checking the app on this Mac…";
  try {
    const state = await send("status");
    if (["ok", "locked"].includes(state.result)) { connected(); return; }
    if (state.result !== "unpaired") { showMessage(state.result); return; }
    const info = await send("pairingCode");
    if (info.result !== "ok" || !/^[A-F0-9]{8}$/.test(info.code)) { showMessage("invalidRequest"); return; }
    element("heading").textContent = "Approve in KeeLocker";
    element("status").textContent = "Compare this code with the connection request in the app.";
    element("code").textContent = `${info.code.slice(0, 4)} ${info.code.slice(4)}`;
    element("pairing").hidden = false;
    element("waiting").hidden = false;
    // Let the code paint before the native approval dialog takes focus.
    await new Promise(resolve => setTimeout(resolve, 0));
    const response = await send("pair");
    if (response.result === "ok") connected();
    else showMessage(response.result);
  } finally { connecting = false; }
}

connect();
