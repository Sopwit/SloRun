import Foundation
import Observation

/// Owns startup/recovery. Failed persistent initialization never substitutes a disposable store.
@MainActor @Observable
final class RunStorage {
    private(set) var store: RunStore?
    private(set) var unavailable = false
    @ObservationIgnored private let inMemory: Bool

    init(store: RunStore? = nil, inMemory: Bool = false) {
        self.store = store
        self.inMemory = inMemory
        if store == nil { retry() }
    }
    func retry() {
        do {
            store = RunStore(container: try RunStore.makeContainer(inMemory: inMemory))
            unavailable = false
        } catch { unavailable = true }
    }
}
