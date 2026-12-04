// Swift. ImageMetadata (CHE-66; redact engine plan, section 3.8; parity plan section 5.3).
// Two readers of ImageIO's parsed view of a file:
//   - `kinds(in:)` names the kinds of metadata a source file holds, for `metadata_found`.
//   - `violations(in:...)` checks an encoder output against an allowlist and names everything
//     outside it. Empty means clean.
// Both return kind names only ("gps", "thumbnail", ...), never a value from the file (rule 30).
// Two byte-level helpers for the encoder's single exit live here too: `rebuildPNG`, which checks
// a PNG's pixel stream and writes the file again from its pixels, and `jpegHeader`, which reads
// a JPEG's segments up to its frame header (the frame size, and any APP2).
//
// The allowlists below are exactly the keys ImageIO reported for this encoder's own output on
// macOS 27.2 (ImageEncoderTests.testOutputPropertiesAreOnTheAllowlistInEveryFormat prints them),
// plus "Headroom", which macOS 26 adds to HEIC output (CI image macos-26-arm64, 26.7.2).
// A key a later OS adds makes every output of that format fail the check: that fails closed and
// shows up in the tests, and the list is widened on purpose, never by default.
import Foundation
import CoreGraphics
import ImageIO
import zlib   // the PNG pixel stream: strict inflate, re-deflate, CRC-32

enum ImageMetadata {

    // MARK: - Allowlists

    /// Top-level scalar keys of the per-image properties. Orientation and ProfileName are also
    /// checked for their value; PixelWidth and PixelHeight must match the canvas.
    static let allowedTopLevel: Set<String> = [
        "ColorModel", "Depth", "HasAlpha", "PixelWidth", "PixelHeight", "ProfileName", "Orientation",
        "PrimaryImage",   // HEIC: this item is the primary image
        "Headroom",       // HEIC on macOS 26: HDR headroom, a single number; must be exactly 1 (SDR)
    ]

    /// Dictionaries allowed in the per-image properties, and the keys each may hold. No {Exif}:
    /// plain ImageIO writes one into PNG (eXIf) and JPEG (APP1), the scrub removes both, and no
    /// other format here gets one, so any {Exif} in an output is a violation.
    static let allowedDictionaries: [String: Set<String>] = [
        "{TIFF}": ["Orientation", "Compression", "PhotometricInterpretation", "ResolutionUnit", "TileWidth", "TileLength"],
        "{JFIF}": ["DensityUnit", "JFIFVersion", "XDensity", "YDensity"],
        "{PNG}": ["Chromaticities", "Gamma", "InterlaceType", "sRGBIntent"],
        "{GIF}": ["DelayTime", "UnclampedDelayTime"],
        "ContentLightLevelInfo": ["MaxContentLightLevel", "MaxPicAverageLightLevel"],   // HEIC, numbers only
    ]

    /// Keys of the file-level (container) properties.
    static let allowedContainer: Set<String> = ["FileSize", "CanAnimate", "{FileContents}", "{GIF}"]
    /// Keys of the container's GIF dictionary.
    static let allowedContainerGIF: Set<String> = ["CanvasPixelWidth", "CanvasPixelHeight", "FrameInfo", "HasGlobalColorMap", "LoopCount"]
    /// Keys of each image entry in a HEIC's {FileContents}. ThumbnailImages must be empty.
    static let allowedFileContentsImage: Set<String> = [
        "ChromaSubsampling", "Width", "Height", "ImageIndex", "NamedColorSpace", "Orientation", "ThumbnailImages",
    ]

    /// The one colour profile an output may name: the canvas is always sRGB.
    static let sRGBProfileName = "sRGB IEC61966-2.1"

    /// XMP tags ImageIO may show for an output: allowed only when they mirror an allowed {TIFF}
    /// key ("tiff:" plus the key). Every other XMP tag is a violation.
    static let allowedXMPTags: Set<String> = Set(allowedDictionaries["{TIFF}"]!.map { "tiff:" + $0 })

    /// {Exif} and {TIFF} keys that describe the bitmap itself, not the camera, the place or the
    /// person. `kinds(in:)` does not report a dictionary that holds only these (a plain
    /// screenshot's eXIf chunk holds exactly the three structural {Exif} keys).
    static let structuralExif: Set<String> = ["ColorSpace", "PixelXDimension", "PixelYDimension"]
    static let structuralTIFF: Set<String> = allowedDictionaries["{TIFF}"]!.union(["XResolution", "YResolution"])

    // MARK: - Output check

    /// Everything in `output` outside the allowlist, as sorted kind names. Empty means clean.
    /// Reads ImageIO's parsed view: type, frame count, per-image properties, container
    /// properties, XMP tags, the embedded thumbnail and the decoded size.
    static func violations(in output: Data, format: ImageFormat, width: Int, height: Int) -> [String] {
        guard let src = CGImageSourceCreateWithData(output as CFData, nil) else { return ["unreadable"] }
        var found = Set<String>()

        // The container is the format that was asked for, and holds exactly one image.
        if CGImageSourceGetType(src).map({ $0 as String }) != ImageEncoder.typeIdentifier(for: format) { found.insert("type") }
        let count = CGImageSourceGetCount(src)
        guard count >= 1 else { return ["unreadable"] }
        if count != 1 { found.insert("frames") }
        // Gain maps and depth, disparity and matte maps are auxiliary data, not frames, so the
        // count above cannot see them: each type is asked for by name.
        found.formUnion(auxiliaryViolations(in: src))

        // Per-image properties.
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else {
            return Set(found).union(["unreadable"]).sorted()
        }
        found.formUnion(propertyViolations(props, width: width, height: height))

        // File-level properties: a HEIC lists its items here, thumbnails included.
        found.formUnion(containerViolations(CGImageSourceCopyProperties(src, nil) as? [String: Any] ?? [:]))

        // XMP tags: allowed only when they mirror an allowed {TIFF} key (tiff:Orientation and
        // the like); every other tag is a violation.
        for tag in xmpTags(src) where !allowedXMPTags.contains(tag) {
            found.insert(kindForXMPTag(tag))
        }

        // The decoded picture has the canvas size.
        guard let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return found.union(["unreadable"]).sorted() }
        if image.width != width || image.height != height { found.insert("size") }

