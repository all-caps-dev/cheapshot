import XCTest
import CoreGraphics
@testable import CheapshotCore

/// Vision hands back normalized rects with a bottom-left origin; everything downstream of
/// `OCR.perform` is pixels with a top-left origin. These two conversions have to be exact
/// inverses, because the regionOfInterest pass runs a box through both.
final class OCRGeometryTests: XCTestCase {
    func assertRoundTrips(_ r: CGRect, width: Int, height: Int, line: UInt = #line) {
        let back = OCR.normalized(OCR.pixels(r, width: width, height: height), width: width, height: height)
        XCTAssertEqual(back.minX, r.minX, accuracy: 1e-9, "minX", line: line)
        XCTAssertEqual(back.minY, r.minY, accuracy: 1e-9, "minY", line: line)
        XCTAssertEqual(back.width, r.width, accuracy: 1e-9, "width", line: line)
        XCTAssertEqual(back.height, r.height, accuracy: 1e-9, "height", line: line)
    }

    func testNormalizedIsTheInverseOfPixels() {
        assertRoundTrips(CGRect(x: 0.125, y: 0.165, width: 0.33, height: 0.085), width: 800, height: 400)
        assertRoundTrips(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), width: 1280, height: 720)
    }

    func testPixelsFlipsToATopLeftOrigin() {
        // The top-left quadrant in Vision's coordinates: x from 0, y from 0.75 up to 1.
        let r = OCR.pixels(CGRect(x: 0, y: 0.75, width: 0.5, height: 0.25), width: 800, height: 400)
        XCTAssertEqual(r, CGRect(x: 0, y: 0, width: 400, height: 100))
    }

    // MARK: - Word-cell statistics (the pure half of OCR.wordCells)

    /// Five monospace words at 8 px per character, one of them wide, so the median is unmoved and
    /// the coefficient of variation is the population standard deviation over the mean.
    func testCellStatisticsMedianAndVariation() {
        let words: [(width: CGFloat, count: Int)] = [(32, 4), (40, 5), (24, 3), (48, 6), (80, 8)]
        let stats = OCR.cellStatistics(words: words, lineWidth: 400)
        XCTAssertEqual(stats?.width, 8, "the cell is the median per-word cell, not the mean")
        // Cells are 8, 8, 8, 8, 10: mean 8.4, population sd 0.8, cv 0.8 / 8.4.
        XCTAssertEqual(stats?.variation ?? -1, 0.8 / 8.4, accuracy: 1e-9)
    }

    func testCellStatisticsPerfectlyFixedWidthHasZeroVariation() {
        let words: [(width: CGFloat, count: Int)] = [(24, 3), (40, 5), (56, 7)]
        let stats = OCR.cellStatistics(words: words, lineWidth: 200)
        XCTAssertEqual(stats?.width, 8)
        XCTAssertEqual(stats?.variation, 0)
    }

    /// Words under three characters, a box wider than 90% of the line, and a non-positive or
    /// non-finite width all drop out before the statistics; fewer than three survivors is nil.
    func testCellStatisticsFilters() {
        XCTAssertNil(OCR.cellStatistics(words: [(24, 3), (40, 5)], lineWidth: 200), "two words are no evidence")
        XCTAssertNil(OCR.cellStatistics(words: [(24, 3), (40, 5), (16, 2), (8, 1)], lineWidth: 200),
                     "short words must not count toward the three-word minimum")
        // The short-word cutoff is one constant, shared with the Vision walk in wordCells so the
        // box lookup is skipped for the same words the statistics would drop.
        let short = (width: CGFloat(8 * (OCR.minimumWordChars - 1)), count: OCR.minimumWordChars - 1)
        let long = (width: CGFloat(8 * OCR.minimumWordChars), count: OCR.minimumWordChars)
        XCTAssertNil(OCR.cellStatistics(words: [long, long, short], lineWidth: 200),
                     "a word one under minimumWordChars counted as a cell")
        XCTAssertEqual(OCR.cellStatistics(words: [long, long, long], lineWidth: 200)?.width, 8)
        XCTAssertNil(OCR.cellStatistics(words: [(24, 3), (40, 5), (190, 10)], lineWidth: 200),
                     "a box wider than 90% of the line is Vision handing back the line box")
        XCTAssertNil(OCR.cellStatistics(words: [(24, 3), (40, 5), (0, 4)], lineWidth: 200), "a zero-width word is not a cell")
        XCTAssertNil(OCR.cellStatistics(words: [(24, 3), (40, 5), (.nan, 4)], lineWidth: 200), "a NaN width is not a cell")
        XCTAssertNil(OCR.cellStatistics(words: [(24, 3), (40, 5), (.infinity, 4)], lineWidth: 200), "an infinite width is not a cell")
        XCTAssertNil(OCR.cellStatistics(words: [], lineWidth: 200))
        // Exactly 90% of the line still counts; the filtered set of three is enough.
        let edge = OCR.cellStatistics(words: [(24, 3), (40, 5), (180, 10), (16, 2)], lineWidth: 200)
        XCTAssertEqual(edge?.width, 8)
    }

    // MARK: - An observation with a box and no text candidate (CHE-71, CS-48)

    /// Vision can hand back a text observation whose `topCandidates(1)` is empty: it found text
    /// there and could not read it. It used to be dropped, so the mask never painted it. Now it is
    /// a line with empty text at confidence 0, in the same pixel space as any other line.
    func testNoCandidateIsAnEmptyLineAtConfidenceZero() throws {
        let box = CGRect(x: 0, y: 0.75, width: 0.5, height: 0.25)
        let line = try XCTUnwrap(OCR.observationLine(box: box, candidate: nil, minConfidence: 0,
                                                     roi: nil, width: 800, height: 400))
        XCTAssertEqual(line.text, "")
        XCTAssertEqual(line.confidence, 0)
        XCTAssertEqual(line.bbox, CGRect(x: 0, y: 0, width: 400, height: 100))
        XCTAssertNil(line.cellWidth)
    }

    /// At any floor above 0 (every read path's default, 0.3) the unread box is under the floor
    /// and dropped exactly as before, so the text output does not change.
    func testNoCandidateIsDroppedAtAFloorAboveZero() {
        let box = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05)
        XCTAssertNil(OCR.observationLine(box: box, candidate: nil, minConfidence: 0.3, roi: nil, width: 800, height: 400))
        XCTAssertNil(OCR.observationLine(box: box, candidate: nil, minConfidence: 0.01, roi: nil, width: 800, height: 400))
    }

    /// A read candidate keeps today's rules: its text and confidence, the floor, the region of
    /// interest, and a non-finite box dropped.
    func testACandidateKeepsItsTextConfidenceAndFloor() throws {
        let box = CGRect(x: 0, y: 0.75, width: 0.5, height: 0.25)
        let read = try XCTUnwrap(OCR.observationLine(box: box, candidate: ("token", 0.8), minConfidence: 0.3,
                                                     roi: nil, width: 800, height: 400))
        XCTAssertEqual(read.text, "token"); XCTAssertEqual(read.confidence, 0.8)
        XCTAssertNil(OCR.observationLine(box: box, candidate: ("faint", 0.2), minConfidence: 0.3, roi: nil, width: 800, height: 400))
        let roi = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        let inRegion = try XCTUnwrap(OCR.observationLine(box: CGRect(x: 0, y: 0, width: 1, height: 1), candidate: nil,
                                                         minConfidence: 0, roi: roi, width: 800, height: 400))
        XCTAssertEqual(inRegion.bbox, CGRect(x: 400, y: 200, width: 400, height: 200), "an unread box is moved out of the region too")
        XCTAssertNil(OCR.observationLine(box: CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1), candidate: nil,
                                         minConfidence: 0, roi: nil, width: 800, height: 400))
    }

    /// The text output never prints an unread line, even at `--min-confidence 0`: `recognizeLayout`
    /// reads only the lines with text.
    func testUnreadLinesStayOutOfTheTextOutput() {
        let lines = [OCRLine(text: "first", bbox: CGRect(x: 0, y: 0, width: 80, height: 16), confidence: 0.9),
                     OCRLine(text: "", bbox: CGRect(x: 0, y: 20, width: 80, height: 16), confidence: 0),
                     OCRLine(text: "second", bbox: CGRect(x: 0, y: 40, width: 80, height: 16), confidence: 0.9)]
        XCTAssertEqual(OCR.readLines(lines).map(\.text), ["first", "second"])
        XCTAssertEqual(Layout.text(Layout.render(OCR.readLines(lines))), "first\nsecond")
    }

    /// On a banded read an unread box stays out of the band merge and is kept beside it at
    /// confidence 0: dropped at a floor above 0, kept at 0. In the merge it would count as a
    /// whole-pass line covering its box (rule 3), so a line only a band read there would be set
    /// aside to `alternates` and lose its place on the page mask reads across lines.
    func testABandedReadKeepsUnreadBoxesOutOfTheMerge() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 3 * Bands.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let tops = Bands.plan(height: image.height)
        let bandRead = OCRLine(text: "key", bbox: CGRect(x: 4, y: 100, width: 40, height: 16), confidence: 0.9)
        // The whole pass found the same box and could not read it.
        let unread = OCRLine(text: "", bbox: bandRead.bbox, confidence: 0)
        func run(_ floor: Float) throws -> OCRResult {
            var k = 0
            return try OCR.readBands(image, tops: tops, whole: [unread], minConfidence: floor) { _ in
                defer { k += 1 }
                return k == 0 ? [bandRead] : []
            }
        }
        let atZero = try run(0)
        XCTAssertTrue(atZero.lines.contains(bandRead), "the band's reading is on the page, not only in alternates")
        XCTAssertTrue(atZero.lines.contains(unread), "the unread box is kept for mask to paint")
        XCTAssertEqual(atZero.alternates, [])
        XCTAssertEqual(try run(0.3).lines, [bandRead])
    }
    /// Only a line with no candidate is unread. An empty string Vision read at a real confidence
    /// keeps its place in the text output and the mask's re-read check, as before CHE-71
    /// (MaskDifferentialTests' blank lines are this kind).
    func testAnEmptyLineReadAtARealConfidenceIsNotUnread() {
        let box = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertTrue(OCR.isUnread(OCRLine(text: "", bbox: box, confidence: 0)))
        XCTAssertFalse(OCR.isUnread(OCRLine(text: "", bbox: box, confidence: 0.1)))
        XCTAssertFalse(OCR.isUnread(OCRLine(text: "x", bbox: box, confidence: 0)))
    }

    /// CHE-809: observationLine folds confusable Cyrillic look-alikes inside otherwise-ASCII
    /// tokens while leaving pure Cyrillic words untouched.
    func testObservationLineFoldsMixedCyrillicConfusables() throws {
        let box = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.1)
        let mixed = try XCTUnwrap(OCR.observationLine(box: box, candidate: ("client_id=440\u{0435}9a \u{0422}3", 0.9),
                                                      minConfidence: 0.3, roi: nil, width: 800, height: 400))
        XCTAssertEqual(mixed.text, "client_id=440e9a T3")
        let cyrillic = try XCTUnwrap(OCR.observationLine(box: box, candidate: ("\u{041F}\u{0440}\u{0438}\u{0432}\u{0435}\u{0442}", 0.9),
                                                         minConfidence: 0.3, roi: nil, width: 800, height: 400))
        XCTAssertEqual(cyrillic.text, "\u{041F}\u{0440}\u{0438}\u{0432}\u{0435}\u{0442}")
    }
}
