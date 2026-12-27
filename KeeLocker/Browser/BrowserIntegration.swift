import AppKit
import CryptoKit
import KeeLockerBrowserProtocol

@MainActor
final class BrowserIntegration: ObservableObject {
    static let shared = BrowserIntegration(checkIdle: { VaultApplicationDelegate.autoLock.checkIdle() })
    typealias Approval = @MainActor (String, String, [VaultStore]) -> VaultStore?
    typealias Start = @Sendable (@escaping BrowserServer.Handler) throws -> BrowserServer?

    @Published private(set) var isEnabled = false
    @Published private(set) var connectedBrowsers = 0
    @Published private(set) var failure: String?
    private var server: BrowserServer?
    private var stores: [ObjectIdentifier: WeakStore] = [:]
    private var clients: [String: Client] = [:]
    private var generation = UUID()
    private var configuration = UUID()
    private var startTask: Task<Void, Never>?
    private let approval: Approval
    private let start: Start
    private let checkIdle: @MainActor () -> Void
    private let copy: @MainActor (String) -> Bool

    private final class WeakStore {
        weak var value: VaultStore?
        init(_ value: VaultStore) { self.value = value }
    }

    private struct Grant {
        let entryID: UUID
        let session: UUID
        let revision: UUID
        let origin: String
        let expires: ContinuousClock.Instant
    }

    private struct Client {
        let store: WeakStore
        let vaultIdentity: UUID
        var grants: [UUID: Grant] = [:]
        var search = UUID()
    }

    init(approval: Approval? = nil, start: @escaping Start = BrowserIntegration.startServer,
         checkIdle: @escaping @MainActor () -> Void = {},
         copy: @escaping @MainActor (String) -> Bool = { ClipboardOwner.shared.copy($0) }) {
        self.approval = approval ?? Self.confirmConnection
        self.checkIdle = checkIdle
        self.start = start
        self.copy = copy
    }

    func register(_ store: VaultStore) {
        stores[ObjectIdentifier(store)] = WeakStore(store)
        stores = stores.filter { $0.value.value != nil }
    }

    func setEnabled(_ enabled: Bool) {
        if enabled == isEnabled { return }
        failure = nil
        let previousStart = startTask
        configuration = UUID()
        let requestedConfiguration = configuration
        isEnabled = enabled
        if enabled {
            let start = self.start
            startTask = Task { [self] in
                await previousStart?.value
                guard configuration == requestedConfiguration, isEnabled else { return }
                do {
                    let listener = try await Task.detached(priority: .userInitiated) {
                        try start { [weak self] request in
                            guard let self else { return BrowserResponse(id: request.id, result: .unavailable) }
                            guard self.configuration == requestedConfiguration else {
                                return BrowserResponse(id: request.id, result: .unavailable)
                            }
                            return await self.handle(request)
                        }
                    }.value
                    guard configuration == requestedConfiguration, isEnabled else { listener?.stop(); return }
                    server = listener
                    startTask = nil
                } catch {
                    guard configuration == requestedConfiguration else { return }
                    isEnabled = false
                    startTask = nil
                    failure = "Browser integration could not start. Check that KeeLocker is installed in a writable location."
                }
            }
        } else {
            generation = UUID()
            startTask?.cancel()
            server?.stop()
            server = nil
            revokeConnections()
        }
    }

    func revokeConnections() {
        generation = UUID()
        clients.removeAll()
        connectedBrowsers = 0
    }

    func waitForStartup() async { await startTask?.value }

    private nonisolated static let startServer: Start = { handler in
        let listener = try BrowserServer(handler: handler)
        do { try BrowserRegistration.install() }
        catch { listener.stop(); throw error }
        return listener
    }

