import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct AttachmentImport {
    nonisolated static let maximumBytes = 64 * 1024 * 1024
    private let store: VaultStore
    private let id: UUID
    private let session: UUID
    private let revision: UUID
    private let inspection: UUID

    init(store: VaultStore, id: UUID) {
        self.store = store
        self.id = id
        session = store.sessionID
        revision = store.snapshotRevision
        inspection = store.inspectionRevision
    }

    var isCurrent: Bool {
        !Task.isCancelled && store.sessionID == session && store.snapshotRevision == revision &&
            store.inspectionRevision == inspection && store.inspectedEntryID == id &&
            !store.isBusy && !store.hasDraft && store.canEditEntry(id: id)
    }

    struct Destination {
        let name: String
        let replacing: Bool
    }

    func resolve(_ name: String, present: (NSAlert) -> NSApplication.ModalResponse) -> Destination? {
        guard isCurrent, let entry = store.items.first(where: { $0.id == id }) else { return nil }
        let names = entry.attachments.map(\.name)
        let matches = names.filter { $0 == name }
        guard !matches.isEmpty else {
            return Destination(name: name, replacing: false)
        }
        // Several byte-distinct KDBX keys can compare equal in Swift.
        let target = matches.count == 1 ? matches.first : nil
        let alert = NSAlert()
        alert.messageText = "“\(name)” is already attached to this entry."
        alert.informativeText = target == nil
            ? "Several attachments match this name. Choose a new name to keep all files."
            : "Replacing it saves the vault immediately. The previous file may be lost if history is limited or disabled."
        alert.addButton(withTitle: "Keep Both…")
        alert.addButton(withTitle: "Cancel")
        if target != nil { alert.addButton(withTitle: "Replace").hasDestructiveAction = true }
        let response = present(alert)
        guard isCurrent else { return nil }
        switch response {
        case .alertFirstButtonReturn:
            guard let other = newName(for: name, excluding: Set(names), present: present) else { return nil }
            return Destination(name: other, replacing: false)
        case .alertThirdButtonReturn:
            guard let target else { return nil }
            return Destination(name: target, replacing: true)
        default: return nil
        }
    }

    func perform(_ url: URL, as destination: Destination, read: (URL) async throws -> Data = { url in
        let reader = Task.detached { try AttachmentImport.load(url) }
        return try await withTaskCancellationHandler { try await reader.value } onCancel: { reader.cancel() }
    }) async throws {
        guard isCurrent else { return }
        let data: Data
        do { data = try await read(url) }
        catch {
            guard isCurrent else { return }
            throw error
        }
        guard isCurrent else { return }
        store.run(.putAttachment(id, destination.name, data, replacing: destination.replacing), session: session)
        await store.waitForOperation()
    }

    private func newName(for name: String, excluding names: Set<String>,
                         present: (NSAlert) -> NSApplication.ModalResponse) -> String? {
        let stem = (name as NSString).deletingPathExtension
        let suffix = name.dropFirst(stem.count)
        var number = 2
        var candidate = "\(stem) \(number)\(suffix)"
        while names.contains(candidate) {
            number += 1
            candidate = "\(stem) \(number)\(suffix)"
        }
        var message = "Enter a different name for the new attachment."
        while isCurrent {
            let alert = NSAlert()
            alert.messageText = "Keep Both Attachments"
            alert.informativeText = message
            let field = NSTextField(string: candidate)
            field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
            field.setAccessibilityLabel("Attachment name")
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Add")
            alert.addButton(withTitle: "Cancel")
            guard present(alert) == .alertFirstButtonReturn, isCurrent else { return nil }
            candidate = field.stringValue
            if candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                candidate == "." || candidate == ".." ||
                candidate.unicodeScalars.contains(where: { $0 == "/" || $0.properties.generalCategory == .control }) {
                message = "Enter a filename without slashes or control characters."
            } else if candidate.unicodeScalars.contains(where: { $0.value == 0xfffe || $0.value == 0xffff }) {
                message = "This name contains characters that can’t be stored in a KeePass vault."
            } else if names.contains(candidate) {
                message = "This name is already in use. Enter a different name."
            } else {
                return candidate
            }
        }
        return nil
    }

    enum Failure: Error {
        case unsupportedFile, tooLarge

        var message: String {
            switch self {
            case .unsupportedFile: "Choose a regular file to attach."
            case .tooLarge: "Choose an attachment no larger than 64 MiB."
            }
        }
    }

    nonisolated static func load(_ url: URL, limit: Int = maximumBytes) throws -> Data {
        do { return try BoundedFileRead.load(url, limit: limit) }
        catch BoundedFileRead.Failure.tooLarge { throw Failure.tooLarge }
        catch BoundedFileRead.Failure.unsupportedFile { throw Failure.unsupportedFile }
    }
}

