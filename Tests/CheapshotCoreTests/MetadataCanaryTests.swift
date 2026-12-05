// Swift. CHE-70 (CS-46, redact engine plan M7 and M12): metadata canaries in every source format
// must never reach the bytes the redact exit writes, or the file it publishes.
//
// A canary source is a real file in each of the six formats, written by ImageIO with fake values
// that are easy to search for: GPS, camera make and model, software, capture date, IPTC city, an
// XMP field, an EXIF user comment, and an embedded thumbnail (in JPEG, a magenta one that differs
// from the picture). Each source is decoded the way the engine reads a file (ImageLoader), sent
// through ImageEncoder into every format, and the output bytes are searched for every canary as
// ASCII, UTF-16LE and UTF-16BE. A JPEG output must hold one SOI and no output may carry a
// thumbnail. Then Redact.publish writes one output next to a source that carries a
// com.apple.metadata:kMDItemWhereFroms attribute, and the published file must have none. That
// last check is a tripwire, not an audit: Redact.publish writes a new file (openat O_CREAT|O_EXCL)
// and links it into place, so no path today copies an attribute from the source. It fails if a
// future publish copies or clones the input (copyItem, copyfile, clonefile).
//
// Known limits pinned here, not fixed: HEIC and GIF outputs have no seal yet (they pass the
// canary checks, which do not depend on the seal); a canvas with any transparent pixel is refused
// as HEIC with `heic:auxiliary`. The full engine version of this test is
// RedactImageTests.testNoSourceCanarySurvivesInAnyFormat, which waits for Redact.image (CS-44).
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCore

final class MetadataCanaryTests: XCTestCase {

    // MARK: - Canaries

    // Fake values. None is a real place, device or program. Each text one has a CNRY prefix so a
    // search for it cannot match image data by chance.
    static let make = "CNRY-MAKE-7Q1", model = "CNRY-MODEL-7Q2", software = "CNRY-SOFT-7Q3"
    static let city = "CNRY-CITY-7Q4", xmp = "CNRY-XMP-7Q5", comment = "CNRY-UCOM-7Q6"
    static let gpsMethod = "CNRY-GPS-7Q7", taken = "2001:02:03 04:05:06"
    static let texts = [make, model, software, city, xmp, comment, gpsMethod, taken]

    /// The GPS latitude as bytes. ImageIO keeps no GPS text field in JPEG, TIFF or HEIC (measured
    /// on macOS 27.2: ProcessingMethod and AreaInformation are both dropped), so the coordinates
    /// get their own byte canary: 12.3456 is written as three unsigned rationals, 12/1 20/1
    /// 4416/100, which is 24 bytes no picture holds by chance. Searched in both byte orders. Those
    /// rationals were measured too: ImageIO on macOS 27.2 writes 12.3456 as exactly 12/1 20/1 4416/100.
    /// 12.3456 N, 45.6789 W is open Atlantic ocean, not a place anyone lives.
    static let latitude = 12.3456, longitude = 45.6789, gpsLatitude = "gps-latitude"
    static let latitudeRationals: [UInt32] = [12, 1, 20, 1, 4416, 100]
    static let binaries: [(String, Data)] = [
        ("\(gpsLatitude)/be", Data(latitudeRationals.flatMap { withUnsafeBytes(of: $0.bigEndian, Array.init) })),
        ("\(gpsLatitude)/le", Data(latitudeRationals.flatMap { withUnsafeBytes(of: $0.littleEndian, Array.init) })),
    ]

    /// Every place `needle` could sit in a file: ASCII (UTF-8), UTF-16 little and big endian.
    static func encodings(_ needle: String) -> [(String, Data)] {
        [("ascii", Data(needle.utf8)),
         ("utf16le", needle.data(using: .utf16LittleEndian)!),
         ("utf16be", needle.data(using: .utf16BigEndian)!)]
    }

    /// The canaries found in `data`, as "value/encoding". Empty means the file is clean.
    static func canariesIn(_ data: Data) -> [String] {
        texts.flatMap { text in encodings(text).compactMap { name, bytes in data.range(of: bytes) == nil ? nil : "\(text)/\(name)" } }
            + binaries.compactMap { name, bytes in data.range(of: bytes) == nil ? nil : name }
    }

