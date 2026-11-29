// macOS only: the report header shells out to git, and Process does not exist on iOS.
#if os(macOS)
// Swift. Measurement only, no Sources changes: compares what `ImageLoader.load(path:)` returns
// with the thumbnail-with-transform decode the mask loader used before CHE-65, for the same file
// across all 8 EXIF orientations in PNG, JPEG and HEIC. A later task folds the two decode paths
// into one and needs to know whether they already agree pixel for pixel.
//
// The fixtures are synthetic and built in code: a 64x48 picture with a red block top-left, a
// green block top-right and a blue gradient along the bottom. For each orientation the stored
// pixels are pre-transformed so the displayed (upright) picture is the same every time; the
// file still carries the EXIF orientation tag, so a loader that ignores it lands on a
// different picture and the top-left-red check catches that.
//
// The test is skipped unless CHEAPSHOT_MEASURE_OUT is set to a report path. With it set, the
// test measures, writes the report there and asserts basic sanity.
import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CheapshotCore

final class LoaderDiffMeasurementTests: XCTestCase {
    static let uprightWidth = 64
    static let uprightHeight = 48

    // The formats named by the task, each as one series of 8 orientations. JPEG runs twice:
    // quality 0.95, and quality 0.7, closer to typical camera and phone JPEGs, which usually
    // carry 4:2:0 chroma. `quality` is nil for formats that take no lossy quality option.
    // HEIC encoding can be unavailable on some Macs, so a failure to create or finalize that
    // destination is recorded, not fatal.
    static let formats: [(name: String, type: UTType, quality: Double?)] = [
        ("PNG", .png, nil),
        ("JPEG q0.95", .jpeg, 0.95),
        ("JPEG q0.7", .jpeg, 0.7),
        ("HEIC", .heic, nil),
    ]

    /// Series names whose fixtures must always encode: PNG and JPEG ship with ImageIO everywhere.
    static let requiredFormats: Set<String> = ["PNG", "JPEG q0.95", "JPEG q0.7"]

    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-loaderdiff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    // MARK: - Fixture

