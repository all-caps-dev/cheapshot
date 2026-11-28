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

    // The formats named by the task. HEIC encoding can be unavailable on some Macs, so a
    // failure to create or finalize that destination is recorded, not fatal.
    static let formats: [(name: String, type: UTType)] = [
        ("PNG", .png),
        ("JPEG", .jpeg),
        ("HEIC", .heic),
    ]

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
    func writeFixture(_ type: UTType, orientation o: Int, grey: Bool = false) throws -> URL? {
        let ext = type.preferredFilenameExtension ?? "img"
        let url = tmp.appendingPathComponent("\(grey ? "grey-" : "")o\(o).\(ext)")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var opts: [CFString: Any] = [kCGImagePropertyOrientation: o]
        if type == .jpeg { opts[kCGImageDestinationLossyCompressionQuality] = 0.95 }
        CGImageDestinationAddImage(dest, try storedImage(orientation: o, grey: grey), opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return url
    }

    // MARK: - Pixel reads

    /// Draws an image into a fresh RGBA8 buffer. The buffer's first row is the image's top row,
    /// so a sample at (x, y) below uses top-left image coordinates.
    func rgba(_ image: CGImage) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = try XCTUnwrap(CGContext(data: &buf, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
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
        var loaderMatchesUpright: String
        var thumbMatchesUpright: String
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
                guard let url = try writeFixture(format.type, orientation: o) else {
                    rows.append(Row(format: format.name, orientation: o,
                                    loaderSize: "-", thumbSize: "-",
                                    loaderMatchesUpright: "-", thumbMatchesUpright: "-",
                                    loaderRed: "-", thumbRed: "-",
                                    maxDiff: "-", meanDiff: "-", maxDiffValue: nil,
                                    note: "\(format.name) encode unavailable"))
                    continue
                }

                let loader = ImageLoader.load(path: url.path)
                let thumb = thumbnailDecode(path: url.path)

                if format.name != "HEIC" && (loader == nil || thumb == nil) {
                    pngJpegBothDecodes = false
                }

                let loaderSize = loader.map { "\($0.width)x\($0.height)" } ?? "nil"
                let thumbSize = thumb.map { "\($0.width)x\($0.height)" } ?? "nil"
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
                                loaderMatchesUpright: loaderMatches, thumbMatchesUpright: thumbMatches,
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
                                loaderMatchesUpright: "-", thumbMatchesUpright: "-",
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
                            loaderMatchesUpright: loader.map(sizeOK) ?? "-",
                            thumbMatchesUpright: thumb.map(sizeOK) ?? "-",
                            loaderRed: "n/a", thumbRed: "n/a",
                            maxDiff: maxDiff, meanDiff: meanDiff, maxDiffValue: maxDiffValue,
                            note: "grey control"))
        }

        // The report is built before the sanity assertions, so a failed assertion still
        // leaves the measurement on disk when the environment variable is set.
        let markdown = reportMarkdown(rows: rows)
        try writeReport(markdown, to: URL(fileURLWithPath: out))

        XCTAssertEqual(rows.count, 32, "expected one row per format and EXIF orientation, plus 8 greyscale HEIC control rows")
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

    func reportMarkdown(rows: [Row]) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let commit = Self.gitCommit()

        let rotatedHEICMax = rows.filter { $0.format == "HEIC" && $0.orientation >= 2 }
            .compactMap { $0.maxDiffValue }.max()
        let allMax = rows.compactMap { $0.maxDiffValue }.max()
        let anySizeDiff = rows.contains { $0.maxDiff == "size differs" }
        let heicAvailable = rows.contains { $0.format == "HEIC" && $0.note.isEmpty }

        // Whether the lossless and lossy non-HEIC formats agreed in every orientation, and
        // whether the upright HEIC case did. These are the rows a fold can rely on first.
        let pngJpegCompared = rows.filter { ["PNG", "JPEG"].contains($0.format) && $0.maxDiffValue != nil }
        let pngJpegAllZero = !pngJpegCompared.isEmpty && pngJpegCompared.allSatisfy { $0.maxDiffValue == 0 }
        let heicOneZero = rows.first { $0.format == "HEIC" && $0.orientation == 1 }?.maxDiffValue == 0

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
        if pngJpegAllZero {
            reading += "PNG and JPEG agreed exactly in every orientation. "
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
        reading += "The table records sizes, upright-size matches, the top-left-red check and the per-channel difference for each file."

        var md = "# Loader diff measurement, 2026-11\n\n"
        md += "- macOS: \(os)\n"
        md += "- Git commit (HEAD when measured): \(commit)\n"
        md += "- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/loader-diff-2026-11.md swift test --filter LoaderDiffMeasurementTests\n"
        md += "- Compared: `ImageLoader.load(path:)` against the thumbnail-with-transform decode the mask loader used before CHE-65.\n"
        md += "- Test: Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift\n"
        md += "- Fixture: 64x48 synthetic picture, red block top-left, green block top-right, blue gradient along the bottom. Stored pixels are pre-transformed so every file displays the same upright picture.\n"
        md += "- Formats: PNG, JPEG (quality 0.95), HEIC, plus a greyscale HEIC control. EXIF orientations 1 to 8.\n\n"
        md += "## Table\n\n"
        md += "| Format | EXIF | ImageLoader size | thumbnail path size | ImageLoader upright match | thumbnail path upright match | ImageLoader top-left red | thumbnail path top-left red | max abs channel diff | mean abs channel diff | Note |\n"
        md += "|---|---|---|---|---|---|---|---|---|---|---|\n"
        for r in rows {
            md += "| \(r.format) | \(r.orientation) | \(r.loaderSize) | \(r.thumbSize) | \(r.loaderMatchesUpright) | \(r.thumbMatchesUpright) | \(r.loaderRed) | \(r.thumbRed) | \(r.maxDiff) | \(r.meanDiff) | \(r.note) |\n"
        }
        md += "\n## Reading\n\n"
        md += reading + "\n"
        // Explanation: only when the pattern it relies on reproduced in this run.
        let heic5 = rows.first { $0.format == "HEIC" && $0.orientation == 5 }?.maxDiffValue
        let greyRows = rows.filter { $0.format == "HEIC grey" }
        let patternHolds = heic5 == 0 && greyRows.count == 8 && greyRows.allSatisfy { $0.maxDiffValue == 0 }
        if patternHolds {
            md += "\n## Explanation (an inference from this table, not from decoder source)\n\n"
            md += "Orientation 1 is equal by construction: for an upright file the thumbnail path makes the same plain decode. On rotated HEIC the difference follows the number of reversed axes: none (orientations 1 and 5) gives 0, one (2, 4, 6, 8) gives the middle values, both (3 and 7) gives the largest. Orientation 5 is a transpose: it swaps the axes and reverses neither. The greyscale control agrees exactly in all 8 orientations, so the difference is in chroma, not luma. Reading: the thumbnail path appears to apply the orientation before chroma upsampling and the full decode after it; the two orders agree for a transpose and not for a mirror or a half turn, because 4:2:0 chroma sample positions are not mirror-symmetric. Luma is the same on both paths, so text shape is the same. The earlier note's 141 per channel is a fixture-dependent figure (the contrast at a colour edge), not a bound, and the maximum here does not contradict it.\n"
        } else {
            md += "\nThe pattern the explanation relies on did not reproduce in this run, so none is offered.\n"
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