    /// The canary values found in `data`, without the encoding: what a source carries.
    static func valuesIn(_ data: Data) -> Set<String> {
        Set(canariesIn(data).map { String($0[..<$0.lastIndex(of: "/")!]) })
    }

    /// The properties every source is written with: GPS (numbers and a text field), TIFF make,
    /// model and software, EXIF capture date and user comment, IPTC city.
    static let props: [CFString: Any] = [
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: latitude, kCGImagePropertyGPSLatitudeRef: "N",
                                        kCGImagePropertyGPSLongitude: longitude, kCGImagePropertyGPSLongitudeRef: "W",
                                        kCGImagePropertyGPSProcessingMethod: gpsMethod],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: make, kCGImagePropertyTIFFModel: model,
                                         kCGImagePropertyTIFFSoftware: software],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: taken,
                                         kCGImagePropertyExifUserComment: comment],
        kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: city],
    ]

    // MARK: - Fixtures

    /// One file of `image` in `format`, carrying `props`, an XMP headline and (where the format
    /// has one) an embedded thumbnail. Written in two passes, as in ImageEncoderTests: ImageIO
    /// maps the properties into its metadata tree, the XMP field is added to that tree, then the
    /// tree is written back with the image.
    static func canarySource(_ image: CGImage, _ format: ImageFormat) throws -> Data {
        let type = ImageEncoder.typeIdentifier(for: format) as CFString
        let first = NSMutableData()
        // Plain throws, not XCTUnwrap: the HEIC probe in `formats` calls this and must get an
        // ImageEncoder.Failure that isHEICSkip can judge, not a recorded test failure.
        guard let d1 = CGImageDestinationCreateWithData(first, type, 1, nil) else { throw ImageEncoder.Failure.encode("canary source \(format.rawValue): no destination") }
        CGImageDestinationAddImage(d1, image, props as CFDictionary)
        guard CGImageDestinationFinalize(d1) else { throw ImageEncoder.Failure.encode("canary source \(format.rawValue): first pass") }
        guard let src = CGImageSourceCreateWithData(first, nil) else { throw ImageEncoder.Failure.encode("canary source \(format.rawValue): first pass unreadable") }
        let tree = CGImageSourceCopyMetadataAtIndex(src, 0, nil).flatMap { CGImageMetadataCreateMutableCopy($0) }
            ?? CGImageMetadataCreateMutable()
        _ = CGImageMetadataSetValueWithPath(tree, nil, "photoshop:Headline" as CFString, xmp as CFString)
        let out = NSMutableData()
        guard let d2 = CGImageDestinationCreateWithData(out, type, 1, nil) else { throw ImageEncoder.Failure.encode("canary source \(format.rawValue): no destination") }
        CGImageDestinationAddImageAndMetadata(d2, image, tree, [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
        guard CGImageDestinationFinalize(d2) else { throw ImageEncoder.Failure.encode("canary source \(format.rawValue): second pass") }
        return out as Data
    }

    /// A w x h canvas of one opaque colour.
    static func flat(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, width w: Int, height h: Int) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Offset of the first JPEG marker after SOI that is not an APPn segment: where the
    /// metadata ends and the picture's tables begin. Assumes a well-formed file.
    static func endOfAPPSegments(_ b: [UInt8]) -> Int {
        var i = 2
        while i + 3 < b.count, b[i] == 0xFF, (0xE0...0xEF).contains(b[i + 1]) {
            i += 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
        }
        return i
    }

    /// A JPEG whose picture is `image` but whose metadata segments (EXIF with its thumbnail, XMP,
    /// IPTC) come from a canary file of an all-magenta picture. So the embedded thumbnail is
    /// magenta and the picture is not: a thumbnail that leaks into the output shows as magenta.
    static func jpegWithMagentaThumbnail(_ image: CGImage) throws -> Data {
        let magenta = [UInt8](try canarySource(try flat(1, 0, 1, width: image.width, height: image.height), .jpeg))
        let picture = [UInt8](try ImageEncoderTests.imageIO(image, .jpeg))
        let spliced = magenta[0..<endOfAPPSegments(magenta)] + picture[endOfAPPSegments(picture)...]
        return Data(spliced)
    }

    /// The formats this suite runs: `ImageEncoderTests.writable()`, minus HEIC when a probe shows
    /// this system cannot write it. The probe uses the same rule as ImageEncoderTests.isHEICSkip:
    /// on macOS a HEIC failure is a real failure, off macOS (the iOS Simulator, ios-core) a failed
    /// HEIC encode is a printed skip.
    static let formats: [ImageFormat] = {
        let all = ImageEncoderTests.writable()
        guard all.contains(.heic), let probe = try? ImageEncoderTests.canvas() else { return all }
        do {
            _ = try ImageEncoder.encode(probe, as: .heic)
            _ = try canarySource(probe, .heic)
            return all
        } catch let error where ImageEncoderTests.isHEICSkip(error, .heic) {
            print("skip heic: \(error)")
            return all.filter { $0 != .heic }
        } catch {
            return all   // a real HEIC failure on macOS: the tests hit it and fail
        }
    }()

    /// The canary source for `format`: the JPEG one carries the magenta thumbnail.
    static func source(_ format: ImageFormat, _ image: CGImage) throws -> Data {
        format == .jpeg ? try jpegWithMagentaThumbnail(image) : try canarySource(image, format)
    }

    /// The canaries each source format really holds on this system, checked before any output
    /// is judged, so a source that silently dropped its metadata cannot make the test pass.
    /// The exact sets are checked on macOS only; on every platform each source but BMP must
    /// carry at least one canary. Measured on macOS 27.2: ImageIO writes the GPS text field only into PNG
    /// and GIF, the latitude rationals into every format but GIF, and BMP holds no metadata at
    /// all (it still goes through the output checks, which then test the decode and encode path).
    static let mustCarry: [ImageFormat: Set<String>] = [
        .jpeg: [make, model, software, city, xmp, comment, taken, gpsLatitude],
        .tiff: [make, model, software, city, xmp, comment, taken, gpsLatitude],
        .heic: [make, model, software, city, xmp, comment, taken, gpsLatitude],
        .png: Set(texts + [gpsLatitude]),
        .gif: [make, model, software, city, xmp, comment, gpsMethod],
        .bmp: [],
    ]

    /// True for a magenta pixel at byte offset `i`: red and blue high, green low. JPEG chroma
    /// loss lifts the green of pure magenta to about 64, so the bound is 100.
    static func isMagenta(_ px: [UInt8], _ i: Int) -> Bool { px[i] > 200 && px[i + 1] < 100 && px[i + 2] > 200 }

    /// Pixels of the decoded output that are magenta.
    static func magentaPixels(_ data: Data) throws -> Int {
        let image = try XCTUnwrap(ImageLoader.load(data: data))
        let px = try ImageEncoderTests.rgba(image)
        return stride(from: 0, to: px.count, by: 4).filter { isMagenta(px, $0) }.count
    }

    /// True when `data` carries an embedded thumbnail: ImageIO hands back something smaller than
    /// the picture, or the container lists a thumbnail image. Same test as ImageEncoderTests.
    static func hasThumbnail(_ data: Data, width: Int, height: Int) throws -> Bool {
        let src = try ImageEncoderTests.source(data)
        let opts = [kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
                    kCGImageSourceThumbnailMaxPixelSize: max(width, height)] as CFDictionary
        if let t = CGImageSourceCreateThumbnailAtIndex(src, 0, opts), t.width != width || t.height != height { return true }
        let container = CGImageSourceCopyProperties(src, nil) as? [String: Any] ?? [:]
        let images = (container["{FileContents}"] as? [String: Any])?["Images"] as? [[String: Any]] ?? []
        return images.contains { (($0["ThumbnailImages"] as? [Any])?.count ?? 0) > 0 }
    }

    /// The canaries in the metadata tree ImageIO parses out of `data`, serialized as XMP. This
    /// catches what a raw byte search cannot: a value stored compressed (a PNG zTXt or iTXt
    /// chunk) or reformatted (an XMP date, 2001-02-03T04:05:06, or a GPS coordinate as text).
    static func canariesInMetadataTree(_ data: Data) throws -> [String] {
        guard let tree = CGImageSourceCopyMetadataAtIndex(try ImageEncoderTests.source(data), 0, nil),
              let xmpData = CGImageMetadataCreateXMPData(tree, nil) else { return [] }
        let xmp = xmpData as Data
        let reformatted = ["2001-02-03T04:05:06", "12,20.736N", "45,40.734W"].filter { xmp.range(of: Data($0.utf8)) != nil }
        return canariesIn(xmp) + reformatted.map { "\($0)/xmp" }
    }

    // MARK: - Sources are real canaries

    func testEachSourceCarriesItsCanaries() throws {
        let image = try ImageEncoderTests.canvas(width: 400, height: 300)
        for format in Self.formats {
            let data = try Self.source(format, image)
            let found = Self.valuesIn(data)
            let want = try XCTUnwrap(Self.mustCarry[format])
            // Every platform: a source with no canary at all would make its output checks vacuous.
            if format != .bmp {
                XCTAssertFalse(found.isEmpty, "\(format.rawValue) source carries no canary; its output checks would be vacuous")
            }
            // Measured on macOS only: another ImageIO (the iOS Simulator) may write another subset.
            if ImageEncoderTests.isMac {
                XCTAssertTrue(want.isSubset(of: found), "\(format.rawValue) source lost canaries: \(want.subtracting(found).sorted())")
                // The parsed-tree search must find something in each source, or its clean result
                // on the outputs proves nothing. Measured on macOS 27.2: ImageIO writes the XMP date
                // into every format but BMP, and the GPS coordinates as XMP text into all but GIF.
                let tree = Set(try Self.canariesInMetadataTree(data))
                if format != .bmp {
                    XCTAssertFalse(tree.isEmpty, "\(format.rawValue) source: the metadata tree search finds nothing")
                }
                let treeWant: Set<String>
                switch format {
                case .jpeg, .tiff, .png, .heic: treeWant = ["2001-02-03T04:05:06/xmp", "12,20.736N/xmp", "45,40.734W/xmp"]
                case .gif: treeWant = ["2001-02-03T04:05:06/xmp"]
                default: treeWant = []
                }
                XCTAssertTrue(treeWant.isSubset(of: tree), "\(format.rawValue) source: tree lacks \(treeWant.subtracting(tree).sorted())")
            }
            print("canary source \(format.rawValue): \(data.count) bytes, carries \(found.sorted())")
        }
    }

    func testJPEGSourceHasAMagentaThumbnailOverAPictureWithNoMagenta() throws {
        let image = try ImageEncoderTests.canvas(width: 400, height: 300)
        let data = try Self.source(.jpeg, image)
        XCTAssertTrue(try Self.hasThumbnail(data, width: 400, height: 300), "the fixture has no embedded thumbnail")
        let thumb = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(try ImageEncoderTests.source(data), 0,
            [kCGImageSourceCreateThumbnailFromImageIfAbsent: false, kCGImageSourceThumbnailMaxPixelSize: 400] as CFDictionary))
        let tp = try ImageEncoderTests.rgba(thumb)
        let magenta = stride(from: 0, to: tp.count, by: 4).filter { Self.isMagenta(tp, $0) }.count
        XCTAssertEqual(magenta, thumb.width * thumb.height, "the thumbnail is not all magenta")
        XCTAssertEqual(try Self.magentaPixels(data), 0, "the picture itself must hold no magenta")
        XCTAssertEqual(ImageEncoderTests.soiCount(data), 2, "picture and thumbnail: two SOI markers in the source")
    }

    // MARK: - Outputs are clean

    func testNoSourceCanaryReachesAnyOutputFormat() throws {
        let image = try ImageEncoderTests.canvas(width: 400, height: 300)
        let formats = Self.formats
        for from in formats {
            let source = try Self.source(from, image)
            let decoded = try XCTUnwrap(ImageLoader.load(data: source), "\(from.rawValue) source does not decode")
            for to in formats {
                let name = "\(from.rawValue) -> \(to.rawValue)"
                let out = try ImageEncoder.encode(decoded, as: to)
                XCTAssertEqual(Self.canariesIn(out), [], "\(name): canary in the output bytes")
                XCTAssertFalse(try Self.hasThumbnail(out, width: 400, height: 300), "\(name): embedded thumbnail")
                XCTAssertEqual(try Self.magentaPixels(out), 0, "\(name): the magenta thumbnail reached the picture")
                XCTAssertEqual(CGImageSourceGetCount(try ImageEncoderTests.source(out)), 1, "\(name): a second image in the output")
                XCTAssertEqual(try Self.canariesInMetadataTree(out), [], "\(name): canary in the parsed metadata tree")
                let p = try ImageEncoderTests.properties(out)
                for key in ["{GPS}", "{IPTC}", "{ExifAux}", "{MakerApple}"] { XCTAssertNil(p[key], "\(name): \(key) in the output") }
                for key in ["Make", "Model", "Software"] { XCTAssertNil((p["{TIFF}"] as? [String: Any])?[key], "\(name): TIFF \(key) in the output") }
                for key in ["UserComment", "DateTimeOriginal"] { XCTAssertNil((p["{Exif}"] as? [String: Any])?[key], "\(name): EXIF \(key) in the output") }
                if to == .jpeg { XCTAssertEqual(ImageEncoderTests.soiCount(out), 1, "\(name): a second SOI is a second picture (M12)") }
            }
        }
    }

    func testTransparentCanarySourceIsRefusedAsHEICAndCleanElsewhere() throws {
        // Known limit (heic:auxiliary): HEIC alpha is an auxiliary item and the allowlist refuses
        // every auxiliary item, so a canvas with transparent pixels is refused, not written.
        let clear = try ImageEncoderTests.canvas(width: 400, height: 300, transparent: true)
        let decoded = try XCTUnwrap(ImageLoader.load(data: try Self.canarySource(clear, .png)))
        for to in Self.formats {
            if to == .heic {
                XCTAssertThrowsError(try ImageEncoder.encode(decoded, as: .heic)) { error in
                    if ImageEncoderTests.isHEICSkip(error, .heic) { print("skip heic transparent: \(error)"); return }
                    XCTAssertEqual(error as? ImageEncoder.Failure, .metadataCheck(["heic:auxiliary"]), "transparent png -> heic")
                }
                continue
            }
            let out = try ImageEncoder.encode(decoded, as: to)
            XCTAssertEqual(Self.canariesIn(out), [], "transparent png -> \(to.rawValue): canary in the output bytes")
        }
    }

    // MARK: - The published file

    func testPublishedFileHasNoWhereFromsAttribute() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("canary-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }

        // The source carries the attribute a browser download gets: a binary plist of URLs.
        let input = dir.appendingPathComponent("source.png")
        let image = try ImageEncoderTests.canvas(width: 400, height: 300)
        try Self.canarySource(image, .png).write(to: input)
        let attr = "com.apple.metadata:kMDItemWhereFroms"
        let plist = try PropertyListSerialization.data(fromPropertyList: ["https://example.invalid/CNRY-WHERE-7Q8"],
                                                       format: .binary, options: 0)
        let set = plist.withUnsafeBytes { setxattr(input.path, attr, $0.baseAddress, plist.count, 0, 0) }
        XCTAssertEqual(set, 0, "could not tag the source: errno \(errno)")
        XCTAssertGreaterThan(getxattr(input.path, attr, nil, 0, 0, 0), 0, "the source has no WhereFroms attribute")

        let decoded = try XCTUnwrap(ImageLoader.load(path: input.path))
        for format in Self.formats {
            let final = dir.appendingPathComponent("redacted.\(format.rawValue)")
            let bytes = try ImageEncoder.encode(decoded, as: format)
            let published = try Redact.publish(bytes, to: final, inputs: [input])
            XCTAssertEqual(try Data(contentsOf: published.url), bytes, "\(format.rawValue): published bytes")
            let path = published.url.path
            let got = getxattr(path, attr, nil, 0, 0, 0)
            let why = errno
            XCTAssertLessThan(got, 0, "\(format.rawValue): WhereFroms on the published file")
            // errno is only meaningful after a failed call; on success it holds a stale value.
            if got < 0 {
                XCTAssertEqual(why, ENOATTR, "\(format.rawValue): getxattr failed for a reason other than no attribute: errno \(why)")
            }
            let names = try Self.xattrNames(path)
            XCTAssertEqual(names.filter { $0.hasPrefix("com.apple.metadata:") }, [], "\(format.rawValue): \(names)")
        }
    }

    /// The extended attribute names on `path`. Throws when listxattr fails, so an unreadable
    /// file cannot pass as one with no attributes.
    static func xattrNames(_ path: String) throws -> [String] {
        struct ListFailed: Error { let errno: Int32 }
        let n = listxattr(path, nil, 0, 0)
        if n < 0 { throw ListFailed(errno: errno) }
        guard n > 0 else { return [] }
        var buf = [CChar](repeating: 0, count: n)
        let m = listxattr(path, &buf, n, 0)
        if m < 0 { throw ListFailed(errno: errno) }
        return buf.prefix(m).split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
    }
}
