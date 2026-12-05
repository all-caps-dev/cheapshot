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
    ///    multi-line secret would break the cross-line match). A row one band read as pieces and
    ///    another as one line is decided as a group (a band's lines and the added lines they overlap
    ///    by half, joined): the new readings replace the group only when the worst of their margins
    ///    beats the best of the old ones, else the old readings stay and the new ones are the
    ///    alternates, whichever band read the pieces (CHE-223; CHE-397 for a later band's pieces).
    ///    Margins are compared per row: a new line joins a group through an old line only when at
    ///    least half its height lies on that line's rows, so a new box over two rows is decided
    ///    alone (it must beat every line it overlaps) and does not hold one row's best margin
    ///    against another row's lines; an old box over two rows still joins the new lines of both.
    ///    A winning new line inside a winning new box over more rows from the same band, replacing
    ///    nothing the box did not, is the box's duplicate and goes to `alternates`.
    ///    Any two bands, not only adjacent ones: the last band is anchored to the bottom, so it can sit a few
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
            // This band's lines that rules 2 and 3 let through, decided against `added` together
            // below, so the outcome for a row does not depend on which band read it as pieces.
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
            // Rule 4 per row (CHE-223): a group is one row, this band's lines and the earlier added
            // lines joined by half overlaps, so a row one band read as pieces and another as one
            // line is decided once. Deciding each line on its own let the pieces split: one piece
            // replaced the whole line and the other became an alternate, leaving a bare value
            // with no key on the page whichever band read the pieces. A new line joins through an
            // earlier one only when at least half its height lies on that line's rows (`onRows`),
            // so a new box over two rows does not tie them together (second review): it is decided
            // alone against every line it overlaps, and each row's other lines only against that
            // row. An earlier box over two rows still joins the new lines on both, since removing
            // it takes both rows off the page.
            let edges = fresh.indices.map { i in added.indices.filter { overlapsHalf(added[$0].line.bbox, fresh[i].line.bbox) } }
            var group = Array(fresh.indices)                  // union-find over this band's lines
            func root(_ i: Int) -> Int { var i = i; while group[i] != i { i = group[i] }; return i }
            var owner: [Int: Int] = [:]                       // earlier added line -> a fresh line
            for i in fresh.indices {
                for j in edges[i] where onRows(fresh[i].line.bbox, of: added[j].line.bbox) {
                    if let o = owner[j] { group[root(i)] = root(o) } else { owner[j] = i }
                }
            }
            var removed: [Int] = []                           // in the order the groups won them
            var winners: [Int] = []                           // fresh lines that reach the page
            var insertions: [(at: Int, lines: [Int])] = []
            var appended: [Added] = []
            for r in fresh.indices where root(r) == r {
                let mine = fresh.indices.filter { root($0) == r }
                let theirs = Array(Set(mine.flatMap { edges[$0] })).sorted()
                guard !theirs.isEmpty else {
                    appended += mine.map { fresh[$0] }
                    continue
                }
                // The new readings replace the group only when their worst margin beats the best
                // margin of the readings already there; ties keep the earlier band's readings, so
                // the result does not depend on floating-point noise in the margins.
                let worst = mine.map { fresh[$0].margin }.min()!, best = theirs.map { added[$0].margin }.max()!
                if worst > best {
                    removed += theirs.filter { !removed.contains($0) }
                    winners += mine
                    insertions.append((theirs[0], mine))
                } else {
                    for i in mine where !edges[i].contains(where: { added[$0].line.text == fresh[i].line.text }) {
                        alternates.append(fresh[i].line)
                    }
                }
            }
            // A winner that lies inside another winner from this band, on its rows, where that one
            // reads more rows, and that replaced only lines the taller box also replaced, is the
            // box's duplicate (pre-push review of the per-row fix): both on the page left a bare
            // value beside the tall line that already carries it. It is an alternate instead.
            let duplicates = Set(winners.filter { i in
                winners.contains { m in
                    m != i && overlapsHalf(fresh[i].line.bbox, fresh[m].line.bbox)
                        && onRows(fresh[i].line.bbox, of: fresh[m].line.bbox)
                        && !onRows(fresh[m].line.bbox, of: fresh[i].line.bbox)
                        && Set(edges[i]).isSubset(of: edges[m])
                }
            })
            for i in winners where duplicates.contains(i) { alternates.append(fresh[i].line) }
            winners.removeAll { duplicates.contains($0) }
            // An earlier line can sit in two groups (a new box over two rows, and a new line on one
            // of those rows): it leaves the page when either group wins, once, and is an alternate
            // unless a new line on the page that overlaps it carries its exact text.
            for j in removed where !winners.contains(where: { edges[$0].contains(j) && fresh[$0].line.text == added[j].line.text }) {
                alternates.append(added[j].line)
            }
            // A winning group takes the place of its first replaced line; lines with no match
            // follow in band order.
            let at = Dictionary(insertions.map { ($0.at, $0.lines.filter { !duplicates.contains($0) }.map { fresh[$0] }) },
                                uniquingKeysWith: +)
            let gone = Set(removed)
            added = added.indices.flatMap { j -> [Added] in (at[j] ?? []) + (gone.contains(j) ? [] : [added[j]]) } + appended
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

    /// At least half of `a`'s height lies inside `b`'s vertical extent: `a` reads no more rows
    /// than `b` does. A box over two rows is not on the rows of a one-row line it overlaps; a
    /// one-row line is on the rows of a box over two rows.
    static func onRows(_ a: CGRect, of b: CGRect) -> Bool {
        min(a.maxY, b.maxY) - max(a.minY, b.minY) >= 0.5 * a.height
    }

    /// Two boxes whose intersection is at least half the smaller one's area.
    static func overlapsHalf(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return false }
        return i.width * i.height >= 0.5 * min(a.width * a.height, b.width * b.height)
    }
}
