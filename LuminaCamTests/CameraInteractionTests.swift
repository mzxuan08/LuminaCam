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
        let model = makeModel()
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
        let model = makeModel()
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
    func testCaptureKeepsOriginalAndAppliesSelectedPhotographer() async throws {
        let photos = isolatedPhotos()
        let model = makeModel(photos: photos)
        model.selectPhotographer(.nick)
        model.selectPreset(.natural)
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.shoot()
        try await waitUntil(timeout: 12) { model.lastPhoto != nil }
        XCTAssertNotNil(model.lastOriginal)
        XCTAssertEqual(model.lastPhoto?.size, model.lastOriginal?.size)
        XCTAssertNotEqual(model.lastPhoto?.pngData(), model.lastOriginal?.pngData())
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.lastLookTitle, "Nick · Natural")
        let restored = makeModel(photos: photos)
        XCTAssertNotNil(restored.lastPhoto)
        XCTAssertEqual(restored.lastLookTitle, "Nick · Natural")
    }

    @MainActor
    func testOfflineCompositionReframesAppliesLookAndRestoresOnCancel() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mock = true
        settings.applyRecommendations = true
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.selectPreset(.natural)
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.selectZoom(2)
        try await waitForCamera(model)
        model.compose(reduceMotion: true)
        XCTAssertEqual(model.phase, .analyzing)
        try await waitUntil { model.suggestion != nil }
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.preset, .kodakGold)
        XCTAssertEqual(model.photographer, .nick)
        XCTAssertEqual(try XCTUnwrap(model.suggestion).target.zoom, 0.5 / 0.6, accuracy: 1e-9)
        XCTAssertTrue(try XCTUnwrap(model.suggestion).offline)
        XCTAssertNotNil(model.finderCrop)
        model.resetComposition()
        try await waitForCamera(model)
        XCTAssertEqual(model.zoom, 2)
        XCTAssertEqual(model.preset, .natural)
        XCTAssertEqual(model.photographer, .off)
        XCTAssertNil(model.suggestion)
        XCTAssertFalse(model.aligned)
    }

    @MainActor
    func testUnchangedZoomKeepsSuggestionAndChangedZoomRestoresLook() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mock = true
        settings.applyRecommendations = true
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.selectPreset(.natural)
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.compose(reduceMotion: true)
        try await waitUntil { model.suggestion != nil }
        let suggested = model.zoom
        model.selectZoom(suggested)
        XCTAssertNotNil(model.suggestion)
        XCTAssertEqual(model.preset, .kodakGold)
        model.selectZoom(1)
        try await waitForCamera(model)
        XCTAssertNil(model.suggestion)
        XCTAssertEqual(model.zoom, 1)
        XCTAssertEqual(model.preset, .natural)
        XCTAssertEqual(model.photographer, .off)
        XCTAssertFalse(model.aligned)

        model.compose(reduceMotion: true)
        try await waitUntil { model.suggestion != nil }
        model.selectPreset(.fujiClassic)
        model.selectZoom(2)
        try await waitForCamera(model)
        XCTAssertNil(model.suggestion)
        XCTAssertEqual(model.preset, .fujiClassic)
        XCTAssertEqual(model.photographer, .nick)
    }

    @MainActor
    func testAspectChangeRecropsPreviewAndCapture() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        let wide = try XCTUnwrap(model.preview)
        XCTAssertEqual(wide.extent.width * 4, wide.extent.height * 3, accuracy: 2)
        model.applyAspect(.square)
        try await waitUntil { model.preview?.extent.width == model.preview?.extent.height }
        let square = try XCTUnwrap(model.preview)
        XCTAssertEqual(square.extent.width, square.extent.height, accuracy: 1)
        model.shoot()
        try await waitUntil(timeout: 12) { model.lastPhoto != nil }
        XCTAssertEqual(model.lastPhoto?.size.width, model.lastPhoto?.size.height)
        XCTAssertEqual(settings.aspect, .square)
        model.stop()
        let relaunched = CameraViewModel(settings: settings, photos: isolatedPhotos())
        relaunched.start()
        defer { relaunched.stop() }
        try await waitForCamera(relaunched)
        let restored = try XCTUnwrap(relaunched.preview)
        XCTAssertEqual(restored.extent.width, restored.extent.height, accuracy: 1)
    }

    @MainActor
    func testSimulateAlignLocksTheRingsWithoutAutoShutter() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mock = true
        settings.autoShutter = false
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.compose(reduceMotion: true)
        try await waitUntil { model.suggestion != nil }
        XCTAssertFalse(model.aligned)
        model.simulateAlign()
        try await waitUntil(timeout: 3) { model.aligned }
        XCTAssertTrue(model.aligned)
        XCTAssertNil(model.lastPhoto)
        XCTAssertEqual(model.phase, .ready)
    }

    @MainActor
    func testAutoShutterCapturesOnceAfterAlignmentHold() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mock = true
        settings.autoShutter = true
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.compose(reduceMotion: true)
        try await waitUntil { model.suggestion != nil }
        model.simulateAlign()
        try await waitUntil(timeout: 12) { model.lastPhoto != nil }
        XCTAssertNotNil(model.lastOriginal)
        XCTAssertNil(model.suggestion)
        XCTAssertEqual(model.phase, .ready)
    }

    @MainActor
    func testCancelDuringScanDoesNotApplyALateSuggestion() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mock = true
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        let original = model.zoom
        model.compose(reduceMotion: true)
        model.resetComposition()
        try await waitForCamera(model)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.zoom, original)
        XCTAssertNil(model.suggestion)
        XCTAssertNil(model.message)
    }

    @MainActor
    func testLookSelectionPersistsAndPortraitSceneRecommendsRomy() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.mock = true
        let model = CameraViewModel(settings: settings, photos: isolatedPhotos())
        model.selectPreset(.fujiClassic)
        model.selectPhotographer(.romy)
        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.preset, .fujiClassic)
        XCTAssertEqual(restored.photographer, .romy)

        model.start()
        defer { model.stop() }
        try await waitForCamera(model)
        model.applyMockScene(.portrait)
        XCTAssertEqual(AppSettings(defaults: defaults).mockScene, .portrait)
        try await waitUntil { (model.preview?.extent.width ?? 0) > 0 && model.phase == .ready }
        try await Task.sleep(for: .milliseconds(120))
        model.compose(reduceMotion: true)
        try await waitUntil { model.suggestion != nil }
        XCTAssertEqual(model.photographer, .romy)
        XCTAssertEqual(model.preset, .ccdCool)
        XCTAssertEqual(try XCTUnwrap(model.suggestion).composition.scene, "portrait_outdoor")
        model.resetComposition()
        try await waitForCamera(model)
        XCTAssertEqual(model.preset, .fujiClassic)
        XCTAssertEqual(model.photographer, .romy)
    }

    @MainActor
    private func makeModel(photos: LastPhotoStore? = nil) -> CameraViewModel {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return CameraViewModel(settings: AppSettings(defaults: defaults), photos: photos ?? isolatedPhotos())
    }

    private func isolatedPhotos() -> LastPhotoStore {
        LastPhotoStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    @MainActor
    private func waitForCamera(_ model: CameraViewModel) async throws {
        try await waitUntil { model.phase == .ready }
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 8, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while !ready() {
            guard ContinuousClock.now < deadline else { throw CameraServiceError.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    #endif
}
