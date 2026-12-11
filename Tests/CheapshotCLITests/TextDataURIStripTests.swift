import XCTest
@testable import CheapshotCLI
@testable import CheapshotCore

/// CHE-809: `cheapshot --text` strips `data:image/...;base64,...` URIs before redaction so
/// embedded image blobs never crowd out real text or produce false-positive `[TOKEN]` hits, while
/// `--raw` stays verbatim.
final class TextDataURIStripTests: XCTestCase {
    private func run(_ args: [String], stdin: String = "") async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(
            out: { box.out += $0 },
            err: { box.err += $0 },
            readStdin: { stdin },
            environment: ["CHEAPSHOT_HOME": NSTemporaryDirectory() + "cs-datauri-\(UUID().uuidString)"],
            home: NSTemporaryDirectory(),
            readStdinData: { Data(stdin.utf8) }
        )
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func testTextModeStripsBase64ImageURIsBeforeRedaction() async {
        // High-entropy base64 that would otherwise trip TOKEN if redacted before stripping.
        let blob = String(repeating: "aB3dE6gH9jK2mN5pQ8sT1vW4yZ7bC0eF", count: 40)
        let md = "# Deck\n\n![Image](data:image/png;base64,\(blob)==)\n\nKey takeaway: WCAG 2.2\n"
        let r = await run(["--text", "-"], stdin: md)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertFalse(r.out.contains("data:image"), r.out)
        XCTAssertFalse(r.out.contains("[TOKEN]"), r.out)
        XCTAssertTrue(r.out.contains("![Image]([IMAGE])"), r.out)
        XCTAssertTrue(r.out.contains("Key takeaway: WCAG 2.2"), r.out)
    }

    func testTextModeJSONReportsZeroRedactionsAndSmallTokenCount() async throws {
        let blob = String(repeating: "aB3dE6gH9jK2mN5pQ8sT1vW4yZ7bC0eF", count: 80)
        let md = "![Image](data:image/png;base64,\(blob)==)\nVisible slide words\n"
        let r = await run(["--text", "-", "--json"], stdin: md)
        XCTAssertEqual(r.code, 0, r.err)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any])
        let results = try XCTUnwrap(obj["results"] as? [[String: Any]])
        let entry = try XCTUnwrap(results.first)
        let text = try XCTUnwrap(entry["text"] as? String)
        let redactions = try XCTUnwrap(entry["redactions"] as? [String: Int])
        let textTokens = try XCTUnwrap(entry["text_tokens"] as? Int)
        XCTAssertEqual(text, "![Image]([IMAGE])\nVisible slide words")
        XCTAssertEqual(redactions, [:])
        XCTAssertLessThan(textTokens, 30)
    }

    func testTextModeRawKeepsDataURIVerbatim() async {
        let md = "![Image](data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==)\n"
        let r = await run(["--text", "-", "--raw"], stdin: md)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, md)
    }

    func testTextModeStillRedactsSecretsBesideStrippedImage() async {
        let md = "![Image](data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==)\nhttp://localhost:8080/callback?code=a1b2c3d4e5f67890&state=ok\n"
        let r = await run(["--text", "-"], stdin: md)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, "![Image]([IMAGE])\nhttp://localhost:8080/callback?code=[SECRET]&state=ok\n")
    }
}
