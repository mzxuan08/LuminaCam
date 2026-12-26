import CoreImage
import XCTest
@testable import LuminaCam

final class ZoomMapperTests: XCTestCase {
    func testTripleCameraDistinguishesPhysicalAndDigitalSteps() {
        let mapper = ZoomMapper(deviceRange: 1...30, switchOverFactors: [2, 10])
        XCTAssertEqual(mapper.baseFactor, 2)
        XCTAssertEqual(mapper.zoomRange, 0.5...15)
        XCTAssertEqual(mapper.lensStops, [0.5, 1, 5])
        XCTAssertEqual(mapper.deviceFactor(for: 0.5), 1)
        XCTAssertEqual(mapper.deviceFactor(for: 1), 2)
        XCTAssertEqual(mapper.deviceFactor(for: 2), 4)
        XCTAssertEqual(mapper.deviceFactor(for: 5), 10)
        for zoom in [0.5, 1, 1.37, 2, 5, 15] {
            XCTAssertEqual(mapper.displayZoom(for: mapper.deviceFactor(for: zoom)), zoom, accuracy: 1e-10)
        }
    }

    func testDualWideHonorsNonstandardSwitchFactor() {
        let mapper = ZoomMapper(deviceRange: 1...8, switchOverFactors: [2.5])
        XCTAssertEqual(mapper.lensStops, [0.4, 1])
        XCTAssertEqual(mapper.deviceFactor(for: 0.5), 1.25)
        XCTAssertEqual(mapper.deviceFactor(for: 1), 2.5)
        XCTAssertEqual(mapper.deviceFactor(for: 5), 8)
    }

    func testSingleLensAndInvalidInput() {
        let mapper = ZoomMapper(deviceRange: 1...3, switchOverFactors: [])
        XCTAssertEqual(mapper.baseFactor, 1)
        XCTAssertEqual(mapper.lensStops, [1])
        XCTAssertEqual(mapper.deviceFactor(for: 0.5), 1)
        XCTAssertEqual(mapper.deviceFactor(for: .nan), 1)
        XCTAssertEqual(mapper.deviceFactor(for: -5), 1)
        XCTAssertEqual(mapper.displayZoom(for: 10), 3)
    }

    func testRestrictedDeviceRange() {
        let mapper = ZoomMapper(deviceRange: 2...9, switchOverFactors: [2, 6])
        XCTAssertEqual(mapper.zoomRange, 1...4.5)
        XCTAssertEqual(mapper.lensStops, [1, 3])
        XCTAssertEqual(mapper.deviceFactor(for: 0.5), 2)
        XCTAssertEqual(mapper.deviceFactor(for: 5), 9)
    }

    func testPortraitFOVUsesCroppedShortAxisAndPinholeZoom() {
        let full = ZoomMapper.portraitFOV(landscapeFOV: 90, deviceFactor: 1, shortToLongRatio: 0.75)
        XCTAssertEqual(full, 73.739795, accuracy: 0.00001)
        let zoom = ZoomMapper.portraitFOV(landscapeFOV: 90, deviceFactor: 2, shortToLongRatio: 9.0 / 16)
        XCTAssertEqual(tan(zoom * .pi / 360), 9.0 / 32, accuracy: 1e-10)
    }

    func testPortraitCropResetsNonzeroOrigin() {
        let input = CIImage(color: .white).cropped(to: CGRect(x: -5, y: 19, width: 121, height: 147))
        XCTAssertEqual(input.cameraPortraitCrop().extent, CGRect(x: 0, y: 0, width: 108, height: 144))
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testMockStreamsFramesUntilStopped() async throws {
        let camera = MockCameraService()
        let frames = expectation(description: "Preview continues after the first frame")
        var count = 0
        camera.onFrame = { _ in
            count += 1
            if count == 5 { frames.fulfill() }
        }
        try await camera.start()
        await fulfillment(of: [frames], timeout: 2)
        camera.stop()
        let stoppedAt = count
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(count, stoppedAt)
    }

    @MainActor
    func testMockWideAndMainLensCropsMatchPreviewAndCapture() async throws {
        let camera = MockCameraService()
        var latest: CIImage?
        camera.onFrame = { latest = $0 }
        try await camera.start()
        defer { camera.stop() }
        let initial = try XCTUnwrap(latest)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        func thumbnail(_ image: CIImage) -> [UInt8] {
            let small = image.transformed(by: CGAffineTransform(scaleX: 24 / image.extent.width,
                                                                y: 32 / image.extent.height))
            var pixels = [UInt8](repeating: 0, count: 24 * 32 * 4)
            context.render(small, toBitmap: &pixels, rowBytes: 24 * 4,
                           bounds: CGRect(x: 0, y: 0, width: 24, height: 32),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return pixels
        }
        let captured = try await camera.capture(flash: false)
        let flash = try await camera.capture(flash: true)
        XCTAssertEqual(thumbnail(initial), thumbnail(captured))
        XCTAssertNotEqual(thumbnail(captured), thumbnail(flash))
        let wide = try await camera.wideFrame()
        XCTAssertEqual(wide.zoom, 0.5)
        let bounds = wide.image.extent
        XCTAssertEqual(bounds.origin, .zero)
        XCTAssertEqual(bounds.width * 4, bounds.height * 3)
        let center = bounds.insetBy(dx: bounds.width / 4, dy: bounds.height / 4)
        let expected = wide.image.cropped(to: center)
            .transformed(by: .init(translationX: -center.minX, y: -center.minY))
            .transformed(by: .init(scaleX: 2, y: 2))
        // Core Image can fuse crop/scale operations differently at the edges.
        let errors = zip(thumbnail(initial), thumbnail(expected)).map { abs(Int($0) - Int($1)) }
        XCTAssertLessThan(errors.reduce(0, +), errors.count * 3)
        try await camera.setZoom(0.5)
        XCTAssertEqual(thumbnail(try XCTUnwrap(latest)), thumbnail(wide.image))
        XCTAssertNotEqual(thumbnail(initial), thumbnail(wide.image))
    }
    #endif
}
