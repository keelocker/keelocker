import AppKit
import XCTest
@testable import KeeLocker

@MainActor
final class ClipboardTests: XCTestCase {
    func testClipboardChangesUseOriginalCopyTimeAndInvalidateEarlierTimer() {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        fixture.owner.copy("synthetic")
        fixture.policy.clearOnLock = false
        fixture.owner.clearForLock()
        fixture.clock.now = 5
        fixture.policy.clipboardSeconds = 60
        fixture.owner.rescheduleCleanup()
        XCTAssertEqual(fixture.clock.delays, [30, 55])
        fixture.clock.run(0)
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic")
        fixture.clock.now = 31
        fixture.policy.clipboardSeconds = 15
        fixture.owner.rescheduleCleanup()
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
    }

    func testSleepClearsOnlyEnabledOwnedClipboard() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        let workspace = NotificationCenter()
        let monitor = VaultAutoLock(idleSeconds: { 0 }, onLock: fixture.owner.clearForLock, stores: { [] })
        monitor.start(workspace: workspace, distributed: NotificationCenter())
        func sleepMac() { workspace.post(name: NSWorkspace.willSleepNotification, object: nil) }
        fixture.owner.copy("synthetic")
        sleepMac()
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
        fixture.owner.copy("synthetic")
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setString("external", forType: .string)
        sleepMac()
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "external")
        fixture.owner.copy("opt-out")
        fixture.policy.clearClipboard = false
        sleepMac()
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "opt-out")
    }

    func testConfirmedTerminationClearsPasswordsCodesAndProtectedFields() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }

        for value in ["synthetic-password", "123456", "synthetic-protected-field"] {
            XCTAssertTrue(fixture.owner.copy(value))
            XCTAssertEqual(fixture.pasteboard.string(forType: .string), value)
            fixture.owner.clearOwnedValue()
            XCTAssertNil(fixture.pasteboard.string(forType: .string))
        }
    }

    func testNormalCleanupRemainsScheduledUntilTerminationIsConfirmed() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        fixture.owner.copy("synthetic-password")
        XCTAssertEqual(fixture.clock.delays, [30])

        // A cancelled Quit never calls clearOwnedValue.
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic-password")
        fixture.clock.run(0)
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
    }

    func testLaterExternalValueSurvivesBothTimerAndTerminationEvenWhenIdentical() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        for externalValue in ["synthetic-external-value", "synthetic-password"] {
            fixture.owner.copy("synthetic-password")
            fixture.pasteboard.clearContents()
            XCTAssertTrue(fixture.pasteboard.setString(externalValue, forType: .string))
            fixture.owner.clearOwnedValue()
            XCTAssertEqual(fixture.pasteboard.string(forType: .string), externalValue)
            fixture.clock.run(fixture.clock.delays.count - 1)
            XCTAssertEqual(fixture.pasteboard.string(forType: .string), externalValue)
        }
    }

    func testOlderTimerCannotClearANewerCopyFromAnotherDetailView() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        fixture.owner.copy("synthetic-first-password")
        fixture.owner.copy("synthetic-second-password")
        fixture.clock.run(0)
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic-second-password")
        fixture.clock.run(1)
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
    }

    func testDisabledClearingPreservesCopyOnQuitAndDoesNotScheduleATimer() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        fixture.policy.clearClipboard = false
        fixture.owner.copy("synthetic-opt-out-password")
        XCTAssertTrue(fixture.clock.delays.isEmpty)
        fixture.owner.clearOwnedValue()
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic-opt-out-password")
        fixture.policy.clearClipboard = true
        fixture.owner.clearOwnedValue()
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
    }

    func testDisablingClearingAfterCopyIsRespectedByTimerAndQuit() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        fixture.owner.copy("synthetic-password")
        fixture.policy.clearClipboard = false
        fixture.clock.run(0)
        fixture.owner.clearOwnedValue()
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic-password")
        fixture.policy.clearClipboard = true
        fixture.owner.clearOwnedValue()
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
    }

    func testTerminationWithoutOwnershipPreservesExistingClipboard() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        XCTAssertTrue(fixture.pasteboard.setString("synthetic-external-value", forType: .string))
        fixture.owner.clearOwnedValue()
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic-external-value")
    }

    func testEmptyCopyDoesNotReplaceOwnedValueOrItsTimer() async {
        let fixture = SyntheticClipboard()
        defer { fixture.pasteboard.releaseGlobally() }
        fixture.owner.copy("synthetic-password")
        XCTAssertFalse(fixture.owner.copy(""))
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "synthetic-password")
        XCTAssertEqual(fixture.clock.delays, [30])
        fixture.clock.run(0)
        XCTAssertNil(fixture.pasteboard.string(forType: .string))
    }

    func testCopyAndCleanupRestrictPasteboardToCurrentHostOnly() async {
        let pasteboard = NSPasteboard(name: .init("KeeLockerTests.Clipboard.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let recorded = RecordingPasteboard(underlying: pasteboard)
        let policy = SecuritySettings()
        let clock = SyntheticClipboardClock()
        let owner = ClipboardOwner(pasteboard: recorded, settings: policy, now: { clock.now },
                                   scheduleCleanup: { delay, cleanup in clock.schedule(delay, cleanup) })

        XCTAssertTrue(owner.copy("synthetic-password"))
        XCTAssertEqual(pasteboard.string(forType: .string), "synthetic-password")
        XCTAssertEqual(recorded.preparedOptions, [.currentHostOnly])

        XCTAssertFalse(owner.copy(""))
        XCTAssertEqual(recorded.preparedOptions, [.currentHostOnly])

        clock.run(0)
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(recorded.preparedOptions, [.currentHostOnly, .currentHostOnly])

        XCTAssertTrue(owner.copy("synthetic-otp"))
        XCTAssertEqual(recorded.preparedOptions, [.currentHostOnly, .currentHostOnly, .currentHostOnly])
        owner.clearForLock()
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(recorded.preparedOptions, [.currentHostOnly, .currentHostOnly, .currentHostOnly, .currentHostOnly])

        XCTAssertTrue(owner.copy("synthetic-external-check"))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("external-value", forType: .string))
        owner.clearOwnedValue()
        XCTAssertEqual(pasteboard.string(forType: .string), "external-value")
        XCTAssertEqual(recorded.preparedOptions.count, 5)
    }
}

