import Foundation
// CGRect and CGFloat come from CoreGraphics on Apple platforms and from Foundation itself on
// Windows and Linux, as in Layout.swift.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Swift. Banded OCR (CHE-133, CHE-203): a tall image is read once whole and once more as
// full-width horizontal bands at native scale, so small text the whole-image request drops
// (Vision's text-height floor scales with the image) is read in a band. Bands are full width on
// purpose: no vertical seam ever exists, so a keyword and its value on one line always land in
// the same request. This file is the pure half (where the bands go, how their lines merge);
// `OCR.recognize` runs the requests.
public enum Bands {
    /// Band height in pixels: the largest height that passed gate G1 (rows covered, secret rows
    /// covered, not thin) on all four fixtures in two consecutive runs
    /// (`OCRBandingMeasurementTests`, which asserts this value).
    public static let height = 512
    /// How far consecutive bands overlap. A line up to `overlap - 2 * edge` tall is uncut in at
    /// least one band (the seam proof in BandsTests).
    public static let overlap = 192
    /// A band line within this many pixels of an interior band edge may be cut off by the crop.
    public static let edge: CGFloat = 3
    /// More bands than this throws: 40 bands at the chosen height is the tallest image read.
    public static let maxBands = 40
    /// Distance between band tops.
    public static var stride: Int { height - overlap }

    /// The band tops for an image `imageHeight` pixels tall, each band `bandHeight` tall. Empty
    /// when the image fits in one band: such an image takes the unbanded path byte for byte.
    /// The last band is anchored to the bottom, so every band has the full height. The caller
    /// refuses a plan longer than `maxBands`.
    public static func plan(height imageHeight: Int, bandHeight: Int = height) -> [Int] {
        guard imageHeight > bandHeight, bandHeight > overlap else { return [] }
        var tops: [Int] = []
        var t = 0
        while t + bandHeight < imageHeight {
            tops.append(t)
            t += bandHeight - overlap
        }
        tops.append(imageHeight - bandHeight)
        return tops
    }

    /// A band line is cut when it sits within `edge` of an interior band edge (an edge that is
    /// not the image's own edge): the crop may have sliced its glyphs.
    static func isCut(_ box: CGRect, top: Int, bandHeight: Int, imageHeight: Int) -> Bool {
        let t = CGFloat(top), b = CGFloat(top + bandHeight)
        let topInterior = top > 0, bottomInterior = top + bandHeight < imageHeight
        return (topInterior && box.minY < t + edge) || (bottomInterior && box.maxY > b - edge)
    }

    /// The merged page and the readings rules 3 and 4 set aside.
    public struct Merged: Equatable {
        public var lines: [OCRLine]
        public var alternates: [OCRLine]
    }