// Platform commands live here; the repository only receives domain commands.
@MainActor
enum VaultDialogs {
    private static weak var modalAlert: NSAlert?
    private static let panels = NSHashTable<NSSavePanel>.weakObjects()

    static func run(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        panels.add(panel)
        defer { panels.remove(panel) }
        return panel.runModal()
    }

    static func begin(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        panels.add(panel)
        panel.begin { response in
            panels.remove(panel)
            completion(response)
        }
    }

    static func present(_ alert: NSAlert) -> NSApplication.ModalResponse {
        // Do not nest approvals or replace the alert owned by the outer run loop.
        guard modalAlert == nil, panels.count == 0, NSApp?.modalWindow == nil else { return .abort }
        modalAlert = alert
        defer { modalAlert = nil }
        return alert.runModal()
    }

    static func dismissForAutoLock() {
        for panel in panels.allObjects { panel.cancel(nil) }
        if let modalAlert, NSApp.modalWindow === modalAlert.window { NSApp.abortModal() }
    }

    static func mayLeave(_ store: VaultStore) -> Bool {
        if store.hasPausedChanges {
            let alert = NSAlert()
            alert.messageText = "Unlock to finish your changes"
            alert.informativeText = "Save or discard your changes before leaving this vault."
            _ = present(alert)
            return false
        }
        if store.isBusy || store.hasDraft {
            let alert = NSAlert()
            alert.messageText = store.isBusy ? "Please wait for the operation to finish." : "Finish editing this item first."
            alert.informativeText = "Save or cancel your current edit before leaving this vault."
            _ = present(alert)
            return false
        }
        guard store.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved vault changes?"
        alert.informativeText = "Choose Cancel and use File → Save to keep your changes."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        let session = store.sessionID
        return present(alert) == .alertSecondButtonReturn && store.sessionID == session
    }

