import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

enum PostProcessPipeline {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Keep the ungraded capture so Review can wipe between before and after.
    static func process(_ source: CIImage, photographer: Photographer, preset: FilmPreset) -> (original: UIImage, processed: UIImage)? {
        let bounds = source.extent
        guard !bounds.isInfinite, !bounds.isEmpty,
              let original = render(source, from: bounds) else { return nil }
        let graded = apply(to: source, photographer: photographer, preset: preset)
        guard let processed = render(graded, from: bounds) else { return nil }
        return (original, processed)
    }

    static func apply(to image: CIImage, photographer: Photographer, preset: FilmPreset) -> CIImage {
        let bounds = image.extent
        var frame = image
        switch photographer {
        case .off:
            break
        case .romy:
            frame = romy(frame, bounds: bounds)
        case .nick:
            frame = nick(frame, bounds: bounds)
        }
        return LUTLoader.apply(to: frame, preset: preset).cropped(to: bounds)
    }

    private static func romy(_ image: CIImage, bounds: CGRect) -> CIImage {
        let mask = personMask(for: image, bounds: bounds)
        let subject = image
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.25])
            .applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 5600, y: 8)
            ])
        let background = image
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.2])
            .applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 7800, y: -6)
            ])
        let blended = subject.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: mask
        ])
        let bloomed = blended.applyingFilter("CIBloom", parameters: [
            kCIInputRadiusKey: 8,
            kCIInputIntensityKey: 0.18
        ]).cropped(to: bounds)
        return grain(bloomed, bounds: bounds)
    }

    private static func nick(_ image: CIImage, bounds: CGRect) -> CIImage {
        let sharpened = image.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 1.6,
            kCIInputIntensityKey: 0.45
        ])
        let recovered = sharpened.applyingFilter("CIHighlightShadowAdjust", parameters: [
            "inputHighlightAmount": 0.72,
            "inputShadowAmount": 0.18
        ])
        return recovered.applyingFilter("CIVignette", parameters: [
            kCIInputIntensityKey: 0.55,
            kCIInputRadiusKey: 1.6
        ]).cropped(to: bounds)
    }

    private static func personMask(for image: CIImage, bounds: CGRect) -> CIImage {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do {
            try handler.perform([request])
            if let buffer = request.results?.first?.pixelBuffer {
                let mask = CIImage(cvPixelBuffer: buffer)
                let scaleX = bounds.width / max(mask.extent.width, 1)
                let scaleY = bounds.height / max(mask.extent.height, 1)
                return mask.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    .transformed(by: CGAffineTransform(translationX: bounds.minX, y: bounds.minY))
                    .cropped(to: bounds)
            }
        } catch {
            // A missing mask still lets the CCD look run on the whole frame.
        }
        return CIImage(color: .white).cropped(to: bounds)
    }

    private static func grain(_ image: CIImage, bounds: CGRect) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage?.cropped(to: bounds) else { return image }
        let mono = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0.12, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.10),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
        ])
        return mono.applyingFilter("CIOverlayBlendMode", parameters: [
            kCIInputBackgroundImageKey: image
        ]).cropped(to: bounds)
    }

    private static func render(_ image: CIImage, from bounds: CGRect) -> UIImage? {
        guard let bitmap = context.createCGImage(image, from: bounds, format: .RGBA8,
                                                 colorSpace: LUTLoader.colorSpace, deferred: false) else {
            return nil
        }
        return UIImage(cgImage: bitmap)
    }
}
