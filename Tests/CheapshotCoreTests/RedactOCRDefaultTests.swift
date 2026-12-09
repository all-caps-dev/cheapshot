// Swift. CHE-781 (core-test-map follow-up 1): the `fast` closure's default in `RedactOCR`
// (Sources/CheapshotCore/Redact/RedactOCR.swift:15) is `{ _, _ in nil }`, and no test ran it.
// These pin that a `RedactOCR` built with `fast` left out answers nil, without throwing, and that
// it is the default that answered (the other two closures are stubs that fail if called). No
// Vision call: every read here goes through the stored closures. Fixtures are synthetic.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class RedactOCRDefaultTests: XCTestCase {

    /// A 1x1 opaque white pixel, built from raw bytes so no decoder or Vision is involved.
    private static func oneByOne() throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data([255, 255, 255, 255]) as CFData))
        return try XCTUnwrap(CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: 4, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false,
                                     intent: .defaultIntent))
    }

    /// `checked` and `scan` as stubs that fail the test if the default path ever reaches them, so
    /// a green run shows only the omitted `fast` argument's default answered.
    private static func stubbed() -> RedactOCR {
        RedactOCR(
            checked: { _, _ in
                XCTFail("the checked read must not run when only the fast default is under test")
                return OCR.CheckedLayout(lines: [], retried: false, screenshotLike: false, thin: false)
            },
            scan: { _, _, _ in
                XCTFail("the scan read must not run when only the fast default is under test")
                return Masker.Scan(boxes: [], lineCount: 0)
            })
    }

    /// The default answers nil on a 1x1 image, at the engine's usual floor, and throws nothing.
    func testDefaultFastClosureAnswersNil() throws {
        let image = try Self.oneByOne()
        let lines = try Self.stubbed().fast(image, 0.5)
        XCTAssertNil(lines, "the default fast closure must answer nil")
    }

    /// The default ignores its floor argument: nil at 0 and at 1 as well.
    func testDefaultFastClosureAnswersNilAtEveryFloor() throws {
        let image = try Self.oneByOne()
        let ocr = Self.stubbed()
        XCTAssertNil(try ocr.fast(image, 0))
        XCTAssertNil(try ocr.fast(image, 1))
    }

    /// A stated `fast` still wins over the default, so the nil above is the default's own answer
    /// and not a shared constant.
    func testStatedFastClosureOverridesTheDefault() throws {
        let image = try Self.oneByOne()
        let ocr = RedactOCR(
            checked: { _, _ in
                XCTFail("the checked read must not run when only the fast closure is under test")
                return OCR.CheckedLayout(lines: [], retried: false, screenshotLike: false, thin: false)
            },
            scan: { _, _, _ in
                XCTFail("the scan read must not run when only the fast closure is under test")
                return Masker.Scan(boxes: [], lineCount: 0)
            },
            fast: { _, _ in [OCRLine(text: "one", bbox: CGRect(x: 0, y: 0, width: 1, height: 1),
                                     confidence: 1)] })
        XCTAssertEqual(try ocr.fast(image, 0.5)?.count, 1, "a stated fast closure is used as given")
    }
}
