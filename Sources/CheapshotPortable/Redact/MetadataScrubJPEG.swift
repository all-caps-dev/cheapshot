// Swift. JPEG segment stripper and allowlist checker (CHE-52; redact engine plan, section 3.5
// and fail-closed rules 10 to 16). Foundation only, so it builds on Windows.
//
// Threat model: these bytes come from our own encoder, drawn from a fresh canvas. The job is to
// remove what ImageIO adds (Exif, XMP, MPF, thumbnails) and to refuse anything unexpected. The
// walk understands a short list of markers and throws on everything else; nothing is kept by
// default.
//
// Accepted grammar: SOI, then segments, then exactly one SOF0 (baseline) or SOF2 (progressive),
// the only two frame types ImageIO writes, then one or more SOS each followed by entropy-coded
// data, then EOI, then end of data. Tables (DQT, DHT, DRI) may also sit between scans, as in
// progressive files. Kept tables are parsed table by table, so their payload holds tables only,
// and the totals are bounded across the file: DQT tables are 8-bit with no zero value and each
// id 0 to 3 is defined once per file (at most 4 tables); each DHT (Tc, Th) pair is defined at
// most once per run (a run is the segment space before the first scan or between two scans, so
// at most 8 tables per run) and at most `maxDHTTables` times in the whole file, with no symbol
// twice in one table; at most one DRI; at most `maxScans` scans. Frame and scan headers are
// checked field by field (precision 8, 1 to 4 components, sampling 1 to 4, table ids 0 to 3,
// scan selectors naming frame components, and spectral and approximation values valid for the
// frame type: baseline Ss 0, Se 63, Ah = Al = 0; progressive DC scans Se 0, AC scans one
// component, refinement Al = Ah - 1, Ah and Al at most 13; CHE-425).
// A JFIF APP0 is kept only straight after SOI, and an ICC APP2 only before the frame header and
// only as one whole profile in a single chunk of at most `maxICCProfileBytes`
// (`isOneICCProfile`); otherwise every ICC chunk is dropped.
import Foundation

public enum MetadataScrubJPEG {
    public enum ScrubError: Error, Equatable, CustomStringConvertible {
        case notJPEG, missingEOI, missingFrame
        case truncated(offset: Int), malformed(offset: Int)
        case secondImage(offset: Int), trailingBytes(offset: Int)
        case unsupportedMarker(UInt8, offset: Int)

        // Kinds, markers and offsets only: never a byte of segment content (plan rule 30).
        public var description: String {
            switch self {
            case .notJPEG: return "not a JPEG (no SOI at offset 0)"
            case .missingEOI: return "no EOI before the end of the data"
            case .missingFrame: return "no frame header (SOFn) before the scan or EOI"
            case .truncated(let o): return "truncated at offset \(o)"
            case .malformed(let o): return "malformed at offset \(o)"
            case .secondImage(let o): return "second SOI at offset \(o)"
            case .trailingBytes(let o): return "bytes after EOI at offset \(o)"
            case .unsupportedMarker(let m, let o): return "unsupported marker \(hex(m)) at offset \(o)"
            }
        }
    }

    /// One thing `check` objects to. `offset` is where the marker's FF sits in the input.
    public struct Violation: Equatable, CustomStringConvertible {
        public enum Kind: String { case structure, segment, secondImage, trailingBytes, thumbnail }
        public let kind: Kind; public let marker: UInt8; public let offset: Int
        public var description: String { "\(kind.rawValue) marker \(hex(marker)) at offset \(offset)" }
    }

    /// Removes what ImageIO adds. Throws on anything it does not fully understand; never returns
    /// its input for bad data. The bytes it returns always pass `check` (rule 16).
    public static func strip(_ data: Data) throws -> Data {
        try strip(data, keepingICC: true, verifiedBy: check)
    }

