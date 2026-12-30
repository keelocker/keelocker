import XCTest
import AppKit
import Carbon

@MainActor
final class ToolbarHoverUITests: XCTestCase {
    func testAutoLockHidesDraftAndResumesUnfinishedTags() {
        useASCIIKeyboard()
        let app = XCUIApplication()
        let id = UUID().uuidString
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault", "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launchEnvironment["KEELOCKER_TEST_LOCK_ID"] = id
        app.launch()
        app.activate()
        defer { app.terminate() }

        let add = app.buttons["toolbar.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let input = app.textFields["entry.tagInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.click()
        input.typeText("123")
        XCTAssertTrue(waitForValue("123", on: input))
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("KeeLockerUITests.Lock." + id), object: nil, userInfo: nil, deliverImmediately: true)
        XCTAssertTrue(app.staticTexts["KeeLocker is locked"].waitForExistence(timeout: 5))
        XCTAssertFalse(input.exists)
        XCTAssertFalse(app.buttons["sidebar.lock"].exists)
        app.buttons["Unlock vault"].click()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue("123", on: input))
        app.buttons["Cancel"].click()
        XCTAssertTrue(app.buttons["sidebar.lock"].waitForExistence(timeout: 5))
    }

    func testAttachmentConflictRetriesNameAndDismissesOnLock() throws {
        useASCIIKeyboard()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("synthetic.kdbx")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("KeeLockerTests/Fixtures/review-attachments.kdbx")
        try FileManager.default.copyItem(at: fixture, to: source)
        let file = directory.appendingPathComponent("a.bin")
        try Data([1, 2]).write(to: file)
        let app = XCUIApplication()
        let lockID = UUID().uuidString
        // The isolated lock notification is registered only in debug demo sessions.
        app.launchArguments = ["--demo-vault", "--disable-updates", "--ignore-last-vault", "--disable-touch-id",
                               "-automaticallyDownloadWebsiteIcons", "NO", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["KEELOCKER_TEST_LOCK_ID"] = lockID
        app.launch()
        app.activate()
        defer { app.terminate() }

        func choose(_ url: URL) {
            let open = app.buttons["OKButton"]
            XCTAssertTrue(open.waitForExistence(timeout: 5))
            app.typeKey("g", modifierFlags: [.command, .shift])
            let path = app.textFields["PathTextField"]
            XCTAssertTrue(path.waitForExistence(timeout: 3))
            path.typeKey("a", modifierFlags: .command)
            path.typeText(url.path)
            path.typeKey(.return, modifierFlags: [])
            let ready = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: open)
            wait(for: [ready], timeout: 5)
            open.click()
        }
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        app.typeKey("o", modifierFlags: .command)
        choose(source)
        let password = app.secureTextFields["Master Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.typeText("fixture-password")
        app.buttons["Unlock"].click()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "A,")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.rightClick()
        app.windows.menuItems["Attachments & History…"].click()
        let add = app.buttons["Add Attachment…"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        choose(file)
        XCTAssertTrue(app.dialogs.buttons["Replace"].waitForExistence(timeout: 5))
        app.dialogs.buttons["Keep Both…"].click()
        let name = app.textFields.matching(NSPredicate(format: "label == %@", "Attachment name")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.typeKey("a", modifierFlags: .command)
        name.typeText("b.bin")
        app.dialogs.buttons["Add"].click()
        XCTAssertTrue(app.staticTexts["This name is already in use. Enter a different name."].waitForExistence(timeout: 3))
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("KeeLockerUITests.Lock." + lockID), object: nil, userInfo: nil, deliverImmediately: true)
        XCTAssertTrue(app.staticTexts["KeeLocker is locked"].waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists)
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: fixture))
    }

    func testAutoLockDismissesTagDialog() {
        let app = XCUIApplication()
        let preferences = isolateSidebarPreferences(for: app)
        let id = UUID().uuidString
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launchEnvironment["KEELOCKER_TEST_LOCK_ID"] = id
        app.launch()
        app.activate()
        defer {
            app.terminate()
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }
        let groups = app.buttons["sidebar.section.groups"]
        XCTAssertTrue(groups.waitForExistence(timeout: 5))
        groups.click()
        let travel = app.buttons["sidebar.tag.travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
        travel.rightClick()
        app.windows.menuItems["Rename Tag"].click()
        let name = app.textFields.matching(NSPredicate(format: "label == %@", "Tag name")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("KeeLockerUITests.Lock." + id), object: nil, userInfo: nil, deliverImmediately: true)
        XCTAssertTrue(app.staticTexts["KeeLocker is locked"].waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists)
        app.buttons["Unlock vault"].click()
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
    }

    func testSecuritySettingsOfferLongTimeoutsAndNever() {
        let app = XCUIApplication()
        let id = UUID().uuidString
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault", "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launchEnvironment["KEELOCKER_TEST_LOCK_ID"] = id
        app.launch()
        app.activate()
        defer { app.terminate() }
        app.menuBars.menuBarItems["KeeLocker"].click()
        app.menuItems["Settings…"].click()
        let security = app.toolbars.buttons["Security"]
        XCTAssertTrue(security.waitForExistence(timeout: 5))
        security.click()
        let picker = app.popUpButtons["settings.autoLock"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, "5 minutes")
        XCTAssertTrue(app.switches["settings.concealUsernames"].isHittable)
        picker.click()
        for choice in ["1 hour", "2 hours", "3 hours", "Never"] {
            XCTAssertTrue(app.menuItems[choice].exists)
        }
        app.typeKey(.escape, modifierFlags: [])
        app.toolbars.buttons["General"].click()
    }

    func testUpdateChannelSettingsLight() {
        updateChannelSettings(appearance: "light")
    }

    func testUpdateChannelSettingsDark() {
        updateChannelSettings(appearance: "dark")
    }

    private func updateChannelSettings(appearance: String) {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault", "-appearance", appearance,
                               "-updateChannel", "stable", "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        app.menuBars.menuBarItems["KeeLocker"].click()
        app.menuItems["Settings…"].click()
        app.toolbars.buttons["General"].click()
        let picker = app.popUpButtons["settings.updateChannel"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(picker.isHittable)
        picker.click()
        app.menuItems["Beta"].click()
        XCTAssertTrue(app.staticTexts["Receive stable releases and beta versions. Beta versions may contain unfinished features."].exists)
        let settingsWindow = app.windows.containing(.popUpButton, identifier: "settings.updateChannel").firstMatch
        let attachment = XCTAttachment(screenshot: settingsWindow.screenshot())
        attachment.name = "update-channel-\(appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
        picker.click()
        app.menuItems["Stable"].click()
        XCTAssertTrue(app.staticTexts["Receive stable releases only. Switching from Beta waits for a newer stable release."].exists)
    }

    func testVaultFooterSettingsAndLock() {
        vaultFooterSettingsAndLock(appearance: "light")
    }

    func testVaultFooterSettingsAndLockDark() {
        vaultFooterSettingsAndLock(appearance: "dark")
    }

    private func vaultFooterSettingsAndLock(appearance: String) {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault", "-automaticallyDownloadWebsiteIcons", "NO",
                               "-appearance", appearance]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let name = app.descendants(matching: .any).matching(identifier: "sidebar.vaultName").firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sidebar.vaultName"].exists)
        let settings = app.buttons["sidebar.settings"]
        XCTAssertTrue(settings.isHittable)
        for (icon, button) in [("settings", settings), ("lock", app.buttons["sidebar.lock"])] {
            name.hover()
            let idle = button.screenshot()
            button.hover()
            let hovered = button.screenshot()
            for (state, screenshot) in [("idle", idle), ("hover", hovered)] {
                let attachment = XCTAttachment(screenshot: screenshot)
                attachment.name = "footer-\(icon)-\(appearance)-\(state)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertNotEqual(idle.pngRepresentation, hovered.pngRepresentation,
                              "\(icon) must visibly respond to pointer hover")
        }
        settings.click()
        app.toolbars.buttons["General"].click()
        XCTAssertTrue(app.switches["settings.automaticWebsiteIcons"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.activate()
        let lock = app.buttons["sidebar.lock"]
        XCTAssertTrue(lock.waitForExistence(timeout: 5))
        XCTAssertTrue(lock.isHittable)
        let footer = XCTAttachment(screenshot: app.screenshot())
        footer.name = "vault-footer-\(appearance)"
        footer.lifetime = .keepAlways
        add(footer)
        lock.click()
        XCTAssertTrue(app.staticTexts["KeeLocker is locked"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "sidebar.vaultName").firstMatch.exists)
    }

    func testRecoveryCopyAndRecycleBinNativeFlow() throws {
        try recoveryCopyAndRecycleBinNativeFlow(appearance: "light")
    }

    func testRecoveryCopyAndRecycleBinNativeFlowDark() throws {
        try recoveryCopyAndRecycleBinNativeFlow(appearance: "dark")
    }

    private func useASCIIKeyboard() {
        let previousInput = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let asciiInput = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        XCTAssertEqual(TISSelectInputSource(asciiInput), noErr)
        addTeardownBlock { TISSelectInputSource(previousInput) }
    }

    private func recoveryCopyAndRecycleBinNativeFlow(appearance: String) throws {
        useASCIIKeyboard()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("native-safety.kdbx")
        let destination = directory.appendingPathComponent("recovered.kdbx")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("KeeLockerTests/Fixtures/interop.kdbx")
        try FileManager.default.copyItem(at: fixture, to: source)
        let originalBytes = try Data(contentsOf: source)
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--ignore-last-vault", "--disable-touch-id", "-automaticallyDownloadWebsiteIcons", "NO",
                               "-appearance", appearance]
        app.launch()
        app.activate()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["Open Vault…"].waitForExistence(timeout: 5))
        app.buttons["Open Vault…"].click()
        let choose = app.buttons["OKButton"]
        XCTAssertTrue(choose.waitForExistence(timeout: 3))
        app.outlines["ListView"].click()
        app.typeText("/")
        let path = app.textFields["PathTextField"]
        XCTAssertTrue(path.waitForExistence(timeout: 3))
        path.click()
        path.typeKey("a", modifierFlags: .command)
        path.typeText(source.path)
        path.typeKey(.return, modifierFlags: [])
        choose.click()
        let password = app.secureTextFields["Master Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 3))
        password.typeText("fixture-password")
        app.buttons["Unlock"].click()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 15))
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "GitHub тест 🔐,")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.rightClick()
        app.windows.menuItems["Delete"].click()
        let trash = app.dialogs.buttons["Move to Recycle Bin"]
        XCTAssertTrue(trash.waitForExistence(timeout: 3))
        trash.click()
        let bin = app.descendants(matching: .any).matching(identifier: "sidebar.recycleBin").firstMatch
        XCTAssertTrue(bin.waitForExistence(timeout: 10))
        bin.click()
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        let beforeCancelledDeletion = try Data(contentsOf: source)
        entry.rightClick()
        app.windows.menuItems["Delete Permanently…"].click()
        XCTAssertTrue(app.dialogs.buttons["Delete Permanently"].waitForExistence(timeout: 3))
        app.dialogs.buttons["Cancel"].click()
        XCTAssertEqual(try Data(contentsOf: source), beforeCancelledDeletion)
        entry.rightClick()
        XCTAssertTrue(app.menuItems["Restore"].waitForExistence(timeout: 3))
        app.menuItems["Restore"].click()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "All items,")).firstMatch.click()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        let restored = try runKeePassXC(["show", "-q", source.path, "Work/Shared/GitHub тест 🔐"])
        XCTAssertTrue(restored.contains("developer@example.test"))

        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Recovery Copies…"].click()
        let original = app.descendants(matching: .any).matching(identifier: "recovery.original").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        original.click()
        let recoveryPassword = app.secureTextFields["recovery.password"]
        XCTAssertTrue(recoveryPassword.waitForExistence(timeout: 3))
        recoveryPassword.click()
        recoveryPassword.typeText("fixture-password")
        let normal = XCTAttachment(screenshot: app.screenshot())
        normal.name = "recovery-copies-\(appearance)-normal"
        normal.lifetime = .keepAlways
        add(normal)
        app.buttons["recovery.restore"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        XCTAssertTrue(path.waitForExistence(timeout: 3))
        path.click()
        app.typeKey("a", modifierFlags: .command)
        path.typeText(destination.path)
        app.typeKey(.return, modifierFlags: [])
        let save = app.buttons["OKButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.click()
        let copied = expectation(for: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: destination.path)
        }, evaluatedWith: nil)
        wait(for: [copied], timeout: 15)
        XCTAssertEqual(try Data(contentsOf: destination), originalBytes)
        XCTAssertNotEqual(try Data(contentsOf: source), originalBytes)
        XCTAssertTrue(app.buttons["recovery.done"].isHittable)
        let restoredCopy = XCTAttachment(screenshot: app.screenshot())
        restoredCopy.name = "recovery-copies-\(appearance)-restored"
        restoredCopy.lifetime = .keepAlways
        add(restoredCopy)
        app.buttons["recovery.done"].click()
    }

    func testTagEditorCreatesUniqueRemovableTokensAndSavesPendingInput() {
        useASCIIKeyboard()
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let add = app.buttons["toolbar.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let input = app.textFields["entry.tagInput"]
        XCTAssertTrue(input.exists)
        input.click()
        input.typeText("zz")
        XCTAssertTrue(waitForValue("zz", on: input))
        input.typeText(",zz;yy;")
        let token = app.buttons.matching(identifier: "entry.removeTag.zz")
        XCTAssertEqual(token.count, 1)
        app.buttons["entry.removeTag.yy"].click()
        XCTAssertFalse(app.buttons["entry.removeTag.yy"].exists)

        input.click()
        input.typeText("trav")
        let travel = app.buttons["entry.suggestedTag.travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
        travel.click()
        XCTAssertTrue(app.buttons["entry.removeTag.travel"].exists)

        input.click()
        input.typeText("wor")
        XCTAssertTrue(app.buttons["entry.suggestedTag.work"].waitForExistence(timeout: 5))
        input.typeKey(.downArrow, modifierFlags: [])
        input.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["entry.removeTag.work"].exists)

        input.click()
        input.typeText("xx")
        app.buttons["Save"].click()
        XCTAssertTrue(app.buttons["entry.filterTag.xx"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["entry.filterTag.zz"].exists)
        XCTAssertFalse(app.buttons["entry.filterTag.yy"].exists)
    }

    func testSidebarAndEntryTagsFilterAcrossGroups() {
        let app = XCUIApplication()
        let preferences = isolateSidebarPreferences(for: app)
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer {
            app.terminate()
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }

        let groupsHeader = app.buttons["sidebar.section.groups"]
        XCTAssertTrue(groupsHeader.waitForExistence(timeout: 5))
        groupsHeader.click()
        XCTAssertTrue(waitForValue("Collapsed", on: groupsHeader))

        let sidebarPersonal = app.buttons["sidebar.tag.personal"]
        XCTAssertTrue(sidebarPersonal.waitForExistence(timeout: 5))
        XCTAssertTrue(sidebarPersonal.isHittable)
        sidebarPersonal.click()
        XCTAssertTrue(app.staticTexts["Tag: personal"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 logins"].exists)
        let tagsHeader = app.buttons["sidebar.section.tags"]
        tagsHeader.click()
        XCTAssertTrue(sidebarPersonal.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Tag: personal"].exists)
        tagsHeader.click()
        XCTAssertTrue(sidebarPersonal.waitForExistence(timeout: 5))
        app.buttons["Clear tag filter"].click()
        XCTAssertTrue(app.staticTexts["9 logins"].waitForExistence(timeout: 5))

        groupsHeader.click()
        let finance = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "sidebar.group.", "Finance"
        )).firstMatch
        XCTAssertTrue(finance.waitForExistence(timeout: 5))
        finance.click()
        groupsHeader.click()
        XCTAssertTrue(finance.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 logins"].exists)
        XCTAssertTrue(sidebarPersonal.exists)
        groupsHeader.click()
        XCTAssertTrue(finance.waitForExistence(timeout: 5))
        let wise = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wise")).firstMatch
        XCTAssertTrue(wise.waitForExistence(timeout: 5))
        wise.click()
        let travel = app.buttons["entry.filterTag.travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
        let sidebarTravel = app.buttons["sidebar.tag.travel"]
        tagsHeader.click()
        XCTAssertTrue(sidebarTravel.waitForNonExistence(timeout: 5))
        travel.click()

        XCTAssertTrue(app.staticTexts["Tag: travel"].waitForExistence(timeout: 5))
        XCTAssertTrue(sidebarTravel.waitForExistence(timeout: 5))
        XCTAssertTrue(sidebarTravel.isSelected)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Air France")).firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Booking.com")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["3 logins"].exists)
        tagsHeader.click()
        XCTAssertTrue(sidebarTravel.waitForNonExistence(timeout: 5))
        travel.click()
        XCTAssertTrue(sidebarTravel.waitForExistence(timeout: 5))
        XCTAssertTrue(sidebarTravel.isSelected)
        app.buttons["Clear tag filter"].click()
        XCTAssertTrue(app.staticTexts["9 logins"].waitForExistence(timeout: 5))
    }

    func testEntryGroupRevealsAndSelectsSidebarGroup() {
        let app = XCUIApplication()
        let preferences = isolateSidebarPreferences(for: app)
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer {
            app.terminate()
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }

        let groups = app.buttons["sidebar.section.groups"]
        let personal = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "sidebar.group.", "Personal"
        )).firstMatch
        let groupLink = app.buttons["entry.showGroup"]
        XCTAssertTrue(groupLink.waitForExistence(timeout: 5))
        XCTAssertTrue(personal.exists)
        groups.click()
        XCTAssertTrue(personal.waitForNonExistence(timeout: 5))
        groupLink.click()
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        XCTAssertTrue(personal.isSelected)
        XCTAssertTrue(app.staticTexts["2 logins"].exists)

        groups.click()
        XCTAssertTrue(personal.waitForNonExistence(timeout: 5))
        groupLink.click()
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        XCTAssertTrue(personal.isSelected)
    }

    private func isolateSidebarPreferences(for app: XCUIApplication) -> String {
        let suite = "KeeLockerUITests.Sidebar.\(UUID().uuidString)"
        app.launchEnvironment["KEELOCKER_TEST_SIDEBAR_PREFERENCES"] = suite
        return suite
    }

    func testGroupSelectionAndDisclosureAreIndependentOfSectionVisibility() {
        let app = XCUIApplication()
        let preferences = isolateSidebarPreferences(for: app)
        app.launchArguments = ["--disable-updates", "--demo-vault", "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launch()
        defer {
            app.terminate()
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }

        func group(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "sidebar.group.", name
            )).firstMatch
        }

        let groups = app.buttons["sidebar.section.groups"]
        let tags = app.buttons["sidebar.section.tags"]
        let lock = app.buttons["sidebar.lock"]
        let root = group("Root")
        let work = group("Work")
        let projects = group("Projects")
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(root.frame.minY, groups.frame.maxY)
        XCTAssertEqual(root.frame.height, 28, accuracy: 1)
        XCTAssertEqual(work.frame.minX - root.frame.minX, 12, accuracy: 1)

        let workChevron = app.buttons[work.identifier.replacingOccurrences(of: "sidebar.group.", with: "sidebar.disclosure.")]
        lock.hover()
        let idle = work.screenshot().pngRepresentation
        work.hover()
        let hovered = work.screenshot().pngRepresentation
        XCTAssertNotEqual(hovered, idle)
        workChevron.hover()
        XCTAssertEqual(work.screenshot().pngRepresentation, hovered)

        root.click()
        XCTAssertTrue(root.isSelected)
        XCTAssertTrue(app.staticTexts["1 login"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Figma"].exists)
        XCTAssertFalse(app.staticTexts["Notion"].exists)

        projects.click()
        XCTAssertTrue(projects.isSelected)
        XCTAssertTrue(app.staticTexts["Notion"].waitForExistence(timeout: 5))
        workChevron.click()
        XCTAssertTrue(projects.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Notion"].exists)
        XCTAssertFalse(work.isSelected)

        groups.click()
        XCTAssertTrue(root.waitForNonExistence(timeout: 5))
        XCTAssertTrue(tags.exists)
        XCTAssertTrue(lock.exists)
        XCTAssertTrue(app.staticTexts["Notion"].exists)
        groups.click()
        XCTAssertTrue(work.waitForExistence(timeout: 5))
        XCTAssertFalse(projects.exists)
        workChevron.click()
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertTrue(projects.isSelected)
    }

    func testSidebarSectionStatesSurviveRelaunchAndChevronsAppearOnHover() {
        let app = XCUIApplication()
        let preferences = isolateSidebarPreferences(for: app)
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer {
            app.terminate()
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }

        let groups = app.buttons["sidebar.section.groups"]
        let tags = app.buttons["sidebar.section.tags"]
        let footer = app.buttons["sidebar.lock"]
        XCTAssertTrue(groups.waitForExistence(timeout: 5))
        for header in [groups, tags] {
            footer.hover()
            let idle = header.screenshot().pngRepresentation
            header.hover()
            XCTAssertNotEqual(header.screenshot().pngRepresentation, idle)
            footer.hover()
            XCTAssertEqual(header.screenshot().pngRepresentation, idle)
        }

        groups.click()
        app.terminate()
        app.launch()
        app.activate()
        XCTAssertTrue(groups.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue("Collapsed", on: groups))
        XCTAssertTrue(waitForValue("Expanded", on: tags))

        groups.click()
        tags.click()
        app.terminate()
        app.launch()
        app.activate()
        XCTAssertTrue(groups.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue("Expanded", on: groups))
        XCTAssertTrue(waitForValue("Collapsed", on: tags))
    }

    func testSidebarTagContextMenuRenamesAndDeletesAcrossGroups() {
        useASCIIKeyboard()
        let app = XCUIApplication()
        let preferences = isolateSidebarPreferences(for: app)
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer {
            app.terminate()
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }

        // Keep the context-menu target above the footer on shorter windows.
        let groups = app.buttons["sidebar.section.groups"]
        XCTAssertTrue(groups.waitForExistence(timeout: 5))
        groups.click()
        XCTAssertTrue(waitForValue("Collapsed", on: groups))
        let travel = app.buttons["sidebar.tag.travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
        travel.click()
        XCTAssertTrue(app.staticTexts["Tag: travel"].waitForExistence(timeout: 5))
        travel.rightClick()
        app.windows.menuItems["Rename Tag"].click()
        let name = app.textFields.matching(NSPredicate(format: "label == %@", "Tag name")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Trip")
        app.buttons["Rename"].click()
        let trip = app.buttons["sidebar.tag.trip"]
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Tag: Trip"].exists)
        XCTAssertTrue(app.staticTexts["3 logins"].exists)
        XCTAssertFalse(travel.exists)

        trip.rightClick()
        app.windows.menuItems["Delete Tag"].click()
        app.buttons["Cancel"].click()
        XCTAssertTrue(trip.exists)
        trip.rightClick()
        app.windows.menuItems["Delete Tag"].click()
        app.buttons["Delete Tag"].click()
        XCTAssertTrue(app.staticTexts["9 logins"].waitForExistence(timeout: 5))
        XCTAssertFalse(trip.exists)
    }

    func testWebsiteIconControlsAndSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault", "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        app.buttons["entry.changeIcon"].click()
        let download = app.buttons["icon.download"]
        XCTAssertTrue(download.waitForExistence(timeout: 3))
        XCTAssertTrue(download.isEnabled)
        XCTAssertTrue(app.buttons["icon.import"].exists)
        let picker = XCTAttachment(screenshot: app.screenshot())
        picker.name = "website-icon-picker"
        picker.lifetime = .keepAlways
        add(picker)
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["Cancel"].click()
        app.typeKey("n", modifierFlags: .command)
        app.buttons["entry.changeIcon"].click()
        XCTAssertTrue(download.waitForExistence(timeout: 3))
        XCTAssertFalse(download.isEnabled)
        XCTAssertTrue(app.staticTexts["Add a website to download its icon."].exists)
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["Cancel"].click()
        app.buttons["sidebar.settings"].click()
        app.toolbars.buttons["General"].click()
        let automatic = app.switches["settings.automaticWebsiteIcons"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        XCTAssertFalse(["1", "on"].contains(automatic.value as? String ?? ""))
        let settings = XCTAttachment(screenshot: app.screenshot())
        settings.name = "website-icon-settings"
        settings.lifetime = .keepAlways
        add(settings)
    }

    func testEntryIconImportCancelSaveAndReuse() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Synthetic Icon.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        for y in 0..<64 {
            for x in 0..<64 {
                let offset = y * bitmap.bytesPerRow + x * 4
                pixels[offset] = 217
                pixels[offset + 1] = 51
                pixels[offset + 2] = 128
                pixels[offset + 3] = 255
            }
        }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        let change = app.buttons["entry.changeIcon"]
        let original = change.value as? String

        func importIcon() {
            change.click()
            let add = app.buttons["icon.import"]
            XCTAssertTrue(add.waitForExistence(timeout: 3))
            add.click()
            let choose = app.buttons["OKButton"]
            XCTAssertTrue(choose.waitForExistence(timeout: 3))
            app.searchFields["Search"].click()
            app.typeKey("g", modifierFlags: [.command, .shift])
            let path = app.textFields["PathTextField"]
            XCTAssertTrue(path.waitForExistence(timeout: 3))
            path.click()
            app.typeKey("a", modifierFlags: .command)
            path.typeText(url.path)
            app.typeKey(.return, modifierFlags: [])
            let ready = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: choose)
            wait(for: [ready], timeout: 5)
            choose.click()
            let imported = expectation(for: NSPredicate(format: "value == %@", "Synthetic Icon"), evaluatedWith: change)
            wait(for: [imported], timeout: 5)
        }

        importIcon()
        app.buttons["Cancel"].click()
        edit.click()
        XCTAssertEqual(change.value as? String, original)
        importIcon()
        app.buttons["Save"].click()
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.click()
        change.click()
        let search = app.textFields["icon.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.click()
        search.typeText("Synthetic Icon")
        let stored = app.buttons["Synthetic Icon"]
        XCTAssertTrue(stored.waitForExistence(timeout: 3))
        stored.click()
        XCTAssertEqual(change.value as? String, "Synthetic Icon")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "entry-imported-icon"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Cancel"].click()
    }

    func testDetailEditingKeepsActionsAndRevealsOnlyFocusedPassword() throws {
        useASCIIKeyboard()
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        defer { app.terminate() }
        app.activate()
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        let star = app.buttons.matching(NSPredicate(format: "label IN %@", ["Add to favorites", "Remove from favorites"])).firstMatch
        let window = app.windows.firstMatch
        let toggle = app.toolbars.buttons.firstMatch
        let initialWidth = try window.frame.maxX - visibleListDivider(in: app).frame.midX
        for expanded in [false, true] {
            if expanded { toggle.click() }
            defer { if expanded { toggle.click() } }
            let splitter = try visibleListDivider(in: app)
            let width = window.frame.maxX - splitter.frame.midX
            if expanded { XCTAssertGreaterThan(width, initialWidth + 100) }
            let eye = app.buttons["Show password"]
            let copy = app.buttons["Copy password"]
            for (name, button) in [("eye", eye), ("copy", copy)] {
                button.hover()
                let preview = XCTAttachment(screenshot: window.screenshot())
                preview.name = "view-detail-\(Int(width))-\(name)"
                preview.lifetime = .keepAlways
                add(preview)
            }
            XCTAssertEqual(copy.frame.minX, eye.frame.maxX, accuracy: 1)
            let editFrame = edit.frame
            let starFrame = star.frame
            XCTAssertLessThan(editFrame.midX, starFrame.midX)
            edit.click()
            let save = app.buttons["Save"]
            XCTAssertTrue(save.waitForExistence(timeout: 3))
            XCTAssertEqual(app.buttons["Cancel"].frame, editFrame)
            XCTAssertEqual(save.frame, starFrame)
            XCTAssertFalse(star.exists)
            let password = app.textFields["entry.password"]
            XCTAssertEqual(password.value as? String, "")
            password.click()
            let original = password.value as? String ?? ""
            XCTAssertFalse(original.isEmpty)
            XCTAssertFalse(original.contains("•"))
            let shot = XCTAttachment(screenshot: window.screenshot())
            shot.name = "edit-detail-\(Int(width))"
            shot.lifetime = .keepAlways
            add(shot)
            password.typeKey("a", modifierFlags: .command)
            password.typeText("Demo42")
            app.textFields["Username"].click()
            XCTAssertEqual(password.value as? String, "")
            password.click()
            XCTAssertEqual(password.value as? String, "Demo42")
            app.buttons["Cancel"].click()
            XCTAssertTrue(edit.waitForExistence(timeout: 3))
            XCTAssertEqual(edit.frame, editFrame)
            XCTAssertEqual(star.frame, starFrame)
        }
    }

    func testPasswordDraftPreservesLiteralInputAndClearsEmptyActions() {
        useASCIIKeyboard()
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault", "-appearance", "dark"]
        app.launch()
        defer { app.terminate() }
        app.activate()
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        let password = app.textFields["entry.password"]
        password.click()
        password.typeKey("a", modifierFlags: .command)
        let literal = "  Test  a  b--'42'  "
        password.typeText(literal)
        XCTAssertEqual(password.value as? String, literal)
        app.buttons["Save"].click()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        password.click()
        XCTAssertEqual(password.value as? String, literal)
        password.typeKey("a", modifierFlags: .command)
        password.typeKey(.delete, modifierFlags: [])
        app.buttons["Save"].click()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No password"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Copy password"].isEnabled)
        XCTAssertFalse(app.buttons["Show password"].isEnabled)
    }

    func testEntryIconPickerSearchSaveAndCancel() {
        useASCIIKeyboard()
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault", "--ignore-last-vault"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        let change = app.buttons["entry.changeIcon"]
        XCTAssertTrue(change.waitForExistence(timeout: 3))
        change.click()
        let search = app.textFields["icon.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        app.activate()
        search.click()
        search.typeText("Email")
        let filtered = expectation(for: NSPredicate(format: "value == %@", "Email"), evaluatedWith: search)
        wait(for: [filtered], timeout: 3)
        let email = app.buttons["icon.standard.19"]
        XCTAssertTrue(email.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["icon.standard.64"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "entry-icon-picker"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        email.click()
        XCTAssertEqual(change.value as? String, "Email")
        app.buttons["Save"].click()
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.click()
        XCTAssertEqual(change.value as? String, "Email")
        change.click()
        let appleSearch = app.textFields["icon.search"]
        XCTAssertTrue(appleSearch.waitForExistence(timeout: 3))
        appleSearch.click()
        appleSearch.typeText("Apple")
        let apple = app.buttons["icon.standard.64"]
        XCTAssertTrue(apple.waitForExistence(timeout: 3))
        apple.click()
        XCTAssertEqual(change.value as? String, "Apple")
        app.buttons["Cancel"].click()
        edit.click()
        XCTAssertEqual(change.value as? String, "Email")
        app.buttons["Cancel"].click()
    }

    func testKeePassXCExternalSaveUpdatesUIAndConflictReloadRecovers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("live-sync.kdbx")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("KeeLockerTests/Fixtures/interop.kdbx")
        try FileManager.default.copyItem(at: fixture, to: path)

        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--ignore-last-vault", "--disable-touch-id"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        let open = app.buttons["Open Vault…"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.click()
        let choose = app.buttons["OKButton"]
        XCTAssertTrue(choose.waitForExistence(timeout: 3))
        app.searchFields["Search"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        let pathField = app.textFields["PathTextField"]
        XCTAssertTrue(pathField.waitForExistence(timeout: 3))
        pathField.click()
        app.typeKey("a", modifierFlags: .command)
        pathField.typeText(path.path)
        app.typeKey(.return, modifierFlags: [])
        choose.click()
        let password = app.secureTextFields["Master Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 3))
        password.click()
        password.typeText("fixture-password")
        app.buttons["Unlock"].click()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "sidebar.vaultName").firstMatch.waitForExistence(timeout: 15))
        let search = app.toolbars.searchFields.firstMatch
        search.click()
        search.typeText("github")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "GitHub тест 🔐,")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.click()
        XCTAssertTrue(app.staticTexts["developer@example.test"].waitForExistence(timeout: 3))
        search.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])

        try runKeePassXC(["edit", "-q", "-u", "xc-live-user", path.path, "Work/Shared/GitHub тест 🔐"])
        XCTAssertTrue(app.staticTexts["xc-live-user"].waitForExistence(timeout: 10))
        app.buttons["Edit"].click()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.click()
        app.typeKey("a", modifierFlags: .command)
        title.typeText("Native live sync")
        app.buttons["Save"].click()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        let saved = try runKeePassXC(["show", "-q", path.path, "Work/Shared/Native live sync"])
        XCTAssertTrue(saved.contains("xc-live-user"))

        app.buttons["Edit"].click()
        title.click()
        app.typeKey("a", modifierFlags: .command)
        title.typeText("Local conflicting draft")
        try runKeePassXC(["edit", "-q", "-u", "xc-second-user", path.path, "Work/Shared/Native live sync"])
        app.buttons["Save"].click()
        let reload = app.buttons["Reload Latest"]
        XCTAssertTrue(reload.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Save Copy…"].exists)
        let conflict = XCTAttachment(screenshot: app.screenshot())
        conflict.name = "external-save-conflict-recovery"
        conflict.lifetime = .keepAlways
        add(conflict)
        reload.click()
        XCTAssertTrue(app.staticTexts["xc-second-user"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Native live sync"].exists)
        let refreshed = XCTAttachment(screenshot: app.screenshot())
        refreshed.name = "external-save-reloaded"
        refreshed.lifetime = .keepAlways
        add(refreshed)
    }

    @discardableResult
    private func runKeePassXC(_ arguments: [String], stdin: String = "fixture-password\n") throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
        process.arguments = arguments
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "KeePassXC fixture operation must succeed")
        return String(decoding: bytes, as: UTF8.self)
    }

    func testOpenRealVaultRetrySearchAndLock() throws {
        useASCIIKeyboard()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("KeeLockerTests/Fixtures/interop.kdbx")
        let copy = directory.appendingPathComponent("interop.kdbx")
        try FileManager.default.copyItem(at: fixture, to: copy)
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--ignore-last-vault", "--disable-touch-id",
                               "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        let open = app.buttons["Open Vault…"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.click()
        let choose = app.buttons["OKButton"]
        XCTAssertTrue(choose.waitForExistence(timeout: 3))
        app.searchFields["Search"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        let pathField = app.textFields["PathTextField"]
        XCTAssertTrue(pathField.waitForExistence(timeout: 3))
        pathField.click()
        app.typeKey("a", modifierFlags: .command)
        pathField.typeText(copy.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(choose.waitForExistence(timeout: 3))
        choose.click()
        let password = app.secureTextFields["Master Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 3))
        password.click()
        app.typeText("wrong")
        app.buttons["Unlock"].click()
        XCTAssertTrue(app.staticTexts["Wrong password"].waitForExistence(timeout: 15))
        password.click()
        app.typeText("fixture-password")
        app.buttons["Unlock"].click()
        let vault = app.descendants(matching: .any).matching(identifier: "sidebar.vaultName").firstMatch
        XCTAssertTrue(vault.waitForExistence(timeout: 15))
        XCTAssertTrue(app.toolbars.buttons["toolbar.add"].isEnabled)
        let search = app.toolbars.searchFields.firstMatch
        search.click()
        app.typeText("github")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "GitHub тест 🔐,")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.click()
        XCTAssertTrue(app.staticTexts["developer@example.test"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Edit"].isEnabled)
        XCTAssertFalse(app.buttons["Show"].exists)
        XCTAssertFalse(app.buttons["Copy"].exists)
        XCTAssertFalse(app.buttons["Open"].exists)
        XCTAssertTrue(app.buttons["Copy username"].isEnabled)
        XCTAssertTrue(app.buttons["Copy password"].isEnabled)
        XCTAssertTrue(app.buttons["Open website"].isEnabled)
        app.buttons["Show password"].click()
        XCTAssertTrue(app.staticTexts["pässword-🔐-test"].waitForExistence(timeout: 3))
        app.buttons["Hide password"].click()
        XCTAssertFalse(app.staticTexts["pässword-🔐-test"].exists)
        app.buttons["sidebar.lock"].click()
        XCTAssertTrue(app.staticTexts["KeeLocker is locked"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["developer@example.test"].exists)
    }

    func testProtectedStandardFieldsMaskRevealEditFocusAndResetOnExternalUpdate() throws {
        useASCIIKeyboard()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let entryUUID = "AAAAAAAAAAAAAAAAAAAAAg=="
        let rootUUID = "AAAAAAAAAAAAAAAAAAAAAQ=="
        func writeVault(notes: String, to destination: URL) throws {
            let xmlURL = directory.appendingPathComponent(UUID().uuidString + ".xml")
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <KeePassFile>
              <Meta>
                <DatabaseName>Protected Fields Vault</DatabaseName>
                <MemoryProtection>
                  <ProtectTitle>True</ProtectTitle>
                  <ProtectUserName>True</ProtectUserName>
                  <ProtectPassword>True</ProtectPassword>
                  <ProtectURL>True</ProtectURL>
                  <ProtectNotes>True</ProtectNotes>
                </MemoryProtection>
              </Meta>
              <Root>
                <Group>
                  <UUID>\(rootUUID)</UUID>
                  <Name>Root</Name>
                  <Entry>
                    <UUID>\(entryUUID)</UUID>
                    <Tags>protected-ui-test</Tags>
                    <String><Key>Title</Key><Value ProtectInMemory="True">SecretTitleUI</Value></String>
                    <String><Key>UserName</Key><Value ProtectInMemory="True">secret-user-ui</Value></String>
                    <String><Key>Password</Key><Value ProtectInMemory="True">secret-pass-ui</Value></String>
                    <String><Key>URL</Key><Value ProtectInMemory="True">https://secret-ui.example.test</Value></String>
                    <String><Key>Notes</Key><Value ProtectInMemory="True">\(notes)</Value></String>
                  </Entry>
                </Group>
              </Root>
            </KeePassFile>
            """
            try Data(xml.utf8).write(to: xmlURL)
            let staged = directory.appendingPathComponent(UUID().uuidString + ".kdbx")
            try runKeePassXC(
                ["import", "-q", "-p", "-t", "100", xmlURL.path, staged.path],
                stdin: "fixture-password\nfixture-password\n"
            )
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: destination)
            }
        }

        let vaultURL = directory.appendingPathComponent("protected-ui.kdbx")
        try writeVault(notes: "BACKUP-CODE-ONE", to: vaultURL)

        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--ignore-last-vault", "--disable-touch-id",
                               "-automaticallyDownloadWebsiteIcons", "NO"]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let open = app.buttons["Open Vault…"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.click()
        let choose = app.buttons["OKButton"]
        XCTAssertTrue(choose.waitForExistence(timeout: 3))
        app.searchFields["Search"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        let pathField = app.textFields["PathTextField"]
        XCTAssertTrue(pathField.waitForExistence(timeout: 3))
        pathField.click()
        app.typeKey("a", modifierFlags: .command)
        pathField.typeText(vaultURL.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(choose.waitForExistence(timeout: 3))
        choose.click()

        let password = app.secureTextFields["Master Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 3))
        password.click()
        app.typeText("fixture-password")
        app.buttons["Unlock"].click()
        let vaultName = app.descendants(matching: .any).matching(identifier: "sidebar.vaultName").firstMatch
        XCTAssertTrue(vaultName.waitForExistence(timeout: 15))

        // Protected values must stay hidden in the list, search, and detail view.
        XCTAssertTrue(app.staticTexts["Protected login"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["SecretTitleUI"].exists)
        XCTAssertFalse(app.staticTexts["secret-user-ui"].exists)
        XCTAssertFalse(app.staticTexts["https://secret-ui.example.test"].exists)
        XCTAssertFalse(app.staticTexts["BACKUP-CODE-ONE"].exists)

        let search = app.toolbars.searchFields.firstMatch
        search.click()
        app.typeText("BACKUP-CODE-ONE")
        XCTAssertTrue(app.staticTexts["No matching logins"].waitForExistence(timeout: 3))
        search.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("protected-ui-test")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Protected login,")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.click()

        // Reveal protected notes, then replace them externally on disk.
        let showNotes = app.buttons["Show notes"]
        XCTAssertTrue(showNotes.waitForExistence(timeout: 3))
        showNotes.click()
        XCTAssertTrue(app.staticTexts["BACKUP-CODE-ONE"].waitForExistence(timeout: 3))

        try writeVault(notes: "BACKUP-CODE-TWO", to: vaultURL)
        let hidPrevious = expectation(
            for: NSPredicate(format: "exists == false"),
            evaluatedWith: app.staticTexts["BACKUP-CODE-ONE"]
        )
        wait(for: [hidPrevious], timeout: 10)
        XCTAssertFalse(app.staticTexts["BACKUP-CODE-TWO"].exists)
        XCTAssertTrue(app.buttons["Show notes"].waitForExistence(timeout: 3))
        app.buttons["Show notes"].click()
        XCTAssertTrue(app.staticTexts["BACKUP-CODE-TWO"].waitForExistence(timeout: 3))

        // Edit mode masks protected fields until focused in the active window.
        app.buttons["Edit"].click()
        let editNotes = app.buttons["entry.notes"]
        XCTAssertTrue(editNotes.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["BACKUP-CODE-TWO"].exists)
        let usernameField = app.textFields["entry.username"]
        XCTAssertTrue(usernameField.waitForExistence(timeout: 3))
        XCTAssertEqual(usernameField.value as? String, "")

        editNotes.click()
        let notesEditor = app.textViews["entry.notes"]
        XCTAssertTrue(notesEditor.waitForExistence(timeout: 3))
        XCTAssertEqual(notesEditor.value as? String, "BACKUP-CODE-TWO")

        usernameField.click()
        XCTAssertEqual(usernameField.value as? String, "secret-user-ui")
        XCTAssertTrue(app.buttons["entry.notes"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].click()
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testNativeToolbarActionsRespondToHover() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()
        app.activate()

        // A glass-decorated overlay is not a toolbar control and misses its hover behavior.
        let sortButton = app.toolbars.menuButtons["toolbar.sort"]
        let addButton = app.toolbars.buttons["toolbar.add"]
        XCTAssertTrue(sortButton.waitForExistence(timeout: 3))
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        let title = app.toolbars.groups["toolbar.listTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))

        for (name, button) in [("sort", sortButton), ("add", addButton)] {
            title.hover()
            let idle = button.screenshot()
            button.hover()
            let hovered = button.screenshot()
            for (state, screenshot) in [("idle", idle), ("hover", hovered)] {
                let attachment = XCTAttachment(screenshot: screenshot)
                attachment.name = "\(name)-\(state)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertNotEqual(
                idle.pngRepresentation,
                hovered.pngRepresentation,
                "\(name) must visibly respond to pointer hover"
            )
        }
    }

    func testToolbarDoesNotExposeHoverProbeToAccessibility() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let sortButton = app.menuButtons["toolbar.sort"]
        let addButton = app.buttons["toolbar.add"]
        XCTAssertTrue(sortButton.waitForExistence(timeout: 3))
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        XCTAssertEqual(sortButton.value as? String, "")
        XCTAssertEqual(addButton.value as? String, "")
    }

    func testToolbarGeometryAndActions() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()
        app.activate()

        let sortButton = app.menuButtons["toolbar.sort"]
        let addButton = app.buttons["toolbar.add"]
        let detailSplitter = app.splitters.element(boundBy: 1)
        XCTAssertTrue(sortButton.waitForExistence(timeout: 3))
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        XCTAssertTrue(detailSplitter.waitForExistence(timeout: 3))
        // Native menu and button accessibility hit areas can overlap slightly.
        XCTAssertLessThan(sortButton.frame.midX, addButton.frame.midX)
        XCTAssertEqual(sortButton.frame.midY, addButton.frame.midY, accuracy: 1)
        XCTAssertLessThan(addButton.frame.maxX, detailSplitter.frame.minX)
        let trailingInset = assertActionsAlignToTrailingEdge(in: app, splitter: detailSplitter)

        resizeColumn(using: detailSplitter)
        assertActionsAlignToTrailingEdge(in: app, splitter: detailSplitter, expectedInset: trailingInset)

        addButton.hover()
        sortButton.hover()

        XCTAssertTrue(sortButton.isHittable)
        XCTAssertTrue(addButton.isHittable)
        sortButton.click()
        let sortBy = app.menuItems["Sort by"]
        XCTAssertTrue(sortBy.waitForExistence(timeout: 2))
        sortBy.hover()
        let titleOrder = app.menuItems["Title"]
        XCTAssertTrue(titleOrder.waitForExistence(timeout: 2))
        titleOrder.click()
        let airFrance = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Air France,")).firstMatch
        let appleID = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Apple ID,")).firstMatch
        let alphabeticalOrder = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                airFrance.exists && appleID.exists && airFrance.frame.minY < appleID.frame.minY
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter().wait(for: [alphabeticalOrder], timeout: 2), .completed)

        addButton.click()
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["9 logins"].exists)
        XCTAssertFalse(app.staticTexts["10 logins"].exists)
        app.buttons["Save"].click()
        XCTAssertTrue(app.staticTexts["10 logins"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["New login"].waitForExistence(timeout: 2))
    }

    func testListTitleLivesInsideToolbar() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let listTitle = app.toolbars.groups["toolbar.listTitle"]
        let sortButton = app.toolbars.menuButtons["toolbar.sort"]
        let titleText = listTitle.staticTexts["All items"]
        let countText = listTitle.staticTexts["9 logins"]
        let sidebarDivider = app.splitters.element(boundBy: 0)
        XCTAssertTrue(listTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(sortButton.waitForExistence(timeout: 3))
        XCTAssertTrue(sidebarDivider.waitForExistence(timeout: 3))
        XCTAssertTrue(titleText.exists)
        XCTAssertTrue(countText.exists)
        XCTAssertEqual(listTitle.frame.midY, sortButton.frame.midY, accuracy: 1)
        XCTAssertLessThan(listTitle.frame.maxX, sortButton.frame.minX)
        XCTAssertEqual(titleText.frame.minX - sidebarDivider.frame.maxX, 8, accuracy: 1)
        XCTAssertEqual(countText.frame.minX, titleText.frame.minX, accuracy: 1)
    }

    func testListTitleClearsSidebarToggleWhenSidebarIsHidden() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()
        app.activate()

        let favoritesButton = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Favorites")
        ).firstMatch
        XCTAssertTrue(favoritesButton.waitForExistence(timeout: 3))
        favoritesButton.click()

        let sidebarToggle = app.toolbars.buttons.firstMatch
        XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 3))
        sidebarToggle.click()

        let listTitle = app.groups["toolbar.listTitle"]
        let sortButton = app.toolbars.menuButtons["toolbar.sort"]
        XCTAssertTrue(listTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(sortButton.waitForExistence(timeout: 3))
        XCTAssertTrue(listTitle.isHittable)
        XCTAssertGreaterThanOrEqual(listTitle.frame.minX, sidebarToggle.frame.maxX + 2)
        XCTAssertLessThan(listTitle.frame.maxX, sortButton.frame.minX)
        XCTAssertEqual(listTitle.frame.midY, sortButton.frame.midY, accuracy: 1)

        let detailSplitter = try visibleListDivider(in: app)
        XCTAssertTrue(detailSplitter.waitForExistence(timeout: 3))
        let trailingInset = assertActionsAlignToTrailingEdge(in: app, splitter: detailSplitter)
        resizeColumn(using: detailSplitter)
        XCTAssertGreaterThan(sortButton.frame.minX, listTitle.frame.maxX)
        XCTAssertLessThan(app.toolbars.buttons["toolbar.add"].frame.maxX, detailSplitter.frame.minX)
        assertActionsAlignToTrailingEdge(in: app, splitter: detailSplitter, expectedInset: trailingInset)

        sidebarToggle.click()

        let expandedTitle = app.groups["toolbar.listTitle"]
        let sidebarSplitter = app.splitters.element(boundBy: 0)
        XCTAssertTrue(expandedTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(sidebarSplitter.waitForExistence(timeout: 3))
        XCTAssertEqual(app.groups.matching(identifier: "toolbar.listTitle").count, 1)
        XCTAssertGreaterThan(expandedTitle.frame.minX, sidebarSplitter.frame.maxX)
        XCTAssertLessThan(expandedTitle.frame.maxX, sortButton.frame.minX)
        assertActionsAlignToTrailingEdge(
            in: app, splitter: app.splitters.element(boundBy: 1), expectedInset: trailingInset
        )
    }

    func testToolbarSearchAlignsWithNativeActions() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let searchField = app.toolbars.searchFields.firstMatch
        let addButton = app.toolbars.buttons["toolbar.add"]
        let detailSplitter = app.splitters.element(boundBy: 1)
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        XCTAssertTrue(detailSplitter.waitForExistence(timeout: 3))
        XCTAssertEqual(searchField.frame.midY, addButton.frame.midY, accuracy: 1)
        XCTAssertGreaterThan(searchField.frame.minX, detailSplitter.frame.maxX)
    }

    func testDraggingListDividerInTitlebarResizesColumnWithoutMovingWindow() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        assertTitlebarDividerResizesColumnWithoutMovingWindow(
            in: app,
            splitter: app.splitters.element(boundBy: 1)
        )

        let window = app.windows.firstMatch
        let listTitle = app.groups["toolbar.listTitle"]
        let splitter = app.splitters.element(boundBy: 1)
        let originalWindowFrame = window.frame
        let originalDividerOffset = splitter.frame.midX - originalWindowFrame.minX
        let blankTitlebar = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(
                dx: splitter.frame.midX + 70 - originalWindowFrame.minX,
                dy: listTitle.frame.midY - originalWindowFrame.minY
            )
        )
        blankTitlebar.hover()
        blankTitlebar.press(
            forDuration: 0.1,
            thenDragTo: blankTitlebar.withOffset(CGVector(dx: 30, dy: 0))
        )
        XCTAssertGreaterThan(window.frame.minX, originalWindowFrame.minX + 20)
        XCTAssertEqual(splitter.frame.midX - window.frame.minX, originalDividerOffset, accuracy: 1)
    }

    func testDraggingListDividerInTitlebarWhenSidebarIsHidden() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let sidebarToggle = app.toolbars.buttons.firstMatch
        XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 3))
        sidebarToggle.click()

        assertTitlebarDividerResizesColumnWithoutMovingWindow(
            in: app,
            splitter: try visibleListDivider(in: app)
        )
    }

    func testDraggingSidebarDividerInTitlebarResizesColumnWithoutMovingWindow() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        assertTitlebarDividerResizesColumnWithoutMovingWindow(
            in: app,
            splitter: app.splitters.element(boundBy: 0)
        )
    }

    func testDividerClickClearsSearchFocus() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let searchField = app.toolbars.searchFields.firstMatch
        let listTitle = app.groups["toolbar.listTitle"]
        let splitter = app.splitters.element(boundBy: 1)
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        XCTAssertTrue(listTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(splitter.waitForExistence(timeout: 3))

        searchField.click()
        app.typeText("151")
        XCTAssertTrue(waitForValue("151", on: searchField))

        let window = app.windows.firstMatch
        let divider = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(
                dx: splitter.frame.midX + 3 - window.frame.minX,
                dy: listTitle.frame.midY - window.frame.minY
            )
        )
        divider.hover()
        divider.click()

        app.typeText("x")
        XCTAssertTrue(waitForValue("151", on: searchField))
    }

    func testWindowCanMoveAfterDividerHitsMaximumWidth() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let window = app.windows.firstMatch
        let splitter = app.splitters.element(boundBy: 1)
        let listTitle = app.groups["toolbar.listTitle"]
        XCTAssertTrue(splitter.waitForExistence(timeout: 3))
        XCTAssertTrue(listTitle.waitForExistence(timeout: 3))

        let initialWindowFrame = window.frame
        let initialDividerX = splitter.frame.midX
        let start = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(
                dx: initialDividerX + 3 - initialWindowFrame.minX,
                dy: listTitle.frame.midY - initialWindowFrame.minY
            )
        )
        let end = start.withOffset(CGVector(dx: 120, dy: 0))
        start.hover()
        start.press(forDuration: 0.1, thenDragTo: end)

        XCTAssertEqual(window.frame.minX, initialWindowFrame.minX, accuracy: 1)
        XCTAssertGreaterThan(initialDividerX + 123 - splitter.frame.midX, 6)

        end.press(forDuration: 0.1, thenDragTo: end.withOffset(CGVector(dx: 30, dy: 0)))
        XCTAssertGreaterThan(window.frame.minX, initialWindowFrame.minX + 20)
    }

    private func visibleListDivider(in app: XCUIApplication) throws -> XCUIElement {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 3))
        XCTAssertTrue(app.splitters.firstMatch.waitForExistence(timeout: 3))
        // AppKit can retain the collapsed sidebar divider in AX at the window
        // edge. The list/detail divider is the rightmost interior divider.
        let interior = app.splitters.allElementsBoundByIndex.filter {
            let frame = $0.frame
            return frame.height > 0 && frame.midX > window.frame.minX + 20
                && frame.midX < window.frame.maxX - 20
        }
        return try XCTUnwrap(interior.max { $0.frame.midX < $1.frame.midX },
                             "No visible list/detail divider inside the window")
    }

    private func assertTitlebarDividerResizesColumnWithoutMovingWindow(
        in app: XCUIApplication,
        splitter: XCUIElement
    ) {
        let window = app.windows.firstMatch
        let listTitle = app.groups["toolbar.listTitle"]
        XCTAssertTrue(listTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(splitter.waitForExistence(timeout: 3))

        let contentDivider = splitter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        contentDivider.press(
            forDuration: 0.1,
            thenDragTo: contentDivider.withOffset(CGVector(dx: -35, dy: 0))
        )

        let originalWindowFrame = window.frame
        let originalDividerX = splitter.frame.midX
        let start = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(
                dx: originalDividerX + 3 - originalWindowFrame.minX,
                dy: listTitle.frame.midY - originalWindowFrame.minY
            )
        )
        start.hover()
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 30, dy: 0)))

        XCTAssertEqual(window.frame.minX, originalWindowFrame.minX, accuracy: 1)
        XCTAssertEqual(window.frame.minY, originalWindowFrame.minY, accuracy: 1)
        XCTAssertGreaterThan(splitter.frame.midX, originalDividerX + 10)
    }

    func testNativeToolbarSearchClearAndEscape() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let searchField = app.toolbars.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        searchField.click()
        app.typeText("151")
        XCTAssertTrue(app.staticTexts["1 login"].waitForExistence(timeout: 2))

        let clearButton = searchField.buttons["cancel"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 2))
        clearButton.click()
        XCTAssertTrue(waitForValue("", on: searchField))
        XCTAssertTrue(app.staticTexts["9 logins"].waitForExistence(timeout: 2))

        searchField.click()
        app.typeText("0000")
        XCTAssertTrue(app.staticTexts["No matching logins"].waitForExistence(timeout: 2))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForValue("", on: searchField))
        XCTAssertTrue(app.staticTexts["9 logins"].waitForExistence(timeout: 2))
        app.typeText("x")
        XCTAssertTrue(waitForValue("", on: searchField))
    }

    func testToolbarSearchKeepsFocusWhenFilteringHidesCurrentSelection() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let searchField = app.toolbars.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))

        searchField.click()
        app.typeText("1")
        XCTAssertTrue(waitForValue("1", on: searchField))
        app.typeText("51")

        let updatedSearchField = app.toolbars.searchFields.firstMatch
        XCTAssertTrue(
            waitForValue("151", on: updatedSearchField),
            "Actual search value: \(String(describing: updatedSearchField.value))"
        )
        XCTAssertTrue(app.staticTexts["1 login"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Select a login"].waitForExistence(timeout: 2))
    }

    func testToolbarSearchKeepsFocusWhenFilteringHasNoResults() {
        let app = XCUIApplication()
        app.launchArguments = ["--disable-updates", "--demo-vault"]
        app.launch()

        let searchField = app.toolbars.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))

        searchField.click()
        app.typeText("000")
        XCTAssertTrue(app.staticTexts["No matching logins"].waitForExistence(timeout: 2))
        app.typeText("0")

        let updatedSearchField = app.toolbars.searchFields.firstMatch
        XCTAssertTrue(
            waitForValue("0000", on: updatedSearchField),
            "Actual search value: \(String(describing: updatedSearchField.value))"
        )
        XCTAssertTrue(app.staticTexts["No matching logins"].waitForExistence(timeout: 2))
    }

    private func resizeColumn(
        using splitter: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let initialX = splitter.frame.midX
        let divider = splitter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        divider.click(forDuration: 0.1, thenDragTo: divider.withOffset(CGVector(dx: 60, dy: 0)))
        // The restored column may already be at its maximum width.
        if abs(splitter.frame.midX - initialX) <= 10 {
            let currentDivider = splitter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            currentDivider.click(
                forDuration: 0.1,
                thenDragTo: currentDivider.withOffset(CGVector(dx: -60, dy: 0))
            )
        }
        XCTAssertGreaterThan(abs(splitter.frame.midX - initialX), 10, file: file, line: line)
    }

    @discardableResult
    private func assertActionsAlignToTrailingEdge(
        in app: XCUIApplication,
        splitter: XCUIElement,
        expectedInset: CGFloat? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> CGFloat {
        let addButton = app.toolbars.buttons["toolbar.add"]
        // AppKit's accessibility hit frame extends beyond the visible toolbar item.
        // Check proximity to the divider, then preserve that inset across layout changes.
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let inset = splitter.frame.minX - addButton.frame.maxX
                if let expectedInset {
                    return abs(inset - expectedInset) <= 1.5
                }
                return (0...16).contains(inset)
            },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation], timeout: 3),
            .completed,
            "Toolbar actions must stay at the list's trailing edge with a stable inset. "
                + "Divider: \(splitter.frame), add: \(addButton.frame)",
            file: file,
            line: line
        )
        return splitter.frame.minX - addButton.frame.maxX
    }

    private func waitForValue(
        _ value: String,
        on element: XCUIElement,
        timeout: TimeInterval = 2
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value),
            object: element
        )

        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
