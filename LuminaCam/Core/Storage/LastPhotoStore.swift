import UIKit

struct LastCapture {
    let original: UIImage
    let processed: UIImage
    let preset: FilmPreset
    let photographer: Photographer
}

final class LastPhotoStore {
    static let shared = LastPhotoStore()

    private let directory: URL
    private let originalURL: URL
    private let processedURL: URL
    private let metaURL: URL

    init(directory: URL? = nil) {
        let root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LuminaCam", isDirectory: true)
        self.directory = root
        originalURL = root.appendingPathComponent("last-original.jpg")
        processedURL = root.appendingPathComponent("last-processed.jpg")
        metaURL = root.appendingPathComponent("last-meta.json")
    }

    func save(_ capture: LastCapture) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? capture.original.jpegData(compressionQuality: 0.9)?.write(to: originalURL, options: .atomic)
        try? capture.processed.jpegData(compressionQuality: 0.9)?.write(to: processedURL, options: .atomic)
        let meta = Meta(preset: capture.preset.rawValue, photographer: capture.photographer.rawValue)
        try? JSONEncoder().encode(meta).write(to: metaURL, options: .atomic)
    }

    func load() -> LastCapture? {
        guard let original = UIImage(contentsOfFile: originalURL.path),
              let processed = UIImage(contentsOfFile: processedURL.path),
              let data = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(Meta.self, from: data),
              let preset = FilmPreset(rawValue: meta.preset),
              let photographer = Photographer(rawValue: meta.photographer) else { return nil }
        return LastCapture(original: original, processed: processed, preset: preset, photographer: photographer)
    }

    private struct Meta: Codable {
        let preset: String
        let photographer: String
    }
}