    /// Merges the whole-image pass with the band passes (boxes already in full-image pixels):
    /// 1. every whole-pass line is kept verbatim and in order, first;
    /// 2. a band line cut by an interior band edge is dropped;
    /// 3. an uncut band line is added only when the whole-pass lines cover less than half its box;
    ///    a covered one stays off the page, but when no whole-pass line overlapping it carries its
    ///    exact text it goes to `alternates` (Neon N1-1: the downscaled whole pass can misspell a
    ///    row the native-scale band read right, and mask must still see the band's reading);
    /// 4. two added lines from different bands that overlap at least half the smaller box are one
    ///    line: the reading whose centre is farther from its band's edges is kept, and the other,
    ///    when its text differs, goes to `alternates` (a duplicate between two lines of a
    ///    multi-line secret would break the cross-line match). When either band read the row as
    ///    pieces, the row is decided whole: the later band's lines replace every added line they
    ///    overlap only when each of them beats each line it overlaps, else the earlier reading
    ///    stays and the later lines are the alternates (CHE-223 for an earlier band's pieces,
    ///    CHE-397 for a later band's: a lone winning piece left the losing piece's text off the
    ///    page). Any two bands,
    ///    not only adjacent ones: the last band is anchored to the bottom, so it can sit a few
    ///    pixels below the band before it and one line can be held by three bands
    ///    (BandsDifferentialTests found it);
    /// 5. a cut line that no kept line covers by at least half (a line taller than the overlap,
    ///    which is cut in every band) is kept with confidence 0, so mask paints it and the text
    ///    path drops it at the floor.
    /// Added lines follow the whole pass in band order; every consumer sorts.
    public static func merge(whole: [OCRLine], bands: [(top: Int, lines: [OCRLine])], imageHeight: Int,
                             bandHeight: Int = height) -> Merged {
        let wholeBoxes = whole.map(\.bbox)
        typealias Added = (line: OCRLine, band: Int, margin: CGFloat)
        var added: [Added] = []
        var alternates: [OCRLine] = []
        var cut: [OCRLine] = []
        for (k, band) in bands.enumerated() {
            let top = CGFloat(band.top), bottom = CGFloat(band.top + bandHeight)
            // This band's lines that rules 2 and 3 let through, in reading order.
            var fresh: [Added] = []
            for line in band.lines {
                if isCut(line.bbox, top: band.top, bandHeight: bandHeight, imageHeight: imageHeight) {
                    cut.append(line)
                    continue
                }
                guard coveredShare(line.bbox, by: wholeBoxes) < 0.5 else {
                    if !whole.contains(where: { $0.text == line.text && overlaps($0.bbox, line.bbox) }) {
                        alternates.append(line)
                    }
                    continue
                }
                fresh.append((line, k, min(line.bbox.midY - top, bottom - line.bbox.midY)))
            }
            // Rule 4, one row at a time. A row is this band's lines and the earlier bands' added
            // lines linked by half-overlaps, decided together: either band may have read the row
            // as pieces. Every added line a band line overlaps counts, not only the first
            // (CHE-223: replacing one piece left the rest as duplicate lines), and every piece of
            // this band counts (CHE-397: a later band's piece that beat a one-line reading on its
            // own replaced it, and the losing piece's text left the page).
            func matches(_ p: Int) -> [Int] {
                added.indices.filter { added[$0].band != k && overlapsHalf(added[$0].line.bbox, fresh[p].line.bbox) }
            }
            var decided = Set<Int>()
            for i in fresh.indices where !decided.contains(i) {
                // Grow the row: this band's lines (`P`) and the earlier bands' added lines they
                // overlap (`M`). Indices in `M` hold until this row is decided.
                var P: Set<Int> = [i], M = Set(matches(i)), grown = true
                while grown {
                    grown = false
                    for p in fresh.indices where !P.contains(p) && !decided.contains(p)
                        && M.contains(where: { overlapsHalf(added[$0].line.bbox, fresh[p].line.bbox) }) {
                        P.insert(p)
                        M.formUnion(matches(p))
                        grown = true
                    }
                }
                decided.formUnion(P)
                let pieces = P.sorted(), olds = M.sorted()
                guard let first = olds.first else {
                    added.append(fresh[i])
                    continue
                }
                func pairs(_ p: Int, _ j: Int) -> Bool { overlapsHalf(added[j].line.bbox, fresh[p].line.bbox) }
                // This band's reading replaces the row only when every one of its lines beats every
                // added line it overlaps; ties keep the earlier band's reading, so the result does
                // not depend on floating-point noise in the margins. A reading that loses goes to
                // `alternates` unless a line it overlaps on the page carries its exact text.
                if pieces.allSatisfy({ p in olds.allSatisfy { j in !pairs(p, j) || fresh[p].margin > added[j].margin } }) {
                    for j in olds where !pieces.contains(where: { pairs($0, j) && fresh[$0].line.text == added[j].line.text }) {
                        alternates.append(added[j].line)
                    }
                    for j in olds.dropFirst().reversed() { added.remove(at: j) }
                    added.replaceSubrange(first...first, with: pieces.map { fresh[$0] })
                } else {
                    for p in pieces where !olds.contains(where: { pairs(p, $0) && added[$0].line.text == fresh[p].line.text }) {
                        alternates.append(fresh[p].line)
                    }
                }
            }
        }
        var lines = whole + added.map(\.line)
        let kept = lines.map(\.bbox)
        for var fragment in cut where coveredShare(fragment.bbox, by: kept) < 0.5 {
            fragment.confidence = 0
            lines.append(fragment)
        }
        return Merged(lines: lines, alternates: alternates)
    }

    /// Share of `box`'s area under the exact union of `by` (ReadCoverage's union, so overlapping
    /// boxes are not counted twice). A box with no usable area counts as covered.
    static func coveredShare(_ box: CGRect, by: [CGRect]) -> CGFloat {
        guard let b = ReadCoverage.usable(box) else { return 1 }
        let clipped = by.compactMap { r -> CGRect? in
            guard let u = ReadCoverage.usable(r) else { return nil }
            let i = u.intersection(b)
            return i.isNull || i.width <= 0 || i.height <= 0 ? nil : i
        }
        return ReadCoverage.unionArea(clipped) / (b.width * b.height)
    }

    /// Two boxes that share some area.
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        return !i.isNull && i.width > 0 && i.height > 0
    }

    /// Two boxes whose intersection is at least half the smaller one's area.
    static func overlapsHalf(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return false }
        return i.width * i.height >= 0.5 * min(a.width * a.height, b.width * b.height)
    }
}
