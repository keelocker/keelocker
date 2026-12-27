import AppKit

protocol ClipboardPasteboard: AnyObject {
    var changeCount: Int { get }
    @discardableResult
    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int
    @discardableResult
    func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool
}

extension NSPasteboard: ClipboardPasteboard {}

/// Owns only the latest value copied by this process, without retaining its contents.
@MainActor
final class ClipboardOwner {
    typealias CleanupScheduler = (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void

    static let shared = ClipboardOwner(settings: .shared)

    private let pasteboard: any ClipboardPasteboard
    private let settings: SecuritySettings
    private let now: () -> TimeInterval
    private var copiedAt: TimeInterval = 0
    private var cleanupID = UUID()
    private let scheduleCleanup: CleanupScheduler
    private var ownedChangeCount: Int?

    init(pasteboard: any ClipboardPasteboard = NSPasteboard.general,
         settings: SecuritySettings,
         now: @escaping () -> TimeInterval = { Date.timeIntervalSinceReferenceDate },
         scheduleCleanup: @escaping CleanupScheduler = { delay, cleanup in
             DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay) { cleanup() }
         }) {
        self.pasteboard = pasteboard
        self.settings = settings
        self.now = now
        self.scheduleCleanup = scheduleCleanup
    }

    @discardableResult
    func copy(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        ownedChangeCount = nil
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.setString(value, forType: .string) else { return false }
        ownedChangeCount = pasteboard.changeCount
        copiedAt = now()
        rescheduleCleanup()
        return true
    }

    func rescheduleCleanup() {
        cleanupID = UUID()
        guard let changeCount = ownedChangeCount, settings.clearClipboard else { return }
        let remaining = TimeInterval(settings.clipboardSeconds) - max(0, now() - copiedAt)
        guard remaining > 0 else { clearIfOwned(changeCount); return }
        scheduleCleanup(remaining) { [weak self, cleanupID] in
            guard self?.cleanupID == cleanupID else { return }
            self?.clearIfOwned(changeCount)
        }
    }

    func clearForLock() {
        if settings.clearOnLock { clearOwnedValue() }
    }

    /// A cancelled Quit keeps its timer.
    func clearOwnedValue() {
        guard let ownedChangeCount else { return }
        clearIfOwned(ownedChangeCount)
    }

    private func clearIfOwned(_ changeCount: Int) {
        guard ownedChangeCount == changeCount else { return }
        guard pasteboard.changeCount == changeCount else {
            ownedChangeCount = nil
            return
        }
        guard settings.clearClipboard else { return }
        ownedChangeCount = nil
        pasteboard.prepareForNewContents(with: .currentHostOnly)
    }
}
