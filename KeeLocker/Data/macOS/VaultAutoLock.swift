import AppKit

@MainActor
final class VaultAutoLock {
    static let shared = VaultAutoLock {
        VaultApplicationDelegate.guards.compactMap { $0.value?.store }
    }
    static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    static let idleTimeout: TimeInterval = 5 * 60

    private let stores: () -> [VaultStore]
    private let idleSeconds: () -> TimeInterval
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var handledIdle = false

    init(idleSeconds: @escaping () -> TimeInterval = {
        // kCGAnyInputEventType is a C macro. Only ask for elapsed time.
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)
    }, stores: @escaping () -> [VaultStore]) {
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
            MainActor.assumeIsolated { self?.lockAll() }
        }
        observers.append((center, observer))
    }

    func checkIdle() {
        guard idleSeconds() >= Self.idleTimeout else { handledIdle = false; return }
        if handledIdle {
            // A new window or a fresh unlock can arrive between timer ticks.
            guard stores().contains(where: { !$0.isLocked || $0.state == .unlocking }) else { return }
        }
        handledIdle = true
        lockAll()
    }

    private func lockAll() {
        for store in stores() { store.autoLock() }
        VaultDialogs.dismissForAutoLock()
    }

    deinit {
        timer?.invalidate()
        for (center, observer) in observers { center.removeObserver(observer) }
    }
}
