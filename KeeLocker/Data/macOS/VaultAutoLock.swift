import AppKit
import Observation

@MainActor @Observable
final class SecuritySettings {
    static let shared: SecuritySettings = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo-vault"),
           ProcessInfo.processInfo.environment["KEELOCKER_TEST_LOCK_ID"] != nil {
            return SecuritySettings()
        }
        #endif
        return SecuritySettings(defaults: .standard)
    }()
    static let idleChoices = [1, 3, 5, 10, 15, 30, 60, 120, 180, 0]
    static let clipboardChoices = [10, 15, 30, 60, 120, 300]

    private let defaults: UserDefaults?
    var idleMinutes: Int { didSet { defaults?.set(idleMinutes, forKey: "autoLockMinutes") } }
    var lockOnSleep: Bool { didSet { defaults?.set(lockOnSleep, forKey: "lockOnSleep") } }
    var lockOnScreenLock: Bool { didSet { defaults?.set(lockOnScreenLock, forKey: "lockOnScreenLock") } }
    var clearClipboard: Bool { didSet { defaults?.set(clearClipboard, forKey: "clearClipboard") } }
    var clearOnLock: Bool { didSet { defaults?.set(clearOnLock, forKey: "clearClipboardOnLock") } }
    var clipboardSeconds: Int { didSet { defaults?.set(clipboardSeconds, forKey: "clipboardSeconds") } }

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        // Missing or unsupported values must never opt the user out of locking.
        let minutes = defaults?.object(forKey: "autoLockMinutes") as? Int ?? 5
        idleMinutes = Self.idleChoices.contains(minutes) ? minutes : 5
        let seconds = defaults?.object(forKey: "clipboardSeconds") as? Int ?? 30
        clipboardSeconds = Self.clipboardChoices.contains(seconds) ? seconds : 30
        lockOnSleep = defaults?.object(forKey: "lockOnSleep") as? Bool ?? true
        lockOnScreenLock = defaults?.object(forKey: "lockOnScreenLock") as? Bool ?? true
        clearClipboard = defaults?.object(forKey: "clearClipboard") as? Bool ?? true
        clearOnLock = defaults?.object(forKey: "clearClipboardOnLock") as? Bool ?? true
    }
}

@MainActor
final class VaultAutoLock {
    static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    private let settings: SecuritySettings

    private let stores: () -> [VaultStore]
    private let onLock: () -> Void
    private let idleSeconds: () -> TimeInterval
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var handledIdle = false

    init(settings: SecuritySettings? = nil, idleSeconds: @escaping () -> TimeInterval = {
        // kCGAnyInputEventType is a C macro. Only ask for elapsed time.
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)
    }, onLock: @escaping () -> Void = {}, stores: @escaping () -> [VaultStore]) {
        self.settings = settings ?? SecuritySettings()
        self.onLock = onLock
        self.idleSeconds = idleSeconds
        self.stores = stores
    }

    func start(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
               distributed: NotificationCenter = DistributedNotificationCenter.default()) {
        guard timer == nil else { return }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observe(name, in: workspace)
        }
        // Fast user switching and locking the current screen are distinct.
        observe(Self.screenLocked, in: distributed)
        #if DEBUG
        // Exercise the real distributed notification path without broadcasting
        // a system lock to unrelated apps during native UI tests.
        if ProcessInfo.processInfo.arguments.contains("--demo-vault"),
           let id = ProcessInfo.processInfo.environment["KEELOCKER_TEST_LOCK_ID"].flatMap(UUID.init(uuidString:)) {
            observe(Notification.Name("KeeLockerUITests.Lock." + id.uuidString), in: distributed)
        }
        #endif
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIdle() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    private func observe(_ name: Notification.Name, in center: NotificationCenter) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if name == NSWorkspace.willSleepNotification && !self.settings.lockOnSleep { return }
                if name == Self.screenLocked && !self.settings.lockOnScreenLock { return }
                self.lockAll()
            }
        }
        observers.append((center, observer))
    }

    func checkIdle() {
        guard settings.idleMinutes > 0, idleSeconds() >= TimeInterval(settings.idleMinutes * 60) else {
            handledIdle = false
            return
        }
        if handledIdle {
            // A new window or a fresh unlock can arrive between timer ticks.
            guard stores().contains(where: { !$0.isLocked || $0.state == .unlocking }) else { return }
        }
        handledIdle = true
        lockAll()
    }

    private func lockAll() {
        for store in stores() { store.autoLock() }
        onLock()
    }

    deinit {
        timer?.invalidate()
        for (center, observer) in observers { center.removeObserver(observer) }
    }
}
