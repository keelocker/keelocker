import Foundation

struct VaultItem: Identifiable, Hashable, Sendable, Codable {
    let id: UUID
    var title: String
    var username: String
    var password: String
    var website: String
    var notes: String
    var tags: [String]
    var customFields: [CustomField]
    var oneTimePassword: OneTimePassword?
    var group: VaultGroup
    var isFavorite: Bool
    var iconName: String
    var iconColor: ItemColor
    var icon: VaultEntryIcon?
    // Encrypted with the entry; nil means an icon chosen independently of Website.
    var websiteIconOrigin: URL?
    var hasExplicitIcon = false
    // Only an icon choice/import/download changes the KDBX icon during an edit.
    var isIconModified = false
    var modifiedAt: Date
    var createdAt: Date?
    var attachments: [AttachmentMetadata] = []
    var historyCount: Int = 0
    // List snapshots omit secrets and must never replace a complete entry.
    var isRedacted = false
    enum StandardField: String, Sendable, Codable {
        case title = "Title", username = "UserName", password = "Password", website = "URL", notes = "Notes"
    }
    var protectedStandardFields: Set<StandardField> = []

    mutating func chooseIcon(_ icon: VaultEntryIcon) {
        self.icon = icon
        websiteIconOrigin = nil
        hasExplicitIcon = true
        isIconModified = true
    }

    mutating func useWebsiteIcon(_ icon: VaultCustomIcon, origin: URL) {
        self.icon = .imported(icon)
        websiteIconOrigin = origin
        hasExplicitIcon = false
        isIconModified = true
    }

    init(
        id: UUID = UUID(),
        title: String,
        username: String,
        password: String,
        website: String,
        notes: String,
        tags: [String],
        customFields: [CustomField] = [],
        oneTimePassword: OneTimePassword? = nil,
        group: VaultGroup,
        isFavorite: Bool = false,
        iconName: String,
        iconColor: ItemColor,
        modifiedAt: Date,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.username = username
        self.password = password
        self.website = website
        self.notes = notes
        self.tags = tags
        self.customFields = customFields
        self.oneTimePassword = oneTimePassword
        self.group = group
        self.isFavorite = isFavorite
        self.iconName = iconName
        self.iconColor = iconColor
        self.modifiedAt = modifiedAt
        self.createdAt = createdAt
    }
}

struct CustomField: Identifiable, Hashable, Sendable, Codable {
    let id: UUID
    var name: String
    var value: String
    var isSensitive: Bool

    init(id: UUID = UUID(), name: String, value: String, isSensitive: Bool = false) {
        self.id = id
        self.name = name
        self.value = value
        self.isSensitive = isSensitive
    }
}

struct OneTimePassword: Hashable, Sendable, Codable {
    var code: String
    var period: Int

    var safePeriod: Int {
        max(period, 1)
    }
}

extension VaultItem {
    struct CustomFieldContent: Hashable, Sendable {
        let name: String
        let value: String
        let isSensitive: Bool
    }

    struct SecretContentVersion: Hashable, Sendable {
        let id: UUID
        let isRedacted: Bool
        let modifiedAt: Date
        let protectedStandardFields: Set<StandardField>
        let title: String
        let username: String
        let password: String
        let website: String
        let notes: String
        let customFields: [CustomFieldContent]
    }

    static let protectedTitlePlaceholder = "Protected login"
    static let protectedWebsiteIconName = "Website icon"
    static let secretMask = "••••••••••••••••••••"
    static let compactSecretMask = "••••••••••"

    var secretContentVersion: SecretContentVersion {
        SecretContentVersion(
            id: id,
            isRedacted: isRedacted,
            modifiedAt: modifiedAt,
            protectedStandardFields: protectedStandardFields,
            title: title,
            username: username,
            password: password,
            website: website,
            notes: notes,
            customFields: customFields.map {
                CustomFieldContent(name: $0.name, value: $0.value, isSensitive: $0.isSensitive)
            }
        )
    }

