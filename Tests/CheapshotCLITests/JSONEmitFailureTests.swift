import XCTest
import CoreGraphics
import CoreText
@testable import CheapshotCLI
import CheapshotCore

/// CHE-693: every `--json` emit site must fail as a failed run. A payload Foundation cannot
/// serialize is a message on stderr and exit 1, never `{}` with exit 0 (RunnerTests covers the
/// ledger, text and image sites; the analysis rows 19 and 24 name these two left over).
///
/// Pins `--list-rules --json` (the emit in `CLI.runListRules`) and `--clipboard --json` without
/// `--clipboard-out` (the last emit in `CLI.runClipboard`). Both must exit 1 with nothing on
/// stdout, so a caller reading the envelope cannot mistake the failure for an empty result.
/// stderr is checked whole: every error path also emits, so "contains injected" alone would
/// pass on a failed read too.
final class JSONEmitFailureTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-emit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Run the CLI with a home under `tmp`, so no rules file or ledger from the real home leaks in.
    func run(_ args: [String], clipboard: ClipboardSource? = nil) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path, clipboard: clipboard)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    /// A one-page PDF with a text layer, drawn the way RunnerTests and ClipboardModeTests do.
    /// A copied PDF reads without Vision (its page has text), so this test never starts OCR.
    func makeTextPDF(name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attr = NSAttributedString(string: "a copied page with plenty of readable text on it",
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// The ledger lines a run wrote, parsed from the home under `tmp`.
    func ledgerLines() -> [[String: Any]] {
        let url = tmp.appendingPathComponent("ledger.jsonl")
        guard let body = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return body.split(separator: "\n").compactMap { line in
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else { return nil }
            return object as? [String: Any]
        }
    }

    func testListRulesJSONEmitFailureExits1WithEmptyStdout() async throws {
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }

        let r = await run(["--list-rules", "--json"])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "", "a payload that cannot be emitted must not print a partial envelope")
        XCTAssertEqual(r.err, "cheapshot: injected\n")
    }

    func testClipboardJSONEmitFailureExits1WithEmptyStdout() async throws {
        // A copied PDF reads without OCR; the failure has to land on the final emit, after the
        // read succeeded, not on an unreadable or blank input (those print their own message).
        let pdf = try makeTextPDF(name: "copied.pdf")
        let clip = FakeClipboard(fileURLs: [pdf])
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }

        let r = await run(["--clipboard", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "", "a payload that cannot be emitted must not print a partial envelope")
        XCTAssertEqual(r.err, "cheapshot: injected\n")
        XCTAssertTrue(clip.writes.isEmpty, "read mode never writes the clipboard")
    }

    /// CHE-733: the clipboard ledger lines are written only after the `--json` envelope is
    /// emitted. A payload that cannot be serialized fails the run before anything is recorded,
    /// so a read the caller never saw leaves no ledger line behind.
    func testClipboardJSONEmitFailureWritesNoLedgerLine() async throws {
        let pdf = try makeTextPDF(name: "copied.pdf")
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }

        let r = await run(["--clipboard", "--json"], clipboard: FakeClipboard(fileURLs: [pdf]))
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path),
                       "a failed emit must not leave a ledger line")
    }

    /// The same read without the injected failure still writes its line, so the fix did not
    /// silence the clipboard ledger.
    func testClipboardJSONSuccessWritesOneLedgerLine() async throws {
        let pdf = try makeTextPDF(name: "copied.pdf")
        let r = await run(["--clipboard", "--json"], clipboard: FakeClipboard(fileURLs: [pdf]))
        XCTAssertEqual(r.code, 0, r.err)
        let lines = ledgerLines()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?["mode"] as? String, "pdf")
    }
}
