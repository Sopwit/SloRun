import SwiftUI

struct RunPreparationView: View {
    @State private var model = RunSessionModel()
    @State private var presentsSession = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Label("Demo experience", systemImage: "info.circle").font(.subheadline)
                Text("Free Run").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("Find your rhythm.").font(.title2)
                Text("Explore the run experience with fixed sample metrics. No run is recorded or saved.")
                    .font(.body).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                    Label("Outdoor run", systemImage: "sun.max")
                        .font(.headline)
                    Text("Real outdoor tracking will need location access. This demo does not use GPS.")
                    Text("Heart rate will be available with a supported source in a future phase.")
                }
                .font(.body)
                .padding(SlorunSpacing.large)
                .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent))
                Button {
                    model.start()
                    presentsSession = true
                } label: {
                    Label("Start Run", systemImage: "play.fill")
                }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .accessibilityHint("Opens a demo countdown. No tracking starts.")
                Text("Starts a demo session.").font(.body).foregroundStyle(.secondary)
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Run")
        .fullScreenCover(isPresented: $presentsSession) {
            RunSessionView(model: model) { presentsSession = false }
                .tint(SlorunTheme.accent)
        }
    }
}

#Preview("Preparation") { NavigationStack { RunPreparationView() } }
#Preview("Preparation • dark") { NavigationStack { RunPreparationView() }.preferredColorScheme(.dark) }
#Preview("Preparation • large") { NavigationStack { RunPreparationView() }.environment(\.dynamicTypeSize, .accessibility3) }
