// Swift. The CHE-34 and CHE-64 differential: the live `OCR.shouldRetry` and `Masker.refusesBlank`
// against main's (`Frozen/OCRRetryMain2B15CBE.swift`), exhaustive over small grids. Both are pure,
// so no Vision call runs.
//
// Rule: nothing gets less strict. Wherever main retried, the branch retries, on an unbanded read and
// on a banded one, where main's read is the whole-image request (R2-2; its count and seconds are
// taken before main's monospace region re-reads, so a warm request within about 0.6 s of 3 s on
// a page with monospace runs is outside this claim); wherever main's probe
// threw, the branch's does. Wherever main's gate refused, the branch's refuses. The new trues are
// exactly the ones the cards name, and the counts are printed.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class OCRRetryDifferentialTests: XCTestCase {
    private struct ProbeFailed: Error {}

    private enum Outcome: Equatable { case yes, no, threw }

    private static func outcome(_ body: () throws -> Bool) -> Outcome {
        do { return try body() ? .yes : .no } catch { return .threw }
    }

    /// The probe answers: nil (no answer, a spent budget), a count, or a throw.
    private static let probes: [Int?] = [nil, 0, 4, 5, 20, -1]   // -1 stands for "throws"

    func testRetryIsAtLeastAsEagerAsMain() {
        var cells = 0, mainYes = 0, branchYes = 0, newYes = 0, threw = 0
        for firstCount in [0, 1, 4, 10] {
            for elapsed in [0.1, 2.9, 3, 40] {
                for screenshotLike in [false, true] {
                    for p in Self.probes {
                        let probe: () throws -> Int? = { if p == -1 { throw ProbeFailed() }; return p }
                        let main = Self.outcome { try OCRRetryMain2B15CBE.shouldRetry(firstCount: firstCount, elapsed: elapsed,
                                                                                       screenshotLike: screenshotLike, probe: probe) }
                        let live = Self.outcome { try OCR.shouldRetry(firstCount: firstCount, elapsed: elapsed,
                                                                      screenshotLike: screenshotLike, probe: probe) }
                        let cell = "first \(firstCount), \(elapsed) s, screenshotLike \(screenshotLike), probe \(p.map(String.init) ?? "nil")"
                        cells += 1
                        if main == .yes { mainYes += 1 }
                        if live == .yes { branchYes += 1 }
                        if main == .threw { threw += 1 }
                        if main == .yes { XCTAssertEqual(live, .yes, "main retried, the branch did not: \(cell)") }
                        if main == .threw { XCTAssertEqual(live, .threw, "main's probe threw, the branch's did not: \(cell)") }
                        if live != main {
                            // The only change: an empty first pass that is not screenshot-like and cold.
                            XCTAssertEqual(main, .no, cell)
                            XCTAssertEqual(live, .yes, cell)
                            XCTAssertTrue(firstCount == 0 && !screenshotLike && elapsed >= OCR.coldSeconds, "unexpected new retry: \(cell)")
                            newYes += 1
                        }
                    }
                }
            }
        }
        print("retry differential: \(cells) cells, main retries \(mainYes), branch retries \(branchYes), new retries \(newYes), main probe throws \(threw)")
        // firstCount 0, not screenshot-like, elapsed 3 or 40, any of the 6 probes.
        XCTAssertEqual(newYes, 2 * Self.probes.count)
        XCTAssertEqual(branchYes, mainYes + newYes)
    }

    func testGateIsAtLeastAsStrictAsMain() {
        let oneBox = [MaskBox(rect: CGRect(x: 10, y: 10, width: 80, height: 20), reason: .lowConfidence)]
        var cells = 0, mainYes = 0, branchYes = 0, newYes = 0
        for screenshotLike in [false, true] {
            for retried in [false, true] {
                for status in [OCR.Status.empty, .ok] {
                    for boxes in [[], oneBox] {
                        let main = OCRRetryMain2B15CBE.refusesBlank(screenshotLike: screenshotLike, status: status, boxes: boxes)
                        let live = Masker.refusesBlank(screenshotLike: screenshotLike, retried: retried, status: status, boxes: boxes)
                        let cell = "screenshotLike \(screenshotLike), retried \(retried), \(status), \(boxes.count) boxes"
                        cells += 1
                        if main { mainYes += 1 }
                        if live { branchYes += 1 }
                        if main { XCTAssertTrue(live, "main refused, the branch did not: \(cell)") }
                        if live && !main {
                            XCTAssertTrue(retried && !screenshotLike && status != .ok && boxes.isEmpty, "unexpected new refusal: \(cell)")
                            newYes += 1
                        }
                    }
                }
            }
        }
        print("gate differential: \(cells) cells, main refuses \(mainYes), branch refuses \(branchYes), new refusals \(newYes)")
        XCTAssertEqual(newYes, 1)
        XCTAssertEqual(branchYes, mainYes + newYes)
    }

    // MARK: - CHE-133 / CHE-203: the thin trigger (plan 2R "Strictness proof")

    private func row(_ i: Int, x: CGFloat) -> CGRect { CGRect(x: x, y: 40 + CGFloat(i) * 20, width: 600, height: 15) }

    /// Wherever main's `shouldRetry` (5b1767c, `Frozen/ShouldRetryMain5B1767C.swift`) retries,
    /// `OCR.needsRetry` retries too. Exhaustive over first count 0...60, probe nil or 0...60
    /// boxes, elapsed {0.4, 2.99, 3, 41} and both classifier values, with the probe boxes both on
    /// the read rows (a complete read) and off them (a missed pane).
    func testMainRetryingImpliesTheThinTriggerRetries() throws {
        var mainRetries = 0, branchRetries = 0, added = 0, cases = 0
        let reads = (0...60).map { n in
            (0..<n).map { RenderedLine(n: $0 + 1, text: "l\($0)", bbox: row($0, x: 40), confidence: 1, fenced: false) }
        }
        // Probe geometry: on the read rows (x 40) or in a second pane no read line touches (x 800).
        let probes: [[CGRect]?] = [nil] + [CGFloat(40), 800].flatMap { x in (0...60).map { p in (0..<p).map { row($0, x: x) } } }
        for first in reads {
            for probe in probes {
                for elapsed in [0.4, 2.99, 3, 41] {
                    for screenshotLike in [false, true] {
                        cases += 1
                        let main = try ShouldRetryMain5B1767C.shouldRetry(firstCount: first.count, elapsed: elapsed,
                                                                         screenshotLike: screenshotLike, probe: { probe?.count })
                        let branch = try OCR.needsRetry(first: first, elapsed: elapsed, screenshotLike: screenshotLike, probe: probe)
                        if main { mainRetries += 1 }
                        if branch { branchRetries += 1 }
                        if branch && !main { added += 1 }
                        if main && !branch {
                            return XCTFail("main retries and the branch does not: first \(first.count), probe \(probe?.count ?? -1), "
                                           + "elapsed \(elapsed), screenshotLike \(screenshotLike)")
                        }
                    }
                }
            }
        }
        print("thin retry differential: \(cases) cases, main retries \(mainRetries), branch \(branchRetries), added \(added)")
        XCTAssertEqual(cases, 61 * 123 * 4 * 2)
        XCTAssertGreaterThan(added, 0, "the thin trigger must add retries main never made, or it is not wired")
    }

    /// R2-2: on a banded read, main's read is the whole-image request, kept as it was. Wherever
    /// main's `shouldRetry` retries on that request's count and seconds, `OCR.needsRetry` retries
    /// the banded read too, whatever the bands added: more lines (the banded pass holds every
    /// whole-pass line, merge rule 1, plus 0, 7 or 40 more) and more seconds (0 or 60 more for the
    /// band requests). Exhaustive over whole count 0...60, whole seconds {0.4, 2.99, 3, 41}, both
    /// classifier values and probe nil or 0...60 boxes in steps of 3, on or off the read rows.
    func testMainRetryingOnTheWholeRequestImpliesTheBandedReadRetries() throws {
        var mainRetries = 0, cases = 0
        let probes: [[CGRect]?] = [nil] + [CGFloat(40), 800].flatMap { x in
            Swift.stride(from: 0, through: 60, by: 3).map { p in (0..<p).map { row($0, x: x) } }
        }
        for wholeCount in 0...60 {
            for added in [0, 7, 40] {
                let first = (0..<(wholeCount + added)).map {
                    RenderedLine(n: $0 + 1, text: "l\($0)", bbox: row($0, x: 40), confidence: 1, fenced: false)
                }
                for wholeSeconds in [0.4, 2.99, 3, 41] {
                    for bandSeconds in [0.0, 60] {
                        for screenshotLike in [false, true] {
                            for probe in probes {
                                cases += 1
                                let main = try ShouldRetryMain5B1767C.shouldRetry(firstCount: wholeCount, elapsed: wholeSeconds,
                                                                                 screenshotLike: screenshotLike, probe: { probe?.count })
                                guard main else { continue }
                                mainRetries += 1
                                let branch = try OCR.needsRetry(first: first, elapsed: wholeSeconds + bandSeconds,
                                                                whole: OCR.WholeRead(count: wholeCount, elapsed: wholeSeconds),
                                                                screenshotLike: screenshotLike, probe: probe)
                                if !branch {
                                    return XCTFail("main retries on the whole request and the banded read does not: whole \(wholeCount) "
                                                   + "in \(wholeSeconds) s, \(added) band lines, +\(bandSeconds) s, probe \(probe?.count ?? -1), "
                                                   + "screenshotLike \(screenshotLike)")
                                }
                            }
                        }
                    }
                }
            }
        }
        print("banded retry differential: \(cases) cases, main retries \(mainRetries), all retried by the branch")
        XCTAssertEqual(cases, 61 * 3 * 4 * 2 * 2 * 43)
        XCTAssertGreaterThan(mainRetries, 0)
    }

    /// The oracle is main's: pin a few of its answers so an accidental edit to the frozen copy shows.
    func testTheFrozenShouldRetryIsMains() throws {
        func m(_ n: Int, _ e: Double, _ s: Bool, _ p: Int?) throws -> Bool {
            try ShouldRetryMain5B1767C.shouldRetry(firstCount: n, elapsed: e, screenshotLike: s, probe: { p })
        }
        XCTAssertTrue(try m(0, 0.4, true, nil))
        XCTAssertFalse(try m(0, 0.4, false, 40), "main never retries a warm empty photo")
        XCTAssertTrue(try m(0, 41, false, 40), "CHE-34: main retries a cold empty photo")
        XCTAssertFalse(try m(10, 0.4, true, 40), "main never probes a warm pass with text")
        XCTAssertTrue(try m(32, 41, true, 40))
        XCTAssertFalse(try m(34, 41, true, 40), "34 / 40 = 0.85 is not short")
        XCTAssertFalse(try m(1, 41, true, 4), "under 5 probe lines")
        XCTAssertFalse(try m(1, 41, false, 40), "main never probes a photo with text")
    }
}
