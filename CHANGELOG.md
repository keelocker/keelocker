# Changelog

## 0.1.0-beta.8, build 8

- Filter active entries across groups by tag. The sidebar shows the number of entries for each tag.
- Add tags with suggestions from the current vault. Rename or remove a tag across matching entries from the sidebar.
- Jump from an entry to its group. KeeLocker expands the parent folders and scrolls to the group.
- Groups starts at the vault root. Folders show their direct entries. Groups and Tags remember their expansion state. Recycle Bin appears under Vault when enabled or when entries can still be restored.

## 0.1.0-beta.7, build 7

- Copy a username or password by clicking it in entry details. Reveal passwords and open websites with inline controls.
- Passwords appear on focus during editing and are masked again when focus leaves the field.
- Updated the entry layout and the controls for entry details and attachments.

## 0.1.0-beta.6, build 6

- Connect Google Chrome or Chromium to an unlocked KeeLocker vault on this Mac. View and copy matching logins or fill a sign-in form without submitting it.
- Download `KeeLocker-Chromium-0.1.0-beta.6.zip` from the same GitHub release and [load the unpacked extension](https://github.com/keelocker/keelocker#browser-extension). Update the extension manually when updating the app.

## 0.1.0-beta.5, build 5

- A new beta build for testing in-app download, installation and restart from beta.4. No application behavior changes.

## 0.1.0-beta.4, build 4

- Choose Stable or Beta updates in Settings. Both use a signed feed independent of GitHub's latest stable release.
- Accept multiline release notes regardless of line endings.

## 0.1.0-beta.3, build 3

- Check for signed updates from the app menu or Settings, view release notes, and install over the current app with a guarded restart.

## 0.1.0-beta.2, build 2

- Published a DMG for installation from GitHub Releases.

## 0.1.0-beta.1, build 2

First beta of KeeLocker for macOS. Use copied vaults and keep an independent backup.

- Open existing KDBX 3.1, 4.0 and 4.1 vaults with a password and optional key file, and save edits as KDBX 4.1 while retaining cipher and KDF settings.
- Edit entries, groups, tags, protected custom fields, attachments and icons in a native macOS interface, with entry history and TOTP display.
- Save existing-item changes automatically, keep new entries as drafts until Save, and retain unsaved edits when persistence fails.
- Keep encrypted original and versioned recovery copies, restore a selected copy into a new file, and recover conflicts through Save Copy or explicit reload.
- Move deleted entries to the imported vault's enabled Recycle Bin, restore their location, and require confirmation for permanent deletion.
- Prepare session-only Touch ID after password unlock on supported Macs, with password access after cancellation and a fresh password unlock after Quit.
- Download website icons manually or through an optional setting that is off by default.

The universal DMG contains Apple Silicon and Intel code and requires macOS 14
or newer. Tested system versions and architectures belong in the release notes;
Intel runtime remains unverified. Drag KeeLocker to Applications to install.
For the first-launch macOS prompt, follow the [installation instructions](README.md#install).

Saving upgrades older supported vaults to KDBX 4.1. Unsupported extensions or
costs are rejected; settings are not lowered. Automatic merge, database creation,
master-key changes, persistent Keychain unlock and hardware keys are unavailable.
Another writer can still race a save, and replacement does not preserve ACLs or
extended attributes. Recovery copies on the same disk cannot protect against
loss of that disk. See [safe-save limitations](README.md#safe-save-and-limitations).
