import XCTest
import Foundation
@testable import CheapshotCore

/// Pins the `ClipboardSource` protocol extension defaults (CHE-170). A conformer that supplies only
/// the required members inherits `fileItemCount`, `holdsFileItems` and `readFileURL()`; these tests
/// prove those defaults derive from `readFileURLs()` and are never shadowed by an override here.
final class ClipboardDefaultsTests: XCTestCase {
    /// A minimal conformer: it declares only the protocol requirements and overrides none of the
    /// extension defaults. `readFileURLs()` is the one input the defaults are allowed to derive from.
    private final class MinimalClipboard: ClipboardSource {
        var urls: [URL] = []
        var changeCount = 0
        func readImage() -> Data? { nil }
        func readFileURLs() -> [URL] { urls }
        @discardableResult func replace(with payload: ClipboardPayload) -> Bool { true }
    }

    /// An empty clipboard: no files, no count, no single URL.
    func testNoURLsGivesEmptyDefaults() {
        let source = MinimalClipboard()
        XCTAssertEqual(source.fileItemCount, 0)
        XCTAssertFalse(source.holdsFileItems)
        XCTAssertNil(source.readFileURL())
    }

    /// One copied file: the defaults report one item and hand back that URL.
    func testOneURLGivesCountOneAndTheURL() {
        let url = URL(fileURLWithPath: "/a.png")
        let source = MinimalClipboard()
        source.urls = [url]
        XCTAssertEqual(source.fileItemCount, 1)
        XCTAssertTrue(source.holdsFileItems)
        XCTAssertEqual(source.readFileURL(), url)
    }

    /// Two copied files: the defaults count both and refuse to pick one, so the URL is nil. This is
    /// also what proves `readFileURL()` is the default and not an override returning the first URL.
    func testTwoURLsGiveCountTwoAndNoSingleURL() {
        let source = MinimalClipboard()
        source.urls = [URL(fileURLWithPath: "/a.png"), URL(fileURLWithPath: "/b.png")]
        XCTAssertEqual(source.fileItemCount, 2)
        XCTAssertTrue(source.holdsFileItems)
        XCTAssertNil(source.readFileURL())
    }
}
