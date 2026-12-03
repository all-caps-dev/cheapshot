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
        XCTAssertEqual(FlatPDFCheck.check(info), [.forbiddenName("Info")])
    }

    func testEveryForbiddenNameIsCaught() throws {
        let pdf = try Self.onePage()
        XCTAssertEqual(FlatPDFCheck.forbiddenNames,
                       ["Info", "Metadata", "Annots", "AcroForm", "EmbeddedFiles", "JavaScript", "OpenAction", "Font", "AA"])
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
        for escaped in ["Inf#6", "Inf#zz", "#"] {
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
        XCTAssertEqual(FlatPDFCheck.check(inString), [.forbiddenName("JavaScript")])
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
        let hay = [UInt8](pdf), needle = Array("xref\n".utf8)
        let at = (0...(hay.count - needle.count)).last { hay[$0..<$0 + needle.count].elementsEqual(needle) }!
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
        let body: [UInt8] = [0xFF, 0xD8] + Array(" /Info/JavaScript ".utf8) + [0xFF, 0xD9]
        XCTAssertEqual(FlatPDFCheck.check(Self.insertingBytes(Self.imageObject(body), into: try Self.onePage())), [])

        let plain = Array("6 0 obj\n<< /Length \(body.count) >>\nstream\n".utf8) + body + Array("\nendstream\nendobj\n".utf8)
        XCTAssertEqual(FlatPDFCheck.check(Self.insertingBytes(plain, into: try Self.onePage())),
                       [.forbiddenName("Info"), .forbiddenName("JavaScript")])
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
        for type in ["Annot", "XRef", "Action", "Filespec", "Outlines"] {
            let bad = Self.inserting("6 0 obj\n<< /Type /\(type) >>\nendobj\n", into: pdf)
            XCTAssertEqual(FlatPDFCheck.check(bad), [.disallowedType(type)], type)
        }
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
    }
}
