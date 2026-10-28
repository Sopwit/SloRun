import Foundation
import Observation

@MainActor @Observable final class RunCheckpointStore {
    private(set) var pending: RunCheckpoint?
    private(set) var issue: String?
    @ObservationIgnored private let url: URL?
    @ObservationIgnored private var recordingID: UUID?
    @ObservationIgnored private var lastWriteSeconds: Double?
    static let interval: Double = 15
    var blocksNewRun: Bool { pending != nil || issue != nil }
    init(url: URL? = nil, transient: Bool = false) {
        self.url = transient ? nil : (url ?? (try? PrivateLocalFiles.directory("RunRecovery").appendingPathComponent("checkpoint-v1.plist")))
        if !transient, self.url == nil { issue = "Interrupted-run storage is unavailable." }
        else { reload() }
    }
    func reload() {
        guard let url else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { pending = nil; issue = nil; return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= RunCheckpoint.maximumBytes else { throw RunCheckpoint.Invalid() }
            pending = try RunCheckpoint.decode(Data(contentsOf: url)); issue = nil
        } catch { pending = nil; issue = "Interrupted-run checkpoint is unreadable or unsupported. Completed runs are unaffected. Retry or explicitly discard this checkpoint." }
    }
    func shouldWrite(at seconds: Double, force: Bool = false) -> Bool {
        force || lastWriteSeconds.map { seconds - $0 >= Self.interval } ?? true
    }
    func write(_ checkpoint: RunCheckpoint, at seconds: Double) throws {
        if pending == nil, issue == nil { recordingID = checkpoint.sessionID }
        guard seconds.isFinite, pending == nil || pending?.sessionID == checkpoint.sessionID,
              issue == nil || pending?.sessionID == checkpoint.sessionID || recordingID == checkpoint.sessionID else { throw RunCheckpoint.Invalid() }
        lastWriteSeconds = seconds
        do {
            let data = try checkpoint.encode()
            guard let url else { throw RunCheckpoint.Invalid() }
            try PrivateLocalFiles.write(data, to: url)
            pending = checkpoint; issue = nil; lastWriteSeconds = seconds
        } catch { issue = "Checkpoint could not be saved. Keep Slorun open; recovery may be incomplete."; throw error }
    }
    func clearAfterSave(sessionID: UUID) throws {
        guard pending?.sessionID == sessionID else { return }
        try discard()
    }
    /// Called only after an explicit discard confirmation, or a matching acknowledged normal save.
    func discard() throws {
        guard let url else { throw RunCheckpoint.Invalid() }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            pending = nil; issue = nil; lastWriteSeconds = nil; recordingID = nil
        } catch { issue = "Checkpoint could not be cleared. Retry without deleting completed runs."; throw error }
    }
}
