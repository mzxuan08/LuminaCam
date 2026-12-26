#if targetEnvironment(simulator)
import Foundation
import simd

@MainActor
final class MockMotionService: MotionServiceProtocol {
    var onAttitude: ((simd_quatd, TimeInterval) -> Void)?
    private(set) var attitude = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    let isAvailable = true
    private(set) var yaw = 0.0
    private(set) var pitch = 0.0

    private var timer: DispatchSourceTimer?
    private var alignTask: Task<Void, Never>?

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / 60))
        timer.setEventHandler { [weak self] in self?.publish() }
        self.timer = timer
        timer.activate()
        publish()
    }

    func stop() {
        alignTask?.cancel()
        alignTask = nil
        timer?.cancel()
        timer = nil
    }

    func set(yaw: Double, pitch: Double) {
        alignTask?.cancel()
        alignTask = nil
        apply(yaw: yaw, pitch: pitch)
    }

    /// Ease the mock pose onto `target` over 1.2 seconds so the rings can lock.
    func simulateAlign(to target: simd_quatd) {
        alignTask?.cancel()
        let start = attitude
        let began = ProcessInfo.processInfo.systemUptime
        alignTask = Task { [weak self] in
            while !Task.isCancelled {
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / 1.2)
                let eased = t * t * (3 - 2 * t)
                self?.attitude = simd_slerp(start, target, eased).normalized
                self?.syncAngles()
                self?.publish()
                if t == 1 { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func apply(yaw: Double, pitch: Double) {
        self.yaw = yaw
        self.pitch = pitch
        attitude = QuaternionUtils.target(reference: simd_quatd(ix: 0, iy: 0, iz: 0, r: 1),
                                          yaw: yaw, pitch: pitch)
        publish()
    }

    private func syncAngles() {
        let error = QuaternionUtils.error(current: simd_quatd(ix: 0, iy: 0, iz: 0, r: 1),
                                          target: attitude)
        yaw = error.yaw
        pitch = error.pitch
    }

    private func publish() {
        onAttitude?(attitude, ProcessInfo.processInfo.systemUptime)
    }
}
#endif
