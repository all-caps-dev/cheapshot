import XCTest
@testable import CheapshotCLI

/// Pins `Options.chapterMidpoints(metaPath:)` as it behaves today (CHE-163): the three usage
/// errors for a bad meta.json, the 60 s fallback end when the duration is missing, unparsable or
/// shorter than the last chapter, a non-numeric `t` being skipped, and the midpoint arithmetic
/// for MM:SS and HH:MM:SS durations. Tests only: nothing under Sources changes.
final class ChapterMidpointsTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-chapters-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Writes a fixture meta.json and returns its path.
    func meta(_ body: String, name: String = "meta.json") throws -> String {
        let url = tmp.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func assertUsageError(_ expected: String, _ body: @autoclosure () throws -> Any,
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: expected), file: file, line: line)
        }
    }

    // MARK: - usage errors

    func testMissingFileIsCannotRead() throws {
        let path = "/nonexistent/meta.json"
        let expected = "--chapters: cannot read \(path)"
        assertUsageError(expected, try Options.chapterMidpoints(metaPath: path))
        // The same message on the flag path, so `--chapters` never fails with something else.
        assertUsageError(expected, try Options.parse(["--chapters", path]))
    }

    func testNotJSONIsRefused() throws {
        for body in ["not json", "[1,2]"] {
            let path = try meta(body, name: "bad-\(UUID().uuidString).json")
            let expected = "--chapters: not JSON: \(path)"
            assertUsageError(expected, try Options.chapterMidpoints(metaPath: path))
            assertUsageError(expected, try Options.parse(["--chapters", path]))
        }
    }

    func testNoChaptersIsRefused() throws {
        // An empty list, and a list whose only entry has no numeric `t`: both leave no starts.
        for body in ["{\"chapters\": []}", "{\"chapters\": [{\"title\": \"intro\"}]}"] {
            let path = try meta(body, name: "empty-\(UUID().uuidString).json")
            let expected = "--chapters: no chapters in \(path)"
            assertUsageError(expected, try Options.chapterMidpoints(metaPath: path))
            assertUsageError(expected, try Options.parse(["--chapters", path]))
        }
    }

    // MARK: - midpoints

    func testMidpointsFallBackToSixtySecondsPastTheLastStart() throws {
        let body = "{\"chapters\": [{\"t\": 0}, {\"t\": 30}]}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [15, 60])
        // --chapters needs --video, so the flag path is only reachable with a video argument.
        XCTAssertEqual(try Options.parse(["--video", "v.mp4", "--chapters", path]).frameTimes, [15, 60])
    }

    func testDurationShorterThanLastChapterIsIgnored() throws {
        // "0:20" is before the last start at 30, so the 60 s fallback stands.
        let body = "{\"chapters\": [{\"t\": 0}, {\"t\": 30}], \"duration_string\": \"0:20\"}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [15, 60])
    }

    /// The duration replaces the fallback only when it is strictly after the last start: a
    /// duration equal to it keeps the 60 s fallback, so `>` turning into `>=` fails here.
    func testDurationEqualToLastStartIsIgnored() throws {
        let body = "{\"chapters\": [{\"t\": 0}, {\"t\": 30}], \"duration_string\": \"0:30\"}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [15, 60])
    }

    func testUnparsableDurationIsIgnored() throws {
        let body = "{\"chapters\": [{\"t\": 0}, {\"t\": 30}], \"duration_string\": \"bogus\"}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [15, 60])
    }

    /// A string start is skipped. Only strings: a JSON boolean bridges to NSNumber, so
    /// `{"t": true}` is read as a start at 1.0 today; that quirk is not pinned here.
    func testStringStartIsSkipped() throws {
        let body = "{\"chapters\": [{\"t\": \"x\"}, {\"t\": 10}]}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [40])
    }

    func testHourLongDurationSetsTheLastMidpoint() throws {
        let body = "{\"chapters\": [{\"t\": 0}, {\"t\": 1800}], \"duration_string\": \"1:00:00\"}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [900, 2700])
    }

    func testFractionalStartAndMinuteDuration() throws {
        let body = "{\"chapters\": [{\"t\": 10.5}], \"duration_string\": \"1:00\"}"
        let path = try meta(body)
        XCTAssertEqual(try Options.chapterMidpoints(metaPath: path), [35.25])
    }
}
