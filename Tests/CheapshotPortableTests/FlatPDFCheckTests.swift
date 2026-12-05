// Swift. Tests for FlatPDFCheck (CHE-55, CS-23b): the allowlist check every flat PDF passes
// before it is published. Foundation only, so the suite runs on Windows; one PDFKit size check is
// macOS only.
//
// Fixtures are the writer's own output, edited byte by byte to plant one thing the check must
// catch (mutation P5 from the CLI parity plan, section 7.2: "add an Info dictionary").
import Foundation
import XCTest
@testable import CheapshotPortable
#if canImport(PDFKit)
import PDFKit
#endif

final class FlatPDFCheckTests: XCTestCase {
    typealias V = FlatPDFCheck.Violation

    static var black: Data { FlatPDFWriterTests.blackJPEG }
    static var white: Data { FlatPDFWriterTests.whiteJPEG }

    static func onePage(_ w: Double = 612, _ h: Double = 792) throws -> Data {
        try FlatPDFWriter.write(pages: [(jpeg: black, widthPt: w, heightPt: h)])
    }

    /// The writer's output with `old` replaced by `new` once. Fails the test if `old` is missing.
    static func edit(_ pdf: Data, _ old: String, _ new: String,
                     file: StaticString = #filePath, line: UInt = #line) -> Data {
        let hay = [UInt8](pdf), needle = Array(old.utf8)
        guard let at = (0...(hay.count - needle.count)).first(where: { hay[$0..<$0 + needle.count].elementsEqual(needle) }) else {
            XCTFail("fixture lacks \(old)", file: file, line: line)
            return pdf
        }
        var out = hay
        out.replaceSubrange(at..<at + needle.count, with: Array(new.utf8))
        return Data(out)
    }

    /// The writer's output with extra objects inserted before the xref table (offsets are not
    /// fixed: the check does not read the xref, so they do not matter here).
    static func inserting(_ objects: String, into pdf: Data) -> Data {
        edit(pdf, "xref\n", objects + "xref\n")
    }

    // MARK: - Writer output passes

    func testWriterOutputPasses() throws {
        XCTAssertEqual(FlatPDFCheck.check(try FlatPDFWriter.write(pages: FlatPDFWriterTests.fixedPages)), [])
        XCTAssertEqual(FlatPDFCheck.check(try Self.onePage()), [])
        let grey = try FlatPDFWriter.write(pages: [(jpeg: FlatPDFWriterTests.grayJPEG, widthPt: 10, heightPt: 10)])
        XCTAssertEqual(FlatPDFCheck.check(grey), [])
    }

    func testCheckedInFixturePasses() throws {
        // The same bytes FlatPDFWriterTests compares against, read from the Golden resources.
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
            .appendingPathComponent(FlatPDFWriterTests.fixturePath)
        XCTAssertEqual(FlatPDFCheck.check(try Data(contentsOf: url)), [])
    }

    func testNotPDF() {
        XCTAssertEqual(FlatPDFCheck.check(Data()), [.notPDF])
        XCTAssertEqual(FlatPDFCheck.check(Data("hello".utf8)), [.notPDF])
        XCTAssertEqual(FlatPDFCheck.check(Self.black), [.notPDF])
    }

    // MARK: - Page-size table (US Letter, A4, landscape)

    func testPageSizeTablePasses() throws {
        let sizes: [(String, Double, Double)] = [
            ("US Letter", 612, 792), ("US Letter landscape", 792, 612),
            ("A4", 595.276, 841.89), ("A4 landscape", 841.89, 595.276),
            ("US Legal", 612, 1008), ("smallest", 3, 3), ("largest", 14_400, 14_400),
        ]
        for (name, w, h) in sizes {
            XCTAssertEqual(FlatPDFCheck.check(try Self.onePage(w, h)), [], name)
        }
    }

    func testMediaBoxOutsideRangeIsCaught() throws {
        let pdf = try Self.onePage()
        for box in ["0 0 612 0", "0 0 99999 792", "0 0 612", "0 0 612 792 1", "0 0 -612 792",
                    "0 0 2.5 792", "0 0 /Six 792", "1 0 612 792"] {
            let bad = Self.edit(pdf, "/MediaBox [0 0 612 792]", "/MediaBox [\(box)]")
            XCTAssertTrue(FlatPDFCheck.check(bad).contains(.badMediaBox), box)
        }
    }

