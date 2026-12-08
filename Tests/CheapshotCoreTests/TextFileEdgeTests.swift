// Swift. TextFileEdgeTests pins the three edges of Pipeline.readTextFile that no test reached
// (CHE-697; docs/analysis/test-gaps-clipboard-pipeline.md G11 to G13): a path that is not there,
// a directory under a text name, and a zero-byte file. Each is built in a fresh temporary
// directory, so nothing here is a real user file.
import XCTest
@testable import CheapshotCore

final class TextFileEdgeTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-textedge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// G11: a path that does not exist is unreadable text. read(path:) keeps that error too: the
    /// text lane's fallback to the image decoder fails on the same path, so the text error stands.
    func testMissingTextFileThrowsUnreadableText() {
        let path = tmp.appendingPathComponent("gone.txt").path
        XCTAssertThrowsError(try Pipeline.readTextFile(path: path, redaction: .raw)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
        XCTAssertThrowsError(try Pipeline.read(path: path, redaction: .raw, minConfidence: 0)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
    }

    /// G12: a directory named notes.txt opens as a file handle, but the read of it fails, so the
    /// bounded read throws and readTextFile reports unreadable text. read(path:) hands the same
    /// path to the image decoder, which cannot open a directory either, so the text error stands.
    func testDirectoryUnderATextNameIsUnreadableText() throws {
        let dir = tmp.appendingPathComponent("notes.txt")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Pipeline.readTextFile(path: dir.path, redaction: .raw)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
        XCTAssertThrowsError(try Pipeline.read(path: dir.path, redaction: .raw, minConfidence: 0)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
    }

    /// G13: a zero-byte file reads as empty text, under raw and under redaction alike, with no
    /// redaction counts and the empty string's token count.
    func testEmptyTextFileReadsAsEmptyText() throws {
        let url = tmp.appendingPathComponent("empty.txt")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))

        let raw = try Pipeline.readTextFile(path: url.path, redaction: .raw)
        XCTAssertEqual(raw.text, "")
        XCTAssertFalse(raw.redacted)
        XCTAssertEqual(raw.report, RedactionReport())
        XCTAssertEqual(raw.textTokens, Tokens.text(""))

        let redacted = try Pipeline.readTextFile(path: url.path, redaction: .redact(Redactor()))
        XCTAssertEqual(redacted.text, "")
        XCTAssertTrue(redacted.redacted)
        XCTAssertEqual(redacted.report, RedactionReport())
        XCTAssertEqual(redacted.textTokens, Tokens.text(""))

        guard case .text(let viaRead) = try Pipeline.read(path: url.path, redaction: .raw, minConfidence: 0) else {
            return XCTFail("a zero-byte .txt must dispatch to the text reader")
        }
        XCTAssertEqual(viaRead.text, "")
    }
}
