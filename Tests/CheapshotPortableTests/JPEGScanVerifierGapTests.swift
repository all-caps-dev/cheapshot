// Swift. Branch-gap tests for JPEGScanVerifier (CHE-763): refusal paths and decode paths that
// JPEGScanVerifierTests does not reach, each with a hand-built file. The analysis that ranks
// these gaps is docs/analysis/test-gaps-jpeg-exit.md.
//
// Foundation only (no ImageIO), so the whole suite builds and runs on Windows too; its floor is
// scripts/test-floors/redact-portable/JPEGScanVerifierGapTests. Every refusal asserts the kind
// and the offset, and every fixture that should reach the walk first asserts that
// MetadataScrubJPEG.check passes it, so a refusal here is the verifier's, not the scrubber's.
import Foundation
import XCTest
@testable import CheapshotPortable

private typealias ScanError = JPEGScanVerifier.ScanError
private typealias Kind = JPEGScanVerifier.ScanError.Kind

/// Building blocks for hand-built baseline files (the same shapes as JPEGScanVerifierTests,
/// whose helpers are private to that file).
private enum G {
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
    static func sof(_ w: Int, _ h: Int, _ comps: [(UInt8, UInt8)] = [(0x11, 0)]) -> [UInt8] {
        seg(0xC0, [8, UInt8(h >> 8), UInt8(h & 0xFF), UInt8(w >> 8), UInt8(w & 0xFF), UInt8(comps.count)]
            + comps.enumerated().flatMap { [UInt8($0.offset + 1), $0.element.0, $0.element.1] })
    }
    /// Scan header, baseline (Ss 0, Se 63, Ah = Al = 0). Each entry is Td<<4 | Ta for component
    /// id 1, 2, 3 in order.
    static func sos(_ tables: [UInt8] = [0x00]) -> [UInt8] {
        seg(0xDA, [UInt8(tables.count)] + tables.enumerated().flatMap { [UInt8($0.offset + 1), $0.element] } + [0, 63, 0])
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

    /// The usual head of a one-component file: APP0, DQT 0, SOF0, DC 0, AC 0, an optional DRI, SOS.
    static func head(_ w: Int, _ h: Int, dri: Int? = nil) -> [[UInt8]] {
        [app0, dqt(0), sof(w, h), dc0, ac0] + (dri.map { [G.dri($0)] } ?? []) + [sos()]
    }
}

/// A hand-built file: SOI, head segments, scan bytes, tail (EOI unless a test says otherwise).
private struct File {
    let head: [[UInt8]]
    let scan: [UInt8]
    var tail: [UInt8] = G.eoi
    var bytes: [UInt8] { [0xFF, 0xD8] + head.flatMap { $0 } + scan + tail }
    /// Where head segment `n`'s FF sits.
    func at(_ n: Int) -> Int { 2 + head[..<n].reduce(0) { $0 + $1.count } }
    /// The first entropy-coded byte.
    var scanStart: Int { at(head.count) }
}

final class JPEGScanVerifierGapTests: XCTestCase {

    // MARK: helpers

    /// The scrubber passes `bytes` (so the walk itself runs), and the walk refuses them with
    /// exactly `kind` at `offset`.
    private func assertWalkRefuses(_ bytes: [UInt8], _ kind: Kind, at offset: Int, _ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(MetadataScrubJPEG.check(Data(bytes)), [], "\(label): the scrubber must pass it", file: file, line: line)
        XCTAssertThrowsError(try JPEGScanVerifier.verify(Data(bytes)), "\(label): accepted", file: file, line: line) { error in
            XCTAssertEqual(error as? ScanError, ScanError(kind, at: offset), label, file: file, line: line)
        }
    }

    /// Accepted, and the return value is the offset of EOI's FF (the last two bytes).
    private func assertAccepted(_ bytes: [UInt8], _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        do {
            let end = try JPEGScanVerifier.verify(Data(bytes))
            XCTAssertEqual(end, bytes.count - 2, "\(label): wrong end offset", file: file, line: line)
        } catch {
            XCTFail("\(label): refused, \(error)", file: file, line: line)
        }
    }

    // MARK: frame and tables

