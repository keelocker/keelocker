import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: VaultStore
    @Binding var tagsExpanded: Bool
    @Binding var groupsExpanded: Bool
    let sidebarRevealRequest: UUID
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            sidebar
                .onChange(of: tagsExpanded) { _, expanded in
                    if expanded, store.filteredTag != nil { revealSelection(using: proxy) }
                }
                .onChange(of: sidebarRevealRequest) { revealSelection(using: proxy) }
        }
    }

    private func revealSelection(using proxy: ScrollViewProxy) {
        switch store.sidebarSelection {
        case let .tag(tag):
            proxy.scrollTo("sidebar.tag.\(VaultItem.tagKey(tag))", anchor: .center)
        case let .group(group):
            proxy.scrollTo(group.id, anchor: .center)
        default:
            break
        }
    }

    private var sidebar: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        sidebarSection(title: "Vault") {
                            SidebarRow(
                                title: "All items",
                                iconName: "square.stack.3d.up.fill",
                                count: store.activeItemCount,
                                isSelected: store.sidebarSelection == .allItems
                            ) {
                                store.navigate(to: .allItems)
                            }

                            SidebarRow(
                                title: "Favorites",
                                iconName: "star.fill",
                                count: store.favoriteCount,
                                isSelected: store.sidebarSelection == .favorites
                            ) {
                                store.navigate(to: .favorites)
                            }

                            if store.showsRecycleBin {
                                SidebarRow(title: "Recycle Bin", iconName: "trash",
                                           count: store.recycleBinCount,
                                           isSelected: store.sidebarSelection == .recycleBin) {
                                    store.navigate(to: .recycleBin)
                                }
                                .accessibilityIdentifier("sidebar.recycleBin")
                            }
                        }

                        sidebarSection(title: "Groups", isExpanded: $groupsExpanded) {
                            groupTree
                        }
                        .animation(
                            reduceMotion || store.isLocked ? nil : KeeTheme.Motion.groupExpansion,
                            value: store.collapsedGroupIDs
                        )

                        tagSection
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)

                Divider()
                    .opacity(0.7)

                vaultFooter
                    .padding(10)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("New Group…") { VaultDialogs.newGroup(store, atRoot: true) }
                .disabled(store.rootGroupCreationParent == nil)
        }
    }

    @ViewBuilder
    private var tagSection: some View {
        let tags = store.tagSummaries
        let selectedKey = store.filteredTag.map(VaultItem.tagKey)
        if !tags.isEmpty {
            sidebarSection(title: "Tags", isExpanded: $tagsExpanded) {
                ForEach(tags) { tag in
                    SidebarRow(title: tag.name, iconName: "tag", count: tag.count,
                               isSelected: selectedKey == tag.id) {
                        store.setTagFilter(tag.name)
                    }
                    .disabled(store.isBusy)
                    .accessibilityIdentifier("sidebar.tag.\(tag.id)")
                    .help(tag.name)
                    .contextMenu {
                        Button("Rename Tag") { VaultDialogs.changeTag(store, tag: tag, rename: true) }
                            .disabled(!store.canEditTags)
                        Button("Delete Tag", role: .destructive) { VaultDialogs.changeTag(store, tag: tag, rename: false) }
                            .disabled(!store.canEditTags)
                    }
                    .id("sidebar.tag.\(tag.id)")
                }
            }
        }
    }

    private var groupTree: some View {
        ForEach(store.visibleGroupRows) { row in
            groupRow(row)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -4)))
        }
    }

    private func groupRow(_ row: VaultGroupTreeRow) -> some View {
        let group = row.group
        let selected: Bool = {
            if case let .group(current) = store.sidebarSelection { return current.id == group.id }
            return false
        }()
        return SidebarRow(title: group.name, iconName: "folder",
                          count: store.count(in: group), isSelected: selected,
                          branch: (row, { store.toggleGroupExpansion(group.id) })) {
            store.navigate(to: .group(group))
        }
        .contextMenu { GroupCommands(store: store, group: group) }
        .id(group.id)
    }

    private var vaultFooter: some View {
        HStack(spacing: SidebarRowLayout.iconToLabelSpacing) {
            HStack(spacing: SidebarRowLayout.iconToLabelSpacing) {
                Image(systemName: "externaldrive")
                    .font(.system(size: SidebarRowLayout.fontSize, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: SidebarRowLayout.iconWidth)
                    .accessibilityHidden(true)
                Text(store.vaultName)
                    .font(.system(size: SidebarRowLayout.fontSize, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Current vault: \(store.vaultName)")
            .accessibilityIdentifier("sidebar.vaultName")
            .help(store.vaultName)

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(SidebarFooterButtonStyle())
            .help("Settings")
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("sidebar.settings")

            Button {
                if VaultDialogs.mayLeave(store) {
                    store.lock()
                    ClipboardOwner.shared.clearForLock()
                }
            } label: {
                Image(systemName: "lock")
            }
            .buttonStyle(SidebarFooterButtonStyle())
            .help("Lock vault")
            .accessibilityLabel("Lock vault")
            .accessibilityIdentifier("sidebar.lock")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    private func sidebarSection<Content: View>(
        title: String,
        isExpanded: Binding<Bool>? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let expanded = isExpanded?.wrappedValue ?? true
        return VStack(alignment: .leading, spacing: 5) {
            if let isExpanded {
                SidebarSectionHeader(title: title, isExpanded: isExpanded)
            } else {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
            }

            if expanded {
                VStack(spacing: SidebarRowLayout.spacing, content: content)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : KeeTheme.Motion.groupExpansion, value: expanded)
    }
}

let sidebarPreferences: UserDefaults = {
    #if DEBUG
    if let suite = ProcessInfo.processInfo.environment["KEELOCKER_TEST_SIDEBAR_PREFERENCES"],
       suite.hasPrefix("KeeLockerUITests.Sidebar."),
       let defaults = UserDefaults(suiteName: suite) {
        return defaults
    }
    #endif
    return .standard
}()

private struct SidebarSectionHeader: View {
    let title: String
    @Binding var isExpanded: Bool
    @State private var isHovered = false

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .opacity(isHovered ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("sidebar.section.\(title.lowercased())")
    }
}

private struct SidebarFooterButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 30, height: 30)
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.14 : (isHovered ? 0.08 : 0)),
                in: RoundedRectangle(cornerRadius: KeeTheme.Radius.compact, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: KeeTheme.Radius.compact, style: .continuous))
            .onHover { isHovered = $0 }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private enum SidebarRowLayout {
    static let height: CGFloat = 28
    static let spacing: CGFloat = 2
    static let fontSize: CGFloat = 13
    static let iconWidth: CGFloat = 16
    static let iconToLabelSpacing: CGFloat = 7
    static let groupLeadingInset: CGFloat = 0.5
    static let indentation: CGFloat = 12
    static let disclosureWidth: CGFloat = 18
}

private struct SidebarRow: View {
    let title: String
    let iconName: String
    var count: Int? = nil
    var isSelected = false
    var branch: (row: VaultGroupTreeRow, toggle: () -> Void)? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            if let branch {
                if branch.row.hasChildren {
                    Button(action: branch.toggle) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(isSelected ? KeeTheme.accent : Color.secondary)
                            .rotationEffect(.degrees(branch.row.isExpanded ? 90 : 0))
                            .frame(width: SidebarRowLayout.disclosureWidth, height: SidebarRowLayout.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("\(branch.row.isExpanded ? "Collapse" : "Expand") \(title)")
                    .accessibilityIdentifier("sidebar.disclosure.\(branch.row.id.uuidString)")
                } else {
                    Color.clear.frame(width: SidebarRowLayout.disclosureWidth)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                selectionButton
                    .accessibilityIdentifier("sidebar.group.\(branch.row.id.uuidString)")
                    .help(branch.row.group.path)
            } else {
                selectionButton
            }
        }
        .padding(.leading, branch.map {
            SidebarRowLayout.groupLeadingInset + CGFloat($0.row.depth) * SidebarRowLayout.indentation
        } ?? 0)
        .frame(height: SidebarRowLayout.height)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: KeeTheme.Radius.row, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var selectionButton: some View {
        Button(action: action) {
            HStack(spacing: SidebarRowLayout.iconToLabelSpacing) {
                Image(systemName: iconName)
                    .font(.system(size: SidebarRowLayout.fontSize, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? KeeTheme.accent : Color.secondary)
                    .frame(width: SidebarRowLayout.iconWidth)
                Text(title)
                    .font(.system(size: SidebarRowLayout.fontSize, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
                if let count, count > 0 {
                    Text(count.formatted())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(
                            isSelected
                                ? KeeTheme.accent.opacity(0.86)
                                : Color(nsColor: .tertiaryLabelColor)
                        )
                }
            }
            .foregroundStyle(isSelected ? KeeTheme.accent : Color.primary)
            .padding(.leading, branch == nil ? 10 : 0)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity)
            .frame(height: SidebarRowLayout.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var backgroundColor: Color {
        if isSelected { return KeeTheme.accent.opacity(isHovered ? 0.18 : 0.14) }
        if isHovered { return Color.primary.opacity(0.055) }
        return .clear
    }
}
