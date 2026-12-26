import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import simd

enum FilmPreset: String, CaseIterable, Sendable {
    case natural
    case kodakGold = "kodak_gold"
    case fujiClassic = "fuji_classic"
    case ccdCool = "ccd_cool"

    var title: String {
        switch self {
        case .natural: "Natural"
        case .kodakGold: "Kodak Gold"
        case .fujiClassic: "Fuji Classic"
        case .ccdCool: "CCD Cool"
        }
    }
}

enum LUTLoader {
    struct Cube: Sendable {
        let dimension: Int
        let data: Data
    }

    enum ParseError: Error, Equatable {
        case invalidSize
        case unsupportedDomain
        case invalidRow(Int)
        case wrongEntryCount
    }

    /// Normalized 3D .cube files and Core Image both vary red fastest, then green, then blue.
    /// Reject non-unit input domains rather than silently applying the wrong transfer function.
    static func parse(_ text: String) throws -> Cube {
        var size: Int?
        var entries = [SIMD4<Float>]()
        let source = text.drop(while: { $0 == "\u{FEFF}" })
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, line) in lines.enumerated() {
            let fields = line.prefix(while: { $0 != "#" }).split(whereSeparator: \.isWhitespace)
            guard let first = fields.first else { continue }
            switch first {
            case "TITLE":
                continue
            case "LUT_3D_SIZE":
                guard size == nil, fields.count == 2,
                      let n = Int(fields[1]), (2...128).contains(n) else {
                    throw ParseError.invalidSize
                }
                size = n
                entries.reserveCapacity(n * n * n)
            case "DOMAIN_MIN", "DOMAIN_MAX":
                let expected: Float = first == "DOMAIN_MIN" ? 0 : 1
                guard fields.count == 4, fields.dropFirst().allSatisfy({ Float($0) == expected }) else {
                    throw ParseError.unsupportedDomain
                }
            default:
                guard let n = size, fields.count == 3,
                      let r = Float(first), let g = Float(fields[1]), let b = Float(fields[2]),
                      r.isFinite, g.isFinite, b.isFinite else {
                    throw ParseError.invalidRow(index + 1)
                }
                guard entries.count < n * n * n else { throw ParseError.wrongEntryCount }
                entries.append(SIMD4(r, g, b, 1))
            }
        }
        guard let n = size else { throw ParseError.invalidSize }
        guard entries.count == n * n * n else { throw ParseError.wrongEntryCount }
        return Cube(dimension: n, data: entries.withUnsafeBytes { Data($0) })
    }

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    // Share the immutable cube data, not mutable CIFilter instances, between capture and preview.
    private static let natural = load(.natural)
    private static let kodakGold = load(.kodakGold)
    private static let fujiClassic = load(.fujiClassic)
    private static let ccdCool = load(.ccdCool)

    private static let stillContext = CIContext(options: [.cacheIntermediates: false])

    /// Sample the center of the ungraded view once, before running the four
    /// cubes. The resulting thumbnails never retain a camera pixel buffer.
    static func thumbnails(_ source: CIImage, photographer: Photographer = .off) async -> [FilmPreset: UIImage] {
        let bounds = source.extent
        guard !bounds.isInfinite, !bounds.isEmpty else { return [:] }
        let target = CGRect(x: 0, y: 0, width: 192, height: 112)
        let scale = max(target.width / bounds.width, target.height / bounds.height)
        let fill = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                     tx: target.midX - scale * bounds.midX,
                                     ty: target.midY - scale * bounds.midY)
        guard let sample = stillContext.createCGImage(source.transformed(by: fill), from: target,
                                                       format: .RGBA8, colorSpace: colorSpace,
                                                       deferred: false) else { return [:] }
        let small = CIImage(cgImage: sample)
        let mask = photographer == .romy
            ? PostProcessPipeline.personMask(for: small, bounds: small.extent, quality: .fast)
            : nil
        var images: [FilmPreset: UIImage] = [:]
        for preset in FilmPreset.allCases {
            guard !Task.isCancelled else { return [:] }
            images[preset] = rasterize(PostProcessPipeline.applyPreview(to: small, photographer: photographer,
                                                                        preset: preset, mask: mask))
        }
        return images
    }

    /// Render eagerly on the caller's background queue for thumbnails and full-size captures.
    static func render(_ image: CIImage, preset: FilmPreset) -> UIImage? {
        rasterize(apply(to: image, preset: preset))
    }

    static func rasterize(_ image: CIImage) -> UIImage? {
        let bounds = image.extent
        guard !bounds.isInfinite, !bounds.isEmpty else { return nil }
        guard let bitmap = stillContext.createCGImage(image, from: bounds, format: .RGBA8,
                                                      colorSpace: colorSpace, deferred: false) else {
            return nil
        }
        return UIImage(cgImage: bitmap)
    }

    static func apply(to image: CIImage, preset: FilmPreset) -> CIImage {
        let cube: Cube
        switch preset {
        case .natural: cube = natural
        case .kodakGold: cube = kodakGold
        case .fujiClassic: cube = fujiClassic
        case .ccdCool: cube = ccdCool
        }
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(cube.dimension)
        filter.cubeData = cube.data
        filter.colorSpace = colorSpace
        return filter.outputImage ?? image
    }

    private static func load(_ preset: FilmPreset) -> Cube {
        if let url = Bundle.main.url(forResource: preset.rawValue, withExtension: "cube"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           let cube = try? parse(text) {
            return cube
        }

        let size = 17
        var entries = [SIMD4<Float>]()
        entries.reserveCapacity(size * size * size)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let rgb = SIMD3(Float(r), Float(g), Float(b)) / Float(size - 1)
                    let graded = grade(rgb, preset: preset)
                    entries.append(SIMD4(simd_clamp(graded, .zero, .one), 1))
                }
            }
        }
        return Cube(dimension: size, data: entries.withUnsafeBytes { Data($0) })
    }

    private static func grade(_ rgb: SIMD3<Float>, preset: FilmPreset) -> SIMD3<Float> {
        // Shape display-referred sRGB values, with separate toe, midtone and shoulder tints.
        let y = dot(rgb, SIMD3(0.2126, 0.7152, 0.0722))
        let chroma = rgb - y
        let low = (1 - y) * (1 - y)
        let mid = 4 * y * (1 - y)
        let high = y * y
        switch preset {
        case .natural:
            return rgb
        case .kodakGold:
            let gold = SIMD3<Float>(0.096, 0.032, -0.081) * mid
            let fade = SIMD3<Float>(0.08, 0.045, 0.021) * low
            return rgb - 0.065 * chroma + gold + fade - SIMD3<Float>(0, 0.038, 0.102) * high
        case .fujiClassic:
            // Muted primaries, slightly green shadows and a warm paper white.
            let shadows = SIMD3<Float>(0.016, 0.065, 0.058) * low
            let highlights = SIMD3<Float>(0, 0.022, 0.064) * high
            let teal = SIMD3<Float>(-0.035, 0.09, -0.015) * max(0, rgb.z - rgb.x)
            return rgb - 0.21 * chroma + shadows - highlights + teal
        case .ccdCool:
            let contrast = 0.23 * mid * (y - 0.5)
            let cool = SIMD3<Float>(-0.043, 0.019, 0.063) * mid
            let shadows = SIMD3<Float>(0.006, 0.021, 0.051) * low
            return rgb + contrast + 0.085 * chroma + cool + shadows
        }
    }
}
