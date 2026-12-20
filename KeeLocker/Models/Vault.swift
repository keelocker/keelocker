import Foundation

// Keep the existing UI's VaultItem vocabulary at the application boundary.
typealias VaultEntry = VaultItem

struct Vault: Sendable {
    var name: String
    var groups: [VaultGroup]
    var entries: [VaultEntry]
    var isDirty = false
    var fileURL: URL? = nil
    var customIcons: [VaultCustomIcon] = []
    var recycleBinID: UUID? = nil
    var recycleBinEnabled = true

    var recycledGroupIDs: Set<UUID> {
        VaultGroupTree.recycleBinGroups(recycleBinID, in: groups)
    }
}

struct VaultCommandResult: Sendable {
    let vault: Vault
    var saveFailure: VaultFailure? = nil
}

struct VaultCapabilities: Equatable, Sendable {
    let canCreate: Bool
    let canEdit: Bool
    let canDelete: Bool
    var canSave = false
    var canFavorite = true

    static let readOnly = Self(canCreate: false, canEdit: false, canDelete: false)
    static let editable = Self(canCreate: true, canEdit: true, canDelete: true)
    static let persistent = Self(canCreate: true, canEdit: true, canDelete: true, canSave: true)
}

enum VaultState: Equatable {
    case noVault
    case locked
    case unlocking
    case unlocked
    case error(VaultFailure)
}

enum VaultFailure: Error, Equatable, Sendable {
    case wrongPassword
    case unsupportedDatabase
    case corruptedDatabase
    case failedToReadFile
    case writeFailed
    case conflict
    case destinationExists
    case credentialsChanged
    case invalidOperation

    var title: String {
        switch self {
        case .wrongPassword: "Wrong password"
        case .unsupportedDatabase: "Unsupported database"
        case .corruptedDatabase: "Corrupted database"
        case .failedToReadFile: "Failed to read file"
        case .writeFailed: "Couldn’t save vault"
        case .conflict: "File has changed"
        case .destinationExists: "File already exists"
        case .credentialsChanged: "Vault credentials have changed"
        case .invalidOperation: "Couldn’t complete operation"
        }
    }

    var message: String {
        switch self {
        case .wrongPassword:
            "Couldn’t unlock this vault. Check the master password and try again."
        case .unsupportedDatabase:
            "This vault uses an unsupported format or encryption setting, or exceeds KeeLocker’s safety limits for file size or key derivation."
        case .corruptedDatabase:
            "This vault appears to be damaged or incomplete. Try another copy."
        case .failedToReadFile:
            "Couldn’t read this file. Check that it is available and you have permission to open it."
        case .writeFailed:
            "Changes remain in memory. Check the file and permissions, then try File → Save again or Save As."
        case .conflict:
            "Another application changed this vault. Your unsaved changes remain in KeeLocker. Save a copy to keep them, or reload the latest file to discard them."
        case .destinationExists:
            "Choose a new filename to save a copy without replacing an existing vault."
        case .credentialsChanged:
            "Lock this vault and unlock it again with its current master password and key file."
        case .invalidOperation:
            "Check the selected item and destination. Groups must be empty before deletion, and cannot be moved into their own descendants."
        }
    }
}

enum VaultCommand: Sendable {
    case createEntry(VaultEntry)
    case updateEntry(VaultEntry)
    case changeTag(VaultTagChange)
    case deleteEntry(UUID)
    case restoreEntry(UUID)
    case deleteEntryPermanently(UUID)
    case moveEntry(UUID, UUID)
    case createGroup(parent: UUID, name: String)
    case renameGroup(UUID, String)
    case deleteGroup(UUID)
    case moveGroup(UUID, UUID)
    case save
    case reload
    case saveAs(URL)
    case putAttachment(UUID, String, Data)
    case deleteAttachment(UUID, String)
}

struct VaultTagChange: Sendable {
    static let favoriteMarker = "KeeLocker:Favorite"
    static let separators = CharacterSet(charactersIn: ";,\t\r\n")
    private static let favoriteKey = VaultItem.tagKey(favoriteMarker)

    static func isReserved(_ tag: String) -> Bool {
        VaultItem.tagKey(tag) == favoriteKey
    }

    let key: String
    let replacement: String?

    init?(tag: String, replacement: String?) {
        key = VaultItem.tagKey(tag)
        guard !key.isEmpty else { return nil }
        self.replacement = replacement?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name = self.replacement {
            guard !name.isEmpty, name.rangeOfCharacter(from: Self.separators) == nil,
                  !Self.isReserved(name) else { return nil }
        }
    }

    func applied(to tags: [String]) -> [String] {
        guard tags.contains(where: { $0 != Self.favoriteMarker && VaultItem.tagKey($0) == key }) else {
            return tags
        }
        let replacementKey = replacement.map(VaultItem.tagKey)
        var inserted = false
        return tags.compactMap { tag in
            let tagKey = VaultItem.tagKey(tag)
            guard tag != Self.favoriteMarker, tagKey == key || tagKey == replacementKey else { return tag }
            guard !inserted else { return nil }
            inserted = true
            return replacement
        }
    }
}

struct AttachmentMetadata: Identifiable, Hashable, Sendable {
    var name: String
    var size: UInt64
    var id: String { name }
}
