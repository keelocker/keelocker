(() => {
  if (globalThis.__keeLockerDocument || window.top !== window) return;
  const api = globalThis.browser ?? globalThis.chrome;
  const documentID = crypto.randomUUID();
  globalThis.__keeLockerDocument = documentID;

  function visible(input) {
    const style = getComputedStyle(input);
    if (input.matches(":disabled") || input.closest('[hidden], [inert], [aria-hidden="true" i]')) return false;
    if (typeof input.checkVisibility === "function" &&
        !input.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) return false;
    return !input.disabled && !input.readOnly && [...input.getClientRects()].some(rect => rect.width > 0 && rect.height > 0) &&
      style.visibility === "visible" && style.display !== "none" && Number(style.opacity) > 0;
  }

  function sameOriginActions(form) {
    if (!form) return true;
    // Use the actual attributes, even when a form control is named "action".
    function local(element, attribute) {
      const action = Element.prototype.getAttribute.call(element, attribute);
      if (!action) return true;
      try {
        const url = new URL(action, document.baseURI);
        return ["https:", "http:"].includes(url.protocol) && url.origin === location.origin;
      } catch { return false; }
    }
    return local(form, "action") &&
      [...document.querySelectorAll("button[formaction], input[formaction]")]
        .every(button => button.form !== form || local(button, "formaction"));
  }

  function inspect() {
    const inputs = [...document.querySelectorAll("input")];
    const passwords = inputs.filter(input => input.type === "password" &&
      // Google's identifier page includes this compatibility input before asking for a password.
      !(location.origin === "https://accounts.google.com" && input.name === "hiddenPassword") && visible(input));
    // Password-change/sign-up forms need their own explicit implementation.
    if (passwords.length === 0) {
      const candidates = inputs.filter(input =>
        ["text", "email", "tel"].includes(input.type) && input.autocomplete.split(/\s+/).includes("username") && visible(input));
      if (candidates.length !== 1) {
        return { reason: "noPasswordField" };
      }
      const username = candidates[0];
      const form = username.form;
      if (!sameOriginActions(form)) return { reason: "crossOriginForm" };
      if (inputs.some(input => input.form === form && input.autocomplete.split(/\s+/).includes("new-password"))) {
        return { reason: "newPasswordForm" };
      }
      return { target: { username }, mode: "username" };
    }
    if (passwords.length !== 1) return { reason: "multiplePasswordFields" };
    const password = passwords[0];
    const form = password.form;
    if (!sameOriginActions(form)) return { reason: "crossOriginForm" };
    const controls = inputs.filter(input => input.form === form);
    if (controls.some(input => input.autocomplete.split(/\s+/).includes("new-password"))) return { reason: "newPasswordForm" };
    const candidates = controls.filter(input =>
      ["text", "email", "tel"].includes(input.type) && visible(input) &&
      !input.autocomplete.split(/\s+/).includes("one-time-code"));
    const username = candidates.find(input => input.autocomplete.split(/\s+/).includes("username")) ??
      candidates.find(input => input.type === "email") ??
      candidates.filter(input => Boolean(input.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING)).at(-1);
    return { target: { password, username }, mode: "password" };
  }

  function setField(input, value) {
    if (input.value === value) return false;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true, composed: true }));
    if (input.isConnected) input.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  }

  // Let event handlers and their queued DOM updates settle before inspecting again.
  const nextTask = () => new Promise(resolve => setTimeout(resolve, 0));

  async function fill(message) {
    const { username, password } = message.credential ?? {};
    message.credential = null;
    const { url, mode: selectedMode } = message;
    function currentTarget() {
      if (message.document !== documentID || message.origin !== location.origin || location.href !== url) {
        return { reason: "pageChanged" };
      }
      const { target, mode, reason } = inspect();
      return target && mode === selectedMode ? { target } : { reason: reason ?? "pageChanged" };
    }
    let current = currentTarget();
    if (!current.target) return { filled: false, reason: current.reason };
    if (typeof username !== "string" || (selectedMode === "password" && (typeof password !== "string" || !password)) ||
        (selectedMode === "username" && (!username || password !== undefined))) {
      return { filled: false, reason: "invalidRequest" };
    }

    const fillUsername = Boolean(username && current.target.username);
    const usernameMatches = () => !fillUsername || current.target.username?.value === username;
    if (fillUsername && setField(current.target.username, username)) {
      await nextTask();
      current = currentTarget();
      if (!current.target) return { filled: false, reason: current.reason };
      if (!usernameMatches()) return { filled: false, reason: "fieldsNotFilled" };
    }
    // The username handler can replace or reset the password input. Only write to the freshly checked form.
    if (current.target.password && setField(current.target.password, password)) {
      await nextTask();
      current = currentTarget();
      if (!current.target) return { filled: false, reason: current.reason };
    }
    if (!usernameMatches() || (selectedMode === "password" && current.target.password?.value !== password)) {
      return { filled: false, reason: "fieldsNotFilled" };
    }
    return { filled: true };
  }

  api.runtime.onMessage.addListener((message, sender, reply) => {
    if (sender.id !== api.runtime.id) return false;
    if (message.kind === "inspect") {
      const inspection = inspect();
      reply({ document: documentID, origin: location.origin, canFill: Boolean(inspection.target), reason: inspection.reason, mode: inspection.mode });
    } else if (message.kind === "fill") {
      fill(message).then(reply, () => reply({ filled: false, reason: "pageInspectionFailed" }));
      return true;
    }
    return false;
  });
})();
