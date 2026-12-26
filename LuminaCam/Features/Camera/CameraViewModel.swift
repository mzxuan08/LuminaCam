import CoreImage
import Observation
import UIKit

@MainActor @Observable
final class CameraViewModel {
    enum Phase { case stopped, starting, ready, zooming, capturing }

    private let service: any CameraServiceProtocol
    @ObservationIgnored private var operation: Task<Void, Never>?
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

    init() {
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
        guard phase == .ready, zoom != value else { return }
        phase = .zooming
        operation = Task {
            do {
                try await service.setZoom(value)
                try Task.checkCancellation()
                zoom = value
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            phase = .ready
        }
    }

    func shoot() {
        if countdown > 0 {
            operation?.cancel()
            countdown = 0
            phase = .ready
            return
        }
        guard phase == .ready else { return }
        phase = .capturing
        countdown = delay
        operation = Task {
            do {
                while countdown > 0 {
                    try await Task.sleep(for: .seconds(1))
                    countdown -= 1
                }
                let source = try await service.capture(flash: flash)
                try Task.checkCancellation()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                let photo = await Task.detached(priority: .userInitiated) { [preset] in
                    LUTLoader.render(source, preset: preset)
                }.value
                try Task.checkCancellation()
                guard let photo else { throw CameraServiceError.capture }
                lastPhoto = photo
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            phase = .ready
        }
    }
}
