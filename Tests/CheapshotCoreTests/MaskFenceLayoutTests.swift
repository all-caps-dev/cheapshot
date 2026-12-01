// Swift. CHE-148 on the mask path: `Layout.text` wraps a fenced (monospace) run in ``` lines of
// its own, and the text output redacts that page. A custom rule that consumes or names one of
// those lines, or that starts or ends with a newline at a fence edge, must be painted on the
// mask too. Pure: real `Layout` geometry and the real `Redactor`, no Vision, no images.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskFenceLayoutTests: XCTestCase {
    /// A proportional (prose) line: its words disagree too much to vote for a monospace run.
    private func prose(_ text: String, row: Int, confidence: Float = 0.95) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 0, y: CGFloat(row * 20), width: max(7, CGFloat(text.count) * 7.5), height: 16),
                confidence: confidence, cellWidth: 7, cellVariation: 0.2)
    }

    /// A monospace line: 8 px per character, its words agree.
    private func mono(_ text: String, row: Int, indent: Int = 0, confidence: Float = 0.95) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: CGFloat(indent * 8), y: CGFloat(row * 20), width: max(8, CGFloat(text.count) * 8), height: 16),
                confidence: confidence, cellWidth: 8, cellVariation: 0.01)
    }

    private func redactor(_ rules: [[String: Any]]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: rules)))
    }

    /// What the text output prints for these lines, redacted: the real render and the real
    /// redactor, as `Pipeline.readImage` builds it.
    private func textOutput(_ lines: [OCRLine], _ r: Redactor, floor: Float = 0.3) -> (page: String, redacted: String) {
        let page = Layout.text(Layout.render(lines.filter { $0.confidence >= floor }))
        return (page, r.redact(page).text)
    }

    /// The mask's boxes for these lines, read the way `mask` reads them: the layout pass and both
    /// plain passes at confidence 0, and the text output's own lines.
    private func maskBoxes(_ lines: [OCRLine], _ r: Redactor, floor: Float = 0.3) -> [MaskBox] {
        Masker.boxes(layout: Layout.render(lines), plain: [lines, lines],
                     textOutput: Layout.render(lines.filter { $0.confidence >= floor }), redactor: r, minConfidence: floor)
    }

    /// The texts of the lines a box covers (any reason: the copy shows neither).
    private func painted(_ boxes: [MaskBox], _ lines: [OCRLine]) -> Set<String> {
        Set(lines.filter { l in boxes.contains { Masker.covered(l.bbox, by: $0.rect) } }.map(\.text))
    }

    // MARK: - the four shapes the geometry fuzz found

    /// A hit that consumes the fence line: `[^\n]*` takes the ``` line between an unfenced line
    /// and the first line of a run.
    func testHitConsumingAFenceLineIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]])
        let lines = [prose("alpha", row: 0), mono("charlie1", row: 1), mono("delta222", row: 2), mono("echo3333", row: 3)]
        let (page, red) = textOutput(lines, r)
        XCTAssertEqual(page, "alpha\n```\ncharlie1\ndelta222\necho3333\n```", "the geometry fences the run")
        XCTAssertEqual(red, "[SPAN]1\ndelta222\necho3333\n```")
        let p = painted(maskBoxes(lines, r), lines)
        XCTAssertTrue(p.isSuperset(of: ["alpha", "charlie1"]), "\(p.sorted())")
        XCTAssertFalse(p.contains("delta222"))
    }

    /// A hit that names the fence line between the last line of a run and the line after it.
    func testHitNamingAFenceLineIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": "echo3333\\n```\\nafter"]])
        let lines = [mono("alpha111", row: 0), mono("bravo222", row: 1), mono("echo3333", row: 2), prose("after words here", row: 3)]
        let (page, red) = textOutput(lines, r)
        XCTAssertEqual(page, "```\nalpha111\nbravo222\necho3333\n```\nafter words here")
        XCTAssertEqual(red, "```\nalpha111\nbravo222\n[SPAN] words here")
        let p = painted(maskBoxes(lines, r), lines)
        XCTAssertTrue(p.isSuperset(of: ["echo3333", "after words here"]), "\(p.sorted())")
        XCTAssertFalse(p.contains("alpha111"))
    }

    /// A rule that ends with a newline, on the last line of a run at the end of the page: the
    /// newline it needs is the one before the closing fence.
    func testNewlineAtTheClosingFenceEdgeIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"bravo222\n"#]])
        let lines = [prose("intro line", row: 0), mono("alpha111", row: 1), mono("delta444", row: 2), mono("bravo222", row: 3)]
        let (page, red) = textOutput(lines, r)
        XCTAssertEqual(page, "intro line\n```\nalpha111\ndelta444\nbravo222\n```")
        XCTAssertEqual(red, "intro line\n```\nalpha111\ndelta444\n[SPAN]```")
        let p = painted(maskBoxes(lines, r), lines)
        XCTAssertTrue(p.contains("bravo222"), "\(p.sorted())")
        XCTAssertFalse(p.contains("intro line"))
    }

    /// A rule that starts with a newline, on the first line of a run at the top of the page:
    /// the newline it needs is the one after the opening fence.
    func testNewlineAtTheOpeningFenceEdgeIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"\nalpha111"#]])
        let lines = [mono("alpha111", row: 0), mono("bravo222", row: 1), mono("delta444", row: 2), prose("outro words", row: 3)]
        let (page, red) = textOutput(lines, r)
        XCTAssertEqual(page, "```\nalpha111\nbravo222\ndelta444\n```\noutro words")
        XCTAssertTrue(red.hasPrefix("```[SPAN]\nbravo222"), red)
        let p = painted(maskBoxes(lines, r), lines)
        XCTAssertTrue(p.contains("alpha111"), "\(p.sorted())")
        XCTAssertFalse(p.contains("outro words"))
    }

    /// A hit that lies wholly in a fence line has nothing of its own to paint, so the boxed lines
    /// on either side of that fence are painted (fail closed).
    func testHitWhollyInAFenceLinePaintsTheLinesAroundIt() throws {
        let r = try redactor([["name": "FENCE", "pattern": "(?m)^```$"]])
        let lines = [prose("intro line", row: 0), mono("alpha111", row: 1), mono("bravo222", row: 2),
                     mono("delta444", row: 3), prose("outro words", row: 4)]
        let (page, red) = textOutput(lines, r)
        XCTAssertNotEqual(page, red)
        XCTAssertTrue(page.contains("```"))
        let p = painted(maskBoxes(lines, r), lines)
        XCTAssertTrue(p.isSuperset(of: ["intro line", "alpha111", "delta444", "outro words"]), "\(p.sorted())")
        XCTAssertFalse(p.contains("bravo222"))
    }

    /// Each rendered reading on its own keeps its fence lines: the layout pass (read at
    /// confidence 0) and the text output's lines.
    func testEachRenderedReadingFindsAFenceHitOnItsOwn() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]])
        let lines = [prose("alpha", row: 0), mono("charlie1", row: 1), mono("delta222", row: 2), mono("echo3333", row: 3)]
        let layoutOnly = Masker.boxes(layout: Layout.render(lines), plain: [], redactor: r, minConfidence: 0.3)
        XCTAssertTrue(painted(layoutOnly, lines).isSuperset(of: ["alpha", "charlie1"]), "layout: \(painted(layoutOnly, lines).sorted())")
        let textOnly = Masker.boxes(layout: [], plain: [], textOutput: Layout.render(lines), redactor: r, minConfidence: 0.3)
        XCTAssertTrue(painted(textOnly, lines).isSuperset(of: ["alpha", "charlie1"]), "text output: \(painted(textOnly, lines).sorted())")
    }

    /// Only the fence line next to the hit spreads: a hit on the closing fence paints the run's
    /// last line and the line after, not the run's first line.
    func testAFenceHitPaintsTheLinesOnBothSidesOfThatFence() throws {
        let r = try redactor([["name": "FENCE", "pattern": #"(?<=444\n)```"#]])
        let lines = [prose("intro line", row: 0), mono("alpha111", row: 1), mono("bravo222", row: 2),
                     mono("delta444", row: 3), prose("outro words", row: 4)]
        let p = painted(Masker.renderedBoxes(Layout.render(lines), redactor: r, minConfidence: 0.3), lines)
        XCTAssertEqual(p, ["delta444", "outro words"])
    }

    /// CHE-148 follow-up A: a re-read round reads only the layout pass (`textOutput: []`). A fence
    /// hit there must paint the nearest line at or above the floor on each side as well as the
    /// nearest line of any confidence: the line against a fence on the confidence-0 layout pass
    /// can be faint, while the text output, which drops faint lines before sorting, puts the next
    /// at-or-above-floor line against that fence, and the first round's `textOutput` pass paints it.
    func testAFenceHitOnAReReadRoundPaintsTheAtOrAboveFloorNeighbourToo() throws {
        let r = try redactor([["name": "FENCE", "pattern": "(?m)^```$"]])
        let lines = [prose("intro line", row: 0), mono("faint", row: 1, confidence: 0.1),
                     mono("alpha111", row: 2), mono("bravo222", row: 3), mono("delta444", row: 4)]
        let layout = Layout.render(lines)
        XCTAssertEqual(layout.map(\.text), ["intro line", "faint", "alpha111", "bravo222", "delta444"])
        XCTAssertTrue(layout.dropFirst().allSatisfy(\.fenced), "the run is fenced")
        // The text output drops the faint line, so `alpha111` is the line against the opening
        // fence there, and the first round's `textOutput` pass paints it.
        let shown = Layout.render(lines.filter { $0.confidence >= 0.3 })
        let textOnly = Masker.boxes(layout: [], plain: [], textOutput: shown, redactor: r, minConfidence: 0.3)
        XCTAssertTrue(painted(textOnly, lines).contains("alpha111"), "text output: \(painted(textOnly, lines).sorted())")
        // On a re-read round only the layout pass is read.
        let layoutOnly = Masker.boxes(layout: layout, plain: [], redactor: r, minConfidence: 0.3)
        XCTAssertTrue(painted(layoutOnly, lines).contains("faint"), "the faint neighbour: \(painted(layoutOnly, lines).sorted())")
        XCTAssertTrue(painted(layoutOnly, lines).contains("alpha111"), "the at-or-above-floor neighbour: \(painted(layoutOnly, lines).sorted())")
    }

    // MARK: - mask() itself

    /// Pins the call site: `mask` hands the checked read (the text output's lines, fences
    /// included) to the boxes. The warm passes here see nothing, so only that read can find the
    /// hit; without it, or read without its fence lines, nothing is painted.
    func testMaskReadsTheTextOutputWithItsFenceLines() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]])
        let lines = [prose("alpha", row: 0), mono("charlie1", row: 1), mono("delta222", row: 2), mono("echo3333", row: 3)]
        let ocr = Masker.OCRSource(
            checked: { _, _ in OCR.CheckedLayout(lines: Layout.render(lines), retried: false, screenshotLike: true, thin: false) },
            // A re-read sees the two lines the hit left showing, as Vision would on the masked
            // copy; an all-empty re-read with those lines unpainted is refused since CHE-64.
            layout: { _ in Layout.render([lines[2], lines[3]]) }, plain: { _, _ in [] },
            bandedLayout: { _ in [] }, bandedPlain: { img, _ in OCRResult(lines: [], width: img.width, height: img.height) },
            floor: { _, _ in [] }, mainFloor: { _, _ in [] })   // main's loop on purpose: this test is about the first round
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 300, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 120))
        let image = try XCTUnwrap(ctx.makeImage())
        let result = try Masker.mask(image, redactor: r, minConfidence: 0.3, ocr: ocr)
        let p = painted(result.boxes, lines)
        XCTAssertTrue(p.isSuperset(of: ["alpha", "charlie1"]), "\(p.sorted())")
        XCTAssertFalse(p.contains("delta222"))
    }

    // MARK: - geometry fuzz against the real text output

    private struct LCG {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func pick<T>(_ a: [T]) -> T { a[below(a.count)] }
    }

    private static let monoWords = ["alpha111", "bravo222", "charlie1", "delta444", "echo3333", "xx", "", "alpha", "bravo", "zz123456", "[SPAN]ab"]
    private static let proseWords = ["alpha", "bravo", "charlie", "intro line", "outro words", "header", "zz123", "x", "[SPAN]",
                                     "", " ", "password: hunter2secret9", "mail bob@example.com now", "tail alpha", "bravo head"]
    private static let fencePatterns = [
        #"alpha\n[^\n]*\ncharlie"#, #"bravo[^\n]*\n"#, #"\nalpha"#, "[0-9]\\n```", "```\\n[a-z]", #"(?s)alpha.*?charlie"#,
        #"alpha\s+bravo"#, #"alpha\nbravo\ncharlie"#, #"bravo\n"#, #"\ncharlie"#, "4\\n```\\n[a-z]", #"x\nalpha"#,
        #"(?<=```\n)alpha\w*"#, #"\n\s*\n"#, #"\w+\n```"#, "```\\n```", #"header\n[^\n]*\n[^\n]*zz"#, #"(?m)^```$"#,
    ]

    /// One page: rows of prose, monospace runs (fenced by the real `Layout`), blank lines,
    /// faint lines, and sometimes a second pane on the right, so reading order and fences come
    /// from the real geometry code.
    private func page(_ g: inout LCG) -> [OCRLine] {
        var lines: [OCRLine] = []
        var row = 0
        let blocks = 1 + g.below(5)
        for _ in 0..<blocks {
            switch g.below(5) {
            case 0, 1:
                let n = 3 + g.below(3)
                let base = g.below(3)
                for _ in 0..<n { lines.append(mono(g.pick(Self.monoWords), row: row, indent: base + g.below(2))); row += 1 }
            case 2:
                lines.append(prose(g.pick(Self.proseWords), row: row, confidence: g.below(4) == 0 ? 0.1 : 0.95)); row += 1
            default:
                for _ in 0..<(1 + g.below(2)) { lines.append(prose(g.pick(Self.proseWords), row: row)); row += 1 }
            }
        }
        if g.below(5) == 0 {
            // A right-hand pane, far enough over to be its own column.
            for k in 0..<3 {
                lines.append(OCRLine(text: g.pick(Self.proseWords), bbox: CGRect(x: 600, y: CGFloat(k * 20), width: 80, height: 16),
                                     confidence: 0.95, cellWidth: 7, cellVariation: 0.2))
            }
        }
        // A faint line now and then anywhere in the order.
        if g.below(4) == 0, !lines.isEmpty { lines[g.below(lines.count)].confidence = 0.1 }
        return lines
    }

    /// The lines the text output prints (rendered at the floor) that the mask leaves showing
    /// and that are not, whole and in order, lines of the redacted text output. The oracle is
    /// the real text output (`Layout.text` of the real render, the real redactor), not anything
    /// the mask computes. Fence lines are not in the image and are skipped.
    private func leaks(_ lines: [OCRLine], _ r: Redactor, backstop: Bool, floor: Float = 0.3) -> [String] {
        let shown = Layout.render(lines.filter { $0.confidence >= floor })
        let page = Layout.text(shown)
        let red = r.redact(page).text
        if red == page { return [] }
        var options = Masker.FlagOptions()
        options.backstop = backstop
        let boxes = Masker.boxes(layout: Layout.render(lines), plain: [lines, lines], textOutput: shown,
                                 redactor: r, minConfidence: floor, options: options)
        let after = red.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { Array($0) }
        var j = 0
        var bad: [String] = []
        for part in Layout.textParts(shown) {
            guard let i = part.line, !boxes.contains(where: { Masker.covered(shown[i].bbox, by: $0.rect) }) else { continue }
            let want = Array(part.text.utf8)
            var k = j
            while k < after.count, after[k] != want { k += 1 }
            if k == after.count { bad.append(part.text) } else { j = k + 1 }
        }
        return bad
    }

    private struct FuzzCount { var pages = 0, redacting = 0, leaking = 0, fenced = 0 }

    /// Pages under one or two random rules (plus the builtins) until `pages` pages, or until
    /// `redacting` of them redact.
    private func fuzz(seed: UInt64, pages: Int = .max, redacting: Int = .max, backstop: Bool) throws -> FuzzCount {
        var g = LCG(s: seed)
        var c = FuzzCount()
        while c.pages < pages, c.redacting < redacting {
            let lines = page(&g)
            var pats = [g.pick(Self.fencePatterns)]
            if g.below(2) == 0 { let p = g.pick(Self.fencePatterns); if p != pats[0] { pats.append(p) } }
            let r = try redactor(pats.enumerated().map { ["name": $0.offset == 0 ? "SPAN" : "R2", "pattern": $0.element] })
            c.pages += 1
            let shown = Layout.render(lines.filter { $0.confidence >= 0.3 })
            let text = Layout.text(shown)
            if text.contains("```") { c.fenced += 1 }
            guard r.redact(text).text != text else { continue }
            c.redacting += 1
            let bad = leaks(lines, r, backstop: backstop)
            if !bad.isEmpty {
                c.leaking += 1
                if c.leaking <= 3 { print("leak (backstop \(backstop)): rules \(pats) page \(text.debugDescription) showing \(bad)") }
            }
        }
        print("fence fuzz: seed \(seed) backstop \(backstop ? "on" : "off"): \(c.pages) pages, \(c.fenced) fenced, \(c.redacting) redact, \(c.leaking) leak")
        return c
    }

    /// The line-up alone (backstop off) against the real text output: 654 redacting pages, as
    /// in the review's geometry fuzz, then a larger seeded run.
    func testGeometryFuzzLeaksNothingWithTheBackstopOff() throws {
        XCTAssertEqual(try fuzz(seed: 148, redacting: 654, backstop: false).leaking, 0)
    }

    func testGeometryFuzzLeaksNothingWithTheBackstopOn() throws {
        XCTAssertEqual(try fuzz(seed: 148, redacting: 654, backstop: true).leaking, 0)
    }

    /// The larger seeded run, both ways. About a minute in a debug build, so it runs when
    /// CHEAPSHOT_LARGE_FUZZ=1 is set (CHE-148 records its counts).
    func testLargeGeometryFuzzLeaksNothing() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1", "set CHEAPSHOT_LARGE_FUZZ=1")
        XCTAssertEqual(try fuzz(seed: 14_800, pages: 5000, backstop: false).leaking, 0)
        XCTAssertEqual(try fuzz(seed: 14_800, pages: 5000, backstop: true).leaking, 0)
        XCTAssertEqual(try fuzz(seed: 2_026_148, pages: 8000, backstop: false).leaking, 0)
        XCTAssertEqual(try fuzz(seed: 2_026_148, pages: 8000, backstop: true).leaking, 0)
    }
}

