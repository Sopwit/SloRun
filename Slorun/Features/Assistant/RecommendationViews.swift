import SwiftUI

struct RecommendationCardView: View {
    let recommendation: RunRecommendation
    var onAction: ((RecommendationAction) -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        SlorunCard {
            HStack(alignment: .top, spacing: SlorunSpacing.small) {
                VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                    Text(recommendation.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(recommendation.message)
                        .font(.body)
                }
                Spacer(minLength: SlorunSpacing.small)
                if recommendation.dismissible, let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: SlorunLayout.minimumTarget, minHeight: SlorunLayout.minimumTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss \(recommendation.title)")
                }
            }
            Text(recommendation.reason)
                .font(SlorunTypography.supporting)
                .foregroundStyle(.secondary)
            if let action = recommendation.action, let onAction {
                Button(action.buttonTitle) { onAction(action) }
                    .buttonStyle(SlorunSecondaryButtonStyle())
                    .accessibilityHint("Prepares this option without starting GPS recording.")
            }
        }
    }
}

struct PostRunInsightsSection: View {
    let insights: [PostRunInsight]

    var body: some View {
        if !insights.isEmpty {
            SlorunSection("Run Insights") {
                VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                    ForEach(insights) { insight in
                        SlorunCard {
                            Text(insight.title)
                                .font(.headline)
                            Text(insight.detail)
                                .font(.body)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
