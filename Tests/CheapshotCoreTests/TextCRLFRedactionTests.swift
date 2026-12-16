// Swift. CHE-806: the redactor treats CR as an ordinary character (pinned in RedactorTests), so
// text read with CRLF or lone CR line ends used to reach it unchanged, and a custom rule written
// with a bare `\n` never matched: the secret was printed. `Pipeline.readText` now turns CRLF and
// lone CR into LF before it redacts, and `PDFSource.textLines` ends a line at either, so no PDF
// line holds a break.
//
// A plain-text hit that takes a line break becomes one `[NAME]` (lines are kept per hit only
// across a code fence, RedactorTests), so the expected output of each CRLF case is what the same
// text with LF line ends gives, and several cases check that directly.
//
// The rules come from `RuleFile.parse`, which is what `--rules` produces. The hex value is joined
// from two parts, as RedactorTests writes it; it is not a credential.
import XCTest
import CoreGraphics
import PDFKit
@testable import CheapshotCore

final class TextCRLFRedactionTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-crlf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    static let hex = "b1946ac924" + "92d2347f2a"
    /// The F1 text: a two-line hit with Windows line ends, as Notepad saves it.
    static let crlfText = "creds-begin\r\n\(hex)\r\n"

    func redaction(_ list: [[String: String]] = [["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]]) throws -> Pipeline.Redaction {
        .redact(Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: list))))
    }

    /// The same text with every LF written as CRLF.
    func crlf(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: "\r\n") }

    // MARK: - plain text

    /// F1: a rule with a bare `\n` matches a CRLF text, as it does the LF text. Before CHE-806
    /// the text came back as read, hex and all, with no count.
    func testBareNewlineRuleMatchesCRLFText() throws {
        let read = Pipeline.readText(Self.crlfText, redaction: try redaction())
        XCTAssertEqual(read.text, "[MYCREDS]")
        XCTAssertEqual(read.report.counts["MYCREDS"], 1)
        XCTAssertFalse(read.text.contains(Self.hex))
        let lf = Pipeline.readText("creds-begin\n\(Self.hex)\n", redaction: try redaction())
        XCTAssertEqual(read.text, lf.text)
        XCTAssertEqual(read.report, lf.report)

        let url = tmp.appendingPathComponent("creds.txt")
        try Data(Self.crlfText.utf8).write(to: url)
        let file = try Pipeline.readTextFile(path: url.path, redaction: try redaction())
        XCTAssertEqual(file.text, "[MYCREDS]")
        XCTAssertEqual(file.report.counts["MYCREDS"], 1)
    }

    /// F4: a lookbehind that ends in `\n` matches after a CRLF.
    func testLookbehindRuleMatchesCRLFText() throws {
        let r = try redaction([["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#]])
        let read = Pipeline.readText("after-marker\r\n\(Self.hex)", redaction: r)
        XCTAssertEqual(read.text, "after-marker\n[AFTER]")
        XCTAssertEqual(read.report.counts["AFTER"], 1)
    }

    /// F5: a lone CR (classic Mac OS) is a line end too.
    func testLoneCRText() throws {
        let read = Pipeline.readText("creds-begin\r\(Self.hex)", redaction: try redaction())
        XCTAssertEqual(read.text, "[MYCREDS]")
        XCTAssertEqual(read.report.counts["MYCREDS"], 1)
    }

    /// F6: LF, CRLF and lone CR in one text. The hit matched before only because its break is an
    /// LF; now every break in the output is an LF.
    func testMixedLineEnds() throws {
        let read = Pipeline.readText("creds-begin\n\(Self.hex)\r\nnext\rlast", redaction: try redaction())
        XCTAssertEqual(read.text, "[MYCREDS]\nnext\nlast")
        XCTAssertEqual(read.report.counts["MYCREDS"], 1)
    }

    /// F3: a UTF-16LE file with a byte order mark and CRLF line ends, what Notepad's "Unicode"
    /// encoding writes, read through the file lane.
    func testUTF16CRLFFileIsRedacted() throws {
        let url = tmp.appendingPathComponent("creds.txt")
        try (Data([0xFF, 0xFE]) + XCTUnwrap(Self.crlfText.data(using: .utf16LittleEndian))).write(to: url)
        let read = try Pipeline.readTextFile(path: url.path, redaction: try redaction())
        XCTAssertEqual(read.text, "[MYCREDS]")
        XCTAssertEqual(read.report.counts["MYCREDS"], 1)
    }

    /// F8: `.raw` is still exactly what was read, CRLF and all.
    func testRawReadKeepsCRLFVerbatim() {
        let read = Pipeline.readText(Self.crlfText, redaction: .raw)
        XCTAssertEqual(Array(read.text.unicodeScalars), Array(Self.crlfText.unicodeScalars))
        XCTAssertFalse(read.redacted)
        XCTAssertEqual(read.report.total, 0)
    }

    /// One trailing CRLF is dropped the way one trailing LF is, so the output ends where the last
    /// line ends.
    func testTrailingCRLFIsDroppedLikeATrailingLF() throws {
        let r = try redaction()
        XCTAssertEqual(Pipeline.readText("first\r\nlast\r\n", redaction: r).text, "first\nlast")
        XCTAssertEqual(Pipeline.readText("first\r\nlast\r\n", redaction: r).text,
                       Pipeline.readText("first\nlast\n", redaction: r).text)
        XCTAssertEqual(Pipeline.readText("last\r\n\r\n", redaction: r).text, "last\n", "only one trailing break is dropped")
    }

    /// Differential: for built-in rules, a CRLF read and an LF read of the same text give the same
    /// output and the same counts. Every sample has at least one hit, so equal outputs prove the
    /// rule ran on both.
    func testCRLFAndLFReadsAgree() throws {
        let mail = "jane.doe" + "@example.com"
        let samples = [
            "mail \(mail)\nnext line",
            "first\npassword=" + "hunter2x9q\nlast",
            "-----BEGIN " + "PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASC\nabcdefghijklmnopqrstuvwxyz012345\n-----END " + "PRIVATE KEY-----\nafter",
            "GET / HTTP/1.1\nAuthorization: Bearer " + "abcdefghijklmnopqrstuvwxyz0123456789\nAccept: */*",
            "GET / HTTP/1.1\nCookie: sessionid=" + "abcdefghijklmnop1234567890\nAccept: */*",
            "db https://bob:" + "pw4x9@db.example.com\nnext",
            "```\nlet k = \"AKIA" + "IOSFODNN7EXAMPLE\"\n```\nafter",
            "acct 12345678\nsecond line",
            "\(mail)\n\n\nend\n",
            "line one\nkey AKIA" + "IOSFODNN7EXAMPLE\n",
        ]
        let r = Pipeline.Redaction.redact(Redactor())
        for s in samples {
            let lf = Pipeline.readText(s, redaction: r)
            let cr = Pipeline.readText(crlf(s), redaction: r)
            XCTAssertGreaterThan(lf.report.total, 0, "sample has no hit: \(s.debugDescription)")
            XCTAssertEqual(cr.text, lf.text, s.debugDescription)
            XCTAssertEqual(cr.report, lf.report, s.debugDescription)
            // Lone CR (classic Mac OS) line ends read the same as LF ones too.
            let lone = Pipeline.readText(s.replacingOccurrences(of: "\n", with: "\r"), redaction: r)
            XCTAssertEqual(lone.text, lf.text, "lone CR: " + s.debugDescription)
            XCTAssertEqual(lone.report, lf.report, "lone CR: " + s.debugDescription)
        }
    }

    /// A built-in rule bounded by a line end (`[^\n...]`, such as BANK_ACCT's cue window) stops
    /// at a lone CR as it does at an LF, since the CR is an LF before the rules run. Before
    /// CHE-806 the lone CR was an ordinary character and the cue reached across it.
    func testLoneCRBoundsALineRuleLikeAnLF() {
        let r = Pipeline.Redaction.redact(Redactor())
        let lone = Pipeline.readText("account:\r12345678", redaction: r)
        let lf = Pipeline.readText("account:\n12345678", redaction: r)
        // Only the match with the LF read is pinned. That the number shows at all is a gap the LF
        // case already had (CHANGELOG, Security: hides less on lone-CR text), not a result to
        // keep: a later fix that masks the LF case should not have to undo this test.
        XCTAssertEqual(lone.text, lf.text)
        XCTAssertEqual(lone.report, lf.report)
    }

    /// The markup lane gets LF text now. A key split by RTF or HTML markup is still found in the
    /// decoded view and kept out of the output, with the same counts as the LF source.
    func testCRLFMarkupStillHidesADecodedSecret() throws {
        let head = "AKIA", mid = "IOSF", body = "ODNN7EXAMPLE"
        let sources = [
            ("notes.rtf", "{\\rtf1\\ansi key \(head){\\b \(mid)}\(body)\\par\nnext\\par\n}\n"),
            ("page.html", "<p>key \(head)<b></b>\(mid)\(body)</p>\n<p>next</p>\n"),
        ]
        let r = Pipeline.Redaction.redact(Redactor())
        for (name, source) in sources {
            let lfURL = tmp.appendingPathComponent("lf-" + name), crURL = tmp.appendingPathComponent("cr-" + name)
            try Data(source.utf8).write(to: lfURL)
            try Data(crlf(source).utf8).write(to: crURL)
            let lf = try Pipeline.readTextFile(path: lfURL.path, redaction: r)
            let cr = try Pipeline.readTextFile(path: crURL.path, redaction: r)
            XCTAssertFalse(cr.text.contains(body), "\(name) leaks the key:\n\(cr.text)")
            XCTAssertGreaterThan(cr.report.total, 0, name)
            XCTAssertEqual(cr.report, lf.report, name)
            XCTAssertEqual(cr.text, lf.text, name)
        }
    }

    /// The behaviour change CHE-806 accepts: a rule that requires a literal CR no longer matches
    /// on a redacted text read, since the CR is gone before the rules run. Pinned so it cannot
    /// change again unnoticed; the docs and CHANGELOG say so.
    func testRuleRequiringCRNoLongerMatches() throws {
        let r = try redaction([["name": "CRLINE", "pattern": #"begin\r\nend"#]])
        let read = Pipeline.readText("begin\r\nend", redaction: r)
        XCTAssertEqual(read.text, "begin\nend")
        XCTAssertNil(read.report.counts["CRLINE"])
    }

    // MARK: - PDF text lane, end to end without PDFKit text

    /// A one-page document from `PDFSource.textLines` on `string`, each line given its own box (a
    /// real page gives one per line; the stub page gives none).
    func crlfDocument(_ string: String) -> PDFDocumentResult {
        var lines = PDFSource.textLines(PDFTextLinesEdgeTests.NoSelectionPage(), string: string,
                                        bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        for i in lines.indices { lines[i].bbox = CGRect(x: 72, y: 72 + 16 * Double(i), width: 200, height: 12) }
        let page = PDFPageResult(n: 1, lane: .text, lines: lines, width: 10, height: 10)
        return PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: 1, pages: [page])
    }

    /// F7 through the PDF read's redaction: the page string's CRLF lines become three lines and the
    /// two-line rule redacts `text`. Before CHE-806 the page was one line holding both CRLFs and
    /// the hex was printed. The hit takes a line break, so the page's `lines` are withheld, as
    /// they are for the same page with LF breaks (the documented multi-line rule behaviour); the
    /// numbers and boxes stay.
    func testCRLFPDFPageRedactsATwoLineRuleLikeAnLFPage() throws {
        let r = try redaction()
        let doc = crlfDocument(PDFTextLinesEdgeTests.crlfPage)
        let (text, report) = Pipeline.redactRows(document: doc, with: r)
        XCTAssertEqual(text, "--- page 1 ---\n[MYCREDS]\nnext")
        XCTAssertEqual(report.counts["MYCREDS"], 1)
        let out = Pipeline.redactPages(doc, matching: text, with: r)
        XCTAssertEqual(out.pages[0].lines.map(\.n), [1, 2, 3])
        XCTAssertEqual(out.pages[0].lines.map(\.bbox), doc.pages[0].lines.map(\.bbox))
        XCTAssertFalse(out.pages[0].lines.contains { $0.text.contains(Self.hex) })

        let lfDoc = crlfDocument(PDFTextLinesEdgeTests.crlfPage.replacingOccurrences(of: "\r\n", with: "\n"))
        let (lfText, lfReport) = Pipeline.redactRows(document: lfDoc, with: r)
        XCTAssertEqual(text, lfText)
        XCTAssertEqual(report, lfReport)
        XCTAssertEqual(out.pages[0].lines.map(\.text), Pipeline.redactPages(lfDoc, matching: lfText, with: r).pages[0].lines.map(\.text))
    }

    /// A CRLF page whose hit stays inside one line keeps its `lines`: each is a whole line of
    /// `text`. Before CHE-806 the page was one line holding both CRLFs, the lookbehind never
    /// matched and the hex was printed in `text` and in that line.
    func testCRLFPDFPageKeepsItsLinesForAOneLineHit() throws {
        let r = try redaction([["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#]])
        let doc = crlfDocument("after-marker\r\n\(Self.hex)\r\nnext")
        let (text, report) = Pipeline.redactRows(document: doc, with: r)
        XCTAssertEqual(text, "--- page 1 ---\nafter-marker\n[AFTER]\nnext")
        XCTAssertEqual(report.counts["AFTER"], 1)
        let out = Pipeline.redactPages(doc, matching: text, with: r)
        XCTAssertEqual(out.pages[0].lines.map(\.text), ["after-marker", "[AFTER]", "next"])
        XCTAssertEqual(out.pages[0].lines.map(\.bbox), doc.pages[0].lines.map(\.bbox))
    }

    // MARK: - RTF binary data (CHE-843)

    /// An RTF `\binN` with a CRLF in its data: the fold keeps N true to the data, so the RTF
    /// views do not skip past it into the escaped key after it (`\'41` is `A`).
    func testRTFBinaryDataWithCRLFKeepsTheKeyAfterItMasked() {
        let tail = "KIAIOSF" + "ODNN7EXAMPLE"
        let raw = "{\\rtf1 x \\bin6 ab\r\ncd\\'41\(tail)\\par}\r\n"
        let read = Pipeline.readText(raw, redaction: .redact(Redactor()), markup: .rtf)
        XCTAssertFalse(read.text.contains(tail), read.text)
        XCTAssertEqual(read.report.counts["AWS_KEY"], 1, read.text)
    }

    /// The same through a file named `.rtf`, so the name picks the RTF reading.
    func testRTFFileWithCRLFInBinaryDataKeepsTheKeyMasked() throws {
        let tail = "KIAIOSF" + "ODNN7EXAMPLE"
        let url = tmp.appendingPathComponent("notes.rtf")
        try "{\\rtf1 x \\bin6 ab\r\ncd\\'41\(tail)\\par}\r\n".write(to: url, atomically: true, encoding: .utf8)
        guard case .text(let read) = try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
            return XCTFail("notes.rtf did not dispatch to the text reader")
        }
        XCTAssertFalse(read.text.contains(tail), read.text)
    }
}
