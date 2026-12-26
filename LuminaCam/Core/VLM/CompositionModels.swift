import Foundation

enum Photographer: String, Sendable, Hashable {
    case off, romy, nick
}

struct Composition: Sendable {
    /// Unit coordinates measured from the top left of the submitted frame.
    let crop: CGRect
    let scene: String
    let tip: String
    let photographer: Photographer
    let lut: FilmPreset

    var sceneTitle: String {
        let key = scene.lowercased().replacingOccurrences(of: " ", with: "_")
        switch key {
        case "landscape", "coastal", "coastal_village", "seascape", "nature", "mountain", "cityscape":
            return "风光"
        case "portrait", "portrait_outdoor", "portrait_indoor", "people":
            return "人像"
        case "street", "street_photography":
            return "街拍"
        case "architecture", "building":
            return "建筑"
        case "food":
            return "美食"
        case "night", "night_scene":
            return "夜景"
        default:
            if scene.unicodeScalars.contains(where: \.properties.isIdeographic) {
                return scene
            }
            return scene.replacingOccurrences(of: "_", with: " ")
        }
    }

    private struct Payload: Decodable {
        let crop_box: [Double]
        let scene: String
        let tip: String
        let recommended_photographer: String
        let recommended_lut: String
    }

    static func parse(_ content: String) throws -> Composition {
        var json = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```") {
            // Unwrap one complete fence only; don't salvage a substring from a broken answer.
            json = json.replacingOccurrences(
                of: #"(?is)\A```\s*(?:json)?\s*(\{.*\})\s*```\z"#,
                with: "$1", options: .regularExpression
            )
        }

        guard hasStrictStructure(json),
              let payload = try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)),
              let photographer = Photographer(rawValue: payload.recommended_photographer),
              let lut = FilmPreset(rawValue: payload.recommended_lut) else {
            throw VLMError.invalidResponse
        }
        let box = payload.crop_box
        let scene = payload.scene.trimmingCharacters(in: .whitespacesAndNewlines)
        let tip = payload.tip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard box.count == 4, box.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              box[0] < box[2], box[1] < box[3], !scene.isEmpty, !tip.isEmpty else {
            throw VLMError.invalidResponse
        }
        return Composition(
            crop: CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]),
            scene: scene, tip: tip, photographer: photographer, lut: lut
        )
    }

    // JSONDecoder tolerates trailing commas and ignores duplicate/unknown keys.
    // All five required fields are flat, so there must be exactly five key separators.
    private static func hasStrictStructure(_ json: String) -> Bool {
        var quoted = false
        var escaped = false
        var afterComma = false
        var separators = 0
        for scalar in json.unicodeScalars {
            if quoted {
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" { quoted = false }
                continue
            }
            switch scalar {
            case " ", "\r", "\n", "\t": continue
            case "\"": quoted = true
            case ":": separators += 1
            case "]", "}": if afterComma { return false }
            default: break
            }
            afterComma = scalar == ","
        }
        return separators == 5
    }
}

enum VLMError: LocalizedError, Equatable {
    case configuration, image, network, service(Int), invalidResponse

    var errorDescription: String? {
        switch self {
        case .configuration: return "请在设置中检查 HTTPS 服务地址、API 密钥和模型名称。"
        case .image: return "无法处理取景画面，请重新构图。"
        case .network: return "无法连接 AI 构图服务，请检查网络后重试。"
        case .service(let status): return "AI 构图请求失败（\(status)），请检查服务设置或稍后重试。"
        case .invalidResponse: return "AI 返回的构图数据无效，请重新尝试。"
        }
    }
}
