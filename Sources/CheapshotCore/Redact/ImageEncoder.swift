// Swift. ImageEncoder (CHE-66; redact engine plan, section 3.8 and fail-closed rules 9, 17, 18).
// Pixels in, checked bytes out, in the six formats the redact engine writes.
//
// How a file is made, in order:
//   1. Every image is redrawn into a fresh 8-bit sRGB canvas, whatever its layout. A decoded
//      CGImage can carry state from its file that makes ImageIO embed a thumbnail (a
//      HEIC-decoded image does, in JPEG), and its bytes can hide colour under alpha 0; only what
//      drawing produces reaches ImageIO. The redraw also drops a wide-gamut or 16-bit layout and
//      any device colour profile. Colour above a partial alpha survives drawing, so each colour
//      byte is then clamped to its alpha byte (CHE-465): the canvas is always valid premultiplied.
//   2. `rawEncode` hands the canvas to ImageIO with exactly two destination properties: lossy
//      quality (JPEG and HEIC only) and "no embedded thumbnail" (rule 17).
//   3. `scrubAndCheck`, the single exit: PNG and JPEG go through their Portable strippers, then
//      the Portable checkers again. A PNG is then written again from its pixels alone
//      (ImageMetadata.rebuildPNG): rows inflated with zlib (strictly), unfiltered, each pixel's
//      straight colour stored in its one canonical form for its alpha (so a decoder's
//      premultiplied view decides it), filtered again by a choice made from the pixels alone
//      (libpng's minimum-sum heuristic), and written into fresh IHDR, sRGB, IDAT and IEND
//      chunks. Its bytes are then a function of the canvas size and the premultiplied pixels a
//      decoder shows, nothing else; those pixel values themselves are not compared with the
//      canvas here (step 4 does that). A JPEG must name the canvas size in its
//      frame header and hold no APP2. Then every format goes through ImageMetadata's allowlist
//      of what ImageIO parses back out of the bytes (rule 18). Any violation throws, with kind
//      names only, never a value from the file.
//   4. A JPEG then goes through `JPEGExit.sealed` (CHE-145): what leaves is the exit's own
//      encode of the canvas, and only when the candidate matches it byte for byte. A PNG, TIFF
//      or BMP goes through `sealLossless`: decoded and drawn into the canvas layout, it must equal
//      the canvas byte for byte, and a TIFF or BMP must also be ImageIO's own encode of the
//      canvas byte for byte (hidden straight-alpha colour, header bytes). HEIC (lossy) and GIF (palette) cannot match the canvas exactly
//      and leave after step 3 alone (known limit).
//
// Core code: ImageIO and CoreGraphics only, no AppKit, so it builds for iOS too.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum ImageEncoder {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// This system has no ImageIO encoder for the format (HEIC on some Simulators).
        case unsupported(ImageFormat)
        /// ImageIO failed, or the canvas could not be made.
        case encode(String)
        /// The encoded file failed the metadata allowlist. Kind names only, never values.
        case metadataCheck([String])

        public var description: String {
            switch self {
            case .unsupported(let format): return "this system cannot write \(format.rawValue) files"
            case .encode(let why): return why
            case .metadataCheck(let kinds): return "the encoded file failed the metadata check: \(kinds.joined(separator: ", "))"
            }
        }
    }

    /// Pixels in, checked bytes out. Takes a CGImage and nothing else, so no source file property
    /// can reach it. Only the image's pixels are used; for a multi-frame source the caller has
    /// already picked the first frame (rule 9).
    public static func encode(_ image: CGImage, as format: ImageFormat,
                              quality: Double = RedactDefaults.quality) throws -> Data {
        let canvas = try sRGBCanvas(image)
        let q = clamped(quality)
        let raw = try rawEncoder(canvas, format, q)
        let checked = try scrubAndCheck(raw, as: format, width: canvas.width, height: canvas.height)
        switch format {
        case .jpeg: return try sealJPEG(raw, checked: checked, canvas: canvas, quality: q)
        case .png, .tiff, .bmp: return try sealLossless(checked, as: format, canvas: canvas, quality: q)
        case .heic, .gif: return checked
        }
    }

    /// The lossless exit: a PNG, TIFF or BMP must decode to the canvas exactly. The checked bytes
    /// are decoded with ImageIO and drawn into the canvas layout (8-bit premultipliedLast sRGB),
    /// and the result must equal the canvas drawn the same way, byte for byte; anything else is
    /// "<format>:pixels". This catches a raw encoder that writes different pixels (the unpainted
    /// original, low bits carrying data in opaque pixels).
    ///
    /// The comparison is premultiplied, so on its own it cannot see straight-alpha colour that a
    /// decoder hides: any colour under alpha 0, and the rounding slack at partial alpha. PNG has
    /// none left, because `rebuildPNG` already made its colour canonical. A TIFF or BMP leaves
    /// as the raw encoder wrote it, so it must also be ImageIO's own encode of the canvas
    /// (`rawEncode`), byte for byte, or the encode fails with "<format>:rebuild". That closes the
    /// hidden colour and every header, padding or DIB byte with it. HEIC is lossy and GIF is
    /// palette-quantized, so neither can match the canvas exactly and neither gets this check
    /// (known limit, with the note in `scrubAndCheck`).
    static func sealLossless(_ checked: Data, as format: ImageFormat, canvas: CGImage, quality: Double) throws -> Data {
        let kind = format.rawValue + ":pixels"
        guard let source = CGImageSourceCreateWithData(checked as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              decoded.width == canvas.width, decoded.height == canvas.height,
              let got = premultipliedBytes(decoded), let want = premultipliedBytes(canvas), got == want else {
            throw Failure.metadataCheck([kind])
        }
        if format == .tiff || format == .bmp {
            // The real encoder, never the `rawEncoder` seam: the bytes a clean exit would write.
            guard let own = try? rawEncode(canvas, as: format, quality: quality), own == checked else {
                throw Failure.metadataCheck([format.rawValue + ":rebuild"])
            }
        }
        return checked
    }

    /// The image drawn into a fresh 8-bit premultipliedLast sRGB bitmap with tightly packed rows,
    /// as raw bytes, or nil when the bitmap cannot be made.
    static func premultipliedBytes(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? bytes : nil
    }

    /// The JPEG exit (CHE-145): `JPEGExit.sealed` returns its own stripped encode of `canvas`, and
    /// only when the stripped candidate is that same encode byte for byte, which closes the scan
    /// data channel the segment checks cannot see. A refusal becomes `.metadataCheck` with its
    /// kind ("jpeg:rebuild", "jpeg:scan:..."). The sealed bytes must also be the bytes
    /// `scrubAndCheck` already passed; anything else is refused, never returned.
    static func sealJPEG(_ raw: Data, checked: Data, canvas: CGImage, quality: Double) throws -> Data {
        let sealed: Data
        do { sealed = try JPEGExit.sealed(raw, canvas: canvas, quality: quality) } catch let refusal as JPEGExit.Refusal {
            throw Failure.metadataCheck([refusal.kind])
        }
        guard sealed == checked else { throw Failure.metadataCheck(["jpeg:rebuild"]) }
        return sealed
    }

    /// The raw encoder `encode` calls. A test seam, swapped and restored like `Output.serialize`:
    /// tests put in a raw encoder that leaks (GPS, a thumbnail, the wrong size) and expect
    /// `scrubAndCheck` to refuse its bytes.
    nonisolated(unsafe) static var rawEncoder: (CGImage, ImageFormat, Double) throws -> Data = rawEncode

    /// ImageIO only. The canvas plus `destinationProperties`, nothing else: one
    /// CGImageDestinationAddImage call, never AddImageFromSource, AddImageAndMetadata,
    /// AddAuxiliaryDataInfo or a copy of a source, so no metadata object, auxiliary image or
    /// dictionary read from a file can reach the output.
    static func rawEncode(_ canvas: CGImage, as format: ImageFormat, quality: Double) throws -> Data {
        guard canWrite(format) else { throw Failure.unsupported(format) }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, typeIdentifier(for: format) as CFString, 1, nil) else {
            throw Failure.unsupported(format)
        }
        CGImageDestinationAddImage(dest, canvas, destinationProperties(for: format, quality: quality) as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw Failure.encode("ImageIO could not write the \(format.rawValue) file")
        }
        return data as Data
    }

    /// The single exit. Scrubs PNG and JPEG with the Portable strippers, re-checks them with the
    /// Portable checkers (so a stripper that hands back its input is still caught). A PNG is then
    /// rebuilt from its pixels (`ImageMetadata.rebuildPNG`) and the rebuilt file checked again; a
    /// JPEG's frame header must name the canvas size ("jpeg:size") and no APP2 may be left
    /// ("jpeg:icc"). Then every format is checked against ImageMetadata's allowlist. Returns the
    /// bytes every check saw (for PNG the rebuilt file, for JPEG the scrubbed one, otherwise the
    /// input), or throws `.metadataCheck` with the sorted kinds of everything wrong.
    ///
    /// JPEG scan data is not inspected here; `encode` closes that with `sealJPEG` (CHE-145).
    ///
    /// The two strip parameters exist so a test can pass a broken stripper; production code
    /// always uses the defaults.
    static func scrubAndCheck(_ raw: Data, as format: ImageFormat, width: Int, height: Int,
                              stripPNG: (Data) throws -> Data = MetadataScrubPNG.strip,
                              stripJPEG: (Data) throws -> Data = MetadataScrubJPEG.strip) throws -> Data {
        var bytes = raw
        var kinds: [String] = []
        switch format {
        case .png:
            // A stripper that throws means bytes it does not understand: refused, never passed on.
            do { bytes = try stripPNG(raw) } catch { throw Failure.metadataCheck(["png:unparsable"]) }
            kinds += MetadataScrubPNG.check(bytes).map { "png:" + $0.kind }
            // The chunk checker does not look inside IDAT. This checks the zlib stream with zlib,
            // then writes the whole file again from the unfiltered pixels, so nothing but the
            // canvas size and the premultiplied pixels a decoder shows decides its bytes. The rebuilt bytes are what
            // every check below sees and what is returned, and they pass the chunk and stream
            // checks again themselves.
            let rebuilt = ImageMetadata.rebuildPNG(bytes, width: width, height: height)
            kinds += rebuilt.kinds
            if let fresh = rebuilt.bytes {
                bytes = fresh
                kinds += MetadataScrubPNG.check(bytes).map { "png:" + $0.kind }
                kinds += ImageMetadata.pngStreamViolations(bytes, width: width, height: height)
            }
        case .jpeg:
            do { bytes = try stripJPEG(raw) } catch { throw Failure.metadataCheck(["jpeg:unparsable"]) }
            kinds += MetadataScrubJPEG.check(bytes).map { "jpeg:" + $0.kind.rawValue }
            // The frame header must name the canvas size, as IHDR must for PNG; no frame header
            // found counts as the wrong size.
            let header = ImageMetadata.jpegHeader([UInt8](bytes))
            if header.frame.map({ $0 != (width, height) }) ?? true { kinds.append("jpeg:size") }
            // No APP2. The Portable scrubber keeps one well-formed ICC profile, and ImageIO
            // names no profile for a junk one, so an ICC chunk could carry 8 KB of free bytes.
            // The canvas is always sRGB, and ImageIO writes no APP2 for it (measured on macOS
            // 27.2 for sRGB, P3, Adobe RGB, gray and CMYK sources, all redrawn first:
            // ImageEncoderTests.testImageIOWritesNoAPP2ForTheEncodersCanvas), so any APP2 is
            // refused. The Portable strip drops every APP2 after the frame header, so the walk
            // to the frame header sees every one that is left.
            if header.markers.contains(0xE2) { kinds.append("jpeg:icc") }
        case .bmp:
            kinds += bmpViolations(bytes)
        case .heic, .tiff, .gif:
            // No byte-level parser; the ImageIO allowlist below is the whole check here. A TIFF
            // is then held to the exit's own encode by `sealLossless`, which closes appended or
            // unreferenced bytes for it. Known limit (follow-up): bytes appended after a HEIC or
            // GIF, and unknown GIF application extensions, are invisible to ImageIO's parsed
            // view and are not detected.
            break
        }
        kinds += ImageMetadata.violations(in: bytes, format: format, width: width, height: height)
        let unique = Set(kinds).sorted()   // kinds only, deduplicated, in a stable order
        guard unique.isEmpty else { throw Failure.metadataCheck(unique) }
        return bytes
    }

    /// A BMP starts "BM" and declares its own file size (bytes 2 to 5, little-endian). Anything
    /// else, such as bytes appended after the pixels, is "bmp:filesize". The reserved bytes 6 to 9
    /// and DIB header fields that change nothing a decoder shows (such as biXPelsPerMeter) are
    /// not checked here; `sealLossless` covers them by requiring the exit's own encode.
    static func bmpViolations(_ bytes: Data) -> [String] {
        let b = [UInt8](bytes)
        guard b.count >= 6, b[0] == 0x42, b[1] == 0x4D else { return ["bmp:filesize"] }
        let declared = Int(b[2]) | Int(b[3]) << 8 | Int(b[4]) << 16 | Int(b[5]) << 24
        return declared == b.count ? [] : ["bmp:filesize"]
    }

    /// The only properties ImageIO ever gets (rule 17): no embedded thumbnail, and for a lossy
    /// format the compression quality, clamped to `RedactDefaults.qualityRange`.
    static func destinationProperties(for format: ImageFormat, quality: Double) -> [CFString: Any] {
        var props: [CFString: Any] = [kCGImageDestinationEmbedThumbnail: false]
        if format.isLossy { props[kCGImageDestinationLossyCompressionQuality] = clamped(quality) }
        return props
    }

    /// The ImageIO type identifier each format is written as.
    static func typeIdentifier(for format: ImageFormat) -> String {
        switch format {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        case .tiff: return UTType.tiff.identifier
        case .gif: return UTType.gif.identifier
        case .bmp: return UTType.bmp.identifier
        }
    }

    /// True when this system's ImageIO lists an encoder for the format.
    static func canWrite(_ format: ImageFormat) -> Bool {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return types.contains(typeIdentifier(for: format))
    }

    /// `quality` pulled into the allowed range, so a caller cannot ask for an unreadable 0.0.
    static func clamped(_ quality: Double) -> Double {
        let range = RedactDefaults.qualityRange
        guard quality.isFinite else { return RedactDefaults.quality }
        return min(max(quality, range.lowerBound), range.upperBound)
    }

    /// The image drawn into a fresh 8-bit, 4-channel sRGB canvas of the same pixel size. Always
    /// redrawn, even when the image already has that layout: the caller's CGImage may be backed
    /// by a decoded file that ImageIO reads from (a HEIC-decoded image makes the JPEG encoder
    /// embed an EXIF thumbnail), and its bytes may hide colour under alpha 0. Only what drawing
    /// produces, made valid by `clampToAlpha`, reaches ImageIO.
    static func sRGBCanvas(_ image: CGImage) throws -> CGImage {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure.encode("cannot create a \(w)x\(h) sRGB canvas")
        }
        ctx.interpolationQuality = .none   // same pixel size: no resampling, just a colour conversion
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let pixels = ctx.data else { throw Failure.encode("cannot render the sRGB canvas") }
        clampToAlpha(pixels.assumingMemoryBound(to: UInt8.self), width: w, height: h, bytesPerRow: ctx.bytesPerRow)
        guard let out = ctx.makeImage() else { throw Failure.encode("cannot render the sRGB canvas") }
        return out
    }

    /// Restores the premultiplied invariant on a drawn `premultipliedLast` RGBA buffer: every
    /// colour byte above its pixel's alpha byte is lowered to the alpha byte (CHE-465).
    ///
    /// Why: drawing drops colour under alpha 0, but a source CGImage with invalid premultiplied
    /// bytes keeps colour above a partial alpha through the redraw ((250,0,0,128) stays as is).
    /// An uncompressed TIFF then stores those bytes, and a writer that unpremultiplies shows
    /// colour the alpha says is not there. A valid premultiplied pixel never has colour above
    /// alpha, so the clamp changes no pixel CoreGraphics rendered itself; on an invalid one it is the
    /// brightest colour that alpha can carry, so every exit (PNG, TIFF, BMP, GIF, HEIC and the
    /// JPEG before `JPEGExit`) writes the file it would write for that valid picture.
    ///
    /// Clamped rather than refused: the encoder is the last step of a redaction, and a refusal
    /// there would turn a crafted or buggy source into a failed run, while the clamp only removes
    /// colour. The trade-off: an invalid source is not reported, and its translucent pixels lose
    /// whatever colour their alpha cannot carry, so they do not look as the bytes asked. Where
    /// `JPEGExit` checks the invariant on its own canvas and refuses (CHE-362), that check then
    /// never fires for the encoder's canvas.
    static func clampToAlpha(_ base: UnsafeMutablePointer<UInt8>, width w: Int, height h: Int, bytesPerRow: Int) {
        for y in 0..<h {
            var p = base + y * bytesPerRow
            for _ in 0..<w {
                let a = p[3]
                if a != 255 {   // alpha 255 holds any colour; skip the common opaque pixel
                    if p[0] > a { p[0] = a }
                    if p[1] > a { p[1] = a }
                    if p[2] > a { p[2] = a }
                }
                p += 4
            }
        }
    }
}
