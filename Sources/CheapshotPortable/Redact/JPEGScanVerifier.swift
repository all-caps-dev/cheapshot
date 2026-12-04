// Swift. Strict baseline JPEG scan walk (CHE-145). Foundation only, so it builds on Windows.
//
// MetadataScrubJPEG proves a JPEG's segment structure but never decodes the entropy-coded scan,
// so any bytes inside a scan pass it (the card's probe: 5,900 text bytes before EOI, and a file
// whose "scan" was only text). This file is the second gate for the redact lane's JPEG exit
// (`JPEGExit.sealed`), run on `MetadataScrubJPEG.strip`'s output.
//
// Design: option 1c of docs/analysis/CHE-145-jpeg-scan-exit.md (branch dsn2/CHE-145), with every
// correction from the card's review comment and the build plan (che-open PLAN.md, group D).
import Foundation

/// A strict walk of a baseline JPEG's one scan, for files our own encoder wrote.
///
/// What a pass proves, beyond what `MetadataScrubJPEG.check` already proves (it runs first):
/// - The frame is baseline (SOF0). Progressive (SOF2) is refused outright, with no fallback.
/// - There is exactly one scan, it covers every frame component, and it has the baseline
///   parameters (Ss 0, Se 63, Ah 0, Al 0, Huffman tables 0 or 1). EOI comes right after it.
/// - Every Huffman code in the scan is legal for the file's own tables, every symbol is in range,
///   no run passes coefficient 63, and no zero run (ZRL) ends a block.
/// - The scan holds exactly the number of MCUs the frame header names, with a restart marker in
///   order (D0 to D7) after every DRI interval but the last, and nothing else: each restart marker
///   and the end of the scan are reached on a byte edge padded with 1-bits, and there is no fill
///   byte (FF FF) anywhere in the scan.
/// - Every defined table is used: each DQT by a frame component, each DHT by the scan.
/// - A JFIF APP0, if present, is exactly the 14-byte payload ImageIO writes.
/// - There is no ICC profile: an APP2 segment is refused (`.icc`), even the one whole profile
///   plain `MetadataScrubJPEG.strip` keeps, since its up to 8,192 bytes are checked only for a
///   size field and "acsp". ImageIO writes a profile into every gray encode, so plain strip, then
///   `verify`, refuses one; a caller that admits gray strips with
///   `MetadataScrubJPEG.strip(_:keepingICC: false)` first (CHE-183, CHE-200). `JPEGExit.sealed`
///   admits only an sRGB canvas (CHE-187), whose encode carries no profile, so it keeps plain strip
///   and a candidate that carries a profile is refused there (`jpeg:scan:icc`).
///
/// So a pass proves "no appended or out-of-structure bytes", not "no extra bytes". Every byte sits
/// in a field a baseline decode reads, but some of those fields are bounded free channels: DQT
/// values, Huffman code lengths and symbol order, and coefficient values. The lane closes those by
/// re-encoding the approved canvas, not by this walk.
///
/// What it does not prove:
/// - That the bytes are the encoder's own. Any legal sequence of coefficients passes, so data
///   hidden in coefficient values (for example their low bits) is not seen. The exit's promise
///   against that comes from re-encoding the approved canvas, not from this walk.
/// - Coefficient values are not checked at all: no dequantization, no IDCT, no pixels.
/// - Table contents are bounded (ranges, every table used), not compared with ImageIO's.
public enum JPEGScanVerifier {
    /// Why a file was refused. Carries a kind and an offset into the input, never a byte of content
    /// (the same rule as `MetadataScrubJPEG.ScrubError`).
    public struct ScanError: Error, Equatable, CustomStringConvertible {
        public enum Kind: String {
            /// `MetadataScrubJPEG.check` objects; the offset is its first violation's.
            case notClean
            /// A SOF2 frame. Progressive scans are not walked, and not let through either.
            case progressive
            /// A segment this walk does not expect (check flags these first, so this is a backstop).
            case unexpectedSegment
            /// The APP0 payload is not `jfifAPP0Payload`.
            case jfif
            /// An APP2 segment (an ICC profile chunk). Refused whatever it holds. Offset: its FF.
            case icc
            /// A frame with width or height 0.
            case badFrame
            /// A Huffman table with no codes, too many codes for its lengths (over-subscribed), or
            /// the all-ones code T.81 reserves. Offset: the table's class/id byte.
            case badTable
            /// A Huffman symbol out of range: DC above 11; AC size above 10, or size 0 with a run
            /// other than 0 (EOB) or 15 (ZRL). Offset: the symbol byte.
            case badSymbol
            /// A DQT no frame component names, or a DHT the scan does not name. Offset: the table's first byte.
            case unusedTable
            /// A frame component or the scan names a table nobody defined.
            case missingTable
            /// Ss, Se, Ah, Al or a Huffman table id outside baseline.
            case notBaseline
            /// The scan does not cover every frame component.
            case scanSet
            /// More than 10 blocks in one MCU.
            case tooManyBlocks
            /// Bits that are no code in the table. Offset: the byte holding the code's first bit.
            case badCode
            /// An AC run that passes coefficient 63.
            case runPastBlock
            /// A ZRL with no nonzero coefficient after it in its block. Offset: that ZRL's first byte.
            case zrlBeforeEnd
            /// A 0 bit where padding before a marker must be 1-bits.
            case padding
            /// Data bytes after the last MCU.
            case extraData
            /// A fill byte (FF FF) inside the scan.
            case fillByte
            /// Data, or no marker, where a restart marker is due.
            case restartMissing
            /// A restart marker with the wrong index.
            case restartIndex
            /// A restart marker inside an MCU, or at an MCU edge where none is due.
            case restartMisplaced
            /// A restart marker after the last MCU.
            case restartAfterLast
            /// A marker before the last MCU: the scan is shorter than the frame says.
            case truncatedScan
            /// A second SOS after the scan.
            case secondScan
            /// Any other marker after the scan where EOI must be.
            case notEOI
        }
        public let kind: Kind
        public let offset: Int
        public init(_ kind: Kind, at offset: Int) { self.kind = kind; self.offset = offset }
        public var description: String { "\(kind.rawValue) at offset \(offset)" }
    }