    /// JPEGScanVerifier.swift `walkSegments`, SOF0: width or height 0 is `badFrame`. The scrubber
    /// does not read the frame size, so only the walk stops it.
    func testFrameWithZeroWidthOrHeightIsRefused() {
        for (w, h) in [(0, 8), (8, 0)] {
            let f = File(head: [G.app0, G.dqt(0), G.sof(w, h), G.dc0, G.ac0, G.sos()], scan: [0x3F])
            assertWalkRefuses(f.bytes, .badFrame, at: f.at(2), "\(w)x\(h)")
        }
    }

    /// `HuffmanTable.parse`: a table whose 16 code counts are all 0 defines no code. The scrubber
    /// accepts it (zero symbols use up the payload exactly); the walk refuses it at the Tc/Th byte.
    func testHuffmanTableWithNoCodesIsRefused() {
        let empty = G.dht(0, 0, [], [])
        let f = File(head: [G.app0, G.dqt(0), G.sof(8, 8), empty, G.ac0, G.sos()], scan: [0x3F])
        assertWalkRefuses(f.bytes, .badTable, at: f.at(3) + 4, "DC table with no codes")
    }

    /// `walkScan`: the DHT half of the missing-table check, for a DC table (the suite covers an
    /// AC table): the scan names DC table 1 and only DC table 0 exists.
    func testScanNamingAnUndefinedDCTableIsRefused() {
        let f = File(head: [G.app0, G.dqt(0), G.sof(8, 8), G.dc0, G.ac0, G.sos([0x10])], scan: [0x3F])
        assertWalkRefuses(f.bytes, .missingTable, at: f.at(5), "DC 1")
    }

    // MARK: MCU geometry

    /// T.81 A.2.3: an interleaved 4:2:0 frame. 24x24 with luma H = V = 2 is ceil(24/16) squared = 4
    /// MCUs, each 4 luma blocks then one block of each chroma component, and the chroma
    /// components use their own tables (DC 1, AC 1, DQT 1), as ImageIO's sRGB encodes do.
    /// Luma blocks are "0" "0" (2 bits) and chroma blocks "00" "00" (4 bits), so an MCU is 16 bits
    /// and the scan is 64 zero bits. Decoding chroma with the luma tables would make it 48 bits,
    /// and counting MCUs by rounding down would make it 16: both would refuse the right scan.
    func testInterleaved420FrameDecodesEachComponentWithItsOwnTables() {
        let head = [G.app0, G.dqt(0), G.dqt(1), G.sof(24, 24, [(0x22, 0), (0x11, 1), (0x11, 1)]),
                    G.dc0, G.ac0, G.dht(0, 1, [0, 1], [0x00]), G.dht(1, 1, [0, 1], [0x00]),
                    G.sos([0x00, 0x11, 0x11])]
        let right = File(head: head, scan: [UInt8](repeating: 0, count: 8))
        XCTAssertEqual(MetadataScrubJPEG.check(Data(right.bytes)), [])
        assertAccepted(right.bytes, "4 MCUs of 6 blocks")
        // Three MCUs' worth: the fourth runs into EOI.
        let short = File(head: head, scan: [UInt8](repeating: 0, count: 6))
        assertWalkRefuses(short.bytes, .truncatedScan, at: short.scanStart + 6, "3 MCUs of 4")
        // Five MCUs' worth: the fifth is data after the last MCU.
        let long = File(head: head, scan: [UInt8](repeating: 0, count: 10))
        assertWalkRefuses(long.bytes, .extraData, at: long.scanStart + 8, "5 MCUs of 4")
    }

    // MARK: Huffman decode paths

