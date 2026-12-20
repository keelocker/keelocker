import SwiftUI

enum KeeTheme {
    static let accent = Color(red: 0.294, green: 0.388, blue: 0.824)
    static let positive = Color(red: 0.184, green: 0.616, blue: 0.408)
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let listSurface = Color(nsColor: .controlBackgroundColor)
    static let raisedSurface = Color(nsColor: .textBackgroundColor)
    static let separator = Color(nsColor: .separatorColor)

    enum Radius {
        static let compact: CGFloat = 7
        static let row: CGFloat = 10
        static let panel: CGFloat = 14
        static let large: CGFloat = 18
    }

    enum Spacing {
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let regular: CGFloat = 16
        static let large: CGFloat = 24
        static let xLarge: CGFloat = 32
        static let huge: CGFloat = 40
    }

    enum Toolbar {
        static let controlHeight: CGFloat = 40
    }

    enum Motion {
        // Keep repeated disclosure clicks responsive without a bounce or stagger.
        static let groupExpansion = Animation.easeOut(duration: 0.15)
    }
}
extension ItemColor {
    var color: Color {
        switch self {
        case .indigo: Color(red: 0.32, green: 0.39, blue: 0.82)
        case .blue: Color(red: 0.20, green: 0.48, blue: 0.84)
        case .cyan: Color(red: 0.15, green: 0.58, blue: 0.72)
        case .mint: Color(red: 0.20, green: 0.63, blue: 0.55)
        case .green: Color(red: 0.18, green: 0.58, blue: 0.34)
        case .orange: Color(red: 0.86, green: 0.46, blue: 0.18)
        case .pink: Color(red: 0.82, green: 0.32, blue: 0.50)
        case .purple: Color(red: 0.54, green: 0.34, blue: 0.76)
        case .graphite: Color(red: 0.28, green: 0.30, blue: 0.34)
        }
    }
}

struct DetailActionOutline: ViewModifier {
    @Environment(\.pixelLength) private var pixel

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: pixel)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

struct DetailActionButton: View {
    enum Size { case header, row }

    let title: String
    let iconName: String
    var size: Size = .row
    var precedesDivider = false
    var tint: Color?
    var role: ButtonRole?
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.pixelLength) private var pixel
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let side: CGFloat = size == .header ? 40 : 32
        let highlighted = hovered && isEnabled
        let neutral: Color = highlighted ? .primary : .secondary
        Button(role: role, action: action) {
            Image(systemName: iconName)
                .font(.system(size: size == .header ? 14 : 13, weight: .regular))
                .foregroundStyle(role == .destructive ? Color.red : (tint ?? neutral))
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.primary.opacity(highlighted ? 0.11 : 0))
                .padding(3)
                // The divider occupies the next button's first pixel, unlike the inset outer stroke.
                .padding(.trailing, precedesDivider ? -pixel : 0)
        }
        .overlay(alignment: .trailing) {
            if precedesDivider {
                Rectangle()
                    .fill(.primary.opacity(0.15))
                    .frame(width: pixel)
                    .padding(.vertical, 9)
                    .padding(.trailing, -pixel)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.12),
                value: configuration.isPressed
            )
    }
}

extension AppearanceChoice {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