    /// The JFIF APP0 payload ImageIO writes: "JFIF\0", version 1.1, units 0 (aspect ratio),
    /// density 72 x 72, no thumbnail. Measured constant across 140 encodes on macOS 27.2.1 (sRGB
    /// and gray, 1x1 to 2400x1990, quality 0.5 to 1.0, noise and flat;
    /// plan-probe-scripts/jpegfacts.swift). The scrubber keeps any 14-byte JFIF with no thumbnail,
    /// which leaves 7 bytes (version, units, density) free (card comment 1); pinning closes them.
    /// The redact lane re-measures this on its own canvas before wiring the verifier in.
    public static let jfifAPP0Payload: [UInt8] = [0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00,
                                                  0x00, 0x48, 0x00, 0x48, 0x00, 0x00]

    /// T.81 B.2.3: an interleaved MCU holds at most 10 blocks. The scrubber allows H and V up to 4.
    public static let maxBlocksPerMCU = 10

    /// Walks the file and returns the offset of EOI's FF (the scan's end), or throws.
    @discardableResult
    public static func verify(_ data: Data) throws -> Int {
        // The scrubber's allowlist first: SOI, known segments with sound lengths, one frame, no
        // metadata, no fill bytes between segments, EOI as the last two bytes. Everything below
        // leans on that, so the walk stays short.
        if let first = MetadataScrubJPEG.check(data).first {
            throw ScanError(.notClean, at: first.offset)
        }
        let bytes = [UInt8](data)
        return try bytes.withUnsafeBufferPointer { try walkSegments($0) }
    }

    // MARK: - Segments

    struct Component { let id: UInt8; let h: Int; let v: Int; let tq: Int }
    struct Frame { let width: Int; let height: Int; let components: [Component]; let offset: Int }

