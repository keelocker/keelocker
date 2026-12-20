import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ItemDetailView: View {
    @Binding var item: VaultItem
    let canEdit: Bool
    let canFavorite: Bool
    @Binding var hasDraft: Bool
    let isNew: Bool
    let onSave: ((VaultItem) async -> Bool)?
    let onBeginEditing: (() -> Bool)?
    let onCancel: (() -> Void)?
    let customIcons: [VaultCustomIcon]
    let availableTags: [VaultTagSummary]
    let onSelectTag: ((String) -> Void)?
    let onSelectGroup: ((VaultGroup) -> Void)?
    @State private var draft: ItemEditingDraft
    @State private var isEditing = false
    @State private var headerWidth: CGFloat = 0
    @State private var showsPassword = false
    @State private var copiedValue: CopiedValue?
    @State private var copyFeedbackToken = UUID()
    @State private var showsIconPicker = false
    @State private var importsIcon = false
    @State private var iconImportFailure = false
    @State private var iconImports = IconImportSession()
    @State private var iconImportToken: UUID?
    @State private var importTask: Task<Void, Never>?
    @State private var isImportingIcon = false
    @State private var isDownloadingIcon = false
    @State private var iconDownloadFailure = false
    @FocusState private var titleHasFocus: Bool
    @FocusState private var tagsHaveFocus: Bool
    @State private var highlightedTag: String?

    init(item: Binding<VaultItem>, canEdit: Bool = true, canFavorite: Bool = true,
         hasDraft: Binding<Bool> = .constant(false), isNew: Bool = false,
         onSave: ((VaultItem) async -> Bool)? = nil,
         onBeginEditing: (() -> Bool)? = nil, onCancel: (() -> Void)? = nil,
         customIcons: [VaultCustomIcon] = [], availableTags: [VaultTagSummary] = [],
         onSelectTag: ((String) -> Void)? = nil,
         onSelectGroup: ((VaultGroup) -> Void)? = nil) {
        _item = item
        self.canEdit = canEdit
        self.canFavorite = canFavorite
        _hasDraft = hasDraft
        self.isNew = isNew
        self.onSave = onSave
        self.onBeginEditing = onBeginEditing
        self.onCancel = onCancel
        self.customIcons = customIcons
        self.availableTags = availableTags
        self.onSelectTag = onSelectTag
        self.onSelectGroup = onSelectGroup
        _draft = State(initialValue: ItemEditingDraft(isNew ? item.wrappedValue : .empty))
        _isEditing = State(initialValue: isNew)
    }

    private var presentedItem: VaultItem {
        isEditing ? draft.item : item
    }

    private var displayedPassword: String {
        guard !presentedItem.isRedacted else { return "••••••••••••••••••••" }
        if presentedItem.password.isEmpty { return "No password" }
        return showsPassword ? presentedItem.password : "••••••••••••••••••••"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                detailHeader

                detailContent
                    .padding(.top, 34)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 38)
            .padding(.top, 34)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(KeeTheme.canvas)
        .onAppear { if isNew { titleHasFocus = true } }
        .onChange(of: item.oneTimePassword?.code) {
            if copiedValue == .oneTimePassword { copiedValue = nil }
        }
        .onDisappear {
            invalidateIconImport()
            draft = ItemEditingDraft()
            showsPassword = false
        }
        .fileImporter(isPresented: $importsIcon, allowedContentTypes: [.image]) { [token = iconImportToken] result in
            guard let token, iconImports.isCurrent(token),
                  isEditing, canEdit, case .success(let url) = result else { return }
            iconImportToken = nil
            isImportingIcon = true
            importTask = Task {
                defer { if iconImports.isCurrent(token) { isImportingIcon = false; importTask = nil } }
                do {
                    guard let icon = try await iconImports.load(url, request: token),
                          isEditing, canEdit else { return }
                    draft.item.chooseIcon(.imported(icon))
                } catch {
                    guard !Task.isCancelled, iconImports.isCurrent(token), isEditing else { return }
                    iconImportFailure = true
                }
            }
        }
        .alert("Couldn’t import icon", isPresented: $iconImportFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose a supported image up to 20 MB. KeeLocker will resize it to fit the icon.")
        }
        .alert("Couldn’t download icon", isPresented: $iconDownloadFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("No supported icon was found. Check the website and your connection, or import an image.")
        }
        .onChange(of: draft.item.website) { _, _ in
            if isDownloadingIcon { invalidateIconImport() }
        }
    }

    private var detailHeader: some View {
        let compact = headerWidth < 340
        let layout = compact
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            entryIdentity
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                headerButtons
            }
            .modifier(DetailActionOutline())
            .fixedSize()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
    }

    private var entryIdentity: some View {
        HStack(alignment: .top, spacing: 18) {
            if isEditing {
                Button { showsIconPicker = true } label: {
                    EntryIcon(item: presentedItem, size: 64)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white, KeeTheme.accent)
                                .offset(x: 3, y: 3)
                        }
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(!canEdit)
                .help("Change icon")
                .accessibilityLabel("Change icon")
                .accessibilityValue(draft.item.icon?.name ?? "Demo icon")
                .accessibilityIdentifier("entry.changeIcon")
                .popover(isPresented: $showsIconPicker, arrowEdge: .leading) {
                    EntryIconPicker(selected: draft.item.icon, customIcons: customIcons, onSelect: { icon in
                        invalidateIconImport()
                        draft.item.chooseIcon(icon)
                        showsIconPicker = false
                    }, onImport: {
                        invalidateIconImport()
                        showsIconPicker = false
                        iconImportToken = iconImports.begin()
                        importsIcon = true
                    }, canDownload: FaviconDownloader.origin(for: draft.item.website) != nil,
                       isDownloading: isDownloadingIcon, onDownload: downloadWebsiteIcon)
                }
            } else {
                EntryIcon(item: presentedItem, size: 64)
            }

            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if isEditing {
                        TextField("Title", text: $draft.item.title)
                            .textFieldStyle(.plain)
                            .lineLimit(1)
                            .focused($titleHasFocus)
                    } else {
                        Text(presentedItem.title)
                            .lineLimit(2)
                    }
                }
                .font(.system(size: 30, weight: .semibold))
                .frame(minHeight: 42, alignment: .leading)

                HStack(spacing: 7) {
                    if !isEditing, let onSelectGroup {
                        Button { onSelectGroup(presentedItem.group) } label: {
                            Text(presentedItem.group.rawValue)
                        }
                        .buttonStyle(.plain)
                        .help("Show group in sidebar")
                        .accessibilityIdentifier("entry.showGroup")
                    } else {
                        Text(presentedItem.group.rawValue)
                    }
                    Text("•")
                        .foregroundStyle(.tertiary)
                    Text("Updated \(presentedItem.modifiedAt.formatted(.relative(presentation: .named)))")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var headerButtons: some View {
        if isEditing {
            DetailActionButton(title: "Cancel", iconName: "xmark", size: .header, precedesDivider: true) {
                invalidateIconImport()
                showsIconPicker = false
                draft = ItemEditingDraft()
                isEditing = false
                if let onCancel { onCancel() }
                else { hasDraft = false }
            }
            DetailActionButton(title: "Save", iconName: "checkmark", size: .header, tint: .accentColor) {
                invalidateIconImport()
                showsIconPicker = false
                draft.item.modifiedAt = .now
                let savedItem = draft.savedItem
                if let onSave {
                    Task {
                        if await onSave(savedItem) {
                            draft = ItemEditingDraft()
                            isEditing = false
                            hasDraft = false
                        }
                    }
                } else {
                    item = savedItem
                    draft = ItemEditingDraft()
                    isEditing = false
                    hasDraft = false
                }
            }
            .disabled(!canEdit || isImportingIcon || isDownloadingIcon || draft.hasReservedTag)
        } else {
            DetailActionButton(title: "Edit", iconName: "pencil", size: .header, precedesDivider: true) {
                guard onBeginEditing?() ?? true else { return }
                showsPassword = false
                copiedValue = nil
                draft = ItemEditingDraft(item)
                isEditing = true
                hasDraft = true
            }
            .disabled(!canEdit || isImportingIcon || isDownloadingIcon)
            DetailActionButton(
                title: item.isFavorite ? "Remove from favorites" : "Add to favorites",
                iconName: item.isFavorite ? "star.fill" : "star",
                size: .header,
                tint: item.isFavorite ? .orange : nil
            ) {
                item.isFavorite.toggle()
            }
            .disabled(!canEdit || !canFavorite)
        }
    }

    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 30) {
            DetailSection(title: "Sign-in") {
                if isEditing {
                    EditableCredentialRow(
                        label: "Username",
                        iconName: "person",
                        text: $draft.item.username,
                        prompt: "Username or email"
                    )
                    PanelDivider()
                    EditableCredentialRow(
                        label: "Password",
                        iconName: "key",
                        text: $draft.item.password,
                        prompt: "Password",
                        isSecure: true
                    )
                    PanelDivider()
                    EditableCredentialRow(
                        label: "Website",
                        iconName: "globe",
                        text: $draft.item.website,
                        prompt: "https://example.com"
                    )
                } else {
                    let copyUsername = { copy(presentedItem.username, as: .username) }
                    let copyPassword = { copy(presentedItem.password, as: .password) }
                    CredentialRow(
                        label: "Username",
                        iconName: "person",
                        value: presentedItem.username.isEmpty ? "No username" : presentedItem.username,
                        onActivate: copyUsername
                    ) {
                        CopyButton(title: "Copy username", copied: copiedValue == .username, action: copyUsername)
                            .modifier(DetailActionOutline())
                    }
                    .disabled(presentedItem.username.isEmpty)
                    PanelDivider()
                    CredentialRow(
                        label: "Password",
                        iconName: "key",
                        value: displayedPassword,
                        usesMonospacedFont: !presentedItem.password.isEmpty || presentedItem.isRedacted,
                        onActivate: copyPassword
                    ) {
                        HStack(spacing: 0) {
                            DetailActionButton(
                                title: showsPassword ? "Hide password" : "Show password",
                                iconName: showsPassword ? "eye.slash" : "eye",
                                precedesDivider: true
                            ) {
                                showsPassword.toggle()
                            }
                            CopyButton(title: "Copy password", copied: copiedValue == .password, action: copyPassword)
                        }
                        .modifier(DetailActionOutline())
                    }
                    .disabled(presentedItem.isRedacted || presentedItem.password.isEmpty)
                    PanelDivider()
                    CredentialRow(
                        label: "Website",
                        iconName: "globe",
                        value: presentedItem.website,
                        onActivate: openWebsite
                    ) {
                        DetailActionButton(title: "Open website", iconName: "arrow.up.right", action: openWebsite)
                            .modifier(DetailActionOutline())
                    }
                    .disabled(presentedItem.websiteURL == nil)
                }
            }

            if let oneTimePassword = presentedItem.oneTimePassword, !isEditing {
                DetailSection(title: "Verification") {
                    OneTimePasswordView(oneTimePassword: oneTimePassword, copied: copiedValue == .oneTimePassword) {
                        copy(oneTimePassword.code.replacingOccurrences(of: " ", with: ""), as: .oneTimePassword)
                    }
                }
            }

            if isEditing {
                DetailSection(title: "Custom fields") {
                    VStack(spacing: 8) {
                        ForEach($draft.item.customFields) { $field in
                            HStack {
                                TextField("Name", text: $field.name)
                                if field.isSensitive { SecureField("Value", text: $field.value) }
                                else { TextField("Value", text: $field.value) }
                                Toggle("Protected", isOn: $field.isSensitive)
                                DetailActionButton(title: "Remove field", iconName: "minus.circle", role: .destructive) {
                                    draft.item.customFields.removeAll { $0.id == field.id }
                                }
                                .modifier(DetailActionOutline())
                            }
                        }
                        Button("Add Field") { draft.item.customFields.append(CustomField(name: "", value: "")) }
                    }
                    .padding(12)
                }
            } else if !presentedItem.customFields.isEmpty {
                DetailSection(title: "Custom fields") {
                    ForEach(Array(presentedItem.customFields.enumerated()), id: \.element.id) { index, field in
                        CredentialRow(
                            label: field.name,
                            iconName: field.isSensitive ? "lock" : "textformat",
                            value: field.isSensitive ? "••••••••••••" : field.value,
                            usesMonospacedFont: field.isSensitive
                        ) {
                            CopyButton(title: "Copy \(field.name)", copied: copiedValue == .customField(field.id)) {
                                copy(field.value, as: .customField(field.id))
                            }
                            .disabled(field.value.isEmpty)
                            .modifier(DetailActionOutline())
                        }

                        if index < presentedItem.customFields.count - 1 {
                            PanelDivider()
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 18) {
                if isEditing {
                    DetailSection(title: "Notes") {
                        TextEditor(text: $draft.item.notes)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 88)
                            .padding(12)
                    }
                } else if !presentedItem.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Notes")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(presentedItem.notes)
                            .font(.body)
                            .foregroundStyle(.primary.opacity(0.86))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                let tags = isEditing ? draft.tags : ItemEditingDraft.uniqueTags(presentedItem.tags)
                if isEditing || !tags.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Tags")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if !tags.isEmpty {
                            ScrollView(.horizontal) {
                                HStack(spacing: 7) {
                                    ForEach(tags, id: \.self) { tag in
                                        tagChip(tag)
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }
                        if isEditing { tagField }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tagChip(_ tag: String) -> some View {
        if !isEditing, let onSelectTag {
            Button { onSelectTag(tag) } label: { tagLabel(tag) }
                .buttonStyle(.plain)
                .help("Show all entries tagged \(tag)")
                .accessibilityIdentifier("entry.filterTag.\(tag)")
        } else {
            tagLabel(tag)
        }
    }

    private func tagLabel(_ tag: String) -> some View {
        HStack(spacing: 6) {
            Text(tag)
            if isEditing {
                Button { draft.removeTag(tag) } label: {
                    Image(systemName: "xmark").imageScale(.small)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove tag \(tag)")
                .accessibilityIdentifier("entry.removeTag.\(tag)")
                .help("Remove tag \(tag)")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(KeeTheme.accent)
        .padding(.horizontal, 9)
        .frame(height: 25)
        .background(KeeTheme.accent.opacity(0.11), in: Capsule())
        .contentShape(Rectangle())
    }

    private var tagInput: some View {
        TextField("Add a tag", text: $draft.tagInput)
            .textFieldStyle(.roundedBorder)
            .focused($tagsHaveFocus)
            .onChange(of: draft.tagInput) { _, text in
                highlightedTag = nil
                draft.enterTags(text)
            }
            .onChange(of: tagsHaveFocus) { highlightedTag = nil }
            .accessibilityIdentifier("entry.tagInput")
    }

    @ViewBuilder
    private var tagField: some View {
        let suggestions = draft.tagSuggestions(from: availableTags)
        tagInput
            .onSubmit {
                let choice = highlightedTag.flatMap { suggestions.contains($0) ? $0 : nil }
                draft.commitTag(choice ?? draft.tagInput)
                highlightedTag = nil
            }
            .onKeyPress(.downArrow) { moveTagHighlight(by: 1, in: suggestions) }
            .onKeyPress(.upArrow) { moveTagHighlight(by: -1, in: suggestions) }
        if draft.hasReservedTag {
            Text("KeeLocker:Favorite is reserved. Use the star to mark a favorite.")
                .font(.callout)
                .foregroundStyle(.red)
        }
        if tagsHaveFocus && !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(suggestions, id: \.self) { tag in
                    Button { draft.commitTag(tag) } label: {
                        Text(tag)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background {
                                if highlightedTag == tag {
                                    RoundedRectangle(cornerRadius: 4).fill(KeeTheme.accent.opacity(0.18))
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("entry.suggestedTag.\(tag)")
                }
            }
            .padding(4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func moveTagHighlight(by offset: Int, in suggestions: [String]) -> KeyPress.Result {
        guard !suggestions.isEmpty else { return .ignored }
        let current = highlightedTag.flatMap { suggestions.firstIndex(of: $0) }
        let next = current.map { min(max($0 + offset, 0), suggestions.count - 1) }
            ?? (offset > 0 ? 0 : suggestions.count - 1)
        highlightedTag = suggestions[next]
        return .handled
    }

    private func copy(_ value: String, as copiedValue: CopiedValue) {
        guard ClipboardOwner.shared.copy(value) else { return }
        let feedbackToken = UUID()
        copyFeedbackToken = feedbackToken
        self.copiedValue = copiedValue

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            guard self.copyFeedbackToken == feedbackToken else { return }
            self.copiedValue = nil
        }
    }

    private func openWebsite() {
        guard let url = presentedItem.websiteURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func invalidateIconImport() {
        iconImports.invalidate()
        importTask?.cancel()
        importTask = nil
        iconImportToken = nil
        importsIcon = false
        isImportingIcon = false
        isDownloadingIcon = false
        iconDownloadFailure = false
        iconImportFailure = false
    }

    private func downloadWebsiteIcon() {
        if isDownloadingIcon { invalidateIconImport(); return }
        guard isEditing, canEdit, let url = FaviconDownloader.origin(for: draft.item.website) else { return }
        invalidateIconImport()
        let token = iconImports.begin()
        let website = draft.item.website
        isDownloadingIcon = true
        importTask = Task {
            defer { if iconImports.isCurrent(token) { isDownloadingIcon = false; importTask = nil } }
            do {
                guard let icon = try await iconImports.loadWebsite(url, request: token),
                      isEditing, canEdit, draft.item.website == website else { return }
                draft.item.useWebsiteIcon(icon, origin: url)
                showsIconPicker = false
            } catch {
                guard !Task.isCancelled, iconImports.isCurrent(token), isEditing else { return }
                iconDownloadFailure = true
            }
        }
    }
}

struct ItemEditingDraft {
    var item: VaultItem
    private(set) var tags: [String]
    var tagInput = ""

    init(_ item: VaultItem = .empty) {
        self.item = item
        tags = Self.uniqueTags(item.tags)
    }

    mutating func enterTags(_ text: String) {
        guard text.rangeOfCharacter(from: VaultTagChange.separators) != nil else {
            if tagInput != text { tagInput = text }
            return
        }
        let parts = text.components(separatedBy: VaultTagChange.separators)
        tagInput = parts.last ?? ""
        tags = Self.uniqueTags(tags + parts.dropLast())
    }

    mutating func commitTag(_ tag: String) {
        tags = Self.uniqueTags(tags + [tag])
        tagInput = ""
    }

    mutating func removeTag(_ tag: String) {
        tags.removeAll { $0 == tag }
    }

    func tagSuggestions(from availableTags: [VaultTagSummary]) -> [String] {
        let prefix = VaultItem.tagKey(tagInput)
        guard !prefix.isEmpty else { return [] }
        let selected = Set(tags.map(VaultItem.tagKey))
        return availableTags.lazy.filter { tag in
            !selected.contains(tag.id) && tag.id.hasPrefix(prefix)
        }.prefix(6).map(\.name)
    }

    static func uniqueTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(VaultItem.tagKey($0)).inserted }
    }

    var hasReservedTag: Bool {
        // Other clients can store a differently cased spelling as an ordinary tag.
        VaultTagChange.isReserved(tagInput) || tags.contains {
            VaultTagChange.isReserved($0) && !item.tags.contains($0)
        }
    }

    var savedItem: VaultItem {
        var saved = item
        let edited = Self.uniqueTags(tags + tagInput.components(separatedBy: VaultTagChange.separators))
        if edited != Self.uniqueTags(item.tags) { saved.tags = edited }
        return saved
    }
}

private enum CopiedValue: Equatable {
    case username
    case password
    case oneTimePassword
    case customField(UUID)
}

private struct PanelLine: DynamicProperty {
    @Environment(\.pixelLength) private var pixel
    let color = Color.primary.opacity(0.10)
    var width: CGFloat { 2 * pixel }
}

private struct DetailSection<Content: View>: View {
    private var line = PanelLine()
    let title: String
    @ViewBuilder let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 0, content: content)
                .background(
                    RoundedRectangle(cornerRadius: KeeTheme.Radius.panel, style: .continuous)
                        .fill(KeeTheme.raisedSurface)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: KeeTheme.Radius.panel, style: .continuous)
                        .strokeBorder(line.color, lineWidth: line.width)
                }
                .clipShape(RoundedRectangle(cornerRadius: KeeTheme.Radius.panel, style: .continuous))
        }
    }
}

private struct CredentialRow<Trailing: View>: View {
    let label: String
    let iconName: String
    let value: String
    var usesMonospacedFont = false
    var onActivate: (() -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let onActivate {
                content
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onActivate)
            } else {
                content.textSelection(.enabled)
            }
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 62)
    }

    private var content: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(usesMonospacedFont ? .system(.body, design: .monospaced) : .body)
                    .foregroundStyle(value.isEmpty ? Color.secondary : Color.primary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)
        }
        .frame(minHeight: 62)
    }
}

private struct EditableCredentialRow: View {
    let label: String
    let iconName: String
    @Binding var text: String
    let prompt: String
    var isSecure = false
    @FocusState private var passwordFocused: Bool
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Group {
                    if isSecure {
                        // Keep one field editor across focus changes. The mask never enters the draft.
                        let visible = passwordFocused && activity == .key
                        let placeholder = !visible && !text.isEmpty ? "••••••••••••••••••••" : prompt
                        let editor = TextField(prompt, text: visible ? $text : .constant(""), prompt: Text(placeholder))
                            .focused($passwordFocused)
                            .textContentType(.password)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .accessibilityIdentifier("entry.password")
                            .onKeyPress(.space, phases: [.down, .repeat]) { key in
                                // Bypass macOS double-space substitution only for literal spaces.
                                guard visible, key.modifiers.isDisjoint(with: [.command, .control, .option]),
                                      let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                                      !editor.hasMarkedText() else { return .ignored }
                                editor.insertText(" ", replacementRange: editor.selectedRange())
                                return .handled
                            }
                            .onChange(of: activity) { _, state in
                                if state != .key { passwordFocused = false }
                            }
                        if #available(macOS 15, *) {
                            editor.writingToolsBehavior(.disabled)
                        } else {
                            editor
                        }
                    } else {
                        TextField(prompt, text: $text)
                            .accessibilityLabel(label)
                    }
                }
                .textFieldStyle(.plain)
                .font(isSecure ? .system(.body, design: .monospaced) : .body)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 62)
    }
}

