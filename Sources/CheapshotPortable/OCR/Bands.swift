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
    ///    A new line also joins a group through an earlier line on its own row that it overlaps by
    ///    more than a graze (`sameRow`), but only when the joined group's new lines and earlier
    ///    lines span the same stretch of the row (`spans`, both ways), read the same number of
    ///    non-space characters, and are each on one row, its earlier lines come from one band,
    ///    and no new line outside it half-overlaps them: then the row two bands split at
    ///    different words is decided once, whole reading against whole reading (CHE-479), and
    ///    the losing reading, when it is two or more lines, is also kept as joined alternates
    ///    after every other alternate (first without the space where its pieces touch, then
    ///    with spaces).
    ///    Otherwise the half-overlap groups stand.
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
        typealias Added = (line: OCRLine, band: Int, margin: CGFloat, replaced: Bool)
        var added: [Added] = []
        var alternates: [OCRLine] = []
        var rowAlternates: [OCRLine] = []                 // after the rest (see below)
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
                fresh.append((line, k, min(line.bbox.midY - top, bottom - line.bbox.midY), false))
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
            //
            // Two bands can also split one row at different token boundaries (CHE-479): band 0
            // reads `export KEY=` and `secret`, band 1 `export` and `KEY=secret`. The two readings
            // of `KEY=` overlap by under half, so half overlaps alone made two groups, and the row
            // came out as `export secret` (key dropped) or `export KEY= KEY=secret` (key doubled),
            // by margins. A new line also joins through an earlier line on its own row that it
            // overlaps by more than a graze (`sameRow`). The joined group is used only when it is
            // two whole readings of one stretch of the row: its earlier lines span each of its new
            // lines and its new lines span each of its earlier lines (`spans`). Then rule 4 holds
            // as for one half-overlapping pair: one reading wins by margins and the other, where its
            // text differs, is an alternate. When either band read past the other (a piece one band
            // missed, a key only one read), the lines keep the groups half overlaps make, as before,
            // so no reading of a stretch only one band saw is decided by the other band's margins.
            let edges = fresh.indices.map { i in added.indices.filter { overlapsHalf(added[$0].line.bbox, fresh[i].line.bbox) } }
            let rowLinks = fresh.indices.map { i in
                added.indices.filter { !edges[i].contains($0) && sameRow(added[$0].line.bbox, fresh[i].line.bbox) }
            }
            func roots(_ links: [[Int]]) -> [Int] {           // union-find over this band's lines
                var group = Array(fresh.indices)
                func root(_ i: Int) -> Int { var i = i; while group[i] != i { i = group[i] }; return i }
                var owner: [Int: Int] = [:]                   // earlier added line -> a fresh line
                for i in fresh.indices {
                    for j in links[i] where onRows(fresh[i].line.bbox, of: added[j].line.bbox) {
                        if let o = owner[j] { group[root(i)] = root(o) } else { owner[j] = i }
                    }
                }
                return fresh.indices.map(root)
            }
            let apart = roots(edges), joined = roots(fresh.indices.map { edges[$0] + rowLinks[$0] })
            // A joined group is clean when it is two readings of the same stretch: each side's
            // boxes span every box on the other side. An apart group lies inside its joined group,
            // so a line takes its joined root only when the whole joined group is clean. It is
            // not clean when its earlier lines come from more than one band (one reading against
            // two others decided by one margin doubled `22` in an ssh row, Fable pre-PR review),
            // or when a new line outside it half-overlaps one of its earlier lines (a tall new box
            // over the row would also decide that line, and the row's value left the page), or
            // when its two sides do not read the same number of characters, spaces aside: a
            // piece one band missed leaves a gap the width of a word space in monospace text, so
            // only the count tells the two apart (`DB_URL=post` | `res://...`, `g` missed). Nor
            // when one side's lines are not all on each other's rows (a value read taller than
            // its key): the losing side could not then be joined into one alternate below, and
            // the winner's cut (`passwor` | `d: <value>`) would leave no alternate holding key and
            // value together (Fable re-review).
            let clean = Set(joined.filter { r in
                let mine = fresh.indices.filter { joined[$0] == r }
                let theirs = Set(mine.flatMap { edges[$0] + rowLinks[$0] })
                func oneRow(_ boxes: [CGRect]) -> Bool { boxes.allSatisfy { a in boxes.allSatisfy { onRows(a, of: $0) } } }
                guard mine.contains(where: { !rowLinks[$0].isEmpty }),
                      oneRow(mine.map { fresh[$0].line.bbox }), oneRow(theirs.map { added[$0].line.bbox }),
                      Set(theirs.map { added[$0].band }).count == 1,
                      !fresh.indices.contains(where: { j in !mine.contains(j) && edges[j].contains(where: theirs.contains) }),
                      characters(mine.map { fresh[$0].line }) == characters(theirs.map { added[$0].line })
                else { return false }
                let mineBoxes = mine.map { fresh[$0].line.bbox }, theirBoxes = theirs.map { added[$0].line.bbox }
                return mine.allSatisfy { spans(fresh[$0].line.bbox, by: theirBoxes) }
                    && theirs.allSatisfy { spans(added[$0].line.bbox, by: mineBoxes) }
            })
            let root = fresh.indices.map { clean.contains(joined[$0]) ? joined[$0] : apart[$0] }
            let links = fresh.indices.map { clean.contains(joined[$0]) ? edges[$0] + rowLinks[$0] : edges[$0] }
            var removed: [Int] = []                           // in the order the groups won them
            var winners: [Int] = []                           // fresh lines that reach the page
            var insertions: [(at: Int, lines: [Int])] = []
            var unlinked: [Added] = []
            for r in fresh.indices where root[r] == r {
                let mine = fresh.indices.filter { root[$0] == r }
                let theirs = Array(Set(mine.flatMap { links[$0] })).sorted()
                guard !theirs.isEmpty else {
                    unlinked += mine.map { fresh[$0] }
                    continue
                }
                // The new readings replace the group only when their worst margin beats the best
                // margin of the readings already there; ties keep the earlier band's readings, so
                // the result does not depend on floating-point noise in the margins.
                let worst = mine.map { fresh[$0].margin }.min()!, best = theirs.map { added[$0].margin }.max()!
                // A row decided once (CHE-479) also keeps the losing band's whole reading as one
                // alternate, its pieces joined left to right: the winner can cut the key off the
                // value (`passwor` | `d: <value>`) where the loser read `password:` | `<value>`,
                // and no single alternate then holds both. The clean rule put each side's lines on
                // one row, so this never joins two rows' text. When pieces touch or overlap, within
                // box jitter (a quarter of the height, under one character; one word cut in two:
                // `hunt` | `er`), an alternate joins those without the space, so the value reads
                // whole; it goes before the spaced join, so a part hit on the spaced join does not
                // block it (Fable re-review). These go after every other alternate, so the band
                // readings act first and these only add hits (stacked text path fuzz: an earlier
                // joined row split a value at its space and blocked the run).
                let lost = worst > best ? theirs.map { added[$0].line } : mine.map { fresh[$0].line }
                if clean.contains(r), lost.count > 1 {
                    let row = lost.sorted { $0.bbox.minX < $1.bbox.minX }
                    let box = row.dropFirst().reduce(row[0].bbox) { $0.union($1.bbox) }
                    let confidence = row.map(\.confidence).min()!
                    let spaced = row.map(\.text).joined(separator: " ")
                    var tight = row[0].text
                    for (a, b) in zip(row, row.dropFirst()) {
                        tight += (b.bbox.minX - a.bbox.maxX <= 0.25 * min(a.bbox.height, b.bbox.height) ? "" : " ") + b.text
                    }
                    if tight != spaced { rowAlternates.append(OCRLine(text: tight, bbox: box, confidence: confidence)) }
                    rowAlternates.append(OCRLine(text: spaced, bbox: box, confidence: confidence))
                }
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
            // reads more rows, and whose half-overlapped lines the taller box also replaced, is the
            // box's duplicate (pre-push review of the per-row fix): both on the page left a bare
            // value beside the tall line that already carries it. It is an alternate instead. Only
            // the lines the winner half-overlaps (`edges`) must be among the taller box's: an
            // earlier line it reached only through a same-row link (CHE-479) is not checked. The
            // clean rule made the group's other new lines span that line, but the winner itself is
            // only half under the taller box, so a part of it can lie outside; that reading is
            // still kept as an alternate.
            let duplicates = Set(winners.filter { i in
                winners.contains { m in
                    m != i && overlapsHalf(fresh[i].line.bbox, fresh[m].line.bbox)
                        && onRows(fresh[i].line.bbox, of: fresh[m].line.bbox)
                        && !onRows(fresh[m].line.bbox, of: fresh[i].line.bbox)
                        && Set(edges[i]).isSubset(of: links[m])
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
            let at = Dictionary(insertions.map {
                ($0.at, $0.lines.filter { !duplicates.contains($0) }.map { i -> Added in
                    (fresh[i].line, fresh[i].band, fresh[i].margin, true)
                })
            }, uniquingKeysWith: +)
            let gone = Set(removed)
            added = added.indices.flatMap { j -> [Added] in (at[j] ?? []) + (gone.contains(j) ? [] : [added[j]]) } + unlinked
        }
        // CHE-867: a finite flat box can never link (`overlapsHalf` needs area), so a later band
        // re-reading a flat line the page still keeps went through the unlinked path and printed
        // twice. Deduplicate after all bands finish so a later band (including a third-band
        // overlap) replacing an earlier box with different text cannot drop both copies of the
        // original text into `alternates`. Both earlier and later lookups use the same band
        // eligibility (another band, or a linked winner that replaced an earlier band's reading),
        // so ordinary unlinked same-band peers stay on the page in either candidate order.
        // Appending here keeps flat duplicates before `rowAlternates`.
        func suppresses(_ other: Added, _ item: Added) -> Bool {
            (other.band != item.band || other.replaced)
                && other.line.text == item.line.text
                // A copy suppresses another only when it is at least as confident, so the page never
                // keeps a reading below the text-path floor while the usable one moves to alternates.
                && other.line.confidence >= item.line.confidence
                && containsOrCoincides(other.line.bbox, item.line.bbox)
        }
        var finalAdded: [Added] = []
        for (i, item) in added.enumerated() {
            let line = item.line
            if onePxThick(line.bbox) != nil,
               (finalAdded.contains(where: { suppresses($0, item) })
                || added[(i + 1)...].contains(where: { later in
                    // A later flat box suppresses only when it strictly contains this one, so the
                    // larger of two flat re-reads stays in either band order; a coincident later
                    // copy does so only when it is strictly more confident, so the more confident
                    // of two coincident copies stays in either band order (bot review of #351) and
                    // a coincident, equally confident later copy still leaves the earlier one.
                    suppresses(later, item)
                        && ((onePxThick(later.line.bbox) == nil || later.line.bbox.standardized != line.bbox.standardized)
                            || later.line.confidence > line.confidence)
                })) {
                alternates.append(line)
            } else {
                finalAdded.append(item)
            }
        }
        added = finalAdded
        var lines = whole + added.map(\.line)
        let kept = lines.map(\.bbox)
        for var fragment in cut where coveredShare(fragment.bbox, by: kept) < 0.5 {
            fragment.confidence = 0
            lines.append(fragment)
        }
        return Merged(lines: lines, alternates: alternates + rowAlternates)
    }

    /// Share of `box`'s area under the exact union of `by` (ReadCoverage's union, so overlapping
    /// boxes are not counted twice). A box with a non-finite edge, or finite edges whose area
    /// overflows, counts as covered, so it reaches mask only as an alternate. A finite box with no
    /// width or no height is measured as 1 px thick on that side (CHE-228): it used to count as
    /// covered whatever lay under it, so its reading never joined the page. Counting it as
    /// uncovered everywhere let a flat value box inside a whole-pass line print bare beside that
    /// line, whose own value the row pass hides (final review of #334); measured this way, a flat
    /// box inside a kept line stays an alternate, and one no kept line covers reaches the page.
    /// A box with no height gets the single-line rules only there: `RowRedaction.usable` needs a
    /// height, so the row passes skip it, as they did when it was only an alternate (CHE-867).
    /// Inside the flat branch the `by` boxes are made 1 px thick the same way, so a flat value
    /// under a flat whole-pass line is covered too (fix check of #334). Boxes `usable` accepts take
    /// the same path as before.
    static func coveredShare(_ box: CGRect, by: [CGRect]) -> CGFloat {
        guard let b = ReadCoverage.usable(box) else {
            guard let thick = onePxThick(box) else { return 1 }
            return coveredShare(thick, by: by.map { onePxThick($0) ?? $0 })
        }
        let clipped = by.compactMap { r -> CGRect? in
            guard let u = ReadCoverage.usable(r) else { return nil }
            let i = u.intersection(b)
            return i.isNull || i.width <= 0 || i.height <= 0 ? nil : i
        }
        return ReadCoverage.unionArea(clipped) / (b.width * b.height)
    }

    /// A finite box with no width or no height, made 1 px thick on each side that has no size;
    /// nil for any other box, and for one whose thickened edges collapse or overflow (coordinates
    /// so large that adding half a pixel rounds away).
    static func onePxThick(_ box: CGRect) -> CGRect? {
        let s = box.standardized
        guard [box.minX, box.minY, box.maxX, box.maxY].allSatisfy(\.isFinite), s.width == 0 || s.height == 0 else { return nil }
        let thick = CGRect(x: s.width == 0 ? s.minX - 0.5 : s.minX, y: s.height == 0 ? s.minY - 0.5 : s.minY,
                           width: max(s.width, 1), height: max(s.height, 1))
        guard let t = ReadCoverage.usable(thick), t.maxX > t.minX, t.maxY > t.minY,
              s.width > 0 || t.width >= 1, s.height > 0 || t.height >= 1 else { return nil }
        return t
    }

    /// `outer` contains `inner` (coincident counts), both finite. Used for flat duplicates only.
    static func containsOrCoincides(_ outer: CGRect, _ inner: CGRect) -> Bool {
        let o = outer.standardized, i = inner.standardized
        guard [o.minX, o.maxX, o.minY, o.maxY, i.minX, i.maxX, i.minY, i.maxY].allSatisfy(\.isFinite) else { return false }
        return o.minX <= i.minX && o.maxX >= i.maxX && o.minY <= i.minY && o.maxY >= i.maxY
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

    /// Two boxes on one text row (each has at least half its height inside the other's vertical
    /// extent) whose horizontal overlap is more than a graze: over half the smaller box's height,
    /// about half a glyph, past the few pixels two readings' boxes jitter by (CHE-479). Neighbouring
    /// words whose boxes only touch are not linked. A box with a non-finite edge links nothing.
    static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        guard [a.minX, a.maxX, a.minY, a.maxY, b.minX, b.maxX, b.minY, b.maxY].allSatisfy(\.isFinite),
              onRows(a, of: b), onRows(b, of: a) else { return false }
        return min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.5 * min(a.height, b.height)
    }

    /// The boxes in `boxes` that lie on `box`'s row and overlap it span its width: no gap between
    /// them wider than three quarters of `box`'s height (a word space, under a two-character key
    /// such as `k=`; a one-character piece the other band missed can leave a gap as narrow, which
    /// the character count in `merge` catches), and no more than a quarter of its height left at
    /// either end (box jitter, under one character). False when none does, and for a box with a
    /// non-finite edge.
    static func spans(_ box: CGRect, by boxes: [CGRect]) -> Bool {
        let gap = 0.75 * box.height, end = 0.25 * box.height
        guard [box.minX, box.maxX, box.minY, box.maxY].allSatisfy(\.isFinite), box.height > 0 else { return false }
        let row = boxes.filter { b in
            [b.minX, b.maxX, b.minY, b.maxY].allSatisfy(\.isFinite) && b.maxX > b.minX && b.maxX > box.minX
                && b.minX < box.maxX && onRows(b, of: box) && onRows(box, of: b)
        }.sorted { $0.minX < $1.minX }
        guard let first = row.first, first.minX - box.minX <= end else { return false }
        var reach = first.maxX                            // covered from box.minX up to here
        for b in row.dropFirst() {
            guard b.minX - reach <= gap else { return false }
            reach = max(reach, b.maxX)
        }
        return box.maxX - reach <= end
    }

    /// The characters `lines` read, spaces aside.
    static func characters(_ lines: [OCRLine]) -> Int {
        lines.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
    }

    /// Two boxes whose intersection is at least half the smaller one's area.
    static func overlapsHalf(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return false }
        return i.width * i.height >= 0.5 * min(a.width * a.height, b.width * b.height)
    }
}