final class ItemEditingDraftTests: XCTestCase {
    func testTagDelimitersCommitUniqueTokensAndSaveIncludesUnfinishedInput() {
        var item = VaultItem.empty
        item.tags = ["original"]
        item.isFavorite = true
        var draft = ItemEditingDraft(item)

        draft.enterTags(" work, Work; personal\t\n ; travel ")
        XCTAssertEqual(draft.tags, ["original", "work", "personal"])
        XCTAssertEqual(draft.item.tags, ["original"])
        XCTAssertEqual(draft.tagInput, " travel ")
        let saved = draft.savedItem
        XCTAssertEqual(saved.tags, ["original", "work", "personal", "travel"])
        XCTAssertTrue(saved.isFavorite)
        XCTAssertEqual(saved.id, item.id)
        XCTAssertEqual(draft.tagInput, " travel ")
    }

    func testReservedFavoriteMarkerCannotBeSilentlySavedAsATag() {
        var draft = ItemEditingDraft()
        draft.enterTags(" KeeLocker:Favorite ")
        XCTAssertTrue(draft.hasReservedTag)
        draft.enterTags("KeeLocker:Favorite;")
        XCTAssertTrue(draft.hasReservedTag)
        draft.removeTag("KeeLocker:Favorite")
        XCTAssertFalse(draft.hasReservedTag)
        XCTAssertFalse(draft.savedItem.isFavorite)
        XCTAssertNil(VaultTagChange(tag: "work", replacement: "KeeLocker:Favorite"))
        draft.commitTag("keelocker:favorite")
        XCTAssertTrue(draft.hasReservedTag)
        var imported = VaultItem.empty
        imported.tags = ["keelocker:favorite"]
        XCTAssertFalse(ItemEditingDraft(imported).hasReservedTag)
    }

