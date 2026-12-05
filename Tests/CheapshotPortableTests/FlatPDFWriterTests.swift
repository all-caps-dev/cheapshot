// Swift. Tests for FlatPDFWriter (CHE-54, CS-23a): an image-only PDF, one JPEG per page and nothing
// else. Foundation only, so the suite runs on Windows; the PDFKit round trip is macOS only.
//
// The two page pictures are 8x8 solid-colour baseline JPEGs written by ImageIO once and kept here
// as base64 (never photos). They still carry ImageIO's Exif APP1, which is the point: the writer
// must strip it (MetadataScrubJPEG) before the bytes reach the PDF.
import Foundation
import XCTest
@testable import CheapshotPortable
#if canImport(PDFKit)
import PDFKit
#endif

final class FlatPDFWriterTests: XCTestCase {
    /// 8x8 solid black baseline JPEG from ImageIO: JFIF APP0, Exif APP1, SOF0, tables, DRI, scan.
    static let blackJPEG = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAASABIAAD/4QBARXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAACKADAAQAAAABAAAACAAAAAD/wAARCAAIAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9sAQwACAgICAgIDAgIDBQMDAwUGBQUFBQYIBgYGBgYICggICAgICAoKCgoKCgoKDAwMDAwMDg4ODg4PDw8PDw8PDw8P/9sAQwECAgIEBAQHBAQHEAsJCxAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQ/90ABAAB/9oADAMBAAIRAxEAPwD+f+iiigD/2Q==")!
    /// 8x8 solid white baseline JPEG from ImageIO, same layout.
    static let whiteJPEG = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAASABIAAD/4QBARXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAACKADAAQAAAABAAAACAAAAAD/wAARCAAIAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9sAQwACAgICAgIDAgIDBQMDAwUGBQUFBQYIBgYGBgYICggICAgICAoKCgoKCgoKDAwMDAwMDg4ODg4PDw8PDw8PDw8P/9sAQwECAgIEBAQHBAQHEAsJCxAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQ/90ABAAB/9oADAMBAAIRAxEAPwD9/KKKKAP/2Q==")!

    /// 8x8 solid mid-grey baseline JPEG from ImageIO, one component (DeviceGray), with Exif APP1
    /// and Photoshop APP13 that the scrubber drops.
    static let grayJPEG = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAASABIAAD/4QBARXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAACKADAAQAAAABAAAACAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AACwgACAAIAQERAP/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/bAEMAAQEBAQEBAgEBAgMCAgIDBAMDAwMEBQQEBAQEBQYFBQUFBQUGBgYGBgYGBgcHBwcHBwgICAgICQkJCQkJCQkJCf/dAAQAAf/aAAgBAQAAPwAr/9k=")!

