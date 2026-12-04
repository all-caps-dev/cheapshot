// Swift. CHE-66 review fixes for the PNG pixel stream check (ImageMetadata.rebuildPNG).
// Two findings on 7790cc1, each reproduced here with a fixture built from the encoder's own output:
//   1. Deflate blocks that inflate to nothing (an empty non-final stored block) and the padding
//      bits after the last block carry bits every decoder skips. The single exit must not return
//      them: it inflates and re-deflates the pixel rows, so a stuffed file comes out byte for byte
//      the same as the clean one.
//   2. Apple's Compression framework does not check a stored block's NLEN; zlib does. A stream
//      zlib refuses is refused.
// Fixtures use real zlib (the `zlib` module) so flush points and block types can be chosen.
import XCTest
import ImageIO
import CoreGraphics
import zlib
@testable import CheapshotCore

final class PNGStreamTests: XCTestCase {
    typealias T = ImageEncoderTests

    // MARK: - Helpers

    /// Raw deflate (no zlib header, no Adler-32) with real zlib at level 6. `syncFlush` ends the
    /// input with a sync flush: byte aligned, not final. `finish` false leaves the stream without
    /// a final block. With both, the stream ends in the empty final fixed block 03 00.
    static func rawDeflate(_ input: [UInt8], syncFlush: Bool = false, finish: Bool = true) -> [UInt8] {
        var s = z_stream()
        precondition(deflateInit2_(&s, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                                   Int32(MemoryLayout<z_stream>.size)) == Z_OK)
        defer { deflateEnd(&s) }
        var out = [UInt8](repeating: 0, count: input.count + input.count / 2 + 4096)
        var inp = input
        var total = 0
        inp.withUnsafeMutableBufferPointer { ip in
            out.withUnsafeMutableBufferPointer { op in
                s.next_in = ip.baseAddress; s.avail_in = UInt32(ip.count)
                s.next_out = op.baseAddress; s.avail_out = UInt32(op.count)
                if syncFlush { precondition(deflate(&s, Z_SYNC_FLUSH) == Z_OK) }
                if finish { precondition(deflate(&s, Z_FINISH) == Z_STREAM_END) }
                else if !syncFlush { precondition(deflate(&s, Z_NO_FLUSH) == Z_OK) }
                total = op.count - Int(s.avail_out)
            }
        }
        return Array(out[0..<total])
    }

    /// Raw inflate with real zlib: the output when the stream ends cleanly, else nil.
    static func rawInflate(_ input: [UInt8], capacity: Int) -> [UInt8]? {
        var s = z_stream()
        precondition(inflateInit2_(&s, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK)
        defer { inflateEnd(&s) }
        var out = [UInt8](repeating: 0, count: capacity + 1)
        var inp = input
        var result: [UInt8]?
        inp.withUnsafeMutableBufferPointer { ip in
            out.withUnsafeMutableBufferPointer { op in
                s.next_in = ip.baseAddress; s.avail_in = UInt32(ip.count)
                s.next_out = op.baseAddress; s.avail_out = UInt32(op.count)
                if inflate(&s, Z_FINISH) == Z_STREAM_END { result = Array(op[0..<(op.count - Int(s.avail_out))]) }
            }
        }
        return result
    }

    /// A PNG split into: the chunks before the first IDAT (signature included), the IDAT payloads
    /// joined, and the chunks after the IDAT run.
    static func splitPNG(_ png: Data) -> (head: [UInt8], idat: [UInt8], tail: [UInt8]) {
        let b = [UInt8](png)
        var i = 8, head = Array(b[0..<8]), idat: [UInt8] = [], tail: [UInt8] = [], seen = false
        while i + 12 <= b.count {
            let n = b[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) }
            let type = String(decoding: b[(i + 4)..<(i + 8)], as: UTF8.self)
            if type == "IDAT" { idat += b[(i + 8)..<(i + 8 + n)]; seen = true }
            else if seen { tail += b[i..<(i + 12 + n)] } else { head += b[i..<(i + 12 + n)] }
            i += 12 + n
        }
        return (head, idat, tail)
    }

    /// The clean encoder output for the standard canvas, its parts, and its inflated pixel rows.
    struct Fixture {
        let image: CGImage
        let clean: Data
        let head: [UInt8], idat: [UInt8], tail: [UInt8]
        let rows: [UInt8]
        /// The same file with `body` as its raw deflate stream: the clean zlib header, `body`, and
        /// the Adler-32 of the clean rows (empty blocks and padding add no output, so it stays valid).
        func png(body: [UInt8]) -> Data {
            Data(head + T.chunk("IDAT", Array(idat[0..<2]) + body + Array(idat.suffix(4))) + tail)
        }
        func scrub(_ png: Data) throws -> Data {
            try ImageEncoder.scrubAndCheck(png, as: .png, width: image.width, height: image.height)
        }
    }

    static func fixture() throws -> Fixture {
        let image = try T.canvas()
        let clean = try ImageEncoder.encode(image, as: .png)
        let (head, idat, tail) = splitPNG(clean)
        let expected = image.height * (1 + image.width * 4)
        let rows = try XCTUnwrap(rawInflate(Array(idat[2..<(idat.count - 4)]), capacity: expected))
        XCTAssertEqual(rows.count, expected)
        return Fixture(image: image, clean: clean, head: head, idat: idat, tail: tail, rows: rows)
    }

    /// Empty non-final stored blocks (BFINAL 0, BTYPE 00, LEN 0, NLEN FFFF) that carry `secret` in
    /// their 5 padding bits, 5 bits per block. Every decoder skips those bits.
    static func emptyStoredBlockCarrier(_ secret: [UInt8]) -> [UInt8] {
        var bits: [UInt8] = []
        for byte in secret { for k in 0..<8 { bits.append(byte >> UInt8(k) & 1) } }
        while bits.count % 5 != 0 { bits.append(0) }
        var carrier: [UInt8] = []
        for g in stride(from: 0, to: bits.count, by: 5) {
            var v: UInt8 = 0
            for k in 0..<5 { v |= bits[g + k] << UInt8(k) }
            carrier += [v << 3, 0x00, 0x00, 0xFF, 0xFF]
        }
        return carrier
    }

