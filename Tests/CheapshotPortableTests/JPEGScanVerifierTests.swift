// Swift. Tests for JPEGScanVerifier (CHE-145), the strict baseline scan walk.
//
// Every refusal rule has a hand-built file (no ImageIO, no image files), so those tests run on
// Windows and the iOS Simulator too. Hand-built scans are real Huffman data: the smallest tables
// below give one 8x8 block as the two bits "00" (DC category 0, then end of block). The real
// encoder corpus, the progressive refusal and the tamper sweep need ImageIO and sit under
// `#if canImport(ImageIO)`. Every refusal asserts both the kind and the offset.
import Foundation
import XCTest
@testable import CheapshotPortable
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

private typealias ScanError = JPEGScanVerifier.ScanError
private typealias Kind = JPEGScanVerifier.ScanError.Kind

/// Building blocks for hand-built baseline files.
private enum H {
    static let soi: [UInt8] = [0xFF, 0xD8]
    static let eoi: [UInt8] = [0xFF, 0xD9]

    /// One length-prefixed segment: FF, marker, a 2-byte big-endian length counting itself, payload.
    static func seg(_ marker: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let length = payload.count + 2
        return [0xFF, marker, UInt8(length >> 8), UInt8(length & 0xFF)] + payload
    }

    static let app0 = seg(0xE0, JPEGScanVerifier.jfifAPP0Payload)
    static func dqt(_ id: UInt8) -> [UInt8] { seg(0xDB, [id] + [UInt8](repeating: 1, count: 64)) }

    /// One Huffman table in its own DHT. `lengths[n]` is how many codes have length n + 1.
    static func dht(_ tc: UInt8, _ th: UInt8, _ lengths: [UInt8], _ symbols: [UInt8]) -> [UInt8] {
        seg(0xC4, [tc << 4 | th] + lengths + [UInt8](repeating: 0, count: 16 - lengths.count) + symbols)
    }
    /// DC table 0: one code, "0", category 0. AC table 0: one code, "0", end of block.
    static let dc0 = dht(0, 0, [1], [0x00])
    static let ac0 = dht(1, 0, [1], [0x00])

    /// Frame header, 8-bit. Components are (H<<4 | V, Tq), with ids 1, 2, 3 in order.
    static func sof(_ w: Int, _ h: Int, _ comps: [(UInt8, UInt8)] = [(0x11, 0)], marker: UInt8 = 0xC0) -> [UInt8] {
        seg(marker, [8, UInt8(h >> 8), UInt8(h & 0xFF), UInt8(w >> 8), UInt8(w & 0xFF), UInt8(comps.count)]
            + comps.enumerated().flatMap { [UInt8($0.offset + 1), $0.element.0, $0.element.1] })
    }
    /// Scan header. Each entry is Td<<4 | Ta for component id 1, 2, 3 in order.
    static func sos(_ tables: [UInt8] = [0x00], ss: UInt8 = 0, se: UInt8 = 63, a: UInt8 = 0) -> [UInt8] {
        seg(0xDA, [UInt8(tables.count)] + tables.enumerated().flatMap { [UInt8($0.offset + 1), $0.element] } + [ss, se, a])
    }
    static func dri(_ n: Int) -> [UInt8] { seg(0xDD, [UInt8(n >> 8), UInt8(n & 0xFF)]) }
    static func rst(_ n: UInt8) -> [UInt8] { [0xFF, 0xD0 + n] }

    /// A bit string such as "00 10 110" to scan bytes: MSB first, 1-bits pad the last byte, and a
    /// data byte FF is written FF 00 (byte stuffing). Spaces are for reading only.
    static func bits(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        var acc = 0, n = 0
        func put(_ byte: UInt8) { out.append(byte); if byte == 0xFF { out.append(0x00) } }
        for c in s where c == "0" || c == "1" {
            acc = acc << 1 | (c == "1" ? 1 : 0)
            n += 1
            if n == 8 { put(UInt8(acc)); acc = 0; n = 0 }
        }
        if n > 0 { put(UInt8((acc << (8 - n)) | ((1 << (8 - n)) - 1))) }
        return out
    }

    /// The usual head of a one-component file: APP0, DQT 0, SOF0, DC 0, AC 0, an optional DRI,
    /// `extra` segments, then SOS.
    static func head(_ w: Int, _ h: Int, hv: UInt8 = 0x11, dri: Int? = nil, extra: [[UInt8]] = []) -> [[UInt8]] {
        [app0, dqt(0), sof(w, h, [(hv, 0)]), dc0, ac0] + (dri.map { [H.dri($0)] } ?? []) + extra + [sos()]
    }

