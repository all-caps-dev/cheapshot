// macOS only: the report header shells out to git and sw_vers, and Process does not exist on iOS.
#if os(macOS)
// Swift. CHE-81 (CS-64): measurement only, no Sources changes. What `Redact.pdf` costs per page in
// output bytes and warm seconds, on three synthetic three-page fixtures (text-born, scanned, mixed)
// at 144 DPI (the Q6 default) and 200 DPI, JPEG quality 0.85. Writes a markdown report to
// CHEAPSHOT_MEASURE_OUT when it is set; the Verify command writes docs/measurements/pdf-redact-2026-11.md.
//
// OCR is stubbed (it reads nothing), so the times are the whole page loop (render, text-layer boxes,
// PNG round trip, mask paint, JPEG encode, verification decodes, writer, read-back, allowlist check)
// without Vision. Vision OCR on the measuring host failed (e5rt
// error 13), so the Vision share is named as not measured in the report instead of guessed.
//
// Timing is never asserted. Skipped unless CHEAPSHOT_MEASURE_OUT is set, so a normal `swift test`
// stays fast. The fake key is built from parts and is not a real credential.
import XCTest
import Foundation
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore
@testable import CheapshotPortable

final class PDFRedactMeasurementTests: XCTestCase {
    typealias T = RedactPDFTests

    private static let pagesPerFixture = 3
    private static let dpis: [Double] = [144, 200]
    private static let quality = 0.85
    private static let media = CGRect(x: 0, y: 0, width: 612, height: 792)

    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pdf-measure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Fixtures

    /// Thirty lines of body text in a US Letter page's text layer, one of them holding the fake key.
    private static func bodyLines(fromY top: CGFloat = 740, count: Int = 30) -> [T.Line] {
        (0..<count).map { i in
            let y = top - CGFloat(i) * 22
            if i == 4 { return T.Line(text: "api token " + T.key, y: y, size: 12) }
            return T.Line(text: "Line \(i + 1): the quarterly report lists revenue, costs and margins by region.",
                          y: y, size: 12)
        }
    }