    /// `strip`, and with `keepingICC: false` the one whole ICC profile plain `strip` keeps goes
    /// too, so no APP2 segment is left at all (CHE-183, CHE-200). For a caller that admits a gray
    /// or Display P3 canvas, before `JPEGScanVerifier.verify`, which refuses any APP2: ImageIO writes an ICC
    /// profile into gray (and Display P3) encodes, and its up to 8,192 bytes are checked only for
    /// a size field and "acsp", so they are a free channel there. Dropping it removes bytes and
    /// adds none; the output passes `check` like plain strip's. Colour: an untagged JPEG is read as
    /// sRGB, so for an sRGB canvas nothing changes (and ImageIO writes no profile there).
    /// `JPEGExit.sealed` admits only sRGB (CHE-187) and keeps plain strip, so a candidate carrying
    /// a profile stays a refusal there rather than being accepted with the profile dropped.
    public static func strip(_ data: Data, keepingICC: Bool) throws -> Data {
        try strip(data, keepingICC: keepingICC, verifiedBy: check)
    }

    /// The real strip. `verify` is `check` in production; tests pass a checker that always objects,
    /// to prove the self-check below is wired in and makes strip throw.
    static func strip(_ data: Data, keepingICC: Bool = true, verifiedBy verify: (Data) -> [Violation]) throws -> Data {
        let bytes = [UInt8](data)   // copy into an array so offsets start at 0 even for a Data slice
        var pieces: [Piece] = []
        try walk(bytes, into: &pieces, keepingICC: keepingICC)

        // A fresh buffer built only from the kept pieces. Fill bytes between segments are not in
        // any piece, so they are not copied either.
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for piece in pieces where piece.dropped == nil {
            out.append(contentsOf: bytes[piece.range])
        }
        let result = Data(out)

        // Rule 16: our own output must pass the allowlist, or nothing is returned.
        if let first = verify(result).first {
            throw ScrubError.malformed(offset: first.offset)
        }
        return result
    }

    /// Empty means allowlist-clean: no metadata segment, and only a bounded number of
    /// non-entropy bytes (tables, frame and scan headers, JFIF, one ICC profile of at most 8 KB).
    /// The entropy-coded scan data is not inspected, so it is not a promise that the file holds
    /// only what ImageIO writes. Input that will not parse always gives at least one violation
    /// (`.structure` for broken structure), never [].
    public static func check(_ data: Data) -> [Violation] {
        check(data, keepingICC: true)
    }

    /// `check`, and with `keepingICC: false` the one whole ICC profile plain `check` accepts is a
    /// violation too (`.segment` at its APP2), so empty means no APP2 at all: what
    /// `strip(_:keepingICC: false)` leaves. For a reader of bytes that must already be
    /// stripped that way, such as `FlatPDFCheck` reading a PDF's image bodies (CHE-416).
    public static func check(_ data: Data, keepingICC: Bool) -> [Violation] {
        let bytes = [UInt8](data)
        var pieces: [Piece] = []
        var failure: ScrubError?
        do { try walk(bytes, into: &pieces, keepingICC: keepingICC) } catch let error as ScrubError {
            failure = error
        } catch {
            failure = .malformed(offset: 0)   // walk only throws ScrubError; this keeps check total
        }

        // Everything strip would drop is a violation, including what was seen before a failure.
        var found = pieces.compactMap { piece -> Violation? in
            guard let kind = piece.dropped else { return nil }
            return Violation(kind: kind, marker: piece.marker, offset: piece.range.lowerBound)
        }
        if let failure { found.append(violation(for: failure, count: bytes.count)) }
        return found
    }

    // MARK: - The walk

    /// One stretch of the input the walk understood. `dropped` is nil for a kept piece, or the
    /// reason it goes. A SOS piece runs from its FF to the end of the scan's entropy data.
    struct Piece {
        let range: Range<Int>
        let marker: UInt8
        var dropped: Violation.Kind?   // var: ICC chunks are judged together at the frame header
    }

    /// One ICC APP2 chunk the walk is keeping for now. `piece` indexes `pieces`; `body` is the
    /// profile bytes after the 14-byte chunk header, as indices into the input.
    struct ICCChunk {
        let piece: Int
        let sequence: Int
        let count: Int
        let body: Range<Int>
    }