        // An embedded thumbnail. ImageIO returns the main image itself for formats with no
        // thumbnail concept (PNG, TIFF, GIF, BMP, and JPEG without one), so asking for at most
        // the decoded size gives nil or the full image for a clean file, and a smaller image
        // when a thumbnail is embedded. Compared with the decoded image, not the canvas, so a
        // wrong-size file is reported as "size" alone.
        if hasEmbeddedThumbnail(src, width: image.width, height: image.height) { found.insert("thumbnail") }
        return found.sorted()
    }

    /// Problems in the per-image properties: a key outside the allowlist, an allowed dictionary
    /// holding other keys, or an allowed key with a value it may not have (orientation other than
    /// 1, a profile other than sRGB, a size other than the canvas, a Headroom other than 1).
    /// Separate from `violations(in:...)` so tests can feed it stubbed dictionaries.
    static func propertyViolations(_ props: [String: Any], width: Int, height: Int) -> Set<String> {
        var found = Set<String>()
        for (key, value) in props {
            if allowedTopLevel.contains(key) {
                switch key {
                case "Orientation": if intValue(value) != 1 { found.insert("orientation") }
                case "ProfileName": if value as? String != sRGBProfileName { found.insert("icc") }
                case "PixelWidth": if intValue(value) != width { found.insert("size") }
                case "PixelHeight": if intValue(value) != height { found.insert("size") }
                case "Headroom": if !isHeadroomOne(value) { found.insert("hdr") }
                default: break
                }
            } else if let allowed = allowedDictionaries[key] {
                let dict = value as? [String: Any] ?? [:]
                if !Set(dict.keys).isSubset(of: allowed) || !(value is [String: Any]) {
                    found.insert(kindForDictionary(key))
                }
                if key == "{TIFF}", let o = dict["Orientation"], intValue(o) != 1 { found.insert("orientation") }
            } else {
                found.insert(kindForDictionary(key))
            }
        }
        return found
    }

    /// True only for a CFNumber (not a CFBoolean, string or dictionary) equal to 1. The canvas is
    /// always SDR sRGB, so its headroom is exactly 1; any other value fails closed as "hdr".
    static func isHeadroomOne(_ value: Any) -> Bool {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFNumberGetTypeID() else { return false }
        return n.doubleValue == 1
    }

    // MARK: - Source kinds

    /// Kinds present in a source file, for `metadata_found`: "exif", "gps", "tiff", "iptc", "xmp",
    /// "maker", "text", "thumbnail", "icc", "frames". Sorted, names only. {Exif} and {TIFF} count
    /// only when they hold more than the bitmap's own description (size, colour space,
    /// orientation, compression, resolution), so a fresh encode reports nothing.
    static func kinds(in source: CGImageSource) -> [String] {
        var found = Set<String>()
        if CGImageSourceGetCount(source) > 1 { found.insert("frames") }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        found.formUnion(propertyKinds(props))
        // XMP: any tag outside the exif and tiff namespaces (those mirror the dictionaries above).
        // IPTC fields that ImageIO also shows through XMP count here too.
        if xmpTags(source).contains(where: { !$0.hasPrefix("exif:") && !$0.hasPrefix("exifEX:") && !$0.hasPrefix("tiff:") }) {
            found.insert("xmp")
        }
        let w = intValue(props["PixelWidth"] as Any) ?? 0, h = intValue(props["PixelHeight"] as Any) ?? 0
        if hasEmbeddedThumbnail(source, width: w, height: h) { found.insert("thumbnail") }
        let container = CGImageSourceCopyProperties(source, nil) as? [String: Any] ?? [:]
        if let fc = container["{FileContents}"], fileContentsViolations(fc).contains("thumbnail") { found.insert("thumbnail") }
        return found.sorted()
    }

    /// PNG text-chunk keys ImageIO reports in {PNG} (tEXt, zTXt, iTXt, tIME): "text".
    static let pngTextKeys: Set<String> = [
        "Author", "Title", "Description", "Software", "Comment", "Copyright", "Disclaimer", "Warning", "Source",
        "CreationTime", "ModificationTime",
    ]
    /// {GIF} keys that are frame timing and palette only. ImageIO has no GIF comment key, so any
    /// other {GIF} key is treated as comment or extension data: "text".
    static let structuralGIF: Set<String> = ["DelayTime", "UnclampedDelayTime", "ImageColorMap", "HasGlobalColorMap",
                                             "LoopCount", "CanvasPixelWidth", "CanvasPixelHeight", "FrameInfo"]

    /// The kinds one per-image property dictionary shows, without XMP, thumbnail or frames.
    /// Separate from `kinds(in:)` so tests can feed it stubbed dictionaries.
    static func propertyKinds(_ props: [String: Any]) -> Set<String> {
        var found = Set<String>()
        if let exif = props["{Exif}"] as? [String: Any] {
            if !Set(exif.keys).isSubset(of: structuralExif) { found.insert("exif") }
            if exif["MakerNote"] != nil { found.insert("maker") }
        }
        if props["{ExifAux}"] != nil { found.insert("exif") }     // lens, serial number and the like
        if let tiff = props["{TIFF}"] as? [String: Any], !Set(tiff.keys).isSubset(of: structuralTIFF) { found.insert("tiff") }
        if props["{GPS}"] != nil { found.insert("gps") }
        if props["{IPTC}"] != nil || props["{8BIM}"] != nil { found.insert("iptc") }   // 8BIM: Photoshop resources
        if props.keys.contains(where: { $0.hasPrefix("{Maker") }) { found.insert("maker") }
        if let png = props["{PNG}"] as? [String: Any], !pngTextKeys.isDisjoint(with: png.keys) { found.insert("text") }
        if let gif = props["{GIF}"] as? [String: Any], !Set(gif.keys).isSubset(of: structuralGIF) { found.insert("text") }
        if let profile = props["ProfileName"] as? String, profile != sRGBProfileName { found.insert("icc") }
        return found
    }

    // MARK: - Auxiliary data

    /// The auxiliary image types ImageIO can attach to a picture, with the kind name for each.
    /// None may be in an output: the encoder adds one image from a redrawn canvas and nothing
    /// else, so any of these means something was copied along.
    static var auxiliaryTypes: [(name: String, type: CFString)] {
        var types: [(name: String, type: CFString)] = [
            ("depth", kCGImageAuxiliaryDataTypeDepth),
            ("disparity", kCGImageAuxiliaryDataTypeDisparity),
            ("portraitMatte", kCGImageAuxiliaryDataTypePortraitEffectsMatte),
            ("skinMatte", kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte),
            ("hairMatte", kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte),
            ("teethMatte", kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte),
            ("glassesMatte", kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte),
            ("skyMatte", kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte),
            ("hdrGainMap", kCGImageAuxiliaryDataTypeHDRGainMap),
        ]
        // The ISO 21496-1 gain map type is newer than the package floor (macOS 13, iOS 17).
        if #available(macOS 15, iOS 18, *) { types.append(("isoGainMap", kCGImageAuxiliaryDataTypeISOGainMap)) }
        return types
    }

    /// "aux:<name>" for every auxiliary type `present` says is there, sorted. A closure so tests
    /// can stub the lookup for types they cannot build (the mattes).
    static func auxiliaryViolations(present: (CFString) -> Bool) -> [String] {
        auxiliaryTypes.filter { present($0.type) }.map { "aux:" + $0.name }.sorted()
    }

    /// The auxiliary types the first image of `src` carries.
    static func auxiliaryViolations(in src: CGImageSource) -> [String] {
        auxiliaryViolations { CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, $0) != nil }
    }

    // MARK: - Helpers

    /// The kind name for a dictionary that is not allowed, or holds keys that are not.
    static func kindForDictionary(_ key: String) -> String {
        switch key {
        case "{GPS}": return "gps"
        case "{IPTC}": return "iptc"
        case "{Exif}", "{ExifAux}": return "exif"
        case "{TIFF}": return "tiff"
        default: return key.hasPrefix("{Maker") ? "maker" : "property"
        }
    }

    /// The kind name for an XMP tag that is not allowed. GPS lives in the exif namespace.
    static func kindForXMPTag(_ tag: String) -> String {
        if tag.hasPrefix("exif:GPS") { return "gps" }
        if tag.hasPrefix("exif:") || tag.hasPrefix("exifEX:") { return "exif" }
        if tag.hasPrefix("tiff:") { return "tiff" }
        return "xmp"
    }

    /// Top-level XMP tags as "prefix:name".
    static func xmpTags(_ src: CGImageSource) -> [String] {
        guard let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
              let tags = CGImageMetadataCopyTags(meta) as? [CGImageMetadataTag] else { return [] }
        return tags.map { tag in
            let prefix = CGImageMetadataTagCopyPrefix(tag).map { $0 as String } ?? "?"
            let name = CGImageMetadataTagCopyName(tag).map { $0 as String } ?? "?"
            return prefix + ":" + name
        }
    }

    /// Problems in the file-level (container) properties: a key outside the allowlist, a {GIF}
    /// with keys outside its list, or a bad {FileContents}. A value of the wrong type is a
    /// violation too ("container"), never skipped.
    static func containerViolations(_ container: [String: Any]) -> Set<String> {
        var found = Set<String>()
        for (key, value) in container {
            guard allowedContainer.contains(key) else { found.insert("container"); continue }
            if key == "{GIF}" {
                guard let gif = value as? [String: Any], Set(gif.keys).isSubset(of: allowedContainerGIF) else {
                    found.insert("container"); continue
                }
            }
            if key == "{FileContents}" { found.formUnion(fileContentsViolations(value)) }
        }
        return found
    }

    /// Problems in a HEIC's {FileContents}: more than one image, a listed thumbnail, an auxiliary
    /// image, an image entry with other keys outside the allowlist, or an orientation other than 1.
    /// Any part with an unexpected type (not a dictionary, Images missing or not a list of
    /// dictionaries, ThumbnailImages not a list) is "container": the check fails closed.
    /// Known limit: HEIC cannot carry transparency here. ImageIO writes alpha as an auxiliary
    /// item, and every auxiliary item (alpha, depth, gain map) is "heic:auxiliary", refused.
    static func fileContentsViolations(_ value: Any) -> Set<String> {
        guard let fc = value as? [String: Any] else { return ["container"] }
        var found = Set<String>()
        if let n = fc["ImageCount"], intValue(n) != 1 { found.insert("frames") }
        if !Set(fc.keys).isSubset(of: ["ImageCount", "Images"]) { found.insert("container") }
        guard let images = fc["Images"] as? [[String: Any]] else { return found.union(["container"]) }
        // The list itself must hold exactly one image, whatever ImageCount says or if it is absent.
        if images.count != 1 { found.insert("frames") }
        for entry in images {
            if entry["AuxiliaryData"] != nil { found.insert("heic:auxiliary") }
            if !Set(entry.keys).subtracting(["AuxiliaryData"]).isSubset(of: allowedFileContentsImage) { found.insert("container") }
            if let value = entry["ThumbnailImages"] {
                guard let thumbs = value as? [Any] else { found.insert("container"); continue }
                if !thumbs.isEmpty { found.insert("thumbnail") }
            }
            if let o = entry["Orientation"], intValue(o) != 1 { found.insert("orientation") }
        }
        return found
    }

    /// True when ImageIO finds a stored thumbnail that is not the full image.
    static func hasEmbeddedThumbnail(_ src: CGImageSource, width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let options = [kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
                       kCGImageSourceThumbnailMaxPixelSize: max(width, height)] as CFDictionary
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return false }
        return thumb.width != width || thumb.height != height
    }

    /// An integer from an ImageIO property value (an NSNumber), or nil.
    static func intValue(_ value: Any) -> Int? { (value as? NSNumber)?.intValue }
}