    /// Fake text, assembled at runtime so no whole secret-shaped string sits in this file.
    static func text(_ count: Int) -> [UInt8] {
        let line = GoldenTests.assemble("Cookie: sid=7f3a9c21d04e" + GoldenTests.joinMarker + "b85a6f31c2d9; ")
        var out: [UInt8] = []
        while out.count < count { out += Array(line.utf8) }
        return Array(out.prefix(count))
    }
}

/// A hand-built file: SOI, head segments, scan bytes, tail (EOI unless a test says otherwise).
private struct Built {
    let head: [[UInt8]]
    let scan: [UInt8]
    var tail: [UInt8] = H.eoi
    var bytes: [UInt8] { H.soi + head.flatMap { $0 } + scan + tail }
    /// Where head segment `n`'s FF sits.
    func at(_ n: Int) -> Int { 2 + head[..<n].reduce(0) { $0 + $1.count } }
    /// The first entropy-coded byte.
    var scanStart: Int { at(head.count) }
}

final class JPEGScanVerifierTests: XCTestCase {

    // MARK: helpers

    private func assertRefused(_ bytes: [UInt8], _ kind: Kind, at offset: Int, _ label: String = "",
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try JPEGScanVerifier.verify(Data(bytes)), "\(label): accepted", file: file, line: line) { error in
            XCTAssertEqual(error as? ScanError, ScanError(kind, at: offset), label, file: file, line: line)
        }
    }

    /// Accepted, and the return value is the offset of EOI's FF (the last two bytes).
    private func assertAccepted(_ bytes: [UInt8], _ label: String = "", file: StaticString = #filePath, line: UInt = #line) {
        do {
            let end = try JPEGScanVerifier.verify(Data(bytes))
            XCTAssertEqual(end, bytes.count - 2, "\(label): wrong end offset", file: file, line: line)
        } catch {
            XCTFail("\(label): refused, \(error)", file: file, line: line)
        }
    }

    // MARK: accepted, hand-built

    func testHandBuiltValidScansAreAccepted() {
        // 8x8: one MCU, "00" then six 1-bits of padding.
        assertAccepted(Built(head: H.head(8, 8), scan: [0x3F]).bytes, "8x8")
        // 16x16: four MCUs, eight 0-bits, no padding.
        assertAccepted(Built(head: H.head(16, 16), scan: [0x00]).bytes, "16x16")
        // Without APP0: nothing to pin, so nothing to refuse.
        assertAccepted(Built(head: Array(H.head(16, 16).dropFirst()), scan: [0x00]).bytes, "no APP0")
        // DRI 1: a restart marker after every MCU but the last, D0, D1, D2 in order.
        let rst = [0x3F] + H.rst(0) + [0x3F] + H.rst(1) + [0x3F] + H.rst(2) + [0x3F]
        assertAccepted(Built(head: H.head(16, 16, dri: 1), scan: rst).bytes, "DRI 1")
        // DRI 0, and DRI at least the MCU count: no restart marker is due.
        assertAccepted(Built(head: H.head(16, 16, dri: 0), scan: [0x00]).bytes, "DRI 0")
        assertAccepted(Built(head: H.head(16, 16, dri: 4), scan: [0x00]).bytes, "DRI = MCU count")
        assertAccepted(Built(head: H.head(16, 16, dri: 9), scan: [0x00]).bytes, "DRI > MCU count")
        // A data byte FF is stuffed as FF 00: 32x8 is four blocks; the fourth has DC category 8
        // ("10" then 8 bits, here all ones), so the second byte is FF.
        let dc8 = H.dht(0, 0, [1, 1], [0x00, 0x08])
        let stuffed = Built(head: [H.app0, H.dqt(0), H.sof(32, 8), dc8, H.ac0, H.sos()],
                            scan: H.bits("00 00 00 10 11111111 0"))
        XCTAssertEqual(stuffed.scan, [0x02, 0xFF, 0x00, 0x7F], "fixture: the FF must be stuffed")
        assertAccepted(stuffed.bytes, "stuffed FF")
    }

    func testTenBlocksPerMCUIsAcceptedAndElevenIsRefused() {
        // Three components, one interleaved scan. 4x2 + 1 + 1 = 10 blocks in the one MCU of an 8x8 frame.
        let ten = Built(head: [H.app0, H.dqt(0), H.sof(8, 8, [(0x42, 0), (0x11, 0), (0x11, 0)]), H.dc0, H.ac0,
                               H.sos([0x00, 0x00, 0x00])],
                        scan: H.bits(String(repeating: "00", count: 10)))
        assertAccepted(ten.bytes, "10 blocks")
        // 3x3 + 1 + 1 = 11: refused at the scan header, whatever the scan holds.
        let eleven = Built(head: [H.app0, H.dqt(0), H.sof(8, 8, [(0x33, 0), (0x11, 0), (0x11, 0)]), H.dc0, H.ac0,
                                  H.sos([0x00, 0x00, 0x00])],
                           scan: H.bits(String(repeating: "00", count: 11)))
        assertRefused(eleven.bytes, .tooManyBlocks, at: eleven.at(5), "11 blocks")
    }

    // T.81 A.2.2: a one-component scan is non-interleaved, one block per MCU whatever H and V are.
    // A gray 32x8 frame with H = V = 2 is 4 x 1 blocks. Counted as if interleaved it would be two
    // MCUs of 2x2 blocks, 8 blocks: that scan carries 4 blocks the frame does not have.
    func testGrayH2V2FrameIsCountedAsOneBlockPerMCU() {
        let right = Built(head: H.head(32, 8, hv: 0x22), scan: H.bits(String(repeating: "00", count: 4)))
        assertAccepted(right.bytes, "4 blocks")
        let miscounted = Built(head: H.head(32, 8, hv: 0x22), scan: H.bits(String(repeating: "00", count: 8)))
        XCTAssertEqual(miscounted.scan, [0x00, 0x00])
        assertRefused(miscounted.bytes, .extraData, at: miscounted.scanStart + 1, "8 blocks")
    }

    // MARK: refused: bytes that are not the picture

    func testTrailingBytesBeforeEOIAreRefused() {
        for count in [1, 5_900] {
            let b = Built(head: H.head(8, 8), scan: [0x3F] + H.text(count))
            assertRefused(b.bytes, .extraData, at: b.scanStart + 1, "\(count) text bytes")
        }
    }

    func testScanThatIsOnlyTextIsRefused() {
        // Every letter starts with the bits 01: "0" is DC category 0, and no AC code starts with 1.
        let b = Built(head: H.head(8, 8), scan: H.text(200))
        assertRefused(b.bytes, .badCode, at: b.scanStart, "text as scan")
    }

    func testPaddingWithAZeroBitIsRefused() {
        let b = Built(head: H.head(8, 8), scan: [0x3E])
        assertRefused(b.bytes, .padding, at: b.scanStart, "padding 111110")
    }

    func testShortScanIsRefused() {
        // 16x16 names four MCUs; the scan holds one, then padding, then EOI.
        let b = Built(head: H.head(16, 16), scan: [0x3F])
        assertRefused(b.bytes, .truncatedScan, at: b.scanStart + 1, "one MCU of four")
    }

    func testSecondScanIsRefused() {
        let b = Built(head: H.head(8, 8), scan: [0x3F] + H.sos() + [0x3F])
        assertRefused(b.bytes, .secondScan, at: b.scanStart + 1, "second SOS")
    }

    func testFillBytesInsideTheScanAreRefused() {
        // At the end of the scan, right before EOI.
        let atEnd = Built(head: H.head(16, 16), scan: [0x00, 0xFF])
        assertRefused(atEnd.bytes, .fillByte, at: atEnd.scanStart + 1, "FF FF D9")
        // Right before a restart marker.
        let atRST = Built(head: H.head(16, 16, dri: 1),
                          scan: [0x3F, 0xFF] + H.rst(0) + [0x3F] + H.rst(1) + [0x3F] + H.rst(2) + [0x3F])
        assertRefused(atRST.bytes, .fillByte, at: atRST.scanStart + 1, "FF FF D0")
    }

    // MARK: refused: restart markers

    func testRestartMarkersOutOfPlaceAreRefused() {
        let head = H.head(16, 16, dri: 1)
        // FF D1 where FF D0 is due.
        let wrong = Built(head: head, scan: [0x3F] + H.rst(1) + [0x3F] + H.rst(2) + [0x3F] + H.rst(3) + [0x3F])
        assertRefused(wrong.bytes, .restartIndex, at: wrong.scanStart + 1, "wrong index")
        // The first marker left out: data where FF D0 is due.
        let missing = Built(head: head, scan: [0x3F, 0x3F] + H.rst(1) + [0x3F] + H.rst(2) + [0x3F])
        assertRefused(missing.bytes, .restartMissing, at: missing.scanStart + 1, "missing")
        // One after the last MCU.
        let valid = [0x3F] + H.rst(0) + [0x3F] + H.rst(1) + [0x3F] + H.rst(2) + [0x3F]
        let after = Built(head: head, scan: valid + H.rst(3))
        assertRefused(after.bytes, .restartAfterLast, at: after.scanStart + valid.count, "after the last MCU")
        // A restart marker with no DRI at all.
        let noDRI = Built(head: H.head(16, 16), scan: [0x00] + H.rst(0))
        assertRefused(noDRI.bytes, .restartAfterLast, at: noDRI.scanStart + 1, "no DRI")

        // Inside an MCU: DC category 8 makes one block 10 bits ("0", 8 bits, "0"), so an MCU
        // spans two bytes and a marker can sit between them.
        let dc8 = H.dht(0, 0, [1], [0x08])
        let head8 = [H.app0, H.dqt(0), H.sof(16, 8), dc8, H.ac0, H.dri(1), H.sos()]
        let mcu = H.bits("0 10101010 0")
        XCTAssertEqual(mcu, [0x55, 0x3F])
        assertAccepted(Built(head: head8, scan: mcu + H.rst(0) + mcu).bytes, "two 10-bit MCUs")
        let mid = Built(head: head8, scan: [mcu[0]] + H.rst(0) + [mcu[1]] + mcu)
        assertRefused(mid.bytes, .restartMisplaced, at: mid.scanStart + 1, "mid-MCU")
    }

    // MARK: refused: tables

    func testUnusedTablesAreRefused() {
        let dht = H.head(8, 8, extra: [H.dht(0, 1, [1], [0x00])])
        let b1 = Built(head: dht, scan: [0x3F])
        assertRefused(b1.bytes, .unusedTable, at: b1.at(5) + 4, "DC table 1")
        let dqt = H.head(8, 8, extra: [H.dqt(1)])
        let b2 = Built(head: dqt, scan: [0x3F])
        assertRefused(b2.bytes, .unusedTable, at: b2.at(5) + 4, "DQT 1")
    }

    func testMissingTablesAreRefused() {
        // The scan names AC table 1; only AC table 0 exists.
        let scan = Built(head: [H.app0, H.dqt(0), H.sof(8, 8), H.dc0, H.ac0, H.sos([0x01])], scan: [0x3F])
        assertRefused(scan.bytes, .missingTable, at: scan.at(5), "AC 1")
        // The frame names DQT 1; only DQT 0 exists.
        let frame = Built(head: [H.app0, H.dqt(0), H.sof(8, 8, [(0x11, 1)]), H.dc0, H.ac0, H.sos()], scan: [0x3F])
        assertRefused(frame.bytes, .missingTable, at: frame.at(2), "DQT 1")
    }

    func testHuffmanSymbolsOutOfRangeAreRefused() {
        // Offsets point at the symbol byte: segment FF + 4 header bytes + Tc/Th + 16 counts.
        func table(_ tc: UInt8, _ symbol: UInt8) -> Built {
            let t = H.dht(tc, 0, [1], [symbol])
            return Built(head: [H.app0, H.dqt(0), H.sof(8, 8), tc == 0 ? t : H.dc0, tc == 1 ? t : H.ac0, H.sos()], scan: [0x3F])
        }
        let dc12 = table(0, 12)
        assertRefused(dc12.bytes, .badSymbol, at: dc12.at(3) + 21, "DC category 12")
        let ac11 = table(1, 0x0B)
        assertRefused(ac11.bytes, .badSymbol, at: ac11.at(4) + 21, "AC size 11")
        let ac10 = table(1, 0x10)   // run 1, size 0: neither EOB nor ZRL
        assertRefused(ac10.bytes, .badSymbol, at: ac10.at(4) + 21, "AC 0x10")
    }

    func testBadHuffmanTablesAreRefused() {
        // Three codes of length 1: over-subscribed.
        let over = Built(head: [H.app0, H.dqt(0), H.sof(8, 8), H.dht(0, 0, [3], [0, 1, 2]), H.ac0, H.sos()], scan: [0x3F])
        assertRefused(over.bytes, .badTable, at: over.at(3) + 4, "over-subscribed")
        // Two codes of length 1: the second is "1", the reserved all-ones code.
        let ones = Built(head: [H.app0, H.dqt(0), H.sof(8, 8), H.dht(0, 0, [2], [0, 1]), H.ac0, H.sos()], scan: [0x3F])
        assertRefused(ones.bytes, .badTable, at: ones.at(3) + 4, "all-ones code")
    }

    // MARK: refused: block syntax

    func testZRLWithNothingAfterItIsRefused() {
        // AC codes: "0" EOB, "10" ZRL (16 zeros), "110" run 0 size 1, "1110" run 14 size 1.
        let ac = H.dht(1, 0, [1, 1, 1, 1], [0x00, 0xF0, 0x01, 0xE1])
        let head = [H.app0, H.dqt(0), H.sof(8, 8), H.dc0, ac, H.sos()]
        // DC, ZRL, a coefficient, EOB: fine.
        let ok = Built(head: head, scan: H.bits("0 10 110 1 0"))
        XCTAssertEqual(ok.scan, [0x5A])
        assertAccepted(ok.bytes, "ZRL then a coefficient")
        // DC, ZRL, EOB: a run of zeros that ends the block is not how an encoder writes it.
        let zrlEOB = Built(head: head, scan: H.bits("0 10 0"))
        assertRefused(zrlEOB.bytes, .zrlBeforeEnd, at: zrlEOB.scanStart, "ZRL then EOB")
        // A coefficient at 15, then three ZRLs that fill the block to 63 with no EOB.
        let zrlFill = Built(head: head, scan: H.bits("0 1110 1 10 10 10"))
        assertRefused(zrlFill.bytes, .zrlBeforeEnd, at: zrlFill.scanStart, "ZRLs to the end")
        // Four ZRLs from coefficient 1 run past 63.
        let past = Built(head: head, scan: H.bits("0 10 10 10 10"))
        assertRefused(past.bytes, .runPastBlock, at: past.scanStart, "run past 63")
    }

    // MARK: refused: frame and scan headers

    func testProgressiveFrameIsRefused() {
        // A DC first scan (Se 0): since CHE-425 the scrubber refuses Se 63 under SOF2 before this gate runs.
        let b = Built(head: [H.app0, H.dqt(0), H.sof(8, 8, marker: 0xC2), H.dc0, H.ac0, H.sos(se: 0)], scan: [0x3F])
        XCTAssertEqual(MetadataScrubJPEG.check(Data(b.bytes)), [], "the scrubber accepts a progressive DC scan")
        assertRefused(b.bytes, .progressive, at: b.at(2), "SOF2")
    }

    func testAPP0OneByteOffIsRefused() {
        var payload = JPEGScanVerifier.jfifAPP0Payload
        payload[11] ^= 0x01   // the low byte of the vertical density
        var head = H.head(8, 8)
        head[0] = H.seg(0xE0, payload)
        assertRefused(Built(head: head, scan: [0x3F]).bytes, .jfif, at: 2, "density 73")
    }

    // Bot review: the scrubber keeps one whole ICC profile of up to 8,192 bytes, checking only its
    // size field and "acsp" at offset 36, so everything else in it is free. The gate refuses it.
    func testICCProfileAPP2IsRefused() {
        // A 200-byte profile: declared size (big-endian) in bytes 0 to 3, "acsp" at 36, text filler.
        var profile = H.text(200)
        profile.replaceSubrange(0..<4, with: [0, 0, 0, 200])
        profile.replaceSubrange(36..<40, with: Array("acsp".utf8))
        let icc = H.seg(0xE2, Array("ICC_PROFILE".utf8) + [0, 1, 1] + profile)
        let b = Built(head: [H.app0, icc] + Array(H.head(8, 8).dropFirst()), scan: [0x3F])
        XCTAssertEqual(MetadataScrubJPEG.check(Data(b.bytes)), [], "the scrubber keeps one whole profile")
        assertRefused(b.bytes, .icc, at: b.at(1), "ICC APP2")
    }

    func testScanParametersOutsideBaselineAreRefused() {
        // Se 62 under SOF0: since CHE-425 the scrubber refuses it first, at the same SOS offset.
        let se62 = Built(head: [H.app0, H.dqt(0), H.sof(8, 8), H.dc0, H.ac0, H.sos(se: 62)], scan: [0x3F])
        assertRefused(se62.bytes, .notClean, at: se62.at(5), "Se 62")
        let td2 = Built(head: [H.app0, H.dqt(0), H.sof(8, 8), H.dht(0, 2, [1], [0]), H.ac0, H.sos([0x20])], scan: [0x3F])
        assertRefused(td2.bytes, .notBaseline, at: td2.at(5), "Td 2")
    }

    func testScanThatLeavesAComponentOutIsRefused() {
        let b = Built(head: [H.app0, H.dqt(0), H.sof(8, 8, [(0x11, 0), (0x11, 0), (0x11, 0)]), H.dc0, H.ac0, H.sos([0x00])],
                      scan: [0x3F])
        assertRefused(b.bytes, .scanSet, at: b.at(5), "Ns 1 of Nf 3")
    }

    func testWhatTheScrubberRefusesIsRefusedFirst() {
        // A comment segment: MetadataScrubJPEG.check flags it, so the walk never starts.
        let com = H.seg(0xFE, Array("hello".utf8))
        let b = Built(head: [H.app0, com] + Array(H.head(8, 8).dropFirst()), scan: [0x3F])
        assertRefused(b.bytes, .notClean, at: b.at(1), "COM")
        assertRefused(Array("not a jpeg".utf8), .notClean, at: 0, "not a JPEG")
    }

    func testErrorsCarryKindAndOffsetOnly() {
        XCTAssertEqual(ScanError(.extraData, at: 1_273).description, "extraData at offset 1273")
        XCTAssertEqual(ScanError(.restartIndex, at: 9).description, "restartIndex at offset 9")
    }

