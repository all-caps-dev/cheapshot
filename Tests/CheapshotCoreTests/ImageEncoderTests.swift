// Swift. CHE-66 (redact engine plan, P6): ImageEncoder writes six formats from pixels only, scrubs
// PNG and JPEG with the Portable strippers, and checks every output against the metadata
// allowlist before it returns. No Vision here, so these run outside the Vision lock.
//
// Fixtures are synthetic canvases drawn in test code. Leaks are simulated through the
// `rawEncoder` seam: a fake raw encoder adds GPS, a thumbnail, the wrong size or the wrong type,
// and the encoder must refuse. HEIC cases skip with a printed reason on a system that has no
// HEIC encoder (some iOS Simulators); every other format must work everywhere.
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCore

final class ImageEncoderTests: XCTestCase {

    // MARK: - Helpers

    /// A w x h 8-bit sRGB canvas: white, with a black bar and a red square. Flat colours only, so
    /// a GIF palette can hold them and a lossless format must give them back exactly.
    /// `transparent` also clears a 16x16 block at the top-left (stored rows 0 to 15) to alpha 0.
    static func canvas(width w: Int = 96, height h: Int = 64, transparent: Bool = false) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 8, y: 8, width: w / 2, height: 12))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: w - 28, y: h - 28, width: 20, height: 20))
        if transparent { ctx.clear(CGRect(x: 0, y: h - 16, width: 16, height: 16)) }   // CoreGraphics is bottom-left
        return try XCTUnwrap(ctx.makeImage())
    }

    /// A w x h canvas of repeatable pseudo-random colours (a fixed linear congruential generator),
    /// so a JPEG of it is large and ImageIO picks its big-file layout.
    static func noise(width w: Int, height h: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        var seed: UInt32 = 0x2545_F491
        for i in 0..<(w * h) {
            for c in 0..<3 {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                bytes[i * 4 + c] = UInt8(truncatingIfNeeded: seed >> 24)
            }
        }
        return try image(rgba: bytes, width: w, height: h)
    }

    /// A CGImage over exactly these premultiplied RGBA bytes, with no drawing in between, so a
    /// test can hand the encoder bytes no CGContext would produce (colour under alpha 0).
    static func image(rgba bytes: [UInt8], width w: Int, height h: Int) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                     space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// Marker names of a JPEG's segments in order ("SOI", "DQT", "SOF0", "SOS", "RST", "EOI"),
    /// with the number of tables inside each DQT and DHT ("DQT x2"). For the printed layout and
    /// for asserting the fixture's shape. Assumes a well-formed file.
    static func jpegLayout(_ data: Data) -> [String] {
        let b = [UInt8](data)
        var out = ["SOI"], i = 2
        while i + 1 < b.count {
            let m = b[i + 1]
            if m == 0xD9 { out.append("EOI"); break }
            let n = Int(b[i + 2]) << 8 | Int(b[i + 3])
            switch m {
            case 0xDB:   // DQT: each table is one Pq/Tq byte then 64 (8-bit) or 128 (16-bit) values
                var j = i + 4, tables = 0
                while j < i + 2 + n { j += 1 + ((b[j] >> 4) == 0 ? 64 : 128); tables += 1 }
                out.append("DQT x\(tables)")
            case 0xC4:   // DHT: each table is one Tc/Th byte, 16 counts, then that many symbols
                var j = i + 4, tables = 0
                while j < i + 2 + n { j += 17 + b[(j + 1)...(j + 16)].reduce(0) { $0 + Int($1) }; tables += 1 }
                out.append("DHT x\(tables)")
            case 0xDD: out.append("DRI")
            case 0xDA: out.append("SOS")
            case 0xC0...0xCF: out.append("SOF\(m - 0xC0)")
            case 0xE0...0xEF: out.append("APP\(m - 0xE0)")
            default: out.append(String(format: "%02X", m))
            }
            i += 2 + n
            if m == 0xDA {   // entropy data: step to the next marker that is not RST or a stuffed zero
                var restarts = 0
                while i + 1 < b.count {
                    if b[i] == 0xFF && (0xD0...0xD7).contains(b[i + 1]) { restarts += 1; i += 2; continue }
                    if b[i] == 0xFF && b[i + 1] != 0x00 && b[i + 1] != 0xFF { break }
                    i += 1
                }
                if restarts > 0 { out.append("RST x\(restarts)") }
            }
        }
        return out
    }

    /// PNG chunk types in order, IDAT runs collapsed to one entry. Assumes a well-formed file.
    static func pngChunks(_ data: Data) -> [String] {
        let b = [UInt8](data)
        var out: [String] = [], i = 8
        while i + 8 <= b.count {
            let n = b[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) }
            let type = String(decoding: b[(i + 4)..<(i + 8)], as: UTF8.self)
            if !(type == "IDAT" && out.last == "IDAT") { out.append(type) }
            i += 12 + n
        }
        return out
    }

    /// Only HEIC may be missing, and only when the system has no encoder for it. Any other
    /// missing format is a failure, not a skip.
    static func writable() -> [ImageFormat] {
        ImageFormat.allCases.filter { format in
            if ImageEncoder.canWrite(format) { return true }
            if format == .heic {
                print("skip heic: this system has no ImageIO HEIC encoder")
            } else {
                XCTFail("this system cannot write \(format.rawValue)")
            }
            return false
        }
    }

    /// `ImageEncoder.encode`, or nil with a printed reason when HEIC cannot be written here.
    /// On macOS a HEIC encode failure is a real failure; off macOS (the Simulator) it is a skip.
    func encodeOrSkip(_ image: CGImage, _ format: ImageFormat, quality: Double = RedactDefaults.quality) throws -> Data? {
        do {
            return try ImageEncoder.encode(image, as: format, quality: quality)
        } catch let error where Self.isHEICSkip(error, format) {
            print("skip heic: \(error)")
            return nil
        }
    }

    #if os(macOS)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// Plain ImageIO with extra destination properties: the shape of a raw encoder that leaks.
    /// Throws the encoder's own `.unsupported` and `.encode` failures, so a fake raw encoder built
    /// on it takes the same skip path as `encodeOrSkip` when HEIC cannot be written here.
    static func imageIO(_ image: CGImage, _ format: ImageFormat, _ props: [CFString: Any] = [:]) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, ImageEncoder.typeIdentifier(for: format) as CFString, 1, nil) else {
            throw ImageEncoder.Failure.unsupported(format)
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ImageEncoder.Failure.encode("plain ImageIO could not write \(format.rawValue)")
        }
        return data as Data
    }

    /// True for the failures that mean "this system cannot write HEIC": a skip, not a failure.
    /// On macOS only `.unsupported` counts; off macOS (the Simulator) a failed encode does too.
    static func isHEICSkip(_ error: Error, _ format: ImageFormat) -> Bool {
        guard format == .heic, let failure = error as? ImageEncoder.Failure else { return false }
        switch failure {
        case .unsupported(.heic): return true
        case .encode: return !isMac
        default: return false
        }
    }

    /// Runs `body` with `rawEncoder` swapped for `fake`, and always restores it.
    func withRawEncoder(_ fake: @escaping (CGImage, ImageFormat, Double) throws -> Data, _ body: () throws -> Void) rethrows {
        let saved = ImageEncoder.rawEncoder
        ImageEncoder.rawEncoder = fake
        defer { ImageEncoder.rawEncoder = saved }
        try body()
    }

    /// Asserts that `body` throws exactly `.metadataCheck(expected)`, and returns that error so a
    /// test can look at its text. HEIC that cannot be written here is a printed skip (nil).
    @discardableResult
    func assertMetadataCheck(_ expected: [String], _ format: ImageFormat, _ note: String = "",
                             file: StaticString = #filePath, line: UInt = #line,
                             _ body: () throws -> Data) -> Error? {
        do {
            _ = try body()
            XCTFail("\(format.rawValue) \(note): expected a metadata check failure, got bytes", file: file, line: line)
        } catch let error where Self.isHEICSkip(error, format) {
            print("skip heic \(note): \(error)")
        } catch {
            XCTAssertEqual(error as? ImageEncoder.Failure, .metadataCheck(expected), "\(format.rawValue) \(note)", file: file, line: line)
            return error
        }
        return nil
    }

    static func source(_ data: Data) throws -> CGImageSource {
        try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    }

    static func properties(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(try source(data), 0, nil) as? [String: Any])
    }

    /// Every pixel of the first frame drawn into one 8-bit sRGB RGBA buffer, so two images that
    /// differ only in layout compare equal and any real pixel difference does not.
    static func rgba(_ image: CGImage) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = try XCTUnwrap(CGContext(data: &buf, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buf
    }

    /// How many times the two bytes FF D8 (SOI) appear anywhere in `data`.
    static func soiCount(_ data: Data) -> Int {
        let b = [UInt8](data)
        guard b.count >= 2 else { return 0 }
        return (0..<(b.count - 1)).filter { b[$0] == 0xFF && b[$0 + 1] == 0xD8 }.count
    }

    /// ImageIO's parsed view of `data` as sorted key names, values left out: the top-level keys,
    /// each dictionary's keys, the container keys and the XMP tag names. For the printed record.
    static func keySet(_ data: Data) throws -> String {
        let src = try source(data)
        let p = try properties(data)
        var parts = ["index: " + p.keys.sorted().joined(separator: " ")]
        for key in p.keys.sorted() {
            if let d = p[key] as? [String: Any] { parts.append("\(key): " + d.keys.sorted().joined(separator: " ")) }
        }
        let c = CGImageSourceCopyProperties(src, nil) as? [String: Any] ?? [:]
        parts.append("container: " + c.keys.sorted().joined(separator: " "))
        if let fc = c["{FileContents}"] as? [String: Any], let images = fc["Images"] as? [[String: Any]] {
            parts.append("{FileContents}.Images[0]: " + (images.first?.keys.sorted() ?? []).joined(separator: " "))
        }
        if let g = c["{GIF}"] as? [String: Any] { parts.append("container {GIF}: " + g.keys.sorted().joined(separator: " ")) }
        var tags: [String] = []
        if let m = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
           let list = CGImageMetadataCopyTags(m) as? [CGImageMetadataTag] {
            tags = list.map { "\(CGImageMetadataTagCopyPrefix($0) as String? ?? "?"):\(CGImageMetadataTagCopyName($0) as String? ?? "?")" }
        }
        parts.append("xmp: " + tags.sorted().joined(separator: " "))
        return parts.joined(separator: " | ")
    }

    // MARK: - Round trip

    func testEachFormatDecodesBackToTheSamePixels() throws {
        // An opaque canvas in all six formats, and one with a fully transparent block in the four
        // formats that store alpha (JPEG has none; HEIC refuses it, see the test below).
        let opaque = try Self.canvas(), clear = try Self.canvas(transparent: true)
        let cases = Self.writable().map { ($0, opaque, "opaque") }
            + [ImageFormat.png, .tiff, .gif, .bmp].map { ($0, clear, "transparent") }
        for (format, image, label) in cases {
            let name = "\(format.rawValue) \(label)"
            let want = try Self.rgba(image)
            guard let data = try encodeOrSkip(image, format) else { continue }
            let src = try Self.source(data)
            XCTAssertEqual(CGImageSourceGetType(src) as String?, ImageEncoder.typeIdentifier(for: format), "\(name): container type")
            let back = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil), "\(name) does not decode")
            XCTAssertEqual(back.width, image.width, "\(name): width")
            XCTAssertEqual(back.height, image.height, "\(name): height")
            let got = try Self.rgba(back)
            XCTAssertEqual(got.count, want.count)
            switch format {
            case .png, .tiff, .bmp:
                XCTAssertEqual(got, want, "\(name) is lossless, so every pixel must come back")
            case .jpeg, .heic, .gif:
                // Lossy or palette formats: the mean difference per channel stays small.
                let total = zip(got, want).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                let mean = Double(total) / Double(want.count)
                XCTAssertLessThan(mean, 6, "\(name): mean channel difference \(mean)")
            }
            if label == "transparent" {
                // The cleared block (top-left in the decoded buffer) stays fully transparent.
                let o = (8 * image.width + 8) * 4
                XCTAssertEqual(Array(got[o..<(o + 4)]), [0, 0, 0, 0], "\(name): transparent pixel")
            }
        }
    }

    func testTransparentCanvasIsRefusedAsHEIC() throws {
        // A known limit, kept on purpose: ImageIO writes HEIC alpha as an auxiliary image item,
        // and the allowlist refuses every auxiliary item (alpha, depth, gain map) rather than
        // telling them apart. So a canvas with any transparent pixel cannot be written as HEIC.
        guard Self.writable().contains(.heic) else { return }
        let clear = try Self.canvas(transparent: true)
        assertMetadataCheck(["heic:auxiliary"], .heic, "transparent") { try ImageEncoder.encode(clear, as: .heic) }
    }

    func testEncoderAlwaysRedrawsIntoAFreshCanvas() throws {
        // The caller's CGImage never reaches ImageIO, even when it is already 8-bit sRGB: a
        // decoded file's image can carry a source ImageIO reads from (a HEIC-decoded image makes
        // the JPEG encoder embed an EXIF thumbnail), and premultiplied bytes can hide colour.
        let image = try Self.canvas()
        var seen: [CGImage] = []
        try withRawEncoder({ canvas, format, quality in
            seen.append(canvas)
            return try ImageEncoder.rawEncode(canvas, as: format, quality: quality)
        }) {
            _ = try ImageEncoder.encode(image, as: .png)
        }
        let canvas = try XCTUnwrap(seen.first)
        XCTAssertFalse(canvas === image, "the caller's image was handed to ImageIO as is")
        XCTAssertEqual(canvas.bitsPerComponent, 8)
        XCTAssertEqual(canvas.colorSpace?.name.map { $0 as String }, CGColorSpace.sRGB as String)
    }

    func testColourUnderZeroAlphaNeverReachesTheFile() throws {
        // Premultiplied RGBA with colour under alpha 0 is not a valid pixel, but bytes like that
        // can still arrive in a CGImage. Redrawn, it becomes 0,0,0,0; passed through, an
        // uncompressed TIFF would store the hidden colour byte for byte.
        let w = 32, h = 16
        var bytes = [UInt8](repeating: 255, count: w * h * 4)   // opaque white
        let hidden: [UInt8] = [0xC3, 0x5A, 0xA5, 0x00]          // a colour no white pixel holds, alpha 0
        for i in 0..<(w * 4) { bytes.replaceSubrange((i * 4)..<(i * 4 + 4), with: hidden) }   // first 4 rows
        let image = try Self.image(rgba: bytes, width: w, height: h)
        let tiff = try ImageEncoder.encode(image, as: .tiff)
        XCTAssertNil(tiff.range(of: Data(hidden.prefix(3))), "the colour under alpha 0 reached the TIFF bytes")
        let got = try Self.rgba(try XCTUnwrap(CGImageSourceCreateImageAtIndex(try Self.source(tiff), 0, nil)))
        XCTAssertEqual(Array(got[0..<4]), [0, 0, 0, 0], "a transparent pixel is stored as zeros")
    }

    /// A 33 x 16 premultiplied image with invalid pixels, and the same image made valid by
    /// clamping each colour byte to its alpha byte. Rows 0 to 3: colour under alpha 0. Rows 4 to
    /// 7: colour above a partial alpha (each channel over 0x80 at alpha 0x80). Rows 8 to 11: colour
    /// above alpha 1. Rows 12 and 13: valid translucent colour, which must survive unchanged. Row
    /// 14: only one channel above a partial alpha, so the others must survive. Row 15: opaque
    /// white. Every pixel is valid in the clamped copy. An odd width, so the encoder's canvas rows
    /// carry padding past `width * 4`.
    static func invalidPremultiplied() throws -> (invalid: CGImage, clamped: CGImage) {
        let w = 33, h = 16
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        let rows: [(ClosedRange<Int>, [UInt8])] = [(0...3, [0xC3, 0x5A, 0xA5, 0x00]),
                                                   (4...7, [0xFA, 0xC8, 0xE6, 0x80]),
                                                   (8...11, [0x9C, 0xD7, 0x3E, 0x01]),
                                                   (12...13, [0x20, 0x50, 0x70, 0x80]),
                                                   (14...14, [0xFA, 0x40, 0x20, 0x80])]
        for (range, pixel) in rows {
            for i in (range.lowerBound * w)..<((range.upperBound + 1) * w) {
                bytes.replaceSubrange((i * 4)..<(i * 4 + 4), with: pixel)
            }
        }
        var clamped = bytes
        for i in stride(from: 0, to: clamped.count, by: 4) {
            for c in 0..<3 { clamped[i + c] = min(clamped[i + c], clamped[i + 3]) }
        }
        return (try image(rgba: bytes, width: w, height: h), try image(rgba: clamped, width: w, height: h))
    }

    func testColourAbovePartialAlphaNeverReachesAnyExit() throws {
        // CHE-465. Redrawing drops colour under alpha 0 but keeps colour above a partial alpha
        // ((250,0,0,128) stays (250,0,0,128)), and a writer that unpremultiplies, or stores
        // associated alpha as is, then carries colour the alpha says is not there. Every exit must
        // write exactly what it writes for the valid (clamped) copy of the picture, and a lossless
        // file must decode with no colour byte above its alpha byte.
        let (invalid, clamped) = try Self.invalidPremultiplied()
        let formats = Self.writable().filter { $0 != .heic }   // HEIC refuses any transparency (test above)
        XCTAssertTrue(formats.contains(.jpeg) && formats.contains(.png) && formats.contains(.tiff) && formats.contains(.bmp))
        for format in formats {
            let name = format.rawValue
            let got: Data, want: Data
            do { got = try ImageEncoder.encode(invalid, as: format) } catch {
                XCTFail("\(name): the invalid picture was refused (\(error)); it must encode as its clamped copy")
                continue
            }
            want = try ImageEncoder.encode(clamped, as: format)
            XCTAssertEqual(got, want, "\(name): the bytes differ from the encode of the clamped picture")
            for hidden in [[0xC3, 0x5A, 0xA5], [0xFA, 0xC8, 0xE6], [0x9C, 0xD7, 0x3E]] as [[UInt8]]
            where format == .tiff || format == .bmp {
                // BMP stores pixels as BGR(A), so look for the triple reversed there too.
                XCTAssertNil(got.range(of: Data(hidden)), "\(name): a hidden colour reached the file bytes")
                XCTAssertNil(got.range(of: Data(hidden.reversed())), "\(name): a hidden colour reached the file bytes (BGR)")
            }
            guard [ImageFormat.png, .tiff, .bmp].contains(format) else { continue }
            let back = try Self.rgba(try XCTUnwrap(CGImageSourceCreateImageAtIndex(try Self.source(got), 0, nil)))
            var above = 0, unclear = 0
            for i in stride(from: 0, to: back.count, by: 4) {
                if back[i] > back[i + 3] || back[i + 1] > back[i + 3] || back[i + 2] > back[i + 3] { above += 1 }
                if back[i + 3] == 0, back[i] | back[i + 1] | back[i + 2] != 0 { unclear += 1 }
            }
            XCTAssertEqual(above, 0, "\(name): \(above) decoded pixels hold colour above their alpha")
            XCTAssertEqual(unclear, 0, "\(name): \(unclear) decoded pixels hold colour under alpha 0")
            let wantPixels = try Self.rgba(clamped)
            let differ = zip(back, wantPixels).filter { $0 != $1 }.count
            XCTAssertEqual(differ, 0, "\(name): \(differ) decoded bytes differ from the clamped picture")
        }
    }

    func testTightenedScrubbersAcceptImageIOLayouts() throws {
        // The Portable scrubbers were tightened after review (exact PNG chunks and order; JPEG
        // SOF0/SOF2 only, checked DQT and DHT payloads). These are the layouts ImageIO really
        // writes, printed for the record, and each must still pass.
        let small = try Self.canvas()
        let rawPNG = try Self.imageIO(small, .png, [kCGImageDestinationEmbedThumbnail: false])
        let png = try ImageEncoder.encode(small, as: .png)
        print("layout png raw: \(Self.pngChunks(rawPNG)) scrubbed: \(Self.pngChunks(png))")
        XCTAssertEqual(Self.pngChunks(png), Self.pngChunks(rawPNG).filter { $0 != "eXIf" }, "only eXIf is dropped")

        // A large JPEG: ImageIO adds a restart interval (DRI) and RST markers in the scan.
        let big = try ImageEncoder.encode(try Self.noise(width: 1600, height: 1200), as: .jpeg)
        let bigLayout = Self.jpegLayout(big)
        print("layout jpeg 1600x1200 noise: \(bigLayout)")
        XCTAssertTrue(bigLayout.contains("DRI") && bigLayout.contains { $0.hasPrefix("RST") }, "\(bigLayout)")

        // A JPEG made from a HEIC-decoded image: no JFIF, one DQT holding two tables, one DHT
        // holding four, DRI and RST, and an APP1 thumbnail. Fed raw to the single exit, it is
        // scrubbed and passes.
        guard Self.writable().contains(.heic) else { return }
        let heic: Data
        do { heic = try Self.imageIO(try Self.noise(width: 400, height: 300), .heic, [kCGImageDestinationEmbedThumbnail: true]) }
        catch let error where Self.isHEICSkip(error, .heic) { return print("skip heic-backed jpeg: \(error)") }
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try Self.source(heic), 0,
                                                                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary))
        let raw = try Self.imageIO(decoded, .jpeg, ImageEncoder.destinationProperties(for: .jpeg, quality: 0.9))
        let rawLayout = Self.jpegLayout(raw)
        print("layout jpeg from heic-decoded image, raw: \(rawLayout)")
        if Self.isMac {   // the shape this fixture is meant to have, as observed on macOS
            XCTAssertTrue(rawLayout.contains("DQT x2") && rawLayout.contains("DHT x4") && rawLayout.contains("DRI"), "\(rawLayout)")
        }
        guard Self.isMac else {
            // iOS ImageIO writes the decoded image's 72 DPI into this raw file's JFIF header
            // (DPIWidth and DPIHeight, off the allowlist), so the exit refuses it, failing closed.
            // encode never sends it such a file: it redraws onto the sRGB canvas first (CHE-497).
            assertMetadataCheck(["property"], .jpeg, "heic-decoded raw on iOS") {
                try ImageEncoder.scrubAndCheck(raw, as: .jpeg, width: decoded.width, height: decoded.height)
            }
            XCTAssertFalse(Self.jpegLayout(try MetadataScrubJPEG.strip(raw)).contains("APP1"))
            return
        }
        let scrubbed = try ImageEncoder.scrubAndCheck(raw, as: .jpeg, width: decoded.width, height: decoded.height)
        print("layout jpeg from heic-decoded image, scrubbed: \(Self.jpegLayout(scrubbed))")
        XCTAssertFalse(Self.jpegLayout(scrubbed).contains("APP1"))
    }

    func testBMPWithAppendedBytesIsCaught() throws {
        // A BMP header declares the file size; bytes appended after the pixels are refused.
        let image = try Self.canvas()
        try withRawEncoder({ canvas, format, _ in try Self.imageIO(canvas, format) + Data("appended".utf8) }) {
            assertMetadataCheck(["bmp:filesize"], .bmp) { try ImageEncoder.encode(image, as: .bmp) }
        }
        // The encoder's own BMP declares exactly its length.
        let bmp = try ImageEncoder.encode(image, as: .bmp)
        let declared = bmp[2..<6].reversed().reduce(0) { $0 << 8 | Int($1) }   // little-endian UInt32
        XCTAssertEqual(declared, bmp.count)
    }

    // MARK: - Metadata allowlist

    func testOutputPropertiesAreOnTheAllowlistInEveryFormat() throws {
        let image = try Self.canvas()
        for format in Self.writable() {
            guard let data = try encodeOrSkip(image, format) else { continue }
            XCTAssertEqual(ImageMetadata.violations(in: data, format: format, width: image.width, height: image.height), [],
                           "\(format.rawValue): the encoder's own output must be allowlist-clean")
            // The record the plan's risk table asks for: what ImageIO reports for each format here.
            print("keyset \(format.rawValue) (\(Self.isMac ? "macOS" : "iOS")): \(try Self.keySet(data))")
            // The source-side reader agrees: a fresh encode carries no metadata kind at all.
            XCTAssertEqual(ImageMetadata.kinds(in: try Self.source(data)), [], "\(format.rawValue): kinds of a clean output")
        }
    }

    func testNoEmbeddedThumbnailInAnyFormat() throws {
        let image = try Self.canvas(width: 640, height: 480)   // big enough that ImageIO would make a smaller thumbnail
        for format in Self.writable() {
            guard let data = try encodeOrSkip(image, format) else { continue }
            let src = try Self.source(data)
            // ImageIO hands back the main image itself for formats with no thumbnail concept, so
            // "no thumbnail" is: nothing, or the full canvas. An embedded one comes back smaller.
            let opts = [kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
                        kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height)] as CFDictionary
            if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) {
                XCTAssertEqual([thumb.width, thumb.height], [image.width, image.height], "\(format.rawValue) has an embedded thumbnail")
            }
            let container = CGImageSourceCopyProperties(src, nil) as? [String: Any] ?? [:]
            let images = (container["{FileContents}"] as? [String: Any])?["Images"] as? [[String: Any]] ?? []
            for entry in images {
                XCTAssertEqual((entry["ThumbnailImages"] as? [Any])?.count ?? 0, 0, "\(format.rawValue) lists a thumbnail image")
            }
            if format == .jpeg { XCTAssertEqual(Self.soiCount(data), 1, "a JPEG with a second SOI carries a second picture") }
        }
    }

    func testWrittenFilesCarryOneFrameAndNoAuxiliaryData() throws {
        // A gain map or a depth, disparity or matte map is auxiliary data, not a frame: the frame
        // count stays 1. So every written file is also asked for each auxiliary type by name.
        let image = try Self.canvas()
        for format in Self.writable() {
            guard let data = try encodeOrSkip(image, format) else { continue }
            let src = try Self.source(data)
            XCTAssertEqual(CGImageSourceGetCount(src), 1, "\(format.rawValue): frames")
            XCTAssertEqual(ImageMetadata.auxiliaryViolations(in: src), [], "\(format.rawValue): auxiliary data")
        }
    }

    /// Plain ImageIO plus one auxiliary image of `type`: a 32x24 map of the given pixel format.
    /// The shape of a raw encoder that copied a camera photo's depth or gain map along.
    static func imageIOWithAuxiliary(_ image: CGImage, _ format: ImageFormat, _ type: CFString,
                                     pixelFormat: UInt32, bytesPerPixel: Int) throws -> Data {
        let aw = 32, ah = 24
        let info: [CFString: Any] = [
            kCGImageAuxiliaryDataInfoData: Data(repeating: 0x40, count: aw * ah * bytesPerPixel) as CFData,
            kCGImageAuxiliaryDataInfoDataDescription: ["Width": aw, "Height": ah, "BytesPerRow": aw * bytesPerPixel,
                                                       "PixelFormat": pixelFormat] as CFDictionary,
        ]
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, ImageEncoder.typeIdentifier(for: format) as CFString, 1, nil) else {
            throw ImageEncoder.Failure.unsupported(format)
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationAddAuxiliaryDataInfo(dest, type, info as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageEncoder.Failure.encode("could not write \(format.rawValue) with aux data") }
        return data as Data
    }

    func testRawEncoderThatCopiesDepthOrAGainMapIsRefused() throws {
        // Real fixtures, built here: HEIC and JPEG keep depth and gain maps (PNG and TIFF drop them).
        let image = try Self.canvas()
        let depth = (kCGImageAuxiliaryDataTypeDepth, UInt32(0x6664_6570), 4)      // 'fdep', 32-bit float depth
        let gain = (kCGImageAuxiliaryDataTypeHDRGainMap, UInt32(0x4C30_3038), 1)  // 'L008', 8-bit gain map
        let formats = Self.writable()
        for (label, aux, kind) in [("depth", depth, "aux:depth"), ("gain map", gain, "aux:hdrGainMap")] {
            // The check alone names the type, on a JPEG that still holds it.
            let rawJPEG = try Self.imageIOWithAuxiliary(image, .jpeg, aux.0, pixelFormat: aux.1, bytesPerPixel: aux.2)
            XCTAssertTrue(ImageMetadata.violations(in: rawJPEG, format: .jpeg, width: image.width, height: image.height).contains(kind),
                          "jpeg \(label)")
            try withRawEncoder({ canvas, format, _ in
                try Self.imageIOWithAuxiliary(canvas, format, aux.0, pixelFormat: aux.1, bytesPerPixel: aux.2)
            }) {
                // JPEG stores the map as a second picture after EOI, which the scrub refuses first.
                assertMetadataCheck(["jpeg:unparsable"], .jpeg, label) { try ImageEncoder.encode(image, as: .jpeg) }
                guard formats.contains(.heic) else { return }
                do {
                    _ = try ImageEncoder.encode(image, as: .heic)
                    XCTFail("heic \(label): written")
                } catch let error where Self.isHEICSkip(error, .heic) {
                    print("skip heic \(label): \(error)")
                } catch ImageEncoder.Failure.metadataCheck(let kinds) {
                    XCTAssertTrue(kinds.contains(kind), "heic \(label): \(kinds)")
                }
            }
        }
    }

    func testEveryAuxiliaryTypeIsNamed() {
        // A stubbed lookup, because matte fixtures cannot be built here: each type gets its own kind.
        var names = ["aux:depth", "aux:disparity", "aux:portraitMatte", "aux:skinMatte", "aux:hairMatte", "aux:teethMatte",
                     "aux:glassesMatte", "aux:skyMatte", "aux:hdrGainMap"]
        if #available(macOS 15, iOS 18, *) { names.append("aux:isoGainMap") }
        XCTAssertEqual(ImageMetadata.auxiliaryViolations { _ in true }, names.sorted())
        XCTAssertEqual(ImageMetadata.auxiliaryViolations { _ in false }, [])
        XCTAssertEqual(ImageMetadata.auxiliaryViolations { $0 == kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte }, ["aux:skyMatte"])
    }

    func testPNGAndJPEGOutputPassTheirPortableCheckers() throws {
        let image = try Self.canvas()
        let png = try ImageEncoder.encode(image, as: .png)
        XCTAssertEqual(MetadataScrubPNG.check(png), [])
        let jpeg = try ImageEncoder.encode(image, as: .jpeg)
        XCTAssertEqual(MetadataScrubJPEG.check(jpeg), [])
        // The scrub really ran: plain ImageIO writes an eXIf chunk and an APP1 segment, and the
        // encoder's output has neither.
        XCTAssertNotEqual(MetadataScrubPNG.check(try Self.imageIO(image, .png)), [], "plain ImageIO PNG was expected to carry eXIf")
        XCTAssertNotEqual(MetadataScrubJPEG.check(try Self.imageIO(image, .jpeg)), [], "plain ImageIO JPEG was expected to carry APP1")
    }

    func testRawEncoderThatAddsGPSIsAMetadataCheckFailure() throws {
        let image = try Self.canvas()
        let gps: [CFString: Any] = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7557,
                                                                    kCGImagePropertyGPSLatitudeRef: "N"]]
        let formats = Self.writable()
        // The leak rides on the encoder's own properties (quality included), so a JPEG whose
        // scrub drops the leak is the exit's own encode and passes the JPEGExit seal.
        try withRawEncoder({ canvas, format, q in
            try Self.imageIO(canvas, format, ImageEncoder.destinationProperties(for: format, quality: q).merging(gps) { $1 })
        }) {
            for format in formats {
                switch format {
                case .tiff, .gif, .heic:
                    // These containers keep a GPS block, so the post-encode check must refuse it,
                    // and name the kind only. GIF stores it inside an XMP packet, so it names both.
                    let error = assertMetadataCheck(format == .gif ? ["gps", "xmp"] : ["gps"], format) {
                        try ImageEncoder.encode(image, as: format)
                    }
                    // The thrown error's text names kinds, never the coordinates.
                    if let error { XCTAssertFalse("\(error)".contains("40.7"), "\(format.rawValue): \(error)") }
                case .png, .jpeg, .bmp:
                    // PNG and JPEG lose it in the scrub (eXIf, APP1); BMP has nowhere to put it.
                    let data = try ImageEncoder.encode(image, as: format)
                    XCTAssertNil(try Self.properties(data)["{GPS}"], "\(format.rawValue) kept GPS")
                }
            }
        }
    }

    func testRawEncoderThatAddsAThumbnailIsAMetadataCheckFailure() throws {
        let image = try Self.canvas(width: 640, height: 480)
        let formats = Self.writable()
        try withRawEncoder({ canvas, format, q in
            var props = ImageEncoder.destinationProperties(for: format, quality: q)
            props[kCGImageDestinationEmbedThumbnail] = true
            return try Self.imageIO(canvas, format, props)
        }) {
            if formats.contains(.heic) {
                // HEIC keeps an embedded thumbnail as a second item; the check must refuse it.
                assertMetadataCheck(["thumbnail"], .heic) { try ImageEncoder.encode(image, as: .heic) }
                // On a small image the thumbnail is as big as the picture, so the size-based
                // lookup cannot see it; the HEIC item list ({FileContents}) still does.
                let small = try Self.canvas(width: 64, height: 48)
                assertMetadataCheck(["thumbnail"], .heic, "same-size thumbnail") { try ImageEncoder.encode(small, as: .heic) }
            }
            // JPEG puts the thumbnail inside APP1, which the scrub drops: the output has none.
            let jpeg = try ImageEncoder.encode(image, as: .jpeg)
            XCTAssertEqual(Self.soiCount(jpeg), 1, "the thumbnail's own SOI survived")
            XCTAssertEqual(ImageMetadata.violations(in: jpeg, format: .jpeg, width: image.width, height: image.height), [])
        }
        // And the check alone, on a JPEG that still holds its thumbnail (not scrubbed).
        let raw = try Self.imageIO(image, .jpeg, [kCGImageDestinationEmbedThumbnail: true])
        XCTAssertTrue(ImageMetadata.violations(in: raw, format: .jpeg, width: image.width, height: image.height).contains("thumbnail"))
    }

    func testRawEncoderWithTheWrongSizeIsCaughtInEveryFormat() throws {
        // Rule 18: every format's output goes through the allowlist check, including the ones no
        // Portable scrubber covers. A raw encoder that writes a different picture must be caught
        // in each of the six.
        let image = try Self.canvas()
        let other = try Self.canvas(width: 80, height: 50)
        let formats = Self.writable()
        try withRawEncoder({ _, format, _ in try Self.imageIO(other, format) }) {
            for format in formats {
                // PNG and JPEG also name their own headers: IHDR, and the SOF0/SOF2 frame header,
                // must equal the canvas size ("png:size", "jpeg:size").
                let want = format == .png ? ["png:size", "size"] : format == .jpeg ? ["jpeg:size", "size"] : ["size"]
                assertMetadataCheck(want, format) { try ImageEncoder.encode(image, as: format) }
            }
        }
    }

    func testRawEncoderThatWritesAnotherTypeIsCaught() throws {
        // Asked for one type, given another. The stand-ins are the encoder's own clean output
        // (a scrubbed PNG, a clean TIFF), so the type is the only thing wrong with them.
        let image = try Self.canvas()
        let png = try ImageEncoder.encode(image, as: .png), tiff = try ImageEncoder.encode(image, as: .tiff)
        let formats = Self.writable()
        try withRawEncoder({ _, format, _ in format == .png ? tiff : png }) {
            for format in formats {
                // The JPEG and PNG strippers cannot parse a foreign file at all, and a PNG has no
                // BMP header; HEIC, TIFF and GIF read it fine through ImageIO and fail on the type.
                let want: [String]
                switch format {
                case .jpeg: want = ["jpeg:unparsable"]
                case .png: want = ["png:unparsable"]
                case .bmp: want = ["bmp:filesize", "type"]
                case .heic, .tiff, .gif: want = ["type"]
                }
                assertMetadataCheck(want, format) { try ImageEncoder.encode(image, as: format) }
            }
        }
    }

    func testDestinationPropertiesAreQualityAndNoThumbnailOnly() {
        // Rule 17: ImageIO gets exactly two properties for a lossy format and one for a lossless
        // one, never a dictionary read from a file.
        for format in ImageFormat.allCases {
            let props = ImageEncoder.destinationProperties(for: format, quality: 0.8)
            var want: Set<String> = [kCGImageDestinationEmbedThumbnail as String]
            if format.isLossy { want.insert(kCGImageDestinationLossyCompressionQuality as String) }
            XCTAssertEqual(Set(props.keys.map { $0 as String }), want, "\(format.rawValue)")
            XCTAssertEqual(props[kCGImageDestinationEmbedThumbnail] as? Bool, false, "\(format.rawValue)")
        }
    }

    func testWideGamutSixteenBitInputComesOutEightBitSRGB() throws {
        // A Display P3, 16-bit canvas with a green sRGB cannot show. The encoder redraws it into
        // 8-bit sRGB, so no wide-gamut or device profile reaches the file.
        let w = 64, h = 48
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 16, bytesPerRow: 0, space: p3,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(colorSpace: p3, components: [0, 1, 0, 1])!); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let wide = try XCTUnwrap(ctx.makeImage())
        XCTAssertEqual(wide.bitsPerComponent, 16)
        for format in Self.writable() {
            guard let data = try encodeOrSkip(wide, format) else { continue }
            let p = try Self.properties(data)
            XCTAssertEqual((p["Depth"] as? NSNumber)?.intValue, 8, "\(format.rawValue): depth")
            if format != .bmp {   // BMP stores no profile at all
                XCTAssertEqual(p["ProfileName"] as? String, "sRGB IEC61966-2.1", "\(format.rawValue): profile")
            }
        }
    }

    func testStripperThatReturnsItsInputIsCaught() throws {
        // M8: if a stripper hands back its input, the encoder's own check after it still refuses.
        let image = try Self.canvas()
        let rawJPEG = try Self.imageIO(image, .jpeg, [kCGImageDestinationEmbedThumbnail: false])
        XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(rawJPEG, as: .jpeg, width: image.width, height: image.height,
                                                             stripJPEG: { $0 })) { error in
            guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(kinds.contains("jpeg:segment"), "\(kinds)")
        }
        let rawPNG = try Self.imageIO(image, .png, [kCGImageDestinationEmbedThumbnail: false])
        XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(rawPNG, as: .png, width: image.width, height: image.height,
                                                             stripPNG: { $0 })) { error in
            guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(kinds.contains("png:notAllowed"), "\(kinds)")
        }
        // A stripper that throws is a metadata failure too, never a pass-through.
        struct Boom: Error {}
        XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(rawJPEG, as: .jpeg, width: image.width, height: image.height,
                                                             stripJPEG: { _ in throw Boom() })) { error in
            XCTAssertEqual(error as? ImageEncoder.Failure, .metadataCheck(["jpeg:unparsable"]))
        }
    }

    // MARK: - Source kinds

    // Fake values that are easy to search for. None is a real place or device.
    static let make = "FakeCamMake", city = "FakeTownIPTC", xmpCity = "FakeTownXMP", taken = "2026:11:24 01:03:00"

    func testMetadataKindsFromACanarySource() throws {
        // A JPEG in the StripMetadataTests style: GPS, camera make, capture date, IPTC city, an XMP
        // field and an embedded thumbnail. 400x300, so the thumbnail is smaller than the image.
        let image = try Self.canvas(width: 400, height: 300)
        let props: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7557, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: Self.make],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: Self.taken],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: Self.city],
        ]
        let first = try Self.imageIO(image, .jpeg, props)
        let meta = try XCTUnwrap(CGImageMetadataCreateMutableCopy(try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(try Self.source(first), 0, nil))))
        XCTAssertTrue(CGImageMetadataSetValueWithPath(meta, nil, "photoshop:City" as CFString, Self.xmpCity as CFString))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImageAndMetadata(dest, image, meta, [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let canary = out as Data

        let kinds = ImageMetadata.kinds(in: try Self.source(canary))
        for kind in ["exif", "gps", "tiff", "iptc", "xmp", "thumbnail"] {
            XCTAssertTrue(kinds.contains(kind), "\(kind) missing from \(kinds)")
        }
        // Names only: every entry is a kind name, never a value from the file.
        let known: Set<String> = ["exif", "gps", "tiff", "iptc", "xmp", "maker", "thumbnail", "icc", "frames"]
        XCTAssertEqual(Set(kinds).subtracting(known), [], "\(kinds)")
        XCTAssertEqual(kinds, kinds.sorted(), "kinds are sorted, so output is stable")

        // Two frames, and a wide-gamut profile, are reported too.
        let twoFrames = NSMutableData()
        let tdest = try XCTUnwrap(CGImageDestinationCreateWithData(twoFrames, UTType.tiff.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(tdest, image, nil); CGImageDestinationAddImage(tdest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(tdest))
        XCTAssertTrue(ImageMetadata.kinds(in: try Self.source(twoFrames as Data)).contains("frames"))
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let wide = try XCTUnwrap(image.copy(colorSpace: p3))
        XCTAssertTrue(ImageMetadata.kinds(in: try Self.source(try Self.imageIO(wide, .png))).contains("icc"))
    }

    func testPNGSourceWithOnlyTextChunksReportsText() throws {
        // A PNG whose only metadata is tEXt (Author, Software) must not report metadata_found = [].
        let image = try Self.canvas()
        let png = try Self.imageIO(image, .png, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGAuthor: "FakeAuthor",
                                                                                 kCGImagePropertyPNGSoftware: "FakeApp"]])
        XCTAssertNotNil((try Self.properties(png)["{PNG}"] as? [String: Any])?["Author"], "fixture has no tEXt Author")
        // ImageIO also mirrors Author and Software into its IPTC and XMP views; "text" names the
        // tEXt chunks themselves, so it is reported whether or not a mirror is.
        let kinds = ImageMetadata.kinds(in: try Self.source(png))
        XCTAssertTrue(kinds.contains("text"), "\(kinds)")
    }

    func testPropertyKindsCoverTextExifAuxAnd8BIM() {
        // Stubbed property dictionaries, one kind each, names only.
        XCTAssertEqual(ImageMetadata.propertyKinds(["{PNG}": ["Gamma": 0.45455, "Comment": "x"]]), ["text"])
        XCTAssertEqual(ImageMetadata.propertyKinds(["{PNG}": ["CreationTime": "x"]]), ["text"])
        XCTAssertEqual(ImageMetadata.propertyKinds(["{PNG}": ["Gamma": 0.45455, "sRGBIntent": 0]]), [])
        XCTAssertEqual(ImageMetadata.propertyKinds(["{ExifAux}": ["SerialNumber": "x"]]), ["exif"])
        XCTAssertEqual(ImageMetadata.propertyKinds(["{8BIM}": ["LayerNames": ["x"]]]), ["iptc"])
        // ImageIO has no GIF comment key, so any {GIF} key outside the frame-timing ones counts.
        XCTAssertEqual(ImageMetadata.propertyKinds(["{GIF}": ["DelayTime": 0.1, "SomeExtension": "x"]]), ["text"])
        XCTAssertEqual(ImageMetadata.propertyKinds(["{GIF}": ["DelayTime": 0.1, "UnclampedDelayTime": 0]]), [])
    }

    func testUnexpectedContainerShapesAreViolations() {
        // A container dictionary whose parts have the wrong type must never pass as clean.
        let clean: [String: Any] = ["FileSize": 1, "{FileContents}": ["ImageCount": 1, "Images": [["Width": 8, "ThumbnailImages": [Any]()]]]]
        XCTAssertEqual(ImageMetadata.containerViolations(clean), [])
        let bad: [(String, [String: Any])] = [
            ("FileContents not a dictionary", ["{FileContents}": "x"]),
            ("Images not an array of dictionaries", ["{FileContents}": ["ImageCount": 1, "Images": "x"]]),
            ("Images missing", ["{FileContents}": ["ImageCount": 1]]),
            ("ThumbnailImages not an array", ["{FileContents}": ["ImageCount": 1, "Images": [["ThumbnailImages": "x"]]]]),
            ("GIF not a dictionary", ["{GIF}": 5]),
        ]
        for (label, container) in bad {
            XCTAssertEqual(ImageMetadata.containerViolations(container), ["container"], label)
        }
        // Pre-push review: the image count is read from the Images list too, so a second entry
        // is refused whether ImageCount says 1 or is missing; so is an empty list.
        let entry: [String: Any] = ["Width": 8]
        let frames: [(String, [String: Any])] = [
            ("two entries, ImageCount 1", ["{FileContents}": ["ImageCount": 1, "Images": [entry, entry]]]),
            ("two entries, no ImageCount", ["{FileContents}": ["Images": [entry, entry]]]),
            ("no entries", ["{FileContents}": ["ImageCount": 1, "Images": [[String: Any]]()]]),
        ]
        for (label, container) in frames {
            XCTAssertEqual(ImageMetadata.containerViolations(container), ["frames"], label)
        }
        XCTAssertEqual(ImageMetadata.containerViolations(["{FileContents}": ["Images": [entry]]]), [], "one entry, no ImageCount")
    }

    // MARK: - Quality

    func testQualityIsClampedAndOnlyLossyFormatsUseIt() throws {
        let image = try Self.canvas()
        // Out-of-range asks are clamped to RedactDefaults.qualityRange (0.5 to 1.0).
        XCTAssertEqual(try ImageEncoder.encode(image, as: .jpeg, quality: 0.1), try ImageEncoder.encode(image, as: .jpeg, quality: 0.5))
        XCTAssertEqual(try ImageEncoder.encode(image, as: .jpeg, quality: 2.0), try ImageEncoder.encode(image, as: .jpeg, quality: 1.0))
        XCTAssertNotEqual(try ImageEncoder.encode(image, as: .jpeg, quality: 0.5), try ImageEncoder.encode(image, as: .jpeg, quality: 1.0))
        XCTAssertEqual(ImageEncoder.destinationProperties(for: .jpeg, quality: 0.1)[kCGImageDestinationLossyCompressionQuality] as? Double, 0.5)
        XCTAssertEqual(ImageEncoder.destinationProperties(for: .heic, quality: 3)[kCGImageDestinationLossyCompressionQuality] as? Double, 1.0)
        // Lossless formats ignore quality entirely: the same bytes at both ends of the range.
        for format in [ImageFormat.png, .tiff, .gif, .bmp] {
            XCTAssertEqual(try ImageEncoder.encode(image, as: format, quality: 0.5), try ImageEncoder.encode(image, as: format, quality: 1.0),
                           "\(format.rawValue)")
        }
    }

    // MARK: - PNG pixel stream (IDAT)

    /// Big-endian 4 bytes.
    static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    /// CRC-32 as PNG uses it (bitwise, slow, fine for small test chunks).
    static func crc32(_ bytes: [UInt8]) -> Int {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            c ^= UInt32(b)
            for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        }
        return Int(c ^ 0xFFFF_FFFF)
    }

    /// Adler-32, the checksum at the end of a zlib stream.
    static func adler32(_ bytes: [UInt8]) -> Int {
        var a = 1, b = 0
        for x in bytes { a = (a + Int(x)) % 65521; b = (b + a) % 65521 }
        return b << 16 | a
    }

    /// One PNG chunk: length, type, data, CRC over type and data.
    static func chunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let t = Array(type.utf8)
        return be32(payload.count) + t + payload + be32(crc32(t + payload))
    }

    /// A PNG built by hand: 8-bit RGBA (colour type 6), the given IDAT payloads in order.
    static func handPNG(width: Int, height: Int, interlace: UInt8 = 0, idats: [[UInt8]]) -> Data {
        let ihdr = be32(width) + be32(height) + [8, 6, 0, 0, interlace]
        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + chunk("IHDR", ihdr)
        for payload in idats { out += chunk("IDAT", payload) }
        return Data(out + chunk("IEND", []))
    }

    /// Unfiltered RGBA scanlines: each row is filter byte 0 then width * 4 pixel bytes.
    static func scanlines(width: Int, height: Int) -> [UInt8] {
        var raw: [UInt8] = []
        for y in 0..<height {
            raw.append(0)
            for x in 0..<width { raw += [UInt8(x * 30 & 0xFF), UInt8(y * 60 & 0xFF), 128, 255] }
        }
        return raw
    }

    /// A zlib stream: header 78 9C, raw deflate (Foundation's .zlib is raw deflate), Adler-32.
    static func zlib(_ raw: [UInt8]) throws -> [UInt8] {
        let deflated = try (Data(raw) as NSData).compressed(using: .zlib) as Data
        return [0x78, 0x9C] + [UInt8](deflated) + be32(adler32(raw))
    }

    func testHandBuiltPNGStreamFixturesAreJudgedOneByOne() throws {
        let w = 8, h = 4
        let raw = Self.scanlines(width: w, height: h)
        let good = try Self.zlib(raw)
        // The well-formed fixture passes, so every refusal below is about the one thing changed.
        XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.handPNG(width: w, height: h, idats: [good]), width: w, height: h), [])
        // IHDR must name the canvas size: the same sound file, checked against another height.
        XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.handPNG(width: w, height: h, idats: [good]), width: w, height: h + 1),
                       ["png:size"])
        XCTAssertEqual(ImageMetadata.pngStreamViolations(
            Self.handPNG(width: w, height: h, idats: [Array(good[0..<5]), Array(good[5...])]), width: w, height: h), [],
                       "split across two IDATs")

        var badAdler = good; badAdler[badAdler.count - 1] ^= 0x01
        var badFilter = raw; badFilter[raw.count / 2 / (1 + w * 4) * (1 + w * 4)] = 5   // a row's filter byte
        let cut = good.count / 2
        let refused: [(String, Data)] = [
            ("trailing bytes after the zlib stream in the last IDAT", Self.handPNG(width: w, height: h, idats: [good + [1, 2, 3]])),
            ("trailing bytes after the zlib stream in a middle IDAT",
             Self.handPNG(width: w, height: h, idats: [Array(good[0..<cut]), Array(good[cut...]) + [9, 9], [7, 7, 7]])),
            ("bytes between the deflate stream and a valid Adler-32",
             Self.handPNG(width: w, height: h, idats: [Array(good.dropLast(4)) + [5, 5] + Array(good.suffix(4))])),
            ("bad Adler-32", Self.handPNG(width: w, height: h, idats: [badAdler])),
            ("inflated one row short", Self.handPNG(width: w, height: h, idats: [try Self.zlib(Array(raw.dropLast(1 + w * 4)))])),
            ("inflated one byte long", Self.handPNG(width: w, height: h, idats: [try Self.zlib(raw + [0])])),
            ("filter byte 5", Self.handPNG(width: w, height: h, idats: [try Self.zlib(badFilter)])),
            ("zlib header with a preset dictionary", Self.handPNG(width: w, height: h, idats: [[0x78, 0xBB] + good.dropFirst(2)])),
            ("zlib header that is not deflate", Self.handPNG(width: w, height: h, idats: [[0x79, 0x9C] + good.dropFirst(2)])),
            ("no IDAT data", Self.handPNG(width: w, height: h, idats: [[]])),
        ]
        for (label, png) in refused {
            XCTAssertEqual(ImageMetadata.pngStreamViolations(png, width: w, height: h), ["png:idat"], label)
        }
    }

    func testTrailingBytesInsideIDATAreAMetadataCheckFailure() throws {
        // Wired into the single exit: a PNG with bytes after its zlib stream is refused there,
        // even though the Portable chunk checker and ImageIO both accept it.
        let w = 8, h = 4
        let png = Self.handPNG(width: w, height: h, idats: [try Self.zlib(Self.scanlines(width: w, height: h)) + [1, 2, 3]])
        XCTAssertEqual(MetadataScrubPNG.check(png), [], "the Portable checker cannot see this (by design)")
        XCTAssertNotNil(CGImageSourceCreateImageAtIndex(try Self.source(png), 0, nil), "ImageIO still decodes it")
        XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(png, as: .png, width: w, height: h)) { error in
            guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(kinds.contains("png:idat"), "\(kinds)")
        }
    }

    func testRealImageIOPNGStreamsPass() throws {
        // ImageIO's own PNG output at several sizes, including a large one split over many IDATs,
        // passes the stream check as written, and the rebuilt file the encoder returns passes too.
        let images = [("1x1", try Self.canvas(width: 1, height: 1)), ("17x9", try Self.canvas(width: 17, height: 9)),
                      ("96x64 transparent", try Self.canvas(transparent: true)),
                      ("640x480 noise", try Self.noise(width: 640, height: 480)),
                      ("2000x1500 noise", try Self.noise(width: 2000, height: 1500))]
        func idatCount(_ png: Data) -> Int {
            // pngChunks collapses IDAT runs, so count the raw IDAT chunks here.
            var count = 0, i = 8
            let b = [UInt8](png)
            while i + 8 <= b.count {
                let n = b[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) }
                if String(decoding: b[(i + 4)..<(i + 8)], as: UTF8.self) == "IDAT" { count += 1 }
                i += 12 + n
            }
            return count
        }
        for (label, image) in images {
            let raw = try MetadataScrubPNG.strip(try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(image), as: .png, quality: 1))
            let png = try ImageEncoder.encode(image, as: .png)
            print("png stream \(label): ImageIO \(raw.count) bytes in \(idatCount(raw)) IDATs, rebuilt \(png.count) bytes in \(idatCount(png))")
            XCTAssertEqual(ImageMetadata.pngStreamViolations(raw, width: image.width, height: image.height), [], label)
            XCTAssertEqual(ImageMetadata.pngStreamViolations(png, width: image.width, height: image.height), [], label)
            XCTAssertEqual(Self.pngChunks(png), Self.pngChunks(raw), label)
            if label.hasPrefix("2000") {
                XCTAssertGreaterThan(idatCount(raw), 1, "the large fixture is meant to be multi-IDAT")
                XCTAssertGreaterThan(idatCount(png), 1, "the rebuilt file splits its IDATs too")
            }
        }
    }

    // MARK: - CHE-66 re-review: JPEG APP2 and the frame header default

    /// Each JPEG segment up to and including SOS: marker, offset of its FF, one past its end.
    /// Assumes a well-formed file.
    static func jpegSegments(_ b: [UInt8]) -> [(marker: UInt8, at: Int, end: Int)] {
        var out: [(UInt8, Int, Int)] = [], i = 2
        while i + 3 < b.count, b[i] == 0xFF {
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            out.append((b[i + 1], i, i + 2 + len))
            if b[i + 1] == 0xDA { break }
            i += 2 + len
        }
        return out
    }

    /// `jpeg` with one ICC APP2 ("ICC_PROFILE", chunk 1 of 1, then `profile`) straight after its
    /// APP0, where the Portable walk keeps it.
    static func withICCAPP2(_ jpeg: Data, _ profile: [UInt8]) throws -> Data {
        let b = [UInt8](jpeg)
        let app0 = try XCTUnwrap(jpegSegments(b).first { $0.marker == 0xE0 })
        let payload = Array("ICC_PROFILE".utf8) + [0, 1, 1] + profile
        let app2 = [0xFF, 0xE2, UInt8((payload.count + 2) >> 8), UInt8((payload.count + 2) & 0xFF)] + payload
        return Data(b[0..<app0.end] + app2 + b[app0.end...])
    }

    func testAnyAPP2IsRefusedAtTheJPEGExit() throws {
        // Finding 2 of the CHE-66 re-review: the Portable walk keeps one ICC APP2 of up to 8 KB
        // when its size field and "acsp" are right, and ImageIO names no profile for a junk one,
        // so 8,064 free bytes passed the exit. ImageIO writes no APP2 for the encoder's canvas
        // (testImageIOWritesNoAPP2ForTheEncodersCanvas), so the exit refuses every APP2, even a
        // real sRGB profile: "jpeg:icc".
        let image = try Self.canvas()
        let clean = try ImageEncoder.encode(image, as: .jpeg)
        let secret = Array(String(repeating: "ICC-SECRET sk-live-0123456789 ", count: 300).utf8.prefix(8192 - 128))
        var fake = [UInt8](repeating: 0, count: 128) + secret
        fake.replaceSubrange(0..<4, with: Self.be32(fake.count))
        fake.replaceSubrange(36..<40, with: Array("acsp".utf8))
        let real = [UInt8](try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData()) as Data)
        for (label, profile) in [("fake profile carrying text", fake), ("the real sRGB profile", real)] {
            let stuffed = try Self.withICCAPP2(clean, profile)
            XCTAssertEqual(MetadataScrubJPEG.check(stuffed), [], "\(label): the Portable walk keeps it, so the Core exit is what refuses")
            XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(stuffed, as: .jpeg, width: image.width, height: image.height), label) { error in
                guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(kinds.contains("jpeg:icc"), "\(label): \(kinds)")
            }
        }
        // Through the public entry point, from a raw encoder that adds the fake profile.
        try withRawEncoder({ canvas, format, q in
            try Self.withICCAPP2(try ImageEncoder.rawEncode(canvas, as: format, quality: q), fake)
        }) {
            XCTAssertThrowsError(try ImageEncoder.encode(image, as: .jpeg)) { error in
                guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(kinds.contains("jpeg:icc"), "\(kinds)")
            }
        }
    }

    func testImageIOWritesNoAPP2ForTheEncodersCanvas() throws {
        // The APP2 refusal must never refuse real output. ImageIO writes an ICC APP2 for a Display
        // P3 or gray image, but the encoder only ever hands it the redrawn 8-bit sRGB canvas, and
        // for that canvas it writes none, whatever the source's colour space or depth.
        let w = 40, h = 24
        func image(_ space: CFString, bitsPerComponent: Int, components: Int, alpha: CGImageAlphaInfo) throws -> CGImage {
            let bpp = bitsPerComponent * components
            var bytes = [UInt8](repeating: 0, count: w * h * bpp / 8)
            for i in bytes.indices { bytes[i] = UInt8(truncatingIfNeeded: i &* 37 &+ i / 5) }
            if alpha != .none { for p in 0..<(w * h) { bytes[p * bpp / 8 + bpp / 8 - 1] = 255 } }   // opaque last channel
            return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: bitsPerComponent, bitsPerPixel: bpp,
                                         bytesPerRow: w * bpp / 8, space: try XCTUnwrap(CGColorSpace(name: space)),
                                         bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                                         provider: try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)),
                                         decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        }
        let sources: [(String, CGImage)] = [
            ("sRGB canvas", try Self.canvas()),
            ("sRGB with alpha 0", try Self.canvas(transparent: true)),
            ("noise 300x200", try Self.noise(width: 300, height: 200)),
            ("Display P3 8-bit", try image(CGColorSpace.displayP3, bitsPerComponent: 8, components: 4, alpha: .premultipliedLast)),
            ("Display P3 16-bit", try image(CGColorSpace.displayP3, bitsPerComponent: 16, components: 4, alpha: .premultipliedLast)),
            ("Adobe RGB", try image(CGColorSpace.adobeRGB1998, bitsPerComponent: 8, components: 4, alpha: .noneSkipLast)),
            ("gray", try image(CGColorSpace.genericGrayGamma2_2, bitsPerComponent: 8, components: 1, alpha: .none)),
            ("gray and alpha", try image(CGColorSpace.genericGrayGamma2_2, bitsPerComponent: 8, components: 2, alpha: .premultipliedLast)),
            ("CMYK", try image(CGColorSpace.genericCMYK, bitsPerComponent: 8, components: 4, alpha: .none)),
        ]
        for (label, source) in sources {
            let direct = Self.jpegLayout(try Self.imageIO(source, .jpeg)).contains("APP2")
            let raw = try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(source), as: .jpeg, quality: RedactDefaults.quality)
            print("jpeg app2 \(label): plain ImageIO of the source \(direct ? "has" : "has no") APP2; the encoder's canvas: \(Self.jpegLayout(raw))")
            XCTAssertFalse(Self.jpegLayout(raw).contains("APP2"), "\(label): ImageIO wrote an APP2 for the encoder's canvas")
            XCTAssertNoThrow(try ImageEncoder.encode(source, as: .jpeg), label)
        }
    }

    func testJPEGWithNoFrameHeaderFoundIsASizeViolation() throws {
        // Nit 8: when the frame reader finds no SOF0 or SOF2, that counts as the wrong size
        // ("jpeg:size"), never as a pass. The stripper is skipped so the bytes reach that line.
        let image = try Self.canvas()
        let clean = [UInt8](try ImageEncoder.encode(image, as: .jpeg))
        let sof = try XCTUnwrap(Self.jpegSegments(clean).first { $0.marker == 0xC0 || $0.marker == 0xC2 })
        let size = try XCTUnwrap(ImageMetadata.jpegFrameSize(clean))
        XCTAssertEqual([size.width, size.height], [image.width, image.height])
        var sof1 = clean; sof1[sof.at + 1] = 0xC1
        let noSOF = Array(clean[0..<sof.at] + clean[sof.end...])
        for (label, bytes) in [("no frame header", noSOF), ("SOF1 frame header", sof1)] {
            XCTAssertNil(ImageMetadata.jpegFrameSize(bytes), label)
            XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(Data(bytes), as: .jpeg, width: image.width, height: image.height,
                                                                 stripJPEG: { $0 }), label) { error in
                guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(kinds.contains("jpeg:size"), "\(label): \(kinds)")
            }
        }
    }

    func testJPEGFromAnotherPictureIsRefusedAtTheExit() throws {
        // CHE-145 through the encoder: a raw encoder that hands back a clean, same-size JPEG of a
        // different picture (the unpainted original, say) passes every segment, size and
        // allowlist check, because none of them decode the scan. JPEGExit.sealed compares the
        // stripped candidate byte for byte with its own encode of the approved canvas: "jpeg:rebuild".
        let image = try Self.canvas()
        let other = try Self.noise(width: image.width, height: image.height)
        try withRawEncoder({ _, format, q in try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(other), as: format, quality: q) }) {
            assertMetadataCheck(["jpeg:rebuild"], .jpeg) { try ImageEncoder.encode(image, as: .jpeg) }
        }
    }

    func testLosslessFileFromAnotherPictureIsRefusedOnItsPixels() throws {
        // The lossless twin of the JPEG exit: a raw encoder that hands back a clean, same-size
        // PNG, TIFF or BMP of a different picture passes every chunk, size and allowlist check.
        // The file is decoded and drawn into the canvas layout, and it must match the canvas
        // byte for byte: "<format>:pixels".
        let image = try Self.canvas()
        let other = try Self.noise(width: image.width, height: image.height)
        try withRawEncoder({ _, format, q in try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(other), as: format, quality: q) }) {
            for format in [ImageFormat.png, .tiff, .bmp] {
                assertMetadataCheck([format.rawValue + ":pixels"], format) { try ImageEncoder.encode(image, as: format) }
            }
        }
    }

    func testLosslessOutputDecodesToTheCanvas() throws {
        // A clean encode of each lossless format passes the pixel comparison, opaque or not.
        for image in [try Self.canvas(), try Self.canvas(transparent: true), try Self.noise(width: 120, height: 80)] {
            for format in [ImageFormat.png, .tiff, .bmp] {
                XCTAssertNoThrow(try ImageEncoder.encode(image, as: format), format.rawValue)
            }
        }
    }

    /// A 256 x 256 premultiplied ramp: row a has alpha a, and column c has colour min(c, a) in
    /// red, its mirror in green and a mix in blue, so every alpha from 0 to 255 appears with
    /// every colour value that alpha allows. The soft edge of a window shadow, in one picture.
    static func alphaRamp() throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
        for a in 0..<256 {
            for c in 0..<256 {
                let i = (a * 256 + c) * 4
                bytes[i] = UInt8(min(c, a)); bytes[i + 1] = UInt8(min(255 - c, a)); bytes[i + 2] = UInt8(min((c * 7) & 255, a))
                bytes[i + 3] = UInt8(a)
            }
        }
        return try image(rgba: bytes, width: 256, height: 256)
    }

    func testLosslessPartialAlphaPassesTheSeal() throws {
        // A screenshot with soft transparent edges must still encode: the writer's unpremultiply
        // and the reader's premultiply have to round trip for every alpha 1 to 254, in all three
        // lossless formats.
        let ramp = try Self.alphaRamp()
        for format in [ImageFormat.png, .tiff, .bmp] {
            XCTAssertNoThrow(try ImageEncoder.encode(ramp, as: format), format.rawValue)
        }
    }

    func testTIFFAndBMPWithColourUnderTransparencyAreRefused() throws {
        // A straight-alpha TIFF or BMP can carry any colour under alpha 0, and every such pixel
        // still premultiplies to 0,0,0,0, so the pixel comparison alone passes it. The file must
        // be the exit's own encode of the canvas, byte for byte: "<format>:rebuild".
        let image = try Self.canvas(transparent: true)
        try withRawEncoder({ canvas, format, q in
            // The canvas in straight alpha, with 0x5A in every colour byte under alpha 0.
            let w = canvas.width, h = canvas.height
            var bytes = try XCTUnwrap(ImageEncoder.premultipliedBytes(canvas))
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] == 0 {
                bytes[i] = 0x5A; bytes[i + 1] = 0x5A; bytes[i + 2] = 0x5A
            }
            let straight = try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                                 space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                                 provider: try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)),
                                                 decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            return try Self.imageIO(straight, format, ImageEncoder.destinationProperties(for: format, quality: q))
        }) {
            for format in [ImageFormat.tiff, .bmp] {
                assertMetadataCheck([format.rawValue + ":rebuild"], format) { try ImageEncoder.encode(image, as: format) }
            }
        }
    }

    func testTIFFAndBMPOutputIsTheExitsOwnEncodeOfTheCanvas() throws {
        // What leaves as TIFF or BMP is ImageIO's own encode of the redrawn canvas, so two
        // encodes of the same picture are the same bytes.
        for image in [try Self.canvas(transparent: true), try Self.alphaRamp()] {
            for format in [ImageFormat.tiff, .bmp] {
                let canvas = try ImageEncoder.sRGBCanvas(image)
                let own = try ImageEncoder.rawEncode(canvas, as: format, quality: RedactDefaults.quality)
                XCTAssertEqual(try ImageEncoder.encode(image, as: format), own, format.rawValue)
            }
        }
    }

    func testJPEGOutputIsTheExitsOwnEncodeOfTheCanvas() throws {
        // What leaves is JPEGExit's own stripped encode of the redrawn canvas, at the clamped
        // quality, never the raw encoder's bytes.
        let image = try Self.noise(width: 120, height: 80)
        for quality in [RedactDefaults.quality, 0.0, 2.0] {
            let out = try ImageEncoder.encode(image, as: .jpeg, quality: quality)
            let canvas = try ImageEncoder.sRGBCanvas(image)
            let q = ImageEncoder.clamped(quality)
            let own = try MetadataScrubJPEG.strip(try JPEGExit.encode(canvas, quality: q))
            XCTAssertEqual(out, own, "quality \(quality)")
            XCTAssertEqual(try JPEGExit.sealed(out, canvas: canvas, quality: q), out, "quality \(quality)")
        }
    }

    // MARK: - Headroom (macOS 26 HEIC)

    /// macOS 26 ImageIO adds a top-level "Headroom" number to HEIC output (1 for SDR); macOS 27
    /// does not. The allowlist takes it only as a number equal to 1: the canvas is always SDR
    /// sRGB, so any other value, type or a boolean is "hdr". Stubbed dictionaries, so this runs
    /// the same on either OS.
    func testHeadroomIsAllowedOnlyAsTheNumberOne() {
        func check(_ extra: [String: Any]) -> Set<String> {
            var props: [String: Any] = ["ColorModel": "RGB", "Depth": 8, "PixelWidth": 96, "PixelHeight": 64,
                                        "Orientation": 1, "ProfileName": ImageMetadata.sRGBProfileName, "PrimaryImage": true]
            props.merge(extra) { _, new in new }
            return ImageMetadata.propertyViolations(props, width: 96, height: 64)
        }
        XCTAssertEqual(check([:]), [])
        XCTAssertEqual(check(["Headroom": 1]), [])
        XCTAssertEqual(check(["Headroom": 1.0]), [])
        XCTAssertEqual(check(["Headroom": NSNumber(value: Float(1))]), [])
        XCTAssertEqual(check(["Headroom": 4.9]), ["hdr"])
        XCTAssertEqual(check(["Headroom": 0]), ["hdr"])
        XCTAssertEqual(check(["Headroom": Double.nan]), ["hdr"])
        XCTAssertEqual(check(["Headroom": kCFBooleanTrue as Any]), ["hdr"])
        XCTAssertEqual(check(["Headroom": "1"]), ["hdr"])
        XCTAssertEqual(check(["Headroom": ["Value": 1]]), ["hdr"])
        // Any other unknown top-level key still fails closed.
        XCTAssertEqual(check(["HeadroomNote": 1]), ["property"])
    }
}
