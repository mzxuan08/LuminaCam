import simd
import XCTest
@testable import LuminaCam

final class FramingMathTests: XCTestCase {
    private let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    private let upperRight = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
    private let range = 0.5...10.0

    func testPortraitAspectExpandsShorterNormalizedSideAroundCenter() {
        let expected = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        for crop in [expected, expected.insetBy(dx: 0.125, dy: 0),
                     expected.insetBy(dx: 0, dy: 0.125)] {
            let target = FramingMath.target(crop: crop, zoom: 1.25, zoomRange: range)
            XCTAssertEqual(target.crop, expected)
            XCTAssertEqual(target.zoom, 2.5)
            XCTAssertEqual(target.yaw, 0)
            XCTAssertEqual(target.pitch, 0)
        }
    }

    func testNearEdgePreservesCenterAndUsesFinalSideForZoom() {
        let crop = CGRect(x: 0.8125, y: 0.25, width: 0.125, height: 0.5)
        let result = FramingMath.target(crop: crop, zoom: 1, zoomRange: range)
        XCTAssertEqual(result.crop, CGRect(x: 0.75, y: 0.375, width: 0.25, height: 0.25))
        XCTAssertEqual(result.zoom, 4)
        XCTAssertEqual(result.pitch, 0)
    }

    func testClipsToVisibleFrameAndFallsBackForInvalidCrop() {
        let outside = CGRect(x: -0.25, y: 0.5, width: 0.75, height: 0.75)
        let result = FramingMath.target(crop: outside, zoom: 1, zoomRange: range)
        XCTAssertEqual(result.crop, CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(result.yaw, -14.29278628, accuracy: 1e-7)
        XCTAssertEqual(result.pitch, -18.96479568, accuracy: 1e-7)
        for crop in [CGRect.zero, .null, full.offsetBy(dx: 2, dy: 0),
                     CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)] {
            let target = FramingMath.target(crop: crop, zoom: 1, zoomRange: range)
            XCTAssertEqual(target, FramingTarget(crop: full, zoom: 1, yaw: 0, pitch: 0))
        }
    }

    func testZoomObeysProductAndDeviceLimits() {
        let tiny = CGRect(x: 0, y: 0, width: 0.01, height: 0.01)
        XCTAssertEqual(FramingMath.target(crop: tiny, zoom: 1, zoomRange: range).zoom, 5)
        XCTAssertEqual(FramingMath.target(crop: tiny, zoom: 1, zoomRange: 1...3).zoom, 3)
        XCTAssertEqual(FramingMath.target(crop: full, zoom: 0.4, zoomRange: 0.4...6).zoom, 0.5)
        XCTAssertEqual(FramingMath.target(crop: full, zoom: 0.5, zoomRange: 1...3).zoom, 1)
    }

    func testPinholeAnglesUseSourceLensAndIndependentAxes() {
        let main = FramingMath.target(crop: upperRight, zoom: 1, zoomRange: range)
        XCTAssertEqual(main.yaw, 14.29278628, accuracy: 1e-7)
        XCTAssertEqual(main.pitch, 18.96479568, accuracy: 1e-7)
        let wide = FramingMath.target(crop: upperRight, zoom: 0.5, zoomRange: range)
        XCTAssertEqual(wide.zoom, 1)
        XCTAssertEqual(wide.yaw, 24.61562163, accuracy: 1e-7)
        XCTAssertEqual(wide.pitch, 32.61805682, accuracy: 1e-7)

        let custom = FramingMath.target(crop: upperRight, zoom: 0.5, zoomRange: range,
                                        horizontalFOV: 90, verticalFOV: 60)
        XCTAssertEqual(custom.yaw, 26.56505118, accuracy: 1e-7)
        XCTAssertEqual(custom.pitch, 16.10211375, accuracy: 1e-7)
        let partial = FramingMath.target(crop: upperRight, zoom: 1, zoomRange: range,
                                         horizontalFOV: 90)
        XCTAssertEqual(partial.yaw, custom.yaw)
        XCTAssertEqual(partial.pitch, main.pitch)
    }

    func testPositivePanAndTiltTurnRearCameraRightAndUp() {
        let identity = simd_quatd(angle: 0, axis: SIMD3(0, 1, 0))
        let forward = SIMD3<Double>(0, 0, -1)
        let pan = QuaternionUtils.target(reference: identity, yaw: 90, pitch: 0)
        let tilt = QuaternionUtils.target(reference: identity, yaw: 0, pitch: 90)
        XCTAssertEqual(simd_distance(pan.act(forward), SIMD3(1, 0, 0)), 0, accuracy: 1e-10)
        XCTAssertEqual(simd_distance(tilt.act(forward), SIMD3(0, 1, 0)), 0, accuracy: 1e-10)
    }