    static let secret = Array("GPS 40.7128,-74.0060 / token sk-live-THIS-SHOULD-NOT-SURVIVE / 0123456789".utf8)

    // MARK: - Finding 1: bits that inflate to nothing

    func testEmptyStoredBlocksAfterTheZlibHeaderCannotCarryBytesOut() throws {
        let f = try Self.fixture()
        let body = Array(f.idat[2..<(f.idat.count - 4)])
        let stuffed = f.png(body: Self.emptyStoredBlockCarrier(Self.secret) + body)
        // Every layer before the stream check accepts it, and zlib inflates it to the clean rows.
        XCTAssertEqual(MetadataScrubPNG.check(stuffed), [])
        XCTAssertEqual(Self.rawInflate(Self.emptyStoredBlockCarrier(Self.secret) + body, capacity: f.rows.count), f.rows)
        // The single exit returns exactly what it returns for the clean file: the carrier is gone.
        XCTAssertEqual(try f.scrub(stuffed), try f.scrub(f.clean), "empty stored blocks reached the output")
    }

    func testRawEncoderThatStuffsEmptyBlocksComesOutClean() throws {
        // The same carrier through the public entry point, from a raw encoder that stuffs its own output.
        let image = try T.canvas()
        let clean = try ImageEncoder.encode(image, as: .png)
        try withStuffingRawEncoder {
            XCTAssertEqual(try ImageEncoder.encode(image, as: .png), clean, "encode returned the stuffed stream")
        }
    }

    func withStuffingRawEncoder(_ body: () throws -> Void) rethrows {
        let saved = ImageEncoder.rawEncoder
        defer { ImageEncoder.rawEncoder = saved }
        ImageEncoder.rawEncoder = { canvas, format, q in
            let raw = try ImageEncoder.rawEncode(canvas, as: format, quality: q)
            guard format == .png else { return raw }
            let p = Self.splitPNG(raw)
            let z = Array(p.idat[0..<2]) + Self.emptyStoredBlockCarrier(Array("hidden".utf8)) + Array(p.idat[2...])
            return Data(p.head + T.chunk("IDAT", z) + p.tail)
        }
        try body()
    }

    func testPaddingBitsAfterTheLastBlockCannotCarryBytesOut() throws {
        // Rows, a sync flush, then the empty final fixed block with its 6 padding bits set: 03 FC
        // instead of 03 00. zlib inflates it to the clean rows.
        let f = try Self.fixture()
        let flushed = Self.rawDeflate(f.rows, syncFlush: true)
        XCTAssertEqual(Array(flushed.suffix(2)), [0x03, 0x00])
        let padded = Array(flushed.dropLast()) + [0xFC]
        XCTAssertEqual(Self.rawInflate(padded, capacity: f.rows.count), f.rows)
        XCTAssertEqual(try f.scrub(f.png(body: padded)), try f.scrub(f.clean), "padding bits reached the output")
    }

    // MARK: - Finding 2: Apple's decoder is looser than zlib

    func testStoredBlockNLENIsChecked() throws {
        let f = try Self.fixture()
        // N: whole bytes in the NLEN field of empty stored blocks after the last pixel row.
        let flushed = Self.rawDeflate(f.rows, syncFlush: true)
        var carrier: [UInt8] = []
        let s = Array("VERBATIM-SECRET: 40.7128,-74.0060 sk-live-abcdef".utf8)
        for g in stride(from: 0, to: s.count, by: 2) { carrier += [0x00, 0x00, 0x00, s[g], s[g + 1]] }
        let nlen = Array(flushed.dropLast(2)) + carrier + [0x03, 0x00]
        XCTAssertNil(Self.rawInflate(nlen, capacity: f.rows.count), "zlib refuses this fixture")
        // N2: the pixel rows themselves in stored blocks with a wrong NLEN (ImageIO decodes zeros).
        var stored: [UInt8] = []
        var pos = 0
        while pos < f.rows.count {
            let n = min(1000, f.rows.count - pos)
            stored += [0x00, UInt8(n & 0xFF), UInt8(n >> 8), 0xAB, 0xCD] + f.rows[pos..<(pos + n)]
            pos += n
        }
        stored += [0x03, 0x00]
        XCTAssertNil(Self.rawInflate(stored, capacity: f.rows.count), "zlib refuses this fixture")
        for (label, body) in [("secret in NLEN of empty stored blocks", nlen), ("pixel rows in stored blocks with bad NLEN", stored)] {
            XCTAssertThrowsError(try f.scrub(f.png(body: body)), label) { error in
                XCTAssertEqual(error as? ImageEncoder.Failure, .metadataCheck(["png:idat"]), label)
            }
        }
        // Control: the same rows in stored blocks with a correct NLEN pass.
        var good: [UInt8] = []
        pos = 0
        while pos < f.rows.count {
            let n = min(1000, f.rows.count - pos)
            good += [0x00, UInt8(n & 0xFF), UInt8(n >> 8), UInt8(~n & 0xFF), UInt8(~n >> 8 & 0xFF)] + f.rows[pos..<(pos + n)]
            pos += n
        }
        good += [0x03, 0x00]
        XCTAssertEqual(try f.scrub(f.png(body: good)), try f.scrub(f.clean))
    }

    // MARK: - The stream must end, exactly

