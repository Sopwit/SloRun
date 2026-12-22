import SwiftUI

struct RunHistoryView: View {
    @Environment(RunStore.self) private var store
    var body: some View {
        List {
            RunStoreNotice()
            if store.history.isEmpty, store.historyError == nil {
                ContentUnavailableView("No saved runs", systemImage: "figure.run",
                                       description: Text("Start a Free Run from the Run tab. Completed runs will appear here."))
            }
            ForEach(store.history) { entry in
                NavigationLink { StoredRunDetailView(id: entry.id) } label: { RunSummaryRow(run: entry.snapshot) }
            }
        }
        .navigationTitle("Run History")
        .refreshable { store.refresh() }
    }
}

struct RunStoreNotice: View {
    @Environment(RunStore.self) private var store
    var body: some View {
        if store.historyError != nil || store.invalidSummaryCount > 0 {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                if let message = store.historyError {
                    SlorunFeedback(title: "History unavailable", message: message, kind: .error)
                    Button("Retry History") { store.refresh() }.buttonStyle(SlorunSecondaryButtonStyle())
                }
                if store.invalidSummaryCount > 0 {
                    SlorunFeedback(title: "Some runs unavailable",
                                   message: "Some saved runs contain unreadable summary data and cannot be shown. Your stored data has not been deleted.",
                                   kind: .warning)
                }
            }
        }
    }
}

struct StoredRunDetailView: View {
    let id: UUID
    var done: (() -> Void)? = nil
    @Environment(RunStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: RunSessionSnapshot?
    @State private var loadError: String?
    @State private var confirmsDelete = false
    @State private var deleteError: String?

    var body: some View {
        Group {
            if let snapshot {
                RunDetailView(snapshot: snapshot, done: done)
            } else if let loadError {
                ContentUnavailableView {
                    Label("Run unavailable", systemImage: "exclamationmark.circle")
                } description: { Text(loadError) } actions: {
                    Button("Retry", action: load).buttonStyle(SlorunSecondaryButtonStyle())
                }
            } else {
                SwiftUI.ProgressView("Loading run…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: id) { load() }
        .toolbar {
            if snapshot != nil && !store.health.exporting.contains(id) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmsDelete = true } label: { Label("Delete Run", systemImage: "trash") }
                }
            }
        }
        .alert("Delete this run?", isPresented: $confirmsDelete) {
            Button("Delete Run", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the saved run, splits, and GPS route from this iPhone. This cannot be undone. Any Apple Health copy remains in Apple Health.") }
        .alert("Could not delete run", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(deleteError ?? "") }
    }
    private func load() {
        do { snapshot = try store.load(id); loadError = nil }
        catch { loadError = error.localizedDescription }
    }
    private func delete() {
        do {
            try store.delete(id)
            if let done { done() } else { dismiss() }
        } catch { deleteError = "The run has not been deleted. Retry when local storage is available." }
    }
}