// MARK: - PNG pixel stream

extension ImageMetadata {
    /// What `rebuildPNG` found: the kinds wrong with the file (empty means sound) and, when a
    /// rebuild was asked for and the file is sound, the rebuilt file.
    struct PNGRebuild {
        var kinds: [String]
        var bytes: Data?
    }

    /// The PNG pixel stream check and rebuild, Core side (the Portable scrubber stays
    /// Foundation-only and checks chunks, not their contents). A deflate stream can carry bits
    /// every decoder skips: bytes after the end of the stream, empty non-final blocks with free
    /// padding bits, and the padding after the last block. The rows carry more: each row's
    /// filter type is the encoder's free choice, and so is the straight colour of a pixel that is
    /// not opaque, beyond what its premultiplied value shows (all of it at alpha 0). Checking
    /// for each trick is a losing game, so the rows are inflated with zlib, every row is
    /// unfiltered back to its pixels, each pixel's colour is stored in its one canonical form for
    /// its alpha (`canonicalizeStraightColour`), each row is filtered again by a choice made
    /// from those pixels alone (`minimumSumFilter`), and the file is written out fresh. The
    /// output is a function of the canvas size and the decoded (premultiplied) pixels alone:
    /// nothing of the original deflate stream, filter choices, colour a decoder cannot show or
    /// chunk values reaches it.
    ///
    /// Known limit: the pixel values themselves are not compared with the canvas, so a raw
    /// encoder that changes visible pixels (low bits, say) is not caught here.
    ///
    /// The input must still be sound, and is refused otherwise:
    ///   - the chunks walk to IEND at the last byte, IHDR first, the IDAT chunks in one run;
    ///   - IHDR names the canvas size ("png:size") and the one layout this encoder writes:
    ///     8-bit RGBA (colour type 6), compression 0, filter 0, not interlaced ("png:layout");
    ///   - the inflated size, height * (1 + width * 4), is at most `maxInflatedBytes`
    ///     ("png:sizeCap");
    ///   - the IDAT payloads, joined, are a 2-byte zlib header (deflate, window at most 32K, no
    ///     preset dictionary, FCHECK correct), a raw deflate stream, and a 4-byte Adler-32;
    ///   - zlib inflates the deflate stream to its end (Z_STREAM_END) with no input left over, to
    ///     exactly the expected length, and the Adler-32 matches. zlib, not Apple's Compression
    ///     framework: Compression ignores a stored block's NLEN, which zlib (and libpng) refuse;
    ///   - every row starts with a filter byte 0 to 4.
    /// Any stream failure is "png:idat". Everything above that can be found without inflating
    /// is found first, and refuses the file before anything is allocated or inflated.
    ///
    /// Memory: inflating and deflating stream through fixed buffers of `rebuiltIDATSize` bytes,
    /// and a check alone allocates nothing more. A rebuild also holds four buffers of one row
    /// each (about 4 * (1 + width * 4) bytes) plus the rebuilt file. For a normal picture that
    /// is far below the pixel buffer; for a short, very wide one (one row as wide as the cap) it
    /// is several times the pixel buffer, which the caller's canvas of that size already exceeds.
    ///
    /// The rebuilt file is written from nothing but the canvas size and the pixels: the PNG
    /// signature, a fresh IHDR (the canvas size, 8-bit RGBA), a fixed sRGB chunk
    /// (`rebuiltSRGBIntent`), the rows each filtered by `minimumSumFilter` (a function of this
    /// row's and the row above's pixels only), deflated by zlib (level 6, 32K window) and split
    /// into IDATs of `rebuiltIDATSize` bytes, then an empty IEND. Every CRC is computed here.
    static func rebuildPNG(_ png: Data, width: Int, height: Int, rebuild: Bool = true) -> PNGRebuild {
        var result = png.withUnsafeBytes { readPNG($0, width: width, height: height, rebuild: rebuild) }
        result.kinds.sort()
        return result
    }

