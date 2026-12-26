import CoreImage
import UIKit
import XCTest
@testable import LuminaCam

final class LUTLoaderTests: XCTestCase {
    private let identity = """
        LUT_3D_SIZE 2
        0 0 0
        1 0 0   # red varies fastest
        0 1 0
        1 1 0
        0 0 1
        1 0 1
        0 1 1
        1 1 1
        """

    func testParsesCommentsHeadersAndOpaqueRGBAInCubeOrder() throws {
        let headers = "\u{FEFF}TITLE \"Identity\"\r\n# Comment\r\n\r\nDOMAIN_MIN\t0 0 0\nDOMAIN_MAX 1 1.0 1e0\n"
        let cube = try LUTLoader.parse(headers + identity)
        XCTAssertEqual(cube.dimension, 2)
        let values = cube.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(values, [
            0, 0, 0, 1,  1, 0, 0, 1,  0, 1, 0, 1,  1, 1, 0, 1,
            0, 0, 1, 1,  1, 0, 1, 1,  0, 1, 1, 1,  1, 1, 1, 1
        ])
    }

    func testRejectsUnsupportedSizesDomainsAndIncorrectCounts() {
        for invalid in ["", "LUT_3D_SIZE 1", "LUT_3D_SIZE 129", "LUT_3D_SIZE 2.5",
                        "LUT_3D_SIZE 2\n" + identity, "LUT_1D_SIZE 2\n" + identity,
                        "DOMAIN_MIN -1 -1 -1\n" + identity, "DOMAIN_MAX 2 1 1\n" + identity,
                        "LUT_3D_SIZE 2\n0 0 0", identity + "\n1 1 1"] {
            XCTAssertThrowsError(try LUTLoader.parse(invalid), invalid)
        }
    }

    func testRejectsMalformedAndNonFiniteRowsWithLineNumber() {
        for row in ["a 0 0", "0 0", "0 0 0 0", "0 nan 0", "inf 0 0", "0 0 1e100"] {
            let input = identity.replacingOccurrences(of: "0 0 0", with: row)
            XCTAssertThrowsError(try LUTLoader.parse(input)) { error in
                XCTAssertEqual(error as? LUTLoader.ParseError, .invalidRow(2))
            }
        }
    }

    func testPresetIdentifiersAndDisplayNames() {
        XCTAssertEqual(FilmPreset.allCases.map(\.rawValue), ["natural", "kodak_gold", "fuji_classic", "ccd_cool"])
        XCTAssertEqual(FilmPreset.allCases.map(\.title), ["Natural", "Kodak Gold", "Fuji Classic", "CCD Cool"])
    }

    func testPreviewHasNeutralNaturalAndDistinctFilmResponses() {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        func pixel(_ preset: FilmPreset, _ bytes: [UInt8]) -> SIMD4<UInt8> {
            let source = CIImage(bitmapData: Data(bytes), bytesPerRow: 4, size: rect.size,
                                 format: .RGBA8, colorSpace: LUTLoader.colorSpace)
            let output = LUTLoader.apply(to: source, preset: preset)
            var result = SIMD4<UInt8>.zero
            context.render(output, toBitmap: &result, rowBytes: 4, bounds: rect,
                           format: .RGBA8, colorSpace: LUTLoader.colorSpace)
            return result
        }
        let gray: [UInt8] = [128, 128, 128, 255]
        let neutral = pixel(.natural, gray)
        XCTAssertEqual(neutral, SIMD4(128, 128, 128, 255))
        let gold = pixel(.kodakGold, gray)
        XCTAssertGreaterThan(gold.x, gold.y)
        XCTAssertLessThan(gold.z, neutral.z)
        let cool = pixel(.ccdCool, gray)
        XCTAssertLessThan(cool.x, neutral.x)
        XCTAssertGreaterThan(cool.z, cool.y)
        let sky: [UInt8] = [65, 145, 205, 255]
        let fuji = pixel(.fujiClassic, sky)
        let original = pixel(.natural, sky)
        XCTAssertGreaterThan(fuji.y, original.y)
        XCTAssertLessThan(fuji.z, original.z)
    }

    func testStillPreservesPortraitDimensionsAndRejectsUnboundedImage() throws {
        let source = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3))
        let portrait = source.cropped(to: CGRect(x: 0, y: 0, width: 96, height: 128))
        for preset in FilmPreset.allCases {
            let still = try XCTUnwrap(LUTLoader.render(portrait, preset: preset))
            XCTAssertEqual(still.imageOrientation, .up)
            XCTAssertEqual(still.cgImage?.width, 96)
            XCTAssertEqual(still.cgImage?.height, 128)
        }
        XCTAssertNil(LUTLoader.render(source, preset: .natural))
    }
}