    // Totals across the file (review of 9428845: per-segment limits alone let 1000 DQT segments
    // through). The largest values seen in about 2,700 ImageIO encodes on macOS (13 colour
    // spaces, baseline and progressive; review of 05c1441): 1 DRI, 2 DQT tables, 6 DHT tables per
    // file and 4 per run, 10 scans, 4 frame components, and one ICC chunk (Display P3 536 bytes,
    // gray 4,508). Each bound below leaves headroom over those maxima, not over every encoder:
    // the input is our own encoder's output, and a file past a bound is refused, never trusted.
    static let maxDHTTables = 12          // DHT tables in the whole file, across every segment and run
    static let maxScans = 16              // SOS segments in the whole file
    static let maxICCChunks = 1           // the canvas is sRGB; P3 and gray profiles fit one chunk
    static let maxICCProfileBytes = 8192  // reassembled ICC profile size, header included
    static let iccHeaderSize = 128        // an ICC profile header is 128 bytes

    /// Walks the whole input, appending each piece as it is understood, and throws at the first
    /// thing outside the grammar. `pieces` is inout so `check` keeps what came before a throw.
    /// `keepingICC: false` drops the ICC chunks even when they form one profile (strip and check
    /// with that flag only; plain `check` keeps it true).
    static func walk(_ b: [UInt8], into pieces: inout [Piece], keepingICC: Bool = true) throws {
        guard b.count >= 2, b[0] == 0xFF, b[1] == 0xD8 else { throw ScrubError.notJPEG }
        pieces.append(Piece(range: 0..<2, marker: 0xD8, dropped: nil))

        var i = 2            // the next byte to read; always a marker boundary at the loop top
        var frames = 0       // SOFn segments seen; exactly one is allowed
        var scans = 0        // SOS segments seen; at least one before EOI
        var dqtIDs: UInt8 = 0     // bit n set once DQT table id n is defined; each id once per file
        var dhtRun: UInt8 = 0     // bit Tc * 4 + Th set once that pair is defined in this run
        var dhtTables = 0         // DHT tables defined in the whole file
        var restartIntervals = 0  // DRI segments seen; at most one per file
        var components: [UInt8] = []   // the frame's component ids, for checking scan selectors
        var progressive = false        // the frame is SOF2; scan headers are checked against it
        var iccChunks: [ICCChunk] = []   // kept for now, judged as one profile at the frame header

        while true {
            // A marker belongs here. Running out of data between segments means no EOI.
            guard i < b.count else { throw ScrubError.missingEOI }
            guard b[i] == 0xFF else { throw ScrubError.malformed(offset: i) }   // a non-FF byte is not a marker

            // Fill bytes: any number of extra FFs may come before the marker code. Step over them
            // one byte at a time (a two-byte step lands on the wrong byte after an odd count).
            var m = i + 1
            while m < b.count && b[m] == 0xFF { m += 1 }
            guard m < b.count else { throw ScrubError.truncated(offset: i) }
            let marker = b[m]
            let at = m - 1   // the FF right before the marker code; reported offsets point here

            // Fill bytes between segments are a dropped piece: strip does not copy them, and
            // check reports them, so a clean check means strip would change nothing.
            if at > i { pieces.append(Piece(range: i..<at, marker: 0xFF, dropped: .structure)) }

            // Markers with no length field.
            switch marker {
            case 0xD9:   // EOI: the walk ends here, and so must the data.
                guard frames == 1 else { throw ScrubError.missingFrame }
                guard scans >= 1 else { throw ScrubError.malformed(offset: at) }
                pieces.append(Piece(range: at..<(m + 1), marker: marker, dropped: nil))
                let end = m + 1
                guard end == b.count else { throw ScrubError.trailingBytes(offset: end) }
                return
            case 0xD8:   // a second SOI: a second image. Rejected, never skipped.
                throw ScrubError.secondImage(offset: at)
            case 0xD0...0xD7, 0x00:   // RSTn and stuffed zero are scan data, never segment markers
                throw ScrubError.malformed(offset: at)
            default:
                break
            }

            // Only markers on the allowlist get as far as reading a length (rule 14).
            guard isKnownSegment(marker) else { throw ScrubError.unsupportedMarker(marker, offset: at) }

            // Length: two big-endian bytes that count themselves. Bounds-checked before any use
            // (rule 13): under 2 is malformed, past the end is truncated.
            guard m + 3 <= b.count else { throw ScrubError.truncated(offset: at) }
            let length = Int(b[m + 1]) << 8 | Int(b[m + 2])
            guard length >= 2 else { throw ScrubError.malformed(offset: at) }
            let end = m + 1 + length   // one past the segment's last byte
            guard end <= b.count else { throw ScrubError.truncated(offset: at) }
            let payload = b[(m + 3)..<end]   // after the length field

            switch marker {
            case 0xE0:   // APP0: kept only as plain JFIF with no thumbnail, straight after SOI
                var verdict = app0Verdict(payload)
                if verdict == nil && at != 2 { verdict = .segment }   // a later or second JFIF
                pieces.append(Piece(range: at..<end, marker: marker, dropped: verdict))
            case 0xE2:   // APP2: kept only as an ICC profile chunk, before the frame header
                if frames == 0, let (sequence, count) = iccChunkHeader(payload) {
                    // Kept for now; the frame header drops every chunk unless they form one profile.
                    let body = (payload.startIndex + iccIdentifier.count + 2)..<payload.endIndex
                    iccChunks.append(ICCChunk(piece: pieces.count, sequence: sequence, count: count, body: body))
                    pieces.append(Piece(range: at..<end, marker: marker, dropped: nil))
                } else {
                    pieces.append(Piece(range: at..<end, marker: marker, dropped: .segment))
                }
            case 0xE1, 0xE3...0xEF, 0xFE:   // APP1 (Exif, XMP), APP3 to APP15, COM: always dropped
                pieces.append(Piece(range: at..<end, marker: marker, dropped: .segment))
            case 0xDB:   // DQT: quantization tables, kept once every byte is accounted for
                // Each table id is defined once in the whole file, so all DQT segments together
                // hold at most 4 tables of 64 bytes.
                guard let ids = dqtTableIDs(payload), ids & dqtIDs == 0 else { throw ScrubError.malformed(offset: at) }
                dqtIDs |= ids
                pieces.append(Piece(range: at..<end, marker: marker, dropped: nil))
            case 0xC4:   // DHT: Huffman tables, the same, with a per-run and a per-file bound
                guard let (pairs, tables) = dhtTablePairs(payload), pairs & dhtRun == 0,
                      dhtTables + tables <= maxDHTTables else { throw ScrubError.malformed(offset: at) }
                dhtRun |= pairs
                dhtTables += tables
                pieces.append(Piece(range: at..<end, marker: marker, dropped: nil))
            case 0xDD:   // DRI: restart interval, always a 2-byte payload, at most once per file
                guard length == 4 else { throw ScrubError.malformed(offset: at) }
                guard restartIntervals == 0 else { throw ScrubError.malformed(offset: at) }
                restartIntervals += 1
                pieces.append(Piece(range: at..<end, marker: marker, dropped: nil))
            case 0xDA:   // SOS: scan header, then entropy data up to the next real marker
                guard frames == 1 else { throw ScrubError.missingFrame }
                // Ns components, 1 to 4; the header is 6 + 2 * Ns bytes long.
                let ns = Int(payload.first ?? 0)
                guard (1...4).contains(ns), length == 6 + 2 * ns else { throw ScrubError.malformed(offset: at) }
                guard scans < maxScans else { throw ScrubError.malformed(offset: at) }
                guard isValidScanHeader(payload, frameComponents: components, progressive: progressive) else {
                    throw ScrubError.malformed(offset: at)
                }
                let scanEnd = try endOfScan(b, from: end)
                scans += 1
                dhtRun = 0   // a new run: the next scan may use redefined Huffman tables
                pieces.append(Piece(range: at..<scanEnd, marker: marker, dropped: nil))
                i = scanEnd
                continue
            default:   // what is left of isKnownSegment: the frame headers SOF0 and SOF2
                frames += 1
                guard frames == 1 else { throw ScrubError.malformed(offset: at) }   // two frames
                // No ICC chunk is kept after this point, so the set is complete: judge it whole.
                if !keepingICC || !isOneICCProfile(iccChunks, in: b) {
                    for chunk in iccChunks { pieces[chunk.piece].dropped = .segment }
                }
                // Nf components, at least 1; the header is 8 + 3 * Nf bytes long.
                let nf = payload.count >= 6 ? Int(payload[payload.startIndex + 5]) : 0
                guard nf >= 1, length == 8 + 3 * nf else { throw ScrubError.malformed(offset: at) }
                guard let ids = frameComponentIDs(payload) else { throw ScrubError.malformed(offset: at) }
                components = ids
                progressive = marker == 0xC2
                pieces.append(Piece(range: at..<end, marker: marker, dropped: nil))
            }
            i = end
        }
    }