    /// The checks of `rebuildPNG` without the rebuild. Empty means sound.
    static func pngStreamViolations(_ png: Data, width: Int, height: Int) -> [String] {
        rebuildPNG(png, width: width, height: height, rebuild: false).kinds
    }

    /// The largest pixel stream this check will inflate (a 16384 x 16384 RGBA image). Bigger is
    /// "png:sizeCap", refused rather than read.
    static let maxInflatedBytes = 16384 * (1 + 16384 * 4)

    /// IDAT payload size in the rebuilt file.
    static let rebuiltIDATSize = 1 << 16

    /// The rendering intent of the rebuilt file's sRGB chunk: 0, perceptual, what ImageIO writes
    /// for the canvas. Written as a constant, never copied, so the intent cannot carry bits.
    static let rebuiltSRGBIntent: UInt8 = 0

    /// Bytes per pixel of the one layout `rebuildPNG` accepts (8-bit RGBA, colour type 6), which
    /// the inverse filters step back by.
    static let rgbaBytesPerPixel = 4

    /// One chunk's place in the file: type, payload offset and payload length.
    private struct Chunk { let type: String; let start: Int; let count: Int }

    private static func readPNG(_ b: UnsafeRawBufferPointer, width: Int, height: Int, rebuild: Bool) -> PNGRebuild {
        // Walk the chunks: IHDR first, one IDAT run, IEND at the last byte.
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard b.count >= 8, b[0..<8].elementsEqual(signature) else { return PNGRebuild(kinds: ["png:idat", "png:size"]) }
        var chunks: [Chunk] = [], i = 8, ended = false
        while !ended {
            guard b.count - i >= 12 else { break }
            let n = be32(b, i)
            guard n <= b.count - i - 12 else { break }
            let type = String(decoding: b[(i + 4)..<(i + 8)], as: UTF8.self)
            chunks.append(Chunk(type: type, start: i + 8, count: n))
            ended = type == "IEND"
            i += 12 + n
        }
        guard let ihdr = chunks.first, ihdr.type == "IHDR", ihdr.count == 13 else { return PNGRebuild(kinds: ["png:idat", "png:size"]) }
        let h = ihdr.start
        let pngWidth = be32(b, h), pngHeight = be32(b, h + 4)
        var kinds: [String] = []
        if pngWidth != width || pngHeight != height || pngWidth <= 0 || pngHeight <= 0 { kinds.append("png:size") }
        let idats = chunks.indices.filter { chunks[$0].type == "IDAT" }
        guard ended, i == b.count, let first = idats.first, idats.last! - first + 1 == idats.count else {
            return PNGRebuild(kinds: kinds + ["png:idat"])
        }

        // The one layout the encoder writes: 8-bit, colour type 6 (RGBA), compression method 0,
        // filter method 0, not interlaced. Every ImageIO output of the redrawn canvas has it.
        guard b[h + 8] == 8, b[h + 9] == 6, b[h + 10] == 0, b[h + 11] == 0, b[h + 12] == 0 else {
            return PNGRebuild(kinds: (kinds + ["png:layout"]).sorted())
        }
        guard pngWidth > 0, pngHeight > 0 else { return PNGRebuild(kinds: kinds) }

        // Expected inflated size: each row is a filter byte then width * 4 bytes.
        let (pixelBytes, o1) = pngWidth.multipliedReportingOverflow(by: 4)
        let rowBytes = 1 + pixelBytes
        let (expected, o2) = pngHeight.multipliedReportingOverflow(by: rowBytes)
        guard !o1, !o2, expected <= maxInflatedBytes else { return PNGRebuild(kinds: (kinds + ["png:sizeCap"]).sorted()) }
        // A file already known to be wrong (the wrong size) is refused here, before anything is
        // allocated or inflated: a tiny file can name a huge width.
        guard kinds.isEmpty else { return PNGRebuild(kinds: kinds) }

        // The joined IDAT payloads, as (offset, length) runs of the file, read without copying.
        let runs = idats.map { (chunks[$0].start, chunks[$0].count) }
        let total = runs.reduce(0) { $0 + $1.1 }
        guard total >= 6 else { return PNGRebuild(kinds: kinds + ["png:idat"]) }
        func streamByte(_ k: Int) -> UInt8 {
            var k = k
            for (start, count) in runs { if k < count { return b[start + k] }; k -= count }
            return 0   // not reached: k < total
        }

        // zlib header: CMF then FLG. Each guard is tested on its own (PNGStreamTests).
        let cmf = streamByte(0), flg = streamByte(1)
        guard cmf & 0x0F == 8,                               // CM: deflate
              cmf >> 4 <= 7,                                 // CINFO: window at most 32K
              flg & 0x20 == 0,                               // FDICT: no preset dictionary
              (Int(cmf) << 8 | Int(flg)) % 31 == 0 else {    // FCHECK
            return PNGRebuild(kinds: kinds + ["png:idat"])
        }
        let storedAdler = (total - 4..<total).reduce(UInt32(0)) { $0 << 8 | UInt32(streamByte($1)) }

        // The raw deflate body: stream offsets 2 ..< total - 4, as runs of the file.
        var body: [(Int, Int)] = []
        var offset = 0
        for (start, count) in runs {
            let lo = max(offset, 2), hi = min(offset + count, total - 4)
            if lo < hi { body.append((start + lo - offset, hi - lo)) }
            offset += count
        }

        // The window zlib inflates with is the one the header names. Clamped to 32K so the CINFO
        // guard above, not zlib's own init failure, is what refuses a bigger one.
        let windowBits = Int32(min(cmf >> 4, 7)) + 8
        guard let result = inflateAndRebuild(b, body: body, windowBits: windowBits, expected: expected,
                                             rowBytes: rowBytes, bytesPerPixel: rgbaBytesPerPixel, rebuild: rebuild),
              result.adler == storedAdler else {
            return PNGRebuild(kinds: kinds + ["png:idat"])
        }
        guard rebuild, let idatChunks = result.idat else { return PNGRebuild(kinds: kinds) }

        // The rebuilt file, written fresh: no byte of a chunk is copied from the input. IHDR is
        // the canvas size and the one layout checked above; sRGB is a constant; IEND is empty.
        var out = Data(signature)
        out.reserveCapacity(8 + 25 + 13 + idatChunks.count + 12)
        let header = be32Bytes(width) + be32Bytes(height) + [8, 6, 0, 0, 0]
        header.withUnsafeBytes { appendChunk(&out, type: "IHDR", $0) }
        [rebuiltSRGBIntent].withUnsafeBytes { appendChunk(&out, type: "sRGB", $0) }
        out.append(idatChunks)
        appendChunk(&out, type: "IEND", UnsafeRawBufferPointer(start: nil, count: 0))
        return PNGRebuild(kinds: kinds, bytes: out)
    }

