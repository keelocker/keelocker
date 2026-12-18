const api = globalThis.browser ?? globalThis.chrome;
const element = id => document.getElementById(id);
const primary = element("primary");
const main = document.querySelector("main");
let viewGeneration = 0;
let detailTimers = [];
let detailPoll;
let fieldBusy = false;
const metadata = new Set(["group", "created", "modified", "history", "attachments"]);

function icon(name) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(svg.namespaceURI, "use");
  use.setAttribute("href", "#" + name);
  svg.append(use);
  return svg;
}

function setAction(button, symbol, label) {
  button.replaceChildren(icon(symbol));
  button.title = label;
  button.setAttribute("aria-label", label);
}

function monogram(title) {
  return (Array.from(title.trim())[0] || "K").toUpperCase();
}

function connectionState(state) {
  const label = { ok: "Connected", locked: "Locked", busy: "Busy" }[state];
  if (!label && element("session").matches(":popover-open")) element("session").hidePopover();
  element("connection").hidden = !label;
  element("connection").dataset.state = state;
  element("connection-label").textContent = label || "";
}

const messages = {
  unavailable: ["Open KeeLocker", "Open KeeLocker and enable Browser integration in Settings. Then try again."],
  locked: ["Unlock your vault", "Unlock the connected vault in KeeLocker, then come back here."],
  noVault: ["Open a vault", "Open a vault in KeeLocker before connecting your browser."],
  busy: ["Your vault is busy", "Finish editing or saving in KeeLocker, then try again."],
  denied: ["Connection cancelled", "Connect again when you are ready to approve it in KeeLocker."],
  unsupportedPage: ["Open a website", "Visit an HTTPS site to see your saved logins.", null],
  pageAccessDenied: ["Allow access to this page", "Check KeeLocker's site access, then open it again from the toolbar. Browser settings and extension-store pages cannot be filled."],
  pageInspectionFailed: ["Reload this page", "KeeLocker could not inspect this tab. Reload the website after updating the extension, then reopen KeeLocker from the toolbar."],
  noPasswordField: ["No sign-in form here", "Open the sign-in form on this site, then click KeeLocker again.", null],
  multiplePasswordFields: ["Choose a sign-in form", "This page has more than one visible password field. KeeLocker cannot safely choose which form to fill yet."],
  newPasswordForm: ["Use an existing login", "This form asks for a new password. Filling registration and password-change forms is not supported yet."],
  crossOriginForm: ["Different sign-in destination", "This form sends credentials to a different site. KeeLocker has not filled it."],
  unsupportedOrigin: ["This site is unavailable", "KeeLocker fills HTTPS sites and local development pages."],
  stale: ["Connection changed", "Refresh KeeLocker to check the connection."],
  selectionExpired: ["Refresh your logins", "This list is no longer current. Refresh it and choose the login again.", "Refresh logins"],
  vaultSelectionChanged: ["Refresh your logins", "KeeLocker could no longer use that vault selection. Refresh the list and choose the login again.", "Refresh logins"],
  pageChanged: ["The sign-in page changed", "Refresh the list to check the current page and choose a login again.", "Refresh logins"],
  fieldsNotFilled: ["Some fields weren't filled", "The page cleared or changed a field. Check the form, then try again or fill the missing field yourself.", "Refresh logins"],
  missingUsername: ["No username in this entry", "Enter your email or username on the site, then reopen KeeLocker at the password step.", null],
  missingPassword: ["No password in this entry", "Add a password to the entry in KeeLocker, or choose another login.", "Refresh logins"],
  unexpectedFailure: ["KeeLocker couldn't complete this action", "Reopen the extension and try again."],
  invalidRequest: ["Update KeeLocker", "The extension and app could not complete this request. Check that both are up to date."]
};
messages.tooLarge = ["Open this entry in KeeLocker", "This entry is too large to display in the browser."];

function clearDetails() {
  viewGeneration++;
  for (const timer of detailTimers) clearTimeout(timer);
  detailTimers = [];
  clearInterval(detailPoll);
  detailPoll = undefined;
  element("details").replaceChildren();
  element("details").hidden = true;
  element("back").hidden = true;
  element("initial").hidden = true;
  element("initial").textContent = "";
  element("feedback").textContent = "";
  element("feedback").classList.remove("warning");
  primary.onclick = null;
}

// Keep the popup from collapsing to a single line during native reads.
function beginLoad() {
  main.style.minHeight = main.offsetHeight + "px";
  clearDetails();
  element("matches").replaceChildren();
  primary.hidden = true;
  return viewGeneration;
}

