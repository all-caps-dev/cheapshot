// Swift. Branch-gap tests for JPEGExit.sealed (CHE-763): the refusal order, the canvas size
// bound, a decode array on a premultiplied canvas, the skip layouts' fourth byte, a progressive
// candidate, and the refusal's text. The analysis that ranks these gaps is
// docs/analysis/test-gaps-jpeg-exit.md.
//
// macOS only, like JPEGExitTests (ImageIO). The canvases come from JPEGExitTests' static helpers.
import XCTest
import CoreGraphics
import ImageIO
@testable import CheapshotCore

final class JPEGExitGapTests: XCTestCase {

    /// Asserts `sealed` throws a `Refusal` of exactly `kind`.
    private func assertRefused(_ candidate: Data, canvas: CGImage, quality: Double = RedactDefaults.quality, kind: String,
                               _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try JPEGExit.sealed(candidate, canvas: canvas, quality: quality), label, file: file, line: line) {
            XCTAssertEqual(($0 as? JPEGExit.Refusal)?.kind, kind, label, file: file, line: line)
        }
    }

    /// An 8-bit, 32-bpp sRGB canvas straight from bytes, every byte `fill`.
    private func rawCanvas(_ w: Int, _ h: Int, info: UInt32, fill: UInt8 = 0xFF, decode: [CGFloat]? = nil) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: fill, count: w * h * 4) as CFData))
        return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                     bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: decode,
                                     shouldInterpolate: false, intent: .defaultIntent))
    }

    // MARK: - The refusal's text

    /// `Refusal.description` names the kind and nothing else; the suite asserts kinds, not the text
    /// a caller prints.
    func testRefusalDescriptionNamesOnlyTheKind() {
        XCTAssertEqual(JPEGExit.Refusal("jpeg:rebuild").description, "the JPEG exit refused the file: jpeg:rebuild")
        XCTAssertEqual("\(JPEGExit.Refusal("jpeg:scan:extraData"))", "the JPEG exit refused the file: jpeg:scan:extraData")
    }

    // MARK: - Order: cheapest refusals first

    /// `sealed` checks the canvas, then the premultiplied pixels, then the quality, then the
    /// candidate. Each pair below fails two checks at once; the earlier check names the refusal.
    /// The suite only ever fails one check at a time.
    func testRefusalsComeInTheDocumentedOrder() throws {
        let gray = try JPEGExitTests.otherCanvas(16, 16, space: CGColorSpace.genericGrayGamma2_2, components: 1, bits: 8,
                                                 info: CGImageAlphaInfo.none.rawValue)
        let bad = try JPEGExitTests.rawPremultipliedCanvas(8, 6, info: CGImageAlphaInfo.premultipliedLast.rawValue, alphaAt: 3,
                                                           odd: [(x: 1, y: 1)], colour: 0x80, alpha: 0)
        let good = try JPEGExitTests.canvas(32, 32, seed: 5)
        let honest = try JPEGExit.encode(good, quality: RedactDefaults.quality)
        let junk = Data("not a jpeg".utf8)
        // The canvas outranks everything after it.
        assertRefused(junk, canvas: gray, quality: .nan, kind: "jpeg:canvas", "gray canvas, NaN quality, junk candidate")
        // The pixel check outranks the quality and the candidate.
        assertRefused(junk, canvas: bad, quality: 2.0, kind: "jpeg:premultiplied", "colour above alpha, quality 2, junk")
        // The quality outranks the candidate.
        assertRefused(junk, canvas: good, quality: 0.1, kind: "jpeg:quality", "quality 0.1, junk candidate")
        // The candidate's parse outranks the comparison: a valid canvas and quality, an honest
        // file cut in half.
        assertRefused(honest.prefix(honest.count / 2), canvas: good, kind: "jpeg:unparsable", "honest file cut in half")
    }

    // MARK: - The canvas

    /// `isApprovedCanvas`: 1 to 65,535 a side, the most a JPEG frame header can hold. The suite's
    /// canvases are all small. 65,535 wide or tall is approved and seals; 65,536 is refused as
    /// `jpeg:canvas` before any encode.
    func testCanvasSideAboveTheJPEGFrameLimitIsRefused() throws {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        for (w, h) in [(65_535, 1), (1, 65_535)] {
            let canvas = try rawCanvas(w, h, info: info)
            XCTAssertTrue(JPEGExit.isApprovedCanvas(canvas), "\(w)x\(h)")
            let q = RedactDefaults.quality
            XCTAssertEqual(try JPEGExit.sealed(try JPEGExit.encode(canvas, quality: q), canvas: canvas, quality: q),
                           try JPEGExitTests.reference(canvas, q), "\(w)x\(h) seals")
        }
        let honest = try JPEGExit.encode(try rawCanvas(8, 8, info: info), quality: RedactDefaults.quality)
        for (w, h) in [(65_536, 1), (1, 65_536)] {
            let canvas = try rawCanvas(w, h, info: info)
            XCTAssertFalse(JPEGExit.isApprovedCanvas(canvas), "\(w)x\(h)")
            assertRefused(honest, canvas: canvas, kind: "jpeg:canvas", "\(w)x\(h)")
        }
    }

    /// `holdsLegalPremultipliedColour`: a premultiplied canvas with a decode array fails closed
    /// (`jpeg:premultiplied`), because the array remaps the stored bytes the pixel check reads.
    /// The canvas here is opaque white, legal byte for byte; only the array is wrong. An identity
    /// array is dropped by CoreGraphics (the image's `decode` reads nil), so it is accepted.
    func testPremultipliedCanvasWithADecodeArrayIsRefused() throws {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let inverted = try rawCanvas(8, 6, info: info, decode: [1, 0, 1, 0, 1, 0, 1, 0])
        XCTAssertNotNil(inverted.decode, "CoreGraphics kept the decode array")
        XCTAssertTrue(JPEGExit.isApprovedCanvas(inverted), "the layout allowlist does not read the decode array")
        XCTAssertFalse(JPEGExit.holdsLegalPremultipliedColour(inverted))
        let honest = try JPEGExit.encode(try rawCanvas(8, 6, info: info), quality: RedactDefaults.quality)
        assertRefused(honest, canvas: inverted, kind: "jpeg:premultiplied", "inverted decode array")

        // The identity half pins CoreGraphics, not the exit: if a macOS release keeps the array,
        // the exit refusing it is still fail-closed, so skip rather than fail.
        let identity = try rawCanvas(8, 6, info: info, decode: [0, 1, 0, 1, 0, 1, 0, 1])
        if identity.decode != nil {
            throw XCTSkip("CoreGraphics kept an identity decode array; the exit now refuses it too (fails closed)")
        }
        XCTAssertTrue(JPEGExit.holdsLegalPremultipliedColour(identity))
    }

    /// `holdsLegalPremultipliedColour` skips the no-alpha layouts. Their fourth byte is padding,
    /// not alpha, so a 0 there under colour 0x80 (which in a premultiplied layout would be colour
    /// above alpha 0) is legal, and the canvas seals. The suite's skip-layout canvases come from
    /// CGContext drawing, which leaves that byte at 255, so the skip itself was never exercised.
    func testSkipLayoutsIgnoreTheirFourthByte() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for (name, info, padAt) in [("RGBX noneSkipLast", CGImageAlphaInfo.noneSkipLast, 3), ("XRGB noneSkipFirst", .noneSkipFirst, 0)] {
            let bytes = (0..<(8 * 6 * 4)).map { $0 % 4 == padAt ? UInt8(0) : UInt8(0x80) }
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            let canvas = try XCTUnwrap(CGImage(width: 8, height: 6, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 32,
                                               space: space, bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: provider,
                                               decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            XCTAssertTrue(JPEGExit.holdsLegalPremultipliedColour(canvas), name)
            let q = RedactDefaults.quality
            XCTAssertEqual(try JPEGExit.sealed(try JPEGExit.encode(canvas, quality: q), canvas: canvas, quality: q),
                           try JPEGExitTests.reference(canvas, q), name)
        }
    }

    // MARK: - The candidate

    /// A progressive encode of the approved canvas, as a raw encoder set to progressive would hand
    /// over: the strip and check pass it, and the scan walk refuses it, so the exit names
    /// `jpeg:scan:progressive`, not `jpeg:rebuild`. The suite's candidates are all baseline.
    func testProgressiveCandidateIsRefusedAtTheScanWalk() throws {
        let canvas = try JPEGExitTests.canvas(37, 23, seed: 145)
        let q = RedactDefaults.quality
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: q, kCGImageDestinationEmbedThumbnail: false,
                                      kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: true]]
        CGImageDestinationAddImage(dest, canvas, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let progressive = data as Data
        let stripped = try MetadataScrubJPEG.strip(progressive)
        XCTAssertEqual(MetadataScrubJPEG.check(stripped), [], "the scrubber passes a progressive encode")
        XCTAssertTrue(JPEGExitTests.segments([UInt8](stripped)).contains { $0.marker == 0xC2 }, "ImageIO wrote no SOF2")
        assertRefused(progressive, canvas: canvas, kind: "jpeg:scan:progressive", "progressive encode of the canvas")
    }
}