private struct PanelDivider: View {
    private var line = PanelLine()

    var body: some View {
        Rectangle()
            .fill(line.color)
            .frame(height: line.width)
            .padding(.leading, 46)
            .padding(.trailing, line.width)
            .accessibilityHidden(true)
    }
}

private struct CopyButton: View {
    let title: String
    let copied: Bool
    let action: () -> Void

    var body: some View {
        DetailActionButton(
            title: title,
            iconName: copied ? "checkmark" : "doc.on.doc",
            tint: copied ? KeeTheme.positive : nil,
            action: action
        )
        .accessibilityValue(copied ? "Copied" : "")
    }
}

private struct OneTimePasswordView: View {
    let oneTimePassword: OneTimePassword
    let copied: Bool
    let onCopy: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = remainingSeconds(at: context.date)
            let period = oneTimePassword.safePeriod

            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(KeeTheme.positive.opacity(0.16), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: CGFloat(remaining) / CGFloat(period))
                        .stroke(KeeTheme.positive, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(remaining.formatted())
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(KeeTheme.positive)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text("One-time password")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(oneTimePassword.code)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced).monospacedDigit())
                        .tracking(1.4)
                        .textSelection(.enabled)
                }

                Spacer()

                CopyButton(title: "Copy code", copied: copied, action: onCopy)
                    .modifier(DetailActionOutline())
            }
            .padding(14)
        }
    }

    private func remainingSeconds(at date: Date) -> Int {
        let period = oneTimePassword.safePeriod
        let elapsed = Int(date.timeIntervalSince1970) % period
        return max(period - elapsed, 1)
    }
}
