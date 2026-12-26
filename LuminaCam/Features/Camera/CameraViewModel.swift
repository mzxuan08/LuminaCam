import CoreImage
import Observation
import simd
import UIKit

@MainActor @Observable
final class CameraViewModel {
    enum Phase { case stopped, starting, ready, zooming, analyzing, reframing, capturing }

    struct Suggestion {
        let composition: Composition
        let target: FramingTarget
        let offline: Bool
        let applied: Bool
        let sourceZoom: Double
    }

    var finderCrop: CGRect? {
        guard let suggestion else { return nil }
        return FramingMath.finderCrop(suggestion.target.crop, sourceZoom: suggestion.sourceZoom, currentZoom: zoom)
    }

    private struct PreviousFrame {
        let zoom: Double
        let preset: FilmPreset
        let photographer: Photographer
    }

    let settings: AppSettings
    private let photos: LastPhotoStore
    private let service: any CameraServiceProtocol
    private let motion: any MotionServiceProtocol
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var pendingZoom: Double?
    @ObservationIgnored private var previous: PreviousFrame?
    @ObservationIgnored private var lookEdited = false
    @ObservationIgnored private var reference: simd_quatd?
    @ObservationIgnored private var aim: simd_quatd?
    @ObservationIgnored private var sourceFOV: (horizontal: Double, vertical: Double, zoom: Double)?
    @ObservationIgnored private var finderSize = CGSize(width: 300, height: 400)
    @ObservationIgnored private var offsetFilter = OffsetEMA()
    @ObservationIgnored private var hold = AlignmentHold()
    @ObservationIgnored private var didHapticAlign = false
    @ObservationIgnored private var didAutoShutter = false
    private(set) var suggestion: Suggestion?
    var photographer: Photographer
    var scanning: Bool { phase == .analyzing || phase == .reframing }
    private(set) var phase: Phase = .stopped
    private(set) var preview: CIImage?
    private(set) var lastPhoto: UIImage?
    private(set) var lastOriginal: UIImage?
    private(set) var lastPreset: FilmPreset
    private(set) var lastPhotographer: Photographer
    private(set) var zoom: Double
    private(set) var stops: [Double] = []
    private(set) var hasFlash = false
    private(set) var countdown = 0
    private(set) var failure: String?
    private(set) var aligned = false
    private(set) var alignmentOffset = CGPoint.zero
    private(set) var alignmentYaw = 0.0
    private(set) var alignmentPitch = 0.0
    private(set) var alignmentRoll = 0.0
    var message: String?
    var flash = false
    var delay = 0
    var preset: FilmPreset
    #if targetEnvironment(simulator)
    private(set) var mockYaw = 0.0
    private(set) var mockPitch = 0.0
    #endif

    init(settings: AppSettings = AppSettings(), photos: LastPhotoStore = .shared) {
        self.settings = settings
        self.photos = photos
        photographer = settings.photographer
        preset = settings.preset
        lastPreset = settings.preset
        lastPhotographer = settings.photographer
        #if targetEnvironment(simulator)
        let camera = MockCameraService()
        service = camera
        motion = MockMotionService()
        zoom = 0.5
        #else
        service = RealCameraService()
        motion = RealMotionService()
        zoom = 1
        #endif
        if let saved = photos.load() {
            lastOriginal = saved.original
            lastPhoto = saved.processed
            lastPreset = saved.preset
            lastPhotographer = saved.photographer
        }
    }

    func start() {
        guard phase == .stopped else { return }
        phase = .starting
        failure = nil
        service.onFrame = { [weak self] image in self?.preview = image }
        motion.onAttitude = { [weak self] attitude, timestamp in
            self?.handleAttitude(attitude, at: timestamp)
        }
        motion.start()
        operation = Task {
            do {
                try await service.setAspect(settings.aspect)
                #if targetEnvironment(simulator)
                try await (service as? MockCameraService)?.setScene(settings.mockScene)
                #endif
                try await service.start()
                try Task.checkCancellation()
                hasFlash = service.hasFlash
                stops = [0.5, 1, 2, 5].filter(service.zoomRange.contains)
                zoom = min(max(zoom, service.zoomRange.lowerBound), service.zoomRange.upperBound)
                try await service.setZoom(zoom)
                try Task.checkCancellation()
                phase = .ready
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                failure = error.localizedDescription
            }
        }
    }

    func stop() {
        operation?.cancel()
        operation = nil
        pendingZoom = nil
        if scanning, let previous { zoom = previous.zoom }
        previous = nil
        suggestion = nil
        lookEdited = false
        clearAlignment()
        service.onFrame = nil
        motion.onAttitude = nil
        motion.stop()
        service.stop()
        preview = nil
        countdown = 0
        phase = .stopped
    }