    /// A page-sized bitmap like a scan: off-white paper with a fixed-seed grain, and the body
    /// lines drawn as ink. No text layer, so only OCR could read it.
    private static func scanImage(widthPt: CGFloat, heightPt: CGFloat, lines: [T.Line]) throws -> CGImage {
        let px: CGFloat = 200.0 / 72  // scanned at 200 DPI
        let w = Int(widthPt * px), h = Int(heightPt * px)
        let ctx = try RedactEngineTests.context(w, h)
        ctx.setFillColor(CGColor(gray: 0.96, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // Paper grain: a deterministic LCG so every run measures the same picture.
        var seed: UInt64 = 0x5EED
        for _ in 0..<(w * h / 40) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let x = Int((seed >> 33) % UInt64(w)), y = Int((seed >> 13) % UInt64(h))
            ctx.setFillColor(CGColor(gray: 0.80 + CGFloat((seed >> 50) % 16) / 100, alpha: 1))
            ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
        }
        ctx.scaleBy(x: px, y: px)
        for line in lines {
            let font = CTFontCreateWithName("Times New Roman" as CFString, line.size, nil)
            let attr = NSAttributedString(string: line.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                          kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true])
            ctx.setFillColor(CGColor(gray: 0.15, alpha: 1))
            ctx.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    enum Kind: String, CaseIterable {
        case textBorn = "text-born", scanned, mixed
    }

    /// Three pages of one kind, written by CoreGraphics.
    ///   text-born: thirty lines in the text layer, nothing else.
    ///   scanned:   one page-sized grainy bitmap per page, no text layer.
    ///   mixed:     fifteen text-layer lines on the top half, a scanned picture on the bottom half.
    private func fixture(_ kind: Kind) throws -> Data {
        let url = tmp.appendingPathComponent("\(kind.rawValue).pdf")
        var media = Self.media
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        let fullScan = try Self.scanImage(widthPt: media.width, heightPt: media.height, lines: Self.bodyLines())
        let halfScan = try Self.scanImage(widthPt: media.width, heightPt: media.height / 2,
                                          lines: Self.bodyLines(fromY: 360, count: 15))
        for _ in 0..<Self.pagesPerFixture {
            ctx.beginPDFPage(nil)
            switch kind {
            case .textBorn:
                draw(Self.bodyLines(), in: ctx)
            case .scanned:
                ctx.draw(fullScan, in: media)
            case .mixed:
                draw(Self.bodyLines(count: 15), in: ctx)
                ctx.draw(halfScan, in: CGRect(x: 0, y: 0, width: media.width, height: media.height / 2))
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return try Data(contentsOf: url)
    }

    private func draw(_ lines: [T.Line], in ctx: CGContext) {
        for line in lines {
            let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
            let attr = NSAttributedString(string: line.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                          kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true])
            ctx.setFillColor(CGColor(gray: line.grey, alpha: 1))
            ctx.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
    }

    // MARK: - Measurement

    private struct Row {
        let kind: Kind
        let dpi: Double
        let sourceBytes: Int
        let outputBytes: Int
        let pages: Int
        let layerBoxes: Int
        let warmSeconds: Double
    }

    /// OCR that reads nothing: the checked read, the scan and the fast probe all come back empty.
    private static func blindOCR() -> RedactOCR {
        RedactEngineTests.stub(screenshotLike: false, scans: [RedactEngineTests.none], fast: .some(0),
                               calls: RedactEngineTests.Calls())
    }

    /// One cold run (discarded) then best of three warm runs, in seconds, and the last copy.
    private func measure(_ data: Data, dpi: Double) throws -> (seconds: Double, copy: Redact.PDFCopy) {
        var options = Redact.PDFOptions()
        options.dpi = dpi
        options.quality = Self.quality
        func once() throws -> Redact.PDFCopy {
            guard case .written(let copy) = try Redact.pdf(data: data, redactor: Redactor(), options: options,
                                                           ocr: { _ in Self.blindOCR() }) else {
                XCTFail("expected written"); throw XCTSkip("not written")
            }
            return copy
        }
        var copy = try once()  // cold run: page cache, font load, encoder setup
        var best = Double.infinity
        for _ in 0..<3 {
            let start = DispatchTime.now().uptimeNanoseconds
            copy = try once()
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            best = min(best, elapsed)
        }
        return (best, copy)
    }

    func testPDFRedactSizeAndTimePerPage() throws {
        guard let path = ProcessInfo.processInfo.environment["CHEAPSHOT_MEASURE_OUT"], !path.isEmpty else {
            throw XCTSkip("measurement only: set CHEAPSHOT_MEASURE_OUT=<report path> to run it and write the report")
        }
        var rows: [Row] = []
        for kind in Kind.allCases {
            let data = try fixture(kind)
            for dpi in Self.dpis {
                let (seconds, copy) = try measure(data, dpi: dpi)
                // Sanity, not timing: every page written, the copy passes the allowlist, no key bytes.
                XCTAssertEqual(copy.pagesWritten.count, Self.pagesPerFixture, "\(kind) at \(dpi)")
                XCTAssertEqual(FlatPDFCheck.check(copy.data), [], "\(kind) at \(dpi)")
                XCTAssertNil(copy.data.range(of: Data(T.key.utf8)), "\(kind) at \(dpi): key bytes in the copy")
                let layer = copy.pages.reduce(0) { $0 + $1.layerBoxes }
                if kind != .scanned { XCTAssertGreaterThan(layer, 0, "\(kind): the text-layer key should be boxed") }
                rows.append(Row(kind: kind, dpi: dpi, sourceBytes: data.count, outputBytes: copy.data.count,
                                pages: copy.pagesWritten.count, layerBoxes: layer, warmSeconds: seconds))
                print(String(format: "PDF REDACT COST: %@ %.0f DPI: %d bytes, %.3f s for %d pages",
                             kind.rawValue, dpi, copy.data.count, seconds, copy.pagesWritten.count))
            }
        }
        try writeReport(report(rows: rows), to: URL(fileURLWithPath: path))
    }

    // MARK: - Report

    private func report(rows: [Row]) -> String {
        func kb(_ bytes: Int, _ pages: Int) -> String { String(format: "%.0f", Double(bytes) / Double(pages) / 1024) }
        func secs(_ s: Double, _ pages: Int) -> String { String(format: "%.2f", s / Double(pages)) }
        let git = Self.run("/usr/bin/git", ["rev-parse", "--short", "HEAD"]) ?? "unknown"
        let os = Self.run("/usr/bin/sw_vers", ["-productVersion"]) ?? ProcessInfo.processInfo.operatingSystemVersionString
        let chip = Self.run("/usr/sbin/sysctl", ["-n", "machdep.cpu.brand_string"]) ?? "unknown"
        var md = "# PDF redact size and time\n\n"
        md += "CHE-81 (CS-64). Measured \(ISO8601DateFormatter().string(from: Date())).\n\n"
        md += "- macOS: \(os)\n"
        md += "- CPU: \(chip), \(ProcessInfo.processInfo.activeProcessorCount) active processors\n"
        md += "- Git commit (HEAD when measured): \(git)\n"
        let load = Self.run("/usr/sbin/sysctl", ["-n", "vm.loadavg"]) ?? "unknown"
        md += "- Load average when the report was written: \(load). Other test runs shared the host, so treat the seconds as an upper bound; the byte counts do not depend on load.\n"
        md += "- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/pdf-redact-2026-11.md swift test --filter PDFRedactMeasurementTests\n"
        md += "- Measured: `Redact.pdf` with the builtin rules, JPEG quality \(Self.quality), one cold run discarded, then best of 3 warm runs.\n"
        md += "- Build: debug (`swift test`), so absolute times are above release times; compare rows, not absolutes.\n"
        md += "- OCR: stubbed to read nothing. The times cover the whole `Redact.pdf` page loop except Vision: render, text-layer boxes, the PNG round trip into the image engine, mask paint, JPEG encode, the verification decodes, the flat writer, the read-back and the allowlist check. **Vision OCR time is not measured**: Vision failed on the measuring host (e5rt error 13), so the plan's estimate of about 3 to 6 seconds a page warm with Vision (roughly six OCR passes) is still unchecked. Rerun on a host where Vision works to fill it in.\n"
        md += "- Output size does not depend on OCR: the page picture is the same JPEG whether or not Vision boxes anything, apart from the black boxes it adds.\n\n"
        md += "## Fixtures\n\n"
        md += "Three pages each, US Letter, built in the test (no committed binaries):\n\n"
        md += "- **text-born**: thirty lines of Helvetica 12 in the text layer, one holding a fake key.\n"
        md += "- **scanned**: one page-sized 200 DPI bitmap per page (off-white paper, fixed-seed grain, thirty lines of ink), no text layer.\n"
        md += "- **mixed**: fifteen text-layer lines on the top half, a scanned picture on the bottom half.\n\n"
        md += "## Table\n\n"
        md += "| Fixture | DPI | Source KB | Output KB | KB per page | Seconds per page warm (no OCR) | Layer boxes |\n"
        md += "|---|---|---|---|---|---|---|\n"
        for r in rows {
            md += "| \(r.kind.rawValue) | \(Int(r.dpi)) | \(r.sourceBytes / 1024) | \(r.outputBytes / 1024) | "
            md += "\(kb(r.outputBytes, r.pages)) | \(secs(r.warmSeconds, r.pages)) | \(r.layerBoxes) |\n"
        }
        md += "\n## Q6 default\n\n"
        md += "The plan (Q6) set 144 DPI and quality 0.85 and guessed about 150 to 400 KB a page at 144 DPI. "
        let at144 = rows.filter { $0.dpi == 144 }.map { Double($0.outputBytes) / Double($0.pages) / 1024 }
        let at200 = rows.filter { $0.dpi == 200 }.map { Double($0.outputBytes) / Double($0.pages) / 1024 }
        if let lo = at144.min(), let hi = at144.max(), let lo2 = at200.min(), let hi2 = at200.max() {
            md += String(format: "Measured: %.0f to %.0f KB a page at 144 DPI, %.0f to %.0f KB at 200 DPI. ", lo, hi, lo2, hi2)
        }
        if let lo = at144.min(), let hi = at144.max() {
            if hi > 400 {
                md += "The guess is low: the largest page here is over 400 KB at 144 DPI. "
            } else if lo < 150 {
                md += "The guess is high: the smallest page here is under 150 KB at 144 DPI. "
            } else {
                md += "Every page here is inside the guess at 144 DPI. "
            }
        }
        md += "The scanned fixture's grain is denser than most real scans, so its row is near a worst case for JPEG. "
        md += "Whether 144 DPI stays the default is a call for the Q6 owner with this table in hand; this report changes no default. "
        md += "The Vision share of the time stays open until a rerun on a host where Vision works.\n"
        return md
    }

    private func writeReport(_ markdown: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try markdown.write(to: url, atomically: true, encoding: .utf8)
    }

    /// A short local command, for the report header only. Returns nil on a non-zero exit.
    private static func run(_ tool: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
