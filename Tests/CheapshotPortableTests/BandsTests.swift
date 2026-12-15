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

    /// CHE-228: a band line with a finite box of no area is measured as 1 px thick (it used to
    /// count as covered whatever lay under it, so it never reached the page). One no whole-pass
    /// line covers joins the page; a non-finite box still counts as covered (BandsEdgeInputTests).
    func testAZeroAreaBandLineIsMeasuredOnePxThick() {
        let flat = CGRect(x: 40, y: 100, width: 200, height: 0)
        XCTAssertEqual(Bands.coveredShare(flat, by: []), 0)
        XCTAssertEqual(Bands.coveredShare(flat, by: [CGRect(x: 0, y: 0, width: 1000, height: 50)]), 0)
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 40, y: 100, width: 0, height: 16), by: []), 0)
        let whole = [line("alpha", y: 10)]
        let zero = OCRLine(text: "beta", bbox: flat, confidence: 0.5)
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: [zero])], imageHeight: 2000)
        XCTAssertEqual(m.lines.map(\.text), ["alpha", "beta"])
        XCTAssertEqual(m.alternates, [])
        // Rule 5 uses the same share (Fable pre-PR review): a cut fragment with a finite box of
        // no area is not covered either, so it is kept at confidence 0 like any uncovered cut line
        // (mask paints it, the text path drops it at the floor).
        let edgeFlat = OCRLine(text: "gamma", bbox: CGRect(x: 40, y: CGFloat(h) - 1, width: 200, height: 0), confidence: 0.5)
        XCTAssertTrue(Bands.isCut(edgeFlat.bbox, top: 0, bandHeight: h, imageHeight: 2000))
        let c = Bands.merge(whole: whole, bands: [(top: 0, lines: [edgeFlat])], imageHeight: 2000)
        XCTAssertEqual(c.lines.map(\.text), ["alpha", "gamma"])
        XCTAssertEqual(c.lines.last?.confidence, 0)
    }

    /// Final review of #334: a flat band box inside a whole-pass line counts as covered, as on
    /// main, so a value read flat under `API_KEY=<value>` stays an alternate and never prints bare
    /// on the page beside the whole line (the row pass hides the whole line's value). Finite
    /// edges whose area overflows count as covered too.
    func testAFlatBandLineInsideAWholeLineIsCovered() {
        let whole = [line("API_KEY=hunter2hunter2", y: 100)]                  // 40...640, 100...116
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 108, width: 200, height: 0), by: whole.map(\.bbox)), 1)
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 100, width: 0, height: 16), by: whole.map(\.bbox)), 1)
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 0, y: 0, width: 1e200, height: 1e200), by: []), 1)
        // A point inside the line is covered; one outside it is not; a flat box on the line's top
        // edge is half under it, which still counts as covered (rule 3 needs under 0.5).
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 108, width: 0, height: 0), by: whole.map(\.bbox)), 1)
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 300, width: 0, height: 0), by: whole.map(\.bbox)), 0)
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 100, width: 200, height: 0), by: whole.map(\.bbox)), 0.5)
        // A flat value under a flat whole-pass line is covered too (fix check of #334).
        let flatWhole = CGRect(x: 40, y: 108, width: 600, height: 0)
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 108, width: 200, height: 0), by: [flatWhole]), 1)
        let m2 = Bands.merge(whole: [OCRLine(text: "API_KEY=hunter2hunter2", bbox: flatWhole, confidence: 0.9)],
                             bands: [(top: 0, lines: [OCRLine(text: "hunter2hunter2", bbox: CGRect(x: 300, y: 108, width: 200, height: 0), confidence: 0.9)])],
                             imageHeight: 2000)
        XCTAssertEqual(m2.lines.map(\.text), ["API_KEY=hunter2hunter2"])
        // So far out that adding half a pixel rounds away: counts as covered, as before.
        XCTAssertEqual(Bands.coveredShare(CGRect(x: 300, y: 1e17, width: 200, height: 0), by: [CGRect(x: 40, y: 1e17 - 64, width: 600, height: 128)]), 1)
        let flat = OCRLine(text: "hunter2hunter2", bbox: CGRect(x: 300, y: 108, width: 200, height: 0), confidence: 0.9)
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: [flat])], imageHeight: 2000)
        XCTAssertEqual(m.lines.map(\.text), ["API_KEY=hunter2hunter2"])
        XCTAssertEqual(m.alternates.map(\.text), ["hunter2hunter2"])
    }

    /// CHE-867: two adjacent bands both read the same flat line (same text, same box). A flat
    /// box can never link to another reading (`overlapsHalf` needs area), so before this the line
    /// went through the unlinked append path twice and reached the page twice. The later reading
    /// stays an alternate and the page keeps the earlier band's one. Covers zero width too.
    func testDuplicateFlatLineFromALaterBandIsAnAlternate() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320])
        let boxes = [CGRect(x: 40, y: 400, width: 200, height: 0), CGRect(x: 40, y: 400, width: 0, height: 16)]
        for box in boxes {
            let earlier = OCRLine(text: "flat value", bbox: box, confidence: 0.9)
            let later = OCRLine(text: "flat value", bbox: box, confidence: 0.8)
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [earlier]), (top: tops[1], lines: [later])],
                                imageHeight: imageHeight)
            XCTAssertEqual(m.lines, [earlier], "\(box)")
            XCTAssertEqual(m.alternates, [later], "\(box)")
        }
    }

    /// Bot review of #351: a copy never suppresses a more confident one, in either band order, so
    /// the reading that passes the text-path floor stays on the page.
    func testALowConfidenceCopyNeverPushesTheConfidentOneToAlternates() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let box = CGRect(x: 40, y: 400, width: 200, height: 0)
        let low = OCRLine(text: "token=abc", bbox: box, confidence: 0.1)
        let high = OCRLine(text: "token=abc", bbox: box, confidence: 0.95)
        for order in [[low, high], [high, low]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [order[0]]), (top: tops[1], lines: [order[1]])],
                                imageHeight: imageHeight)
            XCTAssertTrue(m.lines.contains(high), "the confident copy stays on the page: \(order.map(\.confidence))")
        }
        let tall = OCRLine(text: "token=abc", bbox: CGRect(x: 40, y: 400, width: 200, height: 16), confidence: 0.1)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [tall]), (top: tops[1], lines: [high])],
                            imageHeight: imageHeight)
        XCTAssertTrue(m.lines.contains(high), "a low-confidence containing box does not take the confident flat copy")
    }

    /// Second bot review of #351: two coincident flat copies collapse to one in either band order,
    /// and the more confident copy is the one that stays, also when the later band read it.
    func testCoincidentFlatCopiesCollapseToTheMoreConfidentOneInEitherOrder() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let box = CGRect(x: 40, y: 400, width: 200, height: 0)
        let pairs: [(Float, Float)] = [(0.9, 0.8), (0.8, 0.9), (0.60, 0.61), (0.61, 0.60)]
        for (first, second) in pairs {
            let a = OCRLine(text: "token=abc", bbox: box, confidence: first)
            let b = OCRLine(text: "token=abc", bbox: box, confidence: second)
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a]), (top: tops[1], lines: [b])],
                                imageHeight: imageHeight)
            let keep = first > second ? a : b
            let drop = first > second ? b : a
            XCTAssertEqual(m.lines, [keep], "\(first) then \(second)")
            XCTAssertEqual(m.alternates, [drop], "\(first) then \(second)")
        }
    }

    /// A later flat line is a duplicate when an earlier kept had the same text and a coincident or
    /// containing box, flat or not.
    func testDuplicateFlatLineInsideAnEarlierKeptBoxIsAnAlternate() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let earlier = OCRLine(text: "flat value", bbox: CGRect(x: 40, y: 400, width: 200, height: 0), confidence: 0.9)
        let inside = OCRLine(text: "flat value", bbox: CGRect(x: 80, y: 400, width: 100, height: 0), confidence: 0.8)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [earlier]), (top: tops[1], lines: [inside])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [earlier])
        XCTAssertEqual(m.alternates, [inside])
        let tall = OCRLine(text: "flat value", bbox: CGRect(x: 40, y: 400, width: 200, height: 16), confidence: 0.9)
        let upright = OCRLine(text: "flat value", bbox: CGRect(x: 100, y: 400, width: 0, height: 16), confidence: 0.8)
        let m2 = Bands.merge(whole: [], bands: [(top: tops[0], lines: [tall]), (top: tops[1], lines: [upright])],
                             imageHeight: imageHeight)
        XCTAssertEqual(m2.lines, [tall])
        XCTAssertEqual(m2.alternates, [upright])
    }

    /// Pre-push review: when the later band's flat box is the larger one, the earlier, smaller
    /// flat reading is the duplicate. One copy reaches the page in either band order.
    func testDuplicateFlatLineKeepsTheLargerBoxInEitherBandOrder() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let small = CGRect(x: 80, y: 400, width: 100, height: 0)
        let large = CGRect(x: 40, y: 400, width: 200, height: 0)
        for (first, second) in [(small, large), (large, small)] {
            // The larger box is also the more confident read, so the confidence guard (bot review
            // of #351) lets it suppress the smaller one.
            let a = OCRLine(text: "flat value", bbox: first, confidence: first == large ? 0.9 : 0.8)
            let b = OCRLine(text: "flat value", bbox: second, confidence: second == large ? 0.9 : 0.8)
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a]), (top: tops[1], lines: [b])],
                                imageHeight: imageHeight)
            let keep = first == large ? a : b
            let drop = first == large ? b : a
            XCTAssertEqual(m.lines, [keep], "\(first) / \(second)")
            XCTAssertEqual(m.alternates, [drop], "\(first) / \(second)")
        }
        // A larger box that is less confident does not take the smaller, more confident copy:
        // both stay on the page, as on main.
        let lowLarge = OCRLine(text: "flat value", bbox: large, confidence: 0.1)
        let highSmall = OCRLine(text: "flat value", bbox: small, confidence: 0.9)
        for order in [[lowLarge, highSmall], [highSmall, lowLarge]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [order[0]]), (top: tops[1], lines: [order[1]])],
                                imageHeight: imageHeight)
            XCTAssertTrue(m.lines.contains(highSmall), "the confident copy stays: \(order.map(\.confidence))")
        }
    }

    /// The duplicate rule needs identical text and an earlier box that contains the fresh one:
    /// isolated flat lines, different text and spatially separate repeats stay on the page.
    func testFlatLineDuplicatesRequireIdenticalTextAndContainingGeometry() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let solo = OCRLine(text: "solo", bbox: CGRect(x: 40, y: 400, width: 200, height: 0), confidence: 0.9)
        let alone = Bands.merge(whole: [], bands: [(top: tops[0], lines: [solo])], imageHeight: imageHeight)
        XCTAssertEqual(alone.lines, [solo])
        XCTAssertEqual(alone.alternates, [])
        let box = CGRect(x: 40, y: 400, width: 200, height: 0)
        let a = OCRLine(text: "alpha flat", bbox: box, confidence: 0.9)
        let b = OCRLine(text: "beta flat", bbox: box, confidence: 0.8)
        let different = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a]), (top: tops[1], lines: [b])],
                                    imageHeight: imageHeight)
        XCTAssertEqual(different.lines, [a, b])
        XCTAssertEqual(different.alternates, [])
        for (first, second) in [
            (CGRect(x: 40, y: 400, width: 200, height: 0), CGRect(x: 40, y: 401, width: 200, height: 0)),
            (CGRect(x: 40, y: 400, width: 0, height: 16), CGRect(x: 44, y: 400, width: 0, height: 16)),
        ] {
            let x = OCRLine(text: "repeat", bbox: first, confidence: 0.9)
            let y = OCRLine(text: "repeat", bbox: second, confidence: 0.8)
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [x]), (top: tops[1], lines: [y])],
                                imageHeight: imageHeight)
            XCTAssertEqual(m.lines, [x, y], "\(first) / \(second)")
            XCTAssertEqual(m.alternates, [], "\(first) / \(second)")
        }
    }

    /// CHE-867: flat deduplication runs against surviving band readings after this band's
    /// replacements. When a later band replaces an earlier box with different text, a matching
    /// flat line in that band stays on the page in either candidate order instead of dropping
    /// both copies of the original text into alternates. When the surviving winner carries the
    /// same text, the flat line still becomes an alternate in either order.
    func testDuplicateFlatLineUsesSurvivingReadingsAfterReplacement() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320])
        let box = CGRect(x: 40, y: 430, width: 200, height: 16)
        let earlier = OCRLine(text: "original label", bbox: box, confidence: 0.9)
        let winner = OCRLine(text: "replaced label", bbox: box, confidence: 0.9)
        let flat = OCRLine(text: earlier.text, bbox: CGRect(x: 40, y: 438, width: 200, height: 0), confidence: 0.8)
        for candidates in [[flat, winner], [winner, flat]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [earlier]), (top: tops[1], lines: candidates)],
                                imageHeight: imageHeight)
            XCTAssertEqual(m.lines, [winner, flat], "\(candidates.map(\.text))")
            XCTAssertEqual(m.alternates, [earlier], "\(candidates.map(\.text))")
        }
        let sameWinner = OCRLine(text: earlier.text, bbox: box, confidence: 0.95)
        for candidates in [[flat, sameWinner], [sameWinner, flat]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [earlier]), (top: tops[1], lines: candidates)],
                                imageHeight: imageHeight)
            XCTAssertEqual(m.lines, [sameWinner], "\(candidates.map(\.text))")
            XCTAssertEqual(m.alternates, [flat], "\(candidates.map(\.text))")
        }
    }

    /// CHE-867: three-band overlap (Bands.swift:90). Band 0 reads the original box, band 1 reads a
    /// matching flat line inside it, and band 2 replaces band 0's box with different text. Because
    /// flat deduplication runs against final surviving readings, band 1's flat line stays on the
    /// page instead of dropping both copies of the original text. When band 2's winner carries the
    /// same text, the winning band 2 reading survives (distinct confidence) and the flat line
    /// stays an alternate.
    func testDuplicateFlatLineSurvivesWhenAThirdBandReplacesItsEarlierMatch() {
        let imageHeight = 860
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(tops, [0, 320, 348])
        let box = CGRect(x: 40, y: 430, width: 200, height: 16)
        let earlier = OCRLine(text: "original label", bbox: box, confidence: 0.9)
        let flat = OCRLine(text: earlier.text, bbox: CGRect(x: 40, y: 438, width: 200, height: 0), confidence: 0.8)
        let winner = OCRLine(text: "replaced label", bbox: box, confidence: 0.95)
        let replaced = Bands.merge(whole: [],
                                   bands: [(top: tops[0], lines: [earlier]),
                                           (top: tops[1], lines: [flat]),
                                           (top: tops[2], lines: [winner])],
                                   imageHeight: imageHeight)
        XCTAssertEqual(replaced.lines, [winner, flat])
        XCTAssertEqual(replaced.alternates, [earlier])
        let sameWinner = OCRLine(text: earlier.text, bbox: box, confidence: 0.95)
        let kept = Bands.merge(whole: [],
                               bands: [(top: tops[0], lines: [earlier]),
                                       (top: tops[1], lines: [flat]),
                                       (top: tops[2], lines: [sameWinner])],
                               imageHeight: imageHeight)
        XCTAssertEqual(kept.lines, [sameWinner])
        XCTAssertEqual(kept.alternates, [flat])
    }

    /// CHE-867: ordinary unlinked peers in the same band are preserved regardless of candidate
    /// order; only a reading from another band or a linked replacement winner suppresses a flat
    /// duplicate.
    func testUnlinkedSameBandFlatAndContainingLineStayOnPageInBothOrders() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let normal = OCRLine(text: "same band label", bbox: CGRect(x: 40, y: 400, width: 200, height: 16), confidence: 0.9)
        let flat = OCRLine(text: "same band label", bbox: CGRect(x: 40, y: 408, width: 200, height: 0), confidence: 0.8)
        for candidates in [[normal, flat], [flat, normal]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: candidates)], imageHeight: imageHeight)
            XCTAssertEqual(m.lines, candidates, "\(candidates.map(\.bbox))")
            XCTAssertEqual(m.alternates, [], "\(candidates.map(\.bbox))")
        }
        let flatA = OCRLine(text: "same band flat", bbox: CGRect(x: 40, y: 400, width: 200, height: 0), confidence: 0.9)
        let flatB = OCRLine(text: "same band flat", bbox: CGRect(x: 40, y: 400, width: 200, height: 0), confidence: 0.8)
        for candidates in [[flatA, flatB], [flatB, flatA]] {
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: candidates)], imageHeight: imageHeight)
            XCTAssertEqual(m.lines, candidates, "\(candidates.map(\.confidence))")
            XCTAssertEqual(m.alternates, [], "\(candidates.map(\.confidence))")
        }
    }

    /// The flat duplicate rule leaves whole-pass coverage and normal merges as they were.
    func testDuplicateFlatRuleLeavesWholePassCoverageAndNormalMergesUnchanged() {
        let imageHeight = 832
        let tops = Bands.plan(height: imageHeight)
        let m = GoldenTests.joinMarker
        let value = GoldenTests.assemble("sample" + m + "token9")
        let whole = [line(GoldenTests.assemble("API_KEY" + m + "=" + value), y: 400)]
        let flat = OCRLine(text: value, bbox: CGRect(x: 300, y: 408, width: 200, height: 0), confidence: 0.9)
        let covered = Bands.merge(whole: whole, bands: [(top: tops[0], lines: [flat])], imageHeight: imageHeight)
        XCTAssertEqual(covered.lines, whole)
        XCTAssertEqual(covered.alternates, [flat])
        let normal = line("same", y: 380)
        let merged = Bands.merge(whole: [], bands: [(top: tops[0], lines: [normal]),
                                                    (top: tops[1], lines: [line("same", y: 380)])],
                                 imageHeight: imageHeight)
        XCTAssertEqual(merged.lines, [normal])
        XCTAssertEqual(merged.alternates, [])
    }

    /// The page as the text path prints it, with all whitespace removed, so two boxes on one row
    /// read the same whether a band split them or not.
    func squeezed(_ lines: [OCRLine]) -> String {
        Layout.text(Layout.render(lines)).filter { !$0.isWhitespace }
    }

    /// The spaced alternate a row decided once adds for its losing reading: its lines left to
    /// right, joined with spaces, over their union (after the joined-without-space one, where
    /// the pieces touch).
    func joinedRow(_ ls: [OCRLine]) -> OCRLine {
        let row = ls.sorted { $0.bbox.minX < $1.bbox.minX }
        return OCRLine(text: row.map(\.text).joined(separator: " "),
                       bbox: row.dropFirst().reduce(row[0].bbox) { $0.union($1.bbox) },
                       confidence: row.map(\.confidence).min()!)
    }

    /// CHE-479: two bands split one row at different token boundaries. Band 0 reads `export KEY=`
    /// and `secret`, band 1 reads `export` and `KEY=secret`. The two readings of `KEY=` overlap by
    /// under half, so half overlaps alone made two groups: `export` beat `export KEY=` and
    /// `KEY=secret` lost to `secret`, leaving the bare value with no key on the page; with the y
    /// values swapped `KEY=` was on the page twice. A fresh line and an earlier line on the same
    /// row that overlap by more than a graze now join one group when band 0's lines span each
    /// band 1 line, so the row is decided once.
    func testARowTwoBandsSplitAtDifferentTokensIsDecidedOnce() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320])
        let keyed = line("export KEY=", y: 408, x: 40, width: 220)                   // margin 96 in band 0
        let value = line("secret", y: 408, x: 270, width: 120)                        // margin 96 in band 0
        func merge(_ pieces: [OCRLine]) -> Bands.Merged {
            Bands.merge(whole: [], bands: [(top: tops[0], lines: [keyed, value]), (top: tops[1], lines: pieces)],
                        imageHeight: imageHeight)
        }
        // Band 1's readings straddle band 0's margins (95 and 97 against 96 and 96), in both y orders.
        for (exportY, joinedY) in [(409, 407), (407, 409)] as [(CGFloat, CGFloat)] {
            let export = line("export", y: exportY, x: 40, width: 120)
            let joined = line("KEY=secret", y: joinedY, x: 170, width: 220)
            XCTAssertFalse(Bands.overlapsHalf(keyed.bbox, joined.bbox), "the repro needs an under-half overlap")
            for pieces in [[export, joined], [joined, export]] {
                let m = merge(pieces)
                let label = "y \(exportY)/\(joinedY), \(pieces.map(\.text))"
                XCTAssertEqual(m.lines, [keyed, value], label)
                XCTAssertEqual(m.alternates, pieces + [joinedRow(pieces)], label)
                // Text path: the value never shows without its key, and the key shows once.
                XCTAssertEqual(squeezed(m.lines), "exportKEY=secret", label)
            }
        }
        // Both band 1 readings beat both band 0 readings: they replace the row together.
        let export2 = line("export", y: 410, x: 40, width: 120)                       // margin 98 in band 1
        let joined2 = line("KEY=secret", y: 409, x: 170, width: 220)                  // margin 97 in band 1
        let m = merge([export2, joined2])
        XCTAssertEqual(m.lines, [export2, joined2])
        XCTAssertEqual(m.alternates, [keyed, value, joinedRow([keyed, value])])
        XCTAssertEqual(squeezed(m.lines), "exportKEY=secret")
        // Mask safety: every reading is on the page or an alternate.
        XCTAssertEqual(Set((m.lines + m.alternates).map(\.text)),
                       Set([keyed, value, export2, joined2, joinedRow([keyed, value])].map(\.text)))
    }

    /// A row decided once keeps the losing band's whole reading as one more alternate, after the
    /// rest (fuzz of the stacked text path): band 0 cuts the key (`passwor` | `d: <value> ...`) and
    /// wins, band 1 reads `password:` | `<value> ...`. No page box and no single alternate holds
    /// the key beside the value, so the alternates pass needs band 1's row joined.
    func testALosingSplitRowIsAlsoOneJoinedAlternate() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320])
        let pw = "hunter" + "2xyz"
        let cutKey = line("passwor", y: 407, x: 38, width: 57)
        let cutRest = line("d: \(pw) user: bob", y: 409, height: 17, x: 94, width: 186)
        let key = line("password:", y: 407, height: 15, x: 38, width: 75)
        let rest = line("\(pw) user: bob", y: 409, x: 119, width: 161)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [cutKey, cutRest]), (top: tops[1], lines: [key, rest])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [cutKey, cutRest])
        XCTAssertEqual(m.alternates.dropLast(), [key, rest])
        let row = m.alternates.last
        XCTAssertEqual(row?.text, "password: \(pw) user: bob")
        XCTAssertEqual(row?.bbox, key.bbox.union(rest.bbox))
        // A row one band read as one box has no joined alternate: the box is its own reading.
        let whole = line("password: \(pw) user: bob", y: 408, x: 38, width: 242)
        let one = Bands.merge(whole: [], bands: [(top: tops[0], lines: [cutKey, cutRest]), (top: tops[1], lines: [whole])],
                              imageHeight: imageHeight)
        XCTAssertFalse(one.alternates.contains { $0.text == "passwor d: \(pw) user: bob" }, "\(one.alternates.map(\.text))")
    }

    /// The same-row link needs more than a graze (Fable review: test the threshold itself). The
    /// card's row with band 1's value box moved right until it overlaps `export KEY=` by exactly
    /// half the box height (8 px) is not linked, so the row splits as before CHE-479; one pixel
    /// more links it. Band 1 reads `export KE` | `Y=secret`: its first box reaches to 245, so each
    /// band's boxes span the other's, and both bands read the same characters, so the linked row
    /// is clean.
    func testASameRowGrazeDoesNotLink() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let keyed = line("export KEY=", y: 408, x: 40, width: 220)                   // x 40-260, margin 96 in band 0
        let value = line("secret", y: 408, x: 270, width: 120)                        // margin 96 in band 0
        let export = line("export KE", y: 409, x: 40, width: 205)                     // x 40-245, margin 97 in band 1
        for touch: CGFloat in [8, 9] {
            let joined = line("Y=secret", y: 407, x: 260 - touch, width: 130 + touch)   // margin 95 in band 1, ends at 390
            XCTAssertEqual(Bands.sameRow(keyed.bbox, joined.bbox), touch > 8, "touch \(touch)")
            XCTAssertFalse(Bands.overlapsHalf(keyed.bbox, joined.bbox))
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [keyed, value]), (top: tops[1], lines: [export, joined])],
                                imageHeight: imageHeight)
            if touch > 8 {
                XCTAssertEqual(m.lines, [keyed, value], "touch \(touch)")
                XCTAssertEqual(m.alternates, [export, joined, joinedRow([export, joined])], "touch \(touch)")
            } else {
                // Not linked: decided apart, as before CHE-479.
                XCTAssertEqual(m.lines, [export, value], "touch \(touch)")
                XCTAssertEqual(m.alternates, [joined, keyed], "touch \(touch)")
            }
        }
        // Boxes with a non-finite edge link nothing.
        XCTAssertFalse(Bands.sameRow(keyed.bbox, CGRect(x: CGFloat.nan, y: 408, width: 100, height: 16)))
    }

    /// Fable review of CHE-479: band 0 missed the key (`export`, `secret`), band 1 reads
    /// `export KEY=s` over `export` and a little of `secret`. That line read text no band 0 line
    /// holds, so it is not tied to `secret`'s group: it beats `export` on its own and stays on the
    /// page, as before CHE-479. Tied, `secret`'s loss took the only reading of `KEY=` with it and
    /// left the bare value on the page.
    func testALineReadingTextNoEarlierLineHoldsIsNotTiedToAnotherGroup() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let export = line("export", y: 408, x: 40, width: 120)                        // margin 96 in band 0, x 40-160
        let value = line("secret", y: 408, x: 270, width: 120)                        // margin 96 in band 0, x 270-390
        let keyed = line("export KEY=s", y: 409, x: 40, width: 250)                   // margin 97 in band 1, x 40-290
        let value1 = line("secret", y: 407, x: 270, width: 120)                       // margin 95 in band 1
        XCTAssertTrue(Bands.sameRow(value.bbox, keyed.bbox))
        XCTAssertFalse(Bands.spans(keyed.bbox, by: [export.bbox, value.bbox]))
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [export, value]), (top: tops[1], lines: [keyed, value1])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [keyed, value])
        XCTAssertEqual(m.alternates, [export])
        XCTAssertTrue(squeezed(m.lines).contains("KEY="), "the only reading of the key stays on the page")
    }

    func testSpans() {
        let box = CGRect(x: 100, y: 0, width: 200, height: 16)                       // x 100-300: gaps to 12 px, ends to 4
        func r(_ a: CGFloat, _ b: CGFloat, y: CGFloat = 0, height: CGFloat = 16) -> CGRect {
            CGRect(x: a, y: y, width: b - a, height: height)
        }
        XCTAssertTrue(Bands.spans(box, by: [r(90, 200), r(210, 310)]))                // 10 px gap
        XCTAssertTrue(Bands.spans(box, by: [r(212, 310), r(90, 200)]))                // 12 px gap, any order
        XCTAssertFalse(Bands.spans(box, by: [r(90, 200), r(213, 310)]))               // 13 px gap
        XCTAssertTrue(Bands.spans(box, by: [r(104, 296)]))                            // 4 px short at each end
        XCTAssertFalse(Bands.spans(box, by: [r(105, 310)]))                           // 5 px short at the left
        XCTAssertFalse(Bands.spans(box, by: [r(90, 295)]))                            // 5 px short at the right
        XCTAssertFalse(Bands.spans(box, by: []))
        XCTAssertFalse(Bands.spans(CGRect(x: CGFloat.nan, y: 0, width: 10, height: 16), by: [r(0, 400)]))
        XCTAssertTrue(Bands.spans(box, by: [CGRect(x: CGFloat.nan, y: 0, width: 10, height: 16), r(90, 310)]))
        // Only boxes on the box's own row count (Neon review): a box over two rows, or a box on
        // the next row, does not cover it.
        XCTAssertFalse(Bands.spans(box, by: [r(90, 310, height: 40)]))
        XCTAssertFalse(Bands.spans(box, by: [r(90, 310, y: 20)]))
        XCTAssertFalse(Bands.spans(box, by: [r(90, 200), r(205, 310, y: 20)]))
        // A narrow box needs an overlapping box (Neon review): nearby boxes or empty ones do not
        // cover it through the end tolerance.
        let narrow = CGRect(x: 100, y: 0, width: 10, height: 16)
        XCTAssertFalse(Bands.spans(narrow, by: [r(80, 99), r(111, 130)]))
        XCTAssertFalse(Bands.spans(narrow, by: [r(105, 105)]))
        XCTAssertTrue(Bands.spans(narrow, by: [r(95, 108)]))
    }

    /// Fable review of CHE-479, round 2: band 1 read the key band 0 missed (`KEY=ab` over band 0's
    /// `abc`), and its `c def` row-links to `abc` too. `KEY=ab` is not spanned by band 0's lines
    /// (nothing of band 0 lies under `KEY=`), so the row is not joined and each half is decided as
    /// before CHE-479: in both y orders the result is main's, and with `KEY=ab` the stronger
    /// reading the key stays on the page.
    func testARowJoinNeedsEveryNewLineSpanned() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let abc = line("abc", y: 408, x: 100, width: 120)                             // margin 96 in band 0, x 100-220
        let def = line("def", y: 408, x: 230, width: 120)                             // margin 96 in band 0, x 230-350
        for (keyY, restY) in [(409, 407), (407, 409)] as [(CGFloat, CGFloat)] {
            let key = line("KEY=ab", y: keyY, x: 0, width: 180)                       // x 0-180
            let rest = line("c def", y: restY, x: 190, width: 160)                    // x 190-350
            XCTAssertTrue(Bands.sameRow(abc.bbox, rest.bbox))
            XCTAssertFalse(Bands.spans(key.bbox, by: [abc.bbox, def.bbox]))
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [abc, def]), (top: tops[1], lines: [key, rest])],
                                imageHeight: imageHeight)
            let label = "y \(keyY)/\(restY)"
            if keyY > restY {
                XCTAssertEqual(m.lines, [key, def], label)
                XCTAssertEqual(m.alternates, [rest, abc], label)
                XCTAssertTrue(squeezed(m.lines).contains("KEY="), label)
            } else {
                XCTAssertEqual(m.lines, [abc, rest], label)
                XCTAssertEqual(m.alternates, [key, def], label)
            }
        }
    }

    /// Neon review of CHE-479: band 0 read a row in three pieces and band 1 in two, both band 1
    /// lines over the middle piece by under half. When band 1 wins the row, the middle piece leaves
    /// with the rest of band 0's row; before, it stayed between the new lines and printed the
    /// middle of the value twice. When band 1 loses, band 0's row stays whole.
    func testAWinningRowReplacesTheMiddlePieceItSpans() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let a = line("export KEY=", y: 408, x: 40, width: 120)                       // margin 96 in band 0, x 40-160
        let b = line("my_secret_val", y: 408, x: 170, width: 140)                     // margin 96 in band 0, x 170-310
        let c = line("# prod", y: 408, x: 320, width: 100)                            // margin 96 in band 0, x 320-420
        for (y, wins) in [(410, true), (407, false)] as [(CGFloat, Bool)] {
            let f1 = line("export KEY=my_se", y: y, x: 40, width: 195)                // x 40-235
            let f2 = line("cret_val # prod", y: y, x: 245, width: 175)                // x 245-420
            XCTAssertFalse(Bands.overlapsHalf(b.bbox, f1.bbox))
            XCTAssertFalse(Bands.overlapsHalf(b.bbox, f2.bbox))
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a, b, c]), (top: tops[1], lines: [f1, f2])],
                                imageHeight: imageHeight)
            if wins {
                XCTAssertEqual(m.lines, [f1, f2])
                XCTAssertEqual(m.alternates, [a, b, c, joinedRow([a, b, c])])
                XCTAssertEqual(squeezed(m.lines), "exportKEY=my_secret_val#prod")
            } else {
                XCTAssertEqual(m.lines, [a, b, c])
                XCTAssertEqual(m.alternates, [f1, f2, joinedRow([f1, f2])])
            }
        }
    }

    /// A same-row link only ties a line that half overlaps something already or that the earlier
    /// band already read: band 0 read the row with a gap (`export`, `secret`, no `KEY=`), band 1
    /// reads `expo` over `export` and `xport KEY=` over the gap and a little of `export`.
    /// `xport KEY=` overlaps nothing by half and band 0 never read its text, so it is added as it
    /// always was; joining it to `expo`'s losing group would have sent the only reading of `KEY=`
    /// to the alternates and left the bare value on the page. A guard, not a regression test: main
    /// passes it, and a fix that linked every same-row line would fail it.
    func testALineWithNoHalfOverlapIsAddedEvenBesideALosingGroup() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let export = line("export", y: 408, x: 40, width: 120)                        // margin 96 in band 0, x 40-160
        let value = line("secret", y: 408, x: 270, width: 120)                        // margin 96 in band 0
        let expo = line("expo", y: 407, x: 40, width: 80)                             // margin 95 in band 1, inside `export`
        let key = line("xport KEY=", y: 407, x: 130, width: 130)                      // margin 95 in band 1, x 130-260
        XCTAssertFalse(Bands.overlapsHalf(export.bbox, key.bbox))
        XCTAssertTrue(Bands.sameRow(export.bbox, key.bbox))
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [export, value]), (top: tops[1], lines: [expo, key])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [export, value, key])
        XCTAssertEqual(m.alternates, [expo])
        XCTAssertTrue(squeezed(m.lines).contains("KEY="), "the only reading of the key stays on the page")
    }

    /// Neon review of CHE-479, round 2: band 1 dropped an `=` (`export k` where band 0 read
    /// `export` and `k=`). `export k` ends 11 px short of `k=`'s right edge, so band 1's boxes do
    /// not span `k=` (and band 1 reads one character fewer), the row is not decided once, `k=` is
    /// not replaced with `export`, and the `=` stays on the page, as before CHE-479.
    func testAWinnerDoesNotReplaceAnEarlierLineWhoseTextItLacks() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let a = line("export", y: 408, x: 40, width: 110)                             // margin 96 in band 0, x 40-150
        let b = line("k=", y: 408, x: 158, width: 20)                                 // margin 96 in band 0, x 158-178
        let c = line("secret", y: 408, x: 185, width: 120)                            // margin 96 in band 0, x 185-305
        let f1 = line("export k", y: 409, x: 40, width: 127)                          // margin 97 in band 1, x 40-167
        let f2 = line("secret", y: 409, x: 185, width: 120)                           // margin 97 in band 1
        XCTAssertTrue(Bands.sameRow(b.bbox, f1.bbox))
        XCTAssertFalse(Bands.overlapsHalf(b.bbox, f1.bbox))
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a, b, c]), (top: tops[1], lines: [f1, f2])],
                            imageHeight: imageHeight)
        XCTAssertEqual(m.lines, [f1, b, f2])
        XCTAssertEqual(m.alternates, [a])
        XCTAssertTrue(m.lines.contains(b), "the only reading of the `=` stays on the page")
    }

    /// Neon review of CHE-479, round 2: band 1 read a leading `k=` that band 0 missed, 12 px left of
    /// band 0's `ab`. Band 0's boxes do not span `k=a` (it starts 12 px left of them), so the row
    /// is not decided once and `k=a` is decided on its own, as before CHE-479.
    func testALeadingKeyTheEarlierBandMissedIsNotJoined() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let a = line("ab", y: 408, x: 112, width: 88)                                 // margin 96 in band 0, x 112-200
        let b = line("cd", y: 408, x: 210, width: 100)                                // margin 96 in band 0, x 210-310
        let f1 = line("k=a", y: 409, x: 100, width: 50)                               // margin 97 in band 1, x 100-150
        let f2 = line("b cd", y: 407, x: 160, width: 150)                             // margin 95 in band 1, x 160-310
        XCTAssertFalse(Bands.spans(f1.bbox, by: [a.bbox, b.bbox]))
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a, b]), (top: tops[1], lines: [f1, f2])],
                            imageHeight: imageHeight)
        XCTAssertTrue(m.lines.contains(f1), "the only reading of the key stays on the page")
    }

    /// Neon review of CHE-479, round 2: a joined row next to a tall new box over two rows. The
    /// joined row replaces `export KEY=` only through `export`'s half overlap, so `KEY=secret` keeps
    /// replacing just `secret`, is still the tall box's duplicate, and prints once.
    func testAJoinedRowLineInsideATallBoxIsStillItsDuplicate() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let a = line("export KEY=", y: 408, x: 40, width: 220)                       // x 40-260
        let b = line("secret", y: 408, x: 270, width: 120)                            // x 270-390
        let r2 = line("next row", y: 432, x: 170, width: 220)
        let f1 = line("export", y: 410, x: 40, width: 120)
        let f2 = line("KEY=secret", y: 409, x: 170, width: 220)
        let tall = line("KEY=secret next row", y: 409, height: 40, x: 170, width: 220)
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a, b, r2]), (top: tops[1], lines: [f1, f2, tall])],
                            imageHeight: imageHeight)
        let squeezedPage = squeezed(m.lines)
        XCTAssertEqual(squeezedPage.components(separatedBy: "KEY=").count - 1, 1, squeezedPage)
        XCTAssertEqual(squeezedPage.components(separatedBy: "secret").count - 1, 1, squeezedPage)
    }

    /// Neon review of CHE-479, round 2: band 0 read a row in two pieces and band 1 in three, the
    /// middle one (`my_secret_val`) over both of band 0's lines by under half. Each band's boxes span
    /// the other's and both read the same characters, so the middle one joins the row and the row
    /// is decided once; before, it
    /// was added beside the row that kept band 0's readings, printing the value twice.
    func testAMiddlePieceTheEarlierBandReadJoinsTheRow() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let a = line("export KEY= my_se", y: 408, x: 40, width: 195)                 // margin 96 in band 0, x 40-235
        let b = line("cret_val # prod", y: 408, x: 245, width: 175)                   // margin 96 in band 0, x 245-420
        for (y, wins) in [(407, false), (410, true)] as [(CGFloat, Bool)] {
            let f1 = line("export KEY=", y: y, x: 40, width: 120)                     // x 40-160
            let f2 = line("my_secret_val", y: y, x: 170, width: 140)                  // x 170-310
            let f3 = line("# prod", y: y, x: 320, width: 100)                         // x 320-420
            XCTAssertFalse(Bands.overlapsHalf(a.bbox, f2.bbox))
            XCTAssertFalse(Bands.overlapsHalf(b.bbox, f2.bbox))
            let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: [a, b]), (top: tops[1], lines: [f1, f2, f3])],
                                imageHeight: imageHeight)
            if wins {
                XCTAssertEqual(m.lines, [f1, f2, f3])
                XCTAssertEqual(m.alternates, [a, b, joinedRow([a, b])])
            } else {
                XCTAssertEqual(m.lines, [a, b])
                XCTAssertEqual(m.alternates, [f1, f2, f3, joinedRow([f1, f2, f3])])
            }
            XCTAssertEqual(squeezed(m.lines), "exportKEY=my_secret_val#prod", "y \(y)")
        }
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

    // MARK: - Fable pre-PR review repros (fuzz pages, readings as the bands gave them)

    func box(_ t: String, _ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat, _ hh: CGFloat) -> OCRLine {
        OCRLine(text: t, bbox: CGRect(x: x0, y: y, width: x1 - x0, height: hh), confidence: 0.9)
    }

    /// Finding 6: band 640 missed the `g` of `postgres` (`DB_URL=post` | `res://u:p@h/db`, an
    /// 8 px gap, as wide as a word space). The gap alone let band 960's reading span it and the
    /// row was decided once, so band 960's `L=postgres:/` went to the alternates. The two
    /// readings do not hold the same characters, so the row is not decided once: each line is
    /// decided as before CHE-479 and `L=postgres:/` reaches the page.
    func testAPieceOneBandMissedKeepsTheRowApart() {
        let b640 = [box("DB_URL=post", 40, 130, 1001, 16), box("res://u:p@h/db", 138, 248, 1001, 16)]
        let b960 = [box("DB_UR", 42, 79, 1001, 16), box("L=postgres:/", 78, 176, 1005, 16), box("/u:p@h/db", 175, 249, 1003, 16)]
        XCTAssertTrue(b960.allSatisfy { Bands.spans($0.bbox, by: b640.map(\.bbox)) })   // the gap alone spans
        XCTAssertNotEqual(Bands.characters(b640), Bands.characters(b960))
        let m = Bands.merge(whole: [], bands: [(top: 640, lines: b640), (top: 960, lines: b960)], imageHeight: 1472)
        XCTAssertTrue(m.lines.contains { $0.text == "L=postgres:/" }, "\(m.lines.map(\.text))")
    }

    /// Finding 3: an ssh row whose earlier lines came from two bands (640, margins about 100, and
    /// 960, margin 89.5) against band 1024's reading. Decided once, one margin decided against
    /// both bands' lines. The group is not decided once when its earlier lines come from two
    /// bands: the page prints `22` once on the ssh row, and `pw=zz1` once, on the row below.
    func testARowWhoseEarlierLinesCameFromTwoBandsIsNotDecidedOnce() {
        let whole = [box("d=77", 106, 134, 1060, 16)]
        let b640 = [box("ssh k=v", 41, 64, 1045, 33), box("ssh", 42, 64, 1044, 16), box("-i key", 73, 121, 1044, 15),
                    box("-p", 130, 146, 1041, 17), box("22 root@host", 154, 246, 1045, 15), box("k=v9x", 42, 82, 1060, 17),
                    box("8 id=77 pw=zz1", 82, 193, 1064, 15), box("password:", 42, 111, 1080, 17),
                    box("hunter2xyz", 118, 199, 1081, 16), box("user:", 207, 247, 1083, 16), box("bob", 254, 278, 1081, 15)]
        let b960 = [box("ssh", 41, 66, 1042, 15), box("-i key -p 22 root@host", 71, 246, 1042, 15),
                    box("k=v9x8 id=77", 38, 137, 1061, 17), box("pw=zz1", 146, 191, 1062, 15),
                    box("password: hunter2xyz user: bob", 38, 281, 1081, 15)]
        let b1024 = [box("ss", 41, 57, 1045, 15), box("h -i key", 55, 121, 1042, 17), box("-p 22 root@host", 127, 248, 1042, 16),
                     box("k=v9x8 id=77", 39, 135, 1062, 16), box("pw=zz1 nter2xy", 136, 191, 1063, 36),
                     box("pw=zz1", 143, 193, 1064, 15), box("password:", 41, 113, 1083, 16),
                     box("hunter2xyz user: bob", 122, 281, 1083, 16)]
        let m = Bands.merge(whole: whole, bands: [(top: 640, lines: b640), (top: 960, lines: b960), (top: 1024, lines: b1024)],
                            imageHeight: 1536)
        let row = m.lines.filter { $0.bbox.midY < 1056 && $0.bbox.height < 20 }.map(\.text).joined().filter { !$0.isWhitespace }
        XCTAssertEqual(row.components(separatedBy: "22").count - 1, 1, "\(m.lines.map(\.text))")
        XCTAssertEqual(row.components(separatedBy: "pw=zz1").count - 1, 0)
        let pw = m.lines.map(\.text).joined(separator: " ")
        XCTAssertEqual(pw.components(separatedBy: "pw=zz1").count - 1, 1, "\(m.lines.map(\.text))")
    }

    /// Finding 4: two `secret = Mn4bV7cX1zLk # dev key` rows. Decided once, band 640's
    /// second-row pieces lost and went to the alternates, and then another band 640 line that
    /// half-overlaps one of the group's earlier lines won and removed it, so neither reading of
    /// `X1zLk` stayed on the page. A group that a new line outside it half-overlaps is not
    /// decided once, and the value's characters stay on the page.
    func testARowAnOutsideLineAlsoOverlapsIsNotDecidedOnce() {
        let b320 = [box("secret = Mn4bV7cX1zLk # dev", 39, 256, 708, 17), box("key", 262, 290, 707, 16),
                    box("secre", 38, 80, 730, 17), box("t =", 81, 102, 727, 15), box("M", 110, 118, 731, 17),
                    box("n4bV7cX1zLk # dev key", 118, 290, 728, 15), box("to", 41, 55, 753, 16), box("ken", 56, 82, 755, 16),
                    box("= Qw8rT5yU3iOp ok more", 89, 262, 751, 16)]
        let b640 = [box("secret", 39, 88, 706, 15), box("= Mn4bV7cX1zLk # dev ke", 97, 282, 704, 17), box("y", 280, 289, 705, 15),
                    box("secret = Mn4b", 38, 145, 729, 17), box("V7cX1zLk", 143, 207, 730, 17), box("# dev", 218, 256, 730, 15),
                    box("key", 263, 289, 729, 16), box("tok", 41, 65, 753, 17), box("en = Qw8rT5yU3iOp ok more", 66, 262, 752, 17)]
        let m = Bands.merge(whole: [], bands: [(top: 320, lines: b320), (top: 640, lines: b640)], imageHeight: 1152)
        let row2 = m.lines.filter { $0.bbox.midY > 732 && $0.bbox.midY < 742 }.sorted { $0.bbox.minX < $1.bbox.minX }
        XCTAssertTrue(row2.map(\.text).joined().contains("X1zLk"), "\(row2.map(\.text))")
    }

    /// The joined losing row also gets an alternate without the space where its pieces touch
    /// (a word cut in two), so a value cut inside reads whole: `hunt` | `er` | `2xyz`. It comes
    /// before the spaced join, so a part hit on the spaced join cannot block it.
    func testALosingRowWhosePiecesTouchIsAlsoJoinedWithoutTheSpace() {
        let imageHeight = 3 * h
        let tops = Bands.plan(height: imageHeight)
        let winner = [box("pa", 38, 57, 407, 17), box("ssword: hun", 57, 145, 408, 16), box("ter2x", 142, 186, 407, 17),
                      box("yz user: bob", 186, 278, 410, 17)]
        let loser = [box("password:", 41, 112, 406, 15), box("hunt", 120, 153, 410, 16), box("er", 150, 170, 409, 16),
                     box("2xyz user: bob", 166, 281, 406, 16)]
        // Band 0's readings sit nearer its middle, so they win and band 1's are the losing row.
        let m = Bands.merge(whole: [], bands: [(top: tops[0], lines: winner), (top: tops[1], lines: loser)], imageHeight: imageHeight)
        XCTAssertEqual(m.lines, winner)
        XCTAssertEqual(m.alternates.suffix(2).map(\.text), ["password: hunter2xyz user: bob", "password: hunt er 2xyz user: bob"])
    }

    /// Fuzz (clean+tall+whole) drop: band 320's tall `password: hunter2xyz export API_KEY=Zq7mW`
    /// box sits over the password row, and the row's band 320 pieces were decided once against
    /// band 0's. Then the tall box won and took `password:` and `hunter2xyz user: bob` off the
    /// page, and `user:` and `bob` with the row group, so no reading of `user: bob` stayed. With
    /// a new line outside the group over its earlier lines, the row is not decided once.
    func testATallBoxOverARowKeepsTheRowItDoesNotCover() {
        let whole = [box("secret = Mn4bV7cX1", 41, 183, 450, 17)]
        let b0 = [box("key", 266, 288, 450, 16), box("Mn4bV7cX1zLk # dev", 112, 256, 448, 15), box("=", 97, 102, 449, 16),
                  box("secret", 42, 86, 450, 15), box("prod", 282, 310, 429, 15), box("W2xK9pLt #", 192, 273, 427, 15),
                  box("API_KEY=Zq7m", 97, 194, 426, 16), box("export", 40, 86, 427, 15),
                  box("hunter2xyz user: bob", 121, 279, 410, 16), box("password:", 41, 110, 407, 17)]
        let b320 = [box("password: hunter2xyz export API_KEY=Zq7mW", 38, 200, 408, 35), box("password: hunter2xyz", 38, 199, 408, 17),
                    box("user:", 208, 249, 407, 15), box("bob", 257, 281, 410, 17), box("export API_KEY", 40, 154, 427, 16),
                    box("=Z", 153, 170, 428, 16), box("q7mW2xK9pLt", 167, 254, 429, 15), box("# prod", 262, 313, 427, 17),
                    box("secret =", 42, 105, 448, 15), box("Mn4bV7cX1zLk # dev key", 111, 287, 451, 16)]
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: b0), (top: 320, lines: b320)], imageHeight: 832)
        let page = m.lines.map(\.text).joined(separator: " ")
        XCTAssertTrue(page.contains("user:") && page.contains("bob"), "\(m.lines.map(\.text))")
    }

    /// Fuzz (big jitter) drop: band 320 read the second ssh row as `ssh -i secret` (a box over two
    /// rows) | `ssh -i` | `key -p 22 ro` | `ot@host`; band 640 as `ssh -i key -p` | `22 root@host`,
    /// with its own box over two rows above. Decided once, `key -p 22 ro` left the page and
    /// nothing on the page read `key -p` on that row.
    func testABoxOverTwoRowsDoesNotLetARowDropItsMiddle() {
        let b320 = [box("ssh -i", 41, 86, 749, 17), box("key -p 22", 101, 169, 746, 16), box("root", 167, 209, 749, 16),
                    box("@host", 209, 251, 745, 17), box("ssh -i secret", 39, 90, 769, 38), box("ssh -i", 41, 89, 768, 15),
                    box("key -p 22 ro", 98, 192, 767, 15), box("ot@host", 194, 249, 766, 16), box("se", 41, 55, 792, 16),
                    box("cret", 55, 89, 792, 16), box("=", 97, 104, 789, 15), box("Mn4bV7cX1zLk # dev key", 113, 294, 792, 16)]
        let b640 = [box("ssh -i ke ssh -i ke", 39, 114, 749, 38), box("y -p", 111, 142, 748, 17), box("22 root@host", 153, 250, 745, 17),
                    box("ssh -i key -p", 38, 150, 769, 17), box("22 root@host", 153, 247, 769, 15),
                    box("secret = Mn4bV7cX1zLk # dev key", 41, 289, 790, 17)]
        let m = Bands.merge(whole: [], bands: [(top: 320, lines: b320), (top: 640, lines: b640)], imageHeight: 1152)
        let row = m.lines.filter { $0.bbox.minY > 760 && $0.bbox.maxY < 790 }.map(\.text).joined(separator: " ")
        XCTAssertTrue(row.contains("key -p"), "\(m.lines.map(\.text))")
    }

    /// Fuzz (trims) dup: band 960 read the `export` row as `expo` | `rt API_KEY` |
    /// `Zq7mW2xK9pLt #`, after band 640 and before band 1024. Band 1024's row met earlier lines
    /// from two bands, so no one band's reading stood whole against it; decided once anyway, it
    /// put band 640's `# prod` beside band 960's `Zq7mW2xK9pLt #`, and the page read `#` twice.
    func testARowReadByThreeBandsDoesNotDoubleItsMiddle() {
        let b640 = [box("# prod", 263, 314, 1105, 15), box("Zq7mW2xK9pLt", 162, 257, 1102, 15),
                    box("API_KEY=", 97, 162, 1105, 17), box("export", 38, 90, 1102, 16)]
        let b960 = [box("expo", 42, 72, 1104, 16), box("rt API_KEY", 74, 150, 1102, 17), box("Zq7mW2xK9pLt #", 159, 271, 1102, 16)]
        let b1024 = [box("export", 42, 87, 1106, 15), box("API_KEY=Zq7mW", 95, 200, 1103, 15),
                     box("2xK9pLt #", 198, 274, 1106, 15), box("prod", 282, 311, 1102, 17)]
        let m = Bands.merge(whole: [], bands: [(top: 640, lines: b640), (top: 960, lines: b960), (top: 1024, lines: b1024)],
                            imageHeight: 1536)
        let page = m.lines.map(\.text).joined(separator: " ")
        XCTAssertEqual(page.filter { $0 == "#" }.count, 1, "\(m.lines.map(\.text))")
    }
}