    /// The black JPEG with an extra XMP APP1 holding a fake owner and GPS string, straight after
    /// APP0 (offset 20). The writer must keep none of it.
    static var taggedJPEG: Data {
        let id = Array("http://ns.adobe.com/xap/1.0/".utf8) + [0]
        let payload = id + Array("<x:xmpmeta>owner GPS 40.7N 73.9W</x:xmpmeta>".utf8)
        let length = payload.count + 2
        var bytes = [UInt8](blackJPEG)
        bytes.insert(contentsOf: [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + payload, at: 20)
        return Data(bytes)
    }

    /// The black JPEG with one whole ICC profile APP2 straight after APP0 (offset 20): 200 bytes,
    /// declared size and "acsp" right and the rest free text, the one APP2 plain strip keeps.
    static var iccJPEG: Data {
        var profile = [UInt8](repeating: 0x41, count: 200)
        profile.replaceSubrange(0..<4, with: [0, 0, 0, 200])
        profile.replaceSubrange(36..<40, with: Array("acsp".utf8))
        profile.replaceSubrange(128..<146, with: Array("free text in a tag".utf8))
        let payload = Array("ICC_PROFILE".utf8) + [0, 1, 1] + profile
        let length = payload.count + 2
        var bytes = [UInt8](blackJPEG)
        bytes.insert(contentsOf: [0xFF, 0xE2, UInt8(length >> 8), UInt8(length & 0xFF)] + payload, at: 20)
        return Data(bytes)
    }

    /// Fixed two-page input behind the checked-in fixture: US Letter black, A4 white.
    static let fixedPages: [FlatPDFWriter.Page] = [
        (jpeg: blackJPEG, widthPt: 612, heightPt: 792),
        (jpeg: whiteJPEG, widthPt: 595.276, heightPt: 841.89),
    ]

    /// Fixture name inside the Golden resource folder.
    static let fixturePath = "pdf/flat-two-page.pdf"

    // MARK: - Refusals (fail closed: nothing is written for a bad input)

    func testEmptyDocumentThrows() {
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: [])) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .emptyDocument)
        }
    }

    func testNotJPEGThrows() {
        let png: [FlatPDFWriter.Page] = [(jpeg: Data([0x89, 0x50, 0x4E, 0x47]), widthPt: 10, heightPt: 10)]
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: png)) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .badJPEG(page: 0, .notJPEG))
        }
    }

    func testJPEGWithoutFrameThrows() {
        let noFrame: [FlatPDFWriter.Page] = [(jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9]), widthPt: 10, heightPt: 10)]
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: noFrame)) { error in
            guard case .badJPEG(page: 0, _)? = error as? FlatPDFWriter.WriteError else {
                return XCTFail("expected badJPEG on page 0, got \(error)")
            }
        }
    }

    func testBadSecondPageRefusesWholeDocument() {
        let pages: [FlatPDFWriter.Page] = [
            (jpeg: Self.blackJPEG, widthPt: 612, heightPt: 792),
            (jpeg: Data([0x00]), widthPt: 612, heightPt: 792),
        ]
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: pages)) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .badJPEG(page: 1, .notJPEG))
        }
    }

    func testInvalidPageSizeThrows() {
        let sizes: [(Double, Double)] = [(0, 100), (100, 0), (-1, 100), (.infinity, 100), (.nan, 100),
                                         (100, 14_401), (0.5, 100)]
        for (w, h) in sizes {
            let pages: [FlatPDFWriter.Page] = [(jpeg: Self.blackJPEG, widthPt: w, heightPt: h)]
            XCTAssertThrowsError(try FlatPDFWriter.write(pages: pages), "\(w) x \(h)") { error in
                XCTAssertEqual(error as? FlatPDFWriter.WriteError, .invalidPageSize(page: 0))
            }
        }
    }

    /// Offset of the first FF `marker` segment in `bytes` (no fill bytes in these fixtures).
    static func segment(_ marker: UInt8, in bytes: [UInt8]) -> Int? {
        (0..<(bytes.count - 1)).first { bytes[$0] == 0xFF && bytes[$0 + 1] == marker }
    }

    /// The black JPEG with its frame and scan headers rewritten to name `ids` as the components
    /// (three ids keep the scan valid; four add a component the scan does not code).
    static func blackJPEG(componentIDs ids: [UInt8]) -> Data {
        var bytes = [UInt8](blackJPEG)
        let sof = segment(0xC0, in: bytes)!, sos = segment(0xDA, in: bytes)!
        // Old frame: FF C0 len(2) P Y(2) X(2) Nf=3, then 3 x (Ci, HV, Tq): 19 bytes.
        var frame: [UInt8] = [0xFF, 0xC0, 0, UInt8(8 + 3 * ids.count), 8, 0, 8, 0, 8, UInt8(ids.count)]
        for (n, id) in ids.enumerated() { frame += [id, n == 0 ? 0x22 : 0x11, n == 0 ? 0 : 1] }
        // Scan: FF DA len Ns=3 then (Cs, TdTa) x 3; rename the first three selectors in place.
        for n in 0..<3 { bytes[sos + 5 + 2 * n] = ids[n] }
        bytes.replaceSubrange(sof..<(sof + 19), with: frame)
        return Data(bytes)
    }

    func testFourComponentJPEGIsRefused() throws {
        // CMYK without its Adobe APP14 (which the scrubber drops) would print inverted: refuse it.
        let cmyk = Self.blackJPEG(componentIDs: [1, 2, 3, 4])
        XCTAssertNoThrow(try MetadataScrubJPEG.strip(cmyk), "the scrubber must pass it, so the writer's check is what refuses")
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: [(jpeg: cmyk, widthPt: 100, heightPt: 100)])) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .unsupportedComponents(page: 0, 4))
        }
    }

    func testRGBComponentIDsAreRefused() throws {
        // Components named 'R', 'G', 'B' mean RGB samples, with or without an APP14.
        let rgb = Self.blackJPEG(componentIDs: Array("RGB".utf8))
        XCTAssertNoThrow(try MetadataScrubJPEG.strip(rgb))
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: [(jpeg: rgb, widthPt: 100, heightPt: 100)])) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .unsupportedColourTransform(page: 0))
        }
    }

    func testGreyJPEGIsDeviceGray() throws {
        let text = Self.latin1(try FlatPDFWriter.write(pages: [(jpeg: Self.grayJPEG, widthPt: 10, heightPt: 10)]))
        XCTAssertTrue(text.contains("/Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /DCTDecode"))
        XCTAssertFalse(text.contains("Photoshop"))
    }

    /// The black JPEG with an Adobe APP14 straight after APP0, carrying `transform`.
    static func adobeJPEG(transform: UInt8) -> Data {
        let payload = Array("Adobe".utf8) + [0, 100, 0, 0, 0, 0, transform]
        var bytes = [UInt8](blackJPEG)
        bytes.insert(contentsOf: [0xFF, 0xEE, 0, UInt8(payload.count + 2)] + payload, at: 20)
        return Data(bytes)
    }

    func testRGBStoredJPEGIsRefused() {
        // transform 0 means RGB samples; the scrubber drops APP14, so the viewer would treat them
        // as YCbCr. Refuse rather than print wrong colours.
        let pages: [FlatPDFWriter.Page] = [(jpeg: Self.adobeJPEG(transform: 0), widthPt: 100, heightPt: 100)]
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: pages)) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .unsupportedColourTransform(page: 0))
        }
    }

    func testYCbCrAdobeJPEGIsAccepted() throws {
        let pdf = try FlatPDFWriter.write(pages: [(jpeg: Self.adobeJPEG(transform: 1), widthPt: 100, heightPt: 100)])
        XCTAssertFalse(Self.containsASCII("Adobe", in: pdf))
    }

    /// `jpeg` with one FF fill byte inserted before its second marker (offset 2, legal per T.81 B.1.1.2).
    static func withFillByte(_ jpeg: Data) -> Data {
        var bytes = [UInt8](jpeg)
        bytes.insert(0xFF, at: 2)
        return Data(bytes)
    }

    func testFillByteDoesNotHideRGBAPP14() throws {
        // FF FF EE ...: a fill byte must not shift the walk off the APP14. A walk that misses the
        // fill byte reads EE 00 (60928) as a length; a 65,000-byte COM after the APP14 makes the
        // file big enough that the bad jump lands inside it instead of running off the end.
        var bytes = [UInt8](Self.adobeJPEG(transform: 0))
        let afterAPP14 = 20 + 4 + 12
        bytes.insert(contentsOf: [0xFF, 0xFE, 0xFD, 0xEA] + [UInt8](repeating: 0x41, count: 65_000), at: afterAPP14)
        let rgb = Self.withFillByte(Data(bytes))
        XCTAssertGreaterThan(rgb.count, 0xEE00)
        XCTAssertNoThrow(try MetadataScrubJPEG.strip(rgb))
        XCTAssertThrowsError(try FlatPDFWriter.write(pages: [(jpeg: rgb, widthPt: 100, heightPt: 100)])) { error in
            XCTAssertEqual(error as? FlatPDFWriter.WriteError, .unsupportedColourTransform(page: 0))
        }
    }

    func testFillByteBeforeYCbCrIsAccepted() throws {
        // A valid YCbCr JPEG with a fill byte must not be refused as RGB. (The scrubber then
        // drops its JFIF APP0, which is no longer straight after SOI.)
        let filled = Self.withFillByte(Self.blackJPEG)
        let pdf = try FlatPDFWriter.write(pages: [(jpeg: filled, widthPt: 100, heightPt: 100)])
        XCTAssertTrue(Self.contains([UInt8](try MetadataScrubJPEG.strip(filled)), in: pdf))
    }

    func testFrameHeaderRefusesPrecisionOtherThanEight() throws {
        var bytes = [UInt8](try MetadataScrubJPEG.strip(Self.blackJPEG))
        let sof = try XCTUnwrap(Self.segment(0xC0, in: bytes))
        XCTAssertNotNil(FlatPDFWriter.frameHeader(Data(bytes)))
        bytes[sof + 4] = 12
        XCTAssertNil(FlatPDFWriter.frameHeader(Data(bytes)), "12-bit samples would be mislabelled /BitsPerComponent 8")
    }

    func testErrorTextNumbersPagesFromOne() {
        XCTAssertEqual(FlatPDFWriter.WriteError.invalidPageSize(page: 1).description,
                       "page 2: size outside 3 to 14400 points")
        XCTAssertEqual(FlatPDFWriter.WriteError.badJPEG(page: 0, .notJPEG).description,
                       "page 1: not a JPEG (no SOI at offset 0)")
    }

    // MARK: - Metadata never reaches the PDF

    func testInputMetadataIsStripped() throws {
        let tagged = Self.taggedJPEG
        XCTAssertTrue(Self.containsASCII("Exif", in: tagged))
        XCTAssertTrue(Self.containsASCII("GPS 40.7N", in: tagged))
        let pdf = try FlatPDFWriter.write(pages: [(jpeg: tagged, widthPt: 612, heightPt: 792)])
        for needle in ["Exif", "GPS 40.7N", "owner", "xmpmeta", "ns.adobe.com"] {
            XCTAssertFalse(Self.containsASCII(needle, in: pdf), "PDF must not hold \(needle)")
        }
    }

    // CHE-425: plain strip keeps one whole ICC profile (up to 8,192 bytes checked only for a size
    // field and "acsp"), so the writer strips with keepingICC: false and no APP2 reaches the PDF.
    // The PDF's /ColorSpace names the colour space, so the profile was never needed there.
    func testICCProfileIsNotCopiedIntoThePDF() throws {
        let tagged = Self.iccJPEG
        XCTAssertTrue(Self.containsASCII("free text in a tag", in: try MetadataScrubJPEG.strip(tagged)),
                      "plain strip keeps the profile, so this test proves the writer drops it")
        let pdf = try FlatPDFWriter.write(pages: [(jpeg: tagged, widthPt: 612, heightPt: 792)])
        for needle in ["ICC_PROFILE", "acsp", "free text in a tag"] {
            XCTAssertFalse(Self.containsASCII(needle, in: pdf), "PDF must not hold \(needle)")
        }
        // Same image bytes as the untagged page, so valid input renders as before.
        let plain = try FlatPDFWriter.write(pages: [(jpeg: Self.blackJPEG, widthPt: 612, heightPt: 792)])
        XCTAssertEqual(pdf, plain)
        XCTAssertEqual(FlatPDFCheck.check(pdf), [])
    }

    func testEmbeddedImageIsTheScrubbedJPEG() throws {
        let pdf = try FlatPDFWriter.write(pages: [(jpeg: Self.blackJPEG, widthPt: 612, heightPt: 792)])
        let scrubbed = try MetadataScrubJPEG.strip(Self.blackJPEG)
        XCTAssertTrue(Self.contains([UInt8](scrubbed), in: pdf))
        XCTAssertFalse(Self.contains([UInt8](Self.blackJPEG), in: pdf))
        XCTAssertTrue(Self.containsASCII("/Length \(scrubbed.count) >>", in: pdf))
    }

    // MARK: - Structure

    func testDeterministic() throws {
        XCTAssertEqual(try FlatPDFWriter.write(pages: Self.fixedPages),
                       try FlatPDFWriter.write(pages: Self.fixedPages))
    }

    /// The fixture must exist: a missing fixture is a failure, never a silent first-run write.
    /// To regenerate on purpose, run with CHEAPSHOT_WRITE_FIXTURES=1; the test then writes the
    /// file into the source tree and fails, so the new bytes get reviewed and committed.
    func testTwoPageFixtureIsByteIdentical() throws {
        let got = try FlatPDFWriter.write(pages: Self.fixedPages)
        if ProcessInfo.processInfo.environment["CHEAPSHOT_WRITE_FIXTURES"] == "1" {
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Golden").appendingPathComponent(Self.fixturePath)
            try got.write(to: source)
            return XCTFail("wrote \(source.path); unset CHEAPSHOT_WRITE_FIXTURES and rerun")
        }
        let golden = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let expected = try Data(contentsOf: golden.appendingPathComponent(Self.fixturePath))
        XCTAssertEqual(got, expected, "output differs from Golden/\(Self.fixturePath)")
    }

    func testOnlyAllowedObjects() throws {
        let text = Self.latin1(try FlatPDFWriter.write(pages: Self.fixedPages))
        XCTAssertTrue(text.hasPrefix("%PDF-1.4\n"))
        XCTAssertTrue(text.hasSuffix("%%EOF\n"))
        XCTAssertEqual(Self.count("/Type /Catalog", in: text), 1)
        XCTAssertEqual(Self.count("/Type /Pages", in: text), 1)
        XCTAssertEqual(Self.count("/Type /Page ", in: text), 2)
        XCTAssertEqual(Self.count("/Subtype /Image", in: text), 2)
        XCTAssertEqual(Self.count(" obj\n", in: text), 8)
        XCTAssertTrue(text.contains("trailer\n<< /Size 9 /Root 1 0 R >>\n"))
    }

    func testForbiddenNamesAbsent() throws {
        let pdf = try FlatPDFWriter.write(pages: Self.fixedPages)
        for name in ["/Info", "/Metadata", "/Annots", "/AcroForm", "/EmbeddedFiles", "/JavaScript",
                     "/OpenAction", "/Font", "/AA", "/ID", "/Names", "/URI", "/Launch", "/ObjStm"] {
            XCTAssertFalse(Self.containsASCII(name, in: pdf), "output must not hold \(name)")
        }
    }

    func testPageSizeTable() throws {
        let cases: [(Double, Double, String)] = [
            (612, 792, "612 792"),            // US Letter portrait
            (792, 612, "792 612"),            // US Letter landscape
            (595.276, 841.89, "595.276 841.89"), // A4 portrait
            (841.89, 595.276, "841.89 595.276"), // A4 landscape
            (100.00004, 3, "100 3"),          // rounds to 4 places, trailing zeros trimmed
        ]
        for (w, h, box) in cases {
            let text = Self.latin1(try FlatPDFWriter.write(pages: [(jpeg: Self.blackJPEG, widthPt: w, heightPt: h)]))
            let parts = box.split(separator: " ")
            XCTAssertTrue(text.contains("/MediaBox [0 0 \(box)]"), "media box \(box)")
            XCTAssertTrue(text.contains("q \(parts[0]) 0 0 \(parts[1]) 0 0 cm /Im1 Do Q\n"), "content \(box)")
        }
    }

    func testImageDictionaryComesFromFrameHeader() throws {
        let text = Self.latin1(try FlatPDFWriter.write(pages: [(jpeg: Self.blackJPEG, widthPt: 10, heightPt: 10)]))
        XCTAssertTrue(text.contains("/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode"))
    }

    func testXrefOffsetsPointAtObjects() throws {
        let pdf = try FlatPDFWriter.write(pages: Self.fixedPages)
        let bytes = [UInt8](pdf)
        let text = Self.latin1(pdf)
        let marker = try XCTUnwrap(text.range(of: "startxref\n", options: .backwards))
        let xrefOffset = try XCTUnwrap(Int(text[marker.upperBound...].prefix { $0.isNumber }))
        XCTAssertEqual(Self.latin1(Data(bytes[xrefOffset..<xrefOffset + 5])), "xref\n")
        // Slice bytes, not the String: latin1 joins a CR LF pair into one Character, so a
        // character offset would drift past any CR LF inside the JPEG data.
        let lines = Self.latin1(Data(bytes[(xrefOffset + 5)...]))
            .split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(lines[0], "0 9")
        XCTAssertEqual(lines[1], "0000000000 65535 f ")
        for object in 1...8 {
            let line = lines[1 + object]
            XCTAssertEqual(line.count, 19, "entry \(object) width (20 with its newline)")
            let offset = try XCTUnwrap(Int(line.prefix(10)))
            let head = "\(object) 0 obj\n"
            XCTAssertEqual(Self.latin1(Data(bytes[offset..<offset + head.utf8.count])), head, "entry \(object)")
        }
    }

    // MARK: - Round trip (macOS only)

    #if canImport(PDFKit)
    func testPDFKitRoundTrip() throws {
        let document = try XCTUnwrap(PDFDocument(data: try FlatPDFWriter.write(pages: Self.fixedPages)))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertNil(document.documentAttributes?[PDFDocumentAttribute.authorAttribute])
        for index in 0..<document.pageCount {
            let page = try XCTUnwrap(document.page(at: index))
            XCTAssertTrue(page.string?.isEmpty ?? true, "page \(index) must hold no text")
            XCTAssertTrue(page.annotations.isEmpty, "page \(index) must hold no annotations")
        }
        let first = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(first.width, 612, accuracy: 0.001)
        XCTAssertEqual(first.height, 792, accuracy: 0.001)
        // The images decode: page 1 renders black, page 2 white.
        XCTAssertLessThan(try Self.centreLuma(of: XCTUnwrap(document.page(at: 0))), 0.1)
        XCTAssertGreaterThan(try Self.centreLuma(of: XCTUnwrap(document.page(at: 1))), 0.9)
    }

    /// Renders `page` into a small grey bitmap and returns the centre pixel, 0 (black) to 1 (white).
    static func centreLuma(of page: PDFPage) throws -> Double {
        let side = 16
        var pixels = [UInt8](repeating: 127, count: side * side)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let cgPage = page.pageRef else { return false }
            let box = cgPage.getBoxRect(.mediaBox)
            ctx.scaleBy(x: CGFloat(side) / box.width, y: CGFloat(side) / box.height)
            ctx.drawPDFPage(cgPage)
            return true
        }
        guard drawn else { throw XCTSkip("could not make a bitmap context") }
        return Double(pixels[(side / 2) * side + side / 2]) / 255
    }
    #endif

    // MARK: - Helpers

    /// One character per byte, so binary JPEG data cannot break a text scan.
    static func latin1(_ data: Data) -> String { String(data.map { Character(Unicode.Scalar($0)) }) }

    static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    static func containsASCII(_ needle: String, in data: Data) -> Bool { contains(Array(needle.utf8), in: data) }

    static func contains(_ needle: [UInt8], in data: Data) -> Bool {
        let hay = [UInt8](data)
        guard !needle.isEmpty, hay.count >= needle.count else { return false }
        return (0...(hay.count - needle.count)).contains { hay[$0..<$0 + needle.count].elementsEqual(needle) }
    }
}
