import UIKit
import XCTest
@testable import LuminaCam

final class PersistenceTests: XCTestCase {
    func testKeychainRoundTripAndEmptyValueClearsTheItem() {
        let account = "test-\(UUID().uuidString)"
        defer { KeychainStore.delete(account: account) }
        XCTAssertNil(KeychainStore.read(account: account))
        KeychainStore.write("  secret-value  ", account: account)
        XCTAssertEqual(KeychainStore.read(account: account), "secret-value")
        KeychainStore.write("   ", account: account)
        XCTAssertNil(KeychainStore.read(account: account))
    }

    func testLastPhotoStoreRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LastPhotoStore(directory: directory)
        XCTAssertNil(store.load())
        let original = solidImage(.red)
        let processed = solidImage(.blue)
        store.save(LastCapture(original: original, processed: processed, preset: .ccdCool, photographer: .romy))
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.preset, .ccdCool)
        XCTAssertEqual(loaded.photographer, .romy)
        XCTAssertEqual(loaded.original.cgImage?.width, original.cgImage?.width)
        XCTAssertEqual(loaded.original.cgImage?.height, original.cgImage?.height)
        XCTAssertEqual(loaded.processed.cgImage?.width, processed.cgImage?.width)
        XCTAssertEqual(loaded.processed.cgImage?.height, processed.cgImage?.height)
    }

    func testLookAndScenePersistInIsolatedDefaults() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.preset = .fujiClassic
        settings.photographer = .nick
        settings.mockScene = .portrait
        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.preset, .fujiClassic)
        XCTAssertEqual(restored.photographer, .nick)
        XCTAssertEqual(restored.mockScene, .portrait)
        XCTAssertTrue(restored.client.isOffline)
    }

    private func solidImage(_ color: UIColor) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 16))
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 16))
        }
    }
}