    /// Reads segments from SOI to the scan, collecting tables, the restart interval and the frame,
    /// then hands over to `walkScan` at the SOS.
    static func walkSegments(_ b: UnsafeBufferPointer<UInt8>) throws -> Int {
        var i = 2
        var frame: Frame?
        var dqt: [Int: Int] = [:]                       // table id -> offset of its Pq/Tq byte
        var dht: [Int: (HuffmanTable, Int)] = [:]      // Tc * 4 + Th -> table, offset of its Tc/Th byte
        var restartInterval = 0
        while true {
            guard i + 4 <= b.count, b[i] == 0xFF else { throw ScanError(.unexpectedSegment, at: i) }
            let marker = b[i + 1]
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            let p = i + 4, end = i + 2 + length   // payload start; one past the segment
            guard length >= 2, end <= b.count else { throw ScanError(.unexpectedSegment, at: i) }
            switch marker {
            case 0xE0:   // JFIF: the scrubber kept it, so it sits at offset 2 with no thumbnail
                guard length - 2 == jfifAPP0Payload.count,
                      jfifAPP0Payload.indices.allSatisfy({ b[p + $0] == jfifAPP0Payload[$0] })
                else { throw ScanError(.jfif, at: i) }
            case 0xE2:   // ICC: plain strip keeps one whole profile, strip(keepingICC: false) drops it; this gate refuses it
                throw ScanError(.icc, at: i)
            case 0xDB:   // DQT: 8-bit tables only (the scrubber checked), so 1 + 64 bytes each
                var k = p
                while k < end { dqt[Int(b[k] & 0x0F)] = k; k += 65 }
            case 0xC4:   // DHT: one or more tables, each built and range-checked here
                var k = p
                while k < end {
                    let (table, next) = try HuffmanTable.parse(b, at: k)
                    dht[Int(b[k] >> 4) * 4 + Int(b[k] & 0x0F)] = (table, k)
                    k = next
                }
            case 0xDD:   // DRI: restart interval in MCUs; 0 means no restart markers
                restartInterval = Int(b[p]) << 8 | Int(b[p + 1])
            case 0xC0:   // SOF0: P, Y, X, Nf, then Nf x (Ci, H<<4 | V, Tq)
                let height = Int(b[p + 1]) << 8 | Int(b[p + 2]), width = Int(b[p + 3]) << 8 | Int(b[p + 4])
                guard width > 0, height > 0 else { throw ScanError(.badFrame, at: i) }
                let components = (0..<Int(b[p + 5])).map { n -> Component in
                    let c = p + 6 + 3 * n
                    return Component(id: b[c], h: Int(b[c + 1] >> 4), v: Int(b[c + 1] & 0x0F), tq: Int(b[c + 2]))
                }
                frame = Frame(width: width, height: height, components: components, offset: i)
            case 0xC2:
                throw ScanError(.progressive, at: i)
            case 0xDA:
                guard let frame else { throw ScanError(.unexpectedSegment, at: i) }
                return try walkScan(b, sos: i, payload: p, scanStart: end, frame: frame, dqt: dqt, dht: dht,
                                    restartInterval: restartInterval)
            default:
                throw ScanError(.unexpectedSegment, at: i)
            }
            i = end
        }
    }

    // MARK: - Huffman tables

    /// One canonical Huffman table (T.81 Annex C). Codes are assigned in order of length, and
    /// within a length in symbol order, each code one more than the last and shifted left by one
    /// bit at each new length. So for each length L the codes are one run of values from
    /// `first[L]`, which is what the decoder needs; `fast` looks up the short codes in one step.
    final class HuffmanTable {
        static let fastBits = 9
        var first = [Int](repeating: 0, count: 17)        // first code of length L
        var count = [Int](repeating: 0, count: 17)        // how many codes have length L
        var index = [Int](repeating: 0, count: 17)        // where length L's symbols start
        var prefixLimit = [Int](repeating: -1, count: 17) // largest L-bit start of any code
        var maxLength = 0
        var symbols: [UInt8] = []
        /// Indexed by the next `fastBits` bits: (length << 8) | symbol, or 0 when no code of at
        /// most `fastBits` bits starts there.
        var fast = [UInt16](repeating: 0, count: 1 << fastBits)

        /// Parses the table whose Tc/Th byte is at `k`, refusing what a baseline encoder never
        /// writes. Returns the table and the offset just past it.
        static func parse(_ b: UnsafeBufferPointer<UInt8>, at k: Int) throws -> (HuffmanTable, Int) {
            let t = HuffmanTable()
            let isDC = b[k] >> 4 == 0
            var total = 0
            for L in 1...16 { t.count[L] = Int(b[k + L]); total += t.count[L] }
            guard total > 0 else { throw ScanError(.badTable, at: k) }
            let s = k + 17
            t.symbols = Array(b[s..<(s + total)])
            for (n, symbol) in t.symbols.enumerated() {
                // DC symbols are size categories 0 to 11 (8-bit samples). AC symbols are a run
                // (high nibble) and a size 1 to 10 (low nibble), or EOB (0x00) or ZRL (0xF0).
                let ok = isDC ? symbol <= 11 : (symbol == 0x00 || symbol == 0xF0 || (1...10).contains(symbol & 0x0F))
                guard ok else { throw ScanError(.badSymbol, at: s + n) }
            }
            // Assign the codes. After the codes of length L, `code` is the next free L-bit value;
            // past the all-ones value means over-subscribed, at it means the last code was all
            // ones (reserved, T.81 C). Either way, refused.
            var code = 0, next = 0
            for L in 1...16 {
                t.first[L] = code
                t.index[L] = next
                code += t.count[L]
                next += t.count[L]
                guard code < 1 << L else { throw ScanError(.badTable, at: k) }
                if t.count[L] > 0 { t.maxLength = L }
                code <<= 1
            }
            // Every code longer than L starts with an L-bit value up to the last code's start.
            let last = t.first[t.maxLength] + t.count[t.maxLength] - 1
            for L in 1...t.maxLength { t.prefixLimit[L] = last >> (t.maxLength - L) }
            for L in 1...min(fastBits, t.maxLength) {
                for j in 0..<t.count[L] {
                    let entry = UInt16(L << 8) | UInt16(t.symbols[t.index[L] + j])
                    let lo = (t.first[L] + j) << (fastBits - L), hi = (t.first[L] + j + 1) << (fastBits - L)
                    for e in lo..<hi { t.fast[e] = entry }
                }
            }
            return (t, s + total)
        }
    }

