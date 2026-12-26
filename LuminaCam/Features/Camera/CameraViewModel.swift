import CoreImage
import Observation
import UIKit

@MainActor @Observable
final class CameraViewModel {
    enum Phase { case stopped, starting, ready, zooming, analyzing, reframing, capturing }

    struct Suggestion {
        let composition: Composition
        let target: FramingTarget
        let offline: Bool
        let applied: Bool
    }

    private struct PreviousFrame {
        let zoom: Double
        let preset: FilmPreset
        let photographer: Photographer
    }

    let settings: AppSettings
    private let service: any CameraServiceProtocol
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var pendingZoom: Double?
    @ObservationIgnored private var previous: PreviousFrame?
    private(set) var suggestion: Suggestion?
    private(set) var photographer: Photographer = .off
    var scanning: Bool { phase == .analyzing || phase == .reframing }
    private(set) var phase: Phase = .stopped
    private(set) var preview: CIImage?
    private(set) var lastPhoto: UIImage?
    private(set) var zoom: Double
    private(set) var stops: [Double] = []
    private(set) var hasFlash = false
    private(set) var countdown = 0
    private(set) var failure: String?
    var message: String?
    var flash = false
    var delay = 0
    var preset = FilmPreset.natural

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        #if targetEnvironment(simulator)
        service = MockCameraService()
        zoom = 0.5
        #else
        service = RealCameraService()
        zoom = 1
        #endif
    }

    func start() {
        guard phase == .stopped else { return }
        phase = .starting
        failure = nil
        service.onFrame = { [weak self] image in self?.preview = image }
        operation = Task {
            do {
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
        service.onFrame = nil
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

    func selectZoom(_ value: Double) {
        guard phase == .ready || phase == .zooming, value.isFinite else { return }
        suggestion = nil
        previous = nil
        let range = service.zoomRange
        let target = min(max(value, max(0.5, range.lowerBound)), min(5, range.upperBound))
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
                }
                suggestion = Suggestion(composition: result, target: target,
                                        offline: client.isOffline, applied: apply)
                phase = .ready
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
                resetComposition()
            }
        }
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
        preset = previous.preset
        photographer = previous.photographer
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
                let photo = await Task.detached(priority: .userInitiated) { [preset] in
                    LUTLoader.render(source, preset: preset)
                }.value
                try Task.checkCancellation()
                guard let photo else { throw CameraServiceError.capture }
                lastPhoto = photo
                suggestion = nil
                previous = nil
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            phase = .ready
        }
    }
}
