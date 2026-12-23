import SwiftUI
import PhotosUI

struct ProfileView: View {
    @Environment(RunStore.self) private var store
    @Environment(LocalProfileStore.self) private var profile
    @Environment(RunPreferences.self) private var preferences
    @Environment(AppNavigationRouter.self) private var router
    @Environment(RunCheckpointStore.self) private var recovery
    @Environment(\.openURL) private var openURL
    @State private var editing = false
    @State private var welcomeGuide = false
    var body: some View {
        @Bindable var preferences = preferences
        List {
            Section("Local profile") {
                if let issue = profile.issue {
                    SlorunFeedback(title: "Profile unavailable", message: issue, kind: .error)
                    Button("Retry Profile") { profile.reload() }
                } else if let value = profile.profile {
                    ProfilePortrait(data: value.photoJPEG)
                    Text(value.displayName ?? String(localized: "Your local profile")).font(.headline)
                    Button("Edit Profile") { editing = true }
                } else {
                    ContentUnavailableView("No profile yet", systemImage: "person.crop.circle", description: Text("A name and photo are optional. No account is needed to run."))
                    Button("Create Profile") { editing = true }
                }
            }
            Section {
                Picker("Distance units", selection: $preferences.distanceUnit) {
                    ForEach(DistanceUnit.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                NavigationLink("Running Settings") { RunningSettingsView() }
                Picker("Appearance", selection: $preferences.appearance) {
                    ForEach(AppAppearancePreference.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("App language", value: AppLanguageSupport.activeLanguageDisplayName())
                Button("Open iOS Settings", action: openSystemSettings)
                NavigationLink("Personal Targets") { PersonalGoalsSettingsView() }
            } header: {
                Text("Preferences")
            } footer: {
                Text("Distance units change how distance and pace are displayed.")
            }
            Section("Connections") {
                NavigationLink("Apple Watch") { WatchCompanionView(receiver: .shared) }
                NavigationLink { HealthSettingsView(health: store.health) } label: {
                    VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                        Label("Apple Health", systemImage: "heart")
                        Text("Export saved runs").foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    PlatformIntegrationsSettingsView()
                } label: {
                    VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                        Label("iOS Widgets, Live Activities & Reminders", systemImage: "apps.iphone")
                        Text("Lock Screen, Dynamic Island, widgets & workout reminders").foregroundStyle(.secondary)
                    }
                }
            }
            Section("Data & Help") {
                NavigationLink("Data & Privacy") { DataPrivacyView() }
                Button("Welcome Guide") { welcomeGuide = true }
                    .disabled(router.isSessionInFlight || recovery.blocksNewRun)
                NavigationLink("About Slorun") {
                    List { Section {
                        SlorunSectionHeading("Slorun")
                        Text("Minimal while running. Detailed after running.")
                        Text("Native iPhone GPS recording, local history and suggested training schedules. No account required.")
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String { LabeledContent("Version", value: version) }
                    } }.navigationTitle("About Slorun")
                }
            }
        }
        .navigationTitle("Profile")
        .sheet(isPresented: $editing) { NavigationStack { ProfileEditorView() } }
        .sheet(isPresented: $welcomeGuide) { OnboardingView(isReplayFromSettings: true) }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
struct ProfilePortrait: View {
    let data: Data?
    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "person.crop.circle").resizable().scaledToFit().foregroundStyle(.secondary) }
        }
        .frame(width: 88, height: 88).clipShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(data == nil ? "No profile photo" : "Local profile photo")
    }
}
struct ProfileEditorView: View {
    @Environment(LocalProfileStore.self) private var profile
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var photo: Data?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool
    var body: some View {
        Form {
            Section("Optional profile details") {
                SlorunTextInput(title: "Display name (optional)", text: $name)
                    .textContentType(.nickname).textInputAutocapitalization(.words)
                    .focused($nameFocused).submitLabel(.done).onSubmit { nameFocused = false }
                    .accessibilityHint("At most 60 characters. Stored only on this iPhone.")
                Text("\(name.trimmingCharacters(in: .whitespacesAndNewlines).count) of 60 characters").font(.caption)
                ProfilePortrait(data: photo)
                PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                    Label("Choose Photo", systemImage: "photo").frame(minHeight: SlorunLayout.minimumTarget)
                }.disabled(loadingPhoto)
                if loadingPhoto { SlorunFeedback(title: "Preparing photo…", message: "Your selected image is being resized.", kind: .loading) }
                if photo != nil { Button("Remove Photo", role: .destructive) { photo = nil; selectedPhoto = nil }.frame(minHeight: 44) }
                Text("Optional. Selected images up to 10 MB are resized to at most 512 pixels and stored as a JPEG up to 400 KB without original photo metadata. Changes apply only when saved.").font(.footnote).foregroundStyle(.secondary)
            }
            if let error { Section { SlorunFeedback(title: "Changes not saved", message: error, kind: .error) } }
        }
        .navigationTitle("Edit Profile")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do { try profile.save(name: name, photo: photo); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.disabled(loadingPhoto || name.trimmingCharacters(in: .whitespacesAndNewlines).count > 60)
            }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { nameFocused = false } }
        }
        .onAppear { name = profile.profile?.displayName ?? ""; photo = profile.profile?.photoJPEG }
        .task(id: selectedPhoto) {
            guard let selectedPhoto else { return }
            loadingPhoto = true
            defer { loadingPhoto = false }
            do {
                guard let data = try await selectedPhoto.loadTransferable(type: Data.self), !Task.isCancelled else { return }
                let prepared = try await LocalProfileStore.preparePhotoInBackground(data)
                guard !Task.isCancelled else { return }
                photo = prepared; error = nil
            } catch { self.error = "Photo could not be prepared. Choose an image up to 10 MB or continue without a photo." }
        }
    }
}

#Preview { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
