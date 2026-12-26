import Foundation
import Observation

@Observable
final class AppSettings {
    private let defaults: UserDefaults
    var baseURL: String { didSet { defaults.set(baseURL, forKey: "baseURL") } }
    var apiKey: String { didSet { defaults.set(apiKey, forKey: "apiKey") } }
    var model: String { didSet { defaults.set(model, forKey: "model") } }
    var mock: Bool { didSet { defaults.set(mock, forKey: "mockVLM") } }
    var applyRecommendations: Bool { didSet { defaults.set(applyRecommendations, forKey: "applyRecommendations") } }
    var autoShutter: Bool { didSet { defaults.set(autoShutter, forKey: "autoShutter") } }
    var grid: Bool { didSet { defaults.set(grid, forKey: "showGrid") } }
    var aspect: FrameAspect { didSet { defaults.set(aspect.rawValue, forKey: "frameAspect") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        baseURL = defaults.string(forKey: "baseURL") ?? "https://generativelanguage.googleapis.com/v1beta/openai"
        apiKey = defaults.string(forKey: "apiKey") ?? ""
        model = defaults.string(forKey: "model") ?? "gemini-helium"
        mock = defaults.bool(forKey: "mockVLM")
        applyRecommendations = defaults.object(forKey: "applyRecommendations") as? Bool ?? true
        autoShutter = defaults.bool(forKey: "autoShutter")
        grid = defaults.object(forKey: "showGrid") as? Bool ?? true
        aspect = FrameAspect(rawValue: defaults.string(forKey: "frameAspect") ?? "") ?? .threeFour
    }

    var client: VLMCompositionClient {
        VLMCompositionClient(baseURL: baseURL, apiKey: apiKey, model: model, mock: mock)
    }
}
