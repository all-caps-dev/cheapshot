// Swift. Tests for MetadataScrubJPEG (CHE-52, plan section 3.5 and P2 in section 5).
//
// Every fixture is a hand-built list of JPEG segments: no ImageIO, no image files, so the suite
// runs on Windows and on the iOS Simulator. The bytes are not a decodable picture; the scrubber
// only reads structure (markers, lengths, scan bytes), so structure is all a fixture needs.
import Foundation
import XCTest
@testable import CheapshotPortable
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// Building blocks for fixtures. `seg` writes one length-prefixed segment: FF, marker, a 2-byte
/// big-endian length that counts itself (so payload + 2), then the payload.
private enum J {
    static let soi: [UInt8] = [0xFF, 0xD8]
    static let eoi: [UInt8] = [0xFF, 0xD9]

    static func seg(_ marker: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let length = payload.count + 2
        return [0xFF, marker, UInt8(length >> 8), UInt8(length & 0xFF)] + payload
    }

    static func ascii(_ s: String) -> [UInt8] { Array(s.utf8) }

    /// APP0 JFIF: "JFIF\0", version 1.1, units 0, density 1x1, then the two thumbnail sizes and
    /// width * height * 3 bytes of thumbnail pixels. With both sizes 0 this is the one APP0 kept.
    static func jfif(thumbW: UInt8 = 0, thumbH: UInt8 = 0, extra: [UInt8] = []) -> [UInt8] {
        let pixels = [UInt8](repeating: 0x7F, count: Int(thumbW) * Int(thumbH) * 3)
        return seg(0xE0, ascii("JFIF") + [0, 1, 1, 0, 0, 1, 0, 1, thumbW, thumbH] + pixels + extra)
    }

    /// APP0 JFXX with extension code 0x10: a whole JPEG thumbnail inside the segment. The inner
    /// SOI and EOI sit inside the length, so a correct walk steps over them.
    static let jfxx = seg(0xE0, ascii("JFXX") + [0, 0x10] + soi + [0x01, 0x02, 0x03] + eoi)
    /// APP0 that only looks like JFIF: no NUL after the identifier.
    static let fakeJFIF = seg(0xE0, ascii("JFIF") + [0x20, 1, 1, 0, 0, 1, 0, 1, 0, 0])
    static let junkAPP0 = seg(0xE0, ascii("hello"))

    static let exif = seg(0xE1, ascii("Exif") + [0, 0] + ascii("MM") + [0, 0x2A] + ascii("GPS 40.7N 73.9W"))
    static let xmp = seg(0xE1, ascii("http://ns.adobe.com/xap/1.0/") + [0] + ascii("<x:xmpmeta>owner</x:xmpmeta>"))
    static let iccID = ascii("ICC_PROFILE") + [0]
    /// A minimal ICC profile: the 128-byte header with its declared size (bytes 0 to 3, big-endian)
    /// and the "acsp" signature at offset 36, then filler up to `size`. `declared` overrides the
    /// size field, to build a profile whose header lies about its length.
    static func iccProfile(_ size: Int = 132, declared: Int? = nil, signature: String = "acsp") -> [UInt8] {
        let d = declared ?? size
        var p = [UInt8(d >> 24 & 0xFF), UInt8(d >> 16 & 0xFF), UInt8(d >> 8 & 0xFF), UInt8(d & 0xFF)]
        p += [UInt8](repeating: 0, count: 32) + ascii(signature)
        return p + [UInt8](repeating: 0x42, count: max(0, size - p.count))
    }
    /// The profile cut into `n` nearly equal APP2 chunks, sequence 1 to n, count n.
    static func iccChunks(_ profile: [UInt8], _ n: Int) -> [[UInt8]] {
        let step = (profile.count + n - 1) / n
        return (0..<n).map { k in
            let part = Array(profile[min(k * step, profile.count)..<min((k + 1) * step, profile.count)])
            return seg(0xE2, iccID + [UInt8(k + 1), UInt8(n)] + part)
        }
    }
    static let icc = seg(0xE2, iccID + [1, 1] + iccProfile())
    static let iccNoNUL = seg(0xE2, ascii("ICC_PROFILE") + [0x20, 1, 1, 0x42])
    static let mpf = seg(0xE2, ascii("MPF") + [0] + ascii("MM") + [0, 0x2A, 0, 0, 0, 8])
    static let flashpix = seg(0xE2, ascii("FPXR") + [0, 0, 1, 2, 3])
    static let app13 = seg(0xED, ascii("Photoshop 3.0") + [0] + ascii("8BIM caption"))
    static let com = seg(0xFE, ascii("written by someone"))

    static let dqt = seg(0xDB, [0x00] + [UInt8](repeating: 1, count: 64))
    static let dri = seg(0xDD, [0x00, 0x04])
    /// One Huffman table: 16 counts (one code of length 1) and its one symbol.
    static let dht = seg(0xC4, [0x00, 1] + [UInt8](repeating: 0, count: 15) + [0x00])
    static let dht2 = seg(0xC4, [0x10, 1] + [UInt8](repeating: 0, count: 15) + [0x01])
    /// Two tables in one segment each: DQT 8-bit tables 0 and 1; DHT DC 1 and AC 1.
    static let dqtTwo = seg(0xDB, [0x00] + [UInt8](repeating: 1, count: 64) + [0x01] + [UInt8](repeating: 2, count: 64))
    /// One 8-bit table with id 2.
    static let dqtID2 = seg(0xDB, [0x02] + [UInt8](repeating: 3, count: 64))
    static let dhtTwo = seg(0xC4, [0x01, 0, 2] + [UInt8](repeating: 0, count: 14) + [0x03, 0x04]
                                 + [0x11, 1] + [UInt8](repeating: 0, count: 15) + [0x05])
    /// One DQT holding all four table ids, and one DHT holding all eight (Tc, Th) pairs.
    static let dqtFour = seg(0xDB, (0..<4).flatMap { [UInt8($0)] + [UInt8](repeating: 1, count: 64) })
    static let dhtEight = seg(0xC4, [0x00, 0x01, 0x02, 0x03, 0x10, 0x11, 0x12, 0x13].flatMap {
        [$0, 1] + [UInt8](repeating: 0, count: 15) + [0x00]
    })
    /// A frame header with one component: precision 8, 16 x 16, Nf 1, length 8 + 3 * Nf = 11.
    static func sof(_ marker: UInt8 = 0xC0) -> [UInt8] { seg(marker, [8, 0, 16, 0, 16, 1, 1, 0x11, 0]) }
    /// A scan header with one component: Ns 1, length 6 + 2 * Ns = 8.
    static let sos = seg(0xDA, [1, 1, 0x00, 0, 63, 0])
    /// The same under SOF2: a progressive DC first scan, Ss = Se = 0 (CHE-425: a progressive DC
    /// scan with Se 63 is refused). Same length as `sos`, so offsets built from `sos.count` hold.
    static let sosDC = seg(0xDA, [1, 1, 0x00, 0, 0, 0])
    /// Entropy data with a stuffed byte (FF 00) and a restart marker (FF D3), both of which are
    /// data inside a scan and must not end it.
    static let scan: [UInt8] = [0x12, 0x34, 0xFF, 0x00, 0x56, 0xFF, 0xD3, 0x78, 0x9A]
    static let scan2: [UInt8] = [0x21, 0xFF, 0x00, 0x43]
    static let scan3: [UInt8] = [0x65, 0xFF, 0xD7, 0x87, 0xFF, 0x00]

    /// The body after the APP segments: tables, frame, one scan, EOI.
    static let body: [UInt8] = dqt + sof() + dht + sos + scan + eoi

    /// A whole baseline file with the given APP/COM segments after SOI.
    static func jpeg(_ head: [[UInt8]] = [jfif()]) -> [UInt8] { soi + head.flatMap { $0 } + body }

    /// The marker order ImageIO writes (measured on macOS): APP0, APP1, APP13, ICC, then the
    /// frame, DHT x4, DQT x2 (after the frame), DRI, scan. Progressive: DHT before the first scan,
    /// then one DHT before scans 6 and 8 of 10.
    static var imageIOBaseline: [UInt8] {
        soi + jfif() + exif + app13 + icc + sof() + dhtFourSegments + dqt + dqtOne + dri + sos + scan + eoi
    }
    static var imageIOProgressive: [UInt8] {
        var b = soi + jfif() + exif + app13 + icc + sof(0xC2) + dhtFourSegments + dqt + dqtOne
        for n in 1...10 {
            if n == 6 || n == 8 { b += dht2 }
            b += sosDC + scan
        }
        return b + eoi
    }
    static let dhtFourSegments = dht + dht2 + seg(0xC4, [0x01, 1] + [UInt8](repeating: 0, count: 15) + [0x02])
        + seg(0xC4, [0x11, 1] + [UInt8](repeating: 0, count: 15) + [0x03])
    static let dqtOne = seg(0xDB, [0x01] + [UInt8](repeating: 2, count: 64))