    func testPageWithoutMediaBoxIsCaught() throws {
        let bad = Self.edit(try Self.onePage(), "/MediaBox [0 0 612 792] ", "")
        XCTAssertTrue(FlatPDFCheck.check(bad).contains(.badMediaBox))
    }

    #if canImport(PDFKit)
    func testPDFKitReadsTheTableSizes() throws {
        for (w, h) in [(612.0, 792.0), (792.0, 612.0), (595.276, 841.89), (841.89, 595.276)] {
            let doc = try XCTUnwrap(PDFDocument(data: try Self.onePage(w, h)))
            let box = try XCTUnwrap(doc.page(at: 0)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width, w, accuracy: 0.001)
            XCTAssertEqual(box.height, h, accuracy: 0.001)
        }
    }
    #endif

    // MARK: - Forbidden names

    /// Mutation P5: an Info dictionary in the trailer.
    func testInfoDictionaryIsCaught() throws {
        let pdf = try Self.onePage()
        let info = Self.inserting("6 0 obj\n<< /Producer (canary) >>\nendobj\n", into:
            Self.edit(pdf, "/Root 1 0 R >>", "/Root 1 0 R /Info 6 0 R >>"))
        // The (canary) literal string is refused as well (the walk stops there).
        XCTAssertTrue(FlatPDFCheck.check(info).contains(.forbiddenName("Info")))
    }

    func testEveryForbiddenNameIsCaught() throws {
        let pdf = try Self.onePage()
        XCTAssertEqual(FlatPDFCheck.forbiddenNames,
                       ["Info", "Metadata", "Annots", "AcroForm", "EmbeddedFiles", "JavaScript", "OpenAction", "Font", "AA", "Encrypt",
                        "Outlines", "A", "URI", "Launch", "ID"])
        for name in FlatPDFCheck.forbiddenNames {
            let bad = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /\(name) 2 0 R")
            XCTAssertEqual(FlatPDFCheck.check(bad), [.forbiddenName(name)], name)
        }
    }

    func testHexEscapedNamesAreDecoded() throws {
        let pdf = try Self.onePage()
        for (escaped, name) in [("I#6efo", "Info"), ("#4aavaScript", "JavaScript"), ("#41#41", "AA"),
                                ("Open#41ction", "OpenAction"), ("F#6fnt", "Font")] {
            let bad = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /\(escaped) 2 0 R")
            XCTAssertEqual(FlatPDFCheck.check(bad), [.forbiddenName(name)], escaped)
        }
    }

    func testBrokenHexEscapeIsCaught() throws {
        let pdf = try Self.onePage()
        // #00 would decode to NUL, so /Info#00 would not match /Info: refused as broken.
        for escaped in ["Inf#6", "Inf#zz", "#", "Info#00"] {
            let bad = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /\(escaped) 2 0 R")
            XCTAssertTrue(FlatPDFCheck.check(bad).contains(.malformedName), escaped)
        }
    }

    func testNamesAreMatchedWhole() throws {
        // A longer name that starts with a forbidden one is not that name.
        let bad = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type /Catalog /AAA 2 0 R /Fonts 2 0 R")
        XCTAssertEqual(FlatPDFCheck.check(bad), [])
    }

    func testForbiddenNameInsideAStringOrCommentIsStillCaught() throws {
        // Fail closed: the scan covers every byte outside image data, strings and comments too.
        let pdf = try Self.onePage()
        let inString = Self.inserting("6 0 obj\n(/JavaScript)\nendobj\n", into: pdf)
        // A literal string is refused by itself too; the name inside it is still named.
        XCTAssertEqual(Set(FlatPDFCheck.check(inString)), [.malformedString, .forbiddenName("JavaScript")])
        let inComment = Self.edit(pdf, "xref\n", "% /Metadata\nxref\n")
        XCTAssertEqual(FlatPDFCheck.check(inComment), [.forbiddenName("Metadata")])
    }

    func testForbiddenNameInAnUnfilteredStreamIsCaught() throws {
        let pdf = try Self.onePage()
        let content = "q 612 0 0 792 0 0 cm /Im1 Do Q\n"
        let planted = "/Font Tf q 612 0 0 792 0 0 cm /Im1 Do Q\n"
        var bad = Self.edit(pdf, "/Length \(content.utf8.count) >>", "/Length \(planted.utf8.count) >>")
        bad = Self.edit(bad, content, planted)
        XCTAssertEqual(FlatPDFCheck.check(bad), [.forbiddenName("Font")])
    }

