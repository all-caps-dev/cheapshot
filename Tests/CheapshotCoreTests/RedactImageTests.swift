// Swift. CHE-68 (redact engine plan, P8): `Redact.image` end to end with real Vision, on fixtures
// drawn here with CoreText so each line's ink rectangle is known. Every test in this file calls
// Vision: run it under the Vision lock.
//
// What these pin (mutations M1, M2, M7, M11, M12, Q4, and parity with `mask` and the read path):
//   - the fake key's ink is black in the written bytes, and a normal line is left alone, in every
//     format the engine writes;
//   - no source metadata canary (GPS, camera, software, date, IPTC, XMP, user comment, an embedded
//     magenta thumbnail) survives in any output;
//   - a rotated JPEG comes out upright, with the key black and no orientation tag;
//   - the output container is the source's, and WebP (and AVIF) become PNG with `converted`;
//   - animated GIFs and multi-page TIFFs keep their first frame and report the frame count;
//   - the boxes match `Masker.mask` and the counts match `Pipeline.readImage`.
//
// The fake token is built from parts and is not a real credential. Canary strings are made up.
// HEIC cases skip with a printed reason on a system with no HEIC encoder.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
@testable import CheapshotCore

final class RedactImageTests: XCTestCase {

    // MARK: - Fixture

    static let fakeToken = "ghp_" + "Fake1234Test5678" + "Demo9012Abcd"
    static let normal = "Settings General Appearance"
    static let token = "token " + fakeToken
    static let lines = [normal, token, "build 42 finished"]

    /// An upright picture of `lines` (Menlo, near-black on white, 2 pixels per point like a Retina
    /// screenshot) and where each line's ink landed, in top-left pixel coordinates.
    struct Fixture { var image: CGImage; var ink: [String: CGRect] }

