import CoreImage
import ImageIO
import XCTest
@testable import LuminaCam

final class VLMParserTests: XCTestCase {
    private let valid = """
    {"crop_box":[0.18,0.22,0.78,0.82],"scene":"portrait_outdoor","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"镜头略微向右平移，人物置于右三分线"}
    """

    func testParsesRawAndFencedJSON() throws {
        let raw = try Composition.parse(valid)
        XCTAssertEqual(raw.crop.origin.x, 0.18, accuracy: 1e-12)
        XCTAssertEqual(raw.crop.origin.y, 0.22, accuracy: 1e-12)
        XCTAssertEqual(raw.crop.width, 0.6, accuracy: 1e-12)
        XCTAssertEqual(raw.crop.height, 0.6, accuracy: 1e-12)
        XCTAssertEqual(raw.scene, "portrait_outdoor")
        XCTAssertEqual(raw.sceneTitle, "人像")
        XCTAssertEqual(try Composition.parse(valid.replacingOccurrences(of: "portrait_outdoor", with: "coastal_village")).sceneTitle, "风光")
        XCTAssertEqual(try Composition.parse(valid.replacingOccurrences(of: "portrait_outdoor", with: "湖边日落")).sceneTitle, "湖边日落")
        XCTAssertEqual(raw.photographer, .romy)
        XCTAssertEqual(raw.lut, .kodakGold)
        XCTAssertEqual(raw.tip, "镜头略微向右平移，人物置于右三分线")

        let fenced = try Composition.parse("```json\n\(valid)\n```")
        XCTAssertEqual(fenced.crop, raw.crop)
        XCTAssertEqual(fenced.lut, .kodakGold)
        let unlabeled = try Composition.parse("```\n\(valid)\n```")
        XCTAssertEqual(unlabeled.photographer, .romy)
    }

    func testRejectsMalformedBoundsTypesAndExtraFields() {
        let samples = [
            "",
            "建议：\(valid)",
            "```json\n\(valid)\n``` trailing",
            #"{"crop_box":[0.18,0.22,0.78],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":[0.18,0.22,0.18,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":[-0.1,0.22,0.78,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":[0.18,0.22,1.2,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":["0.18",0.22,0.78,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":[0.18,0.22,0.78,0.82],"scene":"","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":[0.18,0.22,0.78,0.82],"scene":"a","recommended_photographer":"other","recommended_lut":"kodak_gold","tip":"t"}"#,
            #"{"crop_box":[0.18,0.22,0.78,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"amber","tip":"t"}"#,
            #"{"crop_box":[0.18,0.22,0.78,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold","tip":"t","extra":true}"#,
            #"{"crop_box":[0.18,0.22,0.78,0.82],"scene":"a","recommended_photographer":"romy","recommended_lut":"kodak_gold"}"#
        ]
        for sample in samples {
            XCTAssertThrowsError(try Composition.parse(sample), sample) {
                XCTAssertEqual($0 as? VLMError, .invalidResponse)
            }
        }
    }