    func isLensStop(_ zoom: Double) -> Bool {
        service.lensStops.contains { abs($0 - zoom) < 0.01 }
    }

    func focus(at point: CGPoint) {
        if phase == .ready { service.focus(at: point) }
    }

    func applyAspect(_ aspect: FrameAspect) {
        guard settings.aspect != aspect || service.aspect != aspect else { return }
        settings.aspect = aspect
        if scanning || suggestion != nil { resetComposition() }
        Task {
            do {
                try await service.setAspect(aspect)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func selectPhotographer(_ value: Photographer) {
        photographer = value
        settings.photographer = value
        lookEdited = true
    }

    func selectPreset(_ value: FilmPreset) {
        preset = value
        settings.preset = value
        lookEdited = true
    }

    var lastLookTitle: String {
        let photographer = lastPhotographer == .off ? "原片" : lastPhotographer.rawValue.capitalized
        return "\(photographer) · \(lastPreset.title)"
    }

    #if targetEnvironment(simulator)
    func applyMockScene(_ scene: MockScene) {
        guard settings.mockScene != scene else { return }
        settings.mockScene = scene
        if scanning || suggestion != nil { resetComposition() }
        Task {
            do {
                try await (service as? MockCameraService)?.setScene(scene)
            } catch {
                message = error.localizedDescription
            }
        }
    }
    #endif

    func selectZoom(_ value: Double) {
        guard phase == .ready || phase == .zooming, value.isFinite else { return }
        let range = service.zoomRange
        let target = min(max(value, max(0.5, range.lowerBound)), min(5, range.upperBound))
        // Pinch starts at magnification 1. Keep the rings until the crop actually changes.
        if suggestion != nil, target != zoom {
            abandonSuggestion()
        }
        // A pinch can deliver updates faster than AVFoundation accepts them.
        // Keep only the newest request while the previous one is in flight.
        if phase == .zooming {
            pendingZoom = target
            return
        }
        guard zoom != target else { return }
        pendingZoom = target
        phase = .zooming
        operation = Task {
            do {
                while let next = pendingZoom {
                    try Task.checkCancellation()
                    pendingZoom = nil
                    guard next != zoom else { continue }
                    try await service.setZoom(next)
                    try Task.checkCancellation()
                    zoom = next
                }
            } catch {
                guard !Task.isCancelled else { return }
                pendingZoom = nil
                message = error.localizedDescription
            }
            phase = .ready
        }
    }

    func compose(reduceMotion: Bool = false) {
        guard phase == .ready, suggestion == nil else { return }
        let client = settings.client
        let apply = settings.applyRecommendations
        previous = PreviousFrame(zoom: zoom, preset: preset, photographer: photographer)
        lookEdited = false
        reference = motion.attitude
        phase = .analyzing
        operation = Task {
            do {
                let frame = try await service.wideFrame()
                try Task.checkCancellation()
                let result = try await client.analyze(frame.image)
                try Task.checkCancellation()
                let target = FramingMath.target(crop: result.crop, zoom: frame.zoom,
                                                zoomRange: service.zoomRange,
                                                horizontalFOV: frame.horizontalFOV,
                                                verticalFOV: frame.verticalFOV)
                phase = .reframing
                try await ramp(to: target.zoom, animated: !reduceMotion)
                try Task.checkCancellation()
                if apply {
                    preset = result.lut
                    photographer = result.photographer
                    settings.preset = preset
                    settings.photographer = photographer
                }
                sourceFOV = (frame.horizontalFOV, frame.verticalFOV, frame.zoom)
                beginAlignment(target)
                suggestion = Suggestion(composition: result, target: target,
                                        offline: client.isOffline, applied: apply,
                                        sourceZoom: frame.zoom)
                phase = .ready
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
                resetComposition()
            }
        }
    }

    func updateFinderSize(_ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        finderSize = size
    }

    #if targetEnvironment(simulator)
    func setMockAttitude(yaw: Double, pitch: Double) {
        (motion as? MockMotionService)?.set(yaw: yaw, pitch: pitch)
        mockYaw = yaw
        mockPitch = pitch
    }

    func simulateAlign() {
        guard let aim else { return }
        (motion as? MockMotionService)?.simulateAlign(to: aim)
    }
    #endif

    private func beginAlignment(_ target: FramingTarget) {
        let origin = reference ?? motion.attitude
        aim = QuaternionUtils.target(reference: origin, yaw: target.yaw, pitch: target.pitch)
        offsetFilter.reset()
        hold = AlignmentHold()
        didHapticAlign = false
        didAutoShutter = false
        aligned = false
        handleAttitude(motion.attitude, at: ProcessInfo.processInfo.systemUptime)
    }

    private func handleAttitude(_ attitude: simd_quatd, at timestamp: TimeInterval) {
        alignmentRoll = FramingMath.roll(attitude: attitude)
        #if targetEnvironment(simulator)
        if let mock = motion as? MockMotionService {
            mockYaw = mock.yaw
            mockPitch = mock.pitch
        }
        #endif
        guard let aim else { return }
        let error = QuaternionUtils.error(current: attitude, target: aim)
        alignmentYaw = error.yaw
        alignmentPitch = error.pitch
        let source = sourceFOV ?? (85.0, 104.0, zoom)
        let horizontal = FramingMath.fov(source: source.horizontal, sourceZoom: source.zoom, currentZoom: zoom)
        let vertical = FramingMath.fov(source: source.vertical, sourceZoom: source.zoom, currentZoom: zoom)
        let raw = FramingMath.screenOffset(yaw: error.yaw, pitch: error.pitch, size: finderSize,
                                           horizontalFOV: horizontal, verticalFOV: vertical)
        alignmentOffset = offsetFilter.update(raw)
        let locked = hold.update(yaw: error.yaw, pitch: error.pitch, at: timestamp)
        if locked, !aligned {
            aligned = true
            if !didHapticAlign {
                didHapticAlign = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            if settings.autoShutter, !didAutoShutter, phase == .ready, countdown == 0 {
                didAutoShutter = true
                shoot()
            }
        } else if !locked {
            aligned = false
        }
    }

    // Leaving the suggested crop is a new framing choice. Restore the look that
    // composition applied, unless the photographer or film was changed by hand.
    private func abandonSuggestion() {
        if suggestion?.applied == true, !lookEdited, let previous {
            preset = previous.preset
            photographer = previous.photographer
            settings.preset = preset
            settings.photographer = photographer
        }
        suggestion = nil
        previous = nil
        lookEdited = false
        clearAlignment()
    }

    private func clearAlignment() {
        reference = nil
        aim = nil
        sourceFOV = nil
        offsetFilter.reset()
        hold = AlignmentHold()
        aligned = false
        alignmentOffset = .zero
        alignmentYaw = 0
        alignmentPitch = 0
        didHapticAlign = false
        didAutoShutter = false
    }

    // Interpolate in stops, so zooming in and out feels equally fast. Never
    // queue a new device change until the preceding one has completed.
    private func ramp(to target: Double, animated: Bool) async throws {
        let initial = zoom
        guard initial != target else { return }
        let start = ProcessInfo.processInfo.systemUptime
        while true {
            try Task.checkCancellation()
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let t = animated ? min(1, elapsed / 0.45) : 1
            let eased = t * t * (3 - 2 * t)
            let next = t == 1 ? target : initial * pow(target / initial, eased)
            try await service.setZoom(next)
            try Task.checkCancellation()
            zoom = next
            if t == 1 { break }
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    func resetComposition() {
        guard let previous, scanning || phase == .ready else { return }
        operation?.cancel()
        self.previous = nil
        suggestion = nil
        lookEdited = false
        clearAlignment()
        preset = previous.preset
        photographer = previous.photographer
        settings.preset = preset
        settings.photographer = photographer
        // Always restore the device, even if cancellation landed between a
        // hardware change and the corresponding UI update.
        phase = .zooming
        operation = Task {
            do {
                try await service.setZoom(previous.zoom)
                try Task.checkCancellation()
                zoom = previous.zoom
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            phase = .ready
            if let pendingZoom {
                self.pendingZoom = nil
                selectZoom(pendingZoom)
            }
        }
    }

    func cancelCountdown() {
        guard countdown > 0 else { return }
        operation?.cancel()
        countdown = 0
        phase = .ready
    }

    func shoot() {
        if countdown > 0 { return cancelCountdown() }
        guard phase == .ready else { return }
        phase = .capturing
        countdown = delay
        operation = Task {
            do {
                while countdown > 0 {
                    try await Task.sleep(for: .seconds(1))
                    try Task.checkCancellation()
                    countdown -= 1
                }
                try Task.checkCancellation()
                let source = try await service.capture(flash: flash)
                try Task.checkCancellation()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                let pair = await Task.detached(priority: .userInitiated) { [preset, photographer] in
                    PostProcessPipeline.process(source, photographer: photographer, preset: preset)
                }.value
                try Task.checkCancellation()
                guard let pair else { throw CameraServiceError.capture }
                lastOriginal = pair.original
                lastPhoto = pair.processed
                lastPreset = preset
                lastPhotographer = photographer
                photos.save(LastCapture(original: pair.original, processed: pair.processed,
                                        preset: preset, photographer: photographer))
                suggestion = nil
                previous = nil
                lookEdited = false
                clearAlignment()
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            phase = .ready
        }
    }
}
