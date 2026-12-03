// Swift. JPEGExit.sealed (CHE-145, PR C): the JPEG exit returns only its own fresh encode of the
// approved canvas, and only when the candidate's stripped bytes equal that encode byte for byte.
//
// Order: gate G3 first (ImageIO must be byte-deterministic, or every JPEG is refused and the
// design needs a fallback), then the three p6c probe cases (ported from the CHE-66 review probe
// testFINDING_jpeg_scanDataIsAFreeChannel), then the cases the #76 walk cannot catch (a valid
// encode of a different canvas, one DQT value, one coefficient bit), then a seeded mutation fuzz
// that checks the exit is never looser than the old gates (strip, check, verify).
// CHEAPSHOT_LARGE_FUZZ=1 raises the fuzz from 20,000 to 200,000 mutations.
import XCTest
import CoreGraphics
import ImageIO
@testable import CheapshotCore

final class JPEGExitTests: XCTestCase {
    // MARK: - Helpers

    /// A canvas in the engine's layout (`ImageEncoder.sRGBCanvas` on the engine stack): 8-bit,
    /// 4-channel, premultiplied-last sRGB (or another 32-bpp layout through `info`). Noise from a
    /// fixed LCG when `seed` is set (bytes 0 to 2 of each pixel; byte 3 stays 255, which is the
    /// alpha in RGBA and BGRA, so premultiplied values stay legal), else white; then each rect in
    /// `paint` is filled black (CoreGraphics origin, bottom left).
    static func canvas(_ w: Int, _ h: Int, seed: UInt32? = nil,
                       info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue, paint: [CGRect] = []) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        if var s = seed {
            for i in pixels.indices where i % 4 != 3 { s = s &* 1_664_525 &+ 1_013_904_223; pixels[i] = UInt8(s >> 24) }
        }
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: info) else { return nil }
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for rect in paint { ctx.fill(rect) }
            return ctx.makeImage()
        }
        return try XCTUnwrap(image)
    }

    /// An 8-bit canvas in another colour space or depth, for the canvas gate.
    static func otherCanvas(_ w: Int, _ h: Int, space name: CFString, components: Int, bits: Int, info: UInt32) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: name))
        let bytesPerRow = w * components * bits / 8
        var pixels = [UInt8](repeating: 0x80, count: h * bytesPerRow)
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: bits, bytesPerRow: bytesPerRow,
                      space: space, bitmapInfo: info)?.makeImage()
        }
        return try XCTUnwrap(image)
    }

    /// The stripped encode the exit compares against.
    static func reference(_ canvas: CGImage, _ quality: Double) throws -> Data {
        try MetadataScrubJPEG.strip(try JPEGExit.encode(canvas, quality: quality), keepingICC: false)
    }

    /// (marker, offset of its FF, one past its end) for each segment up to and including SOS.
    static func segments(_ b: [UInt8]) -> [(marker: UInt8, at: Int, end: Int)] {
        var out: [(UInt8, Int, Int)] = [], i = 2
        while i + 3 < b.count, b[i] == 0xFF {
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            out.append((b[i + 1], i, i + 2 + len))
            if b[i + 1] == 0xDA { break }
            i += 2 + len
        }
        return out
    }

    /// The old gates, the most the engine's exit checks today plus the #76 walk: strip (dropping
    /// ICC, CHE-183), then `MetadataScrubJPEG.check`, then `JPEGScanVerifier.verify`. Returns the
    /// stripped bytes when all three pass, else nil.
    static func oldGates(_ candidate: Data) -> Data? {
        guard let s = try? MetadataScrubJPEG.strip(candidate, keepingICC: false), MetadataScrubJPEG.check(s).isEmpty,
              (try? JPEGScanVerifier.verify(s)) != nil else { return nil }
        return s
    }

    /// Fake text, assembled at runtime so no whole secret-shaped string sits in this file.
    static let secret = Array(String(repeating: "GPS 40.7128,-74.0060 token " + "sk" + "-live-THIS-SHOULD-NOT-SURVIVE ", count: 100).utf8)

    /// Asserts `sealed` throws, with `kind` when given, and that the refusal names no byte of
    /// the secret.
    func assertRefused(_ candidate: Data, canvas: CGImage, quality: Double = RedactDefaults.quality, kind: String? = nil,
                       _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        do {
            let out = try JPEGExit.sealed(candidate, canvas: canvas, quality: quality)
            XCTFail("\(label): sealed returned \(out.count) bytes", file: file, line: line)
        } catch {
            let refusal = error as? JPEGExit.Refusal
            XCTAssertNotNil(refusal, "\(label): \(error)", file: file, line: line)
            if let kind { XCTAssertEqual(refusal?.kind, kind, label, file: file, line: line) }
            XCTAssertFalse("\(error)".contains("GPS") || "\(error)".contains("sk-live"), "\(label): content in the error", file: file, line: line)
            print("JPEGExit refused \(label): \(error)")
        }
    }

    // MARK: - Gate G3: ImageIO's JPEG encode is byte-deterministic

    /// The design leans on this: the exit's own encode of the canvas must equal the encoder's.
    /// Sizes 64x64, 1920x1080, 4096x4096 noise; qualities 0.5, the default, 1.0; 10 encodes in a
    /// row and 3 rounds of 4 at once on separate threads, all equal to the first; plus one encode of
    /// a separately built, pixel-equal canvas (the bytes follow the pixels, not the CGImage object).
    func testImageIOEncodeIsDeterministic() throws {
        var table = ["size | quality | bytes | serial 10 | threads 3x4 | pixel-equal copy | ms per encode"]
        var differing = 0
        for (w, h) in [(64, 64), (1920, 1080), (4096, 4096)] {
            let canvas = try Self.canvas(w, h, seed: 145)
            let copy = try Self.canvas(w, h, seed: 145)
            for q in [0.5, RedactDefaults.quality, 1.0] {
                let start = Date()
                let first = try JPEGExit.encode(canvas, quality: q)
                let ms = Date().timeIntervalSince(start) * 1000
                var serial = 0
                for _ in 0..<10 where try JPEGExit.encode(canvas, quality: q) != first { serial += 1 }
                var threaded = 0
                for _ in 0..<3 {
                    var out = [Data?](repeating: nil, count: 4)
                    out.withUnsafeMutableBufferPointer { slots in
                        DispatchQueue.concurrentPerform(iterations: 4) { slots[$0] = try? JPEGExit.encode(canvas, quality: q) }
                    }
                    threaded += out.filter { $0 != first }.count
                }
                let copied = try JPEGExit.encode(copy, quality: q) == first ? 0 : 1
                differing += serial + threaded + copied
                table.append("\(w)x\(h) | \(q) | \(first.count) | \(serial)/10 differ | \(threaded)/12 differ | \(copied)/1 differ | \(String(format: "%.0f", ms))")
            }
        }
        print("G3 ImageIO JPEG determinism\n" + table.joined(separator: "\n"))
        XCTAssertEqual(differing, 0, "ImageIO's JPEG encode is not byte-deterministic: the re-encode design cannot hold (G3 red)")
    }

    // MARK: - Accepted

    func testHonestEncodeIsAcceptedAndReturnsTheReference() throws {
        var checked = 0
        for (w, h, seed) in [(1, 1, UInt32?.none), (37, 23, 145), (96, 64, nil), (300, 200, 7), (1000, 750, 9)] {
            let canvas = try Self.canvas(w, h, seed: seed, paint: [CGRect(x: 0, y: 0, width: w / 2, height: h / 2)])
            for q in [RedactDefaults.qualityRange.lowerBound, RedactDefaults.quality, RedactDefaults.qualityRange.upperBound] {
                let raw = try JPEGExit.encode(canvas, quality: q)
                let reference = try Self.reference(canvas, q)
                // Raw ImageIO bytes (what the engine's raw encoder hands over) and already-stripped bytes.
                for candidate in [raw, reference] {
                    let out = try JPEGExit.sealed(candidate, canvas: canvas, quality: q)
                    XCTAssertEqual(out, reference, "\(w)x\(h) q\(q)")
                    XCTAssertEqual(MetadataScrubJPEG.check(out), [], "\(w)x\(h) q\(q)")
                    XCTAssertNoThrow(try JPEGScanVerifier.verify(out), "\(w)x\(h) q\(q)")
                    checked += 1
                }
            }
        }
        print("JPEGExit honest encodes accepted: \(checked)")
    }

    /// CHE-183 / CHE-200: the exit drops ICC APP2 before the scan walk. A candidate carrying a
    /// whole ICC profile (here ImageIO's own gray profile, spliced in after JFIF) is accepted, and
    /// what leaves is the reference: no APP2, no profile byte. The output decodes to the same
    /// sRGB pixels as the raw ImageIO encode, so dropping the profile changes no colour.
    func testCandidateWithICCProfileIsAcceptedWithTheProfileDropped() throws {
        let gray = try Self.otherCanvas(64, 48, space: CGColorSpace.genericGrayGamma2_2, components: 1, bits: 8,
                                        info: CGImageAlphaInfo.none.rawValue)
        let grayStripped = [UInt8](try MetadataScrubJPEG.strip(try JPEGExit.encode(gray, quality: RedactDefaults.quality)))
        let app2 = try XCTUnwrap(Self.segments(grayStripped).first { $0.marker == 0xE2 }, "ImageIO wrote no gray profile")
        let profile = Array(grayStripped[app2.at..<app2.end])
        for (w, h, seed) in [(1, 1, UInt32?.none), (37, 23, 145), (300, 200, 7)] {
            let canvas = try Self.canvas(w, h, seed: seed, paint: [CGRect(x: 0, y: 0, width: w / 2, height: h / 2)])
            let q = RedactDefaults.quality
            let raw = try JPEGExit.encode(canvas, quality: q)
            let reference = try Self.reference(canvas, q)
            XCTAssertNil(reference.range(of: Data("ICC_PROFILE".utf8)), "\(w)x\(h): reference carries ICC")
            var withICC = [UInt8](reference)
            let jfif = try XCTUnwrap(Self.segments(withICC).first { $0.marker == 0xE0 })
            withICC.insert(contentsOf: profile, at: jfif.end)
            XCTAssertEqual(MetadataScrubJPEG.check(Data(withICC)), [], "\(w)x\(h): plain check should accept the spliced profile")
            let out = try JPEGExit.sealed(Data(withICC), canvas: canvas, quality: q)
            XCTAssertEqual(out, reference, "\(w)x\(h)")
            XCTAssertNil(out.range(of: Data("ICC_PROFILE".utf8)), "\(w)x\(h): profile left")
            XCTAssertNoThrow(try JPEGScanVerifier.verify(out), "\(w)x\(h)")
            XCTAssertEqual(try Self.decodedSRGB(out), try Self.decodedSRGB(raw), "\(w)x\(h): colours changed")
        }
    }

    /// The JPEG decoded by ImageIO and drawn into an 8-bit RGBX sRGB buffer.
    static func decodedSRGB(_ jpeg: Data) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        XCTAssertTrue(drawn)
        return pixels
    }

    /// The canvas check permits premultiplied or skipped alpha in either position and leaves byte
    /// order to the caller, so every 32-bpp sRGB layout it permits must round-trip too: macOS-native BGRA (premultiplied first, 32-bit
    /// little endian), RGBX (none, skip last) and XRGB (none, skip first). For each: the honest
    /// encode is accepted and returns the reference, and 5 encodes in a row are byte-equal.
    func testOtherPermittedLayoutsAreAcceptedAndReturnTheReference() throws {
        let layouts: [(String, UInt32)] = [
            ("BGRA premultipliedFirst|byteOrder32Little", CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            ("RGBX noneSkipLast", CGImageAlphaInfo.noneSkipLast.rawValue),
            ("XRGB noneSkipFirst", CGImageAlphaInfo.noneSkipFirst.rawValue),
        ]
        var checked = 0
        for (name, info) in layouts {
            for (w, h, seed) in [(1, 1, UInt32?.none), (37, 23, 145), (300, 200, 7)] {
                let canvas = try Self.canvas(w, h, seed: seed, info: info, paint: [CGRect(x: 0, y: 0, width: w / 2, height: h / 2)])
                XCTAssertEqual(canvas.bitmapInfo.rawValue & (CGBitmapInfo.alphaInfoMask.rawValue | CGBitmapInfo.byteOrderMask.rawValue),
                               info, "\(name): the canvas kept its layout")
                XCTAssertTrue(JPEGExit.isApprovedCanvas(canvas), "\(name): the canvas check permits it")
                for q in [RedactDefaults.qualityRange.lowerBound, RedactDefaults.quality, RedactDefaults.qualityRange.upperBound] {
                    let raw = try JPEGExit.encode(canvas, quality: q)
                    for _ in 0..<5 { XCTAssertEqual(try JPEGExit.encode(canvas, quality: q), raw, "\(name) \(w)x\(h) q\(q): not deterministic") }
                    let reference = try Self.reference(canvas, q)
                    for candidate in [raw, reference] {
                        XCTAssertEqual(try JPEGExit.sealed(candidate, canvas: canvas, quality: q), reference, "\(name) \(w)x\(h) q\(q)")
                        checked += 1
                    }
                }
            }
        }
        print("JPEGExit other permitted layouts accepted: \(checked)")
    }

    // MARK: - The three p6c cases (testFINDING_jpeg_scanDataIsAFreeChannel)

    /// 1. Text between the end of the last MCU and EOI. The scrubber passes it; the exit does not.
    func testBytesBeforeEOIAreRefused() throws {
        let canvas = try Self.canvas(96, 64)
        let clean = [UInt8](try Self.reference(canvas, RedactDefaults.quality))
        XCTAssertEqual(Array(clean.suffix(2)), [0xFF, 0xD9])
        let dirty = Data(clean.dropLast(2) + Self.secret + [0xFF, 0xD9])
        XCTAssertEqual(MetadataScrubJPEG.check(dirty), [], "the scrubber passes it (the card's evidence)")
        assertRefused(dirty, canvas: canvas, kind: "jpeg:scan:extraData", "secret before EOI")
    }

    /// 2. A raw encoder that appends to its own scan, before the scrubber sees it.
    func testRawEncoderThatAppendsToItsScanIsRefused() throws {
        let canvas = try Self.canvas(96, 64)
        let raw = [UInt8](try JPEGExit.encode(canvas, quality: RedactDefaults.quality))
        let leaky = Data(raw.dropLast(2) + Self.secret + [0xFF, 0xD9])
        let stripped = try MetadataScrubJPEG.strip(leaky)
        XCTAssertNotNil(stripped.range(of: Data(Self.secret)), "the scrubber keeps the appended bytes")
        assertRefused(leaky, canvas: canvas, kind: "jpeg:scan:extraData", "raw encoder appends to its scan")
    }

    /// 3. The clean file's headers, then only text as "scan data", then EOI.
    func testHeadersPlusTextAsScanIsRefused() throws {
        let canvas = try Self.canvas(96, 64)
        let clean = [UInt8](try Self.reference(canvas, RedactDefaults.quality))
        let sos = try XCTUnwrap(Self.segments(clean).first { $0.marker == 0xDA })
        let garbage = Data(Array(clean[0..<sos.end]) + Self.secret + [0xFF, 0xD9])
        XCTAssertEqual(MetadataScrubJPEG.check(garbage), [])
        assertRefused(garbage, canvas: canvas, "headers plus text as the scan")
    }

    /// A same-length tamper: every scan byte replaced by a payload of exactly the same length, so a
    /// check that compared lengths with a fresh encode would pass it. The exit never compares
    /// lengths; it refuses on bytes. (The DQT and coefficient-bit cases below are same-length too.)
    func testSameLengthScanPayloadIsRefused() throws {
        let canvas = try Self.canvas(96, 64, seed: 17)
        let clean = [UInt8](try Self.reference(canvas, RedactDefaults.quality))
        let sos = try XCTUnwrap(Self.segments(clean).first { $0.marker == 0xDA })
        let scanLength = clean.count - 2 - sos.end
        let payload = (0..<scanLength).map { Self.secret[$0 % Self.secret.count] }
        let tampered = Data(Array(clean[0..<sos.end]) + payload + [0xFF, 0xD9])
        XCTAssertEqual(tampered.count, clean.count, "same length as the honest file")
        XCTAssertEqual(try MetadataScrubJPEG.strip(tampered).count, try JPEGExit.sealed(Data(clean), canvas: canvas,
                                                                                         quality: RedactDefaults.quality).count,
                       "same length as the exit's own encode")
        XCTAssertEqual(MetadataScrubJPEG.check(tampered), [])
        assertRefused(tampered, canvas: canvas, "scan replaced by a same-length payload")
    }

    // MARK: - What the #76 walk cannot catch

    /// A valid encode of a different same-size canvas: the unpainted picture. Every old gate
    /// passes it; only the comparison with the approved canvas's own encode refuses it.
    func testValidEncodeOfADifferentCanvasIsRefused() throws {
        let secretRect = CGRect(x: 10, y: 20, width: 120, height: 16)
        let unpainted = try Self.canvas(200, 100, seed: 3)
        let painted = try Self.canvas(200, 100, seed: 3, paint: [secretRect])
        let q = RedactDefaults.quality
        let leak = try JPEGExit.encode(unpainted, quality: q)
        XCTAssertNotNil(Self.oldGates(leak), "strip, check and verify all pass a valid encode of the unpainted canvas")
        assertRefused(leak, canvas: painted, quality: q, kind: "jpeg:rebuild", "encode of the unpainted canvas")
        // The approved canvas at another quality: other DQT values, a valid file, still not ours.
        let otherQuality = try JPEGExit.encode(painted, quality: 0.5)
        XCTAssertNotNil(Self.oldGates(otherQuality))
        assertRefused(otherQuality, canvas: painted, quality: q, kind: "jpeg:rebuild", "the canvas at quality 0.5")
        // One pixel different.
        let onePixel = try Self.canvas(200, 100, seed: 3, paint: [secretRect, CGRect(x: 199, y: 99, width: 1, height: 1)])
        assertRefused(try JPEGExit.encode(onePixel, quality: q), canvas: painted, quality: q, kind: "jpeg:rebuild", "one pixel off")
    }

    /// One DQT value moved by one: the scrubber and the walk pass it (table contents are only
    /// bounded there); the exit refuses it.
    func testOneDQTEntryChangedIsRefused() throws {
        let canvas = try Self.canvas(96, 64, seed: 11)
        var b = [UInt8](try Self.reference(canvas, RedactDefaults.quality))
        let dqt = try XCTUnwrap(Self.segments(b).first { $0.marker == 0xDB })
        let k = dqt.at + 5 + 10                // tenth value of the first table (after FF DB, length, Pq/Tq)
        b[k] = b[k] == 255 ? 254 : b[k] + 1
        XCTAssertNotNil(Self.oldGates(Data(b)), "the old gates pass a changed DQT value")
        assertRefused(Data(b), canvas: canvas, kind: "jpeg:rebuild", "one DQT value +1")
    }

    /// One bit flipped inside the scan that still decodes as a legal scan (a coefficient value
    /// change): the walk passes it by design; the exit refuses it.
    func testOneCoefficientBitChangedIsRefused() throws {
        let canvas = try Self.canvas(96, 64, seed: 13)
        let clean = [UInt8](try Self.reference(canvas, RedactDefaults.quality))
        let sos = try XCTUnwrap(Self.segments(clean).first { $0.marker == 0xDA })
        var rng = SplitMix64(seed: 0xC4E145)
        var found: [UInt8]?
        for _ in 0..<5_000 {
            var b = clean
            let k = sos.end + Int(rng.next() % UInt64(clean.count - 2 - sos.end))
            b[k] ^= UInt8(1) << UInt8(rng.next() % 8)
            if b[k] == 0xFF || (k > 0 && b[k - 1] == 0xFF) { continue }   // keep clear of marker bytes
            if Self.oldGates(Data(b)) != nil { found = b; break }
        }
        let flipped = try XCTUnwrap(found, "no scan bit flip passed the walk in 5,000 tries")
        assertRefused(Data(flipped), canvas: canvas, kind: "jpeg:rebuild", "one coefficient bit")
    }

    // MARK: - The canvas and the quality

    /// CHE-187: a gray canvas is refused by name, as is any canvas that is not 8-bit, 4-channel
    /// sRGB with premultiplied or no alpha (the engine's canvas is sRGB; CHE-183 drops ICC, so the
    /// refusal is about the canvas, not the gray encode's profile).
    func testCanvasThatIsNotEightBitSRGBIsRefused() throws {
        let gray = try Self.otherCanvas(64, 48, space: CGColorSpace.genericGrayGamma2_2, components: 1, bits: 8,
                                        info: CGImageAlphaInfo.none.rawValue)
        let grayEncode = try JPEGExit.encode(gray, quality: RedactDefaults.quality)
        assertRefused(grayEncode, canvas: gray, kind: "jpeg:canvas", "gray canvas")
        let p3 = try Self.otherCanvas(64, 48, space: CGColorSpace.displayP3, components: 4, bits: 8,
                                      info: CGImageAlphaInfo.premultipliedLast.rawValue)
        assertRefused(try JPEGExit.encode(p3, quality: RedactDefaults.quality), canvas: p3, kind: "jpeg:canvas", "Display P3 canvas")
        let deep = try Self.otherCanvas(64, 48, space: CGColorSpace.sRGB, components: 4, bits: 16,
                                        info: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        assertRefused(try JPEGExit.encode(deep, quality: RedactDefaults.quality), canvas: deep, kind: "jpeg:canvas", "16-bit sRGB canvas")
        // RGB model, 8-bit, 32-bpp, but the device space carries no sRGB name.
        let device = try Self.deviceRGBCanvas(64, 48)
        XCTAssertNotEqual(device.colorSpace?.name, CGColorSpace.sRGB)
        assertRefused(try JPEGExit.encode(device, quality: RedactDefaults.quality), canvas: device, kind: "jpeg:canvas", "unnamed DeviceRGB canvas")
        // Named sRGB, 8 bits per component, but packed 24 bits per pixel.
        let packed = try Self.packedRGBCanvas(64, 48)
        XCTAssertEqual(packed.bitsPerPixel, 24)
        assertRefused(try JPEGExit.encode(packed, quality: RedactDefaults.quality), canvas: packed, kind: "jpeg:canvas", "24-bpp sRGB canvas")
        // Named sRGB, 8-bit, 32-bpp, but straight alpha: JPEG drops alpha, so the colour under a
        // transparent pixel would be encoded as it is. Each pixel here is fully transparent.
        for (name, info) in [("straight alpha last", CGImageAlphaInfo.last), ("straight alpha first", .first)] {
            let straight = try Self.straightAlphaCanvas(64, 48, info: info)
            XCTAssertEqual(straight.alphaInfo, info)
            assertRefused(try JPEGExit.encode(straight, quality: RedactDefaults.quality), canvas: straight, kind: "jpeg:canvas", name)
        }
    }

    /// Named sRGB, 8-bit, 32-bpp with straight (not premultiplied) alpha 0 over mid-gray colour.
    /// CGContext cannot draw this layout, so the image is built straight from a data provider.
    static func straightAlphaCanvas(_ w: Int, _ h: Int, info: CGImageAlphaInfo) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let alphaAt = info == .first ? 0 : 3
        let bytes = (0..<(w * h * 4)).map { $0 % 4 == alphaAt ? UInt8(0) : UInt8(0x80) }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                     bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: provider,
                                     decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// 8-bit, 32-bpp RGBA in `CGColorSpaceCreateDeviceRGB()`.
    static func deviceRGBCanvas(_ w: Int, _ h: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 0x80, count: w * h * 4)
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        return try XCTUnwrap(image)
    }

    /// Named sRGB, 8 bits per component, 24 bits per pixel, no alpha (CGContext cannot draw this,
    /// so the image is built straight from a data provider).
    static func packedRGBCanvas(_ w: Int, _ h: Int) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: 0x80, count: w * h * 3) as CFData))
        return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3, space: space,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                                     decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// A candidate the strip cannot parse: empty, a lone SOI, the honest file cut at several
    /// points, and the honest file with its SOI removed. Each is `jpeg:unparsable`.
    func testEmptyOrTruncatedCandidateIsUnparsable() throws {
        let canvas = try Self.canvas(96, 64, seed: 19)
        let honest = [UInt8](try JPEGExit.encode(canvas, quality: RedactDefaults.quality))
        assertRefused(Data(), canvas: canvas, kind: "jpeg:unparsable", "empty candidate")
        assertRefused(Data([0xFF, 0xD8]), canvas: canvas, kind: "jpeg:unparsable", "SOI only")
        for cut in [1, 3, 20, honest.count / 2, honest.count - 2, honest.count - 1] {
            assertRefused(Data(honest.prefix(cut)), canvas: canvas, kind: "jpeg:unparsable", "first \(cut) of \(honest.count) bytes")
        }
        assertRefused(Data(honest.dropFirst(2)), canvas: canvas, kind: "jpeg:unparsable", "no SOI")
    }

    func testQualityOutsideTheRangeIsRefused() throws {
        let canvas = try Self.canvas(32, 32, seed: 5)
        let honest = try JPEGExit.encode(canvas, quality: RedactDefaults.quality)
        for q in [Double.nan, .infinity, 0.0, 0.49, 1.01] {
            assertRefused(honest, canvas: canvas, quality: q, kind: "jpeg:quality", "quality \(q)")
        }
    }

    // MARK: - Differential and mutation fuzz

    /// Seeded corpus of real encodes (raw and stripped), then mutations over APPn, DQT, DHT, SOF,
    /// the SOS header, the scan and the tail. For every candidate:
    /// (a) sealed accepts only what the old gates (strip, check, verify) all accept;
    /// (b) a candidate whose stripped bytes differ from the reference is refused;
    /// (c) what sealed returns is the reference.
    /// 20,000 mutations by default; 200,000 with CHEAPSHOT_LARGE_FUZZ=1.
    func testMutationFuzzIsNeverLooserThanTheOldGates() throws {
        let large = ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1"
        let total = large ? 200_000 : 20_000
        struct Entry { let label: String; let canvas: CGImage; let q: Double; let raw: [UInt8]; let reference: [UInt8] }
        var corpus: [Entry] = []
        for (w, h, seed) in [(16, 16, UInt32?.some(1)), (37, 23, 145), (64, 48, 2), (96, 64, nil)] {
            let canvas = try Self.canvas(w, h, seed: seed, paint: [CGRect(x: 2, y: 2, width: 8, height: 4)])
            for q in [0.5, RedactDefaults.quality, 1.0] {
                corpus.append(Entry(label: "\(w)x\(h) q\(q)", canvas: canvas, q: q, raw: [UInt8](try JPEGExit.encode(canvas, quality: q)),
                                    reference: [UInt8](try Self.reference(canvas, q))))
            }
        }
        // Unmutated: every raw and stripped encode is accepted, and returns its reference.
        var unmutatedAccepted = 0
        for e in corpus {
            for candidate in [e.raw, e.reference] where (try? JPEGExit.sealed(Data(candidate), canvas: e.canvas, quality: e.q)) == Data(e.reference) {
                unmutatedAccepted += 1
            }
        }
        XCTAssertEqual(unmutatedAccepted, corpus.count * 2)
        XCTAssertGreaterThan(unmutatedAccepted, 0)

        enum Region: String, CaseIterable { case appn = "APPn", dqt = "DQT", dht = "DHT", sof = "SOF", sosHeader = "SOS header", scan, tail }
        struct Tally {
            var tried = 0, sealedAccepted = 0, oldAccepted = 0, closed = 0, strippedAway = 0, noOp = 0
            var perRegion: [String: (tried: Int, oldAccepted: Int, sealedAccepted: Int)] = [:]
            var violations: [String] = []
        }
        let chunks = 64
        var tallies = [Tally](repeating: Tally(), count: chunks)
        tallies.withUnsafeMutableBufferPointer { out in
            DispatchQueue.concurrentPerform(iterations: chunks) { job in
                var rng = SplitMix64(seed: 0x145_C0DE &+ UInt64(job))
                var t = Tally()
                for n in (job * total / chunks)..<((job + 1) * total / chunks) {
                    let e = corpus[Int(rng.next() % UInt64(corpus.count))]
                    // Mostly the stripped bytes; a quarter of the time the raw encode (its APP1 and
                    // the like are dropped by the strip, so a mutation there can be stripped away).
                    let base = rng.next() % 4 == 0 ? e.raw : e.reference
                    let segs = Self.segments(base)
                    let sos = segs.first { $0.marker == 0xDA }!
                    let region = Region.allCases[Int(rng.next() % UInt64(Region.allCases.count))]
                    let span: Range<Int>
                    switch region {
                    case .appn:
                        let apps = segs.filter { (0xE0...0xEF).contains($0.marker) }
                        let s = apps.isEmpty ? segs[0] : apps[Int(rng.next() % UInt64(apps.count))]
                        span = s.at..<s.end
                    case .dqt, .dht, .sof:
                        let marker: UInt8 = region == .dqt ? 0xDB : region == .dht ? 0xC4 : 0xC0
                        let matching = segs.filter { $0.marker == marker }
                        let s = matching[Int(rng.next() % UInt64(matching.count))]
                        span = s.at..<s.end
                    case .sosHeader: span = sos.at..<sos.end
                    case .scan: span = sos.end..<(base.count - 2)
                    case .tail: span = max(sos.end, base.count - 6)..<base.count
                    }
                    var b = base
                    let k = span.lowerBound + Int(rng.next() % UInt64(max(1, span.count)))
                    switch rng.next() % 5 {
                    case 0: b[k] = UInt8(truncatingIfNeeded: rng.next())                  // set a byte
                    case 1: b[k] ^= UInt8(1) << UInt8(rng.next() % 8)                   // flip a bit
                    case 2: b[k] = b[k] &+ (rng.next() % 2 == 0 ? 1 : 255)              // +-1
                    case 3:                                                             // insert 1 to 8 bytes
                        let count = Int(rng.next() % 8) + 1
                        b.insert(contentsOf: (0..<count).map { _ in UInt8(truncatingIfNeeded: rng.next()) }, at: min(k + 1, b.count))
                    default:                                                            // delete 1 to 8 bytes
                        b.removeSubrange(k..<min(b.count, k + Int(rng.next() % 8) + 1))
                    }
                    let candidate = Data(b)
                    let sealed = try? JPEGExit.sealed(candidate, canvas: e.canvas, quality: e.q)
                    let old = Self.oldGates(candidate)
                    let strippedIsReference = (try? MetadataScrubJPEG.strip(candidate)) == Data(e.reference)
                    t.tried += 1
                    var r = t.perRegion[region.rawValue] ?? (0, 0, 0)
                    r.tried += 1
                    if old != nil { t.oldAccepted += 1; r.oldAccepted += 1 }
                    if sealed != nil { t.sealedAccepted += 1; r.sealedAccepted += 1 }
                    if old != nil && sealed == nil { t.closed += 1 }
                    if b == base { t.noOp += 1 } else if sealed != nil { t.strippedAway += 1 }
                    t.perRegion[region.rawValue] = r
                    let what = "#\(n) \(e.label) \(region.rawValue)"
                    if sealed != nil && old == nil { t.violations.append("(a) \(what): sealed accepted what the old gates refuse") }
                    if !strippedIsReference && sealed != nil { t.violations.append("(b) \(what): stripped bytes differ, sealed accepted") }
                    if let sealed, sealed != Data(e.reference) { t.violations.append("(c) \(what): sealed returned other bytes") }
                }
                out[job] = t
            }
        }
        let sum = tallies.reduce(into: Tally()) { s, t in
            s.tried += t.tried; s.sealedAccepted += t.sealedAccepted; s.oldAccepted += t.oldAccepted
            s.closed += t.closed; s.strippedAway += t.strippedAway; s.noOp += t.noOp; s.violations += t.violations
            for (k, v) in t.perRegion {
                let o = s.perRegion[k] ?? (0, 0, 0)
                s.perRegion[k] = (o.tried + v.tried, o.oldAccepted + v.oldAccepted, o.sealedAccepted + v.sealedAccepted)
            }
        }
        XCTAssertEqual(sum.tried, total)
        XCTAssertEqual(Array(sum.violations.prefix(20)), [], "\(sum.violations.count) violations")
        let regions = Region.allCases.map { r -> String in
            let v = sum.perRegion[r.rawValue] ?? (0, 0, 0)
            return "\(r.rawValue) \(v.tried) tried / old \(v.oldAccepted) / sealed \(v.sealedAccepted)"
        }.joined(separator: "; ")
        print("JPEGExit fuzz (\(large ? "large" : "default"), \(corpus.count) encodes): unmutated accepted \(unmutatedAccepted)/\(corpus.count * 2); "
              + "\(sum.tried) mutations: old gates accepted \(sum.oldAccepted), sealed accepted \(sum.sealedAccepted) "
              + "(all with stripped bytes equal to the reference: \(sum.strippedAway) changed only bytes the strip drops, the rest left the bytes as they were; \(sum.noOp) mutations in all were no-ops), "
              + "accepted by the old gates and refused by sealed \(sum.closed), violations \(sum.violations.count)\n  per region: \(regions)")
    }

    // MARK: - Cost

    /// The exit encodes twice (the encoder, then the exit's own encode), so memory and time roughly
    /// double on a large canvas. Printed, not asserted (as ProbeTests.testPERF_whereTheExitMemoryGoes).
    func testPERF_exitCostOnALargeCanvas() throws {
        let canvas = try Self.canvas(4096, 4096, seed: 21)
        let q = RedactDefaults.quality
        var raw = Data()
        let (tRaw, mRaw) = try Self.measure { raw = try JPEGExit.encode(canvas, quality: q) }
        var out = Data()
        let (tSealed, mSealed) = try Self.measure { out = try JPEGExit.sealed(raw, canvas: canvas, quality: q) }
        XCTAssertEqual(out, try Self.reference(canvas, q))
        let (tVerify, _) = try Self.measure { _ = try JPEGScanVerifier.verify(out) }
        print(String(format: "JPEGExit cost, noise 4096x4096 q%.2f: canvas %.0f MB, file %.1f MB; raw encode %.2f s +%.0f MB peak; sealed (strip, check, verify, encode, compare) %.2f s +%.0f MB peak, of which verify alone %.2f s",
                     q, Double(4096 * 4096 * 4) / 1e6, Double(raw.count) / 1e6, tRaw, mRaw, tSealed, mSealed, tVerify))
    }

    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// Seconds, and peak footprint growth in MB sampled every millisecond, while `body` runs.
    static func measure(_ body: () throws -> Void) throws -> (Double, Double) {
        final class Box: @unchecked Sendable { let lock = NSLock(); var peak = 0; var done = false }
        let box = Box()
        let before = footprint()
        box.peak = before
        let sampler = Thread {
            while true {
                box.lock.lock(); let done = box.done; box.peak = max(box.peak, footprint()); box.lock.unlock()
                if done { break }
                usleep(1000)
            }
        }
        sampler.start()
        let start = Date()
        defer { box.lock.lock(); box.done = true; box.lock.unlock(); usleep(5000) }
        try body()
        let seconds = Date().timeIntervalSince(start)
        box.lock.lock(); let peak = max(box.peak, footprint()); box.lock.unlock()
        return (seconds, Double(peak - before) / 1e6)
    }
}

/// A small seeded generator, so every run tries the same mutations.
private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
