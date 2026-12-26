#if !targetEnvironment(simulator)
import AVFoundation
import CoreImage
import simd

@MainActor
final class RealCameraService: CameraServiceProtocol {
    var onFrame: ((CIImage) -> Void)?
    private(set) var zoomRange = 1.0...1.0
    private(set) var lensStops: [Double] = [1]
    private(set) var hasFlash = false
    private(set) var aspect = FrameAspect.threeFour

    private let camera = CaptureSession()
    private var generation = 0

    func start() async throws {
        let token = generation
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw CameraServiceError.permissionDenied
        }

        let deliver: @MainActor @Sendable (CIImage) -> Void = { [weak self] image in
            guard let self, self.generation == token else { return }
            self.onFrame?(image)
        }
        let (mapper, flash) = try await camera.perform { session in
            try session.start(deliver: deliver)
        }
        guard generation == token else { throw CancellationError() }
        zoomRange = mapper.zoomRange
        lensStops = mapper.lensStops
        hasFlash = flash
    }

    func stop() {
        generation += 1
        camera.queue.async { [camera] in camera.stop() }
    }

    func setAspect(_ aspect: FrameAspect) async throws {
        self.aspect = aspect
        try await camera.perform { $0.aspect = aspect }
    }

    func setZoom(_ zoom: Double) async throws {
        try await camera.perform { try $0.setZoom(zoom) }
    }

    func focus(at point: CGPoint) {
        camera.queue.async { [camera] in camera.focus(at: point) }
    }

    func wideFrame() async throws -> WideFrame {
        try await camera.request(timeout: 2) { session, id, continuation in
            try session.beginWideFrame(id: id, continuation: continuation)
        }
    }

    func capture(flash: Bool) async throws -> CIImage {
        try await camera.request(timeout: 10) { session, id, continuation in
            try session.beginPhoto(flash: flash, id: id, continuation: continuation)
        }
    }
}

