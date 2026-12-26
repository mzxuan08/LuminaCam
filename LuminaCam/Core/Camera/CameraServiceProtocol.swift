import CoreImage
import Foundation

/// Portrait viewfinder ratios. Width divided by height.
enum FrameAspect: String, CaseIterable, Sendable {
    case threeFour = "3:4"
    case square = "1:1"
    case fourFive = "4:5"

    var widthOverHeight: CGFloat {
        switch self {
        case .threeFour: 3.0 / 4.0
        case .square: 1
        case .fourFive: 4.0 / 5.0
        }
    }

    /// Centered crop of an upright portrait frame. Origin stays at the source origin.
    /// Integer sides keep the selected ratio exact, matching the original 3:4 crop.
    func cropRect(in extent: CGRect) -> CGRect {
        let unit: CGFloat
        let width: CGFloat
        let height: CGFloat
        switch self {
        case .threeFour:
            unit = floor(min(extent.width / 3, extent.height / 4))
            width = 3 * unit
            height = 4 * unit
        case .square:
            unit = floor(min(extent.width, extent.height))
            width = unit
            height = unit
        case .fourFive:
            unit = floor(min(extent.width / 4, extent.height / 5))
            width = 4 * unit
            height = 5 * unit
        }
        guard width > 0, height > 0 else { return extent }
        return CGRect(x: floor(extent.midX - width / 2),
                      y: floor(extent.midY - height / 2),
                      width: width, height: height)
    }

    /// Map a top-left preview point back to the landscape sensor focus point.
    static func sensorFocusPoint(preview: CGPoint, landscapeSize: CGSize, aspect: FrameAspect) -> CGPoint {
        let portrait = CGSize(width: landscapeSize.height, height: landscapeSize.width)
        let crop = aspect.cropRect(in: CGRect(origin: .zero, size: portrait))
        let px = min(max(preview.x, 0), 1)
        let py = min(max(preview.y, 0), 1)
        let fullX = (crop.minX + px * crop.width) / max(portrait.width, 1)
        let fullY = (crop.minY + py * crop.height) / max(portrait.height, 1)
        return CGPoint(x: fullY, y: 1 - fullX)
    }
}

/// All camera images are unfiltered, upright portrait frames, with origin (0, 0).
@MainActor
protocol CameraServiceProtocol: AnyObject {
    var onFrame: ((CIImage) -> Void)? { get set }
    var zoomRange: ClosedRange<Double> { get }
    var lensStops: [Double] { get }
    var hasFlash: Bool { get }
    var aspect: FrameAspect { get }

    func start() async throws
    func stop()
    func setAspect(_ aspect: FrameAspect) async throws
    func setZoom(_ zoom: Double) async throws
    /// Unit coordinates in the portrait preview, measured from the top left.
    func focus(at point: CGPoint)
    func wideFrame() async throws -> WideFrame
    func capture(flash: Bool) async throws -> CIImage
}

struct WideFrame: Sendable {
    let image: CIImage
    let horizontalFOV: Double  // Degrees across the cropped portrait image.
    let verticalFOV: Double
    let zoom: Double           // Display zoom, not AVCaptureDevice.videoZoomFactor.
    let timestamp: TimeInterval  // Host uptime, like CMDeviceMotion.timestamp.
}

enum CameraServiceError: LocalizedError {
    case permissionDenied, unavailable, notRunning, busy, zoom, capture, timeout, sample

    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "请在「设置」中允许 LuminaCam 访问相机。"
        case .unavailable: return "无法启动后置相机，请稍后重试。"
        case .notRunning: return "相机已暂停，请重新打开相机。"
        case .busy: return "相机正在拍摄，请稍后重试。"
        case .zoom: return "无法调整变焦，请重试。"
        case .capture: return "拍摄失败，请重试。"
        case .timeout: return "相机响应超时，请重试。"
        case .sample: return "无法加载示例照片 Sample.jpg。"
        }
    }
}

extension CIImage {
    /// Keep integer dimensions so rendering the extent never adds a transparent edge.
    func cameraPortraitCrop(_ aspect: FrameAspect = .threeFour) -> CIImage {
        let crop = aspect.cropRect(in: extent)
        return cropped(to: crop).transformed(by: .init(translationX: -crop.minX, y: -crop.minY))
    }
}