#if canImport(ImageIO)
    // MARK: real ImageIO encodes

    /// One stripped ImageIO encode and what the tests need to know about it.
    private struct Encoded {
        let label: String
        /// `MetadataScrubJPEG.strip(_:keepingICC: false)` of the encode: no ICC APP2 (the verifier
        /// refuses ICC).
        let bytes: [UInt8]
        let w: Int, h: Int
        /// The stripped encode as the scrubber left it, when that still held an ICC APP2 (ImageIO
        /// writes one into every gray encode); nil when it held none.
        var withICC: [UInt8]? = nil
        var eoi: Int { bytes.count - 2 }
        /// (marker, offset of its FF) for every segment before the scan.
        var segments: [(UInt8, Int)] {
            var out: [(UInt8, Int)] = []
            var i = 2
            while i + 4 <= bytes.count, bytes[i] == 0xFF {
                let m = bytes[i + 1]
                out.append((m, i))
                if m == 0xDA { break }
                i += 2 + (Int(bytes[i + 2]) << 8 | Int(bytes[i + 3]))
            }
            return out
        }
        func offset(of marker: UInt8) -> Int? { segments.first { $0.0 == marker }?.1 }
        var scanStart: Int {
            let sos = offset(of: 0xDA)!
            return sos + 2 + (Int(bytes[sos + 2]) << 8 | Int(bytes[sos + 3]))
        }
    }

    /// The corpus from the planner's measurement (plan-probe-scripts/jpegfacts.swift): sRGB and
    /// gray, noise and flat white, five sizes, seven qualities. 140 files, built once.
    private static let qualities = [0.5, 0.6, 0.75, 0.82, 0.9, 0.95, 1.0]
    private static let sizes = [(1, 1), (8, 8), (37, 23), (1000, 750), (2400, 1990)]
    private static var corpusCache: [Encoded]?
    private func corpus() throws -> [Encoded] {
        if let cached = Self.corpusCache { return cached }
        var out: [Encoded] = []
        for gray in [false, true] {
            for noise in [true, false] {
                for (w, h) in Self.sizes {
                    let image = try canvas(w, h, gray: gray, noise: noise)
                    for q in Self.qualities {
                        let label = "\(gray ? "gray" : "sRGB") \(noise ? "noise" : "flat") \(w)x\(h) q\(q)"
                        let raw = try encodeJPEG(image, quality: q, progressive: false)
                        let stripped = [UInt8](try MetadataScrubJPEG.strip(raw))
                        // CHE-183: the lane's own ICC-dropping strip, checked against a
                        // test-only oracle that removes APP2 segments and nothing else.
                        let bytes = [UInt8](try MetadataScrubJPEG.strip(raw, keepingICC: false))
                        XCTAssertEqual(bytes, Self.droppingAPP2(stripped), label)
                        out.append(Encoded(label: label, bytes: bytes, w: w, h: h, withICC: bytes == stripped ? nil : stripped))
                    }
                }
            }
        }
        Self.corpusCache = out
        return out
    }

    /// Test-only oracle: the file with every APP2 segment before the scan removed; the rest is
    /// copied unchanged. The corpus asserts the Sources strip gives exactly this.
    private static func droppingAPP2(_ b: [UInt8]) -> [UInt8] {
        var out = Array(b[..<2])
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF, b[i + 1] != 0xDA {
            let end = i + 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
            if b[i + 1] != 0xE2 { out += b[i..<end] }
            i = end
        }
        return out + b[i...]
    }

    /// An 8-bit canvas: pseudo-random bytes (a fixed LCG) or flat white.
    private func canvas(_ w: Int, _ h: Int, gray: Bool, noise: Bool) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: gray ? CGColorSpace.genericGrayGamma2_2 : CGColorSpace.sRGB))
        let comps = gray ? 1 : 4
        var pixels = [UInt8](repeating: 255, count: w * h * comps)
        if noise {
            var seed: UInt32 = 145
            for i in pixels.indices { seed = seed &* 1_664_525 &+ 1_013_904_223; pixels[i] = UInt8(seed >> 24) }
        }
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * comps,
                      space: space, bitmapInfo: info)?.makeImage()
        }
        return try XCTUnwrap(image)
    }

    private func encodeJPEG(_ image: CGImage, quality: Double, progressive: Bool) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality,
                                        kCGImageDestinationEmbedThumbnail: false]
        if progressive { options[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFIsProgressive: true] }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// One small real encode that has restart markers (DRI 3 on 37x23 at quality 0.5).
    private func small() throws -> Encoded {
        try XCTUnwrap(corpus().first { $0.label == "sRGB noise 37x23 q0.5" })
    }

    func testRealImageIOBaselineEncodesAreAccepted() throws {
        var refused: [String] = []
        var withICC = 0
        for file in try corpus() {
            do {
                let end = try JPEGScanVerifier.verify(Data(file.bytes))
                XCTAssertEqual(end, file.eoi, file.label)
            } catch {
                refused.append("\(file.label): \(error)")
            }
            // As the scrubber left it, with ImageIO's ICC profile: refused at the APP2.
            if let original = file.withICC {
                withICC += 1
                let app2 = try XCTUnwrap(Encoded(label: file.label, bytes: original, w: file.w, h: file.h).offset(of: 0xE2))
                assertRefused(original, .icc, at: app2, "\(file.label) with ICC")
            }
        }
        XCTAssertEqual(refused, [], "real encodes refused")
        print("JPEGScanVerifier corpus: \(try corpus().count) real encodes, \(refused.count) refused; "
              + "\(withICC) carried an ICC profile, each refused with it and walked without it")
    }

    func testRealEncodeWithTrailingTextIsRefused() throws {
        let file = try small()
        for count in [1, 5_900] {
            let dirty = Array(file.bytes[..<file.eoi]) + H.text(count) + H.eoi
            XCTAssertEqual(MetadataScrubJPEG.check(Data(dirty)), [], "the scrubber passes it (the card's evidence)")
            assertRefused(dirty, .extraData, at: file.eoi, "\(count) text bytes")
        }
    }

    func testRealHeadersWithTextAsTheScanAreRefused() throws {
        let file = try small()
        let dirty = Array(file.bytes[..<file.scanStart]) + H.text(300) + H.eoi
        XCTAssertEqual(MetadataScrubJPEG.check(Data(dirty)), [])
        XCTAssertThrowsError(try JPEGScanVerifier.verify(Data(dirty))) { error in
            let e = error as? ScanError
            XCTAssertNotNil(e)
            XCTAssertNotEqual(e?.kind, .notClean)
            XCTAssertTrue((file.scanStart...(dirty.count - 2)).contains(e?.offset ?? -1), "offset \(String(describing: e))")
        }
    }

    func testRealEncodeRestartMarkersOutOfPlaceAreRefused() throws {
        let file = try small()
        let b = file.bytes
        // The first restart marker in the scan (no FF 00 or fill can look like FF D0 here).
        let first = try XCTUnwrap((file.scanStart..<(b.count - 1)).first { b[$0] == 0xFF && b[$0 + 1] == 0xD0 })
        var wrong = b
        wrong[first + 1] = 0xD1
        assertRefused(wrong, .restartIndex, at: first, "wrong index")
        var missing = b
        missing.removeSubrange(first..<(first + 2))
        assertRefused(missing, .restartMissing, at: first, "missing")
        // Restart markers cycle D0 to D7; one more after the last MCU is refused whatever its index.
        let after = Array(b[..<file.eoi]) + H.rst(7) + H.eoi
        assertRefused(after, .restartAfterLast, at: file.eoi, "after the last MCU")
    }

    func testRealEncodeWithSecondScanOrFillByteIsRefused() throws {
        let file = try small()
        let sos = try XCTUnwrap(file.offset(of: 0xDA))
        let second = Array(file.bytes[..<file.eoi]) + Array(file.bytes[sos..<file.eoi]) + H.eoi
        assertRefused(second, .secondScan, at: file.eoi, "second scan")
        let fill = Array(file.bytes[..<file.eoi]) + [0xFF] + H.eoi
        XCTAssertEqual(MetadataScrubJPEG.check(Data(fill)), [], "the scrubber folds the fill into the scan")
        assertRefused(fill, .fillByte, at: file.eoi, "FF FF D9")
    }

    func testRealProgressiveEncodeIsRefused() throws {
        let image = try canvas(37, 23, gray: false, noise: true)
        let raw = try encodeJPEG(image, quality: 0.9, progressive: true)
        let file = Encoded(label: "progressive", bytes: [UInt8](try MetadataScrubJPEG.strip(raw)), w: 37, h: 23)
        let sof2 = try XCTUnwrap(file.offset(of: 0xC2), "ImageIO wrote no SOF2")
        assertRefused(file.bytes, .progressive, at: sof2, "SOF2")
    }

    func testRealEncodeAPP0OneByteOffIsRefused() throws {
        let file = try small()
        XCTAssertEqual(file.offset(of: 0xE0), 2)
        XCTAssertEqual(Array(file.bytes[6..<20]), JPEGScanVerifier.jfifAPP0Payload, "ImageIO's APP0 moved")
        var b = file.bytes
        b[6 + 11] ^= 0x01
        XCTAssertEqual(MetadataScrubJPEG.check(Data(b)), [], "the scrubber keeps any density")
        assertRefused(b, .jfif, at: 2, "density off by one")
    }

    // MARK: tamper sweep (in place of a differential: there is no main-branch verifier)

    /// Seeded, 500 mutations per class per file. Insertions before EOI and deletions from the end
    /// of the scan must all be refused; a one-bit flip inside the scan is usually a coefficient
    /// change, out of scope by design, so its accepted count is printed, not asserted.
    /// Default (every `swift test`): the three small sizes at quality 0.5 and 1.0, 24 files.
    /// CHEAPSHOT_LARGE_FUZZ=1: all 140 files (run it with -c release; it walks gigabytes).
    func testTamperSweep() throws {
        let large = ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1"
        let files = try corpus().filter { large || ($0.w * $0.h <= 37 * 23 && ($0.label.hasSuffix("q0.5") || $0.label.hasSuffix("q1.0"))) }
        let perClass = 500
        let chunks = 10   // each file's 500 split into 10 seeded jobs, so one big file is not one core's work
        struct Tally { var insertText = 0, insertRaw = 0, delete = 0, flips = 0, flipsAccepted = 0; var leaks: [String] = [] }
        var tallies = [Tally](repeating: Tally(), count: files.count * chunks)
        tallies.withUnsafeMutableBufferPointer { out in
            DispatchQueue.concurrentPerform(iterations: files.count * chunks) { job in
                let file = files[job / chunks]
                var rng = SplitMix64(seed: 0xC4E145 &+ UInt64(job))
                var t = Tally()
                func accepted(_ bytes: [UInt8]) -> Bool { (try? JPEGScanVerifier.verify(Data(bytes))) != nil }
                let head = Array(file.bytes[..<file.eoi])
                let scanLength = file.eoi - file.scanStart
                for k in (job % chunks * perClass / chunks)..<((job % chunks + 1) * perClass / chunks) {
                    let n1 = Int(rng.next() % 64) + 1
                    let text = (0..<n1).map { _ in UInt8(0x20 + rng.next() % 95) }
                    if accepted(head + text + H.eoi) { t.leaks.append("\(file.label) insert text #\(k) (\(n1) bytes)") } else { t.insertText += 1 }
                    let n2 = Int(rng.next() % 64) + 1
                    let raw = (0..<n2).map { _ in UInt8(truncatingIfNeeded: rng.next()) }
                    if accepted(head + raw + H.eoi) { t.leaks.append("\(file.label) insert raw #\(k) (\(n2) bytes)") } else { t.insertRaw += 1 }
                    let n3 = Int(rng.next() % UInt64(min(64, scanLength))) + 1
                    if accepted(Array(head.dropLast(n3)) + H.eoi) { t.leaks.append("\(file.label) delete #\(k) (\(n3) bytes)") } else { t.delete += 1 }
                    var flipped = file.bytes
                    flipped[file.scanStart + Int(rng.next() % UInt64(scanLength))] ^= UInt8(1) << UInt8(rng.next() % 8)
                    t.flips += 1
                    if accepted(flipped) { t.flipsAccepted += 1 }
                }
                out[job] = t
            }
        }
        let sum = tallies.reduce(into: Tally()) { s, t in
            s.insertText += t.insertText; s.insertRaw += t.insertRaw; s.delete += t.delete
            s.flips += t.flips; s.flipsAccepted += t.flipsAccepted; s.leaks += t.leaks
        }
        XCTAssertEqual(sum.leaks, [], "tampered files accepted")
        let each = files.count * perClass
        print("JPEGScanVerifier tamper sweep (\(large ? "large" : "small"), \(files.count) files, \(perClass) per class): "
              + "insert text refused \(sum.insertText)/\(each), insert raw refused \(sum.insertRaw)/\(each), "
              + "delete refused \(sum.delete)/\(each), bit flips accepted \(sum.flipsAccepted)/\(sum.flips)")
    }

    func testThroughputOnTheLargestFile() throws {
        let file = try XCTUnwrap(corpus().first { $0.label == "sRGB noise 2400x1990 q1.0" })
        let data = Data(file.bytes)
        var best = Double.infinity
        for _ in 0..<3 {
            let start = Date()
            XCTAssertNoThrow(try JPEGScanVerifier.verify(data))
            best = min(best, Date().timeIntervalSince(start))
        }
        let mb = Double(file.bytes.count) / 1_000_000
        print(String(format: "JPEGScanVerifier throughput: %@, %.2f MB in %.3f s, %.1f MB/s", file.label, mb, best, mb / best))
    }
#endif
}

#if canImport(ImageIO)
/// A small seeded generator, so the sweep is the same on every run.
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
#endif