    /// Every file strip accepts, clean or not: the corpus for the "strip output passes check" and
    /// "a clean check means strip changes nothing" tests.
    static var wellFormed: [[UInt8]] {
        return [
            jpeg(), jpeg([]), jpeg([jfif(), exif, xmp]), jpeg([jfif(), app13, com]),
            jpeg([jfif(), jfxx, fakeJFIF, junkAPP0]), jpeg([jfif(thumbW: 2, thumbH: 1)]),
            jpeg([jfif(), icc, mpf, flashpix, iccNoNUL]), jpeg([jfif(), icc]),
            jpeg([jfif(), seg(0xE2, iccID + [1, 2, 0x42]), seg(0xE2, iccID + [2, 2, 0x43])]),   // dropped: not a profile
            jpeg([jfif()] + iccChunks(iccProfile(300), 3)),                                     // dropped: 3 chunks
            jpeg([jfif(), iccChunks(iccProfile(300), 2)[0]]),                                   // dropped: chunk 2 missing
            imageIOBaseline, imageIOProgressive,
            soi + jfif() + [0xFF] + exif + [0xFF, 0xFF] + body,                       // fills between segments
            soi + jfif() + [0xFF, 0xFF, 0xFF] + body,                                 // fills, nothing else
            soi + jfif() + dqt + sof() + dht + sos + scan + [0xFF] + eoi,             // a fill inside the scan
            soi + sof() + sos + [0x01, 0xFF, 0xFF, 0xFF, 0xD9],
            soi + jfif() + dqt + dri + sof(0xC2) + dht + sosDC + scan + com + sosDC + scan2 + eoi,
            soi + jfif() + dqt + dri + sof(0xC2) + dht + sosDC + scan + dht2 + sosDC + scan2 + sosDC + scan3 + eoi,
            soi + exif + jfif() + jfif() + body,                                      // late JFIF
            soi + jfif() + dqt + sof() + icc + dht + sos + scan + eoi,                // late ICC
            soi + jfif() + dqtTwo + dqtID2 + sof() + dhtTwo + sos + scan + eoi,
            soi + jfif() + dqtFour + sof() + dhtEight + sos + scan + eoi,             // the per-segment maximums
            soi + dqt + sof(0xC0) + dht + sos + scan + eoi,
            soi + dqt + sof(0xC2) + dht + sosDC + scan + eoi,
        ]
    }
}

final class MetadataScrubJPEGTests: XCTestCase {
    private typealias S = MetadataScrubJPEG

    /// Runs strip and returns the bytes, failing the test (not crashing) if it throws.
    private func stripped(_ bytes: [UInt8], file: StaticString = #filePath, line: UInt = #line) -> [UInt8]? {
        do { return [UInt8](try S.strip(Data(bytes))) } catch {
            XCTFail("strip threw \(error)", file: file, line: line)
            return nil
        }
    }