    func handle(_ request: BrowserRequest) async -> BrowserResponse {
        func reply(_ result: BrowserResult) -> BrowserResponse { BrowserResponse(id: request.id, result: result) }
        guard isEnabled else { return reply(.unavailable) }
        guard request.isValid, ["Chrome", "Firefox"].contains(request.browser) else { return reply(.invalidRequest) }
        checkIdle()
        let key = SHA256.hash(data: Data(request.token.utf8)).map { String(format: "%02x", $0) }.joined()

        if request.command == .pair {
            clients = clients.filter { $0.value.store.value?.browserVaultIdentity == $0.value.vaultIdentity }
            connectedBrowsers = clients.count
            if clients[key] != nil { return reply(.ok) }
            // One pending native confirmation at a time; modal dialogs run a nested event loop.
            guard !isConfirming, NSApp?.modalWindow == nil else { return reply(.busy) }
            let open = stores.values.compactMap(\.value).filter { $0.state != .noVault }
            guard !open.isEmpty else { return reply(.noVault) }
            let candidates = open.filter { !$0.isLocked }
            guard !candidates.isEmpty else { return reply(.locked) }
            let sessions = Dictionary(uniqueKeysWithValues: candidates.map {
                (ObjectIdentifier($0), ($0.browserVaultIdentity, $0.sessionID))
            })
            let capturedGeneration = generation
            let deadline = ContinuousClock.now.advanced(by: .seconds(60))
            isConfirming = true
            let store = approval(request.browser!, request.pairingCode, candidates)
            isConfirming = false
            checkIdle()
            guard capturedGeneration == generation, isEnabled, deadline > .now else { return reply(.stale) }
            guard let store, let session = sessions[ObjectIdentifier(store)],
                  session == (store.browserVaultIdentity, store.sessionID), !store.isLocked else {
                return reply(.denied)
            }
            guard clients.count < 16 else { return reply(.busy) }
            clients[key] = Client(store: WeakStore(store), vaultIdentity: store.browserVaultIdentity)
            connectedBrowsers = clients.count
            return reply(.ok)
        }

        guard var client = clients[key], let store = client.store.value,
              client.vaultIdentity == store.browserVaultIdentity else {
            clients.removeValue(forKey: key)
            connectedBrowsers = clients.count
            return reply(.unpaired)
        }
        if request.command == .disconnect {
            clients.removeValue(forKey: key)
            connectedBrowsers = clients.count
            return reply(.ok)
        }
        guard store.state != .noVault else { return reply(.noVault) }
        guard !store.isLocked else { return reply(.locked) }
        guard !store.isBusy, !store.isDirty, !store.hasDraft, store.operationFailure == nil,
              store.inspectedEntryID == nil, !store.isInspectingBackups else { return reply(.busy) }
        if request.command == .status {
            if let selection = request.selection {
                guard let grant = client.grants[selection], grant.origin == request.origin,
                      grant.session == store.sessionID, grant.revision == store.snapshotRevision,
                      grant.expires > .now else { return reply(.stale) }
            }
            return reply(.ok)
        }
        guard let rawOrigin = request.origin, let origin = BrowserOrigin.canonical(rawOrigin), rawOrigin == origin else {
            return reply(.unsupportedOrigin)
        }

        if request.command == .find {
            client.grants.removeAll()
            client.search = UUID()
            let matches: [BrowserMatch] = store.activeItems.lazy.filter {
                !$0.isStandardFieldProtected(.website) && BrowserOrigin.canonical($0.website) == origin
            }
                .prefix(50).map { entry in
                    let selection = UUID()
                    client.grants[selection] = Grant(entryID: entry.id, session: store.sessionID,
                        revision: store.snapshotRevision, origin: origin, expires: .now.advanced(by: .seconds(30)))
                    return BrowserMatch(selection: selection,
                        title: entry.isStandardFieldProtected(.title) ? VaultItem.protectedTitlePlaceholder :
                            String(decoding: entry.title.utf8.prefix(80), as: UTF8.self),
                        username: entry.isStandardFieldProtected(.username) ? "" :
                            String(decoding: entry.username.utf8.prefix(80), as: UTF8.self))
                }
            clients[key] = client
            return BrowserResponse(id: request.id, result: .ok, matches: matches, canViewDetails: true)
        }

        guard [.credential, .username, .details, .field, .copyField].contains(request.command), let selection = request.selection,
              let grant = client.grants.removeValue(forKey: selection) else { return reply(.stale) }
        clients[key] = client
        guard grant.expires > .now, grant.origin == origin,
              grant.session == store.sessionID, grant.revision == store.snapshotRevision else { return reply(.stale) }
        let capturedGeneration = generation
        let readStartedAt = Date.now
        let entry = await store.browserEntry(id: grant.entryID, origin: origin, session: grant.session, revision: grant.revision)
        checkIdle()
        guard capturedGeneration == generation, isEnabled, grant.expires > .now,
              !store.isLocked, grant.session == store.sessionID, grant.revision == store.snapshotRevision,
              clients[key]?.vaultIdentity == store.browserVaultIdentity,
              clients[key]?.search == client.search else { return reply(.stale) }
        guard let entry else { return reply(.stale) }
        if [.details, .field, .copyField].contains(request.command) {
            var details = Self.details(entry, readStartedAt: readStartedAt)
            let nextSelection = UUID()
            let response: BrowserResponse
            if request.command == .details {
                for index in details.fields.indices where details.fields[index].isSensitive { details.fields[index].value = nil }
                response = BrowserResponse(id: request.id, result: .ok, entry: details, selection: nextSelection)
            } else {
                guard let fieldID = request.field, let field = details.fields.first(where: { $0.id == fieldID }),
                      field.canCopy, let value = field.value else { return reply(.invalidRequest) }
                if request.command == .copyField {
                    if let expiry = field.expiresAt, expiry <= Date.now.timeIntervalSince1970 { return reply(.stale) }
                    guard copy(value) else { return reply(.unavailable) }
                    response = BrowserResponse(id: request.id, result: .ok, selection: nextSelection)
                } else {
                    response = BrowserResponse(id: request.id, result: .ok, selection: nextSelection, value: value, expiresAt: field.expiresAt)
                }
            }
            guard let encoded = try? JSONEncoder().encode(response), encoded.count <= BrowserTransport.maximumBytes else {
                return reply(.tooLarge)
            }
            clients[key]?.grants[nextSelection] = grant
            return response
        }
        let credential = BrowserCredential(username: entry.username, password: entry.password)
        // Keep oversized fields out of the transport, rather than partially filling a password.
        // Username-first pages must never receive a password, including through the native host.
        let response = request.command == .username
            ? BrowserResponse(id: request.id, result: .ok, username: credential.username)
            : BrowserResponse(id: request.id, result: .ok, credential: credential)
        guard let encoded = try? JSONEncoder().encode(response), encoded.count <= BrowserTransport.maximumBytes else {
            return reply(.invalidRequest)
        }
        return response
    }

