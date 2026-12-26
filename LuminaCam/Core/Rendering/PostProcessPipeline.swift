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
        finish(image, photographer: photographer, preset: preset, mask: nil, quality: .accurate, grain: true)
    }

    /// Live finder and film thumbnails. Grain stays off so the preview does not sparkle,
    /// and a supplied mask lets the renderer reuse a recent person segmentation.
    static func applyPreview(to image: CIImage, photographer: Photographer, preset: FilmPreset,
                             mask: CIImage? = nil) -> CIImage {
        finish(image, photographer: photographer, preset: preset, mask: mask, quality: .fast, grain: false)
    }

    /// Downscale before Vision so a live mask does not pin a camera pixel buffer.
    static func previewSample(_ image: CIImage, maxEdge: CGFloat = 384) -> CIImage? {
        let bounds = image.extent
        guard !bounds.isInfinite, !bounds.isEmpty, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        let scale = min(1, maxEdge / max(bounds.width, bounds.height))
        let target = CGRect(x: 0, y: 0, width: max(1, (bounds.width * scale).rounded()),
                            height: max(1, (bounds.height * scale).rounded()))
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: -bounds.minX * scale, ty: -bounds.minY * scale)
        guard let bitmap = context.createCGImage(image.transformed(by: transform), from: target,
                                                 format: .RGBA8, colorSpace: LUTLoader.colorSpace,
                                                 deferred: false) else { return nil }
        return CIImage(cgImage: bitmap)
    }

    static func personMask(for image: CIImage, bounds: CGRect,
                           quality: VNGeneratePersonSegmentationRequest.QualityLevel) -> CIImage {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = quality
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

    private static func finish(_ image: CIImage, photographer: Photographer, preset: FilmPreset,
                               mask: CIImage?, quality: VNGeneratePersonSegmentationRequest.QualityLevel,
                               grain: Bool) -> CIImage {
        let bounds = image.extent
        var frame = image
        switch photographer {
        case .off:
            break
        case .romy:
            frame = romy(frame, bounds: bounds, mask: mask, quality: quality, grain: grain)
        case .nick:
            frame = nick(frame, bounds: bounds)
        }
        return LUTLoader.apply(to: frame, preset: preset).cropped(to: bounds)
    }

    private static func romy(_ image: CIImage, bounds: CGRect, mask: CIImage?,
                             quality: VNGeneratePersonSegmentationRequest.QualityLevel, grain: Bool) -> CIImage {
        let resolved = fittedMask(mask, bounds: bounds)
            ?? personMask(for: image, bounds: bounds, quality: quality)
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
            kCIInputMaskImageKey: resolved
        ])
        let bloomed = blended.applyingFilter("CIBloom", parameters: [
            kCIInputRadiusKey: 8,
            kCIInputIntensityKey: 0.18
        ]).cropped(to: bounds)
        return grain ? self.grain(bloomed, bounds: bounds) : bloomed
    }

    private static func fittedMask(_ mask: CIImage?, bounds: CGRect) -> CIImage? {
        guard let mask, !mask.extent.isInfinite, !mask.extent.isEmpty else { return nil }
        let scaleX = bounds.width / max(mask.extent.width, 1)
        let scaleY = bounds.height / max(mask.extent.height, 1)
        return mask.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: bounds.minX - mask.extent.minX * scaleX,
                                               y: bounds.minY - mask.extent.minY * scaleY))
            .cropped(to: bounds)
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
