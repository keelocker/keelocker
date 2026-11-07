import XCTest
import KeeLockerBrowserProtocol
@testable import KeeLocker

@MainActor
final class BrowserIntegrationTests: XCTestCase {
    private let token = String(repeating: "a", count: 64)

    private func request(_ command: BrowserCommand, origin: String? = nil, selection: UUID? = nil) -> BrowserRequest {
        var value = BrowserRequest(command: command, token: token, origin: origin, selection: selection)
        value.browser = "Chrome"
        return value
    }

    private func connected(_ store: VaultStore) async -> BrowserIntegration {
        let integration = BrowserIntegration(approval: { _, _, _ in store }, start: { _ in nil })
        integration.register(store)
        integration.setEnabled(true)
        await integration.waitForStartup()
        let response = await integration.handle(request(.pair))
        XCTAssertEqual(response.result, .ok)
        return integration
    }

    private func entry(website: String = "https://example.com/login") -> VaultItem {
        VaultItem(title: "Synthetic login", username: "synthetic-user", password: "synthetic-password",
                  website: website, notes: "Synthetic private note", tags: [], group: .personal,
                  iconName: "key.fill", iconColor: .indigo, modifiedAt: .now)
    }

    func testDisableDuringBackgroundStartupClosesLateListener() async throws {
        let directory = URL(fileURLWithPath: "/tmp/kb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = expectation(description: "Background startup admitted")
        let release = DispatchSemaphore(value: 0)
        let integration = BrowserIntegration(start: { handler in
            started.fulfill()
            release.wait()
            return try BrowserServer(directory: directory, handler: handler)
        })
        integration.setEnabled(true)
        await fulfillment(of: [started], timeout: 2)
        integration.setEnabled(false)
        release.signal()
        await integration.waitForStartup()
        XCTAssertFalse(integration.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: BrowserTransport.socketPath(in: directory)))
        let response = await integration.handle(request(.status))
        XCTAssertEqual(response.result, .unavailable)
    }

    func testPairFindFillUsesOneTimeGrantAndExactOrigin() async throws {
        let item = entry()
        let store = VaultStore(items: [item, entry(website: "https://other.example.com")])
        let integration = await connected(store)
        let found = await integration.handle(request(.find, origin: "https://example.com"))
        XCTAssertEqual(found.matches?.count, 1)
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        let metadata = String(decoding: try JSONEncoder().encode(found), as: UTF8.self)
        XCTAssertFalse(metadata.contains("synthetic-password"))
        XCTAssertFalse(metadata.contains("Synthetic private note"))
        let filled = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(filled.result, .ok)
        XCTAssertEqual(filled.credential?.username, item.username)
        XCTAssertEqual(filled.credential?.password, item.password)
        let replay = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(replay.result, .stale)
        let phishing = await integration.handle(request(.find, origin: "https://example.com.evil.test"))
        XCTAssertTrue(phishing.matches?.isEmpty == true)
        let http = await integration.handle(request(.find, origin: "http://example.com"))
        XCTAssertEqual(http.result, .unsupportedOrigin)
    }

    func testUnpairedDeniedAndRevokedClientsCannotRead() async {
        let store = VaultStore(items: [entry()])
        let denied = BrowserIntegration(approval: { _, _, _ in nil }, start: { _ in nil })
        denied.register(store)
        denied.setEnabled(true)
        await denied.waitForStartup()
        let before = await denied.handle(request(.find, origin: "https://example.com"))
        XCTAssertEqual(before.result, .unpaired)
        let pair = await denied.handle(request(.pair))
        XCTAssertEqual(pair.result, .denied)
        let integration = await connected(store)
        integration.revokeConnections()
        let revoked = await integration.handle(request(.find, origin: "https://example.com"))
        XCTAssertEqual(revoked.result, .unpaired)
    }

    func testLockDraftSwitchAndRevisionInvalidateGrants() async throws {
        let store = VaultStore(items: [entry()])
        let integration = await connected(store)
        let found = await integration.handle(request(.find, origin: "https://example.com"))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        store.hasDraft = true
        let draft = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(draft.result, .busy)
        store.hasDraft = false
        store.lock()
        let locked = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(locked.result, .locked)
        store.unlock()
        await store.waitForUnlock()
        let old = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(old.result, .stale)
        store.openDemo()
        let switched = await integration.handle(request(.status))
        XCTAssertEqual(switched.result, .unpaired)
    }