    func testStreamWithoutAFinalBlockIsRefused() throws {
        // All the rows, sync flushed, but no final block: every byte of output is there and the
        // Adler-32 matches, yet the stream never ends. Refused.
        let f = try Self.fixture()
        let open = Self.rawDeflate(f.rows, syncFlush: true, finish: false)
        XCTAssertEqual(ImageMetadata.pngStreamViolations(f.png(body: open), width: f.image.width, height: f.image.height), ["png:idat"])
    }

    // MARK: - IHDR and zlib header, one guard at a time

    /// A hand-built PNG with every IHDR byte chosen, and one IDAT.
    static func png(width: Int = 8, height: Int = 4, depth: UInt8 = 8, colour: UInt8 = 6, compression: UInt8 = 0,
                    filter: UInt8 = 0, interlace: UInt8 = 0, idat: [UInt8]) -> Data {
        let ihdr = T.be32(width) + T.be32(height) + [depth, colour, compression, filter, interlace]
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + T.chunk("IHDR", ihdr) + T.chunk("IDAT", idat) + T.chunk("IEND", []))
    }

    /// A zlib header with this CMF and FDICT flag and a correct FCHECK.
    static func zlibHeader(cmf: UInt8, fdict: Bool = false) -> [UInt8] {
        let flg = (0...255).map(UInt8.init).first { ($0 & 0x20 != 0) == fdict && (Int(cmf) << 8 | Int($0)) % 31 == 0 }!
        return [cmf, flg]
    }

    func testEachZlibHeaderGuardRefusesOnItsOwn() throws {
        let w = 8, h = 4
        let good = try T.zlib(T.scanlines(width: w, height: h))
        let body = Array(good.dropFirst(2))   // raw deflate + Adler-32
        XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.png(idat: Self.zlibHeader(cmf: 0x78) + body), width: w, height: h), [],
                       "control: a fresh header with a correct FCHECK passes")
        // Each fixture breaks one header rule and keeps the rest (and the body) valid, so removing
        // any one guard lets its fixture through.
        let cases: [(String, [UInt8])] = [
            ("CM 9, not deflate", Self.zlibHeader(cmf: 0x79)),
            ("CINFO 8, a 64K window", Self.zlibHeader(cmf: 0x88)),
            ("FDICT set, a preset dictionary", Self.zlibHeader(cmf: 0x78, fdict: true)),
            ("FCHECK wrong", [0x78, 0x9D]),
        ]
        for (label, header) in cases {
            XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.png(idat: header + body), width: w, height: h), ["png:idat"], label)
        }
    }

    func testInflatedSizeOverTheCapIsItsOwnKind() throws {
        // Refused before anything is inflated, and named "png:sizeCap", not "png:idat".
        let good = try T.zlib(T.scanlines(width: 8, height: 4))
        for (w, h) in [(16384, 16385), (0x7FFF_FFFF, 0x7FFF_FFFF)] {
            XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.png(width: w, height: h, idat: good), width: w, height: h),
                           ["png:sizeCap"], "\(w)x\(h)")
        }
        // The largest allowed size is not refused by the cap (its stream is the wrong length).
        XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.png(width: 16384, height: 16384, idat: good), width: 16384, height: 16384),
                       ["png:idat"])
    }

    func testOnlyTheEncodersOwnLayoutIsAccepted() throws {
        // 8-bit RGBA, compression 0, filter 0, not interlaced: what ImageIO writes for the redrawn
        // canvas, opaque or not (testRealImageIOPNGStreamsPass). Everything else is "png:layout".
        let w = 8, h = 4
        func rows(_ bytesPerPixel: Int) -> [UInt8] {
            var raw: [UInt8] = []
            for _ in 0..<h { raw.append(0); raw += [UInt8](repeating: 0xFF, count: w * bytesPerPixel) }
            return raw
        }
        let cases: [(String, Data)] = [
            ("16-bit RGBA", Self.png(depth: 16, idat: try T.zlib(rows(8)))),
            ("8-bit RGB", Self.png(colour: 2, idat: try T.zlib(rows(3)))),
            ("8-bit grey", Self.png(colour: 0, idat: try T.zlib(rows(1)))),
            ("8-bit grey and alpha", Self.png(colour: 4, idat: try T.zlib(rows(2)))),
            ("8-bit palette", Self.png(colour: 3, idat: try T.zlib(rows(1)))),
            ("compression method 1", Self.png(compression: 1, idat: try T.zlib(rows(4)))),
            ("filter method 1", Self.png(filter: 1, idat: try T.zlib(rows(4)))),
            ("interlaced", Self.png(interlace: 1, idat: try T.zlib(rows(4)))),
        ]
        XCTAssertEqual(ImageMetadata.pngStreamViolations(Self.png(idat: try T.zlib(rows(4))), width: w, height: h), [], "control")
        for (label, png) in cases {
            XCTAssertEqual(ImageMetadata.pngStreamViolations(png, width: w, height: h), ["png:layout"], label)
        }
        // Through the single exit too: a sound 8-bit RGB file is refused there.
        let rgb = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + T.chunk("IHDR", T.be32(w) + T.be32(h) + [8, 2, 0, 0, 0])
                       + T.chunk("sRGB", [0]) + T.chunk("IDAT", try T.zlib(rows(3))) + T.chunk("IEND", []))
        XCTAssertThrowsError(try ImageEncoder.scrubAndCheck(rgb, as: .png, width: w, height: h)) { error in
            guard case ImageEncoder.Failure.metadataCheck(let kinds) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(kinds.contains("png:layout"), "\(kinds)")
        }
    }

    // MARK: - The rebuilt file

    func testRebuiltFileHasTheSamePixelsAndChunks() throws {
        // The rebuild changes how the rows are compressed, never the rows: ImageIO decodes the
        // rebuilt file to the same pixels as ImageIO's own file, and the chunk list is the same.
        for image in [try T.canvas(transparent: true), try T.noise(width: 300, height: 200)] {
            let raw = try MetadataScrubPNG.strip(try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(image), as: .png, quality: 1))
            let rebuilt = try XCTUnwrap(ImageMetadata.rebuildPNG(raw, width: image.width, height: image.height).bytes)
            XCTAssertEqual(T.pngChunks(rebuilt), T.pngChunks(raw))
            XCTAssertEqual(MetadataScrubPNG.check(rebuilt), [])
            let decode = { (d: Data) in try T.rgba(try XCTUnwrap(CGImageSourceCreateImageAtIndex(try T.source(d), 0, nil))) }
            XCTAssertEqual(try decode(rebuilt), try decode(raw))
        }
    }

    // MARK: - CHE-66 re-review: what the rebuild kept besides the pixels

    static func paeth(_ a: Int, _ b: Int, _ c: Int) -> Int {
        let p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
        return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
    }

    /// PNG rows (filter byte + RGBA) -> plain RGBA pixels (h * w * 4), undoing each row's filter.
    /// Written here independently of the rebuild, from the PNG spec, section 9.
    static func unfilter(_ rows: [UInt8], w: Int, h: Int) -> [UInt8] {
        let stride = w * 4
        var px = [UInt8](repeating: 0, count: h * stride)
        for y in 0..<h {
            let f = rows[y * (stride + 1)]
            for i in 0..<stride {
                let x = Int(rows[y * (stride + 1) + 1 + i])
                let a = i >= 4 ? Int(px[y * stride + i - 4]) : 0
                let b = y > 0 ? Int(px[(y - 1) * stride + i]) : 0
                let c = (i >= 4 && y > 0) ? Int(px[(y - 1) * stride + i - 4]) : 0
                let pred: Int
                switch f { case 0: pred = 0; case 1: pred = a; case 2: pred = b; case 3: pred = (a + b) / 2; default: pred = paeth(a, b, c) }
                px[y * stride + i] = UInt8((x + pred) & 0xFF)
            }
        }
        return px
    }

    /// Plain RGBA pixels -> PNG rows, with each row's filter type chosen by the caller.
    static func refilter(_ px: [UInt8], w: Int, h: Int, types: [UInt8]) -> [UInt8] {
        let stride = w * 4
        var rows: [UInt8] = []
        rows.reserveCapacity(h * (stride + 1))
        for y in 0..<h {
            rows.append(types[y])
            for i in 0..<stride {
                let x = Int(px[y * stride + i])
                let a = i >= 4 ? Int(px[y * stride + i - 4]) : 0
                let b = y > 0 ? Int(px[(y - 1) * stride + i]) : 0
                let c = (i >= 4 && y > 0) ? Int(px[(y - 1) * stride + i - 4]) : 0
                let pred: Int
                switch types[y] { case 0: pred = 0; case 1: pred = a; case 2: pred = b; case 3: pred = (a + b) / 2; default: pred = paeth(a, b, c) }
                rows.append(UInt8((x - pred) & 0xFF))
            }
        }
        return rows
    }

    /// The inflated rows of a PNG (one zlib stream across its IDATs).
    static func rows(of png: Data, width: Int, height: Int) throws -> [UInt8] {
        let idat = splitPNG(png).idat
        return try XCTUnwrap(rawInflate(Array(idat[2..<(idat.count - 4)]), capacity: height * (1 + width * 4)))
    }

    /// The pixels ImageIO decodes from a PNG, as 8-bit premultiplied sRGB RGBA.
    static func decoded(_ png: Data) throws -> [UInt8] {
        try T.rgba(try XCTUnwrap(CGImageSourceCreateImageAtIndex(try T.source(png), 0, nil)))
    }

    func testFilterTypeOfEachRowDoesNotSurviveTheRebuild() throws {
        // Finding 3 of the CHE-66 re-review: each row's filter type (0 to 4) is the raw encoder's
        // free choice and does not change the picture, so it carried about 2.3 bits per row. The
        // rebuild unfilters every row and filters it again by a choice made from the pixels alone.
        let f = try Self.fixture()
        let w = f.image.width, h = f.image.height
        let cleanOut = try f.scrub(f.clean)
        let secret = Array("sk-live-ABCDEF12".utf8)   // 16 bytes = 64 rows x 2 bits
        var types: [UInt8] = []
        for byte in secret { for k in 0..<4 { types.append(byte >> UInt8(k * 2) & 3) } }
        XCTAssertEqual(types.count, h)
        let stego = Self.refilter(Self.unfilter(f.rows, w: w, h: h), w: w, h: h, types: types)
        let out = try f.scrub(Data(f.head + T.chunk("IDAT", try T.zlib(stego)) + f.tail))
        XCTAssertEqual(try Self.decoded(out), try Self.decoded(cleanOut), "control: same picture")
        XCTAssertEqual(out, cleanOut, "same pixels, different bytes: the filter type per row survived the rebuild")
        let outRows = try Self.rows(of: out, width: w, height: h)
        XCTAssertEqual((0..<h).map { outRows[$0 * (1 + w * 4)] }, Self.minimumSumChoice(Self.unfilter(outRows, w: w, h: h), w: w, h: h),
                       "every rebuilt row has the filter the pixels choose")
    }

    func testEveryFilterTypeIsUndoneExactly() throws {
        // Each of the five inverse filters, on pixels where the predictors matter (noise, plus a
        // transparent corner so alpha varies): the same rows filtered all one way, or mixed, come
        // out as the same bytes, and ImageIO decodes them to the same picture.
        let image = try T.noise(width: 37, height: 23)   // odd sizes: no row lines up with a buffer
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 37, height: 23, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 37, height: 23))
        ctx.clear(CGRect(x: 0, y: 15, width: 9, height: 8))
        ctx.clear(CGRect(x: 20, y: 0, width: 10, height: 10))   // partly transparent: alpha 0.5 on nothing
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 0.5)); ctx.fill(CGRect(x: 20, y: 0, width: 10, height: 10))
        let canvas = try XCTUnwrap(ctx.makeImage())
        let w = canvas.width, h = canvas.height
        let clean = try ImageEncoder.encode(canvas, as: .png)
        let (head, _, tail) = Self.splitPNG(clean)
        let px = Self.unfilter(try Self.rows(of: clean, width: w, height: h), w: w, h: h)
        // ImageIO's own file, which never went through the exit, is the reference picture.
        let reference = try Self.decoded(try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(canvas), as: .png, quality: 1))
        XCTAssertTrue(stride(from: 3, to: px.count, by: 4).contains { px[$0] > 0 && px[$0] < 255 }, "the fixture has partly transparent pixels")
        var seed: UInt32 = 7
        let mixed = (0..<h).map { _ -> UInt8 in seed = seed &* 1_664_525 &+ 1_013_904_223; return UInt8(seed >> 24) % 5 }
        let plans: [(String, [UInt8])] = (0...4).map { t in ("all type \(t)", [UInt8](repeating: UInt8(t), count: h)) } + [("mixed", mixed)]
        for (label, types) in plans {
            let rows = Self.refilter(px, w: w, h: h, types: types)
            let out = try ImageEncoder.scrubAndCheck(Data(head + T.chunk("IDAT", try T.zlib(rows)) + tail), as: .png, width: w, height: h)
            XCTAssertEqual(out, clean, label)
            XCTAssertEqual(try Self.decoded(out), reference, label)
        }
    }

    /// The filter type libpng's default heuristic picks for each row, written here from its
    /// description, independently of the rebuild: of the 5 filtered versions of the row, the one
    /// whose bytes taken as signed have the smallest sum of absolute values; ties go to the
    /// lowest type (None, Sub, Up, Average, Paeth).
    static func minimumSumChoice(_ px: [UInt8], w: Int, h: Int) -> [UInt8] {
        let stride = w * 4
        let filtered = (0...4).map { t in refilter(px, w: w, h: h, types: [UInt8](repeating: UInt8(t), count: h)) }
        return (0..<h).map { y in
            let sums = filtered.map { rows in
                rows[(y * (stride + 1) + 1)..<((y + 1) * (stride + 1))].reduce(0) { $0 + abs(Int(Int8(bitPattern: $1))) }
            }
            return UInt8(sums.firstIndex(of: sums.min()!)!)
        }
    }

    /// A smooth w x h gradient, opaque: the kind of picture where filter type 0 compresses badly.
    static func gradient(width w: Int, height h: Int) throws -> CGImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                b[i] = UInt8(x * 255 / w); b[i + 1] = UInt8(y * 255 / h); b[i + 2] = UInt8((x + y) * 127 / (w + h))
            }
        }
        return try T.image(rgba: b, width: w, height: h)
    }

    func testChosenFiltersAreAFunctionOfThePixelsAlone() throws {
        // The same pixels under every input filter plan give the same filter types and the same
        // bytes, and those types are the ones the pixels choose (minimumSumChoice). Noise with a
        // transparent block and a gradient, so every filter type wins some rows.
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try Self.gradient(width: 64, height: 48), in: CGRect(x: 0, y: 0, width: 64, height: 48))
        ctx.draw(try T.noise(width: 30, height: 20), in: CGRect(x: 0, y: 0, width: 30, height: 20))
        ctx.clear(CGRect(x: 40, y: 30, width: 12, height: 12))
        // Two fully transparent rows: all zeros, so None and Sub tie at 0 and the tie order decides.
        ctx.clear(CGRect(x: 0, y: 24, width: 64, height: 2))
        let canvas = try XCTUnwrap(ctx.makeImage())
        let w = canvas.width, h = canvas.height
        let clean = try ImageEncoder.encode(canvas, as: .png)
        let (head, _, tail) = Self.splitPNG(clean)
        let cleanRows = try Self.rows(of: clean, width: w, height: h)
        let px = Self.unfilter(cleanRows, w: w, h: h)
        let types = (0..<h).map { cleanRows[$0 * (1 + w * 4)] }
        print("png filter choice for the 64x48 fixture: \(Dictionary(grouping: types, by: { $0 }).mapValues(\.count).sorted { $0.key < $1.key })")
        XCTAssertEqual(types, Self.minimumSumChoice(px, w: w, h: h), "the rebuild's choice is the pixels' choice")
        XCTAssertEqual(Set(types).count, 5, "the fixture makes every filter type win some row")
        var seed: UInt32 = 11
        func plan() -> [UInt8] { (0..<h).map { _ in seed = seed &* 1_664_525 &+ 1_013_904_223; return UInt8(seed >> 24) % 5 } }
        let plans: [[UInt8]] = (0...4).map { [UInt8](repeating: UInt8($0), count: h) } + [plan(), plan(), plan()]
        for (n, inputTypes) in plans.enumerated() {
            let rows = Self.refilter(px, w: w, h: h, types: inputTypes)
            let out = try ImageEncoder.scrubAndCheck(Data(head + T.chunk("IDAT", try T.zlib(rows)) + tail), as: .png, width: w, height: h)
            let outRows = try Self.rows(of: out, width: w, height: h)
            XCTAssertEqual((0..<h).map { outRows[$0 * (1 + w * 4)] }, types, "plan \(n): filter types")
            XCTAssertEqual(out, clean, "plan \(n): bytes")
        }
    }

    func testFilterAndChoiceMatchTheReferenceOnRandomRows() {
        // filterRow, unfilterRow and minimumSumFilter against the test's own reference (refilter,
        // unfilter, minimumSumChoice) on 2,000 random pairs of 8-pixel rows. Values 0 to 3 and
        // 250 to 255 make ties common, so a wrong tie rule anywhere shows up.
        var seed: UInt32 = 0x9E37_79B9
        func next() -> UInt8 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let v = UInt8(seed >> 24)
            return v & 0x80 == 0 ? v & 3 : 250 + v % 6
        }
        let w = 8, n = w * 4
        var choiceMismatches = 0, filterMismatches = 0, unfilterMismatches = 0
        for _ in 0..<2000 {
            let px = (0..<(2 * n)).map { _ in next() }   // row 0 is the prior, row 1 the current
            let expectedChoice = Self.minimumSumChoice(px, w: w, h: 2)[1]
            let prior = Array(px[0..<n]), cur = Array(px[n...])
            let choice = cur.withUnsafeBufferPointer { c in prior.withUnsafeBufferPointer { p in
                ImageMetadata.minimumSumFilter(c.baseAddress!, prior: p.baseAddress!, count: n, bytesPerPixel: 4)
            } }
            if choice != expectedChoice { choiceMismatches += 1 }
            for t in UInt8(0)...4 {
                let expected = Array(Self.refilter(px, w: w, h: 2, types: [0, t])[(n + 2)...])
                var got = [UInt8](repeating: 0, count: n)
                cur.withUnsafeBufferPointer { c in prior.withUnsafeBufferPointer { p in got.withUnsafeMutableBufferPointer { o in
                    ImageMetadata.filterRow(c.baseAddress!, prior: p.baseAddress!, filter: t, count: n, bytesPerPixel: 4, into: o.baseAddress!)
                } } }
                if got != expected { filterMismatches += 1 }
                var back = expected
                let ok = back.withUnsafeMutableBufferPointer { b in prior.withUnsafeBufferPointer { p in
                    ImageMetadata.unfilterRow(b.baseAddress!, filter: t, prior: p.baseAddress!, count: n, bytesPerPixel: 4)
                } }
                if !ok || back != cur { unfilterMismatches += 1 }
            }
        }
        XCTAssertEqual(choiceMismatches, 0, "minimumSumFilter disagrees with the reference choice")
        XCTAssertEqual(filterMismatches, 0, "filterRow disagrees with the reference filter")
        XCTAssertEqual(unfilterMismatches, 0, "unfilterRow does not undo the reference filter")
    }

    func testRebuiltGradientStaysNearImageIOsSize() throws {
        // Filter type 0 on every row made a smooth 1024x768 gradient about 5x ImageIO's file. The
        // pixel-only choice must keep it within 1.5x.
        let image = try Self.gradient(width: 1024, height: 768)
        let imageIO = try MetadataScrubPNG.strip(try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(image), as: .png, quality: 1))
        let out = try ImageEncoder.encode(image, as: .png)
        print("png size gradient 1024x768: ImageIO \(imageIO.count) bytes, exit \(out.count) bytes, ratio \(Double(out.count) / Double(imageIO.count))")
        XCTAssertLessThanOrEqual(Double(out.count), 1.5 * Double(imageIO.count))
    }

    func testColourUnderAlphaZeroDoesNotSurviveTheRebuild() throws {
        // Finding 4: RGB under alpha 0 is invisible, so a raw encoder could hide 3 bytes in every
        // transparent pixel. The rebuild sets R, G and B to 0 wherever alpha is 0.
        let image = try T.canvas(transparent: true)
        let w = image.width, h = image.height
        let clean = try ImageEncoder.encode(image, as: .png)
        // What ImageIO writes today: zeros under alpha 0 (the canvas is premultiplied), so zeroing
        // changes nothing for the encoder's own output.
        let rawPNG = try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(image), as: .png, quality: 1)
        let rawPx = Self.unfilter(try Self.rows(of: rawPNG, width: w, height: h), w: w, h: h)
        var transparent = 0
        for i in stride(from: 0, to: rawPx.count, by: 4) where rawPx[i + 3] == 0 {
            transparent += 1
            XCTAssertEqual(Array(rawPx[i..<(i + 3)]), [0, 0, 0], "ImageIO wrote colour under alpha 0 at pixel \(i / 4)")
        }
        XCTAssertEqual(transparent, 256, "the fixture's 16x16 transparent block")
        // A raw encoder that writes text into those 768 bytes.
        var px = Self.unfilter(try Self.rows(of: clean, width: w, height: h), w: w, h: h)
        let secret = Array(String(repeating: "ALPHA0-SECRET sk-live-0123456789 ", count: 40).utf8)
        var k = 0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] == 0 {
            for c in 0..<3 { px[i + c] = secret[k % secret.count]; k += 1 }
        }
        let (head, _, tail) = Self.splitPNG(clean)
        // Filtered every way: rows below a hidden colour are filtered against it, so the rebuild
        // must unfilter against the hidden values and only then set them to 0.
        for t in [UInt8](0...4) {
            let rows = Self.refilter(px, w: w, h: h, types: [UInt8](repeating: t, count: h))
            let out = try ImageEncoder.scrubAndCheck(Data(head + T.chunk("IDAT", try T.zlib(rows)) + tail), as: .png, width: w, height: h)
            XCTAssertEqual(out, clean, "filter type \(t): colour under alpha 0 passed the single exit")
            // Premultiplied or straight, a pixel with alpha 0 shows nothing: the decode is unchanged.
            XCTAssertEqual(try Self.decoded(out), try Self.decoded(clean), "filter type \(t)")
            XCTAssertEqual(try Self.decoded(out), try T.rgba(image), "filter type \(t): the file decodes to the canvas")
        }
    }

    func testRebuildWritesFixedChunksAroundTheRows() throws {
        // Nit 5: the sRGB chunk was copied as it came, so its intent (0 to 3) and its presence
        // gave 5 different files for one picture. Nit 6: rebuildPNG alone copied an IEND payload.
        // The rebuild now writes IHDR, sRGB and IEND itself: the output is a function of the
        // canvas size and the pixels.
        let f = try Self.fixture()
        let cleanOut = try f.scrub(f.clean)
        let sig = Array(f.head[0..<8]), ihdr = Array(f.head[8..<(8 + 25)])
        for variant in [[UInt8]?.some([0]), [1], [2], [3], nil] {
            let png = Data(sig + ihdr + (variant.map { T.chunk("sRGB", $0) } ?? []) + T.chunk("IDAT", f.idat) + T.chunk("IEND", []))
            let label = variant.map { "intent \($0[0])" } ?? "no sRGB"
            XCTAssertEqual(try f.scrub(png), cleanOut, label)
        }
        XCTAssertEqual(T.pngChunks(cleanOut), ["IHDR", "sRGB", "IDAT", "IEND"])
        // The IHDR and sRGB the rebuild writes are byte for byte the ones ImageIO writes.
        let imageIO = try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(f.image), as: .png, quality: 1)
        XCTAssertEqual(Array(cleanOut.prefix(8 + 25 + 13)), Array(imageIO.prefix(8 + 25 + 13)))
        XCTAssertEqual(Array(cleanOut.suffix(12)), T.chunk("IEND", []))
        // rebuildPNG on its own (the exit also runs the chunk checker before and after it).
        let iendPayload = Data(sig + ihdr + T.chunk("sRGB", [3]) + T.chunk("IDAT", f.idat) + T.chunk("IEND", Array("hidden".utf8)))
        let rebuilt = ImageMetadata.rebuildPNG(iendPayload, width: f.image.width, height: f.image.height)
        XCTAssertEqual(rebuilt.kinds, [])
        XCTAssertEqual(rebuilt.bytes, cleanOut, "IEND payload or sRGB intent survived rebuildPNG")
    }

    // MARK: - CHE-66 second re-review: memory before the inflate, and colour under low alpha

    /// The process's physical footprint in bytes (what Activity Monitor calls Memory).
    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// The largest rise in footprint, in MB, while `body` runs (sampled every millisecond).
    static func peakMB(_ body: () -> Void) -> Double {
        let lock = NSLock()
        var peak = 0, done = false
        let before = footprint()
        let sampler = Thread {
            while true {
                let now = footprint()
                lock.lock(); peak = max(peak, now); let stop = done; lock.unlock()
                if stop { break }
                usleep(1000)
            }
        }
        sampler.start()
        body()
        lock.lock(); peak = max(peak, footprint()); done = true; lock.unlock()
        usleep(5000)
        lock.lock(); defer { lock.unlock() }
        return Double(max(0, peak - before)) / 1_048_576
    }

    func testWideOneRowHeaderIsRefusedBeforeAnythingIsAllocated() throws {
        // Second re-review, finding 1: a 70-byte PNG whose IHDR says 268,435,455 x 1 (under the
        // size cap), checked against a 96x64 canvas, made the exit allocate and zero-fill row
        // buffers of 1 GB each before inflating, though "png:size" was already known. Anything
        // found before the inflate now returns at once, and only a rebuild allocates rows.
        let png = T.handPNG(width: 268_435_455, height: 1, idats: [try T.zlib([0, 1, 2, 3, 4])])
        var kinds: [String] = [], exit: [String] = []
        let checkMB = Self.peakMB { kinds = ImageMetadata.pngStreamViolations(png, width: 96, height: 64) }
        let exitMB = Self.peakMB {
            do { _ = try ImageEncoder.scrubAndCheck(png, as: .png, width: 96, height: 64) }
            catch ImageEncoder.Failure.metadataCheck(let k) { exit = k } catch { exit = ["\(error)"] }
        }
        print(String(format: "png wide header: %d-byte file; stream check %@ +%.0f MB; exit %@ +%.0f MB", png.count, "\(kinds)", checkMB, "\(exit)", exitMB))
        XCTAssertEqual(kinds, ["png:size"])
        XCTAssertTrue(exit.contains("png:size"), "\(exit)")
        XCTAssertLessThan(checkMB, 64, "the stream check held memory for a file it already knew was the wrong size")
        XCTAssertLessThan(exitMB, 64, "the exit held memory for a file it already knew was the wrong size")
        // The right size but a broken stream: the check alone inflates, fails at once, and
        // allocates no row buffers (only a rebuild uses them).
        var sized: [String] = []
        let sizedMB = Self.peakMB { sized = ImageMetadata.pngStreamViolations(png, width: 268_435_455, height: 1) }
        print(String(format: "png wide header, canvas the same size: stream check %@ +%.0f MB", "\(sized)", sizedMB))
        XCTAssertEqual(sized, ["png:idat"])
        XCTAssertLessThan(sizedMB, 64, "the stream check allocated row buffers it never uses")
    }

    /// What a premultiplying decoder shows for a straight channel c at alpha a: round(c * a / 255)
    /// (ImageIO's decode, measured exactly for all 65,536 pairs).
    static func premultiplied(_ c: Int, _ a: Int) -> Int { (2 * c * a + 255) / 510 }

    /// The one straight value stored for premultiplied p at alpha a: round(p * 255 / a), halves
    /// up (what ImageIO writes for the premultiplied canvas, measured exactly for all p <= a).
    static func straight(_ p: Int, _ a: Int) -> Int { a == 0 ? 0 : min(255, (2 * p * 255 + a) / (2 * a)) }

    /// A PNG the exit accepts for these straight RGBA pixels, every row filter type 0.
    static func png(px: [UInt8], w: Int, h: Int, like clean: Data) throws -> Data {
        let (head, _, tail) = splitPNG(clean)
        return Data(head + T.chunk("IDAT", try T.zlib(refilter(px, w: w, h: h, types: [UInt8](repeating: 0, count: h)))) + tail)
    }

    func testColourUnderAlphaOneDoesNotSurviveTheRebuild() throws {
        // Second re-review, finding 2: at alpha 1 a pixel decodes to 0 or 1 in each channel, so
        // the straight colour stored under it had about 7 free bits per channel. The rebuild now
        // stores the one straight colour for what a decoder shows.
        let image = try T.canvas(transparent: true)
        let w = image.width, h = image.height
        let clean = try ImageEncoder.encode(image, as: .png)
        var px = Self.unfilter(try Self.rows(of: clean, width: w, height: h), w: w, h: h)
        let secret = Array(String(repeating: "ALPHA1-SECRET sk-live-0123456789 ", count: 40).utf8)
        var k = 0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] == 0 {
            px[i + 3] = 1
            for c in 0..<3 { px[i + c] = secret[k % secret.count]; k += 1 }
        }
        let stego = try Self.png(px: px, w: w, h: h, like: clean)
        let out = try ImageEncoder.scrubAndCheck(stego, as: .png, width: w, height: h)
        let back = Self.unfilter(try Self.rows(of: out, width: w, height: h), w: w, h: h)
        var recovered = 0
        for i in stride(from: 0, to: back.count, by: 4) where back[i + 3] == 1 {
            recovered += back[i..<(i + 3)].filter { $0 != 0 }.count
        }
        XCTAssertEqual(k, 768)
        XCTAssertEqual(recovered, 0, "bytes under alpha 1 came back out of the single exit")
        XCTAssertEqual(try Self.decoded(out), try Self.decoded(stego), "the rebuild changed what a decoder shows")
    }

    func testStoredColourIsAFunctionOfWhatADecoderShows() throws {
        // Fuzz at every alpha: two files whose straight colours differ but decode (premultiplied)
        // the same come out as the same bytes, the stored colour is the canonical one, and
        // ImageIO decodes the output exactly as it decodes the input.
        let w = 64, h = 64
        var seed: UInt64 = 0x5EED_CAFE
        func rnd() -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed & 0xFF) }
        var a = [UInt8](), b = [UInt8](), canonical = [UInt8]()
        for n in 0..<(w * h) {
            let alpha = n % 256   // every alpha, 16 times
            a.append(0); b.append(0); canonical.append(0)
            var pa = [UInt8](), pb = [UInt8](), pc = [UInt8]()
            for _ in 0..<3 {
                let c = rnd(), p = Self.premultiplied(c, alpha)
                // Another straight value with the same premultiplied value, where one exists.
                let twin = (0...255).filter { Self.premultiplied($0, alpha) == p }.randomElementSeeded(rnd())
                pa.append(UInt8(c)); pb.append(UInt8(twin)); pc.append(UInt8(Self.straight(p, alpha)))
            }
            a.removeLast(); b.removeLast(); canonical.removeLast()
            a += pa + [UInt8(alpha)]; b += pb + [UInt8(alpha)]; canonical += pc + [UInt8(alpha)]
        }
        let canvas = try T.canvas(width: w, height: h)
        let clean = try ImageEncoder.encode(canvas, as: .png)
        let inA = try Self.png(px: a, w: w, h: h, like: clean), inB = try Self.png(px: b, w: w, h: h, like: clean)
        let outA = try ImageEncoder.scrubAndCheck(inA, as: .png, width: w, height: h)
        let outB = try ImageEncoder.scrubAndCheck(inB, as: .png, width: w, height: h)
        XCTAssertEqual(outA, outB, "same decoded pixels, different bytes")
        XCTAssertEqual(Self.unfilter(try Self.rows(of: outA, width: w, height: h), w: w, h: h), canonical, "stored colour is not the canonical one")
        XCTAssertEqual(try Self.decoded(outA), try Self.decoded(inA), "the rebuild changed what a decoder shows")
    }

    func testImageIOsOwnOutputComesThroughByteForByte() throws {
        // The canonical form must be what ImageIO already writes, so real output is untouched:
        // a canvas holding every valid premultiplied (p, a), p <= a, plus partly transparent
        // drawing, encoded by ImageIO and then through the rebuild, keeps every pixel byte.
        let w = 256, h = 256
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for a in 0..<256 {
            for p in 0..<256 {
                let i = (a * w + p) * 4, v = UInt8(min(p, a))
                bytes[i] = v; bytes[i + 1] = UInt8(min(255 - p, a)); bytes[i + 2] = v / 2; bytes[i + 3] = UInt8(a)
            }
        }
        let grid = try T.image(rgba: bytes, width: w, height: h)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for k in 0..<20 {   // overlapping translucent shapes: alpha gradients and mixed colours
            ctx.setFillColor(CGColor(srgbRed: CGFloat(k % 3) / 2, green: CGFloat(k % 5) / 4, blue: CGFloat(k % 7) / 6, alpha: CGFloat(k + 1) / 21))
            ctx.fillEllipse(in: CGRect(x: k * 13, y: k * 7, width: 120, height: 90))
        }
        let drawn = try XCTUnwrap(ctx.makeImage())
        for (label, image) in [("every (p, a)", grid), ("translucent shapes", drawn), ("noise", try T.noise(width: 120, height: 80))] {
            let raw = try MetadataScrubPNG.strip(try ImageEncoder.rawEncode(try ImageEncoder.sRGBCanvas(image), as: .png, quality: 1))
            let out = try ImageEncoder.encode(image, as: .png)
            let rawPx = Self.unfilter(try Self.rows(of: raw, width: image.width, height: image.height), w: image.width, h: image.height)
            let outPx = Self.unfilter(try Self.rows(of: out, width: image.width, height: image.height), w: image.width, h: image.height)
            let differ = zip(rawPx, outPx).filter { $0 != $1 }.count
            print("png ImageIO identity \(label): \(differ) of \(rawPx.count) pixel bytes differ")
            XCTAssertEqual(differ, 0, label)
            XCTAssertEqual(try Self.decoded(out), try Self.decoded(raw), label)
        }
    }
}

extension Array {
    /// A pick driven by the caller's own random number, so the fuzz stays repeatable.
    func randomElementSeeded(_ r: Int) -> Element { self[r % count] }
}