/// All mutable capture state, including delegate results, is confined to `queue`.
/// Enqueue from MainActor so stop/start and consecutive zoom requests stay ordered.
private final class CaptureSession: NSObject, @unchecked Sendable {
    let queue = DispatchQueue(label: "app.luminacam.capture", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var device: AVCaptureDevice?
    private var photoOutput: AVCapturePhotoOutput?
    private var mapper = ZoomMapper(deviceRange: 1...1, switchOverFactors: [])
    var aspect = FrameAspect.threeFour
    private var preview: (@MainActor @Sendable (CIImage) -> Void)?
    private var previewInFlight = false
    private var previewAfter: TimeInterval = 0
    private var requestedZoom = 1.0
    private var wide: (id: UUID, after: TimeInterval, continuation: CheckedContinuation<WideFrame, Error>)?
    private var photo: (id: UUID, settingsID: Int64, continuation: CheckedContinuation<CIImage, Error>)?

    @MainActor
    func perform<T: Sendable>(_ work: @escaping @Sendable (CaptureSession) throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work(self) }) }
        }
    }

    @MainActor
    func request<T: Sendable>(
        timeout: TimeInterval,
        begin: @escaping @Sendable (CaptureSession, UUID, CheckedContinuation<T, Error>) throws -> Void
    ) async throws -> T {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                queue.async { [self] in
                    do {
                        guard self.session?.isRunning == true else { throw CameraServiceError.notRunning }
                        guard self.wide == nil, self.photo == nil else { throw CameraServiceError.busy }
                        try begin(self, id, continuation)
                        self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                            self?.cancel(id, error: CameraServiceError.timeout)
                        }
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            self.queue.async { self.cancel(id, error: CancellationError()) }
        }
    }

    private func cancel(_ id: UUID, error: Error) {
        if wide?.id == id { finishWideFrame(.failure(error)) }
        if let photo, photo.id == id {
            self.photo = nil
            photo.continuation.resume(throwing: error)
        }
    }

    func start(deliver: @escaping @MainActor @Sendable (CIImage) -> Void) throws -> (ZoomMapper, Bool) {
        if session == nil { try configure() }
        guard let session, let device, let photoOutput else { throw CameraServiceError.unavailable }
        if !session.isRunning {
            try applyZoom(requestedZoom)
            session.startRunning()
            guard session.isRunning else { throw CameraServiceError.unavailable }
        }
        preview = deliver
        return (mapper, device.hasFlash && photoOutput.supportedFlashModes.contains(.on))
    }

    private func configure() throws {
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera
        ]
        guard let device = types.lazy.compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first,
              let input = try? AVCaptureDeviceInput(device: device) else { throw CameraServiceError.unavailable }
        let session = AVCaptureSession()
        let video = AVCaptureVideoDataOutput()
        let photos = AVCapturePhotoOutput()
        guard session.canAddInput(input) else { throw CameraServiceError.unavailable }
        session.addInput(input)
        guard session.canSetSessionPreset(.photo) else { throw CameraServiceError.unavailable }
        session.sessionPreset = .photo
        guard session.canAddOutput(photos) else { throw CameraServiceError.unavailable }
        session.addOutput(photos)
        guard session.canAddOutput(video) else { throw CameraServiceError.unavailable }
        session.addOutput(video)

        // Keep native landscape video buffers (including their intrinsics).
        // For stills, the 90° connection sets EXIF orientation instead.
        guard let stream = video.connection(with: .video), stream.isVideoRotationAngleSupported(0),
              let still = photos.connection(with: .video), still.isVideoRotationAngleSupported(90) else {
            throw CameraServiceError.unavailable
        }
        stream.videoRotationAngle = 0
        still.videoRotationAngle = 90
        if stream.isCameraIntrinsicMatrixDeliverySupported {
            stream.isCameraIntrinsicMatrixDeliveryEnabled = true
        }
        video.alwaysDiscardsLateVideoFrames = true
        video.setSampleBufferDelegate(self, queue: queue)

        mapper = ZoomMapper(
            deviceRange: device.minAvailableVideoZoomFactor...device.maxAvailableVideoZoomFactor,
            switchOverFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
        )
        self.session = session
        self.device = device
        self.photoOutput = photos
    }

    func stop() {
        preview = nil
        if let wide { cancel(wide.id, error: CameraServiceError.notRunning) }
        if let photo { cancel(photo.id, error: CameraServiceError.notRunning) }
        session?.stopRunning()
    }

    func setZoom(_ zoom: Double) throws {
        guard session?.isRunning == true else { throw CameraServiceError.notRunning }
        guard zoom.isFinite else { throw CameraServiceError.zoom }
        // Changes during analysis are restored in preference to the previous zoom.
        if wide == nil { try applyZoom(zoom) }
        requestedZoom = mapper.clamped(zoom)
    }

    private func applyZoom(_ zoom: Double) throws {
        guard let device else { throw CameraServiceError.notRunning }
        do { try device.lockForConfiguration() } catch { throw CameraServiceError.zoom }
        defer { device.unlockForConfiguration() }
        let factor = mapper.deviceFactor(for: zoom)
        device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor),
                                     device.maxAvailableVideoZoomFactor)
    }

    func focus(at point: CGPoint) {
        guard let device, session?.isRunning == true, wide == nil,
              point.x.isFinite, point.y.isFinite, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let size = device.activeFormat.formatDescription.dimensions
        let sensor = FrameAspect.sensorFocusPoint(
            preview: point,
            landscapeSize: CGSize(width: CGFloat(size.width), height: CGFloat(size.height)),
            aspect: aspect
        )
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
            device.focusPointOfInterest = sensor
            device.focusMode = .autoFocus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposurePointOfInterest = sensor
            device.exposureMode = .continuousAutoExposure
        }
    }
}

extension CaptureSession: AVCaptureVideoDataOutputSampleBufferDelegate {
    func beginWideFrame(id: UUID, continuation: CheckedContinuation<WideFrame, Error>) throws {
        let target = mapper.clamped(0.5)
        try applyZoom(target)
        // Reject pre-switch buffers and give the virtual device time to settle.
        wide = (id, ProcessInfo.processInfo.systemUptime + (target == requestedZoom ? 0 : 0.18), continuation)
    }