    static func saveAs(_ store: VaultStore) {
        guard !store.isBusy, !store.hasDraft else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "kdbx") ?? .data]
        panel.nameFieldStringValue = (store.fileURL?.deletingPathExtension().lastPathComponent ?? "Vault") + " copy.kdbx"
        let session = store.sessionID
        begin(panel) { response in
            guard response == .OK, let url = panel.url, !store.hasDraft else { return }
            store.run(.saveAs(url), session: session)
        }
    }

    static func newGroup(_ store: VaultStore, atRoot: Bool = false) {
        guard let parent = atRoot ? store.rootGroupCreationParent : store.groupCreationParent else { return }
        group(store, parent: parent)
    }

    static func group(_ store: VaultStore, parent: VaultGroup, rename: Bool = false) {
        guard !store.isLocked, !store.isBusy, !store.hasDraft,
              rename ? store.capabilities.canEdit : store.capabilities.canCreate else { return }
        let alert = NSAlert()
        alert.messageText = rename ? "Rename Group" : "New Group"
        if !rename { alert.informativeText = "Create inside: \(parent.path)" }
        alert.addButton(withTitle: rename ? "Rename" : "Create")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: rename ? parent.name : "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        // Keep external reloads pending while the name is being edited. Start
        // the command before releasing the draft guard so a pending refresh
        // cannot interrupt Create/Rename or replace its source snapshot.
        let session = store.sessionID
        store.isEditingGroup = true
        defer { if store.sessionID == session { store.isEditingGroup = false } }
        guard present(alert) == .alertFirstButtonReturn, store.sessionID == session, !store.isLocked, !store.isBusy,
              store.groups.contains(where: { $0.id == parent.id }),
              !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.run(rename ? .renameGroup(parent.id, field.stringValue) : .createGroup(parent: parent.id, name: field.stringValue))
    }

    static func changeTag(_ store: VaultStore, tag: VaultTagSummary, rename: Bool) {
        guard store.canEditTags, let current = store.tagSummaries.first(where: { $0.id == tag.id }) else { return }
        let session = store.sessionID
        let revision = store.snapshotRevision
        let alert = NSAlert()
        alert.messageText = rename ? "Rename Tag" : "Delete Tag?"
        let entries = current.count == 1 ? "1 entry" : "\(current.count) entries"
        let field = NSTextField(string: current.name)
        if rename {
            alert.informativeText = "Rename “\(current.name)” on \(entries). Using an existing name merges the tags."
            field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
            field.setAccessibilityLabel("Tag name")
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Rename")
            alert.addButton(withTitle: "Cancel")
        } else {
            alert.informativeText = "Remove “\(current.name)” from \(entries). The entries will be kept."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Delete Tag").hasDestructiveAction = true
        }
        let confirm: NSApplication.ModalResponse = rename ? .alertFirstButtonReturn : .alertSecondButtonReturn
        guard present(alert) == confirm, store.sessionID == session, store.snapshotRevision == revision,
              store.canEditTags else { return }
        guard let change = VaultTagChange(tag: current.name, replacement: rename ? field.stringValue : nil) else {
            let invalid = NSAlert()
            invalid.messageText = "Invalid Tag Name"
            invalid.informativeText = "Enter one non-empty name without commas, semicolons, tabs or line breaks. KeeLocker:Favorite is reserved."
            invalid.addButton(withTitle: "OK")
            _ = present(invalid)
            return
        }
        store.run(.changeTag(change), session: session)
    }

    static func delete(_ store: VaultStore, command: VaultCommand) {
        guard !store.isLocked, !store.isBusy, !store.hasDraft, store.capabilities.canDelete else { return }
        let session = store.sessionID
        let revision = store.snapshotRevision
        let permanent: Bool
        let entryDeletion: Bool
        switch command {
        case .deleteEntry(let id):
            guard store.canEditEntry(id: id) else { return }
            permanent = !store.recycleBinEnabled
            entryDeletion = true
        case .deleteEntryPermanently(let id):
            guard store.isInRecycleBin(id: id) else { return }
            permanent = true
            entryDeletion = true
        case .deleteGroup:
            permanent = true
            entryDeletion = false
        default: return
        }
        let alert = NSAlert()
        alert.messageText = entryDeletion
            ? (permanent ? "Delete this entry permanently?" : "Move this entry to Recycle Bin?")
            : "Delete this empty group?"
        if entryDeletion {
            alert.informativeText = permanent
                ? "The entry and its history will be permanently deleted. This cannot be undone."
                : "You can restore the entry and its history from Recycle Bin."
            if permanent, !store.recycleBinEnabled {
                alert.informativeText = "Recycle Bin is disabled for this vault. " + alert.informativeText
            }
        } else {
            alert.informativeText = "Groups must be empty. This cannot be undone."
        }
        if store.fileURL != nil { alert.informativeText += " The vault file will be saved immediately." }
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: entryDeletion ? (permanent ? "Delete Permanently" : "Move to Recycle Bin") : "Delete")
        if present(alert) == .alertSecondButtonReturn, revision == store.snapshotRevision {
            store.run(command, session: session)
        }
    }
}

struct EntryCommands: View {
    @ObservedObject var store: VaultStore
    let item: VaultItem
    var body: some View {
        Button("Attachments & History…") { store.inspectedEntryID = item.id }
            .disabled(!store.capabilities.canSave || store.isBusy || store.hasDraft)
        if store.isInRecycleBin(id: item.id) {
            Button("Restore") { store.run(.restoreEntry(item.id)) }
                .disabled(!store.capabilities.canEdit || store.isBusy || store.hasDraft)
                .accessibilityIdentifier("entry.restore")
            Button("Delete Permanently…", role: .destructive) {
                VaultDialogs.delete(store, command: .deleteEntryPermanently(item.id))
            }
            .disabled(!store.capabilities.canDelete || store.isBusy || store.hasDraft)
            .accessibilityIdentifier("entry.deletePermanently")
        } else {
            Menu("Move to Group") {
                ForEach(store.ordinaryGroups) { group in
                    Button(group.path) { store.run(.moveEntry(item.id, group.id)) }
                        .disabled(group.id == item.group.id)
                }
            }
            .disabled(!store.canEditEntry(id: item.id) || store.isBusy || store.hasDraft)
            Button(store.recycleBinEnabled ? "Delete" : "Delete Permanently…", role: .destructive) {
                VaultDialogs.delete(store, command: .deleteEntry(item.id))
            }
            .disabled(!store.capabilities.canDelete || store.isBusy || store.hasDraft)
        }
    }
}

