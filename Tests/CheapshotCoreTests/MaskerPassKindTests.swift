// Swift. `Masker.passes(_:ocr:kind:)` and its `PassKind` switch (CHE-778, the Masker test-map
// follow-up 5). One scripted `Masker.OCRSource` records every closure call, so the pins name
// which passes each kind reads and no Vision call runs. `passes` reads main's unbanded set for
// `.main` and `.all`, and the banded set too only when `Bands.plan(height:)` is not empty;
// `.banded` reads the banded set alone, and on an image with no bands it reads nothing at all.
// `checked`, `floor` and `mainFloor` are recorded to show `passes` never touches them.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class MaskerPassKindTests: XCTestCase {
    /// Call counts for the seven closures, plus the `languageCorrection` flags each plain pass
    /// saw, in call order. A class, so every closure writes through one reference (the
    /// `MaskDifferentialTests.Script.Counter` pattern).
    final class Calls {
        var checked = 0, layout = 0, plain = 0, bandedLayout = 0, bandedPlain = 0, floor = 0, mainFloor = 0
        var plainFlags: [Bool] = []
        var bandedPlainFlags: [Bool] = []
    }

    /// A blank canvas made in code: the `BandsTextPathTests.blank` pattern.
    func blank(width: Int, height: Int) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// The short page: exactly one band tall, so `Bands.plan(height:)` is empty.
    func shortPage() throws -> CGImage { try blank(width: 400, height: Bands.height) }

    /// The tall page: three bands' worth, so the plan is not empty.
    func tallPage() throws -> CGImage { try blank(width: 400, height: 3 * Bands.height) }

    /// The scripted source (the `MaskGateTests.source` and `MaskDifferentialTests.Script.scripted`
    /// pattern, copied, all seven closures stated): each records its call and answers with one
    /// synthetic line. `alternates` is how many readings `bandedPlain` sets aside, for the
    /// alternate pin below. The line texts are assembled from parts.
    func source(_ calls: Calls, alternates: Int = 0) -> Masker.OCRSource {
        let line = OCRLine(text: "L" + "1", bbox: CGRect(x: 0, y: 0, width: 20, height: 10), confidence: 1)
        let extra = (0..<alternates).map {
            OCRLine(text: "A" + "\($0)", bbox: CGRect(x: 0, y: 12, width: 20, height: 10), confidence: 0.5)
        }
        let page = Layout.render([line])
        return Masker.OCRSource(
            checked: { _, _ in
                calls.checked += 1
                return OCR.CheckedLayout(lines: page, retried: false, screenshotLike: true, thin: false)
            },
            layout: { _ in calls.layout += 1; return page },
            plain: { _, flag in calls.plain += 1; calls.plainFlags.append(flag); return [line] },
            bandedLayout: { _ in calls.bandedLayout += 1; return page },
            bandedPlain: { img, flag in
                calls.bandedPlain += 1
                calls.bandedPlainFlags.append(flag)
                return OCRResult(lines: [line], width: img.width, height: img.height, alternates: extra)
            },
            floor: { _, _ in calls.floor += 1; return [] },
            mainFloor: { _, _ in calls.mainFloor += 1; return page })
    }

    /// `.banded` on a short image whose plan is empty: no pass set, and not one closure ran.
    func testBandedOnAShortImageReadsNothing() throws {
        let image = try shortPage()
        XCTAssertEqual(Bands.plan(height: image.height), [], "the fixture is a one-band image")
        let calls = Calls()
        let sets = try Masker.passes(image, ocr: source(calls), kind: .banded)
        XCTAssertEqual(sets.count, 0)
        XCTAssertEqual([calls.checked, calls.layout, calls.plain, calls.bandedLayout, calls.bandedPlain,
                        calls.floor, calls.mainFloor], [0, 0, 0, 0, 0, 0, 0],
                       "an empty plan calls nothing, the banded closures included")
    }

    /// `.main` on a tall image: main's one set, and neither banded closure touched, even though
    /// the plan is not empty.
    func testMainOnATallImageSkipsTheBandedClosures() throws {
        let image = try tallPage()
        XCTAssertFalse(Bands.plan(height: image.height).isEmpty, "the fixture is a banded image")
        let calls = Calls()
        let sets = try Masker.passes(image, ocr: source(calls), kind: .main)
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual([calls.layout, calls.plain, calls.bandedLayout, calls.bandedPlain], [1, 2, 0, 0])
        XCTAssertEqual(calls.plainFlags, [true, false], "main's plain pass is read with, then without, correction")
    }

    /// `.all` on a tall image: one pass set more than `.main` on the same image, and the banded
    /// closures read too. `passes` itself still never calls `checked`, `floor` or `mainFloor`.
    func testAllOnATallImageAddsOneSetAndCallsTheBandedClosures() throws {
        let image = try tallPage()
        let mainCalls = Calls()
        let mainSets = try Masker.passes(image, ocr: source(mainCalls), kind: .main)
        let allCalls = Calls()
        let allSets = try Masker.passes(image, ocr: source(allCalls), kind: .all)
        XCTAssertEqual(mainSets.count, 1, "the .main baseline")
        XCTAssertEqual(allSets.count, mainSets.count + 1, ".all adds exactly the banded set")
        XCTAssertEqual([allCalls.layout, allCalls.plain, allCalls.bandedLayout, allCalls.bandedPlain], [1, 2, 1, 2])
        XCTAssertEqual(allCalls.bandedPlainFlags, [true, false], "the banded plain pass is read with, then without, correction")
        XCTAssertEqual([allCalls.checked, allCalls.floor, allCalls.mainFloor], [0, 0, 0],
                       "passes reads only the four pass closures; the page reads are the mask loop's")
    }

    /// `.banded` on a tall image: the banded set alone, so main's closures stay at zero.
    func testBandedOnATallImageSkipsTheMainClosures() throws {
        let image = try tallPage()
        let calls = Calls()
        let sets = try Masker.passes(image, ocr: source(calls), kind: .banded)
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual([calls.layout, calls.plain, calls.bandedLayout, calls.bandedPlain], [0, 0, 1, 2])
    }

    /// In the banded set each alternate reading is its own one-line plain page: two readings with
    /// two alternates each give six pages in the second set, in reading order (the reading's
    /// lines, then each alternate alone), and main's set keeps its two.
    func testTheBandedSetHoldsEachAlternateAsItsOwnPlainPage() throws {
        let image = try tallPage()
        let calls = Calls()
        let sets = try Masker.passes(image, ocr: source(calls, alternates: 2), kind: .all)
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets[0].plain.map { $0.map(\.text) }, [["L1"], ["L1"]],
                       "main's set is the two plain pages, no alternates")
        XCTAssertEqual(sets[1].plain.map { $0.map(\.text) },
                       [["L1"], ["A0"], ["A1"], ["L1"], ["A0"], ["A1"]],
                       "the banded set: a page per reading, then one page per alternate")
    }

    /// CHE-817: an alternate that sits on a reading line's row is read with that line beside it
    /// (`RowRedaction.rowPage`, left to right), so a key and value split between the
    /// alternate and the page box beside it are read as one row.
    func testAnAlternateOnAReadingLinesRowIsReadWithThatLine() throws {
        let image = try tallPage()
        let line = OCRLine(text: "pass" + "word:", bbox: CGRect(x: 0, y: 0, width: 60, height: 10), confidence: 1)
        let alternate = OCRLine(text: "V" + "1", bbox: CGRect(x: 70, y: 0, width: 20, height: 10), confidence: 0.5)
        let page = Layout.render([line])
        let ocr = Masker.OCRSource(
            checked: { _, _ in OCR.CheckedLayout(lines: page, retried: false, screenshotLike: true, thin: false) },
            layout: { _ in page }, plain: { _, _ in [line] }, bandedLayout: { _ in page },
            bandedPlain: { img, _ in OCRResult(lines: [line], width: img.width, height: img.height, alternates: [alternate]) },
            floor: { _, _ in [] }, mainFloor: { _, _ in page })
        let sets = try Masker.passes(image, ocr: ocr, kind: .banded)
        XCTAssertEqual(sets[0].plain.map { $0.map(\.text) },
                       [["password:"], ["password:", "V1"], ["password:"], ["password:", "V1"]])
    }

    /// `.all` on a short image whose plan is empty: main's set only, and no banded closure runs,
    /// so the empty-plan guard holds for `.all` as well as `.banded`.
    func testAllOnAShortImageSkipsTheBandedClosures() throws {
        let image = try shortPage()
        XCTAssertEqual(Bands.plan(height: image.height), [], "the fixture is a one-band image")
        let calls = Calls()
        let sets = try Masker.passes(image, ocr: source(calls), kind: .all)
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual([calls.layout, calls.plain, calls.bandedLayout, calls.bandedPlain], [1, 2, 0, 0])
    }
}