    // MARK: - The scan

    /// Reads entropy-coded bits MSB first. Inside a scan a data byte FF is written FF 00 (byte
    /// stuffing); any other FF xx is a marker, and loading stops there. Bits are left-aligned in
    /// `acc`, so the next bit is bit 63 and unused bits are always 0.
    struct BitReader {
        let b: UnsafeBufferPointer<UInt8>
        var pos: Int            // next byte to load; once `stopped`, the FF of the marker
        var acc: UInt64 = 0
        var nbits = 0           // real bits in `acc`
        var stopped = false

        init(_ b: UnsafeBufferPointer<UInt8>, at start: Int) { self.b = b; pos = start }

        /// Loads whole bytes until at least 57 bits are held or a marker is reached.
        mutating func fill() {
            while nbits <= 56 && !stopped {
                guard pos < b.count else { stopped = true; break }
                let byte = b[pos]
                if byte == 0xFF {
                    guard pos + 1 < b.count, b[pos + 1] == 0x00 else { stopped = true; break }
                    pos += 2
                } else {
                    pos += 1
                }
                acc |= UInt64(byte) << UInt64(56 - nbits)
                nbits += 8
            }
        }

        func peek(_ n: Int) -> Int { Int(truncatingIfNeeded: acc >> UInt64(64 - n)) }
        mutating func skip(_ n: Int) { acc <<= UInt64(n); nbits -= n }
        /// True when the next `n` bits are all 1 (padding). True for n = 0.
        func onesAhead(_ n: Int) -> Bool { n == 0 || peek(n) == (1 << n) - 1 }

        /// The offset of the data byte `k` bytes back from `from` (a stuffed FF 00 is one data
        /// byte). Loaded bytes never span a restart marker, so this never walks across one.
        func offsetBack(_ k: Int, from: Int) -> Int {
            var p = from
            for _ in 0..<k { p -= (p >= 2 && b[p - 1] == 0x00 && b[p - 2] == 0xFF) ? 2 : 1 }
            return p
        }
        /// The offset of the byte that holds the next bit, from a saved (pos, nbits).
        func byteOfNextBit(pos: Int, nbits: Int) -> Int { offsetBack((nbits + 7) / 8, from: pos) }

        /// The error for running into the marker at `pos` before an MCU was complete.
        func markerError() -> ScanError {
            guard stopped, pos + 1 < b.count else { return ScanError(.truncatedScan, at: pos) }
            switch b[pos + 1] {
            case 0xFF: return ScanError(.fillByte, at: pos)
            case 0xD0...0xD7: return ScanError(.restartMisplaced, at: pos)
            default: return ScanError(.truncatedScan, at: pos)
            }
        }

        /// Decodes one Huffman symbol. A code cut short by a marker is the marker's error; bits
        /// that cannot start any code are `badCode`.
        mutating func decode(_ t: HuffmanTable) throws -> Int {
            if nbits < 27 { fill() }   // 16 code bits + 11 value bits; less only at a marker
            let entry = t.fast[peek(HuffmanTable.fastBits)]
            if entry != 0 {
                let length = Int(entry >> 8)
                // Unused bits are 0, so a hit longer than the real bits means the real bits are
                // the start of that code, and a marker cut it short.
                guard length <= nbits else { throw markerError() }
                skip(length)
                return Int(entry & 0xFF)
            }
            // Longer codes, or bits that are no code: one length at a time (T.81 F.2.2.3).
            for L in 1...t.maxLength {
                guard L <= nbits else { throw markerError() }
                let code = peek(L)
                let d = code - t.first[L]
                if d >= 0 && d < t.count[L] {
                    skip(L)
                    return Int(t.symbols[t.index[L] + d])
                }
                if code > t.prefixLimit[L] { throw ScanError(.badCode, at: byteOfNextBit(pos: pos, nbits: nbits)) }
            }
            throw ScanError(.badCode, at: byteOfNextBit(pos: pos, nbits: nbits))
        }

