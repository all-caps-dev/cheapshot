// Swift. Synthetic large captures for the banded OCR work (CHE-133, CHE-203): the four shapes
// the CHE-133 card measured (accurate vs fast line counts, unredacted): a 2880x5800 retina page
// (82 vs 140), a 1440x4840 page with a 15 px body (26 vs 239), a 1440x9640 page (29 vs 476) and
// a 1920x1080 Menlo 13 px terminal (31 vs 52). The card's own probe fixtures are gone, so these
// are rebuilt in code: rows of deterministic prose (or code for the terminal), with a planted
// fake token on the top row, the bottom row, every row that crosses a band edge for any band
// height in `edgeHeights`, and every row that sits mid-overlap for those heights.
//
// The tokens are assembled at runtime (join marker as in MaskDifferentialTests.swift:28-30), so
// no whole secret-shaped string sits in this file. Each token avoids 0/O and 1/l/I. G1 (2026-11-30)
// showed that is not enough: at 15 px Vision still swaps g/q/a, j/i, w/W, drops the underscore
// and returns Cyrillic lookalikes, on lines it otherwise reads.
import Foundation
import CoreGraphics
import CoreText
@testable import CheapshotCore

struct BandingFixture {
    let name: String
    let image: CGImage
    /// Ink box of every drawn text row, top-left pixels, top to bottom.
    let rows: [CGRect]
    /// The planted tokens and the ink box of the row each sits on.
    let tokens: [(text: String, row: CGRect)]
    /// Lines of a two-line secret (top line, bottom line) when one was planted.
    let pairs: [(top: String, bottom: String, rows: (CGRect, CGRect))]
    /// The headline's text and ink box, when one was drawn.
    let headline: (text: String, row: CGRect)?
}

