// Swift. CHE-817, Fable final review finding 5: a seeded differential test between the text
// output and `cheapshot mask`. For random banded pages (keys and values split across boxes, a few
// px of y jitter, boxes two rows tall, faint lines, monospace runs, readings the band merge set
// aside, main's page sometimes missing a line so the text path guard flips), the whole
// `Masker.mask` loop runs on scripted OCR, and every page line the text output changed, on the
// page it prints, must lie under paint. A refusal (`Masker.Failure`) is fail closed, not a leak,
// and is counted apart.
//
// Default: 40 pages, about 6 s in a debug build (pages 15 and 28 leaked before the fix). More:
// CHEAPSHOT_MASK_FUZZ_N=<pages>, or CHEAPSHOT_LARGE_FUZZ=1 for 2,000. Each seed names one page.
//
// Secret-shaped values are joined from two halves at runtime, so no whole fake secret sits here.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskTextParityFuzzTests: XCTestCase {
    private static var pages: Int {
        let env = ProcessInfo.processInfo.environment
        if let n = env["CHEAPSHOT_MASK_FUZZ_N"].flatMap(Int.init), n > 0 { return n }
        return env["CHEAPSHOT_LARGE_FUZZ"] == "1" ? 2_000 : 40
    }

    /// SplitMix64: a seed names one page.
    struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func chance(_ pct: Int) -> Bool { int(100) < pct }
        mutating func pick<T>(_ xs: [T]) -> T { xs[int(xs.count)] }
    }

    static let pw = "hunter" + "2xyz", api = "Zq7mW2" + "xK9pLt", tok = "abcdef" + "123456"
    static let bearer = "abcdefghijklmnop" + "qrstuvwxyz012345", acct = "1234567" + "8901"
    static let b64 = "YWxhZGRpbjpv" + "cGVuc2VzYW1l"
    static let keys = ["password:", "export API_KEY=", "token=", "Authorization:", "Bearer", "Basic", "account", "acct",
                       "secret:", "pass", "word:", ":", "=", "password", "api_key", "Cookie:", "--password", "pass" + "word"]
    static let values = [pw, api, tok, bearer, acct, "12345678" + "901", b64, "bob:" + pw]
    static let fillers = ["Name", "bob", "next line", "(optional)", "~", "# prod", "398", "612", "3004", "GET", "/api",
                          "hello world", " ", "exp0rt APl KEY", "Zq7"]

    static func word(_ g: inout RNG) -> String {
        let r = g.int(10)
        return r < 4 ? g.pick(keys) : r < 7 ? g.pick(values) : g.pick(fillers)
    }

    /// One page: `lines` as the banded read sees them, `alts` the readings the checked read set
    /// aside, `maskAlts` the ones mask's own banded passes set aside (usually the same, sometimes
    /// none: finding 2), and `main` main's unbanded page (sometimes a line short, so it can flip).
    struct Page { var lines: [OCRLine]; var alts: [OCRLine]; var maskAlts: [OCRLine]; var main: [OCRLine] }

    /// The reviewer's page generator (FableFuzz817Tests), plus `maskAlts` and `main`.
    static func page(_ g: inout RNG) -> Page {
        let faint = g.chance(50), mono = g.chance(70)
        var lines: [OCRLine] = []
        var y: CGFloat = 100
        if mono, g.chance(40) {
            for i in 0 ..< 3 + g.int(2) {
                lines.append(OCRLine(text: "let x\(i) = call(\(i))", bbox: CGRect(x: 40, y: y, width: 160, height: 16),
                                     confidence: 1, cellWidth: 9.6, cellVariation: 0.01))
                y += 20
            }
            y += CGFloat(g.pick([4, 20, 40]))
        }
        for _ in 0 ..< 1 + g.int(4) {
            var x = CGFloat(g.pick([40, 40, 40, 200]))
            let monoRow = mono && g.chance(25)
            for _ in 0 ..< 1 + g.int(6) {
                let t = word(&g)
                let w = max(9, CGFloat(t.count) * 9)
                let tall = g.chance(15)
                let dy = CGFloat(g.int(13) - 6) - (tall ? 10 : 0)
                let c: Float = faint && g.chance(15) ? 0.1 : 1
                lines.append(OCRLine(text: t, bbox: CGRect(x: x, y: y + dy, width: w, height: tall ? 36 : 16), confidence: c,
                                     cellWidth: monoRow ? 9 : nil, cellVariation: monoRow ? 0.01 : nil))
                x += w + CGFloat(g.pick([-3, 4, 4, 10, 14, 40, 120]))
            }
            y += CGFloat(g.pick([20, 24, 30, 44]))
        }
        var alts: [OCRLine] = []
        if !lines.isEmpty {
            for _ in 0 ..< g.int(3) {
                let base = g.pick(lines).bbox
                let t = g.chance(60) ? g.pick(values) : word(&g)
                var b = base.offsetBy(dx: CGFloat(g.int(5) - 2), dy: CGFloat(g.int(5) - 2))
                if g.chance(30) { b.size.width = max(9, CGFloat(t.count) * 9) }
                if g.chance(25) { b.origin.x = base.maxX + CGFloat(g.pick([4, 10, 40])); b.size.width = max(9, CGFloat(t.count) * 9) }
                alts.append(OCRLine(text: t, bbox: b, confidence: g.chance(50) ? 0.9 : 0.5))
            }
        }
        if g.chance(50) { lines.shuffle(using: &g) }
        let maskAlts = g.chance(20) ? [] : alts
        var main = lines
        if !main.isEmpty, g.chance(25) { main.remove(at: g.int(main.count)) }
        return Page(lines: lines, alts: alts, maskAlts: maskAlts, main: main)
    }

    static let image: CGImage = {
        // Wide enough for the widest row, just over one band tall so the read is banded.
        let ctx = CGContext(data: nil, width: 3000, height: Bands.height + 88, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return ctx.makeImage()!
    }()

    enum Outcome: Equatable { case clean, hit, refused, leak([String]) }

    /// One page through `Masker.mask`, checked against the text output `Pipeline.readImage` prints.
    static func check(_ p: Page, floor: Float = 0.3) -> Outcome {
        let redactor = Redactor(), redaction = Pipeline.Redaction.redact(redactor)
        let shown = Layout.render(p.lines.filter { $0.confidence >= floor })
        let mainShown = Layout.render(p.main.filter { $0.confidence >= floor })
        var checked = OCR.CheckedLayout(lines: shown, retried: false, screenshotLike: true, thin: false)
        checked.alternates = p.alts
        let ocr = Masker.OCRSource(
            checked: { _, _ in checked }, layout: { _ in Layout.render(p.main) }, plain: { _, _ in p.main },
            bandedLayout: { _ in Layout.render(p.lines) },
            bandedPlain: { img, _ in OCRResult(lines: p.lines, width: img.width, height: img.height, alternates: p.maskAlts) },
            floor: { _, _ in shown }, mainFloor: { _, _ in mainShown })
        // The text output's page and its redaction.
        let readings = Pipeline.redactRowsReadings(shown, alternates: p.alts, with: redaction)
        var page = shown, out = readings.crossed
        if let flip = Pipeline.guardFlip(main: mainShown, alternates: p.alts, banded: shown, bandedRedacted: readings.plain.text,
                                         redaction: redaction) {
            page = mainShown
            out = flip
        }
        let parts = Layout.textParts(page)
        // A page with every line under the floor prints "", which `split` reads as one empty line.
        let after = parts.isEmpty ? [] : out.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // The row and alternates passes keep the line count; only a multi-line rule would not,
        // and these pages use the built-in rules, which match inside one line.
        guard after.count == parts.count else { return .leak(["the text output changed its line count"]) }
        let changed = parts.indices.compactMap { k in parts[k].line.flatMap { after[k] != parts[k].text ? $0 : nil } }
        let result: MaskResult
        do { result = try Masker.mask(image, redactor: redactor, minConfidence: floor, ocr: ocr) } catch is Masker.Failure { return .refused } catch {
            return .leak(["threw \(error)"])
        }
        let paint = result.boxes.map { Masker.painted($0.rect, width: image.width, height: image.height) }
        let left = changed.filter { !Masker.coveredByPaint(page[$0].bbox, painted: paint) }
            .map { "\"\(page[$0].text)\" @\(page[$0].bbox)" }
        if !left.isEmpty { return .leak(left) }
        return changed.isEmpty ? .clean : .hit
    }

    static func show(_ p: Page) -> String {
        func l(_ x: OCRLine) -> String {
            "  \"\(x.text)\" (\(x.bbox.minX), \(x.bbox.minY), \(x.bbox.width), \(x.bbox.height)) c \(x.confidence)"
                + (x.cellWidth != nil ? " mono" : "")
        }
        return (["lines:"] + p.lines.map(l) + ["alts:"] + p.alts.map(l) + ["mask alts: \(p.maskAlts.count)", "main: \(p.main.count) lines"])
            .joined(separator: "\n")
    }

    /// Every line the text output changed lies under mask's paint, on every seeded page.
    func testEveryLineTheTextOutputChangedIsPainted() {
        var hits = 0, refused = 0, leaks: [String] = []
        for i in 0 ..< Self.pages {
            let seed = 817 &+ UInt64(i) &* 7919
            var g = RNG(s: seed)
            let p = Self.page(&g)
            switch Self.check(p) {
            case .clean: break
            case .hit: hits += 1
            case .refused: refused += 1
            case .leak(let left):
                if leaks.count < 3 { leaks.append("seed \(seed): \(left)\n\(Self.show(p))") } else { leaks.append("seed \(seed)") }
            }
        }
        print("MaskTextParityFuzz: pages \(Self.pages), with a text hit \(hits), refused \(refused), leaking \(leaks.count)")
        XCTAssertTrue(leaks.isEmpty, leaks.joined(separator: "\n"))
        XCTAssertGreaterThan(hits, Self.pages / 10, "the generator still makes pages the text output redacts")
    }
}
