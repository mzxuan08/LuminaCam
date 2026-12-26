import Foundation
import simd

struct FramingTarget: Equatable, Sendable {
    let crop: CGRect  // Normalized, top-left origin.
    let zoom: Double  // Display zoom.
    let yaw: Double   // Degrees right.
    let pitch: Double // Degrees up.
}

enum FramingMath {
    private static let frame = CGRect(x: 0, y: 0, width: 1, height: 1)

    static func target(crop: CGRect, zoom: Double, zoomRange: ClosedRange<Double>,
                       horizontalFOV: Double? = nil, verticalFOV: Double? = nil) -> FramingTarget {
        let box = portraitCrop(crop)
        let current = zoom.isFinite && zoom > 0 ? zoom : 1
        let requested = current / Double(max(box.width, box.height))
        let limited = min(5, max(0.5, requested))
        let displayZoom = min(zoomRange.upperBound, max(zoomRange.lowerBound, limited))

        // FOV overrides describe the source frame, not the zoomed result.
        let ultraWide = current < 1
        func halfTangent(_ fov: Double?, fallback: Double) -> Double {
            if let fov, fov > 0, fov < 180 {
                return tan(fov * .pi / 360)
            }
            let lensZoom = ultraWide ? 0.5 : 1.0
            return tan(fallback * .pi / 360) * lensZoom / current
        }
        let horizontal = halfTangent(horizontalFOV, fallback: ultraWide ? 85 : 54)
        let vertical = halfTangent(verticalFOV, fallback: ultraWide ? 104 : 69)
        let yaw = atan(2 * (Double(box.midX) - 0.5) * horizontal)
        let pitch = atan(2 * (0.5 - Double(box.midY)) * vertical)
        return FramingTarget(crop: box, zoom: displayZoom,
                             yaw: yaw * 180 / .pi, pitch: pitch * 180 / .pi)
    }

    private static func portraitCrop(_ crop: CGRect) -> CGRect {
        guard crop.origin.x.isFinite, crop.origin.y.isFinite,
              crop.size.width.isFinite, crop.size.height.isFinite,
              crop.size.width > 0, crop.size.height > 0 else { return frame }
        let box = crop.intersection(frame)
        guard !box.isEmpty else { return frame }

        // The source is already cropped to the viewfinder, so equal normalized sides keep that aspect.
        // Expand the shorter side, shrinking only if needed to preserve the center.
        let x = box.midX
        let y = box.midY
        let side = min(max(box.width, box.height), 2 * min(x, 1 - x, y, 1 - y))
        guard side > 0 else { return frame }
        return CGRect(x: min(1 - side, max(0, x - side / 2)),
                      y: min(1 - side, max(0, y - side / 2)),
                      width: side, height: side)
    }

    /// Map a crop measured on the wide frame into the finder at the current zoom.
    /// Both frames are centered crops of the same image, so the visible span is sourceZoom / currentZoom.
    static func finderCrop(_ crop: CGRect, sourceZoom: Double, currentZoom: Double) -> CGRect? {
        guard sourceZoom.isFinite, currentZoom.isFinite, sourceZoom > 0, currentZoom > 0,
              crop.origin.x.isFinite, crop.origin.y.isFinite,
              crop.width.isFinite, crop.height.isFinite,
              crop.width > 0, crop.height > 0 else { return nil }
        let visible = sourceZoom / currentZoom
        let origin = (1 - visible) / 2
        let mapped = CGRect(x: (crop.minX - origin) / visible,
                            y: (crop.minY - origin) / visible,
                            width: crop.width / visible,
                            height: crop.height / visible)
        let clipped = mapped.intersection(frame)
        return clipped.isNull || clipped.isEmpty ? nil : clipped
    }

    /// Narrow the source-frame FOV after a digital or optical zoom change.
    static func fov(source: Double, sourceZoom: Double, currentZoom: Double) -> Double {
        guard source > 0, source < 180, sourceZoom > 0, currentZoom > 0 else { return source }
        let half = tan(source * .pi / 360) * sourceZoom / currentZoom
        return atan(half) * 360 / .pi
    }

    /// Map remaining yaw/pitch error onto the portrait finder. Positive yaw is right; positive pitch is up.
    static func screenOffset(yaw: Double, pitch: Double, size: CGSize,
                             horizontalFOV: Double, verticalFOV: Double) -> CGPoint {
        let hx = tan(max(horizontalFOV, 1) * .pi / 360)
        let hy = tan(max(verticalFOV, 1) * .pi / 360)
        let dx = Double(size.width) / 2 * tan(yaw * .pi / 180) / hx
        let dy = -Double(size.height) / 2 * tan(pitch * .pi / 180) / hy
        let limitX = Double(size.width) * 0.42
        let limitY = Double(size.height) * 0.42
        return CGPoint(x: min(limitX, max(-limitX, dx)), y: min(limitY, max(-limitY, dy)))
    }

    /// Roll of the camera's local +X axis away from the horizon, in degrees.
    static func roll(attitude: simd_quatd) -> Double {
        let right = attitude.normalized.act(SIMD3<Double>(1, 0, 0))
        return atan2(right.y, hypot(right.x, right.z)) * 180 / .pi
    }
}

/// Seed from the first screen offset so a new scan doesn't drift out from the origin.
struct OffsetEMA {
    private var previous: CGPoint?

    mutating func update(_ offset: CGPoint) -> CGPoint {
        let start = previous ?? offset
        let result = CGPoint(x: start.x + 0.2 * (offset.x - start.x),
                             y: start.y + 0.2 * (offset.y - start.y))
        previous = result
        return result
    }

    mutating func reset() {
        previous = nil
    }
}

/// Measure the hold against raw angular error, not the smoothed screen offset.
struct AlignmentHold {
    private var enteredAt: TimeInterval?

    mutating func update(yaw: Double, pitch: Double, at timestamp: TimeInterval) -> Bool {
        guard hypot(yaw, pitch) < 1.5 else {
            enteredAt = nil
            return false
        }
        guard let start = enteredAt, timestamp >= start else {
            enteredAt = timestamp
            return false
        }
        return timestamp >= start + 0.3
    }
}
