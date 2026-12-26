import Foundation
import simd

/// Camera-to-world attitudes. The rear camera looks along local -Z, with +Y up.
enum QuaternionUtils {
    static func target(reference: simd_quatd, yaw: Double, pitch: Double) -> simd_quatd {
        // Pan right about -Y, then tilt up about the panned camera's +X axis.
        let pan = simd_quatd(angle: -yaw * .pi / 180, axis: SIMD3(0, 1, 0))
        let tilt = simd_quatd(angle: pitch * .pi / 180, axis: SIMD3(1, 0, 0))
        return (reference * pan * tilt).normalized
    }

    /// Remaining local pan and tilt in degrees. Roll about the optical axis is irrelevant.
    static func error(current: simd_quatd, target: simd_quatd) -> (yaw: Double, pitch: Double) {
        let relative = current.inverse * target
        let forward = relative.normalized.act(SIMD3(0, 0, -1))
        let yaw = atan2(forward.x, -forward.z)
        let pitch = atan2(forward.y, hypot(forward.x, forward.z))
        return (yaw * 180 / .pi, pitch * 180 / .pi)
    }
}
