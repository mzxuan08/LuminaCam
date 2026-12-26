import CoreImage
import XCTest
@testable import LuminaCam

final class PostProcessPipelineTests: XCTestCase {
    private let source = CIImage(color: CIColor(red: 0.42, green: 0.51, blue: 0.38))
        .cropped(to: CGRect(x: 0, y: 0, width: 96, height: 128))

    func testOffKeepsLUTOnlyAndNickChangesPixels() throws {
        let plain = try XCTUnwrap(LUTLoader.render(source, preset: .kodakGold))
        let off = try XCTUnwrap(PostProcessPipeline.process(source, photographer: .off, preset: .kodakGold))
        XCTAssertEqual(off.processed.pngData(), plain.pngData())
        XCTAssertNotEqual(off.original.pngData(), off.processed.pngData())

        let nick = try XCTUnwrap(PostProcessPipeline.process(source, photographer: .nick, preset: .natural))
        XCTAssertEqual(nick.original.size, CGSize(width: 96, height: 128))
        XCTAssertEqual(nick.processed.size, nick.original.size)
        XCTAssertNotEqual(nick.original.pngData(), nick.processed.pngData())
    }

    func testRomyProducesAProcessedPortraitFrame() throws {
        let romy = try XCTUnwrap(PostProcessPipeline.process(source, photographer: .romy, preset: .ccdCool))
        XCTAssertEqual(romy.processed.size, CGSize(width: 96, height: 128))
        XCTAssertNotEqual(romy.original.pngData(), romy.processed.pngData())
    }
}
