const api = globalThis.browser ?? globalThis.chrome;
const element = id => document.getElementById(id);
const primary = element("primary");
const messages = {
  unavailable: ["Open KeeLocker", "Open KeeLocker and enable Browser integration in Settings. Then try again."],
  locked: ["Unlock your vault", "Unlock the connected vault in KeeLocker, then come back here."],
  noVault: ["Open a vault", "Open a vault in KeeLocker before connecting your browser."],
  busy: ["Your vault is busy", "Finish editing or saving in KeeLocker, then try again."],
  denied: ["Connection cancelled", "Connect again when you are ready to approve it in KeeLocker."],
  unsupportedPage: ["Open a sign-in page", "Use an HTTPS page with one visible password field. Embedded frames and password-change forms are not supported yet."],
  unsupportedOrigin: ["This site is unavailable", "KeeLocker fills HTTPS sites and local development pages."],
  stale: ["Try that again", "The page or vault changed. Refresh the matching logins before filling."],
  invalidRequest: ["Update KeeLocker", "The extension and app could not complete this request. Check that both are up to date."]
};

async function send(kind, extra = {}) {
  return api.runtime.sendMessage({ kind, ...extra }).catch(() => ({ result: "unavailable" }));
}

function showError(result) {
  const [heading, text] = messages[result] ?? messages.stale;
  element("heading").textContent = heading;
  element("status").textContent = text;
  primary.textContent = "Try again";
  primary.hidden = false;
  primary.onclick = refresh;
}

async function connect() {
  if (!location.pathname.endsWith("/connect.html")) {
    await api.tabs.create({ url: api.runtime.getURL("connect.html") });
    window.close();
    return;
  }
  const info = await send("pairingCode");
  if (!info.code) { showError("unavailable"); return; }
  element("pairing").hidden = false;
  element("code").textContent = info.code;
  element("status").textContent = "Approve the matching code in KeeLocker.";
  primary.disabled = true;
  const response = await send("pair");
  primary.disabled = false;
  element("pairing").hidden = true;
  if (response.result === "ok") {
    element("heading").textContent = "Browser connected";
    element("status").textContent = "Return to your sign-in page and open the KeeLocker extension to fill a login.";
    primary.hidden = true;
  } else showError(response.result);
}

async function refresh() {
  primary.hidden = true;
  element("matches").replaceChildren();
  element("pairing").hidden = true;
  const state = await send("status");
  if (state.result === "unpaired") {
    element("heading").textContent = "Your vault, within reach.";
    element("status").textContent = "Connect this browser to KeeLocker to fill logins from your vault.";
    primary.textContent = "Connect to KeeLocker";
    primary.hidden = false;
    primary.onclick = connect;
    if (location.pathname.endsWith("/connect.html")) {
      const info = await send("pairingCode");
      if (info.code) {
        element("pairing").hidden = false;
        element("code").textContent = info.code;
      }
    }
    return;
  }
  element("disconnect").hidden = !["ok", "locked", "busy"].includes(state.result);
  if (state.result !== "ok") { showError(state.result); return; }
  const response = await send("find");
  if (response.result !== "ok") { showError(response.result); return; }
  element("eyebrow").textContent = response.origin;
  element("heading").textContent = "Choose a login";
  element("status").textContent = response.matches.length ? "Fill this page with a login from your vault." : "No matching logins. Add this site's exact address to a login in KeeLocker.";
  for (const match of response.matches) {
    const button = document.createElement("button");
    button.className = "login";
    const initial = document.createElement("span"); initial.className = "initial";
    initial.textContent = (match.title || "K").slice(0, 1).toUpperCase();
    const labels = document.createElement("span"); labels.className = "labels";
    const title = document.createElement("strong"); title.textContent = match.title || "Untitled login";
    const username = document.createElement("small"); username.textContent = match.username || "No username";
    labels.append(title, username);
    const arrow = document.createElement("span"); arrow.className = "arrow"; arrow.textContent = "↗";
    arrow.setAttribute("aria-hidden", "true");
    button.append(initial, labels, arrow);
    button.onclick = async () => {
      for (const item of element("matches").children) item.disabled = true;
      const result = await send("fill", { selection: match.selection });
      element("matches").replaceChildren();
      if (result.result === "filled") {
        element("heading").textContent = "Ready to sign in";
        element("status").textContent = "Your login is filled. Submit the form when you are ready.";
      } else showError(result.result);
    };
    element("matches").append(button);
  }
}

element("disconnect").onclick = async () => { await send("disconnect"); window.close(); };
refresh();