    /// Finds where a scan's entropy data ends: the offset of the FF that starts the next real
    /// marker. Inside a scan, FF 00 (a stuffed zero) and FF D0 to FF D7 (restart markers) are
    /// data; FF FF is a fill byte and advances one; any other FF xx ends the scan. Running out of
    /// data first means the file has no EOI.
    static func endOfScan(_ b: [UInt8], from start: Int) throws -> Int {
        var j = start
        while true {
            guard j < b.count else { throw ScrubError.missingEOI }
            if b[j] != 0xFF { j += 1; continue }
            guard j + 1 < b.count else { throw ScrubError.missingEOI }
            let next = b[j + 1]
            if next == 0x00 || (0xD0...0xD7).contains(next) {
                j += 2           // data
            } else if next == 0xFF {
                j += 1           // fill byte: one at a time
            } else {
                return j         // a marker: the scan ends at its FF
            }
        }
    }

    // MARK: - Allowlists

    /// Markers whose segment the walk knows how to read. Everything else, including TEM, DAC,
    /// JPG, DNL, DHP, EXP, JPGn, reserved codes and every frame type other than SOF0 and SOF2
    /// (ImageIO writes only those two), is `unsupportedMarker`.
    static func isKnownSegment(_ m: UInt8) -> Bool {
        switch m {
        case 0xE0...0xEF, 0xFE: return true          // APPn, COM (read so they can be judged)
        case 0xDB, 0xC4, 0xDD, 0xDA: return true     // DQT, DHT, DRI, SOS
        case 0xC0, 0xC2: return true                 // SOF0 baseline, SOF2 progressive
        default: return false
        }
    }

    /// DQT payload: one or more tables, each a byte Pq<<4 | Tq then 64 one-byte values. Only
    /// Pq 0 (8-bit precision) is accepted: a baseline frame allows nothing else and ImageIO never
    /// writes 16-bit tables, which would double the free bytes a table carries. Tq is 0 to 3, and
    /// a quantizer value of 0 is invalid (the spec requires 1 to 255). The tables must use up the
    /// payload exactly, and each Tq may appear once. Returns the ids defined (bit n for Tq n), or
    /// nil if the payload is not valid; the walk also refuses an id another DQT already defined.
    /// The table values are still free bytes, so this bounds what DQT can carry, not to zero.
    static func dqtTableIDs(_ p: ArraySlice<UInt8>) -> UInt8? {
        guard !p.isEmpty else { return nil }
        var ids: UInt8 = 0   // bit n set once table id n has appeared in this segment
        var k = p.startIndex
        while k < p.endIndex {
            let pq = p[k] >> 4, tq = p[k] & 0x0F
            guard pq == 0, tq <= 3, ids & (1 << tq) == 0 else { return nil }
            ids |= 1 << tq
            k += 1
            guard p.endIndex - k >= 64 else { return nil }          // table cut short
            guard !p[k..<(k + 64)].contains(0) else { return nil }   // a zero quantizer
            k += 64
        }
        return ids   // the loop only ends with k exactly at the end
    }

