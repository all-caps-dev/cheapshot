// Swift. The redact lane's JPEG exit (CHE-145): the file that leaves is always our own fresh encode
// of the approved canvas, and only when the candidate the encoder handed over is byte for byte that
// same encode.
//
// Why: `MetadataScrubJPEG` never decodes the scan, and `JPEGScanVerifier` (#76) proves only that
// every byte sits in a field a baseline decode reads. Coefficient values, DQT values and Huffman
// table contents are still free channels there (a valid encode of the unpainted picture passes
// both). Byte equality with an encode made here, from the approved pixels, closes them: every
// output byte is then a function of the canvas and the quality.
//
// Rules this file keeps (plan section 4, with the Neon review points):
// - The reference encode is made from the approved canvas, never from the candidate's decoded
//   pixels: no second lossy generation, no trust in the untrusted JPEG.
// - No length comparison anywhere; same-length payloads pass a length check. Equality is on bytes.
// - Any refusal throws and returns nothing. A refusal names a kind, never file content.
// - ImageIO must be byte-deterministic within one process (gate G3,
//   `JPEGExitTests.testImageIOEncodeIsDeterministic`). If an OS update breaks that, every JPEG is
//   refused, which fails closed.
//
// Called by `ImageEncoder.encode` for every JPEG, after its scrub-and-check (CS-42, CHE-66); a
// `Refusal` becomes the encoder's metadata check failure with the refusal's kind.
import Foundation
import CoreGraphics
import ImageIO