    /// The upright picture every file should display: red block top-left, green block top-right,
    /// blue gradient along the bottom. Built in a bottom-left CoreGraphics context, so the
    /// top-left coordinates below are converted before filling.
    func uprightImage(grey: Bool = false) throws -> CGImage {
        let w = Self.uprightWidth, h = Self.uprightHeight
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.interpolationQuality = .none

        // Helper: fill a rectangle given in top-left image coordinates.
        func fillTopLeft(x: Int, y: Int, width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) {
            ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
            ctx.fill(CGRect(x: x, y: h - (y + height), width: width, height: height))
        }
        // Greyscale control: same layout, no chroma.
        func fillTopLeftGrey(x: Int, y: Int, width: Int, height: Int, gray: CGFloat) {
            ctx.setFillColor(CGColor(gray: gray, alpha: 1))
            ctx.fill(CGRect(x: x, y: h - (y + height), width: width, height: height))
        }

        // White background first, so the gradient and blocks sit on a known base.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Red block, top-left: x 0..16, y 0..12 (grey control: 0.1).
        if grey { fillTopLeftGrey(x: 0, y: 0, width: 16, height: 12, gray: 0.1) }
        else { fillTopLeft(x: 0, y: 0, width: 16, height: 12, red: 1, green: 0, blue: 0) }
        // Green block, top-right: x 48..64, y 0..12 (grey control: 0.5).
        if grey { fillTopLeftGrey(x: 48, y: 0, width: 16, height: 12, gray: 0.5) }
        else { fillTopLeft(x: 48, y: 0, width: 16, height: 12, red: 0, green: 1, blue: 0) }
        // Blue gradient along the bottom third: x 0..64, y 30..48, increasing left to right.
        for x in 0..<w {
            let level = CGFloat(64 + x * 3) / 255.0
            if grey { fillTopLeftGrey(x: x, y: 30, width: 1, height: 18, gray: level) }
            else { fillTopLeft(x: x, y: 30, width: 1, height: 18, red: 0, green: 0, blue: level) }
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// The same forward transforms `ImageLoader.upright` uses, with `storedW` and `storedH`
    /// being the file's stored pixel dimensions.
    static func forwardTransform(_ o: Int, storedW w: Int, storedH h: Int) -> CGAffineTransform {
        let W = CGFloat(w), H = CGFloat(h)
        switch o {
        case 2: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)
        case 3: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H)
        case 4: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)
        case 5: return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: H, ty: W)
        case 6: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: W)
        case 7: return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: H, ty: 0)
        default: return .identity
        }
    }

    /// The pixels to store for orientation `o`: the upright picture run through the inverse of
    /// the forward transform, so decoding with the orientation applied gives `uprightImage`.
    /// Orientations 5 to 8 turn a quarter, so the stored size is swapped.
    func storedImage(orientation o: Int, grey: Bool = false) throws -> CGImage {
        let upright = try uprightImage(grey: grey)
        guard o != 1 else { return upright }

        let W = upright.width, H = upright.height
        let (sw, sh) = o >= 5 ? (H, W) : (W, H)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.interpolationQuality = .none
        let t = Self.forwardTransform(o, storedW: sw, storedH: sh)
        ctx.concatenate(t.inverted())
        ctx.draw(upright, in: CGRect(x: 0, y: 0, width: W, height: H))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Writes one fixture and returns its URL, or nil when the encoder is unavailable or fails.
    /// `quality`, when given, is the lossy compression quality (JPEG only here); it is also
    /// put in the file name so the two JPEG series do not overwrite each other.
    func writeFixture(_ type: UTType, orientation o: Int, grey: Bool = false, quality: Double? = nil) throws -> URL? {
        let ext = type.preferredFilenameExtension ?? "img"
        let q = quality.map { "q\($0)-" } ?? ""
        let url = tmp.appendingPathComponent("\(grey ? "grey-" : "")\(q)o\(o).\(ext)")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var opts: [CFString: Any] = [kCGImagePropertyOrientation: o]
        if let quality { opts[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, try storedImage(orientation: o, grey: grey), opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return url
    }

    // MARK: - Pixel reads

    /// Draws an image into a fresh RGBA8 buffer. The buffer's first row is the image's top row,
    /// so a sample at (x, y) below uses top-left image coordinates.
    func rgba(_ image: CGImage) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        // CGContext keeps the pointer past init, so create and draw inside one access to buf.
        try buf.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                              bytesPerRow: image.width * 4,
                                              space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buf
    }

    /// True when the pixel well inside the top-left block reads red. JPEG and HEIC compression
    /// can soften the edges, so the sample sits at (8, 6), the middle of the 16x12 block.
    func topLeftIsRed(_ image: CGImage) throws -> Bool {
        guard image.width > 8, image.height > 6 else { return false }
        let px = try rgba(image)
        let i = (6 * image.width + 8) * 4
        let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
        return r >= 150 && r > g + 60 && r > b + 60
    }

    /// Largest and mean absolute difference over every RGBA8 sample. Alpha is included; it is
    /// opaque in both decodes, so it adds zeros to the mean but no maximum.
    func pixelDiff(_ a: [UInt8], _ b: [UInt8]) -> (max: Int, mean: Double) {
        let n = min(a.count, b.count)
        guard n > 0 else { return (0, 0) }
        var maxD = 0
        var sum = 0
        for i in 0..<n {
            let d = abs(Int(a[i]) - Int(b[i]))
            if d > maxD { maxD = d }
            sum += d
        }
        return (maxD, Double(sum) / Double(n))
    }

    /// The decode `Masker.loadPixels(path:)` used on main at d8e1399 (Masker.swift lines 59 to 97),
    /// copied so this measurement does not depend on Masker: CHE-65 removes that loader. Returns
    /// nil where the original threw.
    func thumbnailDecode(path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        // Upright: the plain decode, the same call ImageLoader makes.
        guard orientation != 1 else { return CGImageSourceCreateImageAtIndex(src, 0, nil) }
        guard (2...8).contains(orientation) else { return nil }
        let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard w > 0, h > 0 else { return nil }
        // Rotated or mirrored: a full-size "thumbnail" with the orientation applied.
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let (ew, eh) = orientation >= 5 ? (h, w) : (w, h)
        guard image.width == ew, image.height == eh else { return nil }
        return image
    }

    // MARK: - Measurement

    struct Row {
        var format: String
        var orientation: Int
        var loaderSize: String
        var thumbSize: String
        var loaderUprightSize: String
        var thumbUprightSize: String
        var loaderRed: String
        var thumbRed: String
        var maxDiff: String
        var meanDiff: String
        var maxDiffValue: Int?
        var note: String
    }

    func testLoaderDiffMeasurement() throws {
        guard let out = ProcessInfo.processInfo.environment["CHEAPSHOT_MEASURE_OUT"], !out.isEmpty else {
            throw XCTSkip("measurement only: set CHEAPSHOT_MEASURE_OUT=<report path> to run it and write the report")
        }
        var rows: [Row] = []
        var pngJpegBothDecodes = true

        for format in Self.formats {
            for o in 1...8 {
                guard let url = try writeFixture(format.type, orientation: o, quality: format.quality) else {
                    rows.append(Row(format: format.name, orientation: o,
                                    loaderSize: "-", thumbSize: "-",
                                    loaderUprightSize: "-", thumbUprightSize: "-",
                                    loaderRed: "-", thumbRed: "-",
                                    maxDiff: "-", meanDiff: "-", maxDiffValue: nil,
                                    note: "\(format.name) encode unavailable"))
                    continue
                }

                let loader = ImageLoader.load(path: url.path)
                let thumb = thumbnailDecode(path: url.path)

                if Self.requiredFormats.contains(format.name) && (loader == nil || thumb == nil) {
                    pngJpegBothDecodes = false
                }

                let loaderSize = loader.map { "\($0.width)x\($0.height)" } ?? "nil"
                let thumbSize = thumb.map { "\($0.width)x\($0.height)" } ?? "nil"
                // Size only: "yes" means the decode came out 64x48, the upright size. Pixels
                // are not compared with the upright reference here.
                let loaderMatches = loader.map {
                    $0.width == Self.uprightWidth && $0.height == Self.uprightHeight ? "yes" : "no"
                } ?? "-"
                let thumbMatches = thumb.map {
                    $0.width == Self.uprightWidth && $0.height == Self.uprightHeight ? "yes" : "no"
                } ?? "-"
                let loaderRed = loader.flatMap { try? topLeftIsRed($0) }.map { $0 ? "yes" : "no" } ?? "-"
                let thumbRed = thumb.flatMap { try? topLeftIsRed($0) }.map { $0 ? "yes" : "no" } ?? "-"

                var maxDiff = "n/a"
                var meanDiff = "n/a"
                var maxDiffValue: Int? = nil
                if let l = loader, let m = thumb {
                    if l.width == m.width && l.height == m.height {
                        let d = pixelDiff(try rgba(l), try rgba(m))
                        maxDiff = "\(d.max)"
                        meanDiff = String(format: "%.2f", d.mean)
                        maxDiffValue = d.max
                    } else {
                        maxDiff = "size differs"
                        meanDiff = "size differs"
                    }
                }

                rows.append(Row(format: format.name, orientation: o,
                                loaderSize: loaderSize, thumbSize: thumbSize,
                                loaderUprightSize: loaderMatches, thumbUprightSize: thumbMatches,
                                loaderRed: loaderRed, thumbRed: thumbRed,
                                maxDiff: maxDiff, meanDiff: meanDiff, maxDiffValue: maxDiffValue,
                                note: ""))
            }
        }

        // Greyscale HEIC control (an inference aid): the same layout with no chroma, so a
        // difference that survives here would be luma, not chroma.
        for o in 1...8 {
            guard let url = try writeFixture(.heic, orientation: o, grey: true) else {
                rows.append(Row(format: "HEIC grey", orientation: o,
                                loaderSize: "-", thumbSize: "-",
                                loaderUprightSize: "-", thumbUprightSize: "-",
                                loaderRed: "n/a", thumbRed: "n/a",
                                maxDiff: "-", meanDiff: "-", maxDiffValue: nil,
                                note: "HEIC encode unavailable"))
                continue
            }
            let loader = ImageLoader.load(path: url.path)
            let thumb = thumbnailDecode(path: url.path)
            let sizeOK: (CGImage) -> String = {
                $0.width == Self.uprightWidth && $0.height == Self.uprightHeight ? "yes" : "no"
            }
            var maxDiff = "n/a"
            var meanDiff = "n/a"
            var maxDiffValue: Int? = nil
            if let l = loader, let m = thumb {
                if l.width == m.width && l.height == m.height {
                    let d = pixelDiff(try rgba(l), try rgba(m))
                    maxDiff = "\(d.max)"
                    meanDiff = String(format: "%.2f", d.mean)
                    maxDiffValue = d.max
                } else {
                    maxDiff = "size differs"
                    meanDiff = "size differs"
                }
            }
            rows.append(Row(format: "HEIC grey", orientation: o,
                            loaderSize: loader.map { "\($0.width)x\($0.height)" } ?? "nil",
                            thumbSize: thumb.map { "\($0.width)x\($0.height)" } ?? "nil",
                            loaderUprightSize: loader.map(sizeOK) ?? "-",
                            thumbUprightSize: thumb.map(sizeOK) ?? "-",
                            loaderRed: "n/a", thumbRed: "n/a",
                            maxDiff: maxDiff, meanDiff: meanDiff, maxDiffValue: maxDiffValue,
                            note: "grey control"))
        }

        // The report is built before the sanity assertions, so a failed assertion still
        // leaves the measurement on disk when the environment variable is set.
        let markdown = reportMarkdown(rows: rows)
        try writeReport(markdown, to: URL(fileURLWithPath: out))

        // Every PNG and JPEG fixture must have been written; without this a failed encode would
        // leave a "-" row and pass the decode check below unnoticed. HEIC may be missing.
        let requiredMissing = rows.filter {
            Self.requiredFormats.contains($0.format) && $0.note.hasSuffix("encode unavailable")
        }
        XCTAssertTrue(requiredMissing.isEmpty, "PNG and JPEG fixtures failed to encode: \(requiredMissing.map { "\($0.format) o\($0.orientation)" })")
        XCTAssertTrue(pngJpegBothDecodes, "both decode paths must return an image for every PNG and JPEG fixture")
    }

    // MARK: - Report

    /// The short commit hash if git answers quickly, else "see branch". The test source path is
    /// used to find the worktree root, since the test process may run from the build directory.
    static func gitCommit() -> String {
        var source = URL(fileURLWithPath: #filePath)
        if !source.path.hasPrefix("/") {
            source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(#filePath)
        }
        var root = source
        for _ in 0..<3 { root.deleteLastPathComponent() }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["rev-parse", "--short", "HEAD"]
        p.currentDirectoryURL = root
        p.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return "see branch"
        }
        guard p.terminationStatus == 0 else { return "see branch" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let hash = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return hash.isEmpty ? "see branch" : hash
    }

    /// The max channel difference for one series and orientation, nil when that row was not
    /// compared pixel for pixel (encode unavailable, a nil decode, or sizes that differed).
    static func maxDiff(_ rows: [Row], _ format: String, _ o: Int) -> Int? {
        rows.first { $0.format == format && $0.orientation == o }?.maxDiffValue
    }

    /// "PNG" stays as is; "JPEG q0.95" reads "JPEG at quality 0.95" in prose.
    static func seriesLabel(_ name: String) -> String {
        name.hasPrefix("JPEG q") ? "JPEG at quality \(name.dropFirst("JPEG q".count))" : name
    }

    func reportMarkdown(rows: [Row]) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let cpus = ProcessInfo.processInfo.activeProcessorCount
        let commit = Self.gitCommit()

        let rotatedHEICMax = rows.filter { $0.format == "HEIC" && $0.orientation >= 2 }
            .compactMap { $0.maxDiffValue }.max()
        let allMax = rows.compactMap { $0.maxDiffValue }.max()
        let anySizeDiff = rows.contains { $0.maxDiff == "size differs" }
        let heicAvailable = rows.contains { $0.format == "HEIC" && $0.note.isEmpty }
        let heicOneZero = Self.maxDiff(rows, "HEIC", 1) == 0

        // Count only the files that were actually written (an encode that failed leaves a "-" row).
        let written = rows.filter { !$0.note.hasSuffix("encode unavailable") }
        let writtenGrey = written.filter { $0.format == "HEIC grey" }.count
        var reading = "The two decode paths were run over the same \(written.count) files, \(writtenGrey) of them a greyscale HEIC control. "
        if let a = allMax {
            if a == 0 {
                reading += "Every pair that could be compared returned identical RGBA8 pixels. "
            } else {
                reading += "Across every comparable row the largest per-channel difference was \(a). "
            }
        } else {
            reading += "No pair could be compared pixel for pixel. "
        }

        // One sentence per PNG and JPEG series, built from its rows, so each series' result
        // (and the quality it was measured at) is stated on its own.
        // Three-way result per series: every orientation compared and all 0 (exact), at least
        // one measured difference above 0 (differs), or not every orientation could be
        // compared and none of those compared differed (incomplete).
        enum SeriesResult { case exact, differs, incomplete }
        var seriesResult: [String: SeriesResult] = [:]
        for name in Self.formats.map(\.name) where Self.requiredFormats.contains(name) {
            let series = rows.filter { $0.format == name }
            let compared = series.compactMap { $0.maxDiffValue }
            let label = Self.seriesLabel(name)
            let allZero = !compared.isEmpty && compared.allSatisfy { $0 == 0 }
            if compared.contains(where: { $0 > 0 }) {
                seriesResult[name] = .differs
            } else if allZero && compared.count == series.count {
                seriesResult[name] = .exact
            } else {
                seriesResult[name] = .incomplete
            }
            if compared.isEmpty {
                reading += "\(label): no pair could be compared. "
            } else if allZero && compared.count == series.count {
                reading += "\(label) agreed exactly in all \(series.count) orientations. "
            } else if allZero {
                reading += "\(label) agreed exactly in the \(compared.count) orientations that could be compared. "
            } else {
                let differing = series.filter { ($0.maxDiffValue ?? 0) > 0 }.map { "\($0.orientation)" }
                reading += "\(label) did not agree in every orientation: orientations \(differing.joined(separator: ", ")) differed, with a largest max channel difference of \(compared.max() ?? 0). "
            }
        }
        if heicOneZero {
            reading += "HEIC orientation 1 also agreed exactly. "
        }
        if anySizeDiff {
            reading += "At least one pair returned different pixel sizes, so its pixels were not compared. "
        }
        if !heicAvailable {
            reading += "HEIC encoding was unavailable on this Mac, so the note's 141-per-channel claim could not be tested here. "
        } else if let h = rotatedHEICMax {
            if h > 141 {
                reading += "On rotated HEIC the largest max channel difference was \(h), so the note's claim of up to 141 per channel understates the difference on this Mac. "
            } else if h == 141 {
                reading += "On rotated HEIC the largest max channel difference was 141, which reproduces the note's claim exactly. "
            } else if h == 0 {
                reading += "On rotated HEIC the two decode paths agreed exactly, so the note's claim of up to 141 per channel does not hold on this Mac. "
            } else {
                reading += "On rotated HEIC the largest max channel difference was \(h), so the note's 141-per-channel figure is not reproduced as an observed maximum on this Mac. "
            }
        } else {
            reading += "Rotated HEIC files decoded but could not be compared pixel for pixel (a decode path returned no image or the sizes differed), so the 141 claim could not be tested. "
        }
        reading += "The table records sizes, whether each decode came out at the upright size, the top-left-red check and the per-channel difference for each file."

        var md = "# Loader diff measurement, 2026-11\n\n"
        md += "- macOS: \(os)\n"
        md += "- CPU count (active processors): \(cpus)\n"
        md += "- Git commit (HEAD when measured): \(commit)\n"
        md += "- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/loader-diff-2026-11.md swift test --filter LoaderDiffMeasurementTests\n"
        md += "- Compared: `ImageLoader.load(path:)` against the thumbnail-with-transform decode the mask loader used before CHE-65.\n"
        md += "- Test: Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift\n"
        md += "- Fixture: 64x48 synthetic picture, red block top-left, green block top-right, blue gradient along the bottom. Stored pixels are pre-transformed so every file displays the same upright picture.\n"
        md += "- Formats: PNG, JPEG at quality 0.95, JPEG at quality 0.7, HEIC, plus a greyscale HEIC control. EXIF orientations 1 to 8. The JPEG encoder's chroma subsampling is not recorded.\n"
        md += "- The upright size columns compare width and height with 64x48 only. Neither decode is compared pixel for pixel with the upright reference; the diff columns compare the two decodes with each other.\n\n"
        md += "## Table\n\n"
        md += "| Format | EXIF | ImageLoader size | thumbnail path size | ImageLoader upright size | thumbnail path upright size | ImageLoader top-left red | thumbnail path top-left red | max abs channel diff | mean abs channel diff | Note |\n"
        md += "|---|---|---|---|---|---|---|---|---|---|---|\n"
        for r in rows {
            md += "| \(r.format) | \(r.orientation) | \(r.loaderSize) | \(r.thumbSize) | \(r.loaderUprightSize) | \(r.thumbUprightSize) | \(r.loaderRed) | \(r.thumbRed) | \(r.maxDiff) | \(r.meanDiff) | \(r.note) |\n"
        }
        md += "\n## Reading\n\n"
        md += reading + "\n"

        // Explanation: printed only when every claim in it is checked against this run's rows.
        // The claims: HEIC orientations 1 and 5 give 0; 2, 4, 6 and 8 are all above 0 and all
        // below both 3 and 7; every greyscale control row gives 0.
        let heic: (Int) -> Int? = { Self.maxDiff(rows, "HEIC", $0) }
        let oneAxis = [2, 4, 6, 8].compactMap(heic)
        let bothAxes = [3, 7].compactMap(heic)
        let orderingHolds = heic(1) == 0 && heic(5) == 0
            && oneAxis.count == 4 && bothAxes.count == 2
            && (oneAxis.min() ?? 0) > 0
            && (bothAxes.min() ?? 0) > (oneAxis.max() ?? Int.max)
        let greyRows = rows.filter { $0.format == "HEIC grey" }
        let greyAllZero = greyRows.count == 8 && greyRows.allSatisfy { $0.maxDiffValue == 0 }
        if orderingHolds && greyAllZero,
           let oneMin = oneAxis.min(), let oneMax = oneAxis.max(),
           let bothMin = bothAxes.min(), let bothMax = bothAxes.max() {
            let oneRange = oneMin == oneMax ? "\(oneMin)" : "\(oneMin) to \(oneMax)"
            let bothRange = bothMin == bothMax ? "\(bothMin)" : "\(bothMin) to \(bothMax)"
            md += "\n## Explanation (an inference from this table, not from decoder source)\n\n"
            md += "Orientation 1 is equal by construction: for an upright file the thumbnail path makes the same plain decode. "
            md += "On rotated HEIC the difference follows the number of reversed axes: none (orientations 1 and 5) gives 0, one (2, 4, 6, 8) gives \(oneRange), both (3 and 7) gives \(bothRange), above every one-axis value. "
            md += "Orientation 5 is a transpose: it swaps the axes and reverses neither. "
            md += "The greyscale control agrees exactly in all 8 orientations, so the difference is in chroma, not luma. "
            md += "Reading: the thumbnail path appears to apply the orientation before chroma upsampling and the full decode after it; the two orders agree for a transpose and not for a mirror or a half turn, because 4:2:0 chroma sample positions are not mirror-symmetric. "
            md += "Luma is the same on both paths, so text shape is the same. "
            md += "The earlier note's 141 per channel looks like a fixture-dependent figure (the contrast at a colour edge), not a bound; the largest rotated HEIC difference in this run is \(bothMax).\n"
            // How the JPEG series line up with that reading, from their own rows.
            let jpeg = ["JPEG q0.95", "JPEG q0.7"]
            let jpegResults = jpeg.map { seriesResult[$0] }
            if jpegResults.allSatisfy({ $0 == .exact }) {
                md += "\nBoth JPEG series agreed exactly in every orientation, including quality 0.7, so in this run the chroma-order difference shows up only in HEIC. This run does not record which chroma subsampling the JPEG encoder used at either quality.\n"
            } else if jpegResults.contains(where: { $0 == .differs }) {
                // Only a measured difference above 0 supports "not specific to HEIC".
                md += "\nAt least one JPEG series did not agree in every orientation (see the Reading above), so in this run the difference is not specific to HEIC.\n"
            } else {
                // No measured difference, but some JPEG rows could not be compared.
                let incomplete = jpeg.filter { seriesResult[$0] == .incomplete }.map(Self.seriesLabel)
                md += "\n\(incomplete.joined(separator: " and ")) could not be fully compared in this run (see the Reading above), so this run does not say whether the difference is specific to HEIC.\n"
            }
        } else {
            md += "\nThe pattern the explanation relies on (HEIC orientations 1 and 5 at 0, orientations 2, 4, 6 and 8 above 0 and below both 3 and 7, every greyscale control row at 0) did not reproduce in this run, so none is offered.\n"
        }
        md += "\nMean differences are over RGBA8 samples, alpha included; alpha is opaque in both decodes.\n"
        return md
    }

    func writeReport(_ markdown: String, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try markdown.write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif
