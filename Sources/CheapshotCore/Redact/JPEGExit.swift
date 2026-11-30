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
// Nothing calls it yet: the redact engine (branches redact/che-65..76) is not on main. On the
// engine rebase, `ImageEncoder.encode` calls `sealed` for JPEG in place of the JPEG case of its
// scrub-and-check, and maps a `Refusal` to its metadata check failure.
import Foundation
import CoreGraphics
import ImageIO

public enum JPEGExit {
    /// Why the exit refused. `kind` is one of: `jpeg:canvas`, `jpeg:quality`, `jpeg:unparsable`,
    /// `jpeg:<MetadataScrubJPEG violation>`, `jpeg:scan:<JPEGScanVerifier kind>`, `jpeg:encode`,
    /// `jpeg:rebuild`.
    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let kind: String
        init(_ kind: String) { self.kind = kind }
        public var description: String { "the JPEG exit refused the file: \(kind)" }
    }

    /// The JPEG bytes to write for `canvas`, or a `Refusal`.
    ///
    /// In order, cheapest refusals first:
    /// 1. The canvas must be 8-bit, 4-channel sRGB (CHE-187: a gray canvas would carry an ICC APP2
    ///    that the scan walk refuses, so it is refused here, by name).
    /// 2. `quality` must be finite and inside `RedactDefaults.qualityRange` (refused, not clamped).
    /// 3. `MetadataScrubJPEG.strip`, then `check`, on the candidate.
    /// 4. `JPEGScanVerifier.verify` on the stripped candidate.
    /// 5. Our own ImageIO encode of `canvas` at `quality`, stripped. The stripped candidate must
    ///    equal it byte for byte, else `jpeg:rebuild`.
    /// 6. Return our own stripped encode, never the candidate's bytes.
    public static func sealed(_ candidate: Data, canvas: CGImage, quality: Double) throws -> Data {
        guard isApprovedCanvas(canvas) else { throw Refusal("jpeg:canvas") }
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

    /// 8 bits per component, 32 bits per pixel, RGB model, named sRGB, and a size a JPEG frame can
    /// hold (1 to 65,535 a side). Alpha placement and byte order are left to the caller.
    static func isApprovedCanvas(_ canvas: CGImage) -> Bool {
        guard canvas.bitsPerComponent == 8, canvas.bitsPerPixel == 32,
              (1...65_535).contains(canvas.width), (1...65_535).contains(canvas.height),
              let space = canvas.colorSpace, space.model == .rgb,
              let name = space.name, name == CGColorSpace.sRGB else { return false }
        return true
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