public enum JPEGExit {
    /// Why the exit refused. `kind` is one of: `jpeg:canvas`, `jpeg:quality`, `jpeg:unparsable`,
    /// `jpeg:premultiplied`, `jpeg:<MetadataScrubJPEG violation>`, `jpeg:scan:<JPEGScanVerifier kind>`,
    /// `jpeg:encode`, `jpeg:rebuild`.
    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let kind: String
        init(_ kind: String) { self.kind = kind }
        public var description: String { "the JPEG exit refused the file: \(kind)" }
    }

    /// The JPEG bytes to write for `canvas`, or a `Refusal`.
    ///
    /// In order, cheapest refusals first:
    /// 1. The canvas must be 8-bit, 4-channel sRGB with premultiplied or no alpha (CHE-187: a gray
    ///    canvas would carry an ICC APP2 that the scan walk refuses, so it is refused here, by
    ///    name; straight alpha would encode the colour under a mask, see `isApprovedCanvas`).
    /// 2. A premultiplied canvas must hold no colour byte above its alpha byte (CHE-362), else
    ///    `jpeg:premultiplied`; see `holdsLegalPremultipliedColour`.
    /// 3. `quality` must be finite and inside `RedactDefaults.qualityRange` (refused, not clamped).
    /// 4. `MetadataScrubJPEG.strip`, then `check`, on the candidate.
    /// 5. `JPEGScanVerifier.verify` on the stripped candidate.
    /// 6. Our own ImageIO encode of `canvas` at `quality`, stripped. The stripped candidate must
    ///    equal it byte for byte, else `jpeg:rebuild`.
    /// 7. Return our own stripped encode, never the candidate's bytes.
    public static func sealed(_ candidate: Data, canvas: CGImage, quality: Double) throws -> Data {
        guard isApprovedCanvas(canvas) else { throw Refusal("jpeg:canvas") }
        guard holdsLegalPremultipliedColour(canvas) else { throw Refusal("jpeg:premultiplied") }
        guard quality.isFinite, RedactDefaults.qualityRange.contains(quality) else { throw Refusal("jpeg:quality") }

        let stripped: Data
        do { stripped = try MetadataScrubJPEG.strip(candidate) } catch { throw Refusal("jpeg:unparsable") }
        if let first = MetadataScrubJPEG.check(stripped).first { throw Refusal("jpeg:" + first.kind.rawValue) }
        do { _ = try JPEGScanVerifier.verify(stripped) } catch let e as JPEGScanVerifier.ScanError {
            throw Refusal("jpeg:scan:" + e.kind.rawValue)
        } catch { throw Refusal("jpeg:scan") }

        let reference: Data
        do { reference = try MetadataScrubJPEG.strip(try encode(canvas, quality: quality)) } catch { throw Refusal("jpeg:encode") }
        guard stripped == reference else { throw Refusal("jpeg:rebuild") }
        return reference
    }

    /// 8 bits per component, 32 bits per pixel, RGB model, named sRGB, a size a JPEG frame can
    /// hold (1 to 65,535 a side), and an alpha layout on the allowlist: `premultipliedLast`,
    /// `premultipliedFirst`, `noneSkipLast` or `noneSkipFirst`. Byte order is not checked here;
    /// `holdsLegalPremultipliedColour` refuses a premultiplied canvas in a 16-bit byte order.
    ///
    /// Why the allowlist: JPEG drops alpha. With straight alpha (`.last`, `.first`) the colour under
    /// a transparent or translucent pixel goes into the encode unchanged, and byte equality cannot
    /// see it, because both encodes come from the same canvas. Premultiplied colour is already
    /// scaled by alpha, and the skip layouts have no alpha at all. `.none` (no fourth channel) and
    /// `.alphaOnly` are not 4-channel RGB, so they are refused too.
    ///
    /// The allowlist alone does not prove premultiplied colour is scaled by alpha: a hand-filled
    /// buffer, a write through `ctx.data`, a `CGImage` over a raw `CGDataProvider`, or a crafted
    /// premultiplied source drawn under `.copy` (or under `.normal` onto a cleared canvas, as
    /// `Masker.paint` does) can leave colour above alpha. Measured on macOS, `.copy` carries it at
    /// every alpha and `.normal` carries it at alpha 1, the value the committed test measures (it
    /// skips alpha-0 pixels).
    /// `holdsLegalPremultipliedColour` checks the pixels (CHE-362).
    static func isApprovedCanvas(_ canvas: CGImage) -> Bool {
        let alphaLayouts: [CGImageAlphaInfo] = [.premultipliedLast, .premultipliedFirst, .noneSkipLast, .noneSkipFirst]
        guard canvas.bitsPerComponent == 8, canvas.bitsPerPixel == 32, alphaLayouts.contains(canvas.alphaInfo),
              (1...65_535).contains(canvas.width), (1...65_535).contains(canvas.height),
              let space = canvas.colorSpace, space.model == .rgb,
              let name = space.name, name == CGColorSpace.sRGB else { return false }
        return true
    }

    /// True when every pixel of a premultiplied canvas has no colour byte above its alpha byte,
    /// and always for the skip layouts (no alpha). Run after `isApprovedCanvas`, so the canvas is
    /// 8-bit, 32-bpp.
    ///
    /// Why: un-premultiplying (R,G,B,A) at encode divides colour by alpha, so colour above alpha
    /// (worst at alpha 0) becomes visible colour the alpha said was not there. Byte equality
    /// cannot see it, because the reference encode comes from the same canvas (CHE-362, Neon
    /// N1-1 on #166). Refused, not clamped: the exit never edits pixels.
    ///
    /// The `jpeg:premultiplied` refusal therefore also covers a premultiplied canvas the scan
    /// cannot read safely, not only one with colour above alpha: it fails closed (returns false)
    /// on a byte order other than default, 32-bit big or 32-bit little endian, on a decode array
    /// (it would remap the stored bytes the scan reads), and when the provider's bytes are missing
    /// or shorter than the rows need. Row padding past
    /// `width * 4` is skipped.
    ///
    /// The scan and `encode` each read the data provider. Engine canvases come from
    /// `CGContext.makeImage()`, whose bytes are fixed; do not hand the exit a canvas over a callback
    /// provider that could return different bytes on the second read.
    static func holdsLegalPremultipliedColour(_ canvas: CGImage) -> Bool {
        let alphaFirst: Bool
        switch canvas.alphaInfo {
        case .noneSkipLast, .noneSkipFirst: return true
        case .premultipliedLast: alphaFirst = false
        case .premultipliedFirst: alphaFirst = true
        default: return false
        }
        // Where alpha sits in each pixel's 4 bytes in memory: a 32-bit little-endian word stores
        // its components in reverse, so "last" lands first and "first" lands last.
        let alphaAt: Int
        switch canvas.bitmapInfo.intersection(.byteOrderMask) {
        case [], .byteOrder32Big: alphaAt = alphaFirst ? 0 : 3
        case .byteOrder32Little: alphaAt = alphaFirst ? 3 : 0
        default: return false
        }
        guard canvas.decode == nil, let data = canvas.dataProvider?.data else { return false }
        let w = canvas.width, h = canvas.height, bytesPerRow = canvas.bytesPerRow
        guard bytesPerRow >= w * 4, CFDataGetLength(data) >= bytesPerRow * (h - 1) + w * 4,
              let base = CFDataGetBytePtr(data) else { return false }
        let colour = (0..<4).filter { $0 != alphaAt }
        let (c0, c1, c2) = (colour[0], colour[1], colour[2])
        // `base` points into `data`; keep `data` alive for the whole scan.
        return withExtendedLifetime(data) {
            for y in 0..<h {
                var p = base + y * bytesPerRow
                for _ in 0..<w {
                    let a = p[alphaAt]
                    // Alpha 255 holds any colour; skip the compare for the common opaque pixel.
                    if a != 255, p[c0] > a || p[c1] > a || p[c2] > a { return false }
                    p += 4
                }
            }
            return true
        }
    }

    /// ImageIO with exactly two destination properties: lossy quality and no embedded thumbnail
    /// (the same two the engine's raw encoder passes).
    static func encode(_ canvas: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            throw Refusal("jpeg:encode")
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality,
                                      kCGImageDestinationEmbedThumbnail: false]
        CGImageDestinationAddImage(dest, canvas, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Refusal("jpeg:encode") }
        return data as Data
    }
}