    /// DHT payload: one or more tables, each a byte Tc<<4 | Th (Tc 0 or 1, Th 0 to 3), 16 code
    /// counts, then exactly as many symbols as the counts add up to (at most 256, one per byte
    /// value), each symbol at most once in its table. The tables must use up the payload exactly,
    /// and each (Tc, Th) pair may appear once.
    /// Returns the pairs defined (bit Tc * 4 + Th) and the table count, or nil if not valid. The
    /// walk adds the cross-segment bounds: each pair once per run, `maxDHTTables` per file.
    static func dhtTablePairs(_ p: ArraySlice<UInt8>) -> (pairs: UInt8, tables: Int)? {
        guard !p.isEmpty else { return nil }
        var pairs: UInt8 = 0   // bit Tc * 4 + Th set once that pair has appeared in this segment
        var tables = 0
        var k = p.startIndex
        while k < p.endIndex {
            let tc = p[k] >> 4, th = p[k] & 0x0F
            guard tc <= 1, th <= 3 else { return nil }
            let bit: UInt8 = 1 << (tc * 4 + th)
            guard pairs & bit == 0 else { return nil }
            pairs |= bit
            tables += 1
            k += 1
            guard p.endIndex - k >= 16 else { return nil }     // counts cut short
            let symbols = p[k..<(k + 16)].reduce(0) { $0 + Int($1) }
            k += 16
            guard symbols <= 256, p.endIndex - k >= symbols else { return nil }
            // Each symbol once per table: a real table lists distinct byte values, so a repeat is
            // only room for free bytes.
            var used = [Bool](repeating: false, count: 256)
            for symbol in p[k..<(k + symbols)] {
                guard !used[Int(symbol)] else { return nil }
                used[Int(symbol)] = true
            }
            k += symbols
        }
        return (pairs, tables)
    }

    /// An ICC APP2 chunk header: "ICC_PROFILE\0", then a sequence number and a chunk count, with
    /// 1 <= sequence <= count. Returns the pair, or nil for just the identifier or a bad pair.
    /// One chunk alone proves little; `isOneICCProfile` judges the chunks together.
    static func iccChunkHeader(_ p: ArraySlice<UInt8>) -> (sequence: Int, count: Int)? {
        guard p.starts(with: iccIdentifier), p.count >= iccIdentifier.count + 2 else { return nil }
        let sequence = Int(p[p.startIndex + iccIdentifier.count])
        let count = Int(p[p.startIndex + iccIdentifier.count + 1])
        return sequence >= 1 && sequence <= count ? (sequence, count) : nil
    }

    /// True when the ICC chunks kept before the frame are exactly one profile: at most
    /// `maxICCChunks` chunks (so today one chunk, 1 of 1), every chunk naming the same count,
    /// sequence numbers 1, 2, ..., count in file order (each exactly once, no gaps, none extra),
    /// and the reassembled bytes a profile of 128 to `maxICCProfileBytes` bytes whose declared
    /// size (its first 4 bytes, big-endian) equals the reassembled length and whose signature at
    /// offset 36 is "acsp". This bounds what a kept profile can carry; it does not parse its tags.
    /// No chunks at all is true: there is nothing to keep or drop.
    static func isOneICCProfile(_ chunks: [ICCChunk], in b: [UInt8]) -> Bool {
        guard let count = chunks.first?.count else { return true }
        guard count <= maxICCChunks, chunks.count == count else { return false }
        for (n, chunk) in chunks.enumerated() where chunk.count != count || chunk.sequence != n + 1 {
            return false
        }
        var profile: [UInt8] = []
        for chunk in chunks { profile.append(contentsOf: b[chunk.body]) }
        guard profile.count >= iccHeaderSize, profile.count <= maxICCProfileBytes else { return false }
        let declared = profile[0..<4].reduce(0) { $0 << 8 | Int($1) }
        return declared == profile.count && Array(profile[36..<40]) == iccSignature
    }

    /// A frame header's component ids, or nil if the header is outside what ImageIO writes:
    /// precision 8, Nf 1 to 4 (the walk has already checked the length is 8 + 3 * Nf), and for
    /// each component a distinct id, sampling factors H and V each 1 to 4, and Tq 0 to 3.
    /// Layout: P, Y (2 bytes), X (2 bytes), Nf, then Nf x (Ci, H<<4 | V, Tq).
    static func frameComponentIDs(_ p: ArraySlice<UInt8>) -> [UInt8]? {
        let s = p.startIndex
        guard p.count >= 6, p[s] == 8 else { return nil }
        let nf = Int(p[s + 5])
        guard (1...4).contains(nf), p.count == 6 + 3 * nf else { return nil }
        var ids: [UInt8] = []
        for n in 0..<nf {
            let c = s + 6 + 3 * n
            let h = p[c + 1] >> 4, v = p[c + 1] & 0x0F
            guard !ids.contains(p[c]), (1...4).contains(h), (1...4).contains(v), p[c + 2] <= 3 else { return nil }
            ids.append(p[c])
        }
        return ids
    }

