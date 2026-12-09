// Swift. CHE-779: pins the two ImageEncoder refusals the image-io gap audit left open
// (docs/analysis/test-gaps-image-io.md, items E10, E12 and E15).
//
// `bmpViolations` is a pure byte check, so its arms are driven with hand-built bytes plus one real
// encoded file. `sealLossless` is called directly: that is the only way to reach its own guards,
// because through `encode` the `scrubAndCheck` allowlist refuses a wrong size first (E12's note).
// Every refusal is asserted by value, since ImageEncoder.Failure is Equatable.
//
// Fixtures are synthetic canvases made in test code. No Vision here, so these run outside the
// Vision lock, like the rest of the ImageEncoder suite.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class ImageEncoderSealRefusalTests: XCTestCase {

    // MARK: - bmpViolations (E15)

    /// The short-file half of the guard at ImageEncoder.swift:227: fewer than 6 bytes, so neither
    /// the magic nor the declared size can be read. Never passed before this test.
    func testBMPShorterThanAHeaderIsRefused() {
        // 5 bytes, one short of the guard's edge, starting "BM" with a size field that would
        // read as 5 if the guard let the sixth byte be read.
        XCTAssertEqual(ImageEncoder.bmpViolations(Data([0x42, 0x4D, 0x05, 0x00, 0x00])), ["bmp:filesize"])
        XCTAssertEqual(ImageEncoder.bmpViolations(Data([0x42, 0x4D])), ["bmp:filesize"])     // "BM" alone
        XCTAssertEqual(ImageEncoder.bmpViolations(Data([0x42])), ["bmp:filesize"])            // one byte
        XCTAssertEqual(ImageEncoder.bmpViolations(Data()), ["bmp:filesize"])                  // no bytes at all
    }

    /// The other half of the same guard: at least 6 bytes that do not start "BM". The size field is
    /// set to the real length, so only the magic can be what is wrong.
    func testBMPWithoutTheBMMagicIsRefused() {
        XCTAssertEqual(ImageEncoder.bmpViolations(Data([0x50, 0x4D, 0x06, 0x00, 0x00, 0x00])), ["bmp:filesize"])
        // "BN": the first byte is right, the second is not, so the b[1] half of the magic check.
        XCTAssertEqual(ImageEncoder.bmpViolations(Data([0x42, 0x4E, 0x06, 0x00, 0x00, 0x00])), ["bmp:filesize"])
    }

    /// A declared size equal to the byte count is the whole check: no violations, and one appended
    /// byte is a violation again.
    func testBMPWithAMatchingDeclaredSizeHasNoViolations() throws {
        XCTAssertEqual(ImageEncoder.bmpViolations(Data([0x42, 0x4D, 0x08, 0x00, 0x00, 0x00, 0xAA, 0xBB])), [])
        // The same on bytes a real encoder wrote, with the length field intact.
        let canvas = try ImageEncoderTests.canvas(width: 24, height: 18)
        let real = try ImageEncoder.encode(canvas, as: .bmp)
        XCTAssertEqual(ImageEncoder.bmpViolations(real), [])
        XCTAssertEqual(ImageEncoder.bmpViolations(real + Data([0x00])), ["bmp:filesize"])   // appended bytes
    }

    // MARK: - sealLossless (E10, E12)

    /// E10: junk bytes as the checked file. The refusal is "png:pixels" either way (no source, no
    /// frame, or a decode that cannot match the canvas), and the kind list holds that one name.
    func testSealLosslessRefusesJunkCheckedBytes() throws {
        let canvas = try ImageEncoderTests.canvas()
        XCTAssertThrowsError(try ImageEncoder.sealLossless(Data("x".utf8), as: .png, canvas: canvas,
                                                           quality: RedactDefaults.quality)) { error in
            XCTAssertEqual(error as? ImageEncoder.Failure, .metadataCheck(["png:pixels"]))
        }
    }

    /// E12's size arm at ImageEncoder.swift:91: a valid PNG of another size, handed over with a
    /// canvas it cannot fill. Through `encode` the allowlist refuses first, so the arm is only
    /// reachable by a direct call.
    func testSealLosslessRefusesAPNGOfTheWrongSize() throws {
        let canvas = try ImageEncoderTests.canvas(width: 96, height: 64)
        let otherSize = try ImageEncoder.encode(try ImageEncoderTests.canvas(width: 24, height: 18), as: .png)
        XCTAssertThrowsError(try ImageEncoder.sealLossless(otherSize, as: .png, canvas: canvas,
                                                           quality: RedactDefaults.quality)) { error in
            XCTAssertEqual(error as? ImageEncoder.Failure, .metadataCheck(["png:pixels"]))
        }
        // The same bytes pass against the canvas they were made for, so the refusal is the size.
        let small = try ImageEncoderTests.canvas(width: 24, height: 18)
        XCTAssertEqual(try ImageEncoder.sealLossless(otherSize, as: .png, canvas: small,
                                                     quality: RedactDefaults.quality), otherSize)
    }
}
