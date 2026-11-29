// Swift. CHE-148 cost check: the mask's pure half on a 2,000-line page with 10% faint lines.
// Runs only when CHEAPSHOT_TIMING=1 (meant for a release build: swift test -c release).
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskTimingTests: XCTestCase {
    func testTwoThousandLinesTenPercentFaint() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_TIMING"] == "1", "set CHEAPSHOT_TIMING=1")
        var lines: [OCRLine] = []
        for i in 0..<2000 {
            var text = "line \(i) of the page with some words"
            if i == 500 { text = "mail bob@example.com now" }
            if i == 1000 { text = "alpha" }
            if i == 1001 { text = "bravo" }
            if i == 1002 { text = "charlie" }
            // Every fifth block of eight rows is a monospace run (fenced by the real Layout).
            let monoRow = (i / 8) % 5 == 0
            let conf: Float = i % 10 == 3 ? 0.1 : 0.95
            let bbox = CGRect(x: 0, y: CGFloat(i * 20), width: CGFloat(text.count) * (monoRow ? 8 : 7.5), height: 16)
            lines.append(OCRLine(text: text, bbox: bbox, confidence: conf, cellWidth: monoRow ? 8 : 7,
                                 cellVariation: monoRow ? 0.01 : 0.2))
        }
        let r = Redactor(customRules: [Rule(name: "SPAN", pattern: #"alpha\nbravo\ncharlie"#, options: [])])
        let layout = Layout.render(lines)
        let shown = Layout.render(lines.filter { $0.confidence >= 0.3 })
        var times: [Double] = []
        var count = 0
        for _ in 0..<3 {
            let t0 = Date()
            count = Masker.boxes(layout: layout, plain: [lines, lines], textOutput: shown, redactor: r, minConfidence: 0.3).count
            times.append(Date().timeIntervalSince(t0))
        }
        times.sort()
        print(String(format: "MASK TIMING: 2000 lines, 10%% faint: median %.3f s (min %.3f, max %.3f), %d boxes", times[1], times[0], times[2], count))
    }
}
