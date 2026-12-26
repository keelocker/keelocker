import XCTest
import KeeLockerBrowserProtocol
@testable import KeeLocker

@MainActor
final class BrowserIntegrationTests: XCTestCase {
    private let token = String(repeating: "a", count: 64)

    private func request(_ command: BrowserCommand, origin: String? = nil, selection: UUID? = nil, field: String? = nil) -> BrowserRequest {
        var value = BrowserRequest(command: command, token: token, origin: origin, selection: selection, field: field)
        value.browser = "Chrome"
        return value
    }

    private func connected(_ store: VaultStore, checkIdle: @escaping @MainActor () -> Void = {}) async -> BrowserIntegration {
        let integration = BrowserIntegration(approval: { _, _, _ in store }, start: { _ in nil }, checkIdle: checkIdle)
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

    func testUsernameStepReadsCompleteValueWithoutIssuingPasswordAndConsumesGrant() async throws {
        var item = entry()
        item.username = String(repeating: "synthetic-user-", count: 10)
        let store = VaultStore(items: [item])
        let connectedIntegration = await connected(store)
        let found = await connectedIntegration.handle(request(.find, origin: "https://example.com"))
        XCTAssertNotEqual(found.matches?.first?.username, item.username)
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        let response = await connectedIntegration.handle(request(.username, origin: "https://example.com", selection: selection))
        XCTAssertEqual(response.result, .ok)
        XCTAssertEqual(response.username, item.username)
        XCTAssertNil(response.credential)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        XCTAssertEqual(json["username"] as? String, item.username)
        XCTAssertNil(json["credential"])
        XCTAssertNil(json["password"])
        let replay = await connectedIntegration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(replay.result, .stale)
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

    func testAutoLockDeniesBrowserAndInvalidatesEveryPreviousSelection() async throws {
        let store = VaultStore(items: [entry()])
        var idle = VaultAutoLock.idleTimeout - 1
        let monitor = VaultAutoLock(idleSeconds: { idle }) { [store] }
        let integration = await connected(store, checkIdle: monitor.checkIdle)
        let origin = "https://example.com"
        let found = await integration.handle(request(.find, origin: origin))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        idle = VaultAutoLock.idleTimeout
        for command in [BrowserCommand.status, .find, .details, .field, .copyField, .credential, .username] {
            let response = await integration.handle(request(command, origin: command == .status ? nil : origin,
                selection: [.status, .find].contains(command) ? nil : selection,
                field: [.field, .copyField].contains(command) ? "password" : nil))
            XCTAssertEqual(response.result, .locked)
            XCTAssertNil(response.matches)
            XCTAssertNil(response.entry)
            XCTAssertNil(response.value)
            XCTAssertNil(response.credential)
        }
        idle = 0
        store.unlock()
        await store.waitForUnlock()
        let stale = await integration.handle(request(.credential, origin: origin, selection: selection))
        XCTAssertEqual(stale.result, .stale)
        let fresh = await integration.handle(request(.find, origin: origin))
        XCTAssertEqual(fresh.matches?.count, 1)
    }

    func testDetailsProtectSecretsRotateSelectionsAndCopyThroughTheApp() async throws {
        var item = entry()
        item.customFields = [CustomField(name: "Account", value: "synthetic-account"),
                             CustomField(name: "PIN", value: "synthetic-pin", isSensitive: true),
                             CustomField(name: "otp", value: "synthetic-seed", isSensitive: true)]
        item.oneTimePassword = OneTimePassword(code: "123456", period: 300)
        item.tags = ["synthetic-tag"]
        item.attachments = [AttachmentMetadata(name: "synthetic.txt", size: 12)]
        let store = VaultStore(items: [item])
        var copied: String?
        let integration = BrowserIntegration(approval: { _, _, _ in store }, start: { _ in nil }, copy: { copied = $0; return true })
        integration.register(store)
        integration.setEnabled(true)
        await integration.waitForStartup()
        _ = await integration.handle(request(.pair))
        let found = await integration.handle(request(.find, origin: "https://example.com"))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        let details = await integration.handle(request(.details, origin: "https://example.com", selection: selection))
        XCTAssertEqual(details.result, .ok)
        let fields = try XCTUnwrap(details.entry?.fields)
        XCTAssertEqual(fields.first { $0.id == "notes" }?.value, item.notes)
        XCTAssertEqual(fields.first { $0.id == "custom-0" }?.value, "synthetic-account")
        XCTAssertNil(fields.first { $0.id == "custom-1" }?.value)
        XCTAssertNil(fields.first { $0.id == "password" }?.value)
        XCTAssertFalse(fields.contains { $0.name == "otp" })
        XCTAssertNil(fields.first { $0.id == "otp" }?.value)
        XCTAssertNotNil(fields.first { $0.id == "otp" }?.expiresAt)
        let json = String(decoding: try JSONEncoder().encode(details), as: UTF8.self)
        XCTAssertFalse(json.contains("synthetic-password"))
        XCTAssertFalse(json.contains("synthetic-pin"))
        XCTAssertFalse(json.contains("synthetic-seed"))
        let replay = await integration.handle(request(.credential, origin: "https://example.com", selection: selection))
        XCTAssertEqual(replay.result, .stale)
        let read = await integration.handle(request(.field, origin: "https://example.com",
            selection: try XCTUnwrap(details.selection), field: "custom-1"))
        XCTAssertEqual(read.value, "synthetic-pin")
        XCTAssertNil(read.credential)
        let copy = await integration.handle(request(.copyField, origin: "https://example.com",
            selection: try XCTUnwrap(read.selection), field: "password"))
        XCTAssertEqual(copy.result, .ok)
        XCTAssertEqual(copied, "synthetic-password")
        XCTAssertNil(copy.value)
        XCTAssertNil(copy.entry)
        let password = await integration.handle(request(.credential, origin: "https://example.com", selection: try XCTUnwrap(copy.selection)))
        XCTAssertEqual(password.credential?.password, item.password)
    }

    func testStandardProtectionAndOTPConfigurationStayOutOfBrowserMetadata() async throws {
        var item = entry()
        item.protectedStandardFields = [.title, .username, .notes]
        item.customFields = [
            CustomField(name: "TimeOtp-Secret-Base32", value: "synthetic-seed"),
            CustomField(name: "Other", value: "otpauth://totp/synthetic-seed")
        ]
        var hidden = entry()
        hidden.protectedStandardFields = [.website]
        let store = VaultStore(items: [item, hidden])
        let integration = await connected(store)
        let origin = "https://example.com"
        let found = await integration.handle(request(.find, origin: origin))
        XCTAssertEqual(found.matches?.count, 1)
        XCTAssertEqual(found.matches?.first?.username, "")
        let card = await integration.handle(request(.details, origin: origin, selection: found.matches?.first?.selection))
        let fields = try XCTUnwrap(card.entry?.fields)
        for id in ["title", "username", "notes"] {
            let field = try XCTUnwrap(fields.first { $0.id == id })
            XCTAssertTrue(field.isSensitive)
            XCTAssertNil(field.value)
        }
        let json = String(decoding: try JSONEncoder().encode([found, card]), as: UTF8.self)
        for secret in [item.title, item.username, item.notes, "synthetic-seed"] {
            XCTAssertFalse(json.contains(secret))
        }
        let notes = await integration.handle(request(.field, origin: origin, selection: card.selection, field: "notes"))
        XCTAssertEqual(notes.value, item.notes)
    }

    func testCardStatusChecksRotatedSelectionWithoutConsumingIt() async throws {
        let store = VaultStore(items: [entry()])
        let integration = await connected(store)
        let origin = "https://example.com"
        let found = await integration.handle(request(.find, origin: origin))
        let first = try XCTUnwrap(found.matches?.first?.selection)
        let card = await integration.handle(request(.details, origin: origin, selection: first))
        let status = request(.status, origin: origin, selection: try XCTUnwrap(card.selection))
        let expired = await integration.handle(request(.status, origin: origin, selection: first))
        XCTAssertEqual(expired.result, .stale)
        for _ in 0..<2 {
            let valid = await integration.handle(status)
            XCTAssertEqual(valid.result, .ok)
        }
        store.lock()
        store.unlock()
        await store.waitForUnlock()
        let stale = await integration.handle(status)
        XCTAssertEqual(stale.result, .stale)
    }

    func testDetailFieldAccessRejectsAnotherOriginAndLockedSession() async throws {
        let store = VaultStore(items: [entry()])
        let integration = await connected(store)
        let found = await integration.handle(request(.find, origin: "https://example.com"))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        let wrong = await integration.handle(request(.field, origin: "https://evil.example", selection: selection, field: "password"))
        XCTAssertEqual(wrong.result, .stale)
        XCTAssertNil(wrong.value)
        let again = await integration.handle(request(.find, origin: "https://example.com"))
        store.lock()
        let locked = await integration.handle(request(.details, origin: "https://example.com", selection: try XCTUnwrap(again.matches?.first?.selection)))
        XCTAssertEqual(locked.result, .locked)
        XCTAssertNil(locked.entry)
    }

    func testIdleDeadlineDuringApprovalDeniesPairing() async {
        let store = VaultStore(items: [entry()])
        var idle: TimeInterval = 0
        let monitor = VaultAutoLock(idleSeconds: { idle }) { [store] }
        let integration = BrowserIntegration(approval: { _, _, _ in
            idle = VaultAutoLock.idleTimeout
            return store
        }, start: { _ in nil }, checkIdle: monitor.checkIdle)
        integration.register(store)
        integration.setEnabled(true)
        await integration.waitForStartup()
        let response = await integration.handle(request(.pair))
        XCTAssertEqual(response.result, .denied)
        XCTAssertTrue(store.isLocked)
        XCTAssertEqual(integration.connectedBrowsers, 0)
    }

    func testPairingRequiresAnUnlockedVaultThroughoutApproval() async {
        let store = VaultStore(items: [entry()])
        var approvals = 0
        let integration = BrowserIntegration(approval: { _, _, _ in
            approvals += 1
            store.lock()
            return store
        }, start: { _ in nil })
        integration.register(store)
        integration.setEnabled(true)
        await integration.waitForStartup()
        let changed = await integration.handle(request(.pair))
        XCTAssertEqual(changed.result, .denied)
        let locked = await integration.handle(request(.pair))
        XCTAssertEqual(locked.result, .locked)
        XCTAssertEqual(approvals, 1)
        XCTAssertEqual(integration.connectedBrowsers, 0)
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
        for (command, revoke) in [(BrowserCommand.credential, false), (.credential, true),
                                  (.username, false), (.username, true), (.details, false), (.details, true),
                                  (.field, false), (.field, true), (.copyField, false), (.copyField, true)] {
            let repository = DelayedBrowserRepository(item: entry())
            let store = VaultStore()
            store.use(repository)
            store.unlock()
            await store.waitForUnlock()
            let integration = await connected(store)
            let found = await integration.handle(request(.find, origin: "https://example.com"))
            let selection = try XCTUnwrap(found.matches?.first?.selection)
            repository.delays = true
            let pending = Task { await integration.handle(request(command, origin: "https://example.com", selection: selection, field: "password")) }
            for _ in 0..<100 where repository.continuation == nil { await Task.yield() }
            let continuation = try XCTUnwrap(repository.continuation)
            if revoke { integration.revokeConnections() } else { store.autoLock() }
            continuation.resume()
            let response = await pending.value
            XCTAssertEqual(response.result, .stale)
            XCTAssertNil(response.credential)
            XCTAssertNil(response.username)
            XCTAssertNil(response.entry)
            XCTAssertNil(response.value)
        }
    }

    func testIdleDeadlineReachedDuringBrowserReadSuppressesTheResult() async throws {
        let repository = DelayedBrowserRepository(item: entry())
        let store = VaultStore()
        store.use(repository)
        store.unlock()
        await store.waitForUnlock()
        var idle = VaultAutoLock.idleTimeout - 1
        let monitor = VaultAutoLock(idleSeconds: { idle }) { [store] }
        let integration = await connected(store, checkIdle: monitor.checkIdle)
        let origin = "https://example.com"
        let matches = await integration.handle(request(.find, origin: origin))
        let selection = try XCTUnwrap(matches.matches?.first?.selection)
        repository.delays = true
        let pending = Task { await integration.handle(request(.credential, origin: origin, selection: selection)) }
        for _ in 0..<100 where repository.continuation == nil { await Task.yield() }
        let continuation = try XCTUnwrap(repository.continuation)
        idle = VaultAutoLock.idleTimeout
        continuation.resume()
        let response = await pending.value
        XCTAssertEqual(response.result, .stale)
        XCTAssertNil(response.credential)
        XCTAssertTrue(store.isLocked)
    }

    func testNewSearchInvalidatesPendingDetailRead() async throws {
        let repository = DelayedBrowserRepository(item: entry())
        let store = VaultStore()
        store.use(repository)
        store.unlock()
        await store.waitForUnlock()
        let integration = await connected(store)
        let found = await integration.handle(request(.find, origin: "https://example.com"))
        let selection = try XCTUnwrap(found.matches?.first?.selection)
        repository.delays = true
        let pending = Task { await integration.handle(request(.details, origin: "https://example.com", selection: selection)) }
        for _ in 0..<100 where repository.continuation == nil { await Task.yield() }
        let continuation = try XCTUnwrap(repository.continuation)
        _ = await integration.handle(request(.find, origin: "https://example.com"))
        continuation.resume()
        let response = await pending.value
        XCTAssertEqual(response.result, .stale)
        XCTAssertNil(response.entry)
        XCTAssertNil(response.selection)
    }

    func testOversizedDetailAndSecretFieldAreRejectedWithoutTruncation() async throws {
        var item = entry()
        item.notes = String(repeating: "a", count: BrowserTransport.maximumBytes)
        item.password = item.notes
        let store = VaultStore(items: [item])
        let integration = await connected(store)
        for (command, field) in [(BrowserCommand.details, Optional<String>.none), (.field, "password")] {
            let found = await integration.handle(request(.find, origin: "https://example.com"))
            let response = await integration.handle(request(command, origin: "https://example.com",
                selection: try XCTUnwrap(found.matches?.first?.selection), field: field))
            XCTAssertEqual(response.result, .tooLarge)
            XCTAssertNil(response.entry)
            XCTAssertNil(response.value)
            XCTAssertNil(response.selection)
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
        let next = try await Task.detached { try BrowserTransport.exchange(find, directory: directory) }.value
        let usernameRequest = request(.username, origin: "https://example.com", selection: try XCTUnwrap(next.matches?.first?.selection))
        let username = try await Task.detached { try BrowserTransport.exchange(usernameRequest, directory: directory) }.value
        XCTAssertEqual(username.username, "synthetic-user")
        XCTAssertNil(username.credential)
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
