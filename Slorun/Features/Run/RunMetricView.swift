import SwiftUI

/// Shared by Run screens only; combines the label, value, and unit for VoiceOver.
struct RunMetricView: View {
    let title: LocalizedStringKey
    let value: String
    let unit: LocalizedStringKey
    var prominent = false
    @ScaledMetric(relativeTo: .largeTitle) private var paceSize = 80

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            Text(title).font(.headline)
            Text(verbatim: value)
                .font(prominent ? .system(size: paceSize, weight: .bold, design: .rounded) : .largeTitle.weight(.semibold))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Text(unit).font(.body).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