    /// The writer's output with raw bytes inserted before the xref table.
    static func insertingBytes(_ bytes: [UInt8], into pdf: Data) -> Data {
        // Before the xref table's own line. The last "xref\n" is the end of "startxref\n", which
        // split that keyword; the check reads the tail since CHE-416, so that now matters.
        let hay = [UInt8](pdf), needle = Array("\nxref\n".utf8)
        let at = (0...(hay.count - needle.count)).first { hay[$0..<$0 + needle.count].elementsEqual(needle) }! + 1
        var out = hay
        out.insert(contentsOf: bytes, at: at)
        return Data(out)
    }

    /// A DCT image XObject (object 6) holding `body` as its stream data.
    static func imageObject(_ body: [UInt8]) -> [UInt8] {
        Array(("6 0 obj\n<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray "
               + "/BitsPerComponent 8 /Filter /DCTDecode /Length \(body.count) >>\nstream\n").utf8)
            + body + Array("\nendstream\nendobj\n".utf8)
    }

    func testNameBytesInsideImageDataAreSkipped() throws {
        // JPEG entropy data is binary and may hold "/Info" by chance: a DCT image body is not
        // scanned. The same body declared as an unfiltered stream is scanned and flagged.
        // Since CHE-416 the body must be a JPEG MetadataScrubJPEG accepts; the text is its scan data.
        let body = Self.minimalJPEG(scan: Array(" /Info/JavaScript ".utf8))
        XCTAssertEqual(FlatPDFCheck.check(Self.insertingBytes(Self.imageObject(body), into: try Self.onePage())), [])

        let plain = Array("6 0 obj\n<< /Length \(body.count) >>\nstream\n".utf8) + body + Array("\nendstream\nendobj\n".utf8)
        XCTAssertEqual(FlatPDFCheck.check(Self.insertingBytes(plain, into: try Self.onePage())),
                       [.forbiddenName("Info"), .forbiddenName("JavaScript")])
    }

    /// The smallest JPEG MetadataScrubJPEG accepts, one 1x1 grey component: SOI, DQT, SOF0, DHT,
    /// SOS, `scan` as entropy data (no FF bytes), EOI. `head` goes straight after SOI.
    static func minimalJPEG(head: [UInt8] = [], scan: [UInt8] = [0x12, 0x34]) -> [UInt8] {
        let dqt: [UInt8] = [0xFF, 0xDB, 0x00, 0x43, 0x00] + [UInt8](repeating: 1, count: 64)
        let sof: [UInt8] = [0xFF, 0xC0, 0x00, 0x0B, 8, 0, 1, 0, 1, 1, 1, 0x11, 0]
        let dht: [UInt8] = [0xFF, 0xC4, 0x00, 0x14, 0x00, 1] + [UInt8](repeating: 0, count: 15) + [0x00]
        let sos: [UInt8] = [0xFF, 0xDA, 0x00, 0x08, 1, 1, 0x00, 0, 63, 0]
        return [0xFF, 0xD8] + head + dqt + sof + dht + sos + scan + [0xFF, 0xD9]
    }

    // CHE-416 (review R3): FF D8 ... FF D9 alone no longer buys a skip. The body must pass
    // MetadataScrubJPEG.check with no ICC profile kept, so an Exif APP1, a comment or an ICC APP2
    // inside it is badImageData and the body is name-scanned.
    func testImageBodyMustBeAJPEGWithNoMetadata() throws {
        let pdf = try Self.onePage()
        XCTAssertEqual(FlatPDFCheck.check(Self.insertingBytes(Self.imageObject(Self.minimalJPEG()), into: pdf)), [])
        func seg(_ m: UInt8, _ p: [UInt8]) -> [UInt8] { [0xFF, m, UInt8((p.count + 2) >> 8), UInt8((p.count + 2) & 0xFF)] + p }
        var profile = [UInt8](repeating: 0x41, count: 132)
        profile.replaceSubrange(0..<4, with: [0, 0, 0, 132])
        profile.replaceSubrange(36..<40, with: Array("acsp".utf8))
        let bodies: [(String, [UInt8])] = [
            ("review R3: APP1 Exif between FF D8 and FF D9", [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x08] + Array("Exif".utf8) + [0, 0, 0xFF, 0xD9]),
            ("Exif APP1 in a whole JPEG", Self.minimalJPEG(head: seg(0xE1, Array("Exif".utf8) + [0, 0] + Array("owner".utf8)))),
            ("comment in a whole JPEG", Self.minimalJPEG(head: seg(0xFE, Array("owner".utf8)))),
            ("one whole ICC profile", Self.minimalJPEG(head: seg(0xE2, Array("ICC_PROFILE".utf8) + [0, 1, 1] + profile))),
        ]
        XCTAssertEqual(MetadataScrubJPEG.check(Data(bodies[3].1)), [], "plain check keeps the profile")
        for (label, body) in bodies {
            XCTAssertTrue(FlatPDFCheck.check(Self.insertingBytes(Self.imageObject(body), into: pdf)).contains(.badImageData), label)
        }
    }