    static func sanitizedCustomIcons(
        _ icons: [VaultCustomIcon],
        for entries: [VaultItem]
    ) -> [VaultCustomIcon] {
        struct IconHostKey: Hashable {
            let iconID: UUID
            let host: String
        }
        var protectedHosts: Set<IconHostKey> = []
        var publicHosts: Set<IconHostKey> = []
        for entry in entries {
            let iconID: UUID?
            switch entry.icon {
            case .custom(let icon), .imported(let icon): iconID = icon.id
            case .builtIn, nil: iconID = nil
            }
            guard let iconID else { continue }
            var hosts: [String] = []
            if let originHost = entry.websiteIconOrigin?.host?.lowercased() {
                hosts.append(originHost)
            }
            if let websiteHost = FaviconDownloader.origin(for: entry.website)?.host?.lowercased() {
                hosts.append(websiteHost)
            }
            let isProtected = entry.isStandardFieldProtected(.website)
            for host in hosts {
                let key = IconHostKey(iconID: iconID, host: host)
                if isProtected { protectedHosts.insert(key) }
                else { publicHosts.insert(key) }
            }
        }
        return icons.map { icon in
            let normalized = icon.name
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                .lowercased()
            let key = IconHostKey(iconID: icon.id, host: normalized)
            guard protectedHosts.contains(key), !publicHosts.contains(key) else { return icon }
            return VaultCustomIcon(id: icon.id, name: protectedWebsiteIconName, data: icon.data)
        }
    }

    func isStandardFieldProtected(_ field: StandardField) -> Bool {
        field == .password || protectedStandardFields.contains(field)
    }

    func isStandardFieldRedacted(_ field: StandardField) -> Bool {
        isRedacted && isStandardFieldProtected(field)
    }

    var displayTitle: String {
        isStandardFieldProtected(.title) ? Self.protectedTitlePlaceholder : title
    }

    func displayedUsernameInList(concealUsernames: Bool) -> String {
        if isStandardFieldProtected(.username) {
            return (isRedacted || !username.isEmpty) ? Self.compactSecretMask : "No username"
        }
        guard !username.isEmpty else { return "No username" }
        return concealUsernames ? Self.compactSecretMask : username
    }

    var searchableTextValues: [String] {
        var values: [String] = []
        if !isStandardFieldProtected(.title) { values.append(title) }
        if !isStandardFieldProtected(.username) { values.append(username) }
        if !isStandardFieldProtected(.website) { values.append(website) }
        values.append(group.rawValue)
        if !isStandardFieldProtected(.notes) { values.append(notes) }
        values.append(contentsOf: tags)
        values.append(contentsOf: customFields.filter { !$0.isSensitive }.map(\.value))
        return values
    }

    func displayedValue(for field: StandardField, revealed: Bool) -> String {
        let rawValue: String
        let emptyLabel: String
        switch field {
        case .title:
            rawValue = title
            emptyLabel = "No title"
        case .username:
            rawValue = username
            emptyLabel = "No username"
        case .password:
            rawValue = password
            emptyLabel = "No password"
        case .website:
            rawValue = website
            emptyLabel = ""
        case .notes:
            rawValue = notes
            emptyLabel = ""
        }
        guard isStandardFieldProtected(field) else {
            return rawValue.isEmpty ? emptyLabel : rawValue
        }
        guard !isRedacted else { return Self.secretMask }
        if rawValue.isEmpty { return emptyLabel }
        return revealed ? rawValue : Self.secretMask
    }

    func canRevealOrCopy(_ field: StandardField) -> Bool {
        guard !isStandardFieldRedacted(field) else { return false }
        switch field {
        case .title: return !title.isEmpty
        case .username: return !username.isEmpty
        case .password: return !password.isEmpty
        case .website: return !website.isEmpty
        case .notes: return !notes.isEmpty
        }
    }

    func displayedValue(for field: CustomField, revealed: Bool) -> String {
        guard field.isSensitive else { return field.value }
        guard !isRedacted else { return Self.secretMask }
        if field.value.isEmpty { return "" }
        return revealed ? field.value : Self.secretMask
    }

    func canRevealOrCopy(_ field: CustomField) -> Bool {
        !(isRedacted && field.isSensitive) && !field.value.isEmpty
    }

    var needsWebsiteIcon: Bool {
        guard !isIconModified, !hasExplicitIcon, !isStandardFieldProtected(.website) else { return false }
        if let websiteIconOrigin {
            guard let current = FaviconDownloader.origin(for: website) else { return false }
            return current != websiteIconOrigin
        }
        if case .builtIn(0) = icon { return true }
        return icon == nil && iconName == "key.fill"
    }

    static var empty: VaultItem {
        VaultItem(title: "", username: "", password: "", website: "", notes: "", tags: [],
                  group: .personal, iconName: "key.fill", iconColor: .indigo, modifiedAt: .distantPast)
    }