    /// Inflates the raw deflate `body` (runs of `b`) with zlib, strictly: the stream must end
    /// (Z_STREAM_END) on the last body byte, and give exactly `expected` bytes whose rows start
    /// with a filter byte 0 to 4. Returns the Adler-32 of the output (as inflated) and, with
    /// `rebuild`, the rows re-encoded as complete IDAT chunks: each row unfiltered
    /// (`unfilterRow`), colour made canonical for its alpha (`canonicalizeStraightColour`),
    /// filtered again by `minimumSumFilter`
    /// (`filterRow`), deflated; nil
    /// on any failure. Output is handled `rebuiltIDATSize` bytes and one row at a time and never
    /// held whole.
    private static func inflateAndRebuild(_ b: UnsafeRawBufferPointer, body: [(Int, Int)], windowBits: Int32,
                                          expected: Int, rowBytes: Int, bytesPerPixel: Int,
                                          rebuild: Bool) -> (adler: UInt32, idat: Data?)? {
        // z_stream keeps a pointer to itself, so it lives at a fixed address.
        let inf = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        inf.initialize(to: z_stream())
        defer { inf.deallocate() }
        // Negative window bits: raw deflate, the zlib header and Adler-32 are checked here.
        guard inflateInit2_(inf, -windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(inf) }

        let def = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        def.initialize(to: z_stream())
        defer { def.deallocate() }
        if rebuild {
            guard deflateInit2_(def, 6, Z_DEFLATED, 15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                                Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        }
        defer { if rebuild { deflateEnd(def) } }

        // One row as inflated (filter byte, then pixels); the row above as the input filtered it
        // (unfiltered, colour as stored), and as the output filters it (unfiltered, colour made
        // canonical); zeros above the first row, as the PNG spec says. The row written out:
        // filter byte then filtered pixels. Fixed addresses: zlib reads `out`.
        // Only a rebuild uses them: a check alone allocates no row.
        let pixelBytes = rowBytes - 1
        let rowCapacity = rebuild ? rowBytes : 1, priorCapacity = rebuild ? max(pixelBytes, 1) : 1
        let row = UnsafeMutablePointer<UInt8>.allocate(capacity: rowCapacity)
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: rowCapacity)
        let prior = UnsafeMutablePointer<UInt8>.allocate(capacity: priorCapacity)
        let priorOut = UnsafeMutablePointer<UInt8>.allocate(capacity: priorCapacity)
        prior.initialize(repeating: 0, count: priorCapacity)
        priorOut.initialize(repeating: 0, count: priorCapacity)
        defer { row.deallocate(); out.deallocate(); prior.deallocate(); priorOut.deallocate() }
        var filled = 0

        let size = rebuiltIDATSize
        var inBuf = [UInt8](repeating: 0, count: size), outBuf = [UInt8](repeating: 0, count: size)
        var idat = Data()
        if rebuild { idat.reserveCapacity(b.count + b.count / 8 + 1024) }
        var produced = 0, nextRow = 0, adler = zlib.adler32(0, nil, 0)

        return inBuf.withUnsafeMutableBufferPointer { inflated -> (adler: UInt32, idat: Data?)? in
            outBuf.withUnsafeMutableBufferPointer { deflated -> (adler: UInt32, idat: Data?)? in
                let inflatedBase = inflated.baseAddress!, deflatedBase = deflated.baseAddress!

                // Deflates with `flush` until zlib has taken all its input (and, for Z_FINISH,
                // ended), writing a full IDAT each time the output buffer fills.
                func pump(_ flush: Int32) -> Bool {
                    while true {
                        let r = deflate(def, flush)
                        guard r == Z_OK || r == Z_STREAM_END || r == Z_BUF_ERROR else { return false }
                        if def.pointee.avail_out == 0 {
                            appendChunk(&idat, type: "IDAT", UnsafeRawBufferPointer(start: deflatedBase, count: size))
                            def.pointee.next_out = deflatedBase; def.pointee.avail_out = UInt32(size)
                            continue
                        }
                        // Room left in the output: Z_FINISH must have ended, anything else must
                        // have taken all its input. Otherwise zlib is stuck: refuse, never spin.
                        return flush == Z_FINISH ? r == Z_STREAM_END : def.pointee.avail_in == 0
                    }
                }

                // A whole row is in `row`: unfilter it, keep its pixels as the next row's prior,
                // store each pixel's colour in its canonical form for its alpha, filter it again
                // by a choice made from the pixels alone, and deflate that.
                func finishRow() -> Bool {
                    guard unfilterRow(row + 1, filter: row[0], prior: prior, count: pixelBytes, bytesPerPixel: bytesPerPixel) else {
                        return false
                    }
                    prior.update(from: row + 1, count: pixelBytes)   // as stored: what the next row was filtered against
                    canonicalizeStraightColour(row + 1, count: pixelBytes)
                    let filter = minimumSumFilter(row + 1, prior: priorOut, count: pixelBytes, bytesPerPixel: bytesPerPixel)
                    out[0] = filter
                    filterRow(row + 1, prior: priorOut, filter: filter, count: pixelBytes, bytesPerPixel: bytesPerPixel, into: out + 1)
                    priorOut.update(from: row + 1, count: pixelBytes)   // the row above, as a decoder of the output sees it
                    def.pointee.next_in = out; def.pointee.avail_in = UInt32(rowBytes)
                    return pump(Z_NO_FLUSH)
                }

                // Takes `n` freshly inflated bytes: length, filter bytes, Adler-32, then (with
                // `rebuild`) into `row`, one whole row at a time.
                func take(_ n: Int) -> Bool {
                    guard n > 0 else { return true }
                    guard n <= expected - produced else { return false }                 // too long
                    while nextRow < produced + n {                                       // filter bytes
                        guard inflatedBase[nextRow - produced] <= 4 else { return false }
                        nextRow += rowBytes
                    }
                    adler = zlib.adler32(adler, inflatedBase, UInt32(n))
                    produced += n
                    guard rebuild else { return true }
                    var k = 0
                    while k < n {
                        let m = min(n - k, rowBytes - filled)
                        (row + filled).update(from: inflatedBase + k, count: m)
                        filled += m; k += m
                        if filled == rowBytes {
                            guard finishRow() else { return false }
                            filled = 0
                        }
                    }
                    return true
                }

                if rebuild { def.pointee.next_out = deflatedBase; def.pointee.avail_out = UInt32(size) }
                var ended = false
                for (start, count) in body {
                    guard !ended else { return nil }       // input after the end of the stream
                    let base = UnsafeMutableRawPointer(mutating: b.baseAddress! + start).assumingMemoryBound(to: Bytef.self)
                    inf.pointee.next_in = base; inf.pointee.avail_in = UInt32(count)
                    repeat {
                        inf.pointee.next_out = inflatedBase; inf.pointee.avail_out = UInt32(size)
                        let r = inflate(inf, Z_NO_FLUSH)
                        let n = size - Int(inf.pointee.avail_out)
                        guard take(n) else { return nil }
                        if r == Z_STREAM_END { ended = true; break }
                        // Z_BUF_ERROR is "no progress possible": fine once the input is used up.
                        guard r == Z_OK || (r == Z_BUF_ERROR && inf.pointee.avail_in == 0) else { return nil }
                    } while inf.pointee.avail_in > 0 || inf.pointee.avail_out == 0
                    // The stream ends on the last byte before the Adler-32, never earlier.
                    if ended, inf.pointee.avail_in != 0 { return nil }
                }
                guard ended, produced == expected else { return nil }
                guard rebuild else { return (UInt32(truncatingIfNeeded: adler), nil) }
                def.pointee.next_in = nil; def.pointee.avail_in = 0
                guard pump(Z_FINISH) else { return nil }
                let rest = size - Int(def.pointee.avail_out)
                if rest > 0 { appendChunk(&idat, type: "IDAT", UnsafeRawBufferPointer(start: deflatedBase, count: rest)) }
                return (UInt32(truncatingIfNeeded: adler), idat)
            }
        }
    }