    private var isConfirming = false

    private static func details(_ entry: VaultEntry, readStartedAt: Date) -> BrowserEntryDetails {
        var fields = [
            BrowserEntryField(id: "username", name: "Username", value: entry.username,
                              isSensitive: entry.isStandardFieldProtected(.username)),
            BrowserEntryField(id: "password", name: "Password", value: entry.password, isSensitive: true),
            BrowserEntryField(id: "website", name: "Website", value: entry.website,
                              isSensitive: entry.isStandardFieldProtected(.website))
        ]
        // KeePass stores the TOTP configuration in `otp`; expose the generated code, never that seed/URI.
        fields += entry.customFields.enumerated().compactMap { index, field in
            let name = field.name.lowercased()
            guard !["otp", "totp seed", "totp", "hotp"].contains(name),
                  !name.hasPrefix("timeotp-secret"), !name.hasPrefix("hmacotp-secret"),
                  !field.value.prefix(10).lowercased().hasPrefix("otpauth://") else { return nil }
            return BrowserEntryField(id: "custom-\(index)", name: field.name, value: field.value, isSensitive: field.isSensitive)
        }
        if let otp = entry.oneTimePassword {
            let period = Double(otp.safePeriod)
            let expiry = (floor(readStartedAt.timeIntervalSince1970 / period) + 1) * period
            fields.append(BrowserEntryField(id: "otp", name: "Verification code", value: otp.code,
                                          isSensitive: true, expiresAt: expiry))
        }
        if !entry.notes.isEmpty {
            fields.append(BrowserEntryField(id: "notes", name: "Notes", value: entry.notes,
                                          isSensitive: entry.isStandardFieldProtected(.notes)))
        }
        if entry.isStandardFieldProtected(.title) {
            fields.append(BrowserEntryField(id: "title", name: "Title", value: entry.title, isSensitive: true))
        }
        if !entry.tags.isEmpty { fields.append(BrowserEntryField(id: "tags", name: "Tags", value: entry.tags.joined(separator: "; "))) }
        fields.append(BrowserEntryField(id: "group", name: "Group", value: entry.group.path))
        if let created = entry.createdAt { fields.append(BrowserEntryField(id: "created", name: "Created", value: created.ISO8601Format())) }
        fields.append(BrowserEntryField(id: "modified", name: "Modified", value: entry.modifiedAt.ISO8601Format()))
        if !entry.attachments.isEmpty {
            fields.append(BrowserEntryField(id: "attachments", name: "Attachments",
                value: entry.attachments.map { "\($0.name) (\($0.size) bytes)" }.joined(separator: "\n"), canCopy: false))
        }
        if entry.historyCount > 0 {
            fields.append(BrowserEntryField(id: "history", name: "History", value: "\(entry.historyCount) versions", canCopy: false))
        }
        return BrowserEntryDetails(title: entry.displayTitle, fields: fields)
    }

    private static func confirmConnection(browser: String, code: String, stores: [VaultStore]) -> VaultStore? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Connect \(browser) to KeeLocker?"
        alert.informativeText = "Check that the extension shows code \(code). This browser can view, copy and fill matching logins while the selected vault is unlocked. Access lasts until you quit KeeLocker or revoke it."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        for (index, store) in stores.enumerated() {
            let file = store.fileURL.map { " (\($0.path))" } ?? ""
            picker.addItem(withTitle: "\(index + 1). \(store.vaultName)\(file)")
        }
        alert.accessoryView = picker
        guard VaultDialogs.present(alert) == .alertFirstButtonReturn else { return nil }
        return stores[picker.indexOfSelectedItem]
    }
}