struct EntryFilesAndHistory: View {
    @ObservedObject var store: VaultStore
    let id: UUID
    @State private var versions: [VaultEntry] = []
    @State private var selectedVersion: Int?
    @State private var failure: VaultFailure?
    @State private var importFailure: String?
    @State private var exportFailure: String?
    @State private var working = false
    @State private var fileTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    private var entry: VaultEntry? { store.items.first { $0.id == id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(entry?.displayTitle ?? "Entry").font(.headline)
            Text("Attachments").fontWeight(.medium)
            ForEach(entry?.attachments ?? []) { attachment in
                HStack {
                    Text(attachment.name)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: attachment.size), countStyle: .file)).foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 0) {
                        DetailActionButton(title: "Save attachment…", iconName: "arrow.down.to.line", precedesDivider: true) {
                            export(attachment.name)
                        }
                        DetailActionButton(title: "Delete attachment", iconName: "trash", role: .destructive) {
                            store.run(.deleteAttachment(id, attachment.name))
                        }
                        .disabled(!store.canEditEntry(id: id))
                    }
                    .modifier(DetailActionOutline())
                }
            }
            Button("Add Attachment…", action: add)
                .disabled(!store.canEditEntry(id: id))
            Divider()
            Text("Entry History").fontWeight(.medium)
            if versions.isEmpty { Text("No previous versions").foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(versions.indices, id: \.self) { index in
                        Button("\(versions[index].modifiedAt.formatted()) — \(versions[index].displayTitle)") { selectedVersion = index }
                    }
                }
            }.frame(maxHeight: 160)
            if let failure { Text(failure.message).foregroundStyle(.red) }
            if let importFailure { Text(importFailure).foregroundStyle(.red) }
            if let exportFailure { Text(exportFailure).foregroundStyle(.red) }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(24).frame(width: 580)
        .disabled(store.isBusy || working)
        .task(id: store.snapshotRevision) {
            let revision = store.snapshotRevision
            versions = []
            selectedVersion = nil
            do {
                let latest = try await store.history(id)
                try Task.checkCancellation()
                guard revision == store.snapshotRevision else { return }
                versions = latest
                failure = nil
            } catch {
                if !Task.isCancelled, revision == store.snapshotRevision,
                   !(error is CancellationError) {
                    failure = (error as? VaultFailure) ?? .invalidOperation
                }
            }
        }
        .sheet(isPresented: Binding(get: { selectedVersion != nil }, set: { if !$0 { selectedVersion = nil } })) {
            if let index = selectedVersion, versions.indices.contains(index) {
                VStack {
                    ItemDetailView(item: .constant(versions[index]), canEdit: false, canFavorite: false)
                    Button("Done") { selectedVersion = nil }.keyboardShortcut(.cancelAction).padding()
                }.frame(width: 740, height: 640)
            }
        }
        .onDisappear {
            fileTask?.cancel()
            fileTask = nil
            versions = []
            selectedVersion = nil
        }
    }

    private func add() {
        let request = AttachmentImport(store: store, id: id)
        guard !working, request.isCurrent else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        // Run native alerts from the button action so the main queue can deliver
        // lock notifications during AppKit's nested modal event loop.
        guard VaultDialogs.run(panel) == .OK, let url = panel.url,
              let destination = request.resolve(url.lastPathComponent, present: VaultDialogs.present) else { return }
        working = true
        importFailure = nil
        fileTask = Task {
            defer { working = false; fileTask = nil }
            do {
                try await request.perform(url, as: destination)
            } catch {
                guard request.isCurrent else { return }
                importFailure = (error as? AttachmentImport.Failure)?.message ?? VaultFailure.failedToReadFile.message
            }
        }
    }

    private func export(_ name: String) {
        guard !store.isLocked, !store.isBusy, !working, store.inspectedEntryID == id else { return }
        let session = store.sessionID
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(fileURLWithPath: name).lastPathComponent
        panel.message = "Attachments are exported as plaintext. Choose a new filename; existing files are never replaced."
        guard VaultDialogs.run(panel) == .OK, let url = panel.url else { return }
        guard !store.isLocked, !store.isBusy, store.sessionID == session,
              store.inspectedEntryID == id else { return }
        let vaultURL = store.fileURL
        let backupDirectory = store.attachmentExportBackupDirectory
        working = true
        exportFailure = nil
        fileTask = Task {
            defer {
                if store.sessionID == session, store.inspectedEntryID == id {
                    working = false
                    fileTask = nil
                }
            }
            do {
                let data = try await store.attachment(id, name: name)
                guard !Task.isCancelled, !store.isLocked, store.sessionID == session,
                      store.inspectedEntryID == id, store.fileURL == vaultURL else { return }
                let writer = Task.detached {
                    try AttachmentExport.write(data, to: url, vaultURL: vaultURL, backupDirectory: backupDirectory)
                }
                try await withTaskCancellationHandler {
                    try await writer.value
                } onCancel: {
                    writer.cancel()
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), !store.isLocked,
                      store.sessionID == session, store.inspectedEntryID == id,
                      store.fileURL == vaultURL else { return }
                exportFailure = (error as? AttachmentExport.Failure)?.message
                    ?? "Couldn’t export this attachment. Check the destination and permissions, then choose a new filename."
            }
        }
    }
}