    func testPairingBindsChosenWindowAndRejectsOtherOrigin() async throws {
        let first = VaultStore(items: [entry()])
        let chosen = VaultStore(items: [entry(website: "https://chosen.example")])
        let integration = BrowserIntegration(approval: { _, _, _ in chosen }, start: { _ in nil })
        integration.register(first)
        integration.register(chosen)
        integration.setEnabled(true)
        await integration.waitForStartup()
        let pair = await integration.handle(request(.pair))
        XCTAssertEqual(pair.result, .ok)
        let other = await integration.handle(request(.find, origin: "https://example.com"))
        XCTAssertTrue(other.matches?.isEmpty == true)
        let found = await integration.handle(request(.find, origin: "https://chosen.example"))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        let wrongOrigin = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(wrongOrigin.result, .stale)
    }

    func testLateCredentialIsDiscardedAfterLockOrRevocation() async throws {
        for revoke in [false, true] {
            let repository = DelayedBrowserRepository(item: entry())
            let store = VaultStore()
            store.use(repository)
            store.unlock()
            await store.waitForUnlock()
            let integration = await connected(store)
            let found = await integration.handle(request(.find, origin: "https://example.com"))
            let selection = try XCTUnwrap(found.matches?.first?.selection)
            repository.delays = true
            let pending = Task { await integration.handle(request(.credential, origin: "https://example.com", selection: selection)) }
            for _ in 0..<100 where repository.continuation == nil { await Task.yield() }
            let continuation = try XCTUnwrap(repository.continuation)
            if revoke { integration.revokeConnections() } else { store.lock() }
            continuation.resume()
            let response = await pending.value
            XCTAssertEqual(response.result, .stale)
            XCTAssertNil(response.credential)
        }
    }

