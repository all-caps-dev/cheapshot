import XCTest
import Foundation
@testable import CheapshotCore

/// Pins the `ClipboardSource` protocol extension defaults (CHE-170). A conformer that supplies only
/// the required members inherits `fileItemCount`, `holdsFileItems` and `readFileURL()`; these tests
/// prove those defaults derive from `readFileURLs()`. `MinimalClipboard` overrides none of them;
/// `GoneFileClipboard` overrides only `fileItemCount`, to pin the guard in `readFileURL()`.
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

    /// Two copied files: the defaults count both and refuse to pick one, so the URL is nil.
    func testTwoURLsGiveCountTwoAndNoSingleURL() {
        let source = MinimalClipboard()
        source.urls = [URL(fileURLWithPath: "/a.png"), URL(fileURLWithPath: "/b.png")]
        XCTAssertEqual(source.fileItemCount, 2)
        XCTAssertTrue(source.holdsFileItems)
        XCTAssertNil(source.readFileURL())
    }

    /// A conformer whose pasteboard holds more file items than resolve to URLs (one copied file
    /// is gone). It overrides only `fileItemCount`.
    private final class GoneFileClipboard: ClipboardSource {
        var urls: [URL] = []
        var items = 2
        var changeCount = 0
        var fileItemCount: Int { items }
        func readImage() -> Data? { nil }
        func readFileURLs() -> [URL] { urls }
        @discardableResult func replace(with payload: ClipboardPayload) -> Bool { true }
    }

    /// Two file items, one URL: `readFileURL()` must not hand out the survivor. This pins the
    /// `fileItemCount == 1` half of its guard, which the minimal conformer cannot tell apart.
    func testOneURLButTwoFileItemsGivesNoSingleURL() {
        let source = GoneFileClipboard()
        source.urls = [URL(fileURLWithPath: "/a.png")]
        XCTAssertEqual(source.readFileURLs().count, 1)
        XCTAssertTrue(source.holdsFileItems)
        XCTAssertNil(source.readFileURL())
    }
}
