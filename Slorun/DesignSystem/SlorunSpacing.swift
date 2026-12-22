import Foundation

enum SlorunSpacing {
    static let extraSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let standard: CGFloat = 16
    static let large: CGFloat = 24
    static let extraLarge: CGFloat = 32
}

/// Reading width, not a device-specific breakpoint.
nonisolated enum SlorunLayout {
    static let readingWidth: CGFloat = 680
    static let minimumTarget: CGFloat = 44
    static let runControlTarget: CGFloat = 64
}