        /// Skips `n` raw value bits after a symbol.
        mutating func take(_ n: Int) throws {
            guard n <= nbits else { throw markerError() }
            skip(n)
        }

        /// At a restart marker or the end of the scan: the rest of the current byte must be
        /// 1-bits, and no whole data byte may be left. Returns nothing; throws `padding`, or
        /// `whole` at the first leftover byte.
        mutating func finishByte(whole: ScanError.Kind) throws {
            let partial = nbits & 7
            guard onesAhead(partial) else { throw ScanError(.padding, at: byteOfNextBit(pos: pos, nbits: nbits)) }
            if nbits >= 8 { throw ScanError(whole, at: offsetBack(nbits / 8, from: pos)) }
            acc = 0
            nbits = 0
        }
    }

    /// Checks the scan header against the frame and the tables, then decodes every MCU.
    static func walkScan(_ b: UnsafeBufferPointer<UInt8>, sos: Int, payload p: Int, scanStart: Int, frame: Frame,
                         dqt: [Int: Int], dht: [Int: (HuffmanTable, Int)], restartInterval: Int) throws -> Int {
        // SOS: Ns, then Ns x (Cs, Td<<4 | Ta), then Ss, Se, Ah<<4 | Al.
        let ns = Int(b[p])
        let selectors = (0..<ns).map { (id: b[p + 1 + 2 * $0], td: Int(b[p + 2 + 2 * $0] >> 4), ta: Int(b[p + 2 + 2 * $0] & 0x0F)) }
        guard b[p + 1 + 2 * ns] == 0, b[p + 2 + 2 * ns] == 63, b[p + 3 + 2 * ns] == 0,
              selectors.allSatisfy({ $0.td <= 1 && $0.ta <= 1 }) else { throw ScanError(.notBaseline, at: sos) }
        // One scan covers every component (the scrubber checked the selectors are distinct
        // frame components). ImageIO writes exactly this; a set of several scans is refused.
        let scanComponents = selectors.compactMap { s in frame.components.first { $0.id == s.id } }
        guard ns == frame.components.count, scanComponents.count == ns else { throw ScanError(.scanSet, at: sos) }
        if ns > 1 && scanComponents.reduce(0, { $0 + $1.h * $1.v }) > maxBlocksPerMCU {
            throw ScanError(.tooManyBlocks, at: sos)
        }

        // Every table named is defined, and every table defined is named.
        guard frame.components.allSatisfy({ dqt[$0.tq] != nil }) else { throw ScanError(.missingTable, at: frame.offset) }
        guard selectors.allSatisfy({ dht[$0.td] != nil && dht[4 + $0.ta] != nil }) else { throw ScanError(.missingTable, at: sos) }
        let namedDQT = Set(frame.components.map { $0.tq })
        let namedDHT = Set(selectors.flatMap { [$0.td, 4 + $0.ta] })
        let unused = dqt.filter { !namedDQT.contains($0.key) }.map { $0.value }
            + dht.filter { !namedDHT.contains($0.key) }.map { $0.value.1 }
        if let first = unused.min() { throw ScanError(.unusedTable, at: first) }

        // MCU geometry (T.81 A.2). A one-component scan is non-interleaved: one block per MCU,
        // over that component's own block grid, whatever its H and V. A scan of several
        // components is interleaved: each MCU covers 8*Hmax x 8*Vmax pixels and holds H x V
        // blocks of each component, in scan order.
        let hmax = frame.components.map { $0.h }.max()!, vmax = frame.components.map { $0.v }.max()!
        func ceilDiv(_ a: Int, _ d: Int) -> Int { (a + d - 1) / d }
        var mcus: Int
        var blocks: [(dc: HuffmanTable, ac: HuffmanTable)] = []   // one entry per block of an MCU
        if ns == 1 {
            let c = scanComponents[0]
            mcus = ceilDiv(frame.width * c.h, 8 * hmax) * ceilDiv(frame.height * c.v, 8 * vmax)
            blocks = [(dht[selectors[0].td]!.0, dht[4 + selectors[0].ta]!.0)]
        } else {
            mcus = ceilDiv(frame.width, 8 * hmax) * ceilDiv(frame.height, 8 * vmax)
            for (c, s) in zip(scanComponents, selectors) {
                for _ in 0..<(c.h * c.v) { blocks.append((dht[s.td]!.0, dht[4 + s.ta]!.0)) }
            }
        }

        var r = BitReader(b, at: scanStart)
        var restartIndex = 0
        for mcu in 0..<mcus {
            // Restart marker (DRI > 0): after every `restartInterval` MCUs but the last, the
            // encoder pads to a byte edge with 1-bits and writes FF D0 to FF D7 in turn.
            if restartInterval > 0 && mcu > 0 && mcu % restartInterval == 0 {
                try r.finishByte(whole: .restartMissing)
                let m = r.pos
                guard m + 1 < b.count, b[m] == 0xFF, b[m + 1] != 0x00 else { throw ScanError(.restartMissing, at: m) }
                switch b[m + 1] {
                case 0xFF: throw ScanError(.fillByte, at: m)
                case 0xD0...0xD7:
                    guard b[m + 1] == 0xD0 + UInt8(restartIndex & 7) else { throw ScanError(.restartIndex, at: m) }
                default: throw ScanError(.truncatedScan, at: m)
                }
                restartIndex += 1
                r.pos = m + 2
                r.stopped = false
            }
            // Only padding left before a marker: the scan ended early. (All-ones is never a whole
            // code, so this cannot cut short an MCU that could have decoded.)
            if r.nbits < 8 { r.fill() }
            if r.stopped && r.nbits < 8 && r.onesAhead(r.nbits) { throw r.markerError() }
            for block in blocks { try walkBlock(&r, dc: block.dc, ac: block.ac) }
        }

        // After the last MCU: 1-bit padding to the byte edge, then EOI and nothing else. The
        // scrubber's `endOfScan` stops at the first FF that is not FF 00, a restart marker or a
        // fill byte; with those refused or consumed above, it agrees with the offset found here.
        try r.finishByte(whole: .extraData)
        let m = r.pos
        guard m + 1 < b.count, b[m] == 0xFF, b[m + 1] != 0x00 else { throw ScanError(.extraData, at: m) }
        switch b[m + 1] {
        case 0xD9: return m
        case 0xFF: throw ScanError(.fillByte, at: m)
        case 0xD0...0xD7: throw ScanError(.restartAfterLast, at: m)
        case 0xDA: throw ScanError(.secondScan, at: m)
        default: throw ScanError(.notEOI, at: m)
        }
    }

