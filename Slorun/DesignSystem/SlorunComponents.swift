import SwiftUI

/// System text styles scale without imposing a maximum accessibility size.
enum SlorunTypography {
    static let hero = Font.system(.largeTitle, design: .rounded, weight: .bold)
    static let section = Font.title2.weight(.semibold)
    static let action = Font.headline
    static let supporting = Font.subheadline
}

struct SlorunSectionHeading: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }
    var body: some View {
        Text(title).font(SlorunTypography.section).accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Centers padded content inside a scrolling screen without changing native list margins.
    func slorunReadingColumn(inset: CGFloat = SlorunSpacing.standard) -> some View {
        frame(maxWidth: SlorunLayout.readingWidth, alignment: .leading)
            .padding(inset)
            .frame(maxWidth: .infinity)
    }
}

struct SlorunSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
            Divider()
            SlorunSectionHeading(title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SlorunCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.medium) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SlorunSpacing.standard)
            .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent))
            .overlay {
                RoundedRectangle(cornerRadius: SlorunRadius.prominent)
                    .strokeBorder(SlorunTheme.border, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

enum SlorunFeedbackKind {
    case information, loading, success, warning, error
    var symbol: String {
        switch self {
        case .information: "info.circle"
        case .loading: "clock"
        case .success: "checkmark.circle"
        case .warning, .error: "exclamationmark.triangle"
        }
    }
    var color: Color {
        switch self {
        case .information, .loading: SlorunTheme.accent
        case .success: SlorunTheme.success
        case .warning: SlorunTheme.warning
        case .error: SlorunTheme.error
        }
    }
}

/// Feedback never relies on color alone. Retry actions remain owned by the feature.
struct SlorunFeedback: View {
    let title: LocalizedStringKey
    let message: String
    var kind: SlorunFeedbackKind = .information
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            HStack(alignment: .top, spacing: SlorunSpacing.small) {
                if kind == .loading { SwiftUI.ProgressView().accessibilityHidden(true) }
                else { Image(systemName: kind.symbol).foregroundStyle(kind.color).accessibilityHidden(true) }
                Text(title).font(.headline)
            }
            Text(verbatim: message).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct SlorunSecondaryButtonStyle: ButtonStyle {
    var fullWidth = false
    var minimumHeight = SlorunLayout.minimumTarget
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(SlorunTypography.action)
            .padding(.horizontal, SlorunSpacing.standard)
            .padding(.vertical, SlorunSpacing.medium)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minimumHeight)
            .foregroundStyle(SlorunTheme.accent)
            .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.compact))
            .overlay { RoundedRectangle(cornerRadius: SlorunRadius.compact).strokeBorder(SlorunTheme.border).allowsHitTesting(false) }
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

/// A persistent label supplements the placeholder and native focus/keyboard behavior.
struct SlorunTextInput: View {
    let title: LocalizedStringKey
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(title).font(SlorunTypography.supporting).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(title, text: $text).frame(minHeight: SlorunLayout.minimumTarget)
        }
    }
}

private struct SlorunComponentGallery: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Text("Find your rhythm.").font(SlorunTypography.hero)
                SlorunSectionHeading("Your next step")
                SlorunCard {
                    SlorunFeedback(title: "Ready to run", message: "Choose a goal before starting.", kind: .success)
                    Button("Start Run") {}.buttonStyle(SlorunPrimaryButtonStyle())
                    Button("Run History") {}.buttonStyle(SlorunSecondaryButtonStyle())
                }
                SlorunCard {
                    SlorunFeedback(title: "Preparing photo", message: "Your photo is being resized.", kind: .loading)
                    SlorunFeedback(title: "Could not save", message: "Your result remains available. Try saving again.", kind: .error)
                    SlorunTextInput(title: "Display name (optional)", text: .constant(""))
                }
                ContentUnavailableView("No saved runs", systemImage: "figure.run", description: Text("Finish a run to see it here."))
            }.padding()
        }.background(SlorunTheme.background)
    }
}
#Preview("Components • light") { SlorunComponentGallery() }
#Preview("Components • dark") { SlorunComponentGallery().preferredColorScheme(.dark) }
#Preview("Components • accessibility") {
    SlorunComponentGallery().environment(\.dynamicTypeSize, .accessibility5)
}
#Preview("Active metrics • large") {
    ScrollView { RunMetricView(title: "Current pace", value: "—", unit: "min/km", prominent: true).padding() }
        .environment(\.dynamicTypeSize, .accessibility3)
}
