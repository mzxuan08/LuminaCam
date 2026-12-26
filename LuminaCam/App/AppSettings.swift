import Foundation
import Observation

enum MockScene: String, CaseIterable, Sendable {
    case landscape
    case portrait

    var title: String {
        switch self {
        case .landscape: "风光"
        case .portrait: "人像"
        }
    }

    var resource: String {
        switch self {
        case .landscape: "Sample"
        case .portrait: "SamplePortrait"
        }
    }
}

@Observable
final class AppSettings {
    private let defaults: UserDefaults
    private let usesKeychain: Bool
    var baseURL: String { didSet { defaults.set(baseURL, forKey: "baseURL") } }
    var apiKey: String {
        didSet {
            if usesKeychain {
                KeychainStore.write(apiKey)
                defaults.removeObject(forKey: "apiKey")
            } else {
                defaults.set(apiKey, forKey: "apiKey")
            }
        }
    }
    var model: String { didSet { defaults.set(model, forKey: "model") } }
    var mock: Bool { didSet { defaults.set(mock, forKey: "mockVLM") } }
    var applyRecommendations: Bool { didSet { defaults.set(applyRecommendations, forKey: "applyRecommendations") } }
    var autoShutter: Bool { didSet { defaults.set(autoShutter, forKey: "autoShutter") } }
    var grid: Bool { didSet { defaults.set(grid, forKey: "showGrid") } }
    var aspect: FrameAspect { didSet { defaults.set(aspect.rawValue, forKey: "frameAspect") } }
    var preset: FilmPreset { didSet { defaults.set(preset.rawValue, forKey: "filmPreset") } }
    var photographer: Photographer { didSet { defaults.set(photographer.rawValue, forKey: "photographer") } }
    var mockScene: MockScene { didSet { defaults.set(mockScene.rawValue, forKey: "mockScene") } }

    init(defaults: UserDefaults = .standard, usesKeychain: Bool? = nil) {
        self.defaults = defaults
        self.usesKeychain = usesKeychain ?? (defaults === UserDefaults.standard)
        baseURL = defaults.string(forKey: "baseURL") ?? "https://generativelanguage.googleapis.com/v1beta/openai"
        model = defaults.string(forKey: "model") ?? "gemini-helium"
        mock = defaults.bool(forKey: "mockVLM")
        applyRecommendations = defaults.object(forKey: "applyRecommendations") as? Bool ?? true
        autoShutter = defaults.bool(forKey: "autoShutter")
        grid = defaults.object(forKey: "showGrid") as? Bool ?? true
        aspect = FrameAspect(rawValue: defaults.string(forKey: "frameAspect") ?? "") ?? .threeFour
        preset = FilmPreset(rawValue: defaults.string(forKey: "filmPreset") ?? "") ?? .natural
        photographer = Photographer(rawValue: defaults.string(forKey: "photographer") ?? "") ?? .off
        mockScene = MockScene(rawValue: defaults.string(forKey: "mockScene") ?? "") ?? .landscape
        if self.usesKeychain {
            if let stored = KeychainStore.read() {
                apiKey = stored
                defaults.removeObject(forKey: "apiKey")
            } else if let legacy = defaults.string(forKey: "apiKey"), !legacy.isEmpty {
                apiKey = legacy
                KeychainStore.write(legacy)
                defaults.removeObject(forKey: "apiKey")
            } else {
                apiKey = ""
            }
        } else {
            apiKey = defaults.string(forKey: "apiKey") ?? ""
        }
    }

    var client: VLMCompositionClient {
        VLMCompositionClient(baseURL: baseURL, apiKey: apiKey, model: model, mock: mock,
                             mockPortrait: mockScene == .portrait)
    }
}