async function fillSelected(selection) {
  const generation = beginLoad();
  element("heading").textContent = "Filling login…";
  element("status").textContent = "Checking the current form.";
  const result = await send("fill", { selection });
  if (generation !== viewGeneration) return;
  main.style.minHeight = "";
  if (result.result === "filled") {
    element("heading").textContent = result.mode === "username" ? "Username filled" : "Ready to sign in";
    element("status").textContent = result.mode === "username" ?
      "Continue on the website, then reopen KeeLocker to fill your password." :
      "Your login is filled. Submit the form when you are ready.";
  } else if (result.result === "unpaired") await refresh();
  else if (result.result === "noPasswordField") await refresh();
  else showMessage(result.result);
}

async function openEntry(match, mode, index) {
  const generation = beginLoad();
  element("back").hidden = false;
  element("back").onclick = async () => {
    await refresh();
    const buttons = element("matches").querySelectorAll(".login-open");
    (buttons[index] ?? buttons[0] ?? primary).focus();
  };
  element("back").focus({ preventScroll: true });
  element("heading").textContent = match.title || "Untitled login";
  element("initial").textContent = monogram(match.title || "");
  element("initial").hidden = false;
  element("status").textContent = "Loading entry…";
  const response = await send("details", { selection: match.selection });
  if (generation !== viewGeneration) return;
  main.style.minHeight = "";
  if (response.result !== "ok") { showMessage(response.result); return; }
  element("heading").textContent = response.entry.title || "Untitled login";
  element("initial").textContent = monogram(response.entry.title || "");
  element("status").textContent = "";
  element("details").hidden = false;
  if (response.canFill) {
    primary.textContent = mode === "username" ? "Fill username" : "Fill login";
    primary.hidden = false;
    primary.onclick = () => fillSelected(match.selection);
  }
  function expire(result) {
    if (generation !== viewGeneration) return;
    showMessage(result);
  }
  async function fieldAction(field, kind) {
    if (fieldBusy || generation !== viewGeneration) return null;
    fieldBusy = true;
    const buttons = [...element("details").querySelectorAll("button")];
    for (const button of buttons) button.setAttribute("aria-disabled", "true");
    try {
      const result = await send(kind, { selection: match.selection, field: field.id });
      if (generation !== viewGeneration) return null;
      if (!["ok", "copied"].includes(result.result)) { expire(result.result); return null; }
      return result;
    } finally {
      fieldBusy = false;
      for (const button of buttons) button.removeAttribute("aria-disabled");
    }
  }
  const more = document.createElement("details");
  const summary = document.createElement("summary");
  summary.append("More details", icon("chevron"));
  more.append(summary);
  more.ontoggle = () => {
    if (more.open) summary.scrollIntoView({ block: "start" });
    else element("details").scrollTop = 0;
  };
  let lastCopy;
  let copyTimer;
  for (const field of response.entry.fields) {
    const row = document.createElement("section"); row.className = "entry-field";
    const content = document.createElement("div");
    const label = document.createElement("strong"); label.textContent = field.name;
    const value = document.createElement("p"); value.className = `field-value${field.isSensitive ? " secret" : ""}`;
    if (!field.isSensitive || !field.canCopy) value.textContent = field.value || "Empty";
    content.append(label, value);
    row.append(content);
    if (field.isSensitive && field.canCopy) {
      const show = document.createElement("button"); show.className = "field-action";
      let revealed = false;
      const hide = () => {
        revealed = false;
        value.textContent = "••••••••";
        setAction(show, "show", `Show ${field.name}`);
      };
      hide();
      show.onclick = async () => {
        if (fieldBusy) return;
        if (revealed) { hide(); return; }
        const result = await fieldAction(field, "field");
        if (!result) return;
        if (result.expiresAt && result.expiresAt * 1000 <= Date.now()) {
          element("feedback").classList.add("warning");
          element("feedback").textContent = "Code expired. Reveal it again for a new code.";
          return;
        }
        element("feedback").textContent = "";
        element("feedback").classList.remove("warning");
        value.textContent = result.value || "Empty";
        result.value = null;
        revealed = true;
        setAction(show, "hide", `Hide ${field.name}`);
        if (result.expiresAt) detailTimers.push(setTimeout(hide, Math.max(0, result.expiresAt * 1000 - Date.now())));
      };
      row.append(show);
    }
    if (field.canCopy) {
      const copy = document.createElement("button"); copy.className = "field-action";
      setAction(copy, "copy", `Copy ${field.name}`);
      copy.onclick = async () => {
        const result = await fieldAction(field, "copyField");
        if (!result) return;
        clearTimeout(copyTimer);
        lastCopy?.();
        copy.classList.add("copied");
        copy.replaceChildren(icon("check"));
        element("feedback").classList.remove("warning");
        element("feedback").textContent = `${field.name} copied.`;
        lastCopy = () => {
          copy.classList.remove("copied");
          copy.replaceChildren(icon("copy"));
        };
        copyTimer = setTimeout(lastCopy, 1600);
        detailTimers.push(copyTimer);
      };
      row.append(copy);
    }
    (metadata.has(field.id) ? more : element("details")).append(row);
  }
  if (more.childElementCount > 1) element("details").append(more);
  detailTimers.push(setTimeout(() => expire("selectionExpired"), Math.max(0, response.expires - Date.now())));
  let polling = false;
  detailPoll = setInterval(async () => {
    if (polling || fieldBusy || generation !== viewGeneration) return;
    polling = true;
    try {
      const state = await send("status", { selection: match.selection });
      if (generation !== viewGeneration) return;
      if (state.result !== "ok") expire(state.result);
    } finally { polling = false; }
  }, 1000);
}

