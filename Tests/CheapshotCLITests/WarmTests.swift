// Swift. `cheapshot warm` (#109 follow-up): takes no arguments, so it can never be pointed at a
// user's file; prints nothing on success; exit 0, 2 for any argument, 3 when the warm-up fails;
// writes no ledger line.
import XCTest
@testable import CheapshotCLI
@testable import CheapshotCore

final class WarmTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-warm-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    final class Box { var out = "", err = "", warmed = 0 }

    func io(_ box: Box) -> CLIIO {
        CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
              environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
    }

    func testAnyArgumentIsAUsageErrorAndNothingIsRead() throws {
        let shot = tmp.appendingPathComponent("shot.png")
        try Data("not really a png".utf8).write(to: shot)
        for args in [[shot.path], ["--json"], ["--", shot.path], [""]] {
            let box = Box()
            let code = Warm.run(arguments: args, io: io(box), warm: { box.warmed += 1 })
            XCTAssertEqual(code, 2, "\(args)")
            XCTAssertEqual(box.warmed, 0, "\(args): the warm-up must not run")
            XCTAssertEqual(box.out, "")
            XCTAssertTrue(box.err.contains("takes no arguments"), box.err)
        }
    }

    func testTheCLIRoutesWarmWithAPathToTheRefusalNotARead() async throws {
        // Through the real entry point: `cheapshot warm <file>` must not OCR the file, and must
        // leave no ledger line.
        let shot = tmp.appendingPathComponent("shot.png")
        try Data("not really a png".utf8).write(to: shot)
        let box = Box()
        let code = await CLI.run(arguments: ["warm", shot.path], io: io(box))
        XCTAssertEqual(code, 2)
        XCTAssertEqual(box.out, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path))
    }

    func testSuccessPrintsNothingAndExitsZero() {
        let box = Box()
        XCTAssertEqual(Warm.run(arguments: [], io: io(box), warm: { box.warmed += 1 }), 0)
        XCTAssertEqual(box.warmed, 1)
        XCTAssertEqual(box.out, ""); XCTAssertEqual(box.err, "")
    }

    func testAFailedWarmUpExitsThree() {
        // 3, not 1 or 2: the warm-up hook reads 1 and 2 as an older binary that does not know
        // `warm` and falls back to reading the PNG, which a real failure must not trigger.
        struct Boom: Error, CustomStringConvertible { var description: String { "boom" } }
        let box = Box()
        XCTAssertEqual(Warm.run(arguments: [], io: io(box), warm: { throw Boom() }), 3)
        XCTAssertEqual(box.out, "")
        XCTAssertTrue(box.err.contains("boom"), box.err)
    }

    func testTheRealWarmUpReadsTheBuiltInImageWithNoOutputAndNoLedger() async throws {
        // Real Vision, the built-in image only. Up to the 60 s warm budget on a cold machine.
        let box = Box()
        let code = await CLI.run(arguments: ["warm"], io: io(box))
        XCTAssertEqual(code, 0, box.err)
        XCTAssertEqual(box.out, ""); XCTAssertEqual(box.err, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path))
    }
}
