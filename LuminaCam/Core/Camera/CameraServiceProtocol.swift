import CoreImage
import Foundation

/// All camera images are unfiltered, upright portrait 3:4, with origin (0, 0).
@MainActor
protocol CameraServiceProtocol: AnyObject {
    var onFrame: ((CIImage) -> Void)? { get set }
    var zoomRange: ClosedRange<Double> { get }
    var lensStops: [Double] { get }
    var hasFlash: Bool { get }

    func start() async throws
    func stop()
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
    func cameraPortraitCrop() -> CIImage {
        let unit = floor(min(extent.width / 3, extent.height / 4))
        let crop = CGRect(x: floor(extent.midX - 1.5 * unit),
                          y: floor(extent.midY - 2 * unit),
                          width: 3 * unit, height: 4 * unit)
        return cropped(to: crop).transformed(by: .init(translationX: -crop.minX, y: -crop.minY))
    }
}