    /// Asserts strip throws exactly `expected`.
    private func assertThrows(_ bytes: [UInt8], _ expected: S.ScrubError, _ label: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try S.strip(Data(bytes)), label, file: file, line: line) { error in
            XCTAssertEqual(error as? S.ScrubError, expected, label, file: file, line: line)
        }
    }

    /// The (kind, marker, offset) triples check reports, for compact comparisons.
    private func found(_ bytes: [UInt8]) -> [String] {
        S.check(Data(bytes)).map { "\($0.kind.rawValue) \(String($0.marker, radix: 16)) @\($0.offset)" }
    }

    // M8: the stripper must never hand back its input. Exif and XMP live in APP1.
    func testStripRemovesAPP1AndNeverReturnsItsInput() {
        let input = J.jpeg([J.jfif(), J.exif, J.xmp])
        let golden = J.jpeg([J.jfif()])
        guard let out = stripped(input) else { return }
        XCTAssertEqual(out, golden, "byte-golden: SOI, JFIF, tables, frame, scan, EOI; both APP1 gone")
        XCTAssertNotEqual(out, input)
        XCTAssertFalse(out.count == input.count, "nothing was removed")

        // check on the unstripped file names both APP1 segments, by offset.
        let exifAt = 2 + J.jfif().count
        XCTAssertEqual(found(input), ["segment e1 @\(exifAt)", "segment e1 @\(exifAt + J.exif.count)"])
        XCTAssertEqual(found(out), [])

        // A Data slice whose indices do not start at 0 gives the same answer.
        let sliced = (Data([0xAA, 0xBB]) + Data(input)).dropFirst(2)
        XCTAssertEqual(try [UInt8](S.strip(sliced)), golden)
        XCTAssertEqual(S.check(sliced).count, 2)

        // APP13 (Photoshop IPTC) and COM go the same way.
        XCTAssertEqual(stripped(J.jpeg([J.jfif(), J.app13, J.com])), golden)
    }

    // M8, T3: anything the walk cannot fully parse throws; a length is never trusted past the end.
    func testMalformedOrTruncatedInputThrows() {
        let head = J.soi + J.jfif()
        let at = head.count   // offset of the segment after JFIF
        let cases: [(String, [UInt8], S.ScrubError)] = [
            ("empty", [], .notJPEG),
            ("one byte", [0xFF], .notJPEG),
            ("no SOI", [0x00, 0x01] + J.body, .notJPEG),
            ("SOI only", J.soi, .missingEOI),
            ("length 1", head + [0xFF, 0xE1, 0x00, 0x01] + J.body, .malformed(offset: at)),
            ("length 0", head + [0xFF, 0xDB, 0x00, 0x00] + J.body, .malformed(offset: at)),
            ("length past the end", head + [0xFF, 0xE1, 0x40, 0x00] + J.body, .truncated(offset: at)),
            ("length field cut", head + [0xFF, 0xE1, 0x00], .truncated(offset: at)),
            ("marker cut after FF", head + [0xFF], .truncated(offset: at)),
            ("cut inside a segment", Array(J.jpeg().prefix(at + 10)), .truncated(offset: at)),
            ("cut mid-scan", Array(J.jpeg().dropLast(4)), .missingEOI),
            ("cut on a scan FF", Array(J.jpeg().dropLast(1)), .missingEOI),
            ("no EOI", Array(J.jpeg().dropLast(2)), .missingEOI),
            ("no EOI in segment space", head + J.dqt, .missingEOI),
            ("no SOF before SOS", head + J.dqt + J.dht + J.sos + J.scan + J.eoi, .missingFrame),
            ("no SOF at all", head + J.dqt + J.eoi, .missingFrame),
            ("two SOF", head + J.dqt + J.sof() + J.sof(0xC2) + J.dht + J.sos + J.scan + J.eoi,
             .malformed(offset: at + J.dqt.count + J.sof().count)),
            ("frame but no scan", head + J.dqt + J.sof() + J.eoi, .malformed(offset: at + J.dqt.count + J.sof().count)),
            ("SOF length disagrees with Nf", head + J.seg(0xC0, [8, 0, 16, 0, 16, 2, 1, 0x11, 0]) + J.sos + J.scan + J.eoi,
             .malformed(offset: at)),
            ("SOS length disagrees with Ns", head + J.sof() + J.seg(0xDA, [2, 1, 0, 0, 63, 0]) + J.scan + J.eoi,
             .malformed(offset: at + J.sof().count)),
            ("DRI of the wrong length", head + J.seg(0xDD, [0, 4, 0]) + J.body, .malformed(offset: at)),
            ("RST outside a scan", head + [0xFF, 0xD0] + J.body, .malformed(offset: at)),
            ("FF 00 outside a scan", head + [0xFF, 0x00] + J.body, .malformed(offset: at)),
        ]
        for (label, bytes, expected) in cases {
            assertThrows(bytes, expected, label)
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.kind == .structure }, "\(label): check has no .structure")
        }
    }

    // T2: the walk ends at EOI. An image appended after it (an MPF preview, say) is rejected
    // whole, never walked into and never trimmed off.
    func testAppendedSecondImageAfterEOIIsRejected() {
        let first = J.jpeg()
        let appended = first + J.jpeg([J.jfif(), J.exif])
        assertThrows(appended, .trailingBytes(offset: first.count), "second image after EOI")
        XCTAssertEqual(found(appended), ["trailingBytes 0 @\(first.count)"])

        for tail: [UInt8] in [[0x00], [0xFF], J.eoi, [0xFF, 0xD8]] {
            assertThrows(first + tail, .trailingBytes(offset: first.count), "tail \(tail)")
            XCTAssertEqual(found(first + tail), ["trailingBytes 0 @\(first.count)"])
        }

        // check reports the segments it saw before EOI as well as the tail.
        let dirty = J.jpeg([J.jfif(), J.exif]) + [0x00]
        XCTAssertEqual(found(dirty), ["segment e1 @\(2 + J.jfif().count)", "trailingBytes 0 @\(dirty.count - 1)"])
    }

    // T2, M12: a second SOI before EOI is a second image. strip throws; it never drops the
    // marker and carries on walking.
    func testSecondSOIInSegmentSpaceIsRejected() {
        let head = J.soi + J.jfif()
        let early = head + J.soi + J.body
        assertThrows(early, .secondImage(offset: head.count), "SOI among the APP segments")
        XCTAssertEqual(found(early), ["secondImage d8 @\(head.count)"])

        // After a scan: FF D8 is not scan data, so it ends the scan and lands in segment space.
        let scanEnd = head + J.dqt + J.sof() + J.dht + J.sos + J.scan
        let late = scanEnd + J.soi + J.dqt + J.sof() + J.dht + J.sos + J.scan + J.eoi
        assertThrows(late, .secondImage(offset: scanEnd.count), "SOI after a scan")
        XCTAssertTrue(S.check(Data(late)).contains { $0.kind == .secondImage && $0.offset == scanEnd.count })

        // Behind a fill byte it is still a second SOI (offset is the FF right before D8).
        let filled = head + [0xFF] + J.soi + J.body
        assertThrows(filled, .secondImage(offset: head.count + 1), "SOI after a fill byte")
    }

    // T5, M12: APP0 is kept only as plain JFIF. JFXX (a thumbnail extension) and anything else
    // in APP0 is dropped by strip and flagged by check.
    func testAPP0WithoutJFIFIdentifierIsDropped() {
        let input = J.jpeg([J.jfif(), J.jfxx, J.fakeJFIF, J.junkAPP0])
        XCTAssertEqual(stripped(input), J.jpeg([J.jfif()]))
        var at = 2 + J.jfif().count
        let jfxxAt = at; at += J.jfxx.count
        let fakeAt = at; at += J.fakeJFIF.count
        XCTAssertEqual(found(input), ["thumbnail e0 @\(jfxxAt)", "segment e0 @\(fakeAt)", "segment e0 @\(at)"])

        // A file whose only APP0 is JFXX keeps no APP0 at all.
        XCTAssertEqual(stripped(J.jpeg([J.jfxx])), J.jpeg([]))
        XCTAssertEqual(found(J.jpeg([J.jfxx])), ["thumbnail e0 @2"])
    }

    // T12, M12: JFIF itself can carry an inline RGB thumbnail. Non-zero sizes, or any byte past
    // the 14-byte payload, and the segment goes.
    func testJFIFWithInlineThumbnailIsDropped() {
        for (label, app0, kind) in [("2x1 thumbnail", J.jfif(thumbW: 2, thumbH: 1), "thumbnail"),
                                    ("width only, no pixels", J.jfif(thumbW: 1, thumbH: 0), "thumbnail"),
                                    ("height only, no pixels", J.jfif(thumbW: 0, thumbH: 1), "thumbnail"),
                                    ("sizes 0 but extra bytes", J.jfif(extra: [0x7F, 0x7F, 0x7F]), "segment")] {
            let input = J.jpeg([app0])
            XCTAssertEqual(stripped(input), J.jpeg([]), label)
            XCTAssertEqual(found(input), ["\(kind) e0 @2"], label)
        }
        // The plain JFIF segment is length 16 and passes.
        XCTAssertEqual(J.jfif().count, 18)
        XCTAssertEqual(found(J.jpeg([J.jfif()])), [])
    }

    // T5: APP2 is kept only with the ICC_PROFILE\0 identifier. MPF (which points at appended
    // images) and FlashPix go.
    func testAPP2WithoutICCIdentifierIsDropped() {
        let input = J.jpeg([J.jfif(), J.icc, J.mpf, J.flashpix, J.iccNoNUL])
        XCTAssertEqual(stripped(input), J.jpeg([J.jfif(), J.icc]))
        var at = 2 + J.jfif().count + J.icc.count
        let mpfAt = at; at += J.mpf.count
        let fpxAt = at; at += J.flashpix.count
        XCTAssertEqual(found(input), ["segment e2 @\(mpfAt)", "segment e2 @\(fpxAt)", "segment e2 @\(at)"])
        XCTAssertEqual(found(J.jpeg([J.jfif(), J.icc])), [], "ICC is allowed")
    }

    // T7: fill bytes (extra FFs before a marker code) advance one byte at a time, in segment
    // space and inside a scan. An odd count is the case a two-byte step gets wrong.
    func testFillBytesBeforeAMarkerAdvanceOneByte() {
        let input = J.soi + J.jfif() + [0xFF] + J.exif + [0xFF, 0xFF, 0xFF] + J.dqt + J.sof() + J.dht + J.sos
            + J.scan + [0xFF] + J.eoi                     // the scan ends FF FF D9
        // Fill bytes in segment space are padding and are not copied. The FF just before EOI
        // belongs to the scan's bytes (the scan ends at the FF that starts a marker).
        let golden = J.soi + J.jfif() + J.dqt + J.sof() + J.dht + J.sos + J.scan + [0xFF] + J.eoi
        XCTAssertEqual(stripped(input), golden)
        let fill1 = 2 + J.jfif().count, fill2 = fill1 + 1 + J.exif.count
        XCTAssertEqual(found(input), ["structure ff @\(fill1)", "segment e1 @\(fill1 + 1)", "structure ff @\(fill2)"],
                       "APP1 found behind one fill byte; both fill runs flagged")
        XCTAssertEqual(found(golden), [])

        // FF FF D9 straight after a scan header's data ends the file cleanly.
        XCTAssertNotNil(stripped(J.soi + J.sof() + J.sos + [0x01, 0xFF, 0xFF, 0xD9]))
        // Three fills inside a scan.
        XCTAssertNotNil(stripped(J.soi + J.sof() + J.sos + [0x01, 0xFF, 0xFF, 0xFF, 0xD9]))
    }

    // T7: in segment space the byte after a segment must be FF. Anything else is not a marker.
    func testNonFFByteWhereAMarkerBelongsThrows() {
        assertThrows(J.soi + [0x00] + J.body, .malformed(offset: 2), "SOI 00 DB")
        assertThrows(J.soi + [0xDB] + J.body, .malformed(offset: 2), "SOI DB, no FF")
        let head = J.soi + J.jfif()
        assertThrows(head + [0x12] + J.body, .malformed(offset: head.count), "stray byte after APP0")
        XCTAssertTrue(S.check(Data(J.soi + [0x00] + J.body)).contains { $0.kind == .structure && $0.offset == 2 })
    }

    // Review finding (multi-scan rejected in an earlier attempt): a progressive file with tables
    // and segments between scans round-trips, minus only the dropped segments.
    func testMultiScanFileRoundTrips() {
        func progressive(_ between: [UInt8]) -> [UInt8] {
            J.soi + J.jfif() + J.dqt + J.dri + J.sof(0xC2) + J.dht + J.sosDC + J.scan
                + J.dht2 + J.sosDC + J.scan2 + between + J.sosDC + J.scan3 + J.eoi
        }
        let input = progressive(J.com + J.exif)
        let golden = progressive([])
        XCTAssertEqual(stripped(input), golden)
        XCTAssertEqual(found(golden), [])
        XCTAssertEqual(found(input).count, 2)
        // Stripping is idempotent: a clean file comes back byte-identical.
        XCTAssertEqual(stripped(golden), golden)
        XCTAssertEqual(stripped(J.jpeg([J.jfif(), J.icc])), J.jpeg([J.jfif(), J.icc]))
    }

    // Rule 14: the marker lists are allowlists. A marker not on them throws; nothing defaults to
    // keep (or to drop).
    func testUnknownMarkersThrowNeverKeep() {
        let head = J.soi + J.jfif()
        // TEM, reserved, JPG, DAC, DNL, DHP, EXP, JPGn, and every frame type ImageIO never writes
        // (only baseline C0 and progressive C2 are on the list).
        let unknown: [UInt8] = [0x01, 0x02, 0x4F, 0xBF, 0xC8, 0xCC, 0xDC, 0xDE, 0xDF, 0xF0, 0xF7, 0xFD,
                                0xC1, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]
        for m in unknown {
            let bytes = head + J.seg(m, [0, 0]) + J.body
            assertThrows(bytes, .unsupportedMarker(m, offset: head.count), "marker \(m)")
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.marker == m && $0.offset == head.count }, "check misses \(m)")
            XCTAssertFalse(S.check(Data(bytes)).isEmpty)
        }
        // Between two scans as well.
        let firstScan = head + J.dqt + J.sof(0xC2) + J.dht + J.sosDC + J.scan
        let between = firstScan + J.seg(0xDC, [0, 1]) + J.sosDC + J.scan2 + J.eoi
        assertThrows(between, .unsupportedMarker(0xDC, offset: firstScan.count), "DNL between scans")
    }

    // Rule 16, in two parts. First, for every fixture strip accepts, its output passes check.
    // Second, the internal overload strip(_:verifiedBy:) runs the checker it is handed on its own
    // output and throws when that checker objects. The second part proves the overload calls its
    // checker; it does not prove the public strip(_:) passes `check` as that checker (that is the
    // one-line forward in the source, and the first part covers its result).
    func testStripOutputAlwaysPassesCheck() {
        for (n, bytes) in J.wellFormed.enumerated() {
            guard let out = stripped(bytes) else { continue }
            XCTAssertEqual(S.check(Data(out)), [], "fixture \(n)")
        }

        // Part two: the overload calls the checker it is handed. One that always objects makes it throw.
        let objector: (Data) -> [S.Violation] = { _ in [S.Violation(kind: .segment, marker: 0xE1, offset: 7)] }
        XCTAssertThrowsError(try S.strip(Data(J.jpeg()), verifiedBy: objector)) { error in
            XCTAssertEqual(error as? S.ScrubError, .malformed(offset: 7))
        }
    }

    // Review fix: a kept table segment is parsed table by table, so its payload cannot carry
    // anything but tables. DQT: Pq 0 only, Tq 0 to 3, 64 non-zero bytes each. DHT: Tc 0 or 1,
    // Th 0 to 3, 16 counts, then exactly that many symbols (at most 256). Both must use up the
    // length exactly.
    func testTablePayloadsAreValidated() {
        let head = J.soi + J.jfif()
        let at = head.count
        let q64 = [UInt8](repeating: 1, count: 64)
        let counts1 = [UInt8]([1]) + [UInt8](repeating: 0, count: 15)   // one symbol
        let bad: [(String, [UInt8])] = [
            ("DQT empty", J.seg(0xDB, [])),
            ("DQT Pq 2", J.seg(0xDB, [0x20] + q64)),
            ("DQT Tq 4", J.seg(0xDB, [0x04] + q64)),
            ("DQT table cut short", J.seg(0xDB, [0x00] + q64.dropLast())),
            ("DQT 16-bit table given 64 bytes", J.seg(0xDB, [0x10] + q64)),
            ("DQT text after the table", J.seg(0xDB, [0x00] + q64 + J.ascii("secret"))),
            ("DHT empty", J.seg(0xC4, [])),
            ("DHT Tc 2", J.seg(0xC4, [0x20] + counts1 + [0])),
            ("DHT Th 4", J.seg(0xC4, [0x04] + counts1 + [0])),
            ("DHT counts cut short", J.seg(0xC4, [0x00, 1, 0, 0])),
            ("DHT symbols missing", J.seg(0xC4, [0x00, 3] + [UInt8](repeating: 0, count: 15) + [0])),
            ("DHT text after the symbols", J.seg(0xC4, [0x00] + counts1 + [0] + J.ascii("secret"))),
            ("DHT more than 256 symbols", J.seg(0xC4, [0x00, 255, 45] + [UInt8](repeating: 0, count: 14)
                                                     + [UInt8](repeating: 7, count: 300))),
        ]
        for (label, segment) in bad {
            let bytes = head + segment + J.body
            assertThrows(bytes, .malformed(offset: at), label)
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.kind == .structure && $0.offset == at }, label)
        }
        // Valid shapes still pass, kept byte for byte: two tables per segment, then a third id.
        let good = J.soi + J.jfif() + J.dqtTwo + J.dqtID2 + J.sof() + J.dhtTwo + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(good), good)
        XCTAssertEqual(found(good), [])
    }

    // Review fix: position and count rules. The one JFIF APP0 kept is the one straight after SOI;
    // any later or second APP0 goes. An ICC APP2 is kept only before the frame header, and only
    // with its sequence number and count (1 <= sequence <= count); the set rules are tested in
    // testICCChunksMustFormExactlyOneProfile.
    func testJFIFOnlyRightAfterSOIAndICCOnlyBeforeFrame() {
        // JFIF after another segment: dropped, flagged as a plain segment.
        let late = J.soi + J.exif + J.jfif() + J.body
        XCTAssertEqual(stripped(late), J.soi + J.body)
        XCTAssertEqual(found(late), ["segment e1 @2", "segment e0 @\(2 + J.exif.count)"])

        // A second JFIF: the first stays, the second goes.
        let twice = J.soi + J.jfif() + J.jfif() + J.body
        XCTAssertEqual(stripped(twice), J.jpeg([J.jfif()]))
        XCTAssertEqual(found(twice), ["segment e0 @\(2 + J.jfif().count)"])

        // Behind a fill byte it is no longer straight after SOI.
        let filled = J.soi + [0xFF] + J.jfif() + J.body
        XCTAssertEqual(stripped(filled), J.soi + J.body)
        XCTAssertEqual(found(filled), ["structure ff @2", "segment e0 @3"])

        // ICC after the frame header: dropped.
        let iccLateAt = 2 + J.jfif().count + J.dqt.count + J.sof().count
        let iccLate = J.soi + J.jfif() + J.dqt + J.sof() + J.icc + J.dht + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(iccLate), J.soi + J.jfif() + J.dqt + J.sof() + J.dht + J.sos + J.scan + J.eoi)
        XCTAssertEqual(found(iccLate), ["segment e2 @\(iccLateAt)"])

        // ICC segments missing or misusing the sequence and count bytes: dropped.
        let id = J.ascii("ICC_PROFILE") + [0]
        for (label, app2) in [("identifier only", J.seg(0xE2, id)),
                              ("sequence but no count", J.seg(0xE2, id + [1])),
                              ("sequence 0", J.seg(0xE2, id + [0, 1, 0x42])),
                              ("sequence past count", J.seg(0xE2, id + [2, 1, 0x42]))] {
            let bytes = J.jpeg([J.jfif(), app2])
            XCTAssertEqual(stripped(bytes), J.jpeg([J.jfif()]), label)
            XCTAssertEqual(found(bytes), ["segment e2 @\(2 + J.jfif().count)"], label)
        }
        // A profile split over two chunks is dropped as a set (maxICCChunks is 1).
        let chunks = J.jpeg([J.jfif()] + J.iccChunks(J.iccProfile(200), 2))
        XCTAssertEqual(stripped(chunks), J.jpeg([J.jfif()]))
        XCTAssertEqual(found(chunks).count, 2)
    }

    // Review fix: three header guards that no other test pinned. Each case passes every other
    // check, so only its own guard can catch it.
    func testScanBeforeFrameAndComponentCountBoundsThrow() {
        // SOS before the frame, with a frame after the scan: the order is wrong even though a
        // frame and a scan are both present by EOI.
        assertThrows(J.soi + J.sos + J.scan + J.sof() + J.eoi, .missingFrame, "SOS before SOF0")
        // SOS with Ns 0 (length 6 = 6 + 2 * 0, so the length agrees).
        assertThrows(J.soi + J.sof() + J.seg(0xDA, [0, 0, 63, 0]) + J.scan + J.eoi,
                     .malformed(offset: 2 + J.sof().count), "SOS Ns 0")
        // SOS with Ns 5 (length 16 = 6 + 2 * 5).
        assertThrows(J.soi + J.sof() + J.seg(0xDA, [5] + [UInt8](repeating: 0x11, count: 10) + [0, 63, 0]) + J.scan + J.eoi,
                     .malformed(offset: 2 + J.sof().count), "SOS Ns 5")
        // SOF with Nf 0 (length 8 = 8 + 3 * 0).
        assertThrows(J.soi + J.seg(0xC0, [8, 0, 16, 0, 16, 0]) + J.sos + J.scan + J.eoi,
                     .malformed(offset: 2), "SOF Nf 0")
    }

    // Pre-push review: within one segment a table id may appear once, which caps DQT at 4 tables
    // and DHT at 8. Without it one DQT could hold about a thousand 64-byte "tables".
    func testRepeatedTableIdInOneSegmentThrows() {
        let head = J.soi + J.jfif()
        let at = head.count
        let q = [UInt8](repeating: 1, count: 64)
        let h = [UInt8]([1]) + [UInt8](repeating: 0, count: 15) + [0x00]   // counts then one symbol
        let bad: [(String, [UInt8])] = [
            ("DQT Tq 0 twice", J.seg(0xDB, [0x00] + q + [0x00] + q)),
            ("DQT Tq 1 as 8-bit then 16-bit", J.seg(0xDB, [0x01] + q + [0x11] + q + q)),
            ("DQT five tables", J.seg(0xDB, [0x00, 0x01, 0x02, 0x03, 0x00].flatMap { [$0] + q })),
            ("DHT (0,0) twice", J.seg(0xC4, [0x00] + h + [0x00] + h)),
            ("DHT (1,3) twice", J.seg(0xC4, [0x13] + h + [0x02] + h + [0x13] + h)),
        ]
        for (label, segment) in bad {
            assertThrows(head + segment + J.body, .malformed(offset: at), label)
        }
        // A DHT pair may be defined again after a scan (progressive files redefine DHT between
        // scans), and the per-segment maximums pass. File-wide limits: testTableTotalsAreBounded.
        let redefined = J.soi + J.jfif() + J.dqt + J.sof(0xC2) + J.dht + J.sosDC + J.scan + J.dht + J.sosDC + J.scan2 + J.eoi
        XCTAssertEqual(stripped(redefined), redefined)
        let maximums = J.soi + J.jfif() + J.dqtFour + J.sof() + J.dhtEight + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(maximums), maximums)
    }

    // Pre-push review: check flags fill bytes between segments, because strip removes them.
    // So check(x) == [] means strip(x) == x, over every fixture strip accepts and its output.
    func testCleanCheckMeansStripChangesNothing() {
        let filled = J.soi + J.jfif() + [0xFF, 0xFF, 0xFF] + J.body
        XCTAssertEqual(found(filled), ["structure ff @\(2 + J.jfif().count)"])
        XCTAssertEqual(stripped(filled), J.jpeg())

        var clean = 0
        for (n, bytes) in J.wellFormed.enumerated() {
            guard let out = stripped(bytes) else { continue }
            for (label, x) in [("fixture \(n)", bytes), ("fixture \(n) stripped", out)] where S.check(Data(x)).isEmpty {
                clean += 1
                XCTAssertEqual(stripped(x), x, "\(label): check said clean but strip changed it")
            }
        }
        XCTAssertGreaterThan(clean, J.wellFormed.count, "too few clean files: the loop proved little")
    }

    // Bot review of 9428845, finding 1: the per-segment id limit bounded nothing overall, so
    // 1000 DQT segments of ASCII passed check. Now each DQT id is defined once per file (at most
    // 4 tables), each DHT pair at most once per run, and at most maxDHTTables DHT tables per file.
    func testTableTotalsAreBounded() {
        let head = J.soi + J.jfif()
        let token = [UInt8](J.ascii(String(repeating: "SECRET-TOKEN-", count: 5)).prefix(64))
        func dqtSeg(_ id: UInt8) -> [UInt8] { J.seg(0xDB, [id] + token) }
        func dhtSeg(_ tcth: UInt8) -> [UInt8] { J.seg(0xC4, [tcth, 1] + [UInt8](repeating: 0, count: 15) + [0x00]) }
        let tail = J.sof() + J.dht + J.sos + J.scan + J.eoi

        // The bot's probe: 1000 DQT segments before the frame. The fifth reuses an id and throws.
        let many = head + (0..<1000).flatMap { dqtSeg(UInt8($0 % 4)) } + tail
        let fifth = head.count + 4 * dqtSeg(0).count
        assertThrows(many, .malformed(offset: fifth), "1000 DQT segments")
        XCTAssertTrue(S.check(Data(many)).contains { $0.kind == .structure && $0.offset == fifth })
        // Four DQT segments, one per id, are the most allowed.
        let four = head + (0..<4).flatMap { dqtSeg(UInt8($0)) } + tail
        XCTAssertEqual(stripped(four), four)
        XCTAssertEqual(found(four), [])
        // An id defined again in a later segment throws, before or after the frame.
        assertThrows(head + J.dqt + J.dqt + tail, .malformed(offset: head.count + J.dqt.count), "DQT id 0 twice")
        let afterFrame = head + J.dqt + J.sof() + J.dqt + J.dht + J.sos + J.scan + J.eoi
        assertThrows(afterFrame, .malformed(offset: head.count + J.dqt.count + J.sof().count), "DQT id 0 again after SOF")
        let betweenScans = head + J.dqt + J.sof(0xC2) + J.dht + J.sosDC + J.scan + J.dqt + J.sosDC + J.scan2 + J.eoi
        assertThrows(betweenScans, .malformed(offset: head.count + J.dqt.count + J.sof().count + J.dht.count
                                                  + J.sos.count + J.scan.count), "DQT id 0 again between scans")

        // DHT: the same pair twice in one run (no scan between) throws, across segments too.
        let body = J.dqt + J.sof()
        assertThrows(head + body + J.dht + J.dht + J.sos + J.scan + J.eoi,
                     .malformed(offset: head.count + body.count + J.dht.count), "DHT (0,0) twice before a scan")
        assertThrows(head + body + J.dhtEight + J.dht + J.sos + J.scan + J.eoi,
                     .malformed(offset: head.count + body.count + J.dhtEight.count), "a ninth DHT table in one run")
        let repeatedRun = head + body + J.dht + J.sos + J.scan + J.dht2 + J.dht2 + J.sos + J.scan2 + J.eoi
        assertThrows(repeatedRun, .malformed(offset: head.count + body.count + J.dht.count + J.sos.count
                                                  + J.scan.count + J.dht2.count), "DHT (1,0) twice between scans")

        // DHT per file: one table before each of 12 scans passes; a 13th table throws.
        func scans(_ n: Int) -> [UInt8] {
            head + J.dqt + J.sof(0xC2) + (0..<n).flatMap { _ in J.dht + J.sosDC + J.scan } + J.eoi
        }
        XCTAssertEqual(S.maxDHTTables, 12)
        XCTAssertEqual(stripped(scans(12)), scans(12))
        XCTAssertEqual(found(scans(12)), [])
        let thirteenth = head.count + J.dqt.count + J.sof().count + 12 * (J.dht.count + J.sos.count + J.scan.count)
        assertThrows(scans(13), .malformed(offset: thirteenth), "13 DHT tables in one file")
        // The bound counts tables, not segments: eight then four tables is 12, one more throws.
        let wide = head + J.dqt + J.sof(0xC2) + J.dhtEight + J.sosDC + J.scan
            + J.seg(0xC4, [0x00, 0x01, 0x10, 0x11].flatMap { [$0, 1] + [UInt8](repeating: 0, count: 15) + [0x00] })
            + J.sosDC + J.scan2
        XCTAssertNotNil(stripped(wide + J.eoi))
        assertThrows(wide + dhtSeg(0x00) + J.sos + J.scan3 + J.eoi, .malformed(offset: wide.count), "12 + 1 DHT tables")

        // What ImageIO writes passes untouched apart from its APP1 and APP13.
        for (label, file) in [("baseline", J.imageIOBaseline), ("progressive", J.imageIOProgressive)] {
            XCTAssertEqual(found(file).count, 2, label)
            guard let out = stripped(file) else { continue }
            XCTAssertEqual(found(out), [], label)
            XCTAssertEqual(out.count, file.count - J.exif.count - J.app13.count, label)
        }
    }

    // Bot review of 9428845, finding 2: DQT tables are 8-bit only (Pq 0), and a quantizer value
    // of 0 is invalid. A 16-bit table doubled the free bytes and ImageIO never writes one.
    func testDQTIs8BitOnlyWithNoZeroQuantizer() {
        let head = J.soi + J.jfif()
        let at = head.count
        let q = [UInt8](repeating: 1, count: 64)
        var zeroFirst = q; zeroFirst[0] = 0
        var zeroLast = q; zeroLast[63] = 0
        let bad: [(String, [UInt8])] = [
            ("Pq 1, a full 128-byte table", J.seg(0xDB, [0x10] + [UInt8](repeating: 1, count: 128))),
            ("Pq 1 after a valid 8-bit table", J.seg(0xDB, [0x00] + q + [0x11] + [UInt8](repeating: 1, count: 128))),
            ("first value 0", J.seg(0xDB, [0x00] + zeroFirst)),
            ("last value 0", J.seg(0xDB, [0x00] + zeroLast)),
            ("0 in the second table", J.seg(0xDB, [0x00] + q + [0x01] + zeroLast)),
            ("all zeros", J.seg(0xDB, [0x00] + [UInt8](repeating: 0, count: 64))),
        ]
        for (label, segment) in bad {
            let bytes = head + segment + J.sof() + J.dht + J.sos + J.scan + J.eoi
            assertThrows(bytes, .malformed(offset: at), label)
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.kind == .structure && $0.offset == at }, label)
        }
        // 255 everywhere is a valid table.
        let max = head + J.seg(0xDB, [0x00] + [UInt8](repeating: 255, count: 64)) + J.sof() + J.dht + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(max), max)
    }

    // Bot review of 9428845, finding 3: ICC chunks are kept only when together they form exactly
    // one profile. Otherwise every ICC chunk is dropped by strip and flagged by check, and the
    // output (no ICC at all) is clean.
    func testICCChunksMustFormExactlyOneProfile() {
        let id = J.iccID
        let p300 = J.iccProfile(300)
        let three = J.iccChunks(p300, 3)
        func chunk(_ seq: UInt8, _ count: UInt8, _ body: [UInt8]) -> [UInt8] { J.seg(0xE2, id + [seq, count] + body) }
        let part = Array(p300.prefix(150)), rest = Array(p300.suffix(150))
        let bad: [(String, [[UInt8]])] = [
            ("count differs between chunks", [chunk(1, 2, part), chunk(2, 3, rest)]),
            ("sequence 1 twice", [chunk(1, 2, part), chunk(1, 2, rest)]),
            ("a whole profile twice", [J.icc, J.icc]),
            ("gap: 1 and 3 of 3", [three[0], three[2]]),
            ("last chunk missing", [chunk(1, 2, part)]),
            ("out of order", [three[1], three[0], three[2]]),
            ("an extra chunk: 3 of 3 twice", three + [three[2]]),
            ("a valid profile in 2 chunks", J.iccChunks(p300, 2)),
            ("a valid profile in 3 chunks", three),
            ("a 2-chunk profile under 8192 bytes", J.iccChunks(J.iccProfile(4508), 2)),
            ("8193 bytes in one chunk", [chunk(1, 1, J.iccProfile(8193))]),
            ("one chunk that says 1 of 2", [chunk(1, 2, J.iccProfile(200))]),
            ("declared size one too big", [chunk(1, 1, J.iccProfile(200, declared: 201))]),
            ("declared size one too small", [chunk(1, 1, J.iccProfile(200, declared: 199))]),
            ("declared size matches only the first chunk", [chunk(1, 2, J.iccProfile(150)), chunk(2, 2, rest)]),
            ("shorter than the 128-byte header", [chunk(1, 1, J.iccProfile(100))]),
            ("no acsp signature", [chunk(1, 1, J.iccProfile(200, signature: "XXXX"))]),
            ("the bot's probe: an ASCII token", [chunk(1, 1, J.ascii("SECRET-TOKEN"))]),
        ]
        for (label, chunks) in bad {
            let bytes = J.jpeg([J.jfif()] + chunks)
            XCTAssertEqual(stripped(bytes), J.jpeg([J.jfif()]), label)
            var at = 2 + J.jfif().count
            var expected: [String] = []
            for c in chunks {
                expected.append("segment e2 @\(at)")
                at += c.count
            }
            XCTAssertEqual(found(bytes), expected, label)
            XCTAssertEqual(found(J.jpeg([J.jfif()])), [], label)
        }

        // Kept byte for byte: one chunk of 132 bytes, of 4508 (the gray profile ImageIO writes),
        // and of exactly 8192.
        XCTAssertEqual(S.maxICCChunks, 1)
        XCTAssertEqual(S.maxICCProfileBytes, 8192)
        for (label, chunks) in [("132 bytes", [J.icc]), ("4508 bytes", [chunk(1, 1, J.iccProfile(4508))]),
                                ("8192 bytes", [chunk(1, 1, J.iccProfile(8192))])] {
            let bytes = J.jpeg([J.jfif()] + chunks)
            XCTAssertEqual(stripped(bytes), bytes, label)
            XCTAssertEqual(found(bytes), [], label)
        }
        // A good profile beside a chunk that fails on its own (sequence 0): only that one goes,
        // and what is left is still one profile.
        let mixed = J.jpeg([J.jfif(), J.icc, chunk(0, 1, [0x42])])
        XCTAssertEqual(stripped(mixed), J.jpeg([J.jfif(), J.icc]))
        XCTAssertEqual(found(mixed), ["segment e2 @\(2 + J.jfif().count + J.icc.count)"])
        // A kept profile between two dropped segments survives strip.
        let between = J.jpeg([J.jfif(), J.exif, J.icc, J.com])
        XCTAssertEqual(stripped(between), J.jpeg([J.jfif(), J.icc]))
        // Check text carries no profile bytes.
        for v in S.check(Data(J.jpeg([J.jfif(), chunk(1, 1, J.ascii("SECRET-TOKEN"))]))) {
            XCTAssertFalse(v.description.contains("SECRET"))
        }
    }

    // CHE-183 / CHE-200: the redact lane's strip drops every ICC APP2, even the one whole profile
    // plain `strip` keeps, so its output can go straight to `JPEGScanVerifier.verify` (which refuses
    // APP2). Everything plain strip drops is still dropped; everything else is copied unchanged.
    func testStripDroppingICCDropsTheKeptProfileAndNothingElse() throws {
        func chunk(_ seq: UInt8, _ count: UInt8, _ body: [UInt8]) -> [UInt8] { J.seg(0xE2, J.iccID + [seq, count] + body) }
        let cases: [(String, [[UInt8]])] = [
            ("132-byte profile", [J.icc]),
            ("4508-byte profile (gray)", [chunk(1, 1, J.iccProfile(4508))]),
            ("8192-byte profile", [chunk(1, 1, J.iccProfile(8192))]),
            ("profile between Exif and COM", [J.exif, J.icc, J.com]),
            ("profile beside a bad chunk", [J.icc, chunk(0, 1, [0x42])]),
            ("profile in 3 chunks (already dropped)", J.iccChunks(J.iccProfile(300), 3)),
            ("MPF and FlashPix APP2", [J.mpf, J.flashpix]),
            ("no APP2 at all", [J.exif, J.xmp]),
        ]
        for (label, segments) in cases {
            let bytes = J.jpeg([J.jfif()] + segments)
            let out = [UInt8](try S.strip(Data(bytes), keepingICC: false))
            XCTAssertEqual(out, J.jpeg([J.jfif()]), label)
            XCTAssertEqual(S.check(Data(out)), [], label)
            XCTAssertNil(Data(out).range(of: Data(J.iccID)), label)
            // Idempotent, and plain strip leaves the output alone.
            XCTAssertEqual([UInt8](try S.strip(Data(out), keepingICC: false)), out, label)
            XCTAssertEqual(stripped(out), out, label)
        }
        // keepingICC: true is plain strip.
        let kept = J.jpeg([J.jfif(), J.icc])
        XCTAssertEqual([UInt8](try S.strip(Data(kept), keepingICC: true)), kept)
        XCTAssertEqual([UInt8](try S.strip(Data(kept))), kept)
        // It throws on what plain strip throws on.
        XCTAssertThrowsError(try S.strip(Data(J.jpeg([J.jfif()]) + [0x00]), keepingICC: false))
        XCTAssertThrowsError(try S.strip(Data([0x89, 0x50, 0x4E, 0x47]), keepingICC: false))
    }

    // CHE-416: check(keepingICC: false) is the check for strip(keepingICC: false)'s output. The
    // one whole profile plain check accepts is a .segment at its APP2; anything else is judged as
    // plain check judges it, and keepingICC: true is plain check.
    func testCheckRefusingICCReportsTheKeptProfile() {
        let withICC = J.jpeg([J.jfif(), J.icc])
        let at = J.soi.count + J.jfif().count
        XCTAssertEqual(S.check(Data(withICC)), [])
        XCTAssertEqual(S.check(Data(withICC), keepingICC: true), [])
        XCTAssertEqual(S.check(Data(withICC), keepingICC: false), [S.Violation(kind: .segment, marker: 0xE2, offset: at)])
        for bytes in [J.jpeg([J.jfif()]), J.jpeg([J.jfif(), J.exif]), Array(J.jpeg([J.jfif()]).dropLast(2))] {
            XCTAssertEqual(S.check(Data(bytes), keepingICC: false), S.check(Data(bytes)))
        }
    }

    // Review of 05c1441, item 1: at most one DRI per file. ImageIO writes one; each extra DRI is
    // two free bytes, with no limit before.
    func testSecondRestartIntervalThrows() {
        let head = J.soi + J.jfif()
        let tail = J.dqt + J.sof() + J.dht + J.sos + J.scan + J.eoi
        assertThrows(head + J.dri + J.dri + tail, .malformed(offset: head.count + J.dri.count), "two DRI in a row")
        let many = head + (0..<500).flatMap { n in J.seg(0xDD, [0x53, UInt8(65 + n % 26)]) } + tail
        assertThrows(many, .malformed(offset: head.count + J.dri.count), "500 DRI")
        XCTAssertTrue(S.check(Data(many)).contains { $0.kind == .structure && $0.offset == head.count + J.dri.count })
        let firstScan = head + J.dri + J.dqt + J.sof(0xC2) + J.dht + J.sosDC + J.scan
        assertThrows(firstScan + J.dri + J.sosDC + J.scan2 + J.eoi, .malformed(offset: firstScan.count), "DRI again between scans")
        // One DRI anywhere before a scan is fine.
        let one = head + J.dqt + J.sof() + J.dht + J.dri + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(one), one)
    }

    // Review of 05c1441, item 2: at most maxScans scans, and every scan header field in range.
    func testScanCountAndScanHeaderAreBounded() {
        let head = J.soi + J.jfif() + J.dqt + J.sof(0xC2) + J.dht
        XCTAssertEqual(S.maxScans, 16)
        func scans(_ n: Int) -> [UInt8] { head + (0..<n).flatMap { _ in J.sosDC + J.scan } + J.eoi }
        XCTAssertEqual(stripped(scans(16)), scans(16))
        XCTAssertEqual(found(scans(16)), [])
        let seventeenth = head.count + 16 * (J.sos.count + J.scan.count)
        assertThrows(scans(17), .malformed(offset: seventeenth), "17 scans")
        assertThrows(scans(1000), .malformed(offset: seventeenth), "1000 scans")

        // Header fields, one bad value each, against a 2-component frame (ids 1 and 2).
        let frame = J.seg(0xC2, [8, 0, 16, 0, 16, 2, 1, 0x11, 0, 2, 0x11, 1])
        let at = 2 + J.dqt.count + frame.count + J.dht.count
        func sos(_ fields: [UInt8]) -> [UInt8] { J.seg(0xDA, fields) }
        let bad: [(String, [UInt8])] = [
            ("selector names no frame component", sos([1, 3, 0x00, 0, 63, 0])),
            ("selector twice in one scan", sos([2, 1, 0x00, 1, 0x00, 0, 0, 0])),
            ("Td 4", sos([1, 1, 0x40, 0, 63, 0])),
            ("Ta 4", sos([1, 1, 0x04, 0, 63, 0])),
            ("Ss > Se", sos([1, 1, 0x00, 6, 5, 0])),
            ("Se 64", sos([1, 1, 0x00, 1, 64, 0])),
            ("Ah 14", sos([1, 1, 0x00, 1, 5, 0xE0])),
            ("Al 14", sos([1, 1, 0x00, 1, 5, 0x0E])),
        ]
        for (label, header) in bad {
            let bytes = J.soi + J.dqt + frame + J.dht + header + J.scan + J.eoi
            assertThrows(bytes, .malformed(offset: at), label)
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.kind == .structure && $0.offset == at }, label)
        }
        // Edge values pass: an AC scan with Td/Ta 3, Ss = Se = 63, Ah 13 and Al 12 (one component,
        // since CHE-425); and a DC scan of both components.
        for header in [sos([1, 2, 0x33, 63, 63, 0xDC]), sos([2, 2, 0x00, 1, 0x11, 0, 0, 0x01])] {
            let bytes = J.soi + J.dqt + frame + J.dht + header + J.scan + J.eoi
            XCTAssertEqual(stripped(bytes), bytes)
        }
    }

    // CHE-425: scan headers are checked against the frame type, as T.81 and libjpeg's decoder
    // read them, not only range-checked. Baseline (SOF0): Ss 0, Se 63, Ah = Al = 0. Progressive
    // (SOF2): a DC scan (Ss 0) has Se 0; an AC scan (Ss 1 to 63) has Ss <= Se and one component;
    // a refinement scan (Ah not 0) has Al = Ah - 1; Ah and Al at most 13.
    func testScanHeaderMatchesTheFrameType() {
        func sos(_ fields: [UInt8]) -> [UInt8] { J.seg(0xDA, fields) }
        func file(_ frameMarker: UInt8, _ header: [UInt8]) -> [UInt8] {
            J.soi + J.dqt + J.seg(frameMarker, [8, 0, 16, 0, 16, 2, 1, 0x11, 0, 2, 0x11, 1]) + J.dht + header + J.scan + J.eoi
        }
        let at = 2 + J.dqt.count + 16 + J.dht.count   // the SOS; the 2-component frame segment is 16 bytes
        let refused: [(String, UInt8, [UInt8])] = [
            ("baseline: 2 components, Ss = Se = 63, Ah = Al = 13 (CHE-425 probe)", 0xC0, sos([2, 1, 0x33, 2, 0x33, 63, 63, 0xDD])),
            ("baseline: Ss 1", 0xC0, sos([1, 1, 0x00, 1, 63, 0])),
            ("baseline: Se 62", 0xC0, sos([1, 1, 0x00, 0, 62, 0])),
            ("baseline: Se 0", 0xC0, sos([1, 1, 0x00, 0, 0, 0])),
            ("baseline: Ah 1", 0xC0, sos([1, 1, 0x00, 0, 63, 0x10])),
            ("baseline: Al 1", 0xC0, sos([1, 1, 0x00, 0, 63, 0x01])),
            ("progressive DC scan: Se 63", 0xC2, sos([1, 1, 0x00, 0, 63, 0])),
            ("progressive DC scan: Se 1", 0xC2, sos([2, 1, 0x00, 2, 0x00, 0, 1, 0])),
            ("progressive AC scan: 2 components", 0xC2, sos([2, 1, 0x00, 2, 0x00, 1, 5, 0])),
            ("progressive AC scan: Ss > Se", 0xC2, sos([1, 1, 0x00, 6, 5, 0])),
            ("progressive refinement: Al not Ah - 1", 0xC2, sos([1, 1, 0x00, 1, 5, 0x20])),
            ("progressive refinement: Ah 14", 0xC2, sos([1, 1, 0x00, 1, 5, 0xED])),
            ("progressive: Al 14", 0xC2, sos([1, 1, 0x00, 0, 0, 0x0E])),
        ]
        for (label, marker, header) in refused {
            let bytes = file(marker, header)
            assertThrows(bytes, .malformed(offset: at), label)
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.kind == .structure && $0.offset == at }, label)
        }
        let accepted: [(String, UInt8, [UInt8])] = [
            ("baseline: both components", 0xC0, sos([2, 1, 0x00, 2, 0x11, 0, 63, 0])),
            ("progressive DC first scan, both components, Al 1", 0xC2, sos([2, 1, 0x00, 2, 0x11, 0, 0, 0x01])),
            ("progressive DC refinement, Ah 1 Al 0", 0xC2, sos([2, 1, 0x00, 2, 0x11, 0, 0, 0x10])),
            ("progressive AC scan Ss 1 Se 5, one component (CHE-425 probe)", 0xC2, sos([1, 1, 0x00, 1, 5, 0])),
            ("progressive AC refinement Ss = Se = 63, Ah 13 Al 12", 0xC2, sos([1, 2, 0x00, 63, 63, 0xDC])),
        ]
        for (label, marker, header) in accepted {
            let bytes = file(marker, header)
            XCTAssertEqual(stripped(bytes), bytes, label)
            XCTAssertEqual(found(bytes), [], label)
        }
    }

    // Review of 05c1441, item 4: the frame header is checked field by field. Every case keeps
    // the length equal to 8 + 3 * Nf, so only the new field checks can catch it.
    func testFrameHeaderFieldsAreBounded() {
        func frame(_ comps: [[UInt8]], precision p: UInt8 = 8) -> [UInt8] {
            J.seg(0xC0, [p, 0, 16, 0, 16, UInt8(comps.count)] + comps.flatMap { $0 })
        }
        let bad: [(String, [UInt8])] = [
            ("precision 12", frame([[1, 0x11, 0]], precision: 12)),
            ("Nf 5", frame([[1, 0x11, 0], [2, 0x11, 1], [3, 0x11, 1], [4, 0x11, 1], [5, 0x11, 1]])),
            ("H 0", frame([[1, 0x01, 0]])),
            ("V 0", frame([[1, 0x10, 0]])),
            ("H 5", frame([[1, 0x51, 0]])),
            ("V 5", frame([[1, 0x15, 0]])),
            ("Tq 4", frame([[1, 0x11, 4]])),
            ("component id twice", frame([[1, 0x22, 0], [1, 0x11, 1]])),
        ]
        for (label, sof) in bad {
            let bytes = J.soi + J.dqt + sof + J.dht + J.sos + J.scan + J.eoi
            assertThrows(bytes, .malformed(offset: 2 + J.dqt.count), label)
            XCTAssertTrue(S.check(Data(bytes)).contains { $0.kind == .structure && $0.offset == 2 + J.dqt.count }, label)
        }
        // Four components (CMYK-like) with sampling 1 to 4 and Tq 0 to 3 pass.
        let four = frame([[1, 0x44, 0], [2, 0x11, 1], [3, 0x12, 2], [4, 0x21, 3]])
        let ok = J.soi + J.dqt + four + J.dht + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(ok), ok)
    }

    // Review of 05c1441, item 5: within one Huffman table each symbol appears once. Repeated
    // symbols were up to 256 free bytes per table.
    func testDuplicateHuffmanSymbolThrows() {
        let head = J.soi + J.jfif()
        let counts2 = [UInt8]([0, 2]) + [UInt8](repeating: 0, count: 14)   // two codes of length 2
        let bad: [(String, [UInt8])] = [
            ("symbol 0x05 twice", J.seg(0xC4, [0x00] + counts2 + [0x05, 0x05])),
            ("repeat in the second table", J.seg(0xC4, [0x00] + counts2 + [0x01, 0x02] + [0x10] + counts2 + [0x07, 0x07])),
            ("ASCII token as symbols", J.seg(0xC4, [0x10, 0, 0, 0, 0, 0, 0, 0, 12] + [UInt8](repeating: 0, count: 8)
                                                + J.ascii("SECRETSECRET"))),
        ]
        for (label, dht) in bad {
            assertThrows(head + dht + J.body, .malformed(offset: head.count), label)
        }
        // The same symbol in two different tables is fine.
        let ok = J.soi + J.dqt + J.sof() + J.seg(0xC4, [0x00] + counts2 + [0x01, 0x02] + [0x10] + counts2 + [0x01, 0x02])
            + J.sos + J.scan + J.eoi
        XCTAssertEqual(stripped(ok), ok)
    }