    private func finishWideFrame(_ result: Result<WideFrame, Error>) {
        guard let wide else { return }
        self.wide = nil
        do {
            try applyZoom(requestedZoom)
            previewAfter = ProcessInfo.processInfo.systemUptime + 0.1
            wide.continuation.resume(with: result)
        } catch {
            wide.continuation.resume(throwing: error)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let preview, let device, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        var timestamp = ProcessInfo.processInfo.systemUptime
        if let clock = session?.synchronizationClock {
            let pts = CMSyncConvertTime(sampleBuffer.presentationTimeStamp, from: clock,
                                        to: CMClockGetHostTimeClock()).seconds
            if pts.isFinite { timestamp = pts }
        }
        guard timestamp >= (wide?.after ?? previewAfter) else { return }
        let source = CIImage(cvPixelBuffer: pixelBuffer)
        let image = source.oriented(.right).cameraPortraitCrop(aspect)
        if wide != nil {
            let zoom = mapper.displayZoom(for: device.videoZoomFactor)
            let fov = portraitFOV(sampleBuffer, source: source, cropped: image, device: device)
            finishWideFrame(.success(WideFrame(image: image, horizontalFOV: fov.horizontal,
                                               verticalFOV: fov.vertical, zoom: zoom, timestamp: timestamp)))
        } else if !previewInFlight {
            // Don't exhaust AVFoundation's buffer pool if rendering falls behind.
            previewInFlight = true
            DispatchQueue.main.async {
                preview(image)
                self.queue.async { self.previewInFlight = false }
            }
        }
    }

    private func portraitFOV(_ buffer: CMSampleBuffer, source: CIImage, cropped: CIImage,
                             device: AVCaptureDevice) -> (horizontal: Double, vertical: Double) {
        if let data = CMGetAttachment(buffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                                      attachmentModeOut: nil) as? Data,
           data.count >= MemoryLayout<simd_float3x3>.size {
            let matrix = data.withUnsafeBytes { $0.loadUnaligned(as: simd_float3x3.self) }
            // The sample buffer is landscape; portrait x uses sensor y and vice versa.
            let fx = Double(matrix.columns.0.x)
            let fy = Double(matrix.columns.1.y)
            if fx.isFinite, fx > 0, fy.isFinite, fy > 0 {
                return (360 / .pi * atan(cropped.extent.width / (2 * fy)),
                        360 / .pi * atan(cropped.extent.height / (2 * fx)))
            }
        }
        let format = device.activeFormat
        let degrees = device.isGeometricDistortionCorrectionEnabled
            ? format.geometricDistortionCorrectedVideoFieldOfView : format.videoFieldOfView
        guard degrees > 0, degrees < 180 else {
            return mapper.zoomRange.lowerBound < 1 ? (85, 104) : (54, 69)
        }
        let horizontal = ZoomMapper.portraitFOV(landscapeFOV: Double(degrees),
                                               deviceFactor: device.videoZoomFactor,
                                               shortToLongRatio: source.extent.height / source.extent.width,
                                               aspect: Double(aspect.widthOverHeight))
        let portraitRatio = cropped.extent.height / cropped.extent.width
        return (horizontal, 360 / .pi * atan(tan(horizontal * .pi / 360) * portraitRatio))
    }
}

extension CaptureSession: AVCapturePhotoCaptureDelegate {
    func beginPhoto(flash: Bool, id: UUID, continuation: CheckedContinuation<CIImage, Error>) throws {
        guard let photoOutput, photoOutput.connection(with: .video)?.isActive == true else {
            throw CameraServiceError.notRunning
        }
        let settings = AVCapturePhotoSettings()
        settings.flashMode = flash && photoOutput.supportedFlashModes.contains(.on) ? .on : .off
        photo = (id, settings.uniqueID, continuation)
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            guard let pending = self.photo, pending.settingsID == id else { return }
            self.photo = nil
            guard let data, let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
                pending.continuation.resume(throwing: CameraServiceError.capture)
                return
            }
            pending.continuation.resume(returning: image.cameraPortraitCrop(self.aspect))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async {
            guard let pending = self.photo, pending.settingsID == id else { return }
            self.cancel(pending.id, error: CameraServiceError.capture)
        }
    }
}
#endif