    /// Undoes one row's PNG filter in place (PNG spec, section 9.2). `row` holds the row's
    /// filtered bytes after its filter byte; `prior` the row above, already unfiltered. For byte
    /// x: a is the byte one pixel to the left (0 at the left edge), b the byte above, c the byte
    /// above and to the left. False for a filter type other than 0 to 4.
    static func unfilterRow(_ row: UnsafeMutablePointer<UInt8>, filter: UInt8, prior: UnsafePointer<UInt8>,
                            count: Int, bytesPerPixel bpp: Int) -> Bool {
        switch filter {
        case 0:   // None
            return true
        case 1:   // Sub: x + a
            for i in stride(from: bpp, to: count, by: 1) { row[i] &+= row[i - bpp] }
        case 2:   // Up: x + b
            for i in 0..<count { row[i] &+= prior[i] }
        case 3:   // Average: x + floor((a + b) / 2)
            for i in 0..<count {
                let a = i >= bpp ? Int(row[i - bpp]) : 0
                row[i] &+= UInt8((a + Int(prior[i])) >> 1)
            }
        case 4:   // Paeth: x + whichever of a, b, c is closest to a + b - c (ties: a, then b)
            for i in 0..<count {
                let a = i >= bpp ? Int(row[i - bpp]) : 0
                let b = Int(prior[i])
                let c = i >= bpp ? Int(prior[i - bpp]) : 0
                let p = a + b - c
                let pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                row[i] &+= UInt8(pa <= pb && pa <= pc ? a : (pb <= pc ? b : c))
            }
        default:
            return false
        }
        return true
    }

