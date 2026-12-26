#if !targetEnvironment(simulator)
import CoreMotion
import Foundation
import simd

@MainActor
final class RealMotionService: MotionServiceProtocol {
    var onAttitude: ((simd_quatd, TimeInterval) -> Void)?
    private(set) var attitude = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let q = motion.attitude.quaternion
            let attitude = simd_quatd(ix: q.x, iy: q.y, iz: q.z, r: q.w).normalized
            self.attitude = attitude
            self.onAttitude?(attitude, motion.timestamp)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
#endif
