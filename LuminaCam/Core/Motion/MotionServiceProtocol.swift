import Foundation
import simd

/// Device attitude in the same camera-to-world frame as `QuaternionUtils`.
@MainActor
protocol MotionServiceProtocol: AnyObject {
    var onAttitude: ((simd_quatd, TimeInterval) -> Void)? { get set }
    var attitude: simd_quatd { get }
    var isAvailable: Bool { get }

    func start()
    func stop()
}
