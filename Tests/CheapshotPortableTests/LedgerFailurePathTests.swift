import XCTest
@testable import CheapshotPortable

/// CHE-671: the two read/write failure paths in docs/analysis/test-gaps-ledger.md, items 1 and 2.
/// `entries()` reads strict UTF-8, so a byte sequence that is not valid UTF-8 throws instead of
/// dropping lines; the tolerant read is `entriesSkippingUndecodable()`. `append` opens the ledger
/// with open(2), so a path that is a directory throws a LedgerError that names the path instead
/// of crashing or writing nothing quietly.
final class LedgerFailurePathTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-failure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func validLine(_ ts: String, mode: String = "image", image: Int = 100, text: Int = 50) -> String {
        let e = LedgerEntry(ts: ts, mode: mode, inputs: 1, imageTokens: image, textTokens: text, redactions: 0)
        return String(data: try! Ledger.encoder.encode(e), encoding: .utf8)!
    }

    /// A fragment cut inside a multibyte character is the realistic way a ledger stops being valid
    /// UTF-8. The strict read must throw; a regression that swapped it to the tolerant read would
    /// silently change every total instead.
    func testEntriesThrowsOnNonUTF8Bytes() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        var body = Data((validLine("2026-09-08T01:05:35Z") + "\n").utf8)
        body.append(Data("{\"inputs\":1,\"session\":\"caf".utf8))
        body.append(Data([0xC3]))
        try body.write(to: ledger.url)

        XCTAssertThrowsError(try ledger.entries(), "strict UTF-8 must fail, not drop the fragment")
        // The tolerant half of the split stays pinned beside it.
        XCTAssertEqual(try ledger.entriesSkippingUndecodable().count, 1)
    }

    /// The common wrong-typed path: the ledger location is an existing directory. open(2) fails
    /// with EISDIR, so append must throw a LedgerError whose message names the path.
    func testAppendThrowsWhenTheLedgerPathIsADirectory() throws {
        let dir = tmp.appendingPathComponent("ledger.jsonl")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ledger = Ledger(at: dir)

        XCTAssertThrowsError(try ledger.append(LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image",
                                                           inputs: 1, imageTokens: 100, textTokens: 50, redactions: 0))) { error in
            guard let e = error as? LedgerError else {
                return XCTFail("expected a LedgerError, got \(type(of: error)): \(error)")
            }
            XCTAssertTrue(e.message.contains(dir.path), "the error must name the path, got: \(e.message)")
            // The open(2) branch, not the short-write one: "cannot open <path>: <reason>".
            XCTAssertTrue(e.message.hasPrefix("cannot open \(dir.path): "), "expected the open failure, got: \(e.message)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path), "the directory is left in place")
    }
}