enum BandingFixtures {
    static let m = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: m, with: "") }

    /// Digits and letters OCR does not confuse with each other.
    private static let safe = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz")

    /// The k-th planted token: `ghp_` plus 28 safe characters, unique per k. Matches the
    /// GITHUB_PAT rule (`Rule.swift:117`).
    static func token(_ k: Int) -> String {
        var g = LCG(s: UInt64(1000 + k))
        let tail = (0..<20).map { _ in safe[g.below(safe.count)] }
        let id = String([safe[(k / safe.count) % safe.count], safe[k % safe.count]])
        return assemble("ghp_" + m + "Fake" + id + "Tq" + String(tail))
    }

    /// The headline's secret: short enough for 1440 px at 240 px, with ascenders and descenders.
    static let headlineText = assemble("jp@" + m + "kyg.io")

    struct LCG {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func pick<T>(_ a: [T]) -> T { a[below(a.count)] }
    }

    private static let words = ["the", "release", "notes", "describe", "how", "redaction", "works", "on", "every", "capture",
                                "window", "settings", "account", "profile", "network", "server", "update", "message", "archive",
                                "project", "status", "with", "and", "from", "into", "after", "before", "should", "would", "never",
                                "pipeline", "summary", "terminal", "browser", "history", "invoice", "calendar", "meeting",
                                "quarterly", "results", "customer", "support", "ticket", "review", "branch", "commit", "deploy"]
    private static let codeWords = ["let", "var", "func", "return", "if", "else", "guard", "for", "in", "while", "try",
                                    "self.count", "items[i]", "value", "result", "error", "nil", "true", "false", "=", "==",
                                    "+=", "{", "}", "(x)", "map", "filter", "reduce", "print(x)", "path", "url", "data"]

    struct Spec {
        var name: String
        var width: Int
        var height: Int
        var font: String
        var px: CGFloat
        var pitch: CGFloat
        var margin: CGFloat
        var code: Bool = false
        var headline: Bool = false
        /// Whether the whole-image accurate pass is expected to be thin (plan 2R, R3): true for
        /// the tall pages, false for the Menlo control, whose whole pass already reads every row.
        var wholeThin: Bool = true
    }

    /// The four card shapes. Pitches chosen so the row counts sit near the card's fast counts.
    static let specs: [Spec] = [
        Spec(name: "retina-2880x5800", width: 2880, height: 5800, font: "Helvetica", px: 24, pitch: 40, margin: 120, headline: true),
        Spec(name: "page-1440x4840-15px", width: 1440, height: 4840, font: "Helvetica", px: 15, pitch: 20, margin: 60, headline: true),
        Spec(name: "page-1440x9640", width: 1440, height: 9640, font: "Helvetica", px: 15, pitch: 20, margin: 60, headline: true),
        Spec(name: "menlo-1920x1080-13px", width: 1920, height: 1080, font: "Menlo", px: 13, pitch: 20, margin: 24, code: true,
             headline: true, wholeThin: false),
    ]

    /// Reported, not gating (plan 2R): a wide capture, to see whether the small-text floor
    /// follows band width.
    static let extraSpecs: [Spec] = [
        Spec(name: "wide-5120x2880-26px", width: 5120, height: 2880, font: "Helvetica", px: 26, pitch: 44, margin: 160, headline: true),
    ]

    /// Band edges a two-line pair straddles: the first interior edge for each G1 height.
    static let pairEdges = [1024, 768, 512]

    /// The k-th pair's second line: no built-in rule matches it, so only a cross-line rule
    /// keyed on the first line ("pair begins here") can redact it.
    static func pairValue(_ k: Int) -> String {
        var g = LCG(s: UInt64(7000 + k))
        return "pairvalue" + String((0..<14).map { _ in safe[g.below(safe.count)] })
    }
    static let pairTop = "pair begins here"

    /// Band heights whose edge and mid-overlap rows get a token (G1's matrix).
    static let edgeHeights = [1024, 768, 512, 384]
    static let overlap = 192

    /// Interior band edges and mid-overlap rows for height `h` over an image `height` tall:
    /// stride h - overlap, last band anchored to the bottom (the Bands.plan shape).
    static func edgeRows(height: Int, h: Int) -> [Int] {
        guard height > h else { return [] }
        let stride = h - overlap
        var tops: [Int] = []
        var t = 0
        while t + h < height { tops.append(t); t += stride }
        tops.append(height - h)
        var ys: [Int] = []
        for (a, b) in zip(tops, tops.dropFirst()) {
            ys.append(a + h)                       // bottom edge of band a, inside band b
            ys.append(b)                           // top edge of band b, inside band a
            ys.append((b + a + h) / 2)             // mid-overlap
        }
        return ys
    }

    static func make(_ spec: Spec, edgeHeights: [Int] = edgeHeights, pairEdges: [Int] = pairEdges) -> BandingFixture {
        let w = spec.width, h = spec.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let ink = CGColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1)
        let font = CTFontCreateWithName(spec.font as CFString, spec.px, nil)

        // Draw one line with its baseline `baseline` px from the top; returns its ink box.
        func draw(_ s: String, baseline: CGFloat, font f: CTFont) -> CGRect {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: f,
                                                                  kCTForegroundColorAttributeName as NSAttributedString.Key: ink])
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: spec.margin, y: CGFloat(h) - baseline)
            let b = CTLineGetImageBounds(line, ctx)
            CTLineDraw(line, ctx)
            return CGRect(x: b.minX, y: CGFloat(h) - b.maxY, width: b.width, height: b.height)
        }
        func lineWidth(_ s: String) -> CGFloat {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attr), nil, nil, nil))
        }

        var g = LCG(s: UInt64(w * 31 + h))
        var rows: [CGRect] = []
        var tokens: [(String, CGRect)] = []
        var pairs: [(String, String, (CGRect, CGRect))] = []
        var headline: (String, CGRect)?
        var y = spec.margin
        if spec.headline {
            // A 240 px headline holding a secret (an address the EMAIL rule redacts): its ink,
            // with ascender and descenders, is taller than the 192 px overlap, so a band read
            // always cuts it and only the whole pass can read it whole (plan rule 5).
            let big = CTFontCreateWithName("Helvetica-Bold" as CFString, 240, nil)
            let text = headlineText
            let box = draw(text, baseline: y + 200, font: big)
            headline = (text, box)
            y += 300
        }

        var targets = Set<Int>()
        for eh in edgeHeights { for e in edgeRows(height: h, h: eh) { targets.insert(e) } }
        let pairTargets = Set(pairEdges)
        let maxWidth = CGFloat(w) - 2 * spec.margin
        var k = 0
        var first = true
        while y + spec.pitch < CGFloat(h) - spec.margin {
            let top = y, bottom = y + spec.pitch
            let isLast = y + 2 * spec.pitch >= CGFloat(h) - spec.margin
            let hitsEdge = targets.contains { $0 >= Int(top) && $0 < Int(bottom) }
            // A two-line secret whose band edge falls in the second line's row: that line is
            // cut in the band above and whole in the band below.
            if pairTargets.contains(where: { $0 >= Int(bottom) && $0 < Int(bottom + spec.pitch) }) {
                let a = pairTop, b = pairValue(k)
                let ra = draw(a, baseline: y + spec.px, font: font)
                let rb = draw(b, baseline: y + spec.pitch + spec.px, font: font)
                rows += [ra, rb]
                pairs.append((a, b, (ra, rb)))
                y += 2 * spec.pitch
                k += 1
                continue
            }
            if first || isLast || hitsEdge {
                let tok = token(k)
                let s = (spec.code ? "let key = \"" + tok + "\"" : "token " + tok + " for the build")
                let r = draw(s, baseline: y + spec.px, font: font)
                rows.append(r)
                tokens.append((tok, r))
            } else {
                var s = ""
                let target = maxWidth * (0.55 + 0.4 * CGFloat(g.below(100)) / 100)
                while true {
                    let wd = g.pick(spec.code ? codeWords : words)
                    let next = s.isEmpty ? wd : s + " " + wd
                    if lineWidth(next) > target { break }
                    s = next
                }
                if spec.code { s = String(repeating: " ", count: 2 * g.below(4)) + s }
                rows.append(draw(s, baseline: y + spec.px, font: font))
            }
            first = false
            y += spec.pitch
            k += 1
        }
        return BandingFixture(name: spec.name, image: ctx.makeImage()!, rows: rows,
                              tokens: tokens.map { (text: $0.0, row: $0.1) },
                              pairs: pairs.map { (top: $0.0, bottom: $0.1, rows: $0.2) },
                              headline: headline.map { (text: $0.0, row: $0.1) })
    }
}