    /// The Paeth predictor (PNG spec, section 9.4): whichever of a (left), b (above) and c
    /// (above left) is closest to a + b - c, ties going to a, then b.
    static func paethPredictor(_ a: Int, _ b: Int, _ c: Int) -> Int {
        let p = a + b - c
        let pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
        return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
    }

    /// Filters one row of pixels with filter type `filter` (0 to 4) into `out` (PNG spec,
    /// section 9.2): each byte minus its prediction from a (left), b (above, `prior`) and c
    /// (above left), modulo 256. One plain loop per type: this runs for every byte of the
    /// picture, in debug builds too.
    static func filterRow(_ cur: UnsafePointer<UInt8>, prior: UnsafePointer<UInt8>, filter: UInt8, count: Int,
                          bytesPerPixel bpp: Int, into out: UnsafeMutablePointer<UInt8>) {
        switch filter {
        case 1:   // Sub: x - a
            for i in 0..<count { out[i] = cur[i] &- (i >= bpp ? cur[i - bpp] : 0) }
        case 2:   // Up: x - b
            for i in 0..<count { out[i] = cur[i] &- prior[i] }
        case 3:   // Average: x - floor((a + b) / 2)
            for i in 0..<count {
                let a = i >= bpp ? Int(cur[i - bpp]) : 0
                out[i] = cur[i] &- UInt8((a + Int(prior[i])) >> 1)
            }
        case 4:   // Paeth: x - paethPredictor(a, b, c)
            for i in 0..<count {
                let a = i >= bpp ? Int(cur[i - bpp]) : 0
                let c = i >= bpp ? Int(prior[i - bpp]) : 0
                out[i] = cur[i] &- UInt8(paethPredictor(a, Int(prior[i]), c))
            }
        default:  // None: x
            out.update(from: cur, count: count)
        }
    }

