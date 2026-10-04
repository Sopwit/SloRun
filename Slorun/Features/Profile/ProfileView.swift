import SwiftUI

struct ProfileView: View {
    private let runner = ProfileDemoData.runner

    var body: some View {
        List {
            Section("Runner") {
                Label(runner.name, systemImage: "person.crop.circle").font(.headline)
                Text("Sample profile. These are not your personal settings.").foregroundStyle(.secondary)
            }
            Section("Goals · sample") {
                LabeledContent("Weekly distance", value: String(localized: "\(runner.weeklyGoalKilometers.formatted()) km"))
                LabeledContent("Training goal", value: runner.trainingGoal)
            }
            Section("Preferences") {
                LabeledContent("Units", value: runner.units)
                Text("The prototype uses kilometers. Unit selection will arrive later.").foregroundStyle(.secondary)
                LabeledContent("Appearance", value: "Follows system")
            }
            Section("Connections") {
                NavigationLink {
                    List {
                        Section("Apple Health") {
                            Text("Not configured").font(.headline)
                            Text("Health access is not implemented. No permissions are requested and no health data is read.")
                        }
                    }.navigationTitle("Apple Health")
                } label: {
                    VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                        Label("Apple Health", systemImage: "heart")
                        Text("Not configured · future integration").font(.body).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Gear · sample") { LabeledContent("Running shoes", value: runner.shoes) }
            Section("Privacy & App") {
                NavigationLink("Privacy") {
                    List {
                        Section("Your data") {
                            Text("Completed Free Runs and their GPS routes are stored locally on this iPhone. Training plans and profile information remain sample data.")
                            Text("Slorun records your location only after you enable GPS in Run. Ongoing runs use location in the background. Completed runs are saved locally and can be deleted from Run History. Unfinished runs remain in memory only. No health data is read and no data is sent to a backend.")
                        }
                    }.navigationTitle("Privacy")
                }
                NavigationLink("About Slorun") {
                    List {
                        Section {
                            Text("Slorun").font(.title.weight(.bold))
                            Text("Minimal while running. Detailed after running.")
                            Text("A native iPhone running app with outdoor GPS tracking. Live and completed routes use Apple Maps. Completed runs are saved on this iPhone with SwiftData.").foregroundStyle(.secondary)
                            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                                LabeledContent("Version", value: version)
                            }
                        }
                    }.navigationTitle("About Slorun")
                }
            }
        }
        .navigationTitle("Profile")
    }
}

#Preview { NavigationStack { ProfileView() } }
#Preview("Dark • large") { NavigationStack { ProfileView() }.preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