struct GroupCommands: View {
    @ObservedObject var store: VaultStore
    let group: VaultGroup
    var body: some View {
        Group {
            Button("New Group…") { VaultDialogs.group(store, parent: group) }
            Button("Rename Group…") { VaultDialogs.group(store, parent: group, rename: true) }
            Menu("Move to Group") {
                ForEach(store.ordinaryGroups.filter { $0.id != group.id }) { destination in
                    Button(destination.path) { store.run(.moveGroup(group.id, destination.id)) }
                }
            }
            .disabled(group.parentID == nil)
            Button("Delete Group", role: .destructive) { VaultDialogs.delete(store, command: .deleteGroup(group.id)) }
                .disabled(group.parentID == nil)
        }
        .disabled(!store.capabilities.canEdit || store.isBusy || store.hasDraft || !store.ordinaryGroups.contains { $0.id == group.id })
    }
}

// Preserve the SwiftUI window delegate and interpose only the close decision.
struct VaultWindowGuard: NSViewRepresentable {
    let store: VaultStore
    func makeNSView(context: Context) -> GuardView { GuardView(store: store) }
    func updateNSView(_ view: GuardView, context: Context) {
        view.window?.isDocumentEdited = store.isDirty || store.hasDraft || store.hasPausedChanges
    }

    final class GuardView: NSView, NSWindowDelegate {
        let store: VaultStore
        weak var originalDelegate: (any NSWindowDelegate)?
        init(store: VaultStore) { self.store = store; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.delegate !== self else { return }
            originalDelegate = window.delegate
            window.delegate = self
            VaultApplicationDelegate.guards.removeAll { $0.value == nil || $0.value === self }
            VaultApplicationDelegate.guards.append(WeakGuard(self))
        }
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard VaultDialogs.mayLeave(store) else { return false }
            store.lock()
            return originalDelegate?.windowShouldClose?(sender) ?? true
        }
        override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || (originalDelegate?.responds(to: selector) ?? false) }
        override func forwardingTarget(for selector: Selector!) -> Any? { originalDelegate }
    }
}

final class WeakGuard {
    weak var value: VaultWindowGuard.GuardView?
    init(_ value: VaultWindowGuard.GuardView) { self.value = value }
}

@MainActor
final class VaultApplicationDelegate: NSObject, NSApplicationDelegate {
    static var guards: [WeakGuard] = []
    static let autoLock = VaultAutoLock(settings: .shared, onLock: {
        ClipboardOwner.shared.clearForLock()
        VaultDialogs.dismissForAutoLock()
    }, stores: {
        guards.compactMap { $0.value?.store }
    })

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.autoLock.start()
        AppUpdater.shared.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let stores = Self.guards.compactMap(\.value).map(\.store)
        guard Self.prepareToTerminate(stores: stores, confirm: VaultDialogs.mayLeave) else { return .terminateCancel }
        SessionQuickUnlock.shared.reset()
        return .terminateNow
    }

    /// Sparkle's quit event and ordinary Quit use the same decision. Do not
    /// clear any window's decrypted state until every window permits leaving.
    static func prepareToTerminate(stores: [VaultStore], confirm: (VaultStore) -> Bool) -> Bool {
        let sessions = stores.map(\.sessionID)
        let revisions = stores.map(\.snapshotRevision)
        let dirtyStates = stores.map(\.isDirty)
        for store in stores {
            guard confirm(store) else { return false }
        }
        // Native confirmation dialogs run a nested event loop.
        guard zip(stores, sessions).allSatisfy({ $0.sessionID == $1 && !$0.isBusy && !$0.hasDraft && !$0.hasPausedChanges }) else { return false }
        guard zip(stores, revisions).allSatisfy({ $0.snapshotRevision == $1 }),
              zip(stores, dirtyStates).allSatisfy({ $0.isDirty == $1 }) else { return false }
        for store in stores { store.lock() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClipboardOwner.shared.clearOwnedValue()
        SessionQuickUnlock.shared.reset()
    }
}
