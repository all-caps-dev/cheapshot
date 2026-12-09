// Swift. The warm-up read behind `cheapshot warm` (#109 follow-up, CHE-201): it reads only the
// built-in image, under its own 60 s budget (`OCR.warmBudget`), and a user read keeps the 25 s one.
// The read itself is a stub here, so no test waits on Vision; WarmTests (CLI) runs the real one.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class WarmUpTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)   // Tests/CheapshotCoreTests/WarmUpTests.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The number on the first line of a plugin hook script that starts with `name=`.
    func scriptNumber(_ script: String, _ name: String) throws -> Double {
        let text = try String(contentsOf: Self.root.appendingPathComponent("plugin/hooks/\(script)"), encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("\(name)=") }, "no \(name)= line in \(script)")
        return try XCTUnwrap(Double(line.dropFirst(name.count + 1)), "\(name)= is not a number: \(line)")
    }

    func testTheWarmBudgetIsItsOwnConstant() {
        XCTAssertEqual(OCR.warmBudget, 60, "a cold start takes 25 to 41 s; 60 s covers it with room")
        XCTAssertGreaterThan(OCR.warmBudget, OCR.readBudget)
        XCTAssertEqual(OCR.readBudget, 25, "a user read keeps its own budget")
    }

    func testTheWarmUpBudgetUsesTheWarmConstantForTheReadAndEachRequest() {
        let b = WarmUp.budget()
        XCTAssertEqual(b.total, OCR.warmBudget)
        // The per-request cap has to grow too: perform cuts every request to the smaller of its
        // deadline and the budget, so a 25 s request deadline would still stop a cold first pass.
        XCTAssertEqual(b.requestDeadline, OCR.warmBudget)
        XCTAssertEqual(b.deadline(for: nil), OCR.warmBudget)
    }

    func testAUserReadKeepsTheShortBudgetAndRequestDeadline() {
        // An empty environment: a developer's CHEAPSHOT_READ_BUDGET cannot change this answer.
        let b = ReadBudget(environment: [:])
        XCTAssertEqual(b.total, OCR.readBudget)
        XCTAssertEqual(b.requestDeadline, OCR.requestDeadline)
        XCTAssertEqual(b.deadline(for: nil), OCR.requestDeadline, "perform's default for a user read is unchanged")
        XCTAssertEqual(b.deadline(for: 3), 3, "an explicit request deadline still wins")
    }

    func testTheWarmUpReadsOnlyTheBuiltInImageUnderTheWarmBudget() throws {
        var seen: (width: Int, height: Int, total: TimeInterval)? = nil
        try WarmUp.run(read: { image, budget in
            seen = (image.width, image.height, budget.total)
            return 1
        })
        let s = try XCTUnwrap(seen, "the read was never called")
        XCTAssertEqual(s.width, 240); XCTAssertEqual(s.height, 40)
        XCTAssertEqual(s.total, OCR.warmBudget)
    }

    func testTheBuiltInImageIsTheBundledWarmUpPNG() throws {
        // Same bytes as plugin/hooks/warm-up.png (scripts/make-warm-up-png.swift), so an older
        // binary's fallback read and `cheapshot warm` read the same image.
        let plugin = try Data(contentsOf: Self.root.appendingPathComponent("plugin/hooks/warm-up.png"))
        XCTAssertEqual(WarmUp.png, plugin)
    }

    func testAWarmUpThatReadsNoLinesFails() {
        XCTAssertThrowsError(try WarmUp.run(read: { _, _ in 0 })) { error in
            XCTAssertTrue("\(error)".contains("warm-up"), "\(error)")
        }
    }

    func testAFailedReadFails() {
        struct Boom: Error {}
        XCTAssertThrowsError(try WarmUp.run(read: { _, _ in throw Boom() }))
    }

    func testTheWarmUpEndsBeforeItsPidFileCountsAsStale() throws {
        // The Read hook trusts warm.pid for `warm_stale` seconds and the warm-up hook throttles to
        // one run per `every` seconds. A warm-up (its budget plus one cancel grace) has to end
        // inside that, or a Read could stop waiting on a run that is still loading Vision.
        let stale = try scriptNumber("cheapshot-read.sh", "warm_stale")
        let every = try scriptNumber("cheapshot-warm.sh", "every")
        XCTAssertEqual(stale, every, "the pid file's age limit is the throttle interval")
        XCTAssertLessThan(OCR.warmBudget + VisionGate.cancelGrace, stale)
    }

    func testTheWarmUpRetryEndsBeforeItsPidFileCountsAsStale() throws {
        // CHE-364: after a fast exit 3 the warm-up hook pauses and tries once more, so a run can be
        // a first try just under `retry_under` (whole seconds from `date +%s`, so up to one more),
        // the pause, and a second try of a full budget plus cancel grace. That sum has to end
        // inside `warm_stale` too, or a Read could stop waiting on a retry still loading Vision.
        let stale = try scriptNumber("cheapshot-read.sh", "warm_stale")
        let under = try scriptNumber("cheapshot-warm.sh", "retry_under")
        let pause = try scriptNumber("cheapshot-warm.sh", "retry_pause")
        XCTAssertLessThan(under + 1 + pause + OCR.warmBudget + VisionGate.cancelGrace, stale)
    }
}
