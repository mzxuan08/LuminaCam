#if targetEnvironment(simulator)
import CoreImage
import Foundation

@MainActor
final class MockCameraService: CameraServiceProtocol {
    var onFrame: ((CIImage) -> Void)?
    private let mapper = ZoomMapper(deviceRange: 1...10, switchOverFactors: [2, 10])
    var zoomRange: ClosedRange<Double> { mapper.zoomRange }
    var lensStops: [Double] { mapper.lensStops }
    let hasFlash = true

    private(set) var aspect = FrameAspect.threeFour
    private(set) var scene = MockScene.landscape
    private var timer: DispatchSourceTimer?
    private var source: CIImage?
    private var sample: CIImage?
    private var cachedFrame: CIImage?
    private var zoom = 1.0

    func start() async throws {
        try Task.checkCancellation()
        guard timer == nil else { return }
        try loadScene(scene)
        refreshFrame()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let interval = DispatchTimeInterval.nanoseconds(1_000_000_000 / 30)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in self?.publishPreview() }
        self.timer = timer
        timer.activate()
        publishPreview()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        cachedFrame = nil
        sample = nil
        source = nil
    }

    func setAspect(_ aspect: FrameAspect) async throws {
        self.aspect = aspect
        guard let source else { return }
        sample = source.cameraPortraitCrop(aspect)
        refreshFrame()
        publishPreview()
    }

    func setScene(_ scene: MockScene) async throws {
        self.scene = scene
        guard timer != nil else { return }
        try loadScene(scene)
        refreshFrame()
        publishPreview()
    }

    private func loadScene(_ scene: MockScene) throws {
        guard let url = Bundle.main.url(forResource: scene.resource, withExtension: "jpg"),
              let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
              image.extent.width >= 3, image.extent.height >= 4 else {
            throw CameraServiceError.sample
        }
        source = image
        sample = image.cameraPortraitCrop(aspect)
    }

    func focus(at point: CGPoint) {}

    func setZoom(_ zoom: Double) async throws {
        try Task.checkCancellation()
        guard sample != nil else { throw CameraServiceError.notRunning }
        guard zoom.isFinite else { throw CameraServiceError.zoom }
        self.zoom = mapper.clamped(zoom)
        refreshFrame()
        publishPreview()
    }

    func wideFrame() async throws -> WideFrame {
        try Task.checkCancellation()
        guard let sample else { throw CameraServiceError.notRunning }
        let baseWidth = max(source?.cameraPortraitCrop(.threeFour).extent.width ?? sample.extent.width, 1)
        let horizontal = 360 / Double.pi * atan(tan(85 * .pi / 360) * Double(sample.extent.width / baseWidth))
        let vertical = 360 / Double.pi * atan(tan(horizontal * .pi / 360) * Double(sample.extent.height / sample.extent.width))
        return WideFrame(image: sample, horizontalFOV: horizontal, verticalFOV: vertical, zoom: 0.5,
                         timestamp: ProcessInfo.processInfo.systemUptime)
    }

    func capture(flash: Bool) async throws -> CIImage {
        try Task.checkCancellation()
        guard let image = cachedFrame else { throw CameraServiceError.notRunning }
        return flash ? image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.65]) : image
    }

    private func publishPreview() {
        if let cachedFrame { onFrame?(cachedFrame) }
    }

    // Keep emitting at the camera cadence without rebuilding an identical
    // Core Image graph or forcing a new GPU submission on every tick.
    private func refreshFrame() {
        guard let sample else { return }
        // Sample.jpg is the full 0.5× frame. At 1× each dimension halves
        // around the same center, then scales back to the output resolution.
        let scale = mapper.deviceFactor(for: zoom)
        guard scale != 1 else {
            cachedFrame = sample
            return
        }
        let bounds = sample.extent
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: (1 - scale) * bounds.midX,
                                          ty: (1 - scale) * bounds.midY)
        cachedFrame = sample.transformed(by: transform).cropped(to: bounds)
    }
}
#endif
