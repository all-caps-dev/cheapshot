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
        try MetadataScrubJPEG.strip(try JPEGExit.encode(canvas, quality: quality))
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

    /// The old gates, the most the engine's exit checks today plus the #76 walk: strip, then
    /// `MetadataScrubJPEG.check`, then `JPEGScanVerifier.verify`. Returns the stripped bytes when
    /// all three pass, else nil.
    static func oldGates(_ candidate: Data) -> Data? {
        guard let s = try? MetadataScrubJPEG.strip(candidate), MetadataScrubJPEG.check(s).isEmpty,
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

    /// CHE-183 / CHE-200 (PR #148 review): the exit keeps plain strip, so a candidate carrying a
    /// whole ICC profile (ImageIO's own gray profile, spliced in after JFIF) is refused at the scan
    /// walk, not accepted with the profile dropped. Plain `check` accepts the splice, so the
    /// refusal is the verifier's. The sRGB reference itself carries no profile.
    func testCandidateWithICCProfileIsRefused() throws {
        let gray = try Self.otherCanvas(64, 48, space: CGColorSpace.genericGrayGamma2_2, components: 1, bits: 8,
                                        info: CGImageAlphaInfo.none.rawValue)
        let grayStripped = [UInt8](try MetadataScrubJPEG.strip(try JPEGExit.encode(gray, quality: RedactDefaults.quality)))
        let app2 = try XCTUnwrap(Self.segments(grayStripped).first { $0.marker == 0xE2 }, "ImageIO wrote no gray profile")
        let profile = Array(grayStripped[app2.at..<app2.end])
        for (w, h, seed) in [(1, 1, UInt32?.none), (37, 23, 145), (300, 200, 7)] {
            let canvas = try Self.canvas(w, h, seed: seed, paint: [CGRect(x: 0, y: 0, width: w / 2, height: h / 2)])
            let q = RedactDefaults.quality
            let reference = try Self.reference(canvas, q)
            XCTAssertNil(reference.range(of: Data("ICC_PROFILE".utf8)), "\(w)x\(h): reference carries ICC")
            var withICC = [UInt8](reference)
            let jfif = try XCTUnwrap(Self.segments(withICC).first { $0.marker == 0xE0 })
            withICC.insert(contentsOf: profile, at: jfif.end)
            XCTAssertEqual(MetadataScrubJPEG.check(Data(withICC)), [], "\(w)x\(h): plain check should accept the spliced profile")
            XCTAssertThrowsError(try JPEGExit.sealed(Data(withICC), canvas: canvas, quality: q), "\(w)x\(h)") {
                XCTAssertEqual(($0 as? JPEGExit.Refusal)?.kind, "jpeg:scan:icc", "\(w)x\(h)")
            }
        }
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
    /// lengths; it refuses on bytes. The scan walk (`JPEGScanVerifier`) stops this ASCII payload
    /// first, with `jpeg:scan:runPastBlock`; the DQT and coefficient-bit cases below are the
    /// same-length tampers that reach the byte comparison and prove it (`jpeg:rebuild`).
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
        assertRefused(tampered, canvas: canvas, kind: "jpeg:scan:runPastBlock", "scan replaced by a same-length payload")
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
        let k = dqt.at + 5 + 10                // eleventh value of the first table (after FF DB, length, Pq/Tq)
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

    /// CHE-187: a gray canvas never reaches the APP2-refusing walk; it is refused first. So is
    /// any canvas that is not 8-bit, 4-channel sRGB with premultiplied or no alpha.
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

    // MARK: - CHE-362: premultiplied colour above alpha

    /// One 32-bpp premultiplied sRGB layout, with where alpha sits in each pixel's 4 bytes.
    static let premultipliedLayouts: [(name: String, info: UInt32, alphaAt: Int)] = [
        ("RGBA premultipliedLast", CGImageAlphaInfo.premultipliedLast.rawValue, 3),
        ("ARGB premultipliedFirst", CGImageAlphaInfo.premultipliedFirst.rawValue, 0),
        ("BGRA premultipliedFirst|byteOrder32Little",
         CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, 3),
        ("ABGR premultipliedLast|byteOrder32Little",
         CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, 0),
        ("RGBA premultipliedLast|byteOrder32Big",
         CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue, 3),
    ]

    /// A premultiplied sRGB canvas built straight from bytes (a data provider, no drawing), so it
    /// can hold what CGContext drawing would not write. Every pixel is opaque mid-gray except the
    /// ones in `odd`, which get (`colour` in one colour byte, `alpha`). Rows carry 8 bytes of
    /// padding set to 0xEE, which the pixel check must skip (0xEE above a padding "alpha" would
    /// otherwise look like bad colour).
    static func rawPremultipliedCanvas(_ w: Int, _ h: Int, info: UInt32, alphaAt: Int,
                                       odd: [(x: Int, y: Int)] = [], colour: UInt8 = 0x80, alpha: UInt8 = 0) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bytesPerRow = w * 4 + 8
        var bytes = [UInt8](repeating: 0xEE, count: h * bytesPerRow)
        for y in 0..<h {
            for x in 0..<w {
                let p = y * bytesPerRow + x * 4
                for c in 0..<4 { bytes[p + c] = c == alphaAt ? 255 : 0x80 }
            }
        }
        for (x, y) in odd {
            let p = y * bytesPerRow + x * 4
            for c in 0..<4 { bytes[p + c] = c == alphaAt ? alpha : 0 }
            bytes[p + (alphaAt == 0 ? 2 : 1)] = colour
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                                     space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                                     decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// True when some pixel of a premultipliedLast RGBA canvas (default byte order) has a colour
    /// byte above its alpha byte. Used to show the crafted-source draw really carried bad colour.
    static func holdsColourAboveAlpha(_ canvas: CGImage) throws -> Bool {
        let data = try XCTUnwrap(canvas.dataProvider?.data) as Data
        for y in 0..<canvas.height {
            for x in 0..<canvas.width {
                let p = y * canvas.bytesPerRow + x * 4
                if max(data[p], data[p + 1], data[p + 2]) > data[p + 3] { return true }
            }
        }
        return false
    }

    /// CHE-362 (Neon N1-1 on #166): a premultiplied canvas holding a colour byte above its alpha
    /// byte un-premultiplies at encode into colour that the alpha said was not there, and byte
    /// equality cannot see it (both encodes come from that canvas). The exit scans for it and
    /// refuses, in every premultiplied layout, for alpha 0 and for colour one above a mid alpha,
    /// at a corner pixel and an inner one. The honest-looking encode of that canvas is the
    /// candidate, so only the pixel check stands between it and the file.
    func testPremultipliedColourAboveAlphaIsRefused() throws {
        var refused = 0
        for layout in Self.premultipliedLayouts {
            for (colour, alpha) in [(UInt8(0x80), UInt8(0)), (UInt8(0x41), UInt8(0x40)), (UInt8(1), UInt8(0))] {
                for spot in [(x: 0, y: 0), (x: 5, y: 3), (x: 7, y: 5)] {
                    let canvas = try Self.rawPremultipliedCanvas(8, 6, info: layout.info, alphaAt: layout.alphaAt,
                                                                 odd: [spot], colour: colour, alpha: alpha)
                    XCTAssertTrue(JPEGExit.isApprovedCanvas(canvas), "\(layout.name): passes the layout allowlist")
                    let label = "\(layout.name) colour \(colour) alpha \(alpha) at \(spot)"
                    assertRefused(try JPEGExit.encode(canvas, quality: RedactDefaults.quality), canvas: canvas,
                                  kind: "jpeg:premultiplied", label)
                    refused += 1
                }
            }
        }
        print("JPEGExit premultiplied colour above alpha refused: \(refused)")
    }

    /// The card's case: a crafted source `CGImage` (premultiplied, colour above alpha) drawn onto a
    /// `CGContext(data: nil, ...)` canvas, under `.copy` and under `.normal` onto a cleared canvas,
    /// the way `Masker.paint` draws. Two sources: alpha 0 under colour 0x80, and alpha 1 under
    /// colour 0xFF. Measured on macOS: `.copy` carries both, `.normal` skips alpha-0 pixels but
    /// carries alpha 1. Each mode must carry bad colour through at least once (asserted, so a
    /// CoreGraphics change fails here instead of passing quietly), and every canvas that carried
    /// it is refused; a canvas that did not is accepted.
    func testCraftedSourceDrawnOntoACanvasIsRefused() throws {
        let w = 16, h = 12
        let all = (0..<h).flatMap { y in (0..<w).map { (x: $0, y: y) } }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var carried: Set<String> = []
        for (colour, alpha) in [(UInt8(0x80), UInt8(0)), (UInt8(0xFF), UInt8(1))] {
            let source = try Self.rawPremultipliedCanvas(w, h, info: CGImageAlphaInfo.premultipliedLast.rawValue, alphaAt: 3,
                                                         odd: all, colour: colour, alpha: alpha)
            // The crafted source itself, handed straight to the exit, is always refused.
            assertRefused(try JPEGExit.encode(source, quality: RedactDefaults.quality), canvas: source,
                          kind: "jpeg:premultiplied", "crafted source alpha \(alpha) as the canvas")
            for (name, mode) in [("copy", CGBlendMode.copy), ("normal onto cleared", .normal)] {
                let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.interpolationQuality = .none
                ctx.setBlendMode(mode)
                ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
                let canvas = try XCTUnwrap(ctx.makeImage())
                let label = "crafted source alpha \(alpha) drawn under \(name)"
                XCTAssertTrue(JPEGExit.isApprovedCanvas(canvas), "\(label): passes the layout allowlist")
                if try Self.holdsColourAboveAlpha(canvas) {
                    carried.insert(name)
                    assertRefused(try JPEGExit.encode(canvas, quality: RedactDefaults.quality), canvas: canvas,
                                  kind: "jpeg:premultiplied", label)
                } else {
                    let raw = try JPEGExit.encode(canvas, quality: RedactDefaults.quality)
                    XCTAssertNoThrow(try JPEGExit.sealed(raw, canvas: canvas, quality: RedactDefaults.quality), label)
                }
            }
        }
        XCTAssertEqual(carried, ["copy", "normal onto cleared"], "each draw mode must carry the crafted colour at least once")
    }

    /// Honest wide-gamut input must not trip the pixel check (Claude review on #183): a Display P3
    /// PNG of saturated primaries and secondaries at every alpha 0 to 255, built from straight and
    /// from premultiplied pixels (PNG stores straight alpha, so both most likely decode alike),
    /// decoded by ImageIO and drawn into an sRGB premultiplied canvas on both routes: straight
    /// through `Masker.paint`, the route a translucent macOS window capture takes, and through
    /// `ImageLoader.upright` (orientation 6, a rotated capture or photo) first, which does the
    /// colour match itself (second review on #183). Colour matching out-of-gamut translucent pixels
    /// must keep colour at or below alpha, so the exit accepts.
    func testWideGamutTranslucentSourceIsAccepted() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let colours: [(Double, Double, Double)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0), (0, 1, 1), (1, 0, 1)]
        let w = 256, h = colours.count
        var checked = 0
        for info in [CGImageAlphaInfo.premultipliedLast, .last] {
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            for (y, c) in colours.enumerated() {
                for a in 0..<w {
                    let p = (y * w + a) * 4, scale = info == .premultipliedLast ? Double(a) / 255 : 1
                    bytes[p] = UInt8((c.0 * scale * 255).rounded())
                    bytes[p + 1] = UInt8((c.1 * scale * 255).rounded())
                    bytes[p + 2] = UInt8((c.2 * scale * 255).rounded())
                    bytes[p + 3] = UInt8(a)
                }
            }
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            let source = try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                               space: p3, bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: provider,
                                               decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            // Round trip through a PNG so the decode carries the P3 profile, as a capture file would.
            let png = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, source, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            let decoded = try XCTUnwrap(CGImageSourceCreateWithData(png, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertEqual(decoded.colorSpace?.name, CGColorSpace.displayP3, "the PNG keeps its P3 profile")
            let rotated = try XCTUnwrap(ImageLoader.upright(decoded, orientation: 6))
            for (route, image) in [("Masker.paint", decoded), ("ImageLoader.upright then Masker.paint", rotated)] {
                let label = "P3 \(info == .last ? "straight" : "premultiplied") through \(route)"
                let canvas = try Masker.paint(image, boxes: [])
                XCTAssertTrue(JPEGExit.holdsLegalPremultipliedColour(canvas), label)
                let q = RedactDefaults.quality
                XCTAssertEqual(try JPEGExit.sealed(try JPEGExit.encode(canvas, quality: q), canvas: canvas, quality: q),
                               try Self.reference(canvas, q), label)
                checked += 1
            }
        }
        print("JPEGExit wide-gamut translucent sources accepted: \(checked)")
    }

    /// The pixel check must not refuse legal premultiplied colour: colour equal to alpha at every
    /// alpha (0 to 255), alpha-0 black, translucent fills drawn by CoreGraphics on a cleared
    /// canvas, and row padding full of 0xEE. Each honest encode is accepted and returns the reference.
    func testLegalPremultipliedColourIsAccepted() throws {
        var checked = 0
        for layout in Self.premultipliedLayouts {
            // 16x16 = 256 pixels, alpha 0...255, every colour byte equal to its alpha.
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let bytesPerRow = 16 * 4 + 8
            var bytes = [UInt8](repeating: 0xEE, count: 16 * bytesPerRow)
            for i in 0..<256 {
                let p = (i / 16) * bytesPerRow + (i % 16) * 4
                for c in 0..<4 { bytes[p + c] = UInt8(i) }
            }
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            let ramp = try XCTUnwrap(CGImage(width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                                             space: space, bitmapInfo: CGBitmapInfo(rawValue: layout.info), provider: provider,
                                             decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let clear = try Self.rawPremultipliedCanvas(8, 6, info: layout.info, alphaAt: layout.alphaAt,
                                                        odd: [(x: 2, y: 2)], colour: 0, alpha: 0)
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                              bitmapInfo: layout.info))
            ctx.clear(CGRect(x: 0, y: 0, width: 40, height: 30))
            ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0.2, blue: 0.6, alpha: 0.37))
            ctx.fill(CGRect(x: 3, y: 3, width: 20, height: 20))
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 1, blue: 0.3, alpha: 0.8))
            ctx.fill(CGRect(x: 15, y: 10, width: 20, height: 15))
            let drawn = try XCTUnwrap(ctx.makeImage())
            for (name, canvas) in [("ramp", ramp), ("alpha-0 black", clear), ("translucent fills", drawn)] {
                let q = RedactDefaults.quality
                XCTAssertEqual(try JPEGExit.sealed(try JPEGExit.encode(canvas, quality: q), canvas: canvas, quality: q),
                               try Self.reference(canvas, q), "\(layout.name) \(name)")
                checked += 1
            }
        }
        print("JPEGExit legal premultiplied canvases accepted: \(checked)")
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
