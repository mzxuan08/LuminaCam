import CoreImage
import XCTest
@testable import LuminaCam

final class CameraInteractionTests: XCTestCase {
    func testFilmStripUsesCurrentFrameAndBoundsThumbnailSize() async throws {
        let bounds = CGRect(x: 20, y: -80, width: 900, height: 1200)
        let red = await LUTLoader.thumbnails(CIImage(color: .red).cropped(to: bounds))
        let blue = await LUTLoader.thumbnails(CIImage(color: .blue).cropped(to: bounds))
        for preset in FilmPreset.allCases {
            let first = try XCTUnwrap(red[preset])
            let second = try XCTUnwrap(blue[preset])
            XCTAssertEqual(first.size, CGSize(width: 192, height: 112))
            XCTAssertNotEqual(first.pngData(), second.pngData())
        }
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testPinchKeepsLastRequestAndClampsBothEnds() async throws {
        let model = CameraViewModel()
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        for scale in [0.9, 1.2, 1.77, 2.34, 2.08] { model.selectZoom(scale) }
        try await waitForCamera(model)
        XCTAssertEqual(model.zoom, 2.08)
        model.selectZoom(7)
        try await waitForCamera(model)
        XCTAssertEqual(model.zoom, 5)
        model.selectZoom(0.2)
        try await waitForCamera(model)
        XCTAssertEqual(model.zoom, 0.5)
        model.selectZoom(1.1)
        model.selectZoom(0.5)
        try await waitForCamera(model)
        XCTAssertEqual(model.zoom, 0.5)
    }

    @MainActor
    func testCancelledCountdownDoesNotCaptureOrChangeNewSession() async throws {
        let model = CameraViewModel()
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.delay = 1
        model.shoot()
        XCTAssertEqual(model.countdown, 1)
        model.cancelCountdown()
        XCTAssertEqual(model.phase, .ready)
        model.shoot()
        model.stop()
        model.start()
        try await waitForCamera(model)
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.countdown, 0)
        XCTAssertNil(model.lastPhoto)
        XCTAssertNil(model.message)
    }

    @MainActor
    private func waitForCamera(_ model: CameraViewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while model.phase != .ready {
            guard ContinuousClock.now < deadline else { throw CameraServiceError.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    #endif
}
