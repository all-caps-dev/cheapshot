// Swift. Orientation matrix for the redact path (CHE-69, CS-45): 24 generated fixtures, the
// eight EXIF orientations in PNG, JPEG and HEIC, each run through the image path `cheapshot mask`
// uses (ImageLoader.decodeFile, Masker.paint, then Masker.pngData, the encoder Runner and
// Masker.maskFile write the output file with: always PNG, metadata chunks dropped).
// Each output must be a PNG, upright, the upright size, black over the painted key line, unchanged
// on a normal line, and carry no orientation other than 1 (mutation M11: a loader or encoder that
// keeps the source's turn). Pixel slack follows the source format: a lossy source is decoded with
// its loss, and the lossless PNG output keeps it.
//
// No Vision call: the box is the key line's known rectangle, so the matrix runs on a host where
// OCR is broken and measures only the geometry of decode, paint and encode.
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCore

final class RedactOrientationTests: XCTestCase {
    typealias F = OrientationFixtures
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-orient-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Area outside every drawn block and outside the key's paint padding.
    static let blank = CGRect(x: 176, y: 24, width: 56, height: 80)

    /// The formats this host can both write as fixtures and encode as output. Only HEIC may be
    /// missing, and only when the system has no HEIC encoder (as in ImageEncoderTests).
    func formats() -> [(ImageFormat, UTType)] {
        F.formats.filter { format, _ in
            if ImageEncoder.canWrite(format) { return true }
            if format == .heic { print("skip heic: this system has no ImageIO HEIC encoder") } else {
                XCTFail("this system cannot write \(format.rawValue)")
            }
            return false
        }
    }

    #if os(macOS)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// Writes one fixture. nil only for HEIC off macOS (the Simulator) when ImageIO lists a HEIC
    /// encoder but cannot finish the file: a skip there, as in ImageEncoderTests.isHEICSkip.
    /// Any other failed write is a test failure.
    func fixture(_ format: ImageFormat, _ type: UTType, _ o: Int) throws -> URL? {
        let url = tmp.appendingPathComponent("o\(o).\(type.preferredFilenameExtension ?? format.rawValue)")
        if F.write(type, orientation: o, to: url) { return url }
        if format == .heic && !Self.isMac {
            print("skip heic o\(o): ImageIO could not write the HEIC fixture")
            return nil
        }
        XCTFail("could not write \(url.lastPathComponent)")
        throw CocoaError(.fileWriteUnknown)
    }

    /// Per-channel slack: none for PNG, room for JPEG and HEIC block artefacts on flat colour.
    func slack(_ format: ImageFormat) -> Int { format.isLossy ? 40 : 0 }
    func inset(_ format: ImageFormat) -> CGFloat { format.isLossy ? 3 : 0 }

    /// Checks `px` (upright size) shows the design, with the key line either grey or painted black.
    func assertDesign(_ px: [UInt8], keyIs keyColour: [UInt8], _ format: ImageFormat, _ label: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let s = slack(format), i = inset(format)
        let regions: [(String, CGRect, [UInt8])] = [
            ("marker (upright top-left)", F.marker, F.red), ("key line", F.key, keyColour),
            ("normal line", F.normal, F.blue), ("blank area", Self.blank, F.white),
        ]
        for (name, rect, colour) in regions {
            let gap = F.worstGap(px, width: F.width, in: rect, inset: i, to: colour)
            XCTAssertLessThanOrEqual(gap, s, "\(label): \(name) is off by \(gap)", file: file, line: line)
        }
    }

    /// The fixtures are trusted only if ImageIO's own transform (not ImageLoader) shows each one
    /// as the upright design: this pins the index arithmetic in OrientationFixtures.
    func testEveryFixtureShowsTheUprightDesignThroughImageIOsOwnTransform() throws {
        var checked = 0, skipped = 0
        for (format, type) in formats() {
            for o in 1...8 {
                let label = "\(format.rawValue) o\(o)"
                guard let url = try fixture(format, type, o) else { skipped += 1; continue }
                let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), label)
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
                XCTAssertEqual((props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1, o, "\(label): tag not written")
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                             kCGImageSourceCreateThumbnailWithTransform: true,
                                             kCGImageSourceThumbnailMaxPixelSize: F.width]
                let shown = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary), label)
                XCTAssertEqual([shown.width, shown.height], [F.width, F.height], "\(label): not upright")
                assertDesign(try XCTUnwrap(F.rgba(shown)), keyIs: F.grey, format, label)
                checked += 1
            }
        }
        XCTAssertEqual(checked + skipped, formats().count * 8)
        XCTAssertGreaterThanOrEqual(checked, 16, "PNG and JPEG are never skipped")
    }

    /// The matrix: every fixture through decode, paint and the mask command's PNG encoder.
    func testEveryOrientationRedactsToAnUprightPaintedImageWithNoTurnLeft() throws {
        var checked = 0, skipped = 0
        for (format, type) in formats() {
            for o in 1...8 {
                let label = "\(format.rawValue) o\(o)"
                guard let url = try fixture(format, type, o) else { skipped += 1; continue }
                let decoded = try XCTUnwrap(ImageLoader.decodeFile(path: url.path), "\(label) refused")
                XCTAssertEqual([decoded.image.width, decoded.image.height], [F.width, F.height], "\(label): decode not upright")
                let painted = try Masker.paint(decoded.image, boxes: [MaskBox(rect: F.key, reason: .redacted)])
                // The encoder `cheapshot mask` writes with (Runner, Masker.maskFile), not ImageEncoder.
                let out = try Masker.pngData(painted)

                let src = try XCTUnwrap(CGImageSourceCreateWithData(out as CFData, nil), label)
                XCTAssertEqual(CGImageSourceGetType(src) as String?, UTType.png.identifier, "\(label): output not PNG")
                // M11: whatever the source said, the output is stored upright and says so.
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
                XCTAssertEqual((props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1, 1, "\(label): orientation tag left")
                let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
                XCTAssertEqual((tiff[kCGImagePropertyTIFFOrientation] as? NSNumber)?.intValue ?? 1, 1, "\(label): TIFF orientation left")
                // The stored pixels themselves, with no transform, are the upright design.
                let stored = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil), label)
                XCTAssertEqual([stored.width, stored.height], [F.width, F.height], "\(label): output size")
                let px = try XCTUnwrap(F.rgba(stored), label)
                assertDesign(px, keyIs: [0, 0, 0, 255], format, label)
                // The paint covers the key line's padding too, not only the line.
                let padded = Masker.painted(F.key, width: F.width, height: F.height)
                let gap = F.worstGap(px, width: F.width, in: padded, inset: inset(format), to: [0, 0, 0, 255])
                XCTAssertLessThanOrEqual(gap, slack(format), "\(label): padding not black (off by \(gap))")
                checked += 1
            }
        }
        XCTAssertEqual(checked + skipped, formats().count * 8)
        XCTAssertGreaterThanOrEqual(checked, 16, "PNG and JPEG are never skipped")
    }
}