    func testUnixTransportRunsAuthorizationAndPreventsSecondListener() async throws {
        let directory = URL(fileURLWithPath: "/tmp/kb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = VaultStore(items: [entry()])
        let integration = await connected(store)
        let server = try BrowserServer(directory: directory) { await integration.handle($0) }
        defer { server.stop() }
        XCTAssertThrowsError(try BrowserServer(directory: directory) { BrowserResponse(id: $0.id, result: .denied) })
        let find = request(.find, origin: "https://example.com")
        let response = try await Task.detached { try BrowserTransport.exchange(find, directory: directory) }.value
        XCTAssertThrowsError(try BrowserServer(directory: directory) { BrowserResponse(id: $0.id, result: .denied) })
        let selection = try XCTUnwrap(response.matches?.first?.selection)
        let credential = request(.credential, origin: "https://example.com", selection: selection)
        let filled = try await Task.detached { try BrowserTransport.exchange(credential, directory: directory) }.value
        XCTAssertEqual(filled.credential?.password, "synthetic-password")
        integration.revokeConnections()
        let revoked = try await Task.detached { try BrowserTransport.exchange(find, directory: directory) }.value
        XCTAssertEqual(revoked.result, .unpaired)
    }

    func testPersistentVaultReadsCompleteEntryWithoutChangingFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("synthetic.kdbx")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/interop.kdbx")
        try FileManager.default.copyItem(at: fixture, to: file)
        let original = try Data(contentsOf: file)
        let store = VaultStore()
        store.openFile(file)
        store.unlock(password: "fixture-password")
        await store.waitForUnlock()
        defer { store.lock() }
        let row = try XCTUnwrap(store.activeItems.first { BrowserOrigin.canonical($0.website) != nil })
        XCTAssertTrue(row.isRedacted)
        let origin = try XCTUnwrap(BrowserOrigin.canonical(row.website))
        let integration = await connected(store)
        let found = await integration.handle(request(.find, origin: origin))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        let filled = await integration.handle(request(.credential, origin: origin, selection: selection))
        XCTAssertEqual(filled.result, .ok)
        XCTAssertFalse(filled.credential?.password.isEmpty ?? true)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testRegistersChromeChromiumAndFirefoxNativeHosts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try BrowserRegistration.install(supportDirectory: directory)
        for (folder, field, expected) in [
            ("Google/Chrome", "allowed_origins", ["chrome-extension://ilbglbmlkdhgofibeodjmfecgahnpnin/"]),
            ("Chromium", "allowed_origins", ["chrome-extension://ilbglbmlkdhgofibeodjmfecgahnpnin/"]),
            ("Mozilla", "allowed_extensions", [BrowserTransport.firefoxID])
        ] {
            let file = directory.appendingPathComponent("\(folder)/NativeMessagingHosts/com.keelocker.browser.json")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "Missing registration for \(folder)")
            let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            XCTAssertEqual(manifest[field] as? [String], expected)
            XCTAssertEqual(manifest["name"] as? String, BrowserTransport.hostName)
            XCTAssertEqual(manifest["type"] as? String, "stdio")
            let helper = try XCTUnwrap(manifest["path"] as? String)
            XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helper))
        }
    }

    func testRegisteredHostsAndExecutableForwardBothBrowserCallers() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try BrowserRegistration.install(supportDirectory: directory)
        let chromeManifest = directory.appendingPathComponent("Google/Chrome/NativeMessagingHosts/com.keelocker.browser.json")
        let firefoxManifest = directory.appendingPathComponent("Mozilla/NativeMessagingHosts/com.keelocker.browser.json")
        let chrome = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: chromeManifest)) as? [String: Any])
        let firefox = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: firefoxManifest)) as? [String: Any])
        XCTAssertEqual(chrome["allowed_origins"] as? [String], ["chrome-extension://ilbglbmlkdhgofibeodjmfecgahnpnin/"])
        XCTAssertEqual(firefox["allowed_extensions"] as? [String], [BrowserTransport.firefoxID])
        let helperPath = try XCTUnwrap(chrome["path"] as? String)
        XCTAssertEqual(chrome["path"] as? String, firefox["path"] as? String)
        guard !FileManager.default.fileExists(atPath: BrowserTransport.socketPath()) else {
            throw XCTSkip("An existing browser service owns the production socket; do not disturb it")
        }
        let store = VaultStore(items: [entry()])
        let integration = await connected(store)
        let server = try BrowserServer { await integration.handle($0) }
        defer { server.stop() }
        for arguments in [["chrome-extension://ilbglbmlkdhgofibeodjmfecgahnpnin/"], [firefoxManifest.path, BrowserTransport.firefoxID]] {
            let pair = BrowserRequest(command: .pair, token: token)
            let paired = try await runHost(helperPath, arguments: arguments, request: pair)
            XCTAssertEqual(paired.result, .ok)
            let find = BrowserRequest(command: .find, token: token, origin: "https://example.com")
            let found = try await runHost(helperPath, arguments: arguments, request: find)
            let selection = try XCTUnwrap(found.matches?.first?.selection)
            let request = BrowserRequest(command: .credential, token: token, origin: "https://example.com", selection: selection)
            let filled = try await runHost(helperPath, arguments: arguments, request: request)
            XCTAssertEqual(filled.credential?.password, "synthetic-password")
        }
    }

    private func runHost(_ path: String, arguments: [String], request: BrowserRequest) async throws -> BrowserResponse {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let input = Pipe()
            let output = Pipe()
            let errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            try BrowserTransport.writeFrame(JSONEncoder().encode(request), to: input.fileHandleForWriting.fileDescriptor)
            try input.fileHandleForWriting.close()
            let result = try XCTUnwrap(try BrowserTransport.readFrame(output.fileHandleForReading.fileDescriptor))
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            XCTAssertTrue(errors.fileHandleForReading.readDataToEndOfFile().isEmpty)
            return try JSONDecoder().decode(BrowserResponse.self, from: result)
        }.value
    }
}

@MainActor
private final class DelayedBrowserRepository: VaultRepository {
    let capabilities = VaultCapabilities.editable
    let requiresPassword = false
    let base: MemoryVaultRepository
    var delays = false
    var continuation: CheckedContinuation<Void, Never>?
    init(item: VaultItem) { base = MemoryVaultRepository(items: [item]) }
    func load(password: String, keyFile: URL?) async throws -> Vault { try await base.load(password: password, keyFile: keyFile) }
    func execute(_ command: VaultCommand) async throws -> VaultCommandResult { try await base.execute(command) }
    func entry(_ id: UUID) async throws -> VaultEntry {
        let entry = try await base.entry(id)
        if delays { await withCheckedContinuation { continuation = $0 } }
        return entry
    }
    func history(_ id: UUID) async throws -> [VaultEntry] { [] }
    func attachment(_ id: UUID, name: String) async throws -> Data { throw VaultFailure.invalidOperation }
    func replaceEntries(_ entries: [VaultEntry]) { base.replaceEntries(entries) }
}
