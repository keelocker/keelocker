(() => {
  if (globalThis.__keeLockerDocument || window.top !== window) return;
  const api = globalThis.browser ?? globalThis.chrome;
  const documentID = crypto.randomUUID();
  globalThis.__keeLockerDocument = documentID;

  function visible(input) {
    const style = getComputedStyle(input);
    if (input.matches(":disabled") || input.closest("[inert]")) return false;
    if (typeof input.checkVisibility === "function" &&
        !input.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) return false;
    return !input.disabled && !input.readOnly && [...input.getClientRects()].some(rect => rect.width > 0 && rect.height > 0) &&
      style.visibility === "visible" && style.display !== "none" && Number(style.opacity) > 0;
  }

  function fields() {
    const passwords = [...document.querySelectorAll('input[type="password"]')].filter(visible);
    // Password-change/sign-up forms need their own explicit implementation.
    if (passwords.length !== 1 || passwords[0].autocomplete.split(/\s+/).includes("new-password")) return null;
    const password = passwords[0];
    const form = password.form;
    if (form && new URL(form.action || location.href, location.href).origin !== location.origin) return null;
    const candidates = [...(form ?? document).querySelectorAll('input')].filter(input =>
      ["text", "email", "tel"].includes(input.type) && visible(input));
    const username = candidates.find(input => input.autocomplete.split(/\s+/).includes("username")) ??
      candidates.find(input => input.type === "email") ??
      candidates.filter(input => Boolean(input.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING)).at(-1);
    return { password, username };
  }

  api.runtime.onMessage.addListener((message, sender, reply) => {
    if (sender.id !== api.runtime.id) return false;
    if (message.kind === "inspect") {
      reply({ document: documentID, origin: location.origin, canFill: Boolean(fields()) });
    } else if (message.kind === "fill") {
      const target = fields();
      if (message.document !== documentID || message.origin !== location.origin || !target ||
          typeof message.credential?.password !== "string" || typeof message.credential?.username !== "string") {
        reply({ filled: false });
        return false;
      }
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
      // Set both values before dispatching events; event handlers may navigate or mutate the form.
      if (target.username) setter.call(target.username, message.credential.username);
      setter.call(target.password, message.credential.password);
      for (const input of [target.username, target.password].filter(Boolean)) {
        input.dispatchEvent(new Event("input", { bubbles: true }));
        input.dispatchEvent(new Event("change", { bubbles: true }));
      }
      message.credential = null;
      reply({ filled: true });
    }
    return false;
  });
})();
