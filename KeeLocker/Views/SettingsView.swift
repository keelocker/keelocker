import SwiftUI

struct SettingsView: View {
    @ObservedObject private var updates = AppUpdater.shared
    @ObservedObject private var browser = BrowserIntegration.shared
    @AppStorage("appearance") private var appearanceRawValue = AppearanceChoice.system.rawValue
    @AppStorage("concealUsernames") private var concealUsernames = false
    @Bindable private var security = SecuritySettings.shared
    @AppStorage("automaticallyDownloadWebsiteIcons") private var automaticallyDownloadWebsiteIcons = false

    private var appearance: Binding<AppearanceChoice> {
        Binding(
            get: { AppearanceChoice(rawValue: appearanceRawValue) ?? .system },
            set: { appearanceRawValue = $0.rawValue }
        )
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            securityForm.tabItem { Label("Security", systemImage: "lock") }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 640)
    }

    private var securityForm: some View {
        Form {
            Section {
                Picker("Auto-lock after inactivity", selection: $security.idleMinutes) {
                    ForEach(SecuritySettings.idleChoices, id: \.self) { minutes in
                        if minutes == 0 { Text("Never").tag(minutes) }
                        else if minutes >= 60 { Text(minutes == 60 ? "1 hour" : "\(minutes / 60) hours").tag(minutes) }
                        else { Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes) }
                    }
                }
                .accessibilityIdentifier("settings.autoLock")
                Toggle("Lock when Mac goes to sleep", isOn: $security.lockOnSleep)
                Toggle("Lock when screen is locked", isOn: $security.lockOnScreenLock)
            } header: {
                Text("Vault locking")
            } footer: {
                Text("Inactivity is measured across your Mac. Switching users always locks all vaults. Vaults start locked when KeeLocker reopens.")
            }

            Section("Clipboard") {
                Toggle("Clear copied values automatically", isOn: $security.clearClipboard)
                Picker("Clear after", selection: $security.clipboardSeconds) {
                    ForEach(SecuritySettings.clipboardChoices, id: \.self) { seconds in
                        if seconds < 60 { Text("\(seconds) seconds").tag(seconds) }
                        else { Text(seconds == 60 ? "1 minute" : "\(seconds / 60) minutes").tag(seconds) }
                    }
                }
                .disabled(!security.clearClipboard)
                Toggle("Clear clipboard on lock", isOn: $security.clearOnLock)
                    .disabled(!security.clearClipboard)
            }

            Section("Privacy") {
                Toggle("Conceal usernames in the item list", isOn: $concealUsernames)
                    .accessibilityIdentifier("settings.concealUsernames")
            }
        }
        .onChange(of: security.clearClipboard) { ClipboardOwner.shared.rescheduleCleanup() }
        .onChange(of: security.clipboardSeconds) { ClipboardOwner.shared.rescheduleCleanup() }
    }

    private var general: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: appearance) {
                    ForEach(AppearanceChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Automatically download website icons", isOn: $automaticallyDownloadWebsiteIcons)
                    .accessibilityIdentifier("settings.automaticWebsiteIcons")
            } header: {
                Text("Website icons")
            } footer: {
                Text("Fill missing icons and refresh downloaded icons when a website changes. Contacts websites over HTTPS and saves icons in the vault. Chosen icons are kept.")
            }

            Section {
                Picker("Update channel", selection: Binding(get: { updates.channel }, set: updates.setChannel)) {
                    ForEach(UpdateChannel.allCases) { channel in
                        Text(channel.title).tag(channel)
                    }
                }
                .disabled(!updates.canChangeChannel)
                .accessibilityIdentifier("settings.updateChannel")
                Text(updates.channel == .beta
                     ? "Receive stable releases and beta versions. Beta versions may contain unfinished features."
                     : "Receive stable releases only. Switching from Beta waits for a newer stable release.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { updates.automaticallyChecksForUpdates },
                    set: updates.setAutomaticallyChecksForUpdates
                ))
                .accessibilityIdentifier("settings.automaticUpdates")
                Button("Check for Updates…", action: updates.checkForUpdates)
                    .disabled(!updates.canCheckForUpdates)
                if let lastCheck = updates.lastCheck {
                    LabeledContent("Last checked") {
                        Text(lastCheck, format: .dateTime.month().day().hour().minute())
                            .foregroundStyle(.secondary)
                    }
                }
                if let failure = updates.startupFailure {
                    Text(failure).foregroundStyle(.red)
                    Link("GitHub Releases", destination: URL(string: "https://github.com/keelocker/keelocker/releases")!)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Download signed updates from GitHub. Installation replaces this copy of KeeLocker and restarts the app when you’re ready.")
            }

            Section {
                Toggle("Enable browser integration", isOn: Binding(
                    get: { browser.isEnabled }, set: browser.setEnabled
                ))
                .accessibilityIdentifier("settings.browserIntegration")
                if browser.connectedBrowsers > 0 {
                    LabeledContent("Connected browsers", value: String(browser.connectedBrowsers))
                    Button("Revoke browser connections", action: browser.revokeConnections)
                }
                if let failure = browser.failure {
                    Text(failure).foregroundStyle(.red)
                }
            } header: {
                Text("Browser integration")
            } footer: {
                Text("Connect the KeeLocker extension in Chrome or Chromium to fill matching logins. Confirm the connection in KeeLocker. After restarting KeeLocker, enable integration and reconnect.")
            }

            Section {
                LabeledContent("Storage", value: "Encrypted KDBX files")
                LabeledContent("Version", value: appVersion)
            } header: {
                Text("About this build")
            } footer: {
                Text("Open and edit existing KeePass vaults. Changes save automatically; an in-memory demo is also available.")
            }
        }
        .padding(8)
    }
}