    /// One 8x8 block: 64 coefficients in zigzag order. The DC coefficient is a Huffman-coded size
    /// category and that many value bits. The 63 AC coefficients are Huffman-coded (run, size)
    /// pairs: `run` zeros, then a coefficient of `size` value bits; EOB ends the block early, and
    /// ZRL stands for 16 zeros. Only the bit counts matter here; no value is computed.
    @inline(__always)
    static func walkBlock(_ r: inout BitReader, dc: HuffmanTable, ac: HuffmanTable) throws {
        try r.take(try r.decode(dc))
        var k = 1                                    // the next AC coefficient, 1 to 63
        var zrl: (pos: Int, nbits: Int)? = nil       // where the first ZRL with no coefficient after it began
        while k < 64 {
            let at = (pos: r.pos, nbits: r.nbits)
            let rs = try r.decode(ac)
            let run = rs >> 4, size = rs & 0x0F
            if size == 0 {
                if run == 0 { break }                // EOB (the table check left only 0 and 15 here)
                guard k + 16 <= 64 else { throw ScanError(.runPastBlock, at: r.byteOfNextBit(pos: at.pos, nbits: at.nbits)) }
                k += 16
                if zrl == nil { zrl = at }
                continue
            }
            k += run
            guard k <= 63 else { throw ScanError(.runPastBlock, at: r.byteOfNextBit(pos: at.pos, nbits: at.nbits)) }
            try r.take(size)
            k += 1
            zrl = nil
        }
        // An encoder writes EOB in place of trailing zeros, so a ZRL that only leads to EOB or
        // the end of the block is a choice no encoder makes: refused.
        if let z = zrl { throw ScanError(.zrlBeforeEnd, at: r.byteOfNextBit(pos: z.pos, nbits: z.nbits)) }
    }
}