    func testImageBodyThatIsNotAJPEGIsScanned() throws {
        // An image dictionary alone does not buy a skip: the body must start FF D8 and end FF D9,
        // or it is flagged and name-scanned like any other byte.
        for body in [Array("abc /Info".utf8), [0xFF, 0xD8] + Array(" /Info ".utf8), Array(" /Info ".utf8) + [0xFF, 0xD9]] {
            let found = FlatPDFCheck.check(Self.insertingBytes(Self.imageObject(body), into: try Self.onePage()))
            XCTAssertTrue(found.contains(.badImageData), "\(body)")
            XCTAssertTrue(found.contains(.forbiddenName("Info")), "\(body)")
        }
    }

    func testSecondStreamInOneObjectIsCaught() throws {
        // One stream per object. A second "stream" would reuse the first one's dictionary (and its
        // image skip), so it stops the walk instead.
        let jpeg: [UInt8] = [0xFF, 0xD8, 0x20, 0xFF, 0xD9]
        let two = Array(Self.imageObject(jpeg).dropLast("endobj\n".utf8.count))
            + Array("stream\n".utf8) + jpeg + Array("\nendstream\nendobj\n".utf8)
        XCTAssertTrue(FlatPDFCheck.check(Self.insertingBytes(two, into: try Self.onePage())).contains(.badStreamLength))
    }