    func testCameraLocalTargetAndRemainingErrorFromRotatedPose() {
        let reference = simd_quatd(angle: .pi / 2, axis: SIMD3(0, 0, 1))
            * simd_quatd(angle: .pi / 3, axis: SIMD3(1, 0, 0))
        let target = QuaternionUtils.target(reference: reference, yaw: 30, pitch: -20)
        let initial = QuaternionUtils.error(current: reference, target: target)
        XCTAssertEqual(initial.yaw, 30, accuracy: 1e-10)
        XCTAssertEqual(initial.pitch, -20, accuracy: 1e-10)

        // The camera has panned 45° in its own axes, overshooting by 15°.
        let current = reference * simd_quatd(angle: -.pi / 4, axis: SIMD3(0, 1, 0))
        let remaining = QuaternionUtils.error(current: current, target: target)
        XCTAssertEqual(remaining.yaw, -15, accuracy: 1e-10)
        XCTAssertEqual(remaining.pitch, -20, accuracy: 1e-10)
        let rolled = target * simd_quatd(angle: .pi / 8, axis: SIMD3(0, 0, 1))
        let aligned = QuaternionUtils.error(current: rolled, target: target)
        XCTAssertEqual(aligned.yaw, 0, accuracy: 1e-10)
        XCTAssertEqual(aligned.pitch, 0, accuracy: 1e-10)
    }

    func testOffsetEMASeedsSmoothsAndResetsBothAxes() {
        var filter = OffsetEMA()
        let first = CGPoint(x: 100, y: -50)
        XCTAssertEqual(filter.update(first), first)
        XCTAssertEqual(filter.update(.zero), CGPoint(x: 80, y: -40))
        XCTAssertEqual(filter.update(.zero), CGPoint(x: 64, y: -32))
        filter.reset()
        XCTAssertEqual(filter.update(.zero), .zero)
    }

    func testFinderCropMapsTheWideFrameIntoTheCurrentZoom() throws {
        let crop = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        let same = try XCTUnwrap(FramingMath.finderCrop(crop, sourceZoom: 0.5, currentZoom: 0.5))
        XCTAssertEqual(same.minX, crop.minX, accuracy: 1e-9)
        XCTAssertEqual(same.minY, crop.minY, accuracy: 1e-9)
        XCTAssertEqual(same.width, crop.width, accuracy: 1e-9)
        XCTAssertEqual(same.height, crop.height, accuracy: 1e-9)
        let zoomed = try XCTUnwrap(FramingMath.finderCrop(crop, sourceZoom: 0.5, currentZoom: 0.5 / 0.6))
        XCTAssertEqual(zoomed.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(zoomed.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(zoomed.width, 1, accuracy: 1e-9)
        XCTAssertEqual(zoomed.height, 1, accuracy: 1e-9)
        XCTAssertNil(FramingMath.finderCrop(crop, sourceZoom: 0, currentZoom: 1))
        XCTAssertNil(FramingMath.finderCrop(.zero, sourceZoom: 0.5, currentZoom: 1))
    }

    func testZoomNarrowsFOVAndMapsErrorOntoTheFinder() {
        XCTAssertEqual(FramingMath.fov(source: 54, sourceZoom: 1, currentZoom: 2), 28.58557257, accuracy: 1e-7)
        let size = CGSize(width: 300, height: 400)
        let centered = FramingMath.screenOffset(yaw: 0, pitch: 0, size: size, horizontalFOV: 54, verticalFOV: 69)
        XCTAssertEqual(centered, .zero)
        let rightUp = FramingMath.screenOffset(yaw: 10, pitch: 10, size: size, horizontalFOV: 54, verticalFOV: 69)
        XCTAssertGreaterThan(rightUp.x, 0)
        XCTAssertLessThan(rightUp.y, 0)
        let identity = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        XCTAssertEqual(FramingMath.roll(attitude: identity), 0, accuracy: 1e-10)
    }

    func testAlignmentNeedsContinuousSubThresholdErrorFor300ms() {
        var hold = AlignmentHold()
        XCTAssertFalse(hold.update(yaw: 1, pitch: 1, at: 0))
        XCTAssertFalse(hold.update(yaw: 0, pitch: 0, at: 0.299))
        XCTAssertFalse(hold.update(yaw: 1.5, pitch: 0, at: 0.3))
        XCTAssertFalse(hold.update(yaw: 0, pitch: 0, at: 1))
        XCTAssertTrue(hold.update(yaw: 1, pitch: 1, at: 1.3))
        XCTAssertFalse(hold.update(yaw: -1.1, pitch: 1.1, at: 1.4))
    }
}