    /// `BitReader.decode`, slow path: a 16-bit code (longer than the 9-bit fast table) decodes, and
    /// a restart marker due on a byte edge that holds data instead is `restartMissing` at that
    /// byte (the `walkScan` branch after `finishByte`, which the suite does not reach: its
    /// "missing" case is caught one step earlier, with a whole data byte still buffered).
    ///
    /// Tables: DC "0" is category 11. AC "00000000" is ZRL and "0000000100000000" is run 14,
    /// size 10. One 8x8 block is DC (1 + 11 bits), three ZRLs (to coefficient 49), then run 14
    /// size 10 (coefficient 63, the block's last, so no EOB): 62 bits, then "11" padding. That is
    /// exactly the 64 bits the reader loads at once, so the block ends with the reader not stopped
    /// and the next byte unread.
    func testLongCodeBlockEndingOnAByteEdgeWithNoRestartMarkerIsRefused() {
        let dc11 = G.dht(0, 0, [1], [0x0B])
        let ac = G.dht(1, 0, [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1], [0xF0, 0xEA])
        let mcu = G.bits("0 00000000000  00000000 00000000 00000000  0000000100000000 0000000000  11")
        XCTAssertEqual(mcu, [0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x03], "fixture: one 64-bit MCU")
        let head = [G.app0, G.dqt(0), G.sof(16, 8), dc11, ac, G.dri(1), G.sos()]
        // With the restart marker: accepted, so the long code and the block layout are legal.
        let ok = File(head: head, scan: mcu + G.rst(0) + mcu)
        XCTAssertEqual(MetadataScrubJPEG.check(Data(ok.bytes)), [])
        assertAccepted(ok.bytes, "two 64-bit MCUs, DRI 1")
        // Without it: the restart slot holds the next MCU's first byte.
        let missing = File(head: head, scan: mcu + mcu)
        assertWalkRefuses(missing.bytes, .restartMissing, at: missing.scanStart + 8, "no FF D0 on the byte edge")
        // The same edge after the last MCU: one 8x8 block, then one data byte the reader has not
        // loaded, is `extraData` at that byte (the check after `finishByte`, where the suite's
        // trailing-byte cases are caught one step earlier, with the bytes already buffered).
        let oneBlock = [G.app0, G.dqt(0), G.sof(8, 8), dc11, ac, G.sos()]
        let trailing = File(head: oneBlock, scan: mcu + [0x41])
        assertWalkRefuses(trailing.bytes, .extraData, at: trailing.scanStart + 8, "a data byte after the last MCU's edge")
    }

    /// `BitReader.decode`: a Huffman code cut short by a marker, through the fast table (a 2-bit
    /// EOB with only 1 real bit left) and through the slow loop (a 10-bit EOB with only 7 real
    /// bits left). Both are the marker's error, here `truncatedScan` at EOI. The suite's short
    /// scan is caught before any decode, on padding alone.
    func testCodeCutShortByAMarkerIsRefused() {
        // Fast path. AC "00" is EOB, so a block is 3 bits; 24x8 is three blocks, 9 bits. One byte
        // holds two blocks and the third block's DC code and first AC bit.
        let ac2 = G.dht(1, 0, [0, 1], [0x00])
        let fast = File(head: [G.app0, G.dqt(0), G.sof(24, 8), G.dc0, ac2, G.sos()], scan: [0x00])
        assertWalkRefuses(fast.bytes, .truncatedScan, at: fast.scanStart + 1, "2-bit code, 1 bit left")
        XCTAssertNoThrow(try JPEGScanVerifier.verify(Data(File(head: fast.head, scan: G.bits("000 000 000")).bytes)),
                         "the same tables with the whole third block")
        // Slow path. AC "0000000000" (10 bits) is EOB, so a block is 11 bits; one byte holds 8.
        let ac10 = G.dht(1, 0, [0, 0, 0, 0, 0, 0, 0, 0, 0, 1], [0x00])
        let slow = File(head: [G.app0, G.dqt(0), G.sof(8, 8), G.dc0, ac10, G.sos()], scan: [0x00])
        assertWalkRefuses(slow.bytes, .truncatedScan, at: slow.scanStart + 1, "10-bit code, 7 bits left")
        XCTAssertNoThrow(try JPEGScanVerifier.verify(Data(File(head: slow.head, scan: G.bits("0 0000000000")).bytes)),
                         "the same tables with the whole block")
    }

    /// `BitReader.markerError`: a fill byte (FF FF) where the next MCU should start, mid-scan.
    /// The suite reaches `fillByte` only after the last MCU and at a restart slot. 32x8 is four
    /// 2-bit blocks; the first byte holds two, then "1111" padding, then FF FF D9.
    func testFillByteBeforeTheLastMCUIsRefused() {
        let f = File(head: G.head(32, 8), scan: [0x0F, 0xFF])
        assertWalkRefuses(f.bytes, .fillByte, at: f.scanStart + 1, "FF FF after two of four MCUs")
    }

