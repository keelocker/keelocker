import AppKit
import CryptoKit
import KeeLockerBrowserProtocol

@MainActor
final class BrowserIntegration: ObservableObject {
    static let shared = BrowserIntegration()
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
    }

    init(approval: Approval? = nil, start: @escaping Start = BrowserIntegration.startServer) {
        self.approval = approval ?? Self.confirmConnection
        self.start = start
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
        let key = SHA256.hash(data: Data(request.token.utf8)).map { String(format: "%02x", $0) }.joined()

        if request.command == .pair {
            if clients[key] != nil { return reply(.ok) }
            // One pending native confirmation at a time; modal dialogs run a nested event loop.
            guard !isConfirming else { return reply(.busy) }
            let candidates = stores.values.compactMap(\.value).filter { $0.state != .noVault }
            guard !candidates.isEmpty else { return reply(.noVault) }
            let identities = Dictionary(uniqueKeysWithValues: candidates.map { (ObjectIdentifier($0), $0.browserVaultIdentity) })
            let capturedGeneration = generation
            isConfirming = true
            let store = approval(request.browser!, request.pairingCode, candidates)
            isConfirming = false
            guard capturedGeneration == generation, isEnabled else { return reply(.stale) }
            guard let store, identities[ObjectIdentifier(store)] == store.browserVaultIdentity, store.state != .noVault else {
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
        if request.command == .status { return reply(.ok) }
        guard let rawOrigin = request.origin, let origin = BrowserOrigin.canonical(rawOrigin), rawOrigin == origin else {
            return reply(.unsupportedOrigin)
        }

        if request.command == .find {
            client.grants.removeAll()
            let matches = store.activeItems.filter { BrowserOrigin.canonical($0.website) == origin }
                .prefix(50).map { entry in
                    let selection = UUID()
                    client.grants[selection] = Grant(entryID: entry.id, session: store.sessionID,
                        revision: store.snapshotRevision, origin: origin, expires: .now.advanced(by: .seconds(30)))
                    return BrowserMatch(selection: selection,
                        title: String(decoding: entry.title.utf8.prefix(80), as: UTF8.self),
                        username: String(decoding: entry.username.utf8.prefix(80), as: UTF8.self))
                }
            clients[key] = client
            return BrowserResponse(id: request.id, result: .ok, matches: matches)
        }

        guard request.command == .credential, let selection = request.selection,
              let grant = client.grants.removeValue(forKey: selection) else { return reply(.stale) }
        clients[key] = client
        guard grant.expires > .now, grant.origin == origin,
              grant.session == store.sessionID, grant.revision == store.snapshotRevision else { return reply(.stale) }
        let capturedGeneration = generation
        let credential = await store.browserCredential(id: grant.entryID, origin: origin,
                                                       session: grant.session, revision: grant.revision)
        guard capturedGeneration == generation, isEnabled,
              clients[key]?.vaultIdentity == store.browserVaultIdentity else { return reply(.stale) }
        guard let credential else { return reply(.stale) }
        // Keep oversized fields out of the transport, rather than partially filling a password.
        let response = BrowserResponse(id: request.id, result: .ok, credential: credential)
        guard let encoded = try? JSONEncoder().encode(response), encoded.count <= BrowserTransport.maximumBytes else {
            return reply(.invalidRequest)
        }
        return response
    }

    private var isConfirming = false

    private static func confirmConnection(browser: String, code: String, stores: [VaultStore]) -> VaultStore? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Connect \(browser) to KeeLocker?"
        alert.informativeText = "Confirm that the extension shows code \(code). This browser can request logins for matching websites while the selected vault is unlocked. The connection lasts until KeeLocker quits or you revoke it."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        for (index, store) in stores.enumerated() {
            picker.addItem(withTitle: "\(index + 1). \(store.vaultName)")
        }
        alert.accessoryView = picker
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return stores[picker.indexOfSelectedItem]
    }
}
