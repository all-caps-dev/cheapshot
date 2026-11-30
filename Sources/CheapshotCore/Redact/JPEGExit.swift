// Swift. JPEGExit (CHE-145): RED-STAGE STUB. `sealed` does only what the engine's JPEG exit does
// today (strip, then check), so the tests show the gap. The next commit replaces it.
import Foundation
import CoreGraphics
import ImageIO

public enum JPEGExit {
    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let kind: String
        init(_ kind: String) { self.kind = kind }
        public var description: String { "the JPEG exit refused the file: \(kind)" }
    }

    public static func sealed(_ candidate: Data, canvas: CGImage, quality: Double) throws -> Data {
        let stripped: Data
        do { stripped = try MetadataScrubJPEG.strip(candidate) } catch { throw Refusal("jpeg:unparsable") }
        if let first = MetadataScrubJPEG.check(stripped).first { throw Refusal("jpeg:" + first.kind.rawValue) }
        return stripped
    }

    /// ImageIO with exactly two destination properties: lossy quality and no embedded thumbnail.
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
