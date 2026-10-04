import SwiftUI

struct SlorunPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, SlorunSpacing.standard)
            .padding(.vertical, SlorunSpacing.small)
            .background(SlorunTheme.accent, in: RoundedRectangle(cornerRadius: SlorunRadius.compact))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
    }
}
