import SwiftUI

struct SlorunPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SlorunTypography.action)
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, SlorunSpacing.standard)
            .padding(.vertical, SlorunSpacing.small)
            .frame(maxWidth: .infinity, minHeight: SlorunLayout.runControlTarget)
            .background(SlorunTheme.accent, in: RoundedRectangle(cornerRadius: SlorunRadius.compact))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
    }
}
