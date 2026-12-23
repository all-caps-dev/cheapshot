// Swift. A file with more than one frame (an animated GIF, a multi-page TIFF) whose first frame
// is blank. Only the first frame was read, so such a file read as a blank image, whatever its
// later frames showed, and a caller that passes blank images on as pixels passed it on.
// `Pipeline.readFrames` reads the later frames before it calls the file blank.
//
// Fixtures are synthetic, drawn here with CoreText; the fake key is built from parts.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
@testable import CheapshotCore

final class PipelineFramesTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-frames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    static let fakeMail = "jane.doe" + "@example.com"
    static let rows = ["Deploy log for staging", "contact \(fakeMail) today"]

    /// Black text on white, one string per row; no rows is a blank white frame of the same size.
    func frame(_ rows: [String], width w: Int = 1600, height h: Int = 400) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
        for (i, s) in rows.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 60, y: CGFloat(h) - CGFloat(i) * 100 - 110)   // CG is bottom-left
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// `orientations` gives the EXIF orientation written with each frame (none: upright).
    func file(_ frames: [CGImage], _ type: UTType, _ name: String, orientations: [Int] = []) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames.count, nil))
        for (i, f) in frames.enumerated() {
            let props = i < orientations.count ? [kCGImagePropertyOrientation: orientations[i]] as CFDictionary : nil
            CGImageDestinationAddImage(dest, f, props)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    /// No Vision: the loader hands out each frame, upright, and nothing past the last.
    func testLoaderDecodesEachFrame() throws {
        let url = try file([try frame([], width: 40, height: 20), try frame([], width: 30, height: 10)], .tiff, "two.tiff")
        let src = try XCTUnwrap(ImageLoader.source(path: url.path))
        XCTAssertEqual(CGImageSourceGetCount(src), 2)
        let first = try XCTUnwrap(ImageLoader.decode(src, frame: 0))
        let second = try XCTUnwrap(ImageLoader.decode(src, frame: 1))
        XCTAssertEqual([first.width, first.height, second.width, second.height], [40, 20, 30, 10])
        XCTAssertEqual(ImageLoader.decode(src)?.width, 40, "the plain decode is still the first frame")
        XCTAssertNil(ImageLoader.decode(src, frame: 2))
        XCTAssertNil(ImageLoader.decode(src, frame: -1))
        // Each frame is turned by its own orientation, not the first frame's (Astra review):
        // a quarter turn swaps width and height for that frame only.
        let pages = [try frame([], width: 40, height: 20), try frame([], width: 30, height: 10)]
        for (name, orientations, sizes) in [("late.tiff", [1, 6], [40, 20, 10, 30]), ("early.tiff", [6, 1], [20, 40, 30, 10])] {
            let turned = try XCTUnwrap(ImageLoader.source(path: try file(pages, .tiff, name, orientations: orientations).path))
            XCTAssertEqual([ImageLoader.orientation(turned, frame: 0), ImageLoader.orientation(turned, frame: 1)], orientations, name)
            let a = try XCTUnwrap(ImageLoader.decode(turned, frame: 0)), b = try XCTUnwrap(ImageLoader.decode(turned, frame: 1))
            XCTAssertEqual([a.width, a.height, b.width, b.height], sizes, name)
        }
    }

    /// A blank first frame and text on the second: the text is read and redacted, as a GIF and
    /// as a TIFF. The size and cost are those of the frame
    /// that was read, so its boxes lie inside it.
    func testTextOnALaterFrameIsReadWhenTheFirstIsBlank() throws {
        let blank = try frame([]), text = try frame(Self.rows)
        for (type, name) in [(UTType.gif, "anim.gif"), (UTType.tiff, "scan.tiff")] {
            let url = try file([blank, text], type, name)
            let r = try Pipeline.readImage(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3, laterFrames: true)
            XCTAssertEqual(r.status, .ok, name)
            XCTAssertTrue(r.text.contains("Deploy log for staging"), "\(name): \(r.text)")
            XCTAssertTrue(r.text.contains("[EMAIL]"), "\(name): \(r.text)")
            XCTAssertFalse(r.text.contains(Self.fakeMail), "\(name): \(r.text)")
            XCTAssertEqual(r.report.counts["EMAIL"], 1, name)
            XCTAssertEqual([r.width, r.height], [1600, 400], name)
            XCTAssertEqual(r.imageTokens, Tokens.image(width: 1600, height: 400), name)
        }
        // Blank, blank, text: the third frame is reached.
        let third = try file([blank, blank, text], .tiff, "three.tiff")
        XCTAssertTrue(try Pipeline.readImage(path: third.path, redaction: .raw, minConfidence: 0.3, laterFrames: true).text.contains("Deploy log"))
        // Pages of different sizes (a TIFF keeps each page's own): the read reports the page
        // it read, not the first one, and every box lies inside it.
        let small = try file([try frame([], width: 1200, height: 300), text], .tiff, "sizes.tiff")
        let r = try Pipeline.readImage(path: small.path, redaction: .raw, minConfidence: 0.3, laterFrames: true)
        XCTAssertEqual([r.width, r.height], [1600, 400])
        XCTAssertEqual(r.imageTokens, Tokens.image(width: 1600, height: 400))
        XCTAssertFalse(r.lines.isEmpty)
        for line in r.lines { XCTAssertTrue(CGRect(x: 0, y: 0, width: 1600, height: 400).insetBy(dx: -2, dy: -2).contains(line.bbox), "\(line.bbox)") }
    }

    /// The file read (`Pipeline.read`) is the one that reads later frames. A caller that asks
    /// for the image read alone (the clipboard read, which goes on to mask the first frame's
    /// pixels) gets the first frame's read, from a path and from bytes, as before.
    func testOnlyTheFileReadReadsLaterFrames() throws {
        let url = try file([try frame([]), try frame(Self.rows)], .tiff, "clip.tiff")
        guard case .image(let whole) = try Pipeline.read(path: url.path, redaction: .raw, minConfidence: 0.3) else {
            return XCTFail("not an image read")
        }
        XCTAssertTrue(whole.text.contains("Deploy log"), whole.text)
        XCTAssertEqual(try Pipeline.readImage(path: url.path, redaction: .raw, minConfidence: 0.3).status, .empty)
        XCTAssertEqual(try Pipeline.readImage(data: try Data(contentsOf: url), redaction: .raw, minConfidence: 0.3).status, .empty)
    }

    /// Every frame blank: the file is blank, as before.
    func testAFileOfBlankFramesIsBlank() throws {
        let blank = try frame([], width: 800, height: 200)
        let r = try Pipeline.readImage(path: try file([blank, blank, blank], .gif, "blank.gif").path, redaction: .redact(Redactor()), minConfidence: 0.3, laterFrames: true)
        XCTAssertEqual(r.status, .empty)
        XCTAssertEqual(r.text, "")
    }

    /// Text on the first frame is the read, as before: the later frames are not read.
    func testAFirstFrameWithTextIsTheRead() throws {
        let first = try frame(["first page words here"]), second = try frame(["second page other words"])
        let r = try Pipeline.readImage(path: try file([first, second], .tiff, "pages.tiff").path, redaction: .raw, minConfidence: 0.3, laterFrames: true)
        XCTAssertTrue(r.text.contains("first page"), r.text)
        XCTAssertFalse(r.text.contains("second page"), r.text)
        // One frame, as every screenshot: one read, unchanged.
        let single = try Pipeline.readImage(path: try file([first], .png, "one.png").path, redaction: .raw, minConfidence: 0.3, laterFrames: true)
        XCTAssertEqual(single.text, r.text)
    }

    /// More frames than are read one by one: an error, never a blank read, and at once (the
    /// later frames are not read).
    func testTooManyFramesAfterABlankOneIsAnErrorNotABlankRead() throws {
        XCTAssertEqual(Pipeline.frameLimit, 16)
        let blank = try frame([], width: 400, height: 100)
        let many = try file(Array(repeating: blank, count: Pipeline.frameLimit + 1), .gif, "many.gif")
        XCTAssertThrowsError(try Pipeline.readImage(path: many.path, redaction: .redact(Redactor()), minConfidence: 0.3, laterFrames: true)) { e in
            let failure = e as? OCR.Failure
            XCTAssertNotNil(failure, "\(e)")
            XCTAssertTrue("\(e)".contains("17 frames"), "\(e)")
            XCTAssertTrue("\(e)".contains("not reported as a blank image"), "\(e)")
            XCTAssertEqual(failure?.timedOut, false, "an error, not a timeout")
        }
        // Exactly the limit: every frame is read, and text on the last one is found.
        let atLimit = try file(Array(repeating: blank, count: Pipeline.frameLimit - 1) + [try frame(Self.rows)], .tiff, "limit.tiff")
        XCTAssertTrue(try Pipeline.readImage(path: atLimit.path, redaction: .raw, minConfidence: 0.3, laterFrames: true).text.contains("Deploy log"))
        // With text on the first frame the count does not matter.
        let texted = try file([try frame(["first page words here"])] + Array(repeating: blank, count: Pipeline.frameLimit + 4), .gif, "long.gif")
        XCTAssertTrue(try Pipeline.readImage(path: texted.path, redaction: .raw, minConfidence: 0.3, laterFrames: true).text.contains("first page"))
    }
}