    /// A scan header valid for its frame type (the walk has already checked Ns is 1 to 4 and the
    /// length is 6 + 2 * Ns). Each selector names a frame component, at most once per scan; the DC
    /// and AC table ids Td and Ta are 0 to 3. Then, per ITU-T T.81 (Table B.3, G.1.1.1) and the
    /// checks libjpeg's decoder makes (CHE-425): baseline (SOF0) is Ss 0, Se 63, Ah = Al = 0.
    /// Progressive (SOF2) has Ah and Al each 0 to 13; a DC scan (Ss 0) has Se 0; an AC scan
    /// (Ss 1 to 63) has Ss <= Se <= 63 and exactly one component; a refinement scan (Ah not 0)
    /// has Al = Ah - 1. Range checks alone let a two-component Ss = Se = 63, Ah = Al = 13 scan
    /// through under SOF0. Layout: Ns, then Ns x (Cs, Td<<4 | Ta), then Ss, Se, Ah<<4 | Al.
    static func isValidScanHeader(_ p: ArraySlice<UInt8>, frameComponents: [UInt8], progressive: Bool) -> Bool {
        let s = p.startIndex
        let ns = Int(p[s])
        var seen: [UInt8] = []
        for n in 0..<ns {
            let c = s + 1 + 2 * n
            let td = p[c + 1] >> 4, ta = p[c + 1] & 0x0F
            guard frameComponents.contains(p[c]), !seen.contains(p[c]), td <= 3, ta <= 3 else { return false }
            seen.append(p[c])
        }
        let ss = p[s + 1 + 2 * ns], se = p[s + 2 + 2 * ns], approx = p[s + 3 + 2 * ns]
        let ah = approx >> 4, al = approx & 0x0F
        guard progressive else { return ss == 0 && se == 63 && approx == 0 }
        guard ah <= 13, al <= 13, ah == 0 || al == ah - 1 else { return false }
        return ss == 0 ? se == 0 : ss <= se && se <= 63 && ns == 1
    }

    static let jfifIdentifier: [UInt8] = Array("JFIF".utf8) + [0]
    static let jfxxIdentifier: [UInt8] = Array("JFXX".utf8) + [0]
    static let iccIdentifier: [UInt8] = Array("ICC_PROFILE".utf8) + [0]
    static let iccSignature: [UInt8] = Array("acsp".utf8)

    /// nil (keep) only for "JFIF\0" plus exactly 9 bytes whose last two (the thumbnail width and
    /// height) are both 0: a segment of length 16. Otherwise the reason it is dropped.
    static func app0Verdict(_ p: ArraySlice<UInt8>) -> Violation.Kind? {
        if p.starts(with: jfxxIdentifier) { return .thumbnail }   // JFIF extension: a thumbnail
        guard p.starts(with: jfifIdentifier), p.count >= 14 else { return .segment }
        let thumbW = p[p.startIndex + 12], thumbH = p[p.startIndex + 13]
        if thumbW != 0 || thumbH != 0 { return .thumbnail }
        return p.count == 14 ? nil : .segment   // anything after the 14 bytes is not plain JFIF
    }

    /// The violation `check` reports when the walk stops on an error.
    static func violation(for error: ScrubError, count: Int) -> Violation {
        switch error {
        case .secondImage(let o): return Violation(kind: .secondImage, marker: 0xD8, offset: o)
        case .trailingBytes(let o): return Violation(kind: .trailingBytes, marker: 0, offset: o)
        case .unsupportedMarker(let m, let o): return Violation(kind: .segment, marker: m, offset: o)
        case .notJPEG: return Violation(kind: .structure, marker: 0, offset: 0)
        case .missingEOI: return Violation(kind: .structure, marker: 0xD9, offset: count)
        case .missingFrame: return Violation(kind: .structure, marker: 0xC0, offset: 0)
        case .truncated(let o), .malformed(let o): return Violation(kind: .structure, marker: 0, offset: o)
        }
    }
}

/// "0xE1": a marker code as two uppercase hex digits. Avoids String(format:) to stay plain Swift.
private func hex(_ m: UInt8) -> String {
    let digits = String(m, radix: 16, uppercase: true)
    return "0x" + (digits.count == 1 ? "0" + digits : digits)
}
