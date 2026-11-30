// Swift. The CHE-34 and CHE-64 differential: the live `OCR.shouldRetry` and `Masker.refusesBlank`
// against main's (`Frozen/OCRRetryMain2B15CBE.swift`), exhaustive over small grids. Both are pure,
// so no Vision call runs.
//
// Rule: nothing gets less strict. Wherever main retried, the branch retries; wherever main's probe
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
}
