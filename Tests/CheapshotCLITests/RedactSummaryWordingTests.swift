// Swift. Pins the wording of `Output.redactSummary` (CHE-695): the dry-run head, the skipped
// clause and the dry-run metadata phrase. The dry-run and clash tests already exercise the
// branch end to end; this file asserts the exact strings a caller reads on stderr. Pure string
// checks, no engine call, so it needs no Vision lock and no fixtures.
import XCTest
@testable import CheapshotCLI

final class RedactSummaryWordingTests: XCTestCase {
    /// The dry-run head: nothing was written and the count is what would have been written.
    func testDryRunHeadWording() {
        let line = Output.redactSummary(dryRun: true, written: 3, skipped: 0, refused: 1, failed: 0,
                                        boxes: 5, redactions: 3, metadataFrom: 4)
        XCTAssertEqual(line, "cheapshot: dry run, nothing written: 3 would be written, 1 refused, 0 failed (5 boxes, 3 redactions, metadata to remove from 4)\n")
    }

    /// The skipped clause is named, with the count, only when there were skips.
    func testSkippedClauseWording() {
        let line = Output.redactSummary(dryRun: true, written: 3, skipped: 2, refused: 1, failed: 0,
                                        boxes: 5, redactions: 3, metadataFrom: 4)
        XCTAssertEqual(line, "cheapshot: dry run, nothing written: 3 would be written, 2 skipped, 1 refused, 0 failed (5 boxes, 3 redactions, metadata to remove from 4)\n")
        XCTAssertTrue(line.contains(", 2 skipped"), line)
    }

    /// With no skips the clause is absent, not printed as `0 skipped`.
    func testSkippedClauseAbsentWhenNoneSkipped() {
        let line = Output.redactSummary(dryRun: true, written: 1, skipped: 0, refused: 0, failed: 0,
                                        boxes: 1, redactions: 0, metadataFrom: 0)
        XCTAssertFalse(line.contains("skipped"), line)
        XCTAssertEqual(line, "cheapshot: dry run, nothing written: 1 would be written, 0 refused, 0 failed (1 boxes, 0 redactions, metadata to remove from 0)\n")
    }

    /// A dry run says the metadata is still to remove, not that it was removed.
    func testDryRunMetadataPhraseWording() {
        let line = Output.redactSummary(dryRun: true, written: 2, skipped: 0, refused: 0, failed: 0,
                                        boxes: 4, redactions: 2, metadataFrom: 6)
        XCTAssertTrue(line.contains("metadata to remove from 6"), line)
        XCTAssertFalse(line.contains("metadata removed from"), line)
        XCTAssertEqual(line, "cheapshot: dry run, nothing written: 2 would be written, 0 refused, 0 failed (4 boxes, 2 redactions, metadata to remove from 6)\n")
    }

    /// The written branch keeps its own metadata wording, so the dry-run phrase is not a rename.
    func testWrittenSummaryWording() {
        let line = Output.redactSummary(dryRun: false, written: 2, skipped: 1, refused: 0, failed: 1,
                                        boxes: 4, redactions: 2, metadataFrom: 6)
        XCTAssertEqual(line, "cheapshot: 2 written, 1 skipped, 0 refused, 1 failed (4 boxes, 2 redactions, metadata removed from 6)\n")
    }
}
