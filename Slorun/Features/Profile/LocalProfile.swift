import Foundation
import Observation
import UIKit
import ImageIO

nonisolated struct LocalProfile: Codable, Equatable, Sendable {
    var version = 1
    var displayName: String?
    var photoJPEG: Data?
}
@MainActor @Observable final class LocalProfileStore {
    enum Failure: LocalizedError {
        case invalid, unavailable
        var errorDescription: String? {
            switch self { case .invalid: "Use a name of at most 60 characters and a valid photo smaller than 10 MB."
            case .unavailable: "Local profile could not be read. Retry before replacing its data." }
        }
    }
    nonisolated static let maximumPhotoInput = 10 * 1024 * 1024
    nonisolated static let maximumPhotoBytes = 400 * 1024
    nonisolated static let maximumFileBytes = 600 * 1024
    private(set) var profile: LocalProfile?
    private(set) var issue: String?
    @ObservationIgnored private let url: URL?
    init(url: URL? = nil, transient: Bool = false) {
        self.url = transient ? nil : (url ?? (try? PrivateLocalFiles.directory("LocalProfile").appendingPathComponent("profile-v1.json")))
        if !transient, self.url == nil { issue = "Local profile storage is unavailable." }
        else { reload() }
    }
    func reload() {
        guard let url else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { profile = nil; issue = nil; return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= Self.maximumFileBytes else { throw Failure.invalid }
            let value = try JSONDecoder().decode(LocalProfile.self, from: Data(contentsOf: url))
            guard value.version == 1, try normalizedName(value.displayName ?? "") == value.displayName,
                  value.photoJPEG.map(Self.validStoredPhoto) ?? true else { throw Failure.invalid }
            profile = value; issue = nil
        } catch { issue = "Local profile data is unavailable. It has not been deleted. Retry loading it." }
    }
    func save(name: String, photo: Data?) throws {
        guard issue == nil else { throw Failure.unavailable }
        let normalized = try normalizedName(name)
        guard photo.map(Self.validStoredPhoto) ?? true else { throw Failure.invalid }
        let value = LocalProfile(displayName: normalized, photoJPEG: photo)
        let encoded = try JSONEncoder().encode(value)
        guard encoded.count <= Self.maximumFileBytes else { throw Failure.invalid }
        if let url { try PrivateLocalFiles.write(encoded, to: url) }
        else { throw Failure.unavailable }
        profile = value; issue = nil
    }
    func deleteProfile() throws {
        if let url, FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        profile = nil
        issue = nil
    }
    /// Downsample before decoding pixels; re-encoding strips input EXIF/location metadata.
    nonisolated static func preparePhoto(_ data: Data) throws -> Data {
        guard data.count <= maximumPhotoInput,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary),
              let jpeg = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.75), validStoredPhoto(jpeg) else { throw Failure.invalid }
        return jpeg
    }
    nonisolated static func preparePhotoInBackground(_ data: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try preparePhoto(data)
        }.value
    }
    private func normalizedName(_ name: String) throws -> String? {
        let result = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.count <= 60, !result.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw Failure.invalid }
        return result.isEmpty ? nil : result
    }
    nonisolated private static func validStoredPhoto(_ data: Data) -> Bool {
        guard data.count <= maximumPhotoBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 512, height <= 512 else { return false }
        return true
    }
}