    /// The filter type for one row, chosen from its pixels and the row above's, nothing else:
    /// libpng's default heuristic, the type whose filtered bytes, each taken as a signed byte,
    /// have the smallest sum of absolute values. Ties go to the first in the order None, Sub,
    /// Up, Average, Paeth. Being a function of the pixels, the choice carries no information of
    /// its own, unlike the raw encoder's filter types, which were free. All five sums in one
    /// pass with no calls per byte; |Int8(v)| for a byte v is min(v, 256 - v).
    static func minimumSumFilter(_ cur: UnsafePointer<UInt8>, prior: UnsafePointer<UInt8>, count: Int,
                                 bytesPerPixel bpp: Int) -> UInt8 {
        var none = 0, sub = 0, up = 0, average = 0, paeth = 0
        for i in 0..<count {
            let x = Int(cur[i]), b = Int(prior[i])
            let a = i >= bpp ? Int(cur[i - bpp]) : 0
            let c = i >= bpp ? Int(prior[i - bpp]) : 0
            let p = a + b - c
            let pa = p > a ? p - a : a - p, pb = p > b ? p - b : b - p, pc = p > c ? p - c : c - p
            let predicted = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
            var v = x
            none += v < 128 ? v : 256 - v
            v = (x - a) & 0xFF
            sub += v < 128 ? v : 256 - v
            v = (x - b) & 0xFF
            up += v < 128 ? v : 256 - v
            v = (x - ((a + b) >> 1)) & 0xFF
            average += v < 128 ? v : 256 - v
            v = (x - predicted) & 0xFF
            paeth += v < 128 ? v : 256 - v
        }
        let sums = [none, sub, up, average, paeth]
        var best = 0
        for f in 1..<5 where sums[f] < sums[best] { best = f }
        return UInt8(best)
    }

    /// Stores every 8-bit RGBA pixel's colour in the one form its alpha allows. A PNG keeps
    /// straight colour c, and a decoder shows the premultiplied p = round(c * a / 255), so at any
    /// alpha below 255 several values of c show the same p, and the choice among them is free
    /// bytes (at alpha 0, all 256; at alpha 1, 128 per channel). Each channel becomes
    /// c' = round(p * 255 / a), halves rounded up (0 when a is 0), the same function ImageIO
    /// uses to write the premultiplied canvas, so its own output is unchanged and the decoded
    /// picture is too (both roundings measured exactly against ImageIO for every value:
    /// PNGStreamTests). Opaque pixels are already canonical and are skipped.
    static func canonicalizeStraightColour(_ pixels: UnsafeMutablePointer<UInt8>, count: Int) {
        for i in stride(from: 0, to: count - 3, by: 4) {
            let a = Int(pixels[i + 3])
            if a == 255 { continue }
            if a == 0 { pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; continue }
            for k in i..<(i + 3) {
                let p = (2 * Int(pixels[k]) * a + 255) / 510        // round(c * a / 255)
                pixels[k] = UInt8(min(255, (2 * p * 255 + a) / (2 * a)))   // round(p * 255 / a), halves up
            }
        }
    }

    /// Appends one PNG chunk: length, type, payload, CRC-32 (zlib's) over type and payload.
    private static func appendChunk(_ out: inout Data, type: String, _ payload: UnsafeRawBufferPointer) {
        let t = Array(type.utf8)
        var crc = t.withUnsafeBufferPointer { zlib.crc32(0, $0.baseAddress, UInt32($0.count)) }
        if let base = payload.baseAddress, payload.count > 0 {
            crc = zlib.crc32(crc, base.assumingMemoryBound(to: Bytef.self), UInt32(payload.count))
        }
        out.append(contentsOf: be32Bytes(payload.count) + t)
        if let base = payload.baseAddress, payload.count > 0 { out.append(base.assumingMemoryBound(to: UInt8.self), count: payload.count) }
        out.append(contentsOf: be32Bytes(Int(crc)))
    }

    private static func be32Bytes(_ v: Int) -> [UInt8] {
        [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
    }

    /// A big-endian 32-bit value at `offset`.
    static func be32<C: RandomAccessCollection>(_ b: C, _ offset: Int) -> Int where C.Element == UInt8, C.Index == Int {
        Int(b[offset]) << 24 | Int(b[offset + 1]) << 16 | Int(b[offset + 2]) << 8 | Int(b[offset + 3])
    }
}


// MARK: - JPEG frame size

extension ImageMetadata {
    /// A walk of a JPEG's segments from SOI to the first SOF0 (baseline) or SOF2 (progressive)
    /// frame header. `frame` is the width and height that header names, or nil when the walk
    /// meets anything else first (another SOFn, SOS, EOI, a second SOI, broken structure).
    /// `markers` are the segments walked before the frame header (or before the walk stopped),
    /// in order. A frame header is FF Cn, a 2-byte length, the sample precision, then the height
    /// and the width as big-endian 16-bit numbers. Only called on bytes the Portable JPEG checker
    /// has already walked; the exit counts a nil frame as a mismatch, so it fails closed.
    static func jpegHeader(_ b: [UInt8]) -> (frame: (width: Int, height: Int)?, markers: [UInt8]) {
        var markers: [UInt8] = []
        guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { return (nil, markers) }
        var i = 2
        while i + 1 < b.count {
            guard b[i] == 0xFF else { return (nil, markers) }
            var m = i + 1
            while m < b.count && b[m] == 0xFF { m += 1 }    // fill bytes, one at a time
            guard m + 2 < b.count else { return (nil, markers) }
            let marker = b[m]
            let length = Int(b[m + 1]) << 8 | Int(b[m + 2])
            if marker == 0xC0 || marker == 0xC2 {
                // m + 3 is the precision byte; height at m + 4 and m + 5, width at m + 6 and m + 7.
                guard length >= 7, m + 7 < b.count else { return (nil, markers) }
                let height = Int(b[m + 4]) << 8 | Int(b[m + 5])
                let width = Int(b[m + 6]) << 8 | Int(b[m + 7])
                return ((width, height), markers)
            }
            // Only segments with a length field may come before the frame header.
            guard (0xE0...0xEF).contains(marker) || [0xDB, 0xC4, 0xDD, 0xFE].contains(marker), length >= 2 else {
                return (nil, markers)
            }
            markers.append(marker)
            i = m + 1 + length
        }
        return (nil, markers)
    }

    /// The frame size from `jpegHeader`, or nil.
    static func jpegFrameSize(_ b: [UInt8]) -> (width: Int, height: Int)? { jpegHeader(b).frame }
}