    var websiteURL: URL? {
        guard let components = URLComponents(string: website),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        return components.url
    }
}

struct VaultGroup: Identifiable, Hashable, Sendable, Codable {
    let id: UUID
    var name: String
    var parentID: UUID?
    var path: String
    var createdAt: Date?
    var modifiedAt: Date?

    var rawValue: String { path }

    static let root = VaultGroup(id: UUID(), name: "Root", path: "Root")
    static let work = VaultGroup(id: UUID(), name: "Work", parentID: root.id, path: "Root / Work")
    static let projects = VaultGroup(id: UUID(), name: "Projects", parentID: work.id, path: "Root / Work / Projects")
    static let personal = VaultGroup(id: UUID(), name: "Personal", parentID: root.id, path: "Root / Personal")
    static let finance = VaultGroup(id: UUID(), name: "Finance", parentID: root.id, path: "Root / Finance")
    static let travel = VaultGroup(id: UUID(), name: "Travel", parentID: root.id, path: "Root / Travel")
    static let sampleGroups = [root, work, projects, personal, finance, travel]
}

enum ItemColor: String, Hashable, Sendable, Codable {
    case indigo
    case blue
    case cyan
    case mint
    case green
    case orange
    case pink
    case purple
    case graphite
}

struct VaultCustomIcon: Identifiable, Hashable, Sendable, Codable {
    let id: UUID
    var name: String
    let data: Data
}

enum VaultEntryIcon: Hashable, Sendable, Codable {
    case builtIn(UInt64)
    case custom(VaultCustomIcon)
    case imported(VaultCustomIcon)

    var name: String {
        switch self {
        case .builtIn(let id): StandardVaultIcon.find(id)?.name ?? "Key"
        case .custom(let icon), .imported(let icon): icon.name
        }
    }

    var imageData: Data? {
        switch self {
        case .builtIn: nil
        case .custom(let icon), .imported(let icon): icon.data
        }
    }
}

struct StandardVaultIcon: Identifiable, Sendable {
    let id: UInt64
    let name: String
    let symbol: String
    let color: ItemColor

    static func find(_ id: UInt64) -> StandardVaultIcon? {
        all.first { $0.id == id }
    }

    // KDBX IDs are interoperable; SF Symbols are KeeLocker's presentation.
    static let all: [StandardVaultIcon] = {
        let definitions: [(String, String, ItemColor)] = [
            ("Key", "key.fill", .indigo), ("Network", "network", .blue),
            ("Warning", "exclamationmark.triangle.fill", .orange), ("Server", "server.rack", .graphite),
            ("Clipboard", "clipboard.fill", .orange), ("Communication", "bubble.left.and.bubble.right.fill", .green),
            ("Packages", "shippingbox.fill", .orange), ("Text editor", "square.and.pencil", .graphite),
            ("Connection", "cable.connector", .blue), ("Identity", "person.fill", .blue),
            ("Contacts", "person.crop.rectangle.fill", .green), ("Camera", "camera.fill", .graphite),
            ("Wi-Fi", "wifi", .blue), ("Key ring", "key.horizontal.fill", .indigo),
            ("Power", "bolt.fill", .orange), ("Scanner", "scanner.fill", .graphite),
            ("Bookmarks", "bookmark.fill", .pink), ("Disc", "opticaldisc.fill", .graphite),
            ("Display", "display", .blue), ("Email", "envelope.fill", .indigo),
            ("Settings", "gearshape.fill", .graphite), ("Checklist", "checklist", .green),
            ("Document", "doc.fill", .graphite), ("Desktop", "desktopcomputer", .blue),
            ("Remote connection", "point.3.connected.trianglepath.dotted", .blue), ("Inbox", "tray.fill", .indigo),
            ("Save", "externaldrive.fill", .blue), ("Remote storage", "externaldrive.connected.to.line.below.fill", .blue),
            ("Media", "play.rectangle.fill", .pink), ("Secure shell", "lock.shield.fill", .green),
            ("Terminal", "terminal.fill", .graphite), ("Printer", "printer.fill", .graphite),
            ("Storage", "internaldrive.fill", .blue), ("Launch", "play.fill", .green),
            ("Tools", "wrench.fill", .graphite), ("Internet", "globe", .blue),
            ("Compression", "archivebox.fill", .orange), ("Percentage", "percent", .green),
            ("Shared folder", "folder.badge.person.crop", .blue), ("Time", "clock.fill", .orange),
            ("Search", "magnifyingglass", .blue), ("Graphics", "paintbrush.pointed.fill", .pink),
            ("Memory", "memorychip.fill", .green), ("Trash", "trash.fill", .graphite),
            ("Note", "note.text", .orange), ("Cancel", "xmark.circle.fill", .pink),
            ("Help", "questionmark.circle.fill", .blue), ("Software", "app.fill", .purple),
            ("Folder", "folder.fill", .blue), ("Open folder", "folder", .blue),
            ("Archive", "archivebox", .orange), ("Unlocked", "lock.open.fill", .green),
            ("Locked", "lock.fill", .indigo), ("Checkmark", "checkmark.circle.fill", .green),
            ("Signature", "signature", .graphite), ("Picture", "photo.fill", .pink),
            ("Address book", "person.crop.square.fill", .green), ("Table", "tablecells.fill", .blue),
            ("Private key", "key.viewfinder", .indigo), ("Development", "chevron.left.forwardslash.chevron.right", .purple),
            ("Home", "house.fill", .green), ("Favorite", "star.fill", .orange),
            ("Linux", "terminal", .graphite), ("Web server", "server.rack", .orange),
            ("Apple", "apple.logo", .graphite), ("Reference", "book.fill", .graphite),
            ("Finance", "banknote.fill", .green), ("Certificate", "checkmark.seal.fill", .blue),
            ("Mobile", "iphone", .blue)
        ]
        return definitions.enumerated().map { id, value in
            Self(id: UInt64(id), name: value.0, symbol: value.1, color: value.2)
        }
    }()
}

