// Swift. The image types the redact engine writes, picked from a file extension, and the one place
// the Q4 policy is read. Both the output name and the encoder go through `output(...)`, so the
// extension and the container cannot disagree. Foundation only: this file must compile on Windows.
import Foundation

/// The formats written in place.
///
/// Decision (review of #46), binding on every encoder PR: OCR, masking and verify all work on one
/// decoded `CGImage`, but several formats here can hold more than one image: GIF frames, TIFF pages,
/// APNG frames, HEIC sequences and bursts, and auxiliary images (gain maps, depth or alpha maps,
/// thumbnails, JPEG MPO). The output is encoded only from the one masked image. An encoder must never
/// copy any other image of the source through: it would reach the model unredacted and verify would
/// never see it. A source whose decoder reports more than one image is either refused, or sent
/// through the Q4 PNG conversion (one image, like the read-only types); it is never written in place
/// with its extra images. `output(forSourceExtension:)` sees only an extension, so the encoder PR
/// adds the image-count check and its test.
public enum ImageFormat: String, Equatable, CaseIterable, Sendable {
    case png, jpeg, heic, tiff, gif, bmp

    /// Formats that throw detail away when encoded, so verify must allow for compression noise.
    public var isLossy: Bool {
        switch self {
        case .jpeg, .heic: return true
        case .png, .tiff, .gif, .bmp: return false
        }
    }

    /// png; jpg and jpeg; heic; tif and tiff; gif; bmp. Case-insensitive. nil for anything else,
    /// including the read-only types below.
    public static func forExtension(_ ext: String) -> ImageFormat? {
        switch ext.lowercased() {
        case "png": return .png
        case "jpg", "jpeg": return .jpeg
        case "heic": return .heic
        case "tif", "tiff": return .tiff
        case "gif": return .gif
        case "bmp": return .bmp
        default: return nil
        }
    }

    /// Readable, never written: the Q4 policy decides. webp, heif, avif, jxl.
    public static let readOnlyExtensions: Set<String> = ["webp", "heif", "avif", "jxl"]

    /// What the engine will write for one source file.
    public struct Output: Equatable, Sendable {
        public let format: ImageFormat
        /// The source's extension, lowercased as found ("jpeg" stays "jpeg"); "png" when converted.
        public let fileExtension: String
        /// True when the source type cannot be written and the copy is a PNG instead.
        public let converted: Bool

        public init(format: ImageFormat, fileExtension: String, converted: Bool) {
            self.format = format
            self.fileExtension = fileExtension
            self.converted = converted
        }
    }

    /// The only reader of the Q4 policy. nil means "this run cannot write that type".
    public static func output(forSourceExtension ext: String,
                              policy: UnwritableFormatPolicy = RedactDefaults.webP) -> Output? {
        let lower = ext.lowercased()
        if let format = forExtension(lower) {
            return Output(format: format, fileExtension: lower, converted: false)
        }
        guard readOnlyExtensions.contains(lower) else { return nil }
        switch policy {
        case .writePNG: return Output(format: .png, fileExtension: "png", converted: true)
        case .refuse: return nil
        }
    }
}
