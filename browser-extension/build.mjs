import { readFile, mkdir, copyFile, writeFile } from "node:fs/promises";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.dirname(fileURLToPath(import.meta.url));
const output = process.env.KEELOCKER_EXTENSION_OUTPUT || path.join(root, "dist");
const release = process.env.KEELOCKER_RELEASE_LABEL;
const identity = JSON.parse(await readFile(path.join(root, "identity.json"), "utf8"));
const chromeID = [...createHash("sha256").update(Buffer.from(identity.chromePublicKey, "base64")).digest().subarray(0, 16)]
  .flatMap(byte => [byte >> 4, byte & 15]).map(n => String.fromCharCode(97 + n)).join("");
const icons = Object.fromEntries([16, 32, 48, 64, 128].map(size => [size, `icons/keelocker-${size}.png`]));
const targets = process.argv.slice(2);
for (const target of targets.length ? targets : ["chrome", "firefox"]) {
  if (!["chrome", "firefox"].includes(target)) throw new Error("Choose chrome or firefox");
  const destination = path.join(output, target);
  await mkdir(path.join(destination, "icons"), { recursive: true });
  const manifest = {
    manifest_version: 3, name: "KeeLocker", version: release?.split("-")[0] ?? "0.1.0",
    ...(target === "chrome" && release ? { version_name: release } : {}),
    description: "Fill logins from your unlocked KeeLocker vault on this Mac.",
    permissions: ["activeTab", "scripting", "nativeMessaging", "storage"],
    icons,
    action: { default_title: "KeeLocker", default_popup: "popup.html", default_icon: icons },
    background: target === "chrome" ? { service_worker: "background.js" } : { scripts: ["background.js"] },
    ...(target === "chrome" ? { key: identity.chromePublicKey } : {
      browser_specific_settings: { gecko: {
        id: identity.firefoxID, strict_min_version: "128.0",
        data_collection_permissions: { required: ["none"] }
      } }
    })
  };
  await writeFile(path.join(destination, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
  await writeFile(path.join(destination, "identity.js"), `globalThis.KEELOCKER_HOST = ${JSON.stringify(identity.nativeHost)};\n`);
  // Both background implementations load this small configuration synchronously.
  const background = await readFile(path.join(root, "src/background.js"), "utf8");
  await writeFile(path.join(destination, "background.js"), `globalThis.KEELOCKER_HOST = ${JSON.stringify(identity.nativeHost)};\n${background}`);
  for (const file of ["popup.html", "popup.css", "popup.js", "content.js", "connect.html", "connect.css", "connect.js", ...Object.values(icons)]) {
    await copyFile(path.join(root, "src", file), path.join(destination, file));
  }
  console.log(`${target}: ${destination}${target === "chrome" ? ` (${chromeID})` : ""}`);
}