enum SidebarSelection: Hashable {
    case allItems
    case favorites
    case recycleBin
    case group(VaultGroup)
    case tag(String)
}

struct VaultTagSummary: Identifiable {
    let id: String
    let name: String
    var count = 0

    static func catalog(for entries: [VaultItem]) -> [VaultTagSummary] {
        var summaries: [String: VaultTagSummary] = [:]
        for entry in entries {
            var seen = Set<String>()
            for tag in entry.tags {
                let key = VaultItem.tagKey(tag)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                summaries[key, default: VaultTagSummary(id: key, name: name)].count += 1
            }
        }
        return summaries.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension VaultItem {
    static func tagKey(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive], locale: nil)
    }
}

struct VaultGroupTreeRow: Identifiable {
    let group: VaultGroup
    let depth: Int
    let hasChildren: Bool
    let isExpanded: Bool
    var id: UUID { group.id }
}

enum VaultGroupTree {
    static func recycleBinGroups(_ id: UUID?, in groups: [VaultGroup]) -> Set<UUID> {
        // Never classify the entire vault as trash for an imported root reference.
        guard let id, id.uuidString != "00000000-0000-0000-0000-000000000000",
              groups.contains(where: { $0.id == id && $0.parentID != nil }) else { return [] }
        let children = Dictionary(grouping: groups, by: \.parentID)
        var result: Set<UUID> = []
        var pending = [id]
        while let current = pending.popLast() {
            guard result.insert(current).inserted else { continue }
            pending.append(contentsOf: (children[current] ?? []).map(\.id))
        }
        return result
    }

    static func rows(_ groups: [VaultGroup], collapsed: Set<UUID>) -> [VaultGroupTreeRow] {
        let ids = Set(groups.map(\.id))
        let children = Dictionary(grouping: groups) { group in
            group.parentID.flatMap { ids.contains($0) ? $0 : nil }
        }
        var result: [VaultGroupTreeRow] = []
        var visited: Set<UUID> = []
        func append(_ group: VaultGroup, depth: Int) {
            guard visited.insert(group.id).inserted else { return }
            let descendants = children[group.id] ?? []
            let expanded = !collapsed.contains(group.id)
            result.append(VaultGroupTreeRow(group: group, depth: depth,
                                            hasChildren: !descendants.isEmpty, isExpanded: expanded))
            if expanded {
                for child in descendants { append(child, depth: depth + 1) }
            }
        }
        for root in children[nil] ?? [] { append(root, depth: 0) }
        return result
    }

    static func ancestors(of id: UUID, in groups: [VaultGroup]) -> [UUID] {
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var visited: Set<UUID> = [id]
        var result: [UUID] = []
        var parent = byID[id]?.parentID
        while let current = parent, let group = byID[current], visited.insert(current).inserted {
            result.append(current)
            parent = group.parentID
        }
        return result
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}