    // MARK: block syntax

    /// `walkBlock`: an AC run (not a ZRL) that carries the next coefficient past 63 is
    /// `runPastBlock`, at the byte holding that code's first bit. AC "0" is run 15 size 1 and
    /// "10" is EOB. Three runs reach coefficient 48; a fourth would put a coefficient at 64.
    func testACRunPastCoefficient63IsRefused() {
        let ac = G.dht(1, 0, [1, 1], [0xF1, 0x00])
        let head = [G.app0, G.dqt(0), G.sof(8, 8), G.dc0, ac, G.sos()]
        let ok = File(head: head, scan: G.bits("0 0 1 0 1 0 1 10"))
        XCTAssertEqual(MetadataScrubJPEG.check(Data(ok.bytes)), [])
        assertAccepted(ok.bytes, "three runs of 15, then EOB")
        // The fourth run's code is bit 7 of the first byte; the byte after it is FF, stuffed as
        // FF 00, so the offset is counted back across a stuffed byte.
        let past = File(head: head, scan: G.bits("0 0 1 0 1 0 1 0 1"))
        XCTAssertEqual(past.scan, [0x2A, 0xFF, 0x00], "fixture: the second byte is a stuffed FF")
        assertWalkRefuses(past.bytes, .runPastBlock, at: past.scanStart, "a fourth run of 15")
    }

    // MARK: restart markers

    /// `walkScan`: restart markers count D0 to D7 and wrap to D0 (`restartIndex & 7`). The suite
    /// stops at D2. 80x8 with DRI 1 is ten MCUs and nine markers: D0 ... D7, D0.
    func testRestartMarkerIndexWrapsAfterD7() {
        let head = G.head(80, 8, dri: 1)
        func scan(_ ninth: UInt8) -> [UInt8] {
            (0..<8).flatMap { [0x3F] + G.rst(UInt8($0)) } + [0x3F] + G.rst(ninth) + [0x3F]
        }
        let ok = File(head: head, scan: scan(0))
        XCTAssertEqual(MetadataScrubJPEG.check(Data(ok.bytes)), [])
        assertAccepted(ok.bytes, "D0 ... D7, D0")
        let noWrap = File(head: head, scan: scan(1))
        assertWalkRefuses(noWrap.bytes, .restartIndex, at: noWrap.scanStart + 8 * 3 + 1, "D0 ... D7, D1")
    }

    /// `walkScan`: where a restart marker is due, a marker that is not RSTn, fill or SOS-shaped
    /// data ends the scan early: `truncatedScan` at that marker, from the restart branch (the
    /// suite's short scan reaches the same kind from the end-of-data check, with no DRI).
    func testOtherMarkerWhereARestartIsDueIsRefused() {
        let atEOI = File(head: G.head(16, 16, dri: 1), scan: [0x3F])
        assertWalkRefuses(atEOI.bytes, .truncatedScan, at: atEOI.scanStart + 1, "EOI where FF D0 is due")
        // A table segment where FF D0 is due: the scrubber ends the scan there and reads the DQT as
        // a segment, so the file is clean to it.
        let atDQT = File(head: G.head(16, 16, dri: 1), scan: [0x3F] + G.dqt(1))
        assertWalkRefuses(atDQT.bytes, .truncatedScan, at: atDQT.scanStart + 1, "DQT where FF D0 is due")
    }

    // MARK: after the scan

    /// `walkScan`: after the last MCU only EOI may follow. A segment the scrubber allows after a
    /// scan (a new DQT id, a DHT, a first DRI) is `notEOI` at its FF. The suite reaches only
    /// `secondScan`, `fillByte`, `restartAfterLast` and `extraData` there.
    func testSegmentAfterTheScanIsRefused() {
        for (name, segment) in [("DQT 1", G.dqt(1)), ("DHT AC 1", G.dht(1, 1, [1], [0x00])), ("DRI", G.dri(1))] {
            let f = File(head: G.head(8, 8), scan: [0x3F] + segment)
            assertWalkRefuses(f.bytes, .notEOI, at: f.scanStart + 1, "\(name) after the scan")
        }
    }
}