    static func fixture(lines: [String] = RedactImageTests.lines, background: CGColor? = nil) throws -> Fixture {
        let scale: CGFloat = 2, wPt: CGFloat = 900, rowPt: CGFloat = 60
        let w = Int(wPt * scale), h = Int((CGFloat(lines.count) * rowPt + 40) * scale)
        let ctx = try context(w, h)
        ctx.setFillColor(background ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Menlo" as CFString, 22 * scale, nil)
        var ink: [String: CGRect] = [:]
        for (i, s) in lines.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                  kCTForegroundColorAttributeName as NSAttributedString.Key:
                                                                    CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)])
            let line = CTLineCreateWithAttributedString(attr)
            let baselineFromTop = (CGFloat(i) * rowPt + 50) * scale
            ctx.textPosition = CGPoint(x: 40 * scale, y: CGFloat(h) - baselineFromTop)   // CoreGraphics is bottom-left
            // The ink box, read before drawing (CTLineDraw moves the text position), flipped to top-left.
            let b = CTLineGetImageBounds(line, ctx)
            CTLineDraw(line, ctx)
            ink[s] = CGRect(x: b.minX, y: CGFloat(h) - b.maxY, width: b.width, height: b.height)
        }
        return Fixture(image: try XCTUnwrap(ctx.makeImage()), ink: ink)
    }

    static func context(_ w: Int, _ h: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    /// Plain ImageIO bytes: the shape of a file someone drops on the engine, never engine output.
    static func file(_ images: [CGImage], type: String, _ props: [CFString: Any] = [:]) throws -> Data {
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, images.count, nil))
        for image in images { CGImageDestinationAddImage(dest, image, props as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(dest), "fixture \(type)")
        return data as Data
    }

    static func type(_ format: ImageFormat) -> String { ImageEncoder.typeIdentifier(for: format) }

    /// The formats this system writes; HEIC is skipped with a printed reason when it cannot be.
    static var writable: [ImageFormat] {
        ImageFormat.allCases.filter { f in
            let ok = ImageEncoder.canWrite(f)
            if !ok { print("RedactImageTests: skipping \(f.rawValue): this system has no encoder for it") }
            return ok
        }
    }

    static func redact(_ data: Data, options: Redact.Options = Redact.Options()) throws -> Redact.Result {
        try Redact.image(data: data, redactor: Redactor(), options: options)
    }

    func written(_ r: Redact.Result, _ note: String = "", file: StaticString = #filePath, line: UInt = #line) throws -> Redact.Image {
        guard case .written(let image) = r else {
            XCTFail("\(note): expected written, got \(r)", file: file, line: line)
            throw XCTSkip("not written")
        }
        return image
    }

    static func decode(_ data: Data) throws -> CGImage {
        try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil)), 0, nil))
    }

    typealias Pixels = RedactEngineTests.Pixels

    static func pixels(_ image: CGImage) throws -> Pixels { try Pixels(image) }

    /// The brightest channel inside `r` shrunk by `inset`: black paint is near 0.
    static func brightest(_ p: Pixels, _ r: CGRect, inset: CGFloat) -> UInt8 {
        p.worst(in: r.insetBy(dx: inset, dy: inset)).brightest
    }

    /// Share of pixels in `r` whose brightest channel is at or under 8.
    static func darkShare(_ p: Pixels, _ r: CGRect) -> Double { p.worst(in: r, dark: 8).darkShare }

    /// Mean absolute difference per channel between two same-size images inside `r`.
    static func meanDiff(_ a: Pixels, _ b: Pixels, _ r: CGRect) -> Double {
        let q = r.integral.intersection(CGRect(x: 0, y: 0, width: a.width, height: a.height))
        var sum = 0, n = 0
        for y in Int(q.minY)..<Int(q.maxY) { for x in Int(q.minX)..<Int(q.maxX) {
            let i = (y * a.width + x) * 4
            for c in 0..<3 { sum += abs(Int(a.rgba[i + c]) - Int(b.rgba[i + c])); n += 1 }
        } }
        return n == 0 ? 0 : Double(sum) / Double(n)
    }

    /// Asserts the key's ink is black and the normal line is not painted, in `out` against `ref`.
    func assertKeyBlackNormalUntouched(_ out: CGImage, _ ref: CGImage, ink: [String: CGRect], format: ImageFormat,
                                       note: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let p = try Self.pixels(out), r = try Self.pixels(ref)
        let key = try XCTUnwrap(ink[Self.token])
        let ceiling = Verify.blackCeiling(for: format)
        // Lossy formats smear 2 px of the neighbour in at the paint's edge; the ink sits well inside the padding.
        XCTAssertLessThanOrEqual(Self.brightest(p, key, inset: 0), ceiling, "\(note): key ink not black", file: file, line: line)
        // The padding (at least 4 px past Vision's box, which holds the ink) is black too
        // (mutation M2): the ink grown by 4 px in lossless formats, by 2 px in lossy ones, where
        // the outer 2 px of the paint may take the neighbour's colour.
        let grow: CGFloat = format.isLossy ? 2 : 4
        XCTAssertLessThanOrEqual(Self.brightest(p, key.insetBy(dx: -grow, dy: -grow), inset: 0), ceiling,
                                 "\(note): the paint has no padding around the key", file: file, line: line)
        let normal = try XCTUnwrap(ink[Self.normal])
        XCTAssertLessThan(Self.darkShare(p, normal), 0.5, "\(note): normal line looks painted", file: file, line: line)
        let diff = Self.meanDiff(p, r, normal.insetBy(dx: -4, dy: -4))
        let bound: Double = [.png, .tiff, .bmp].contains(format) ? 0 : format == .gif ? 2 : 4
        print("RedactImageTests: \(note): normal line mean diff \(String(format: "%.2f", diff)), key brightest \(Self.brightest(p, key, inset: 0))")
        XCTAssertLessThanOrEqual(diff, bound, "\(note): normal line changed", file: file, line: line)
    }

    // MARK: - Pixels (M1, M2)

    /// Every format: the key's ink rectangle is black in the written bytes and the normal line is
    /// within the format's bound of the source (exact for PNG, TIFF and BMP).
    func testKeyRectIsBlackAndNormalLineUntouchedInEveryFormat() throws {
        let fx = try Self.fixture()
        for format in Self.writable {
            let source = try Self.file([fx.image], type: Self.type(format))
            let image = try written(try Self.redact(source), "\(format)")
            XCTAssertEqual(image.reason, .masked, "\(format)")
            XCTAssertEqual(image.format, format)
            XCTAssertFalse(image.converted)
            XCTAssertEqual(image.width, fx.image.width); XCTAssertEqual(image.height, fx.image.height)
            // The reference is the source as decoded (a GIF's palette, a JPEG's own loss), so the
            // bound measures what the engine changed.
            try assertKeyBlackNormalUntouched(try Self.decode(image.data), try Self.decode(source), ink: fx.ink, format: format, note: "\(format)")
        }
    }

    // MARK: - Metadata (M7, M12)

    static let canaries = ["FakeCamMake", "FakeCamModel", "FakeSoftwareX", "2026:11:24 01:03:00", "FakeTownIPTC",
                           "FakeTownXMP", "FakeUserComment"]

    static var canaryProps: [CFString: Any] {
        [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7557, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 73.8831, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: canaries[0], kCGImagePropertyTIFFModel: canaries[1],
                                             kCGImagePropertyTIFFSoftware: canaries[2]],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: canaries[3],
                                             kCGImagePropertyExifUserComment: canaries[6]],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: canaries[4]],
            kCGImageDestinationEmbedThumbnail: true,
        ]
    }

    /// `image` written as `type` with every canary: the properties above, an XMP city, and an
    /// embedded thumbnail where the format takes one.
    static func canarySource(_ image: CGImage, type: String) throws -> Data {
        let first = try file([image], type: type, canaryProps)
        let src = try XCTUnwrap(CGImageSourceCreateWithData(first as CFData, nil))
        let meta = try XCTUnwrap(CGImageMetadataCreateMutableCopy(CGImageSourceCopyMetadataAtIndex(src, 0, nil) ?? CGImageMetadataCreateMutable()))
        _ = CGImageMetadataSetValueWithPath(meta, nil, "photoshop:City" as CFString, canaries[5] as CFString)
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, type as CFString, 1, nil))
        CGImageDestinationAddImageAndMetadata(dest, image, meta, [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    /// The JPEG segments between SOI and SOS as (marker, whole segment bytes). Fixture JPEGs only.
    static func segments(_ jpeg: Data) -> [(marker: UInt8, bytes: Data)] {
        let b = [UInt8](jpeg)
        var out: [(UInt8, Data)] = [], i = 2
        while i + 4 <= b.count, b[i] == 0xFF, b[i + 1] != 0xDA {
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            out.append((b[i + 1], Data(b[i..<(i + 2 + len)])))
            i += 2 + len
        }
        return out
    }

    /// A JPEG of `image` carrying an Exif APP1 whose embedded thumbnail is solid magenta (taken
    /// from a magenta picture written with the canaries and a thumbnail), plus the XMP city.
    static func magentaThumbnailJPEG(_ image: CGImage) throws -> Data {
        let ctx = try context(400, 300)
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let magenta = try canarySource(try XCTUnwrap(ctx.makeImage()), type: UTType.jpeg.identifier)
        let main = try file([image], type: UTType.jpeg.identifier)
        // SOI, then the magenta file's APP1 segments (Exif with the thumbnail, and XMP), then the
        // main file's own segments after its SOI.
        var spliced = Data([0xFF, 0xD8])
        for s in segments(magenta) where s.marker == 0xE1 { spliced.append(s.bytes) }
        spliced.append(main.dropFirst(2))
        return spliced
    }

    /// Each canary string in ASCII, UTF-16 little-endian and big-endian.
    static func encodings(_ s: String) -> [Data] {
        [Data(s.utf8), s.data(using: .utf16LittleEndian)!, s.data(using: .utf16BigEndian)!]
    }

    /// No canary survives in any output: no canary string in the bytes in any encoding, no
    /// metadata kind ImageIO can see, no thumbnail, one SOI in a JPEG, no magenta pixel.
    func testNoSourceCanarySurvivesInAnyFormat() throws {
        let fx = try Self.fixture()
        var sources: [(String, ImageFormat, Data)] = []
        for format in Self.writable { sources.append((format.rawValue, format, try Self.canarySource(fx.image, type: Self.type(format)))) }
        sources.append(("jpeg with a magenta thumbnail", .jpeg, try Self.magentaThumbnailJPEG(fx.image)))
        for (name, format, source) in sources {
            // The fixture really carries canaries (ImageIO keeps most of them in these formats).
            let found = ImageMetadata.kinds(in: try XCTUnwrap(CGImageSourceCreateWithData(source as CFData, nil)))
            print("RedactImageTests: canary source \(name) has \(found)")
            if [.jpeg, .tiff, .png, .heic].contains(format) { XCTAssertTrue(found.contains("gps"), "\(name): fixture lost its GPS") }
            if name.contains("magenta") { XCTAssertTrue(found.contains("thumbnail"), "\(name): fixture lost its thumbnail") }

            let image = try written(try Self.redact(source), name)
            XCTAssertEqual(image.metadataFound, found, "\(name): metadata_found lists the source's kinds")
            let out = image.data
            for canary in Self.canaries {
                for encoded in Self.encodings(canary) { XCTAssertNil(out.range(of: encoded), "\(name): \(canary) survived") }
            }
            let src = try XCTUnwrap(CGImageSourceCreateWithData(out as CFData, nil))
            XCTAssertEqual(ImageMetadata.kinds(in: src), [], "\(name)")
            XCTAssertEqual(ImageMetadata.violations(in: out, format: format, width: image.width, height: image.height), [], "\(name)")
            if format == .jpeg {
                let b = [UInt8](out)
                XCTAssertEqual((0..<(b.count - 1)).filter { b[$0] == 0xFF && b[$0 + 1] == 0xD8 }.count, 1, "\(name): one SOI")
            }
            // No magenta anywhere in the output picture (the fixture has none of its own).
            let p = try Self.pixels(try Self.decode(out))
            var magenta = 0
            for i in stride(from: 0, to: p.rgba.count, by: 4) where p.rgba[i] > 200 && p.rgba[i + 1] < 60 && p.rgba[i + 2] > 200 { magenta += 1 }
            XCTAssertEqual(magenta, 0, "\(name)")
        }
    }

    // MARK: - Orientation (M11)

    /// A JPEG stored turned, with EXIF orientation 6: written upright at the upright size, the key
    /// black where the upright fixture has it, and no orientation tag.
    func testRotatedJPEGIsWrittenUprightWithTheKeyBlack() throws {
        let fx = try Self.fixture()
        let w = fx.image.width, h = fx.image.height
        // Stored pixels: the upright picture turned a quarter so that orientation 6 (turn 90
        // degrees clockwise to display) puts it back. The same transform ImageLoader undoes for 8.
        let ctx = try Self.context(h, w)
        ctx.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0))
        ctx.draw(fx.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let stored = try XCTUnwrap(ctx.makeImage())
        let source = try Self.file([stored], type: UTType.jpeg.identifier, [kCGImagePropertyOrientation: 6])
        // Fixture check: ImageIO's own reading of the file is the upright picture.
        let upright = try XCTUnwrap(ImageLoader.load(data: source))
        XCTAssertEqual(upright.width, w); XCTAssertEqual(upright.height, h)
        XCTAssertLessThan(Self.meanDiff(try Self.pixels(upright), try Self.pixels(fx.image), CGRect(x: 0, y: 0, width: w, height: h)), 3,
                          "fixture: orientation 6 does not undo the stored turn")

        let image = try written(try Self.redact(source))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.width, w); XCTAssertEqual(image.height, h)
        let out = try Self.decode(image.data)
        XCTAssertEqual(out.width, w); XCTAssertEqual(out.height, h)
        try assertKeyBlackNormalUntouched(out, upright, ink: fx.ink, format: .jpeg, note: "rotated jpeg")
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(image.data as CFData, nil)), 0, nil) as? [String: Any])
        XCTAssertTrue(props["Orientation"] == nil || (props["Orientation"] as? NSNumber)?.intValue == 1, "orientation tag left in")
        let tiffOrientation = (props["{TIFF}"] as? [String: Any])?["Orientation"] as? NSNumber
        XCTAssertTrue(tiffOrientation == nil || tiffOrientation?.intValue == 1, "TIFF orientation tag left in")
    }

    // MARK: - Container (Q4)

    /// The output container is the source's for every writable format; WebP and AVIF are read
    /// and written as PNG with `converted`.
    func testOutputContainerEqualsTheSourceAndWebPBecomesPNG() throws {
        let fx = try Self.fixture()
        for format in Self.writable {
            let image = try written(try Self.redact(try Self.file([fx.image], type: Self.type(format))), "\(format)")
            XCTAssertEqual(image.format, format)
            XCTAssertEqual(CGImageSourceCreateWithData(image.data as CFData, nil).flatMap(CGImageSourceGetType) as String?, Self.type(format))
            XCTAssertFalse(image.converted, "\(format)")
        }
        // WebP: ImageIO cannot write it, so the fixture is a small lossless file (RedactEngineTests.webP).
        let webp = try written(try Self.redact(RedactEngineTests.webP), "webp")
        XCTAssertEqual(webp.sourceFormat, "webp")
        XCTAssertEqual(webp.format, .png)
        XCTAssertTrue(webp.converted)
        XCTAssertEqual(CGImageSourceCreateWithData(webp.data as CFData, nil).flatMap(CGImageSourceGetType) as String?, UTType.png.identifier)
        // AVIF, where this system can write one: the text fixture, masked, as a PNG.
        let avif = "public.avif"
        if (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(avif) {
            let source = try Self.file([fx.image], type: avif)
            let image = try written(try Self.redact(source), "avif")
            XCTAssertEqual(image.sourceFormat, "avif")
            XCTAssertEqual(image.format, .png)
            XCTAssertTrue(image.converted)
            XCTAssertEqual(image.reason, .masked)
            try assertKeyBlackNormalUntouchedLossySource(try Self.decode(image.data), try Self.decode(source), ink: fx.ink)
        } else {
            print("RedactImageTests: skipping AVIF: this system cannot write it")
        }
    }

    /// Like `assertKeyBlackNormalUntouched` for a PNG made from a lossy source: the key is black
    /// (PNG keeps paint exact) and the normal line equals the decoded source.
    func assertKeyBlackNormalUntouchedLossySource(_ out: CGImage, _ ref: CGImage, ink: [String: CGRect]) throws {
        let p = try Self.pixels(out), r = try Self.pixels(ref)
        XCTAssertEqual(Self.brightest(p, try XCTUnwrap(ink[Self.token]), inset: 0), 0)
        XCTAssertEqual(Self.meanDiff(p, r, try XCTUnwrap(ink[Self.normal])), 0)
    }

    // MARK: - Frames

    /// An animated GIF and a multi-page TIFF: the first frame is written (key black), the result
    /// reports the source's frame count, and the output holds one frame.
    func testAnimatedGIFAndMultiPageTIFFReportFrames() throws {
        let fx = try Self.fixture()
        let other = try Self.fixture(lines: ["second frame", "nothing to see"]).image
        // Same size as the first frame: draw the second fixture's text into a canvas of fx's size.
        let ctx = try Self.context(fx.image.width, fx.image.height)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: fx.image.width, height: fx.image.height))
        ctx.draw(other, in: CGRect(x: 0, y: fx.image.height - other.height, width: other.width, height: other.height))
        let second = try XCTUnwrap(ctx.makeImage())
        for (format, frames) in [(ImageFormat.gif, 3), (.tiff, 2)] {
            let source = try Self.file(Array([fx.image, second, second].prefix(frames)), type: Self.type(format))
            let image = try written(try Self.redact(source), "\(format)")
            XCTAssertEqual(image.frames, frames, "\(format)")
            XCTAssertEqual(CGImageSourceGetCount(try XCTUnwrap(CGImageSourceCreateWithData(image.data as CFData, nil))), 1, "\(format)")
            XCTAssertEqual(image.reason, .masked, "\(format): the first frame (with the key) was the one read")
            try assertKeyBlackNormalUntouched(try Self.decode(image.data), try Self.decode(source), ink: fx.ink, format: format, note: "\(format) frames")
        }
    }

    // MARK: - Review of 10bef2a (fixtures from the review's probes K, A, B and C)

    static let words = ["deploy", "cluster", "restart", "service", "health", "check", "passed", "warning", "timeout", "retry", "queue", "worker",
                        "database", "migration", "index", "cache", "storage", "volume", "network", "gateway", "certificate", "renewed", "backup",
                        "finished", "started", "pending", "release", "branch", "merged", "review", "pipeline", "artifact", "uploaded", "the", "and",
                        "for", "with", "after", "before", "on", "in", "to", "of", "was", "is", "has", "been", "at", "by", "from"]
    static let exportLine = "export GITHUB_TOKEN=" + fakeToken

    /// Probe K's page: `rows` rows of varied words (a fixed pseudo-random sequence), a bold
    /// heading every `every` rows, the fake token on one body row two thirds down. Returns the
    /// picture and the token row's ink rectangle.
    static func page(w: Int, rows n: Int, bodyPx: CGFloat, headPx: CGFloat, rowPx: Int, every: Int, font name: String) throws -> (CGImage, CGRect) {
        let tokenAt = n * 2 / 3 + 1
        let h = n * rowPx + 40
        let c = try context(w, h)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var ink = CGRect.zero
        var seed: UInt64 = 42
        func sentence(_ count: Int) -> String {
            (0..<count).map { _ -> String in
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return words[Int((seed >> 33) % UInt64(words.count))]
            }.joined(separator: " ")
        }
        for i in 0..<n {
            let head = i % every == 0
            let font = CTFontCreateWithName((head ? "Helvetica-Bold" : name) as CFString, head ? headPx : bodyPx, nil)
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let count = 4 + Int((seed >> 40) % 9)
            let s = i == tokenAt ? exportLine : head ? sentence(3).capitalized : sentence(count)
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                   kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1)])
            let line = CTLineCreateWithAttributedString(attr)
            c.textPosition = CGPoint(x: 40 + CGFloat((seed >> 50) % 3) * bodyPx * 2, y: CGFloat(h) - CGFloat(i * rowPx + rowPx))
            if i == tokenAt { let b = CTLineGetImageBounds(line, c); ink = CGRect(x: b.minX, y: CGFloat(h) - b.maxY, width: b.width, height: b.height) }
            CTLineDraw(line, c)
        }
        return (try XCTUnwrap(c.makeImage()), ink)
    }

    /// Finding 1, live, on the banded read (CHE-133, CHE-203). On the old branch these four
    /// large captures were refused as `unread`: Vision's whole-image accurate pass returned far
    /// fewer lines than the fast probe and the token went unread. The checked read is banded now,
    /// so the same captures are read in full: the token is counted and painted, and the written
    /// copy has the token row black. The thin gate itself (a thin checked read or a failed probe
    /// is `unread`, never written) is pinned with stub OCR in
    /// `RedactEngineTests.testThinCheckedReadOrFailedFastProbeIsUnread`, because no live fixture
    /// reads thin through the banded read. Every screen, large or not, must come out masked with
    /// the token row black; none may be written with the token readable.
    ///
    /// The engine's reads run on `coverageOCR` (100 s per read), not the 25 s production budget:
    /// this test checks what the engine paints on large pages, not how fast it reads them. On the
    /// CI runner's virtualized Vision, with no Neural Engine, the first read of the 2880x5800 page
    /// spent the whole 25 s (PR #185, run 47512829633, attempt 1, 27 s into the test), where
    /// Apple-silicon Vision takes 3 to 5 s per read. `OCRBandingTests.budget()` has the same reason
    /// and numbers; `VisionGateTests` pins the 25 s itself.
    func testLargeCapturesAndScreensAreMaskedWithTheTokenRowBlack() throws {
        // (name, width, rows, body px, heading px, row px, heading every, font)
        let pages: [(String, Int, Int, CGFloat, CGFloat, Int, Int, String)] = [
            ("retina full page 2880x5800", 2880, 120, 30, 72, 48, 12, "Helvetica"),
            ("1x full page 1440x4840", 1440, 200, 15, 36, 24, 12, "Helvetica"),
            ("1x full page 1440x9640", 1440, 400, 15, 36, 24, 12, "Helvetica"),
            ("1x screen 1920x1080 Menlo 13", 1920, 52, 13, 13, 20, 100000, "Menlo"),
            ("retina screen Menlo", 2880, 44, 26, 26, 40, 100000, "Menlo"),
            ("retina screen Helvetica", 2880, 44, 26, 26, 40, 100000, "Helvetica"),
            ("1x screen Helvetica 13", 1920, 52, 13, 13, 20, 100000, "Helvetica"),
            ("1x QHD screen Helvetica 14", 2560, 63, 14, 14, 22, 100000, "Helvetica"),
        ]
        for (name, w, rows, body, head, row, every, font) in pages {
            let (img, ink) = try Self.page(w: w, rows: rows, bodyPx: body, headPx: head, rowPx: row, every: every, font: font)
            let source = try Self.file([img], type: UTType.png.identifier)
            let image = try written(try Redact.image(data: source, redactor: Redactor(), options: Redact.Options(), ocr: Self.coverageOCR), name)
            XCTAssertEqual(image.reason, .masked, name)
            XCTAssertGreaterThanOrEqual(image.report.counts["GITHUB_PAT"] ?? 0, 1, "\(name): the checked read counted the token")
            let p = try Self.pixels(try Self.decode(image.data))
            XCTAssertEqual(Self.brightest(p, ink, inset: 0), 0, "\(name): token row not black")
        }
    }

    /// `RedactOCR.live` with every read on `OCRBandingTests.budget()` (100 s, 300 s on the
    /// Simulator): the same readers, recognizers and floors, only a longer clock, for tests that
    /// check what the engine paints on pages the CI runner's Vision cannot read in 25 s. Verify's
    /// re-read goes through the same source, so it gets the same budget. Each closure starts a fresh
    /// budget, as `.live` does with `ReadBudget()`.
    static let coverageOCR = RedactOCR(
        checked: OCRBandingTests.visionSource.checked,
        scan: { try Masker.scan(in: $0, redactor: $1, minConfidence: $2, ocr: OCRBandingTests.visionSource, floorRead: true) },
        fast: { try OCR.fastLines(image: $0, minConfidence: $1, budget: OCRBandingTests.budget()) })

    /// Text drawn with no background (alpha 0 around the glyphs), Menlo 44 px like probe A.
    static func transparentText(_ lines: [(String, CGColor)], width w: Int = 1800, extra: Int = 40) throws -> CGImage {
        let rowPt = 60
        let h = (lines.count * rowPt + extra) * 2
        let c = try context(w, h)
        let font = CTFontCreateWithName("Menlo" as CFString, 44, nil)
        for (i, l) in lines.enumerated() {
            let attr = NSAttributedString(string: l.0, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                     kCTForegroundColorAttributeName as NSAttributedString.Key: l.1])
            c.textPosition = CGPoint(x: 80, y: CGFloat(h) - CGFloat(i * rowPt + 50) * 2)
            CTLineDraw(CTLineCreateWithAttributedString(attr), c)
        }
        return try XCTUnwrap(c.makeImage())
    }

    /// Every written output is opaque everywhere, and Vision reading it finds no part of the token.
    func assertOpaqueAndTokenUnread(_ image: Redact.Image, _ note: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let decoded = try Self.decode(image.data)
        let p = try Self.pixels(decoded)
        XCTAssertEqual(p.worst(in: CGRect(x: 0, y: 0, width: p.width, height: p.height)).minAlpha, 255, "\(note): output keeps alpha", file: file, line: line)
        let read = try OCR.recognize(image: decoded, minConfidence: 0).lines.map(\.text)
        XCTAssertFalse(read.contains(where: { $0.contains("Fake1234") || $0.contains("Demo9012") }), "\(note): token readable: \(read)", file: file, line: line)
    }

    /// Finding 2, live: probe A (dark token, blue lines, transparent background) in every format
    /// and under both policies, probe B (only dark text, full size and as a 180 px strip) and
    /// probe C (text kept in the colour of alpha-1 pixels) are masked or refused, never written
    /// with the token readable, and every written output is opaque.
    func testTransparentSourcesAreFlattenedBeforeAnyRead() throws {
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1), blue = CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        // A: every writable format, and the mask policy.
        let a = try Self.file([try Self.transparentText([("Settings General", blue), (Self.token, black), ("build 42 finished", blue)])],
                              type: UTType.png.identifier)
        var runs: [(String, Redact.Options)] = Self.writable.map { f in var o = Redact.Options(); o.output = .fixed(f); return ("A \(f)", o) }
        var mask = Redact.Options(); mask.policy = .mask
        runs.append(("A mask policy", mask))
        for (name, options) in runs {
            let r = try Self.redact(a, options: options)
            guard case .written(let image) = r else { print("RedactImageTests: \(name): \(r)"); continue }
            XCTAssertEqual(image.reason, .masked, name)
            try assertOpaqueAndTokenUnread(image, name)
        }
        // B: only dark text, big and as a strip.
        for (name, img) in [("B big", try Self.transparentText([("Settings General", black), (Self.token, black), ("x", black)])),
                            ("B strip", try Self.transparentText([(Self.token, black)], extra: 30))] {
            let r = try Self.redact(try Self.file([img], type: UTType.png.identifier))
            guard case .written(let image) = r else { print("RedactImageTests: \(name): \(r)"); continue }
            XCTAssertEqual(image.reason, .masked, name)
            try assertOpaqueAndTokenUnread(image, name)
        }
        // C: white text on black, then every pixel made alpha 1 with its straight colour kept.
        let opaque = try Self.transparentText([("Settings General", white), (Self.token, white), ("x", white)])
        let ctx = try Self.context(opaque.width, opaque.height)
        ctx.setFillColor(black); ctx.fill(CGRect(x: 0, y: 0, width: opaque.width, height: opaque.height))
        ctx.draw(opaque, in: CGRect(x: 0, y: 0, width: opaque.width, height: opaque.height))
        var straight = try Self.pixels(try XCTUnwrap(ctx.makeImage())).rgba
        for i in stride(from: 0, to: straight.count, by: 4) {
            let v: UInt8 = straight[i] > 127 ? 255 : 0
            straight[i] = v; straight[i + 1] = v; straight[i + 2] = v; straight[i + 3] = 1
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(straight) as CFData))
        let lowAlpha = try XCTUnwrap(CGImage(width: opaque.width, height: opaque.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                             bytesPerRow: opaque.width * 4, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                             bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
                                             decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let r = try Self.redact(try Self.file([lowAlpha], type: UTType.png.identifier))
        print("RedactImageTests: C: \(r)")
        if case .written(let image) = r {
            try assertOpaqueAndTokenUnread(image, "C")
            // On white, alpha-1 text differs from its background by one level (255 against 254):
            // BlankCheck's tolerance calls that uniform, and a levels stretch would show the text.
            // A blank copy is written as one flat colour, so nothing under the tolerance survives.
            XCTAssertEqual(image.reason, .blank)
            let p = try Self.pixels(try Self.decode(image.data))
            let first = Array(p.rgba[0..<4])
            var other = 0
            for i in stride(from: 0, to: p.rgba.count, by: 4) where Array(p.rgba[i..<(i + 4)]) != first { other += 1 }
            XCTAssertEqual(other, 0, "C: a blank copy is one flat colour")
        }
    }

    // MARK: - Re-probe of f21a1f3 (probes T, O and Q)

    /// The output's token band (rows 150 to 240 of `transparentText`) with its levels stretched
    /// to the full range, read by Vision: text a few levels off white becomes black on white.
    static func stretchedBandRead(_ image: CGImage) throws -> [String] {
        let p = try pixels(image)
        let band = 150..<min(240, p.height)
        var lo: UInt8 = 255, hi: UInt8 = 0
        for y in band { for x in 0..<p.width { let v = p.rgba[(y * p.width + x) * 4]; lo = min(lo, v); hi = max(hi, v) } }
        guard hi > lo else { return [] }   // a flat band holds nothing
        var st = p.rgba
        for i in 0..<st.count where i % 4 != 3 { st[i] = UInt8(max(0, min(255, (Int(st[i]) - Int(lo)) * 255 / (Int(hi) - Int(lo))))) }
        let ctx = try XCTUnwrap(CGContext(data: &st, width: p.width, height: p.height, bitsPerComponent: 8, bytesPerRow: p.width * 4,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let crop = try XCTUnwrap(try XCTUnwrap(ctx.makeImage()).cropping(to: CGRect(x: 0, y: band.lowerBound, width: p.width, height: band.count)))
        return try OCR.recognize(image: crop, minConfidence: 0).lines.map(\.text)
    }

    /// Off-white text on a transparent background: flattened onto white it is a few levels off
    /// white and no pass on the white composite reads it, so the engine also scans the black
    /// composite (and the coverage picture, for a mark at alpha 3/255 that is invisible over
    /// black too) and paints the union. Probe T at greys 250 and 253, probe O's white token and
    /// alpha-3 token: masked, and the token band does not read even after a levels stretch.
    /// White text alone is either masked or written with nothing left to stretch.
    func testOffWhiteAndFaintAlphaTextOnTransparentIsMasked() throws {
        let blue = CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        func grey(_ v: CGFloat, alpha: CGFloat = 1) -> CGColor { CGColor(red: v / 255, green: v / 255, blue: v / 255, alpha: alpha) }
        let cases: [(String, CGColor)] = [("grey 250", grey(250)), ("grey 253", grey(253)), ("white", grey(255)),
                                          ("black at alpha 3/255", grey(0, alpha: 3.0 / 255))]
        for (name, colour) in cases {
            let img = try Self.transparentText([("Settings General", blue), (Self.token, colour), ("build 42 finished", blue)])
            let image = try written(try Self.redact(try Self.file([img], type: UTType.png.identifier)), name)
            XCTAssertEqual(image.reason, .masked, name)
            let out = try Self.decode(image.data)
            try assertOpaqueAndTokenUnread(image, name)
            let stretched = try Self.stretchedBandRead(out)
            XCTAssertFalse(stretched.contains(where: { $0.contains("Fake1234") || $0.contains("Demo9012") }), "\(name): readable after a stretch: \(stretched)")
        }
        // White text alone on transparent.
        let only = try Self.transparentText([("Settings General", grey(255)), (Self.token, grey(255))])
        let r = try Self.redact(try Self.file([only], type: UTType.png.identifier))
        if case .written(let image) = r {
            try assertOpaqueAndTokenUnread(image, "white text only")
            XCTAssertTrue(try Self.stretchedBandRead(try Self.decode(image.data)).filter { $0.contains("Fake1234") }.isEmpty, "white text only")
        }
        print("RedactImageTests: white text only on transparent: \(r)")
    }

    /// The thin-read check needs at least 5 probe lines: the repo's own OCR probe fixture (fast
    /// 3 lines, accurate 2) and a small text-free photo (fast "*", accurate nothing) are not
    /// refused for it. Each skips with a printed reason where its file is missing.
    func testSmallProbesAreNotThinReads() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Also unchanged by round 5's fast-line paint: the fixture's two fast fragments lie inside
        // its accurate line, and the photo's one fast "line" is "*" (no letter or digit).
        let fixtures: [(URL, WrittenReason)] = [(repo.appendingPathComponent("ci/windows/ocr-probe/fixture.png"), .noMatches),
                                                (URL(fileURLWithPath: "/System/Library/Desktop Pictures/.thumbnails/The Cliffs.heic"), .noText)]
        for (url, expected) in fixtures {
            guard let data = FileManager.default.contents(atPath: url.path) else {
                print("RedactImageTests: skipping \(url.lastPathComponent): not on this system"); continue
            }
            let r = try Self.redact(data)
            print("RedactImageTests: \(url.lastPathComponent): \(r)")
            let image = try written(r, url.lastPathComponent)
            XCTAssertEqual(image.reason, expected, url.lastPathComponent)
            XCTAssertEqual(image.boxes, [], url.lastPathComponent)
        }
    }

    // MARK: - Round 5 (probe X: sparse screens)

    /// Probe X's screen: white `w` x `h`, three Menlo lines near `yFrac` of the height, starting
    /// at x 640 (the probe's third column): words, the export line, words. The words come from
    /// the probe's own sequence for `seed`. Returns the picture and the token's ink rectangle.
    static func sparseScreen(w: Int, h: Int, px: CGFloat, yFrac: CGFloat, seed start: UInt64) throws -> (CGImage, CGRect) {
        let c = try context(w, h)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var seed = start
        func words(_ n: Int) -> String {
            (0..<n).map { _ -> String in
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Self.words[Int((seed >> 33) % UInt64(Self.words.count))]
            }.joined(separator: " ")
        }
        let grey = CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
        let font = CTFontCreateWithName("Menlo" as CFString, px, nil)
        func draw(_ s: String, baseline: CGFloat) -> CGRect {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font, kCTForegroundColorAttributeName as NSAttributedString.Key: grey]))
            c.textPosition = CGPoint(x: 640, y: CGFloat(h) - baseline)
            let b = CTLineGetImageBounds(line, c)
            CTLineDraw(line, c)
            return CGRect(x: b.minX, y: CGFloat(h) - b.maxY, width: b.width, height: b.height)
        }
        let y0 = CGFloat(h) * yFrac, row = (px * 1.6).rounded()
        _ = draw(words(5), baseline: y0)
        let ink = draw(Self.exportLine, baseline: y0 + row)
        _ = draw(words(6), baseline: y0 + 2 * row)
        return (try XCTUnwrap(c.makeImage()), ink)
    }

    /// The sparse screens where the accurate read returned the two neighbours and not the token
    /// row (fast probe 3 lines, under the 5-line minimum of the ratio check): the unaccounted
    /// fast line is painted, so the copy is masked with the token black.
    func testSparseScreenWithAMissedRowIsMasked() throws {
        for (px, seed) in [(CGFloat(13), UInt64(909)), (14, 924)] {
            let (img, ink) = try Self.sparseScreen(w: 2560, h: 1440, px: px, yFrac: 0.9, seed: seed)
            let r = try Self.redact(try Self.file([img], type: UTType.png.identifier))
            guard case .written(let image) = r else {
                print("RedactImageTests: sparse 2560x1440 \(px)px: \(r)"); continue   // a refusal is also safe
            }
            XCTAssertEqual(image.reason, .masked, "\(px)px")
            let p = try Self.pixels(try Self.decode(image.data))
            // The token itself (the right part of the export line) must be black.
            let token = CGRect(x: ink.minX + ink.width * 0.55, y: ink.minY, width: ink.width * 0.45, height: ink.height).insetBy(dx: 1, dy: 1)
            XCTAssertGreaterThanOrEqual(p.worst(in: token, dark: 8).darkShare, 0.98, "\(px)px: token not painted")
        }
    }

    /// Round 5, item 2 (measured): 1920x1080, Menlo 13 px, the export line read with full
    /// confidence as other words in every accurate pass. The fast read's own text goes through
    /// the rules; this records whether that is enough to paint the token.
    func testConfidentMisreadOnASparseScreen() throws {
        let (img, ink) = try Self.sparseScreen(w: 1920, h: 1080, px: 13, yFrac: 0.9, seed: 903)
        let flat = try Redact.onWhite(img)
        let fastRow = ((try OCR.fastLines(image: flat, minConfidence: RedactDefaults.minConfidence, budget: ReadBudget())) ?? []).filter { $0.bbox.maxY > ink.minY && $0.bbox.minY < ink.maxY }.map(\.text)
        let r = try Self.redact(try Self.file([img], type: UTType.png.identifier))
        var painted = "refused"
        if case .written(let image) = r {
            let p = try Self.pixels(try Self.decode(image.data))
            let token = CGRect(x: ink.minX + ink.width * 0.55, y: ink.minY, width: ink.width * 0.45, height: ink.height).insetBy(dx: 1, dy: 1)
            painted = p.worst(in: token, dark: 8).darkShare >= 0.98 ? "painted" : "NOT PAINTED"
        }
        print("RedactImageTests: misread 1920x1080 13px: fast read of the token row \(fastRow); result \(r); token \(painted)")
        XCTAssertNotEqual(painted, "NOT PAINTED", "the confident misread leaks")
    }

    // MARK: - Facts the decision sees (bot review)

    /// Runs `redact` and returns the result with the facts the engine handed to `decide`.
    static func redactRecordingFacts(_ data: Data) throws -> (Redact.Result, RedactFacts?) {
        var seen: RedactFacts?
        Redact.decideObserver = { seen = $0 }
        defer { Redact.decideObserver = nil }
        return (try redact(data), seen)
    }

    /// `RedactOutcome` rows 1, 2, 6 and 8 rely on `anyPassLineCount` being the most lines any
    /// confidence-0 pass saw, re-reads included, never fewer than the checked read. Real Vision
    /// on (a) a dense screenshot and (b) a photo-like picture (not screenshot-like) with text:
    /// the facts reaching `decide` hold anyPassLineCount >= checkedLineCount > 0.
    func testAnyPassLineCountCoversTheCheckedReadOnRealImages() throws {
        // (a) Dense: probe K's retina screen, 44 rows of Helvetica.
        let (dense, _) = try Self.page(w: 2880, rows: 44, bodyPx: 26, headPx: 26, rowPx: 40, every: 100000, font: "Helvetica")
        // (b) Photo-like: repeatable colour noise (so not screenshot-like) with a white label of
        // three text lines across a fifth of it.
        let w = 1600, h = 1000
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        var seed: UInt32 = 0x2545_F491
        for i in 0..<(w * h) { for c in 0..<3 { seed = seed &* 1_664_525 &+ 1_013_904_223; rgba[i * 4 + c] = UInt8(truncatingIfNeeded: seed >> 24) } }
        let noise = try ImageEncoderTests.image(rgba: rgba, width: w, height: h)
        let ctx = try Self.context(w, h)
        ctx.draw(noise, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 100, y: 400, width: 1400, height: 200))
        let font = CTFontCreateWithName("Helvetica" as CFString, 40, nil)
        for (i, s) in ["Harbour Street Market", "Open daily 8am to 6pm", "Fresh bread and coffee"].enumerated() {
            ctx.textPosition = CGPoint(x: 140, y: 550 - CGFloat(i) * 60)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
        }
        let photo = try XCTUnwrap(ctx.makeImage())
        XCTAssertFalse(OCR.isScreenshotLike(photo), "fixture (b) must not look like a screenshot")
        XCTAssertTrue(OCR.isScreenshotLike(dense), "fixture (a) must look like a screenshot")

        for (name, img) in [("dense screenshot", dense), ("photo with text", photo)] {
            let (r, facts) = try Self.redactRecordingFacts(try Self.file([img], type: UTType.png.identifier))
            let f = try XCTUnwrap(facts, "\(name): never reached decide: \(r)")
            print("RedactImageTests: \(name): checked \(f.checkedLineCount), any pass \(f.anyPassLineCount), boxes \(f.boxCount), screenshotLike \(f.screenshotLike)")
            XCTAssertGreaterThan(f.checkedLineCount, 0, name)
            XCTAssertGreaterThanOrEqual(f.anyPassLineCount, f.checkedLineCount, name)
            XCTAssertEqual(f.screenshotLike, name == "dense screenshot", name)
        }
    }

    // MARK: - Parity (parity plan 7.1)

    /// For one PNG: the engine paints the same boxes `Masker.mask` paints, and reports the same
    /// counts as `Pipeline.readImage` (what `cheapshot --json` shows) and as `mask`.
    func testBoxesAndCountsMatchMaskAndRead() throws {
        let fx = try Self.fixture()
        let source = try Self.file([fx.image], type: UTType.png.identifier)
        let redactor = Redactor()
        let image = try written(try Redact.image(data: source, redactor: redactor))
        let decoded = try XCTUnwrap(ImageLoader.load(data: source))
        let mask = try Masker.mask(decoded, redactor: redactor, minConfidence: RedactDefaults.minConfidence)
        XCTAssertEqual(image.boxes, mask.boxes)
        XCTAssertEqual(image.report, mask.report)
        let read = try Pipeline.readImage(data: source, redaction: .redact(redactor), minConfidence: RedactDefaults.minConfidence)
        XCTAssertEqual(image.report, read.report)
        XCTAssertGreaterThan(image.report.total, 0)
        XCTAssertEqual(image.ocrStatus, read.status)
        XCTAssertEqual(image.retried, read.retried)
        XCTAssertEqual(image.screenshotLike, read.screenshotLike)
    }
}
