import XCTest
@testable import CheapshotCLI
import CheapshotCore

/// `cheapshot --clipboard` when the file copied in Finder cannot be read (test gaps doc, rows 9
/// and 10): a corrupt PDF, and a text file named `.png`. Both exit 1 and name the failure, and
/// neither prints the copied file's path or its contents.
final class ClipboardFileFailureTests: XCTestCase {
    var tmp: URL!

    // The same join marker as `GoldenTests.joinMarker`, which lives in another test target.
    private static let joinMarker = "\u{27E6}\u{27E7}"
    private static func assemble(_ raw: String) -> String {
        raw.replacingOccurrences(of: joinMarker, with: "")
    }
    /// A fake key, assembled at runtime so the whole string never sits in this file.
    private let fakeKey = assemble("AKIA" + joinMarker + "IOSFODNN7" + joinMarker + "EXAMPLE")

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-clip-fail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String], clipboard: ClipboardSource?) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path, clipboard: clipboard)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    /// A `.pdf` name whose bytes are not a PDF: the PDF reader throws before any OCR.
    func testCorruptCopiedPDFExits1WithThePDFMessage() async throws {
        let url = tmp.appendingPathComponent("corrupt.pdf")
        try Data("not a pdf, just text \(fakeKey)".utf8).write(to: url)
        let clip = FakeClipboard(fileURLs: [url])

        let r = await run(["--clipboard"], clipboard: clip)
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: cannot read the PDF copied to the clipboard\n")
        XCTAssertFalse(r.err.contains(fakeKey), "the corrupt file's bytes must not be echoed")
        XCTAssertFalse(r.err.contains("corrupt.pdf"), "a copied file's path is never printed")
        XCTAssertEqual(r.out, "", "nothing was read, so nothing is printed")
        XCTAssertTrue(clip.writes.isEmpty, "a failed read leaves the clipboard alone")
    }

    /// An image-typed name (`.png`) whose bytes are plain text: the image decoder refuses it, and
    /// the run must report the image read failure, not the generic fallback.
    func testTextFileNamedPNGExits1WithTheImageMessage() async throws {
        let url = tmp.appendingPathComponent("notes.png")
        try Data("plain text, not a PNG \(fakeKey)".utf8).write(to: url)
        let clip = FakeClipboard(fileURLs: [url])

        let r = await run(["--clipboard"], clipboard: clip)
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: cannot read the file copied to the clipboard as an image\n")
        XCTAssertFalse(r.err.contains("file copied to the clipboard: "), "the generic read-error branch must not catch this")
        XCTAssertFalse(r.err.contains(fakeKey), "the text file's bytes must not be echoed")
        XCTAssertFalse(r.err.contains("notes.png"), "a copied file's path is never printed")
        XCTAssertEqual(r.out, "", "nothing was read, so nothing is printed")
        XCTAssertTrue(clip.writes.isEmpty, "a failed read leaves the clipboard alone")
    }
}
