import Foundation

/// A virtual camera starts at device factor 1 even when its widest lens is 0.5×.
/// On triple and dual-wide cameras the first switch is to the 1× wide lens.
struct ZoomMapper: Sendable {
    let zoomRange: ClosedRange<Double>
    let lensStops: [Double]
    let baseFactor: Double
    private let deviceRange: ClosedRange<Double>

    init(deviceRange: ClosedRange<Double>, switchOverFactors: [Double]) {
        let baseFactor = switchOverFactors.first ?? 1.0
        self.baseFactor = baseFactor
        self.deviceRange = deviceRange
        zoomRange = (deviceRange.lowerBound / baseFactor)...(deviceRange.upperBound / baseFactor)
        lensStops = ([1.0] + switchOverFactors).filter(deviceRange.contains).map { $0 / baseFactor }
    }

    func clamped(_ zoom: Double) -> Double {
        min(max(zoom.isFinite ? zoom : 1, zoomRange.lowerBound), zoomRange.upperBound)
    }

    func deviceFactor(for displayZoom: Double) -> Double {
        min(max(clamped(displayZoom) * baseFactor, deviceRange.lowerBound), deviceRange.upperBound)
    }

    func displayZoom(for deviceFactor: Double) -> Double {
        clamped(deviceFactor / baseFactor)
    }

    /// The format FOV describes the long sensor axis, before digital zoom.
    static func portraitFOV(landscapeFOV: Double, deviceFactor: Double,
                            shortToLongRatio: Double, aspect: Double = 0.75) -> Double {
        let halfWidth = tan(landscapeFOV * .pi / 360) * min(aspect, shortToLongRatio)
        return 360 / .pi * atan(halfWidth / deviceFactor)
    }
}