    func testExistingDuplicateTagsCanBeRemovedAndSuggestionsExcludeSelectedTags() {
        var item = VaultItem.empty
        item.tags = ["Steam", "steam", "  Steam  "]
        var draft = ItemEditingDraft(item)
        XCTAssertEqual(draft.tags, ["Steam"])
        draft.item.title = "Edited title"
        XCTAssertEqual(draft.savedItem.tags, item.tags)
        draft.enterTags("sT")
        var other = VaultItem.empty
        other.tags = ["Steam", "Steam Bots", "steam bots", "Work"]
        let available = VaultTagSummary.catalog(for: [other])
        XCTAssertEqual(draft.tagSuggestions(from: available), ["Steam Bots"])
        draft.commitTag("Steam Bots")
        draft.removeTag("Steam")
        XCTAssertEqual(draft.savedItem.tags, ["Steam Bots"])
        XCTAssertTrue(draft.tagInput.isEmpty)
    }

    func testCancelAndSwitchReplaceTheEntireDraft() {
        var first = VaultItem.empty
        first.tags = ["first", "entry"]
        var draft = ItemEditingDraft(first)
        XCTAssertEqual(draft.tags, ["first", "entry"])
        draft.enterTags("another; unfinished")
        draft.item.isFavorite = true

        draft = ItemEditingDraft()
        XCTAssertTrue(draft.tagInput.isEmpty)
        XCTAssertTrue(draft.tags.isEmpty)
        XCTAssertTrue(draft.item.tags.isEmpty)
        XCTAssertFalse(draft.item.isFavorite)
        XCTAssertEqual(first.tags, ["first", "entry"])

        var second = VaultItem.empty
        second.tags = ["second"]
        draft = ItemEditingDraft(second)
        XCTAssertEqual(draft.tags, ["second"])
        XCTAssertEqual(draft.savedItem.tags, ["second"])
        XCTAssertEqual(draft.savedItem.id, second.id)
    }

    func testNewFavoriteDraftCanSaveWithoutTags() {
        var item = VaultItem.empty
        item.isFavorite = true
        var draft = ItemEditingDraft(item)
        draft.enterTags(" ; \n ; ")
        XCTAssertTrue(draft.savedItem.tags.isEmpty)
        XCTAssertTrue(draft.savedItem.isFavorite)
    }
}

@MainActor
private final class SyntheticClipboard {
    let pasteboard = NSPasteboard(name: .init("KeeLockerTests.Clipboard.\(UUID().uuidString)"))
    let policy = SecuritySettings()
    let clock = SyntheticClipboardClock()
    let owner: ClipboardOwner

    init() {
        let clock = clock
        owner = ClipboardOwner(pasteboard: pasteboard, settings: policy, now: { clock.now },
                               scheduleCleanup: { delay, cleanup in clock.schedule(delay, cleanup) })
    }
}

private final class RecordingPasteboard: ClipboardPasteboard {
    let underlying: NSPasteboard
    private(set) var preparedOptions: [NSPasteboard.ContentsOptions] = []

    init(underlying: NSPasteboard) {
        self.underlying = underlying
    }

    var changeCount: Int { underlying.changeCount }

    @discardableResult
    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int {
        preparedOptions.append(options)
        return underlying.prepareForNewContents(with: options)
    }

    @discardableResult
    func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool {
        underlying.setString(string, forType: dataType)
    }
}

@MainActor
private final class SyntheticClipboardClock {
    var now: TimeInterval = 0
    private(set) var delays: [TimeInterval] = []
    private var cleanups: [@MainActor @Sendable () -> Void] = []

    func schedule(_ delay: TimeInterval, _ cleanup: @escaping @MainActor @Sendable () -> Void) {
        delays.append(delay)
        cleanups.append(cleanup)
    }

    func run(_ index: Int) { cleanups[index]() }
}