#if canImport(ImageIO)
    // Review of 05c1441, item 6: the bounds above must fit what ImageIO really writes. Encodes
    // baseline and progressive JPEGs in sRGB, Display P3 and gray, small and about 1000 px, then
    // requires that strip succeeds, check is clean on the result, the ICC profile survives where
    // ImageIO wrote one, and the result decodes at the right size. No Vision.
    /// The first SOFn marker byte (C0 to CF, except C4, C8 and CC), found by walking segment
    /// lengths from SOI. nil if the walk breaks first.
    private func frameMarker(_ data: Data) -> UInt8? {
        let b = [UInt8](data)
        guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { return nil }
            let m = b[i + 1]
            if m == 0xFF { i += 1; continue }                      // fill byte before a marker
            if (0xC0...0xCF).contains(m) && ![0xC4, 0xC8, 0xCC].contains(m) { return m }
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard len >= 2 else { return nil }
            i += 2 + len
        }
        return nil
    }

    func testRealImageIOEncodesStripCleanly() throws {
        let spaces: [(String, CFString, Bool)] = [("sRGB", CGColorSpace.sRGB, false),
                                                  ("Display P3", CGColorSpace.displayP3, false),
                                                  ("gray", CGColorSpace.genericGrayGamma2_2, true)]
        for (name, spaceName, gray) in spaces {
            let space = try XCTUnwrap(CGColorSpace(name: spaceName))
            for (w, h) in [(37, 23), (1000, 750)] {
                let image = try noiseImage(w, h, space: space, gray: gray)
                for progressive in [false, true] {
                    let label = "\(name) \(w)x\(h) progressive=\(progressive)"
                    let jpeg = try encodeJPEG(image, progressive: progressive)
                    // The frame marker proves which kind ImageIO wrote, so the progressive case
                    // cannot quietly run baseline twice.
                    // Walk segment headers from SOI to the first frame marker, so bytes inside APP1,
                    // an ICC profile or a table can never be mistaken for one.
                    XCTAssertEqual(frameMarker(jpeg), progressive ? 0xC2 : 0xC0, "\(label): wrong frame type")
                    XCTAssertFalse(S.check(jpeg).isEmpty, "\(label): ImageIO's own APP1 should be flagged")
                    let out = try S.strip(jpeg)
                    XCTAssertEqual(S.check(out), [], label)
                    XCTAssertEqual(try S.strip(out), out, "\(label): strip of clean output changed it")
                    let hadICC = jpeg.range(of: Data(J.iccID)) != nil
                    if name != "sRGB" { XCTAssertTrue(hadICC, "\(label): ImageIO wrote no profile") }
                    XCTAssertEqual(out.range(of: Data(J.iccID)) != nil, hadICC, "\(label): ICC profile lost")
                    // CHE-183: the redact lane's strip takes the profile out too, and nothing else.
                    let noICC = try S.strip(jpeg, keepingICC: false)
                    XCTAssertEqual(S.check(noICC), [], "\(label): no-ICC strip not clean")
                    XCTAssertNil(noICC.range(of: Data(J.iccID)), "\(label): no-ICC strip kept a profile")
                    XCTAssertEqual([UInt8](noICC), withoutAPP2([UInt8](out)), "\(label): no-ICC strip changed more than APP2")
                    if !hadICC { XCTAssertEqual(noICC, out, "\(label): no profile, yet the output changed") }
                    let source = try XCTUnwrap(CGImageSourceCreateWithData(out as CFData, nil), label)
                    let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), label)
                    XCTAssertEqual(decoded.width, w, label)
                    XCTAssertEqual(decoded.height, h, label)
                }
            }
        }
    }

    /// An independent oracle for `strip(_:keepingICC: false)`: the file with every APP2 segment
    /// before the frame header removed, the rest copied unchanged.
    private func withoutAPP2(_ b: [UInt8]) -> [UInt8] {
        var out = Array(b[..<2])
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF, b[i + 1] != 0xDA, b[i + 1] != 0xC0, b[i + 1] != 0xC2 {
            let end = i + 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
            if b[i + 1] != 0xE2 { out += b[i..<end] }
            i = end
        }
        return out + b[i...]
    }

    /// Pseudo-random pixels (a fixed LCG), so the encoder works as hard as on a real photo.
    private func noiseImage(_ w: Int, _ h: Int, space: CGColorSpace, gray: Bool) throws -> CGImage {
        let comps = gray ? 1 : 4
        var pixels = [UInt8](repeating: 0, count: w * h * comps)
        var seed: UInt32 = 2_463_534_242
        for i in pixels.indices { seed = seed &* 1_664_525 &+ 1_013_904_223; pixels[i] = UInt8(seed >> 24) }
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * comps,
                      space: space, bitmapInfo: info)?.makeImage()
        }
        return try XCTUnwrap(image)
    }

    private func encodeJPEG(_ image: CGImage, progressive: Bool) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if progressive { options[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFIsProgressive: true] }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
#endif

    // Rule 10: check never says [] for something it could not parse.
    func testCheckOfUnparsableInputIsAViolationNotEmpty() {
        let garbage: [[UInt8]] = [
            [], [0x00], [0xFF], [0xFF, 0xD8], [0xFF, 0xD8, 0xFF, 0xD9],
            [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],   // a PNG signature
            J.ascii("hello, world"),
            (0..<64).map { UInt8(($0 * 37 + 11) & 0xFF) },
            J.soi + [0xFF, 0xE1, 0xFF, 0xFF],
        ]
        for bytes in garbage {
            let v = S.check(Data(bytes))
            XCTAssertFalse(v.isEmpty, "check said clean for \(bytes.prefix(8))")
            XCTAssertTrue(v.contains { $0.kind == .structure }, "no .structure for \(bytes.prefix(8))")
            XCTAssertThrowsError(try S.strip(Data(bytes)))
        }
        // Descriptions carry kinds, markers and offsets only.
        XCTAssertEqual(S.Violation(kind: .segment, marker: 0xE1, offset: 20).description, "segment marker 0xE1 at offset 20")
        XCTAssertEqual(S.ScrubError.unsupportedMarker(0x01, offset: 4).description, "unsupported marker 0x01 at offset 4")
    }
}
