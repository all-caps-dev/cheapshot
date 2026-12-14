// Swift. Tests for the first failures of `cheapshot mask`: a missing file, a PDF handed to it,
// and an image it cannot decode. Items 1, 2 and 3 under "Not covered" in
// docs/analysis/test-gaps-cli-options.md: each asserts the exit code and the message, which no
// other test pinned. Fixtures are written here, synthetic, and never need Vision.
import XCTest
import CoreGraphics
@testable import CheapshotCLI

final class MaskFailureMessageTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-mask-fail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Runs the CLI with every side effect (ledger, allow file, scratch copies) kept in tmp.
    func run(_ args: [String]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let env = ["CHEAPSHOT_HOME": tmp.path, "TMPDIR": tmp.path]
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: env, home: tmp.path, isInteractive: false)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func testMaskMissingFileExits1WithNoSuchFile() async {
        let missing = tmp.appendingPathComponent("does-not-exist.png").path
        let r = await run(["mask", missing])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: no such file \(missing)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskPDFExits1WithNotAnImageMessage() async throws {
        // The PDF guard is by extension and runs before any decode, so a minimal synthetic
        // PDF-shaped file is enough to reach the branch.
        let pdf = tmp.appendingPathComponent("document.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdf)
        let r = await run(["mask", pdf.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(pdf.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskRefusesImageNamedLinkToPDF() async throws {
        // `shot.png -> document.pdf`: the link's own name says image, the target's says PDF. The
        // guard goes by the name the link resolves to. A PDF with no `.pdf` name anywhere is
        // refused by its bytes instead (CHE-802, the tests below).
        let pdf = tmp.appendingPathComponent("document.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdf)
        let link = tmp.appendingPathComponent("shot.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: pdf)
        let r = await run(["mask", link.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(link.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskRefusesLinkChainEndingInPDF() async throws {
        // `a.png -> sub/b.jpg -> ../document.pdf`: every link in the chain is followed, and a
        // relative target resolves against its own link's folder.
        let pdf = tmp.appendingPathComponent("document.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdf)
        let sub = tmp.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let mid = sub.appendingPathComponent("b.jpg")
        try FileManager.default.createSymbolicLink(atPath: mid.path, withDestinationPath: "../document.pdf")
        let link = tmp.appendingPathComponent("a.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: mid)
        let r = await run(["mask", link.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(link.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    /// A one-page PDF drawn with Core Graphics, so ImageIO sniffs it as com.adobe.pdf by its
    /// bytes. Written under a name chosen by the test, which need not say PDF.
    func writeRealPDF(to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw XCTSkip("Core Graphics could not make a PDF context")
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 10, y: 10, width: 50, height: 20))
        ctx.endPDFPage()
        ctx.closePDF()
        try (data as Data).write(to: url)
    }

    func testMaskRefusesPDFRenamedToPNGByContent() async throws {
        // CHE-802: a PDF with no `.pdf` name anywhere (renamed to shot.png). The name guard
        // cannot see it; ImageIO's content sniff can, so mask refuses it as a PDF before decode.
        let renamed = tmp.appendingPathComponent("shot.png")
        try writeRealPDF(to: renamed)
        let r = await run(["mask", renamed.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(renamed.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskRefusesHardlinkToPDFByContent() async throws {
        // CHE-802: a hardlink is not a symlink, so no link chain names the PDF: `shot.png` and
        // `document.pdf` are the same file under two names. The content sniff still refuses it.
        let pdf = tmp.appendingPathComponent("document.pdf")
        try writeRealPDF(to: pdf)
        let hard = tmp.appendingPathComponent("shot.png")
        try FileManager.default.linkItem(at: pdf, to: hard)
        let r = await run(["mask", hard.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(hard.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskRefusesLinkToExtensionlessPDFByContent() async throws {
        // CHE-802: `shot.png -> blobs/3f9a1c`, where the target has no extension at all. Neither
        // name says PDF; the bytes do.
        let blobs = tmp.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        let blob = blobs.appendingPathComponent("3f9a1c")
        try writeRealPDF(to: blob)
        let link = tmp.appendingPathComponent("shot.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: blob)
        let r = await run(["mask", link.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(link.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskStillRefusesPDFNamedLinkToImage() async throws {
        // The link's own `.pdf` name is still refused, as before: either name saying PDF is enough.
        let png = tmp.appendingPathComponent("real.png")
        try Data("this is text, not a PNG\n".utf8).write(to: png)
        let link = tmp.appendingPathComponent("named.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: png)
        let r = await run(["mask", link.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: mask works on images, not PDFs: \(link.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskLinkToNonPDFIsNotRefusedAsPDF() async throws {
        // Control: a link to an image-named file passes the PDF guard and fails later, at decode,
        // so the guard does not treat every link as a PDF.
        let bogus = tmp.appendingPathComponent("not-really.png")
        try Data("this is text, not a PNG\n".utf8).write(to: bogus)
        let link = tmp.appendingPathComponent("shot.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: bogus)
        let r = await run(["mask", link.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: cannot read image \(link.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }

    func testMaskUndecodableImageExits1WithCannotReadImage() async throws {
        // A text file with an image extension: the file exists, is not a PDF, and does not decode.
        let bogus = tmp.appendingPathComponent("not-really.png")
        try Data("this is text, not a PNG\n".utf8).write(to: bogus)
        let r = await run(["mask", bogus.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.err, "cheapshot: cannot read image \(bogus.path)\n")
        XCTAssertEqual(r.out, "", "a failure must not claim a masked copy")
    }
}