let messageQueue = Promise.resolve();
function send(kind, extra = {}) {
  const request = messageQueue.then(() => api.runtime.sendMessage({ kind, ...extra }))
    .catch(() => ({ result: "unavailable" }));
  messageQueue = request.then(() => undefined);
  return request;
}

function showMessage(result) {
  clearDetails();
  main.style.minHeight = "";
  if (["locked", "busy", "unavailable", "unpaired", "noVault"].includes(result)) {
    element("origin").textContent = "";
    connectionState(result);
  }
  element("matches").replaceChildren();
  const [heading, text, action = "Try again"] = Object.hasOwn(messages, result) ? messages[result] : messages.unexpectedFailure;
  element("heading").textContent = heading;
  element("status").textContent = text;
  primary.textContent = action ?? "";
  primary.hidden = action === null;
  primary.onclick = action ? refresh : null;
}

async function connect() {
  primary.disabled = true;
  const response = await send("connect");
  primary.disabled = false;
  if (response.result === "ok") window.close();
  else showMessage(response.result);
}

async function refresh() {
  const generation = beginLoad();
  element("origin").textContent = "";
  element("heading").textContent = "Checking KeeLocker";
  element("status").textContent = "";
  const state = await send("status");
  if (generation !== viewGeneration) return;
  connectionState(state.result);
  if (state.result === "unpaired") {
    main.style.minHeight = "";
    element("heading").textContent = "Connect this browser";
    element("status").textContent = "Compare the code in KeeLocker and choose a vault to use for autofill.";
    primary.textContent = "Connect to KeeLocker";
    primary.hidden = false;
    primary.onclick = connect;
    return;
  }
  if (state.result !== "ok") { showMessage(state.result); return; }
  const response = await send("find");
  if (generation !== viewGeneration) return;
  main.style.minHeight = "";
  if (response.result !== "ok") { showMessage(response.result); return; }
  element("origin").textContent = response.origin;
  element("heading").textContent = response.matches.length ? "Logins for this site" : "No saved logins";
  element("status").textContent = response.matches.length ?
    (response.canViewDetails ? "" : "Update KeeLocker to view and copy fields here.") :
    "In KeeLocker, add this site to a login’s Website field.";
  for (const [index, match] of response.matches.entries()) {
    const row = document.createElement("div"); row.className = "login";
    const button = document.createElement("button");
    button.className = "login-open";
    const description = [match.title || "Untitled login", match.username].filter(Boolean).join(", ");
    button.setAttribute("aria-label", `View ${description}`);
    const initial = document.createElement("span"); initial.className = "initial";
    initial.textContent = monogram(match.title || "");
    const labels = document.createElement("span"); labels.className = "labels";
    const title = document.createElement("strong"); title.textContent = match.title || "Untitled login";
    const username = document.createElement("small"); username.textContent = match.username || "Username not shown";
    labels.append(title, username);
    button.append(initial, labels);
    if (response.canViewDetails) {
      button.append(icon("chevron"));
      button.onclick = () => openEntry(match, response.mode, index);
    } else {
      button.disabled = true;
      button.removeAttribute("aria-label");
    }
    row.append(button);
    if (response.canFill) {
      const fill = document.createElement("button"); fill.className = "login-fill"; fill.textContent = "Fill";
      fill.setAttribute("aria-label", `Fill ${response.mode === "username" ? "username for " : ""}${description}`);
      fill.onclick = () => fillSelected(match.selection);
      row.append(fill);
    }
    element("matches").append(row);
  }
}

window.addEventListener("pagehide", clearDetails);
function dismissCard() {
  // Back is visible during the initial async read, before the fields are mounted.
  if (!element("back").hidden) showMessage("selectionExpired");
}
window.addEventListener("blur", dismissCard);
document.addEventListener("visibilitychange", () => { if (document.hidden) dismissCard(); });
element("disconnect").onclick = async () => { clearDetails(); await send("disconnect"); window.close(); };
refresh();
