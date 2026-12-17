import SwiftUI

public enum SamsungHealthTheme {
    public static let emerald = Color(red: 0.05, green: 0.74, blue: 0.54)
    public static let mint = Color(red: 0.16, green: 0.85, blue: 0.64)
    public static let coral = Color(red: 1.00, green: 0.35, blue: 0.43)
    public static let indigo = Color(red: 0.42, green: 0.36, blue: 0.91)
    public static let amber = Color(red: 1.00, green: 0.62, blue: 0.26)
    public static let cyan = Color(red: 0.00, green: 0.79, blue: 0.80)
    public static let cobalt = Color(red: 0.23, green: 0.51, blue: 0.96)

    public static var screenBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    public static var cardBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    public static var subtleFill: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemGroupedBackground)
        #else
        Color.gray.opacity(0.12)
        #endif
    }
}

public struct SamsungCardModifier: ViewModifier {
    public var padding: CGFloat

    public init(padding: CGFloat = 16) {
        self.padding = padding
    }

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(SamsungHealthTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
            )
    }
}

public extension View {
    func samsungCard(padding: CGFloat = 16) -> some View {
        modifier(SamsungCardModifier(padding: padding))
    }

    @ViewBuilder
    func inlineNavigationTitleIfSupported() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