    func testNameScanAfterABadLengthIsLinear() throws {
        // After a bad length the rest of the file is name-scanned whole; a slash-dense tail (about
        // one JPEG byte in 256 is "/") must not make the scan quadratic. 1 MiB of slashes.
        let tail = Array(repeating: UInt8(0x2F), count: 1 << 20)
        let bad = Array("6 0 obj\n<< /Length 99999999 >>\nstream\n".utf8) + tail
        let start = Date()
        XCTAssertTrue(FlatPDFCheck.check(Self.insertingBytes(bad, into: try Self.onePage())).contains(.badStreamLength))
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testIndirectTypeIsCaught() throws {
        // /Type must be a direct name the check can read; a reference could point at anything.
        let pdf = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type 7 0 R")
        XCTAssertTrue(FlatPDFCheck.check(pdf).contains(.disallowedType("?")))
        let sub = Self.edit(try Self.onePage(), "/Subtype /Image", "/Subtype 7 0 R")
        XCTAssertTrue(FlatPDFCheck.check(sub).contains(.disallowedSubtype("?")))
    }

    func testPageWithoutEndobjIsStillChecked() throws {
        // The media box check runs when the next object starts or the file ends, not only at endobj.
        var pdf = Self.edit(try Self.onePage(), "/MediaBox [0 0 612 792]", "/MediaBox [0 0 99999 792]")
        pdf = Self.edit(pdf, "/Contents 4 0 R >>\nendobj\n", "/Contents 4 0 R >>\n")
        XCTAssertTrue(FlatPDFCheck.check(pdf).contains(.badMediaBox))
    }

    // MARK: - Object types and streams

    func testObjectStreamIsRefused() throws {
        let objstm = "6 0 obj\n<< /Type /ObjStm /N 1 /First 4 /Length 3 >>\nstream\nabc\nendstream\nendobj\n"
        XCTAssertTrue(FlatPDFCheck.check(Self.inserting(objstm, into: try Self.onePage())).contains(.objectStream))
        // Escaped, and as a bare name anywhere.
        let escaped = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type /Catalog /Obj#53tm 2 0 R")
        XCTAssertEqual(FlatPDFCheck.check(escaped), [.objectStream])
    }

    func testTypeOutsideTheWritersListIsCaught() throws {
        let pdf = try Self.onePage()
        XCTAssertEqual(FlatPDFCheck.allowedTypes, ["Catalog", "Pages", "Page", "XObject"])
        for type in ["Annot", "XRef", "Action", "Filespec"] {
            let bad = Self.inserting("6 0 obj\n<< /Type /\(type) >>\nendobj\n", into: pdf)
            XCTAssertEqual(FlatPDFCheck.check(bad), [.disallowedType(type)], type)
        }
        // /Outlines is a forbidden name too (CHE-416), so it is named twice.
        let outlines = Self.inserting("6 0 obj\n<< /Type /Outlines >>\nendobj\n", into: pdf)
        XCTAssertEqual(FlatPDFCheck.check(outlines), [.disallowedType("Outlines"), .forbiddenName("Outlines")])
        let escaped = Self.inserting("6 0 obj\n<< /Type /Ann#6ft >>\nendobj\n", into: pdf)
        XCTAssertEqual(FlatPDFCheck.check(escaped), [.disallowedType("Annot")])
    }

    func testSubtypeOtherThanImageIsCaught() throws {
        let bad = Self.edit(try Self.onePage(), "/Subtype /Image", "/Subtype /Form")
        XCTAssertTrue(FlatPDFCheck.check(bad).contains(.disallowedSubtype("Form")))
    }

    func testFilterOtherThanDCTOnImageIsCaught() throws {
        let pdf = try Self.onePage()
        // A compressed content stream could hold anything: refused.
        let content = "q 612 0 0 792 0 0 cm /Im1 Do Q\n"
        let flate = Self.edit(pdf, "/Length \(content.utf8.count) >>", "/Filter /FlateDecode /Length \(content.utf8.count) >>")
        XCTAssertTrue(FlatPDFCheck.check(flate).contains(.filteredStream))
        // A filter chain on the image is refused too, even with DCTDecode in it.
        let chain = Self.edit(pdf, "/Filter /DCTDecode", "/Filter [/FlateDecode /DCTDecode]")
        XCTAssertTrue(FlatPDFCheck.check(chain).contains(.filteredStream))
        // DCTDecode on a stream that is not an image XObject is not skipped: refused.
        let dctContent = Self.edit(pdf, "/Length \(content.utf8.count) >>", "/Filter /DCTDecode /Length \(content.utf8.count) >>")
        XCTAssertTrue(FlatPDFCheck.check(dctContent).contains(.filteredStream))
        // A filter for an external file (/FFilter) is refused too.
        let ffilter = Self.edit(pdf, "/Length \(content.utf8.count) >>", "/FFilter /FlateDecode /Length \(content.utf8.count) >>")
        XCTAssertTrue(FlatPDFCheck.check(ffilter).contains(.filteredStream))
    }

    func testStringsThatCouldHideObjectsAreCaught() throws {
        // A literal string (closed or not) or an unclosed < could hide objects from the
        // structure walk, so a compressed stream after it would go unflagged: refused instead.
        let pdf = try Self.onePage()
        let literal = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X (")
        XCTAssertTrue(FlatPDFCheck.check(literal).contains(.malformedString))
        let hex = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X <00")
        XCTAssertTrue(FlatPDFCheck.check(hex).contains(.malformedString))
        // A hex string holds only hex digits and white space.
        let notHex = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X <0g>")
        XCTAssertTrue(FlatPDFCheck.check(notHex).contains(.malformedString))
        // A closed literal string is refused too: it may span whole objects. Here it hides a
        // compressed stream, closed by a ) byte inside that stream's body.
        let closed = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X (a (b) \\) c)")
        XCTAssertTrue(FlatPDFCheck.check(closed).contains(.malformedString))
        let spanning = Self.inserting("7 0 obj ( endobj\n8 0 obj << /Filter /FlateDecode /Length 5 >> stream\nxx)xx\nendstream\nendobj\n", into: pdf)
        XCTAssertTrue(FlatPDFCheck.check(spanning).contains(.malformedString))
        // A well-formed hex string still passes.
        let fine = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /Y <0A b1>")
        XCTAssertEqual(FlatPDFCheck.check(fine), [])
    }

    func testInlineImageInContentStreamIsCaught() throws {
        // BI ... ID ... EI would draw pixels from the content stream itself, filter and all.
        let pdf = try Self.onePage()
        let content = "q 612 0 0 792 0 0 cm /Im1 Do Q\n"
        let inline = "q BI /W 1 /H 1 /CS /G /BPC 8 /F /Fl ID xx EI Q\n"
        var bad = Self.edit(pdf, "/Length \(content.utf8.count) >>", "/Length \(inline.utf8.count) >>")
        bad = Self.edit(bad, content, inline)
        XCTAssertEqual(FlatPDFCheck.check(bad), [.inlineImage])
        // A literal string holding % would comment out the rest of the line for a naive
        // tokenizer, hiding BI from it: any literal or broken string in a content stream is
        // refused. A well-formed hex string such as <41> passes, since it holds only hex digits
        // and whitespace and cannot hide a % or BI.
        let hidden = "q (%) BI /W 1 /H 1 /CS /G /BPC 8 /F /Fl ID xx EI Q\n"
        var masked = Self.edit(pdf, "/Length \(content.utf8.count) >>", "/Length \(hidden.utf8.count) >>")
        masked = Self.edit(masked, content, hidden)
        XCTAssertEqual(FlatPDFCheck.check(masked), [.malformedString])
    }

    func testEncryptIsForbidden() throws {
        // An encrypted file's strings and streams are ciphertext the name scan cannot read.
        let pdf = try Self.onePage()
        let bad = Self.edit(pdf, "/Root 1 0 R", "/Root 1 0 R /Encrypt 9 0 R")
        XCTAssertEqual(FlatPDFCheck.check(bad), [.forbiddenName("Encrypt")])
    }

    func testNestedDictionaryCannotPoseAsTheImage() throws {
        // Only the object's own top-level entries count. An image dictionary nested under
        // another key does not make the stream an image, so its body is name-scanned.
        let body: [UInt8] = [0xFF, 0xD8] + Array(" /Info ".utf8) + [0xFF, 0xD9]
        let nested = Array(("6 0 obj\n<< /X << /Type /XObject /Subtype /Image /Filter /DCTDecode >> "
                            + "/Length \(body.count) >>\nstream\n").utf8) + body + Array("\nendstream\nendobj\n".utf8)
        XCTAssertTrue(FlatPDFCheck.check(Self.insertingBytes(nested, into: try Self.onePage())).contains(.forbiddenName("Info")))
        // A /Length inside a nested dictionary is not the stream's length.
        let length = Array("6 0 obj\n<< /X << /Length 3 >> >>\nstream\nabc\nendstream\nendobj\n".utf8)
        XCTAssertTrue(FlatPDFCheck.check(Self.insertingBytes(length, into: try Self.onePage())).contains(.badStreamLength))
        // A page whose only /MediaBox sits in a nested dictionary has none.
        var page = Self.edit(try Self.onePage(), "/MediaBox [0 0 612 792] ", "")
        page = Self.edit(page, "/Resources << ", "/Resources << /MediaBox [0 0 612 792] ")
        XCTAssertTrue(FlatPDFCheck.check(page).contains(.badMediaBox))
    }

    // CHE-416 (review R5): an outline item has no /Type, so the type list never sees it, and its
    // /A action dictionary can open a URI or launch a file. The keys are forbidden names now.
    func testOutlineActionIsCaught() throws {
        let pdf = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type /Catalog /Outlines 6 0 R")
        for (action, name) in [("/S /URI /URI <687474703a2f2f782e6578616d706c65>", "URI"), ("/S /Launch /F <612E657865>", "Launch")] {
            let bad = Self.inserting("6 0 obj\n<< /First 7 0 R /Last 7 0 R /Count 1 >>\nendobj\n"
                                     + "7 0 obj\n<< /Title <41> /Parent 6 0 R /A << \(action) >> >>\nendobj\n", into: pdf)
            let found = FlatPDFCheck.check(bad)
            for v in [V.forbiddenName("Outlines"), .forbiddenName("A"), .forbiddenName(name)] {
                XCTAssertTrue(found.contains(v), "\(name): \(v) missing from \(found)")
            }
        }
    }

    // CHE-416 (review R4): a hex string is decoded and its bytes name-scanned, so a forbidden name
    // spelled in hex is caught; and the trailer /ID the writer never writes is a forbidden name.
    func testHexStringsAreNameScanned() throws {
        let pdf = try Self.onePage()
        for (hex, v) in [("<2F496E666F>", V.forbiddenName("Info")), ("<2f 49 6e\n66 6f>", .forbiddenName("Info")),
                         ("<2F4A617661536372697074>", .forbiddenName("JavaScript")), ("<2F4F626A53746D>", .objectStream),
                         ("<3C32463439364536363646 3E>", .forbiddenName("Info"))] {   // the hex of "<2F496E666F>"
            let bad = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X \(hex)")
            XCTAssertEqual(FlatPDFCheck.check(bad), [v], hex)
        }
        // A broken hex string still stops the walk, before the page, as any broken string does.
        let broken = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X <2F49#6E666F>")
        XCTAssertEqual(FlatPDFCheck.check(broken), [.malformedString, .incomplete])
        let id = Self.edit(pdf, "/Root 1 0 R >>", "/Root 1 0 R /ID [<0A0B> <0A0B>] >>")
        XCTAssertEqual(FlatPDFCheck.check(id), [.forbiddenName("ID")])
        // A name split across a hex string and the bytes after it is not read as one name.
        let split = Self.edit(pdf, "/Type /Catalog", "/Type /Catalog /X <2F496E> /Y 1")
        XCTAssertEqual(FlatPDFCheck.check(split), [])
    }

    // CHE-416 (review R7): only the first dictionary was read, so a second sibling dictionary
    // declaring a filter was never seen and the stream passed as plain. A stream object is now
    // exactly one dictionary; anything else is treated as filtered.
    func testStreamWithASecondDictionaryIsFiltered() throws {
        let pdf = try Self.onePage()
        for head in ["<< /Length 4 >> << /Filter /FlateDecode >>", "<< /Length 4 >> /Filter /FlateDecode",
                     "/Filter /FlateDecode << /Length 4 >>"] {
            let bad = Self.inserting("6 0 obj\n\(head)\nstream\nxyzw\nendstream\nendobj\n", into: pdf)
            XCTAssertEqual(FlatPDFCheck.check(bad), [.filteredStream], head)
        }
        let one = Self.inserting("6 0 obj\n<< /Length 4 >>\nstream\nxyzw\nendstream\nendobj\n", into: pdf)
        XCTAssertEqual(FlatPDFCheck.check(one), [])
    }

    // CHE-416 (review R2): only an object's own top-level /Type counts toward "has a catalog and a
    // page", so a /Type /Page nested in the catalog cannot stand in for the real page.
    func testNestedTypeDoesNotCountAsThePage() throws {
        var pdf = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type /Catalog /X << /Type /Page >>")
        XCTAssertEqual(FlatPDFCheck.check(pdf), [])
        pdf = Self.edit(pdf, "/Type /Page /", "/Type /Pages /")
        XCTAssertEqual(FlatPDFCheck.check(pdf), [.incomplete])
        let catalog = Self.edit(try Self.onePage(), "/Type /Catalog", "/Type /Pages /X << /Type /Catalog >>")
        XCTAssertEqual(FlatPDFCheck.check(catalog), [.incomplete])
    }

    // CHE-416 (review R1): %%EOF alone is not an end. The file must end with xref, then trailer,
    // then startxref and one number, then %%EOF.
    func testFileWithoutXrefOrTrailerIsIncomplete() throws {
        let pdf = try Self.onePage()
        let noTail = Data(pdf.prefix(Self.offset(of: "xref\n", in: pdf))) + Data("%%EOF\n".utf8)
        XCTAssertEqual(FlatPDFCheck.check(noTail), [.incomplete])
        for (old, new) in [("trailer\n", ""), ("startxref\n", ""), ("xref\n0 ", "0 "), ("%%EOF", "9 0 obj\n%%EOF"),
                           ("%%EOF", "trailer\n%%EOF")] {
            XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, old, new)), [.incomplete], "\(old) -> \(new)")
        }
        // An incremental update's second tail is still a tail.
        let update = Self.edit(pdf, "%%EOF\n", "%%EOF\nxref\n0 1\n0000000000 65535 f \ntrailer\n<< /Size 9 /Root 1 0 R >>\nstartxref\n9\n%%EOF\n")
        XCTAssertEqual(FlatPDFCheck.check(update), [])
    }

    func testIncompleteFileIsCaught() throws {
        // A header alone, or a file cut before its end marker, is not a finished PDF.
        XCTAssertEqual(FlatPDFCheck.check(Data("%PDF-1.4\n".utf8)), [.incomplete])
        let pdf = try Self.onePage()
        XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "%%EOF\n", "")), [.incomplete])
        let beforeXref = Data(pdf.prefix(Self.offset(of: "xref\n", in: pdf)))
        XCTAssertTrue(FlatPDFCheck.check(beforeXref).contains(.incomplete))
        // No catalog, or no page.
        XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "/Type /Catalog", "/Type /Pages")), [.incomplete])
        XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "/Type /Page /", "/Type /Pages /")), [.incomplete])
        // A /Type in the trailer dictionary is not an object's own type (pre-push review): a
        // file whose only page or catalog is spelled there is still missing it.
        let noPage = Self.edit(pdf, "/Type /Page /", "/Type /Pages /")
        XCTAssertTrue(FlatPDFCheck.check(Self.edit(noPage, "trailer\n<<", "trailer\n<< /Type /Page /MediaBox [0 0 612 792]"))
                        .contains(.incomplete))
        let noCatalog = Self.edit(pdf, "/Type /Catalog", "/Type /Pages")
        XCTAssertTrue(FlatPDFCheck.check(Self.edit(noCatalog, "trailer\n<<", "trailer\n<< /Type /Catalog"))
                        .contains(.incomplete))
        // Nor does a page dictionary inside an array, or one after another token (bot review):
        // only an object that is exactly one dictionary has its own /Type. A stray "endstream"
        // word after a non-stream dictionary does not count either (second review).
        for object in ["6 0 obj\n[ << /Type /Page /MediaBox [0 0 100 100] >> ]\nendobj\n",
                       "6 0 obj\n5 << /Type /Page /MediaBox [0 0 100 100] >>\nendobj\n",
                       "6 0 obj\n<< /Type /Page /MediaBox [0 0 100 100] >>\nendstream\nendobj\n"] {
            XCTAssertTrue(FlatPDFCheck.check(Self.inserting(object, into: noPage)).contains(.incomplete), object)
        }
        // The end marker may be followed by one end-of-line.
        XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "%%EOF\n", "%%EOF\r\n")), [])
        XCTAssertEqual(FlatPDFCheck.check(Self.edit(pdf, "%%EOF\n", "%%EOF")), [])
    }

    static func offset(of needle: String, in pdf: Data) -> Int {
        let hay = [UInt8](pdf), n = Array(needle.utf8)
        return (0...(hay.count - n.count)).first { hay[$0..<$0 + n.count].elementsEqual(n) }!
    }

    // MARK: - Stream lengths (fail closed)

    func testOversizedLengthIsCaught() throws {
        let pdf = try Self.onePage()
        let jpegLength = try MetadataScrubJPEG.strip(Self.black).count
        for length in ["\(pdf.count * 2)", "99999999999999999999999", "\(jpegLength + 2)", "\(jpegLength - 1)"] {
            let bad = Self.edit(pdf, "/Length \(jpegLength) >>", "/Length \(length) >>")
            XCTAssertTrue(FlatPDFCheck.check(bad).contains(.badStreamLength), length)
        }
    }

    func testMissingOrIndirectLengthIsCaught() throws {
        let pdf = try Self.onePage()
        let jpegLength = try MetadataScrubJPEG.strip(Self.black).count
        let missing = Self.edit(pdf, " /Length \(jpegLength) >>", " >>")
        XCTAssertTrue(FlatPDFCheck.check(missing).contains(.badStreamLength))
        let indirect = Self.edit(pdf, "/Length \(jpegLength) >>", "/Length 9 0 R >>")
        XCTAssertTrue(FlatPDFCheck.check(indirect).contains(.badStreamLength))
        let twice = Self.edit(pdf, "/Length \(jpegLength) >>", "/Length \(jpegLength) /Length \(jpegLength) >>")
        XCTAssertTrue(FlatPDFCheck.check(twice).contains(.badStreamLength))
    }

    func testTruncatedFileIsCaught() throws {
        let pdf = try Self.onePage()
        let cut = pdf.prefix(pdf.count / 2)   // ends inside the image stream
        XCTAssertTrue(FlatPDFCheck.check(Data(cut)).contains(.badStreamLength))
    }

    func testViolationTextNamesNoContent() {
        XCTAssertEqual(V.forbiddenName("Info").description, "forbidden name /Info")
        XCTAssertEqual(V.badStreamLength.description, "stream length missing, indirect or wrong")
        // An unknown type name is cut and kept printable, so a crafted name cannot flood a log.
        let long = V.disallowedType(String(repeating: "A", count: 100) + "\n").description
        XCTAssertLessThanOrEqual(long.count, 64)
        XCTAssertFalse(long.contains("\n"))
        XCTAssertEqual(V.disallowedType("A\n\tB").description, "object type /A??B not allowed")
    }
}
