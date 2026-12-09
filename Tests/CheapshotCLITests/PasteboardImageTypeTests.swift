import XCTest
import AppKit
@testable import CheapshotCLI
import CheapshotCore

/// Pins `PasteboardClipboard`'s image-type fallbacks and its file-URL drop path on a private
/// pasteboard (CHE-696, gaps G1 to G3 in docs/analysis/test-gaps-clipboard-pipeline.md). Tests
/// only: no source file changes and no new seam. Each case runs on the real pasteboard server,
/// so a machine without one skips with a printed reason instead of failing.
final class PasteboardImageTypeTests: XCTestCase {
    // MARK: - a private pasteboard

    /// A pasteboard no other process uses, released after each test. Skips with a printed reason
    /// when the machine has no pasteboard server (a headless runner).
    func privatePasteboard() throws -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("cheapshot-image-type-test-\(UUID().uuidString)"))
        pb.clearContents()
        let probe = "cheapshot-probe"
        guard pb.setString(probe, forType: NSPasteboard.PasteboardType("org.cheapshot.probe")),
              pb.string(forType: NSPasteboard.PasteboardType("org.cheapshot.probe")) == probe else {
            pb.releaseGlobally()
            throw XCTSkip("no pasteboard server on this machine; the NSPasteboard integration tests need one")
        }
        pb.clearContents()
        addTeardownBlock { pb.releaseGlobally() }
        return pb
    }

    // MARK: - G1: TIFF alone is read

    func testReadsTIFFWhenItIsTheOnlyImage() throws {
        let pb = try privatePasteboard()
        let tiff = Data([0x4D, 0x4D, 0x00, 0x2A])
        XCTAssertTrue(pb.setData(tiff, forType: .tiff))
        XCTAssertEqual(PasteboardClipboard(pb).readImage(), tiff)
    }

    // MARK: - G2: an empty image payload is skipped

    func testEmptyPNGDataFallsThroughToTIFF() throws {
        let pb = try privatePasteboard()
        let tiff = Data([0x4D, 0x4D, 0x00, 0x2A])
        pb.declareTypes([.png, .tiff], owner: nil)
        XCTAssertTrue(pb.setData(Data(), forType: .png))
        XCTAssertTrue(pb.setData(tiff, forType: .tiff))
        // The pasteboard server must keep the zero-length PNG, or the fall-through proves nothing.
        guard let png = pb.data(forType: .png) else {
            throw XCTSkip("this pasteboard server drops zero-length data; the empty-payload branch cannot be pinned here")
        }
        XCTAssertTrue(png.isEmpty)
        XCTAssertEqual(PasteboardClipboard(pb).readImage(), tiff, "an empty PNG must not win over a TIFF")
    }

    // MARK: - G3: a deleted file reference URL is dropped

    func testDeletedFileReferenceURLIsDropped() throws {
        let pb = try privatePasteboard()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-image-type-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("shot.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
        // Swift's NSURL-to-URL bridging turns a reference URL back into a path URL, so the
        // reference is fetched and kept as an NSURL and its string written as the item's bytes.
        guard let ref = (file as NSURL).perform(#selector(NSURL.fileReferenceURL))?.takeUnretainedValue() as? NSURL,
              let refString = ref.absoluteString, refString.contains("/.file/id=") else {
            throw XCTSkip("this volume does not hand out file reference URLs")
        }
        let item = NSPasteboardItem()
        item.setData(Data(refString.utf8), forType: .fileURL)
        XCTAssertTrue(pb.writeObjects([item]))
        let clip = PasteboardClipboard(pb)
        // Control: while the file exists the same item resolves, so the empty read below comes
        // from the deletion, not from a reference that never decoded.
        XCTAssertEqual(clip.readFileURLs().count, 1, "a live reference must resolve")
        // The file is gone: its reference no longer resolves to a path.
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(clip.readFileURLs(), [], "a reference whose file was deleted must yield no URL")
        XCTAssertNil(clip.readFileURL())
        XCTAssertEqual(clip.fileItemCount, 1, "the item still carries a file URL, resolvable or not")
    }
}
