// Swift. Tests for the pure half of banded OCR (CHE-133, CHE-203): where the bands go, the seam
// proof, and the merge rules 1-5 in `Bands.merge`.
import XCTest
@testable import CheapshotPortable
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class BandsTests: XCTestCase {
    let h = Bands.height

    func line(_ text: String, y: CGFloat, height: CGFloat = 16, x: CGFloat = 40, width: CGFloat = 600,
              confidence: Float = 0.9) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: width, height: height), confidence: confidence)
    }

    // MARK: - plan

    func testNoBandsAtOrUnderOneBandHeight() {
        XCTAssertEqual(Bands.plan(height: 0), [])
        XCTAssertEqual(Bands.plan(height: 1), [])
        XCTAssertEqual(Bands.plan(height: h), [])
        XCTAssertFalse(Bands.plan(height: h + 1).isEmpty)
    }

    func testThePlanCoversEveryRowWithFullHeightBands() {
        for imageHeight in [h + 1, h + 7, 2 * h, 3 * h - 5, 4840, 5800, 9640, 23_232, 30_000] {
            let tops = Bands.plan(height: imageHeight)
            XCTAssertEqual(tops.first, 0, "\(imageHeight)")
            XCTAssertEqual(tops.last, imageHeight - h, "last band anchored to the bottom: \(imageHeight)")
            // Consecutive bands overlap by at least `overlap` and never leave a gap.
            for (a, b) in zip(tops, tops.dropFirst()) {
                XCTAssertGreaterThan(b, a)
                XCTAssertLessThanOrEqual(b - a, Bands.stride, "\(imageHeight)")
            }
            for y in Swift.stride(from: 0, to: imageHeight, by: 1) {
                guard tops.contains(where: { $0 <= y && y < $0 + h }) else { return XCTFail("row \(y) of \(imageHeight) in no band") }
            }
        }
    }

    func testTheTallestReadIsFortyBands() {
        let tallest = h + (Bands.maxBands - 1) * Bands.stride
        XCTAssertEqual(Bands.plan(height: tallest).count, Bands.maxBands)
        XCTAssertEqual(Bands.plan(height: tallest + 1).count, Bands.maxBands + 1, "the reader refuses this one")
    }

    /// The seam proof: for every top y (half-pixel steps) and every line height up to
    /// `overlap - 2 * edge`, the line is uncut in at least one band that holds it.
    func testEveryLineUnderTheOverlapBoundIsUncutInSomeBand() {
        let imageHeight = 3 * h + 101
        let tops = Bands.plan(height: imageHeight)
        let maxLine = Int(CGFloat(Bands.overlap) - 2 * Bands.edge)
        for lineHeight in 1...maxLine {
            var y: CGFloat = 0
            while y + CGFloat(lineHeight) <= CGFloat(imageHeight) {
                let box = CGRect(x: 0, y: y, width: 100, height: CGFloat(lineHeight))
                let held = tops.filter { CGFloat($0) <= box.minY && box.maxY <= CGFloat($0 + h) }
                guard held.contains(where: { !Bands.isCut(box, top: $0, bandHeight: h, imageHeight: imageHeight) }) else {
                    return XCTFail("a \(lineHeight) px line at y=\(y) is cut in every band")
                }
                y += 0.5
            }
        }
    }

    // MARK: - merge

    func testMergeWithNoBandsIsTheIdentity() {
        let whole = [line("b", y: 40), line("a", y: 10), line("c", y: 70)]
        let m = Bands.merge(whole: whole, bands: [], imageHeight: 3 * h)
        XCTAssertEqual(m.lines, whole)
        XCTAssertEqual(m.alternates, [])
    }

    func testWholePassLinesSurviveVerbatimAndFirst() {
        let whole = [line("headline", y: 10, height: 240), line("second", y: 300)]
        // A band reading of the same rows, worded differently, adds nothing to the page: whole
        // covers it. The differing readings go to `alternates` (Neon N1-1), so mask still sees
        // them; the one that matches the whole pass verbatim adds nothing anywhere.
        let differing = [line("HEADLINE?", y: 12, height: 236), line("secnod", y: 300)]
        let same = line("second", y: 301)
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: differing + [same])], imageHeight: 3 * h)
        XCTAssertEqual(m.lines, whole)
        XCTAssertEqual(m.alternates, differing)
    }

    /// Rule 3 compares text only against whole-pass lines that overlap the band line: the same
    /// words elsewhere on the page do not count as the whole pass having read this row.
    func testACoveredBandLineMatchingOnlyADistantWholeLineIsAnAlternate() {
        let whole = [line("hello", y: 10, width: 300), line("hellp", y: 10, x: 400, width: 200)]
        let band = line("hello", y: 10, x: 400, width: 200)
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: [band])], imageHeight: 3 * h)
        XCTAssertEqual(m.lines, whole)
        XCTAssertEqual(m.alternates, [band])
    }

    func testAnUncutBandLineTheWholePassMissedIsAdded() {
        let whole = [line("headline", y: 10, height: 40)]
        let small = line("small text", y: 400)
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: [small])], imageHeight: 3 * h)
        XCTAssertEqual(m.lines, whole + [small])
    }

    func testACutLineCoveredByAnotherBandIsDropped() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let seam = CGFloat(tops[1])               // band 1's top edge, inside band 0
        let cutReading = line("pair top", y: seam + 1, height: 16)                    // cut in band 1
        let whole = line("pair top", y: seam + 1, height: 16)
        // Band 0 holds it whole (it is far from band 0's bottom edge), band 1 cuts it.
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [whole]), (top: tops[1], lines: [cutReading])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines.map(\.text), ["pair top"])
        XCTAssertEqual(m.lines.first?.confidence, 0.9)
    }

    /// A line taller than the overlap is cut in every band. From the whole pass it survives
    /// whole; with no whole-pass cover its fragments are kept at confidence 0.
    func testALineTallerThanTheOverlap() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let bottomOfBand0 = CGFloat(tops[0] + h)
        // Fragments: band 0 sees the top half, band 1 the bottom half, each touching an edge.
        let topHalf = line("TALL", y: bottomOfBand0 - 150, height: 150)
        let bottomHalf = line("TALL", y: CGFloat(tops[1]), height: 160)
        let bands = [(top: tops[0], lines: [topHalf]), (top: tops[1], lines: [bottomHalf])]
        let tall = line("TALL", y: bottomOfBand0 - 150, height: 300)
        let fromWhole = Bands.merge(whole: [tall], bands: bands, imageHeight: imageHeight)
        XCTAssertEqual(fromWhole.lines, [tall])
        let noWhole = Bands.merge(whole: [], bands: bands, imageHeight: imageHeight)
        XCTAssertEqual(noWhole.lines.count, 2)
        XCTAssertEqual(noWhole.lines.map(\.confidence), [0, 0])
    }

    /// A two-line secret whose second line is cut in band k and whole in band k+1 comes out as
    /// two adjacent lines with nothing between them.
    func testATwoLineSecretAcrossASeamStaysAdjacent() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let edge0 = CGFloat(tops[0] + h)          // band 0's bottom edge
        let first = line("pair begins here", y: edge0 - 40)
        let second = line("pairvalueABCDEFGH", y: edge0 - 18)        // ends 2 px above band 0's edge: cut
        let secondCut = OCRLine(text: "pairvalueABCD", bbox: second.bbox, confidence: 0.6)
        let bands = [(top: tops[0], lines: [first, secondCut]),
                     (top: tops[1], lines: [first, second])]
        let m = Bands.merge(whole: [], bands: bands, imageHeight: imageHeight)
        let sorted = Layout.sorted(m.lines)
        XCTAssertEqual(sorted.map(\.text), ["pair begins here", "pairvalueABCDEFGH"])
        XCTAssertEqual(m.alternates, [])
    }

    func testTwoDifferingReadingsCollapseToOneLinePlusAnAlternate() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let y = CGFloat(tops[1]) + 90             // inside the overlap of bands 0 and 1
        let band0 = line("ghp_reading_one", y: y)
        let band1 = line("ahp_reading_one", y: y + 1)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [band0]), (top: tops[1], lines: [band1])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines.count, 1)
        XCTAssertEqual(m.alternates.count, 1)
        XCTAssertEqual(Set(m.lines.map(\.text) + m.alternates.map(\.text)), ["ghp_reading_one", "ahp_reading_one"])
        // The kept reading is the one farther from its band's edges.
        let margin0 = CGFloat(tops[0] + h) - band0.bbox.midY, margin1 = band1.bbox.midY - CGFloat(tops[1])
        XCTAssertEqual(m.lines.first?.text, margin0 > margin1 ? band0.text : band1.text)
    }

    func testTwoIdenticalReadingsCollapseWithNoAlternate() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let l = line("same", y: CGFloat(tops[1]) + 60)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [l]), (top: tops[1], lines: [l])], imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [l])
        XCTAssertEqual(m.alternates, [])
    }

    /// The bottom-anchored last band can sit just below the band before it, so one line can be
    /// held whole by three bands. It is still one page line, whichever reading is kept.
    func testALineHeldByThreeBandsIsOneLine() {
        let imageHeight = 4 * Bands.stride + Bands.overlap + 33        // last two tops 33 px apart
        let tops = Bands.plan(height: imageHeight)
        let n = tops.count
        XCTAssertEqual(tops[n - 1] - tops[n - 2], 33)
        let y = CGFloat(tops[n - 2]) + 79                                 // inside bands n-3, n-2 and n-1
        let l = line("held three times", y: y)
        let holders = tops.filter { CGFloat($0) <= y && y + 16 <= CGFloat($0 + h) }
        XCTAssertEqual(holders.count, 3)
        for readings in [[l, l, l], [l, line("he1d three times", y: y), line("held three tirnes", y: y)]] {
            let m = Bands.merge(whole: [], bands: zip(holders, readings).map { (top: $0, lines: [$1]) }, imageHeight: imageHeight)
            XCTAssertEqual(m.lines.count, 1, "\(m.lines.map(\.text))")
            XCTAssertEqual(m.lines.count + m.alternates.count, Set(readings.map(\.text)).count)
        }
    }

    /// CHE-223: band 0 reads a row as two boxes, band 1 (farther from its edges) as one line. The
    /// one line replaces both pieces; replacing only the first left `secret` as a duplicate line.
    func testARowSplitIntoPiecesIsReplacedWhole() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let y = CGFloat(tops[1]) + 150            // inside bands 0 and 1, nearer band 0's bottom edge
        let key = line("key=", y: y, x: 40, width: 200)
        let secret = line("secret", y: y, x: 260, width: 300)
        let whole = line("key=secret", y: y + 1, x: 40, width: 520)
        let margin0 = CGFloat(tops[0] + h) - key.bbox.midY, margin1 = whole.bbox.midY - CGFloat(tops[1])
        XCTAssertGreaterThan(margin1, margin0)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [key, secret]), (top: tops[1], lines: [whole])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [whole])
        XCTAssertEqual(m.alternates, [key, secret])
    }

    /// The one line replaces the pieces only when it beats every one of them: a piece read
    /// farther from its band's edges stays, the pieces stay together, and the line is an alternate.
    func testARowSplitIntoPiecesStaysSplitWhenAPieceHasTheBetterMargin() {
        let imageHeight = 4 * Bands.stride + Bands.overlap + 33        // last two tops 33 px apart
        let tops = Bands.plan(height: imageHeight)
        let n = tops.count
        let y = CGFloat(tops[n - 3] + h) - 30                          // inside bands n-3, n-2 and n-1
        let key = line("key=", y: y, x: 40, width: 200)
        let secret = line("secret", y: y, x: 260, width: 300)
        let whole = line("key=secret", y: y, x: 40, width: 520)
        func margin(_ top: Int) -> CGFloat { min(key.bbox.midY - CGFloat(top), CGFloat(top + h) - key.bbox.midY) }
        // The whole line, read last, beats the `key=` piece but not the `secret` piece.
        XCTAssertGreaterThan(margin(tops[n - 1]), margin(tops[n - 3]))
        XCTAssertLessThan(margin(tops[n - 1]), margin(tops[n - 2]))
        let m = Bands.merge(whole: [], bands: [(top: tops[n - 3], lines: [key]), (top: tops[n - 2], lines: [secret]),
                                               (top: tops[n - 1], lines: [whole])], imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [key, secret])
        XCTAssertEqual(m.alternates, [whole])
    }

    /// The mirror order (CHE-223 review): band 0 reads the row as one line, band 1 as pieces whose
    /// boxes sit a pixel above and below it. The pieces are decided together, in either order: one
    /// beating the line and one not used to leave a bare value with no key on the page.
    func testPiecesReadAfterTheWholeLineAreDecidedTogether() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(tops[1], Bands.stride)
        let whole = line("password=hunter2", y: 408, x: 40, width: 520)   // margin 96 in band 0
        let key = line("password=", y: 407, x: 40, width: 280)            // margin 95 in band 1
        let value = line("hunter2", y: 409, x: 340, width: 220)           // margin 97 in band 1
        for pieces in [[key, value], [value, key]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [whole]), (top: tops[1], lines: pieces)],
                                imageHeight: imageHeight)
            XCTAssertEqual(m.lines, [whole], "\(pieces.map(\.text))")
            XCTAssertEqual(m.alternates, pieces, "\(pieces.map(\.text))")
        }
        // Both pieces read farther from band 1's edges than the line was from band 0's: they
        // replace it together, in band order, and the line is the alternate.
        let key2 = line("password=", y: 410, x: 40, width: 280), value2 = line("hunter2", y: 411, x: 340, width: 220)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [whole]), (top: tops[1], lines: [key2, value2])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [key2, value2])
        XCTAssertEqual(m.alternates, [whole])
    }

    /// CHE-397, the reverse of CHE-223: band 0 reads the row as one line first, then band 1 reads
    /// it as pieces whose margins straddle the line's (asserted below). The group rule decides
    /// them together: they replace the line only when every one beats it, so `secret` alone never
    /// replaces `key=secret` and leaves `key=` off the page, whatever order the band lists them in.
    func testPiecesReadAfterTheOneLineReplaceItOnlyWhenEveryPieceBeatsIt() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let bottom0 = CGFloat(tops[0] + h), top1 = CGFloat(tops[1])
        let whole = line("key=secret", y: bottom0 - 105, x: 40, width: 520)    // margin 97 in band 0
        func margin0(_ l: OCRLine) -> CGFloat { bottom0 - l.bbox.midY }
        func margin1(_ l: OCRLine) -> CGFloat { l.bbox.midY - top1 }
        // Straddling: `key=` loses to the one line, `secret` beats it.
        let key = line("key=", y: whole.bbox.minY + 1.5, x: 40, width: 200)
        let secret = line("secret", y: whole.bbox.minY + 3, x: 260, width: 300)
        XCTAssertLessThan(margin1(key), margin0(whole))
        XCTAssertGreaterThan(margin1(secret), margin0(whole))
        func merge(_ pieces: [OCRLine]) -> (lines: [OCRLine], alternates: [OCRLine]) {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [whole]), (top: tops[1], lines: pieces)],
                                imageHeight: imageHeight)
            return (m.lines, m.alternates)
        }
        // Either order in the band: every piece's margin counts, not only the first one's.
        for pieces in [[key, secret], [secret, key]] {
            let m = merge(pieces)
            XCTAssertEqual(m.lines, [whole], "\(pieces.map(\.text))")
            XCTAssertEqual(m.alternates, pieces, "\(pieces.map(\.text))")
        }

        // A tie is not a win: `key=` read exactly as far from band 1's edges as the line was from
        // band 0's keeps the line, even though `secret` beats it.
        let keyTie = line("key=", y: whole.bbox.minY + 2, x: 40, width: 200)
        XCTAssertEqual(margin1(keyTie), margin0(whole))
        let tie = merge([keyTie, secret])
        XCTAssertEqual(tie.lines, [whole])
        XCTAssertEqual(tie.alternates, [keyTie, secret])

        // Both pieces beat the one line: the pieces replace it, in their band's order, which here
        // is the reverse of reading order, so a merge that sorted them would fail.
        let key2 = line("key=", y: whole.bbox.minY + 3, x: 40, width: 200)
        let secret2 = line("secret", y: whole.bbox.minY + 4, x: 260, width: 300)
        XCTAssertGreaterThan(margin1(key2), margin0(whole))
        for pieces in [[key2, secret2], [secret2, key2]] {
            let m2 = merge(pieces)
            XCTAssertEqual(m2.lines, pieces, "\(pieces.map(\.text))")
            XCTAssertEqual(m2.alternates, [whole], "\(pieces.map(\.text))")
        }
    }

    /// CHE-223 second review: a later band reads one tall box over two rows plus a line on the
    /// second row. The tall box must not tie the rows into one group, or the first row's best
    /// margin (132) is held against the second row's line (140 against 52 on its own row) and
    /// the bare `hunter2` stays on the page without its key. Each row is decided on its own.
    func testATallBoxOverTwoRowsDoesNotTieTheirDecisions() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320])
        let user = line("user=alice", y: 372, x: 40, width: 300)                      // margin 132 in band 0
        let bare = line("hunter2", y: 452, x: 340, width: 220)                        // margin 52 in band 0
        let tall = line("user=alice password=hunter2", y: 372, height: 96, x: 40, width: 520) // margin 100 in band 1
        let pw = line("password=hunter2", y: 452, x: 40, width: 520)                 // margin 140 in band 1
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [user, bare]), (top: tops[1], lines: [tall, pw])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [user, pw])
        XCTAssertEqual(Set(m.alternates.map(\.text)), [tall.text, bare.text])
        // Mask safety: every uncut band line is on the page or an alternate.
        XCTAssertEqual(Set((m.lines + m.alternates).map(\.text)), Set([user, bare, tall, pw].map(\.text)))
    }

    /// The mirror: an earlier band's tall box over two rows still decides the later band's lines
    /// on both rows as one group, since removing the box takes both rows off the page. One row's
    /// line beating it is not enough; the box stays and both lines are alternates.
    func testAnEarlierTallBoxOverTwoRowsIsReplacedOnlyWhenBothRowsBeatIt() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let tall = line("user=alice password=hunter2", y: 372, height: 96, x: 40, width: 520) // margin 92 in band 0
        let user = line("user=alice", y: 372, x: 40, width: 300)                      // margin 60 in band 1
        let pw = line("password=hunter2", y: 452, x: 40, width: 520)                 // margin 140 in band 1
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [tall]), (top: tops[1], lines: [user, pw])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [tall])
        XCTAssertEqual(m.alternates, [user, pw])
    }

    /// Pre-push review of the per-row fix: the last two bands sit 33 px apart, so a later band's
    /// tall box over two rows (margin 97) and its bare value piece on the second row (77) can each
    /// beat what they overlap on their own (84 and 44). Both winning put `hunter2` on the page with
    /// no key beside the tall line that already carries it. The piece lies inside the winning box
    /// on its rows and replaces nothing the box did not, so it is the box's duplicate: an alternate.
    func testAPieceInsideALaterBandsWinningTallBoxIsNotAlsoOnThePage() {
        let imageHeight = 4 * Bands.stride + Bands.overlap + 33
        let tops = Bands.plan(height: imageHeight)
        let n = tops.count
        XCTAssertEqual(tops[n - 1] - tops[n - 2], 33)
        let top3 = CGFloat(tops[n - 2]), top4 = CGFloat(tops[n - 1])
        let user = line("user=alice", y: top3 + 420, x: 40, width: 300)                       // margin 84 in band n-2
        let pw = line("password=hunter2", y: top3 + 460, x: 40, width: 520)                  // margin 44 in band n-2
        let tall = line("user=alice password=hunter2", y: top3 + 420, height: 56, x: 40, width: 520) // margin 97 in band n-1
        let bare = line("hunter2", y: top3 + 460, x: 340, width: 220)                         // margin 77 in band n-1
        func margin(_ l: OCRLine, _ top: CGFloat) -> CGFloat { min(l.bbox.midY - top, top + CGFloat(h) - l.bbox.midY) }
        XCTAssertEqual([margin(user, top3), margin(pw, top3), margin(tall, top4), margin(bare, top4)], [84, 44, 97, 77])
        let m = Bands.merge(whole: [], bands: [(top: tops[n - 2], lines: [user, pw]), (top: tops[n - 1], lines: [tall, bare])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [tall])
        XCTAssertEqual(Set(m.alternates.map(\.text)), [user.text, pw.text, bare.text])
        XCTAssertEqual(Set((m.lines + m.alternates).map(\.text)), Set([user, pw, tall, bare].map(\.text)))
    }

    /// The image's own top and bottom are not seams: a line touching them is not cut.
    func testImageEdgesDoNotCut() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let atTop = line("top", y: 0), atBottom = line("bottom", y: CGFloat(imageHeight) - 16)
        XCTAssertFalse(Bands.isCut(atTop.bbox, top: tops[0], bandHeight: h, imageHeight: imageHeight))
        XCTAssertFalse(Bands.isCut(atBottom.bbox, top: tops.last!, bandHeight: h, imageHeight: imageHeight))
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [atTop]), (top: tops.last!, lines: [atBottom])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [atTop, atBottom])
    }
}
