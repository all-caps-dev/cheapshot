// macOS only: the report header shells out to git, and Process does not exist on iOS.
#if os(macOS)
// Swift. Measurement only, no Sources changes: the cost of `Masker.boxes` as the number of
// ``` fence lines on a page grows. CHE-148 made the mask read a rendered page with its fence
// lines; the card measured +4% at 500 fence lines and +14% at 1,600 on a real mask round, and
// the timing test's page has only 2. This builds synthetic RenderedLine/OCRLine pages of about
// 2,000 lines with 2, 100, 500 and 1,600 fence lines, times the pure half best of three, and
// writes a markdown report to CHEAPSHOT_MEASURE_OUT when it is set.
//
// Timing is never asserted: the run only has to finish and return boxes. Skipped unless
// CHEAPSHOT_MEASURE_OUT is set, so a normal `swift test` stays fast. The Verify command writes
// docs/measurements/mask-fence-cost-2026-11.md through it.
import XCTest
import Foundation
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskFenceCostMeasurementTests: XCTestCase {
    /// Swift: the fixture join marker, U+27E6 U+27E7, the same one GoldenTests uses. A committed
    /// fixture never holds a whole secret-shaped string for scanners to flag.
    private static let joinMarker = "\u{27E6}\u{27E7}"
    private static func assemble(_ raw: String) -> String {
        raw.replacingOccurrences(of: joinMarker, with: "")
    }
    /// The fake key's prefix, assembled from parts, and the key the keyed plain lines hold.
    private static let keyPrefix = assemble("sk" + joinMarker + "_live" + joinMarker + "_")
    private static let key = keyPrefix + "51H8q2L"
    private static let keyPattern = keyPrefix + "[0-9A-Za-z]+"

    private static let fenceCounts = [2, 100, 500, 1_600]
    private static let totalLines = 2_000
    private static let floor: Float = 0.3

    /// One page: `totalLines` lines, `fences / 2` of them fenced and isolated (each adds an
    /// opening and a closing ```), so the layout holds exactly `fences` fence lines. Every tenth
    /// line is under the floor, and two hundred fixed plain lines hold the fake key, so the
    /// redaction work is the same on every page: the fence lines are the only difference.
    private func page(fences: Int, total: Int = totalLines) -> (layout: [RenderedLine], plain: [OCRLine]) {
        let runs = fences / 2
        var layout: [RenderedLine] = []
        var plain: [OCRLine] = []
        for i in 0..<total {
            // Fenced lines sit on even rows, so each is its own run; the key and the faint lines
            // sit on odd rows, so no fence count changes how many of them there are.
            let fenced = i < runs * 2 && i % 2 == 0
            let faint = i % 10 == 3
            let keyed = i % 10 == 1
            let text = keyed ? "row \(i): \(Self.key)" : "row \(i): some words on the page"
            let bbox = CGRect(x: 0, y: CGFloat(i * 20), width: CGFloat(text.count) * 8, height: 16)
            let confidence: Float = faint ? 0.1 : 0.95
            layout.append(RenderedLine(n: i + 1, text: text, bbox: bbox, confidence: confidence, fenced: fenced))
            plain.append(OCRLine(text: text, bbox: bbox, confidence: confidence, cellWidth: 8, cellVariation: 0.01))
        }
        return (layout, plain)
    }

    private struct Row {
        let fences: Int
        let total: Int
        let boxes: Int
        let seconds: Double
    }

    /// Best of three runs, in seconds, with the box count of the last run. Only sanity is
    /// asserted: the call returns boxes and nothing crashes. Timing is never asserted.
    private func bestOfThree(_ label: String, _ run: () -> Int) -> (seconds: Double, boxes: Int) {
        var best = Double.infinity
        var boxes = 0
        for _ in 0..<3 {
            let start = DispatchTime.now().uptimeNanoseconds
            boxes = run()
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            XCTAssertGreaterThan(boxes, 0, "\(label): boxes returned nothing")
            if elapsed < best { best = elapsed }
        }
        return (best, boxes)
    }

    func testMaskCostAsFenceLinesGrow() throws {
        guard let path = ProcessInfo.processInfo.environment["CHEAPSHOT_MEASURE_OUT"], !path.isEmpty else {
            throw XCTSkip("measurement only: set CHEAPSHOT_MEASURE_OUT=<report path> to run it and write the report")
        }
        // One rule, not the builtin set, so the numbers measure the fence path rather than the
        // cost of every builtin rule.
        let r = Redactor(rules: [Rule(name: "KEY", pattern: Self.keyPattern, options: [])])
        var rows: [Row] = []
        for fences in Self.fenceCounts {
            let (layout, plain) = page(fences: fences)
            let actual = Layout.textParts(layout).filter { $0.line == nil }.count
            XCTAssertEqual(actual, fences, "sanity: the page should hold \(fences) fence lines")
            let textOutput = layout.filter { $0.confidence >= Self.floor }
            let (seconds, boxes) = bestOfThree("\(fences) fences") {
                Masker.boxes(layout: layout, plain: [plain, plain], textOutput: textOutput,
                             redactor: r, minConfidence: Self.floor).count
            }
            rows.append(Row(fences: fences, total: layout.count, boxes: boxes, seconds: seconds))
            print(String(format: "MASK FENCE COST: %d fences, %d lines: %.3f s, %d boxes",
                         fences, layout.count, seconds, boxes))
        }
        try writeReport(report(rows: rows), to: URL(fileURLWithPath: path))
    }

    private func report(rows: [Row]) -> String {
        func ms(_ s: Double) -> String { String(format: "%.1f", s * 1_000) }
        func perLine(_ s: Double, _ n: Int) -> String { String(format: "%.1f", s / Double(n) * 1_000_000) }
        func change(_ s: Double, _ base: Double) -> String {
            guard base > 0 else { return "n/a" }
            return String(format: "%+.1f%%", (s - base) / base * 100)
        }
        let base = rows.first?.seconds ?? 0
        let last = rows.last
        let git = Self.run("/usr/bin/git", ["rev-parse", "--short", "HEAD"]) ?? "unknown"
        var md = "# Mask fence cost measurement, 2026-11\n\n"
        md += "- macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        md += "- CPU count (active processors): \(ProcessInfo.processInfo.activeProcessorCount)\n"
        md += "- Git commit (HEAD when measured): \(git)\n"
        md += "- Rerun: CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/mask-fence-cost-2026-11.md swift test --filter MaskFenceCostMeasurementTests\n"
        md += "- Compared: `Masker.boxes(layout:plain:textOutput:redactor:minConfidence:)`, best of 3, on synthetic pages.\n"
        md += "- Build: debug (`swift test`), so the absolute times are not release times; only the shape across rows is meaningful.\n"
        md += "- Scope: the pure half only (`Masker.boxes`), not a whole mask round. The card's +4% at 500 and +14% at 1,600 were for the whole round, Vision included, so the fence share is a smaller percentage there; this table isolates the pure half, so its percentages are larger.\n"
        md += "- Redactor: one custom KEY rule, not the builtin set, so the numbers show the fence path rather than the cost of every builtin rule.\n"
        md += "- Fence hits: the KEY rule never matches a fence line, so the fence-neighbour walk (`nearestPart` in `renderedBoxes`) never runs here. The table is the cost of fence lines lengthening the probe, not of painting a fence hit's neighbours.\n"
        md += "- Fixture: \(Self.totalLines) synthetic lines per page. `fences / 2` isolated fenced lines, each adding an opening and a closing ```. Every tenth line is under the 0.3 floor, and two hundred fixed plain lines hold a fake key assembled at runtime, so the redaction work is the same on every page and the fence lines are the only difference. No Vision and no image: the pure half only.\n\n"
        md += "## Table\n\n"
        md += "| Fence lines | Total lines | Boxes | Best of 3 (ms) | µs per line | Change vs 2 fences |\n"
        md += "|---|---|---|---|---|---|\n"
        for row in rows {
            md += "| \(row.fences) | \(row.total) | \(row.boxes) | \(ms(row.seconds)) | \(perLine(row.seconds, row.total)) | \(change(row.seconds, base)) |\n"
        }
        if let last {
            md += "\nThe \(last.fences)-fence page took \(change(last.seconds, base)) against the 2-fence page on this build. The fence lines are the only difference between the pages, so the change is the fence path's cost at this size.\n"
        }
        md += "\n## Proposed trim (not implemented)\n\n"
        md += "The fence path rebuilds the page's readings for each pass. `boxes` reads the layout, the floor-filtered layout, both plain passes and the text output, and every `flag` call redacts the same line texts again; `renderedBoxes` also builds a probe entry for every part, so a page with many fences makes each pass longer. The measured change from 2 to \(last?.fences ?? 0) fence lines is \(change(last?.seconds ?? 0, base)) on this debug build.\n\n"
        md += "Where the delta comes from: every row has the same 2,000 line texts; the only new texts are the ``` fence lines, which are cheap to redact. The growth comes from the longer probe: `renderedBoxes` builds an entry for every part, so the two `readRendered` calls run the pair, window and whole-page readings in `flag` over about 3,600 entries on the 1,600-fence row instead of 2,000.\n\n"
        md += "Trim, first idea: cache `redactor.redact(line)` by the line's text for one `boxes` call and hand the cache to each `flag`. The layout, the floor-filtered layout, the two plain passes and the text output repeat the same line texts, so this may lower every row. It does not target the fence delta: the per-line work is the same on every row, and the pair, window and whole-page readings over the longer probe are untouched by a per-line cache. Closing the gap would need those multi-line readings to skip or share work across fence entries; that is unsketched. The differential run is what confirms either saving.\n\n"
        md += "Before the trim lands, a differential fuzz must prove, on seeded pages with fences, faint lines and blank lines, that the boxes are identical to today's as a set (same rects, same reasons) and that the leak oracle in `MaskFenceLayoutTests` still reports nothing. A trim may never paint less than main.\n"
        return md
    }

    private func writeReport(_ markdown: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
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