    func testCompletionEnvelopeAndServiceErrorsStayOpaque() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": valid]]]
        ])
        XCTAssertEqual(try VLMCompositionClient.parseResponse(data, statusCode: 200).scene, "portrait_outdoor")
        let parts = try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": [
                ["type": "text", "text": String(valid.prefix(20))],
                ["type": "text", "text": String(valid.dropFirst(20))]
            ]]]]
        ])
        XCTAssertEqual(try VLMCompositionClient.parseResponse(parts, statusCode: 200).photographer, .romy)
        XCTAssertThrowsError(try VLMCompositionClient.parseResponse(
            Data(#"{"choices":[{"message":{"content":null}}]}"#.utf8), statusCode: 200
        )) {
            XCTAssertEqual($0 as? VLMError, .invalidResponse)
        }
        XCTAssertThrowsError(try VLMCompositionClient.parseResponse(Data(#"{"error":"secret"}"#.utf8), statusCode: 401)) {
            XCTAssertEqual($0 as? VLMError, .service(401))
            XCTAssertFalse($0.localizedDescription.contains("secret"))
        }
        XCTAssertThrowsError(try VLMCompositionClient.parseResponse(Data("<html>private</html>".utf8), statusCode: 200)) {
            XCTAssertEqual($0 as? VLMError, .invalidResponse)
            XCTAssertFalse($0.localizedDescription.contains("private"))
        }
    }

    func testRequestUsesGeminiCompatibleEndpointAndStripsMetadata() throws {
        let client = VLMCompositionClient(
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai/",
            apiKey: "test-key", model: "gemini-2.5-flash", mock: false
        )
        XCTAssertFalse(client.isOffline)
        let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1536, height: 2048))
            .settingProperties([kCGImagePropertyGPSDictionary as String: ["Latitude": 1]])
        let request = try client.makeRequest(for: image)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "gemini-2.5-flash")
        XCTAssertEqual((body["response_format"] as? [String: String])?["type"], "json_object")
        XCTAssertNil(body["reasoning_effort"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "system")
        let system = try XCTUnwrap(messages.first?["content"] as? String)
        XCTAssertTrue(system.contains("mobile photography director"))
        XCTAssertTrue(system.contains("crop_box"))
        let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        let url = try XCTUnwrap((parts.last?["image_url"] as? [String: String])?["url"])
        let prefix = "data:image/jpeg;base64,"
        XCTAssertTrue(url.hasPrefix(prefix))
        let jpeg = try XCTUnwrap(Data(base64Encoded: String(url.dropFirst(prefix.count))))
        XCTAssertTrue(jpeg.starts(with: [0xff, 0xd8]))
        let decoded = try XCTUnwrap(CIImage(data: jpeg))
        XCTAssertEqual(decoded.extent.size, CGSize(width: 576, height: 768))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertNil(props[kCGImagePropertyGPSDictionary as String])

        let helium = VLMCompositionClient(
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            apiKey: "test-key", model: "gemini-helium", mock: false
        )
        let heliumBody = try XCTUnwrap(JSONSerialization.jsonObject(
            with: XCTUnwrap(try helium.makeRequest(for: image).httpBody)
        ) as? [String: Any])
        XCTAssertEqual(heliumBody["model"] as? String, "gemini-helium")
        XCTAssertEqual(heliumBody["reasoning_effort"] as? String, "minimal")
    }

    func testRejectsUnsafeConfigurationAndEmptyKeyUsesOffline() {
        for address in ["http://example.org", "https://user@example.org", "https://example.org/?key=a", ""] {
            let client = VLMCompositionClient(baseURL: address, apiKey: "test", model: "gemini-2.5-flash", mock: false)
            XCTAssertThrowsError(try client.makeRequest(for: .empty())) {
                XCTAssertEqual($0 as? VLMError, .configuration)
            }
        }
        let offline = VLMCompositionClient(baseURL: "https://example.org", apiKey: "  ", model: "gemini-2.5-flash", mock: false)
        XCTAssertTrue(offline.isOffline)
        let forced = VLMCompositionClient(baseURL: "https://example.org", apiKey: "secret", model: "gemini-2.5-flash", mock: true)
        XCTAssertTrue(forced.isOffline)
    }

    func testOfflineMockReturnsFixedCompositionAfterDelay() async throws {
        let client = VLMCompositionClient(baseURL: "https://example.org", apiKey: "", model: "gemini-2.5-flash", mock: false)
        let start = ContinuousClock.now
        let result = try await client.analyze(CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 30, height: 40)))
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .milliseconds(400))
        XCTAssertEqual(result.crop.origin.x, 0.18, accuracy: 1e-12)
        XCTAssertEqual(result.crop.origin.y, 0.16, accuracy: 1e-12)
        XCTAssertEqual(result.crop.width, 0.6, accuracy: 1e-12)
        XCTAssertEqual(result.crop.height, 0.6, accuracy: 1e-12)
        XCTAssertEqual(result.scene, "landscape")
        let portrait = VLMCompositionClient(baseURL: "https://example.org", apiKey: "", model: "gemini-2.5-flash",
                                            mock: false, mockPortrait: true)
        let portraitResult = try await portrait.analyze(CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 30, height: 40)))
        XCTAssertEqual(portraitResult.scene, "portrait_outdoor")
        XCTAssertEqual(portraitResult.photographer, .romy)
        XCTAssertEqual(portraitResult.lut, .ccdCool)
        XCTAssertEqual(result.photographer, .nick)
        XCTAssertEqual(result.lut, .kodakGold)
        XCTAssertEqual(result.tip, "镜头稍向左上方移动，让海岸线落在下三分线。")
    }

    func testCancelledOfflineRequestDoesNotReturnAResult() async {
        let client = VLMCompositionClient(baseURL: "https://example.org", apiKey: "", model: "m", mock: true)
        let task = Task { try await client.analyze(.empty()) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("cancelled mock should throw")
        } catch is CancellationError {
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
