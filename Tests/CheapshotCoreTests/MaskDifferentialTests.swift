// Swift. The mask differential (CHE-150, CHE-152): the live `Masker` against the frozen copy of
// main (`Frozen/MaskerMainCE8487D.swift`) on seeded random pages. Level 1 compares the pure half
// (`boxes`), which must stay equal as arrays. Level 2 runs the whole `mask` loop through a
// scripted OCR that answers by pixel: a line is gone from a re-read once the pixel at its box
// centre is black. One page in ten also scripts a "phantom": a line under the floor wholly
// inside a painted box, which real Vision has not been seen to produce (CHE-152).
//
// Rule: the branch never paints less than main. A loss is a main box no branch box covers, or a
// main `.redacted` box covered only by `.lowConfidence` boxes. Zero allowed. On pages with no
// phantom, the loop's boxes and rounds must equal main's. On phantom pages the branch may paint
// more, or throw `.unconfirmed` where main returned (fail closed); both are counted and printed.
//
// CHE-64 arm: every page, phantom pages and pages with lines under the floor included, runs once
// more with some of its confidence-0 pass sets blanked (`Calls`), the way a cold or failed Vision
// request comes back: the first read's set, one re-read, two, every re-read, or every set from
// the first read on (`blankFrom = 0`). The pattern comes from a second generator, so the page
// stream and the counts above are unchanged. The branch may paint more or throw `.unconfirmed`
// where main returned; it never returns where main threw, and never paints less. With every set
// blanked, no confidence-0 pass ever answers, so the branch never returns a copy at all. With
// only the first read's set blanked, the branch re-runs it and must give exactly its own
// unblanked answer; it is held to that, not to blanked main, whose degraded path (checked lines
// painted first, then a re-read of a copy only it made) can paint boxes main's own healthy read
// never would. Those runs are counted apart, not as losses. The same degraded path can also
// spend a round main's healthy read never needed and run out of rounds; where blanked main throws
// and the branch returns, the branch's copy must equal main's own unblanked copy exactly (boxes and
// rounds), and those runs are counted apart too. Any other return where main threw fails. On
// phantom pages, a run in this class may lose no `.redacted` box against main's unblanked run;
// the same count against blanked main is reported, not asserted (its degraded path marks lines
// `.redacted` that main's healthy read does not).
//
// 3,000 pages by default; 20,000 when CHEAPSHOT_LARGE_FUZZ=1 (the switch MaskFenceLayoutTests uses).
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskDifferentialTests: XCTestCase {
    private static let floor: Float = 0.3

    // MARK: - fake secrets, assembled at runtime

    /// Swift: the same join marker as `GoldenTests.joinMarker` (that type lives in another test
    /// target, so it is not reachable here). Deleted at runtime, so no whole secret-shaped
    /// string sits in this file.
    static let m = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: m, with: "") }
    static let password = assemble("password: hunter2" + m + "secret9")
    static let mail = assemble("mail bob@" + m + "example.com now")

    // MARK: - the page generator (MaskFenceLayoutTests.page, :200-226, with its word lists)

    struct LCG {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func pick<T>(_ a: [T]) -> T { a[below(a.count)] }
    }

    /// MaskFenceLayoutTests.swift:188-195.
    private static let monoWords = ["alpha111", "bravo222", "charlie1", "delta444", "echo3333", "xx", "", "alpha", "bravo", "zz123456", "[SPAN]ab"]
    private static let fenceProseWords = ["alpha", "bravo", "charlie", "intro line", "outro words", "header", "zz123", "x", "[SPAN]",
                                          "", " ", password, mail, "tail alpha", "bravo head"]
    private static let fencePatterns = [
        #"alpha\n[^\n]*\ncharlie"#, #"bravo[^\n]*\n"#, #"\nalpha"#, "[0-9]\\n```", "```\\n[a-z]", #"(?s)alpha.*?charlie"#,
        #"alpha\s+bravo"#, #"alpha\nbravo\ncharlie"#, #"bravo\n"#, #"\ncharlie"#, "4\\n```\\n[a-z]", #"x\nalpha"#,
        #"(?<=```\n)alpha\w*"#, #"\n\s*\n"#, #"\w+\n```"#, "```\\n```", #"header\n[^\n]*\n[^\n]*zz"#, #"(?m)^```$"#,
    ]
    /// MaskSpanTests.swift:523-537.
    private static let spanVocab = ["alpha", "bravo", "charlie", "delta", "x", "xx", "x", "ALPHA", "Bravo", "tail alpha",
                                    "bravo head", "[SPAN]", "[R2]", "caf\u{00E9}", "cafe\u{0301}", "\u{200B}", "```", "~~~",
                                    password, mail, "header", "zz123", "clean"]
    private static let spanBlanks = ["", "", " ", "\t", "\u{00A0}", "\r"]
    private static let spanPatterns = [
        #"alpha\nbravo\ncharlie"#, #"alpha\nbravo"#, #"x\nalpha"#, #"bravo\n"#, #"\nbravo\ncharlie\n"#,
        #"(?s)alpha.*?charlie"#, #"(?m)^x$\n^xx$"#, #"xx\n(?:[^\n]*\n){1,3}?delta"#, #"alpha\s+bravo\s+charlie"#,
        #"x\nx"#, #"\[SPAN\]\nbravo\ncharlie"#, #"café\nalpha"#, #"(?<=header\n)zz\d+"#, #"delta\n(?=x)"#,
        #"clean\nclean\nclean"#, #"a\nb"#, #"password[^\n]*\nalpha\nbravo"#, #"(?-i)alpha\nbravo\ncharlie"#,
    ]
    private static let spanBlankPatterns = [
        #"alpha\n\nbravo"#, #"alpha\n\s*\nbravo\ncharlie"#, #"(?<=header\n\n)zz\d+"#, #"x\n[ \t]*\nxx\n[ \t]*\ndelta"#,
    ]
    private static let proseWords = fenceProseWords + spanVocab + spanBlanks
    private static let patterns = fencePatterns + spanPatterns + spanBlankPatterns

    private func prose(_ text: String, row: Int, confidence: Float = 0.95) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 0, y: CGFloat(row * 20), width: max(7, CGFloat(text.count) * 7.5), height: 16),
                confidence: confidence, cellWidth: 7, cellVariation: 0.2)
    }

    private func mono(_ text: String, row: Int, indent: Int = 0) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: CGFloat(indent * 8), y: CGFloat(row * 20), width: max(8, CGFloat(text.count) * 8), height: 16),
                confidence: 0.95, cellWidth: 8, cellVariation: 0.01)
    }

    /// One page: rows of prose, monospace runs, blanks, faint lines and sometimes a right pane.
    /// The shape of MaskFenceLayoutTests.page, over the wider word list above.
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
            for k in 0..<3 {
                lines.append(OCRLine(text: g.pick(Self.proseWords), bbox: CGRect(x: 600, y: CGFloat(k * 20), width: 80, height: 16),
                                     confidence: 0.95, cellWidth: 7, cellVariation: 0.2))
            }
        }
        if g.below(4) == 0, !lines.isEmpty { lines[g.below(lines.count)].confidence = 0.1 }
        return lines
    }

    // MARK: - scripted OCR that answers by pixel

    /// A white canvas big enough for every line of `lines`.
    static func canvas(for lines: [OCRLine], width: Int = 720) -> CGImage {
        let h = Int((lines.map(\.bbox.maxY).max() ?? 0) + 30)
        let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: h))
        return ctx.makeImage()!
    }

    /// Reads pixels straight from the image's bytes (both the canvas and `Masker.paint` make
    /// 8-bit RGBA, top row first). One copy per image: `mask` asks about the same image several
    /// times in a round, so the bytes are kept, with the image held so its identity stays valid.
    final class Pixels {
        private var cache: [(image: CGImage, bytes: [UInt8])] = []
        func isBlack(_ image: CGImage, at r: CGRect) -> Bool {
            let bytes: [UInt8]
            if let hit = cache.first(where: { $0.image === image }) { bytes = hit.bytes } else {
                let data = image.dataProvider!.data! as Data
                bytes = [UInt8](data)
                cache.append((image, bytes))
            }
            let x = Int(r.midX), y = Int(r.midY)
            guard x >= 0, y >= 0, x < image.width, y < image.height else { return false }
            let o = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
            return bytes[o] < 40 && bytes[o + 1] < 40 && bytes[o + 2] < 40
        }
    }

    /// What one scripted page answers. `phantom`, when set, is a line under the floor that every
    /// confidence-0 pass (layout and plain) reads once the pixel at `phantomHome`'s centre is
    /// black: a read wholly inside paint. The checked read is at the floor, so it never has it.
    struct Script {
        var lines: [OCRLine]
        var phantom: OCRLine? = nil
        var phantomHome: CGRect = .zero
        /// The thin arm (CHE-133): what the checked read reports as `thin`.
        var thin = false
        let pixels = Pixels()
        /// How many times the scripted `floor` read ran (CHE-152's pins count it).
        var floorReads: Counter = Counter()
        final class Counter { var n = 0 }

        func visible(_ img: CGImage, phantoms: Bool) -> [OCRLine] {
            var v = lines.filter { !pixels.isBlack(img, at: $0.bbox) }
            if phantoms, let p = phantom, pixels.isBlack(img, at: phantomHome) { v.append(p) }
            return v
        }

        var ocr: Masker.OCRSource {
            Masker.OCRSource(
                checked: { img, f in
                    OCR.CheckedLayout(lines: Layout.render(visible(img, phantoms: false).filter { $0.confidence >= f }),
                                      retried: false, screenshotLike: true, thin: thin)
                },
                layout: { img in Layout.render(visible(img, phantoms: true)) },
                plain: { img, _ in visible(img, phantoms: true) },
                // The scripted page has no band misses: the banded passes see what main's see.
                bandedLayout: { img in Layout.render(visible(img, phantoms: true)) },
                bandedPlain: { img, _ in OCRResult(lines: visible(img, phantoms: true), width: img.width, height: img.height) },
                // The masked copy's text output at the floor (CHE-152): never the phantom.
                floor: { img, f in
                    floorReads.n += 1
                    return Layout.render(visible(img, phantoms: false).filter { $0.confidence >= f })
                },
                // Main's unbanded page at the floor: the same page here, since nothing is band-only.
                mainFloor: { img, f in Layout.render(visible(img, phantoms: false).filter { $0.confidence >= f }) })
        }
    }

    /// Swift: counts every OCR call one `mask` run makes, and blanks chosen pass sets (CHE-64).
    /// A pass set is one layout call and the plain calls after it; set 0 is the first read on
    /// the original, set 1 the first re-read of a masked copy, and so on. A blanked set's layout
    /// and plain passes come back empty, the way a cold or failed Vision request does. The
    /// checked and floor reads are never blanked: the checked read's own cold retry is
    /// `OCRRetryTests`' business, and this wraps whatever it answers.
    final class Calls {
        var checked = 0, layout = 0, plain = 0, floor = 0
        /// Sets that come back empty, and, when set, every set from this one on.
        var blank: Set<Int> = []
        var blankFrom: Int? = nil
        /// The set the latest layout call opened.
        var set: Int { layout - 1 }
        func isBlank(_ k: Int) -> Bool { blank.contains(k) || blankFrom.map { k >= $0 } == true }
        func reset() { checked = 0; layout = 0; plain = 0; floor = 0 }
        /// CHE-209: sets that come back with one stray speck in the corner and nothing else.
        var speck: Set<Int> = []
        /// CHE-209: sets that keep only the lines whose box passes the test (a partial read).
        var keep: [Int: (CGRect) -> Bool] = [:]
        static let speckLine = OCRLine(text: ".", bbox: CGRect(x: 1, y: 1, width: 3, height: 3), confidence: 0.2)
    }

    /// `base` with every call counted in `calls` and the sets `calls` names blanked.
    static func counted(_ base: Masker.OCRSource, _ calls: Calls) -> Masker.OCRSource {
        Masker.OCRSource(
            checked: { img, f in calls.checked += 1; return try base.checked(img, f) },
            layout: { img in
                calls.layout += 1
                let lines = try base.layout(img)
                if calls.speck.contains(calls.set) { return Layout.render([Calls.speckLine]) }
                if let k = calls.keep[calls.set] { return lines.filter { k($0.bbox) } }
                return calls.isBlank(calls.set) ? [] : lines
            },
            plain: { img, c in
                calls.plain += 1
                let lines = try base.plain(img, c)
                if calls.speck.contains(calls.set) { return [Calls.speckLine] }
                if let k = calls.keep[calls.set] { return lines.filter { k($0.bbox) } }
                return calls.isBlank(calls.set) ? [] : lines
            },
            // Banded reads pass through uncounted: B's call counts are for unbanded images (CHE-133).
            bandedLayout: base.bandedLayout, bandedPlain: base.bandedPlain,
            floor: { img, f in calls.floor += 1; return try base.floor(img, f) },
            mainFloor: base.mainFloor)
    }

    // MARK: - comparison

    /// Main boxes the branch does not cover, or covers only with `.lowConfidence` when main
    /// painted them `.redacted`.
    static func losses(main: [MaskBox], branch: [MaskBox]) -> Int {
        main.filter { m in
            let cover = branch.filter { Masker.covered(m.rect, by: $0.rect) }
            if cover.isEmpty { return true }
            return m.reason == .redacted && !cover.contains { $0.reason == .redacted }
        }.count
    }

    enum Outcome: Equatable {
        case result(boxes: [MaskBox], rounds: Int)
        case threw(Masker.Failure.Kind, String)
    }

    static func run(_ body: () throws -> MaskResult) -> Outcome {
        do {
            let r = try body()
            return .result(boxes: r.boxes, rounds: r.rounds)
        } catch let f as Masker.Failure {
            return .threw(f.kind, f.message)
        } catch {
            return .threw(.error, "\(error)")
        }
    }

    struct Counts: CustomStringConvertible {
        var pages = 0, redacting = 0, level1Mismatch = 0, losses = 0
        var plain = 0, plainEqual = 0
        var phantom = 0, phantomEqual = 0, phantomPaintsMore = 0, phantomUnconfirmed = 0, phantomOther = 0
        /// Phantom pages where the branch's loop read the masked copy at the floor (CHE-152's guard ran).
        var phantomFloorRead = 0
        /// Pages with no phantom where the floor read ran: must stay 0 (no extra read).
        var plainFloorRead = 0
        /// The CHE-64 arm: blanked runs, and how the branch compared with main on them.
        var empty = 0, emptyEqual = 0, emptyPaintsMore = 0, emptyUnconfirmed = 0, emptyBothThrow = 0
        var emptyReturnsWhereMainThrew = 0, emptyOther = 0
        /// Blanked runs on phantom pages, and runs with every pass set blanked (`blankFrom = 0`),
        /// with how many of those returned a copy on the branch (must stay 0) and on main.
        var emptyPhantom = 0, allBlank = 0, allBlankReturned = 0, allBlankMainReturned = 0
        /// Runs with only the first read's set blanked whose re-run gave the branch's own unblanked
        /// answer, and how many of those paint less than main blanked (main's degraded path).
        var firstRerunAsUnblanked = 0, firstRerunLessThanBlankedMain = 0
        /// Of those, runs that returned where blanked main threw, with the branch's copy equal to
        /// main's own unblanked copy (boxes and rounds): blanked main ran out of rounds.
        var firstRerunReturnsAsHealthyMain = 0
        /// Of those runs, on phantom pages: main `.redacted` boxes the branch does not cover with a
        /// `.redacted` box, against main's unblanked run (must stay 0) and against main blanked
        /// (reported, not asserted: blanked main's degraded path marks lines `.redacted` that its
        /// own healthy read does not, as on seed 152's fenced page).
        var firstRerunPhantom = 0, firstRerunPhantomRedactedLossHealthy = 0, firstRerunPhantomRedactedLossBlanked = 0
        var firstRerunPhantomRedactedOffenders = 0
        var description: String {
            "\(pages) pages, \(redacting) redact; level 1 mismatches \(level1Mismatch); losses \(losses); "
                + "no-phantom pages \(plain), equal to main \(plainEqual), floor reads on them \(plainFloorRead); "
                + "phantom pages \(phantom): guard read the floor on \(phantomFloorRead), equal \(phantomEqual), "
                + "branch paints more \(phantomPaintsMore), branch throws .unconfirmed where main returned \(phantomUnconfirmed), "
                + "other \(phantomOther); "
                + "blanked runs \(empty): equal \(emptyEqual), branch paints more \(emptyPaintsMore), "
                + "branch throws .unconfirmed where main returned \(emptyUnconfirmed), both throw \(emptyBothThrow), "
                + "branch returns where main threw \(emptyReturnsWhereMainThrew), other \(emptyOther); "
                + "blanked runs on phantom pages \(emptyPhantom); every set blanked \(allBlank): branch returned \(allBlankReturned), "
                + "main returned \(allBlankMainReturned); first read blanked and re-run to the unblanked answer \(firstRerunAsUnblanked), "
                + "of which paint less than blanked main \(firstRerunLessThanBlankedMain), "
                + "return where blanked main threw, equal to main unblanked \(firstRerunReturnsAsHealthyMain); "
                + "of those on phantom pages \(firstRerunPhantom): .redacted boxes lost against main unblanked "
                + "\(firstRerunPhantomRedactedLossHealthy), against main blanked \(firstRerunPhantomRedactedLossBlanked)"
        }
    }

    private func differential(seed: UInt64, pages: Int) throws -> Counts {
        var g = LCG(s: seed)
        // The CHE-64 arm's own generator, so `g`'s stream stays what it was.
        var eg = LCG(s: seed ^ 0x6_4)
        var c = Counts()
        for _ in 0..<pages {
            let lines = page(&g)
            // Half the pages: builtins only. The rest: one or two custom rules plus the builtins.
            let r: Redactor
            if g.below(2) == 0 {
                r = Redactor()
            } else {
                var pats = [g.pick(Self.patterns)]
                if g.below(2) == 0 { let p = g.pick(Self.patterns); if p != pats[0] { pats.append(p) } }
                r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject:
                    pats.enumerated().map { ["name": $0.offset == 0 ? "SPAN" : "R2", "pattern": $0.element] })))
            }
            // One page in ten scripts a phantom inside one line's box, read once that box is painted.
            var script = Script(lines: lines)
            if g.below(10) == 0, !lines.isEmpty {
                let home = lines[g.below(lines.count)].bbox
                script.phantom = OCRLine(text: g.pick(["zz zzz zz", "~~", "x", "wide faint zz zz zz zz"]),
                                         bbox: home.insetBy(dx: min(2, home.width / 4), dy: 2),
                                         confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
                script.phantomHome = home
            }
            c.pages += 1
            let shown = Layout.render(lines.filter { $0.confidence >= Self.floor })
            let text = Layout.text(shown)
            if r.redact(text).text != text { c.redacting += 1 }

            // Level 1: the pure half, with and without the text output's lines. Plain passes in
            // Vision's unsorted order: one as given, one reversed.
            let layout = Layout.render(lines)
            let plain = [lines, Array(lines.reversed())]
            for textOutput in [shown, []] {
                let live = Masker.boxes(layout: layout, plain: plain, textOutput: textOutput, redactor: r, minConfidence: Self.floor)
                let main = MaskerMainCE8487D.boxes(layout: layout, plain: plain, textOutput: textOutput, redactor: r, minConfidence: Self.floor)
                if live != main {
                    c.level1Mismatch += 1
                    if c.level1Mismatch <= 3 { print("level 1 mismatch: page \(lines.map(\.text)) text output \(textOutput.isEmpty ? "no" : "yes")") }
                }
                c.losses += Self.losses(main: main, branch: live)
            }

            // Level 2: the whole loop, same script for both.
            let image = Self.canvas(for: lines)
            let ocr = script.ocr
            let live = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            let main = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            if case let .result(mb, _) = main, case let .result(lb, _) = live { c.losses += Self.losses(main: mb, branch: lb) }
            if script.phantom == nil {
                c.plain += 1
                if script.floorReads.n > 0 { c.plainFloorRead += 1 }
                if live == main { c.plainEqual += 1 } else if c.plain - c.plainEqual <= 3 {
                    print("loop mismatch, no phantom: page \(lines.map(\.text)) main \(main) branch \(live)")
                }
            } else {
                c.phantom += 1
                if script.floorReads.n > 0 { c.phantomFloorRead += 1 }
                switch (main, live) {
                case _ where main == live:
                    c.phantomEqual += 1
                case let (.result(mb, _), .result(lb, _)) where lb.contains(where: { b in !mb.contains { Masker.covered(b.rect, by: $0.rect) } }):
                    c.phantomPaintsMore += 1
                case (.result, .threw(.unconfirmed, _)):
                    c.phantomUnconfirmed += 1
                default:
                    c.phantomOther += 1
                    if c.phantomOther <= 3 { print("phantom page, other difference: page \(lines.map(\.text)) main \(main) branch \(live)") }
                }
            }

            // CHE-64 arm, every page: blank the first read's passes, one re-read, two, every
            // re-read, or every set from the first read on.
            let calls = Calls()
            switch eg.below(6) {
            case 0: calls.blank = [0]
            case 1: calls.blank = [1]
            case 2: calls.blank = [2]
            case 3: calls.blank = [1, 2]
            case 4: calls.blankFrom = 1
            default: calls.blankFrom = 0
            }
            let counted = Self.counted(ocr, calls)
            let eLive = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: counted) }
            calls.reset()
            let eMain = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: counted) }
            c.empty += 1
            if script.phantom != nil { c.emptyPhantom += 1 }
            if calls.blankFrom == 0 {
                c.allBlank += 1
                if case .result = eLive {
                    c.allBlankReturned += 1
                    print("every set blanked, branch returned a copy: page \(lines.map(\.text)) branch \(eLive)")
                }
                if case .result = eMain { c.allBlankMainReturned += 1 }
            }
            // Only the first read's set blanked, and the branch re-ran it: Vision answered on the
            // re-run, so the branch must give exactly its own unblanked answer (`live`), which level
            // 2 holds to main's unblanked answer. Main, blanked, never read the original at
            // confidence 0: it painted the checked lines only, then read a copy only it made, where a
            // span across a faint line can match. So it can paint boxes its own healthy read never
            // would. Those runs are counted and printed (`firstRerunLessThanBlankedMain`), not
            // losses: against main's healthy read the branch paints the same. On phantom pages the
            // branch may also lose no `.redacted` box against main's unblanked run. Against main
            // blanked the count is printed and reported, not asserted: on seed 152 a fenced phantom
            // page has blanked main paint the checked lines `.redacted` from the checked read alone,
            // boxes main's own unblanked read paints `.lowConfidence` or not at all, while the
            // branch equals main's unblanked copy exactly.
            if calls.blank == [0], eLive == live {
                c.firstRerunAsUnblanked += 1
                if script.phantom != nil, case let .result(lb, _) = eLive {
                    c.firstRerunPhantom += 1
                    func redactedLost(_ ref: Outcome) -> Int {
                        guard case let .result(mb, _) = ref else { return 0 }
                        return Self.losses(main: mb.filter { $0.reason == .redacted }, branch: lb)
                    }
                    let healthy = redactedLost(main), blanked = redactedLost(eMain)
                    c.firstRerunPhantomRedactedLossHealthy += healthy
                    c.firstRerunPhantomRedactedLossBlanked += blanked
                    if healthy + blanked > 0 {
                        c.firstRerunPhantomRedactedOffenders += 1
                        if c.firstRerunPhantomRedactedOffenders <= 3 {
                            print("blank first read re-run, phantom page, .redacted box lost (\(healthy) against main unblanked, "
                                  + "\(blanked) against main blanked): page \(lines.map(\.text)) main \(main) blanked main \(eMain) branch \(eLive)")
                        }
                    }
                }
                if case let (.result(mb, _), .result(lb, _)) = (eMain, eLive), Self.losses(main: mb, branch: lb) > 0 {
                    c.firstRerunLessThanBlankedMain += 1
                    if c.firstRerunLessThanBlankedMain <= 3 {
                        print("blank first read re-run: branch equals its own unblanked run, paints less than blanked main: "
                              + "page \(lines.map(\.text)) blanked main \(eMain) branch \(eLive)")
                    }
                }
                // Blanked main can also run out of rounds its healthy read never needed. The branch
                // may return there only with main's own unblanked copy, boxes and rounds alike.
                if case .threw = eMain, case .result = eLive {
                    if eLive == main {
                        c.firstRerunReturnsAsHealthyMain += 1
                        if c.firstRerunReturnsAsHealthyMain <= 3 {
                            print("blank first read re-run: branch returned main's unblanked copy where blanked main threw: "
                                  + "page \(lines.map(\.text)) blanked main \(eMain) branch \(eLive)")
                        }
                    } else {
                        c.emptyReturnsWhereMainThrew += 1
                        print("blanked run, branch returned where main threw: page \(lines.map(\.text)) main \(eMain) branch \(eLive)")
                    }
                }
            } else {
                switch (eMain, eLive) {
                case _ where eMain == eLive:
                    c.emptyEqual += 1
                case let (.result(mb, _), .result(lb, _)):
                    c.losses += Self.losses(main: mb, branch: lb)
                    if lb.contains(where: { b in !mb.contains { Masker.covered(b.rect, by: $0.rect) } }) { c.emptyPaintsMore += 1 } else {
                        c.emptyOther += 1
                        if c.emptyOther <= 3 { print("blanked run, other difference: page \(lines.map(\.text)) main \(eMain) branch \(eLive)") }
                    }
                case (.result, .threw(.unconfirmed, _)):
                    c.emptyUnconfirmed += 1
                case (.threw(.unconfirmed, _), .threw(.unconfirmed, _)):
                    c.emptyBothThrow += 1
                case (.threw, .result):
                    c.emptyReturnsWhereMainThrew += 1
                    print("blanked run, branch returned where main threw: page \(lines.map(\.text)) main \(eMain) branch \(eLive)")
                default:
                    c.emptyOther += 1
                    if c.emptyOther <= 3 { print("blanked run, other difference: page \(lines.map(\.text)) main \(eMain) branch \(eLive)") }
                }
            }
        }
        print("mask differential: seed \(seed): \(c)")
        return c
    }

    private func check(_ c: Counts, minimumRedacting: Int) {
        XCTAssertEqual(c.losses, 0, "the branch painted less than main")
        XCTAssertEqual(c.level1Mismatch, 0, "Masker.boxes differs from main")
        XCTAssertEqual(c.plainEqual, c.plain, "a page with no phantom came out different from main")
        XCTAssertEqual(c.plainFloorRead, 0, "the floor read ran on a page with no line under the floor inside paint")
        XCTAssertEqual(c.phantomOther, 0, "a phantom page differed in a way that is neither more paint nor a fail-closed throw")
        XCTAssertGreaterThanOrEqual(c.redacting, minimumRedacting)
        XCTAssertEqual(c.emptyReturnsWhereMainThrew, 0, "a blanked run returned a copy where main refused")
        XCTAssertEqual(c.emptyOther, 0, "a blanked run differed in a way that is neither more paint nor a fail-closed throw")
        XCTAssertGreaterThan(c.emptyUnconfirmed, 0, "the arm must reach the CHE-64 refusal")
        XCTAssertGreaterThan(c.emptyPhantom, 0, "the arm must run on phantom pages")
        XCTAssertGreaterThan(c.allBlank, 0, "the arm must blank every set from the first read on")
        XCTAssertEqual(c.allBlankReturned, 0, "a run where no confidence-0 pass ever answered returned a copy")
        XCTAssertGreaterThan(c.allBlankMainReturned, 0, "main must return on some all-blank runs, or the arm proves nothing new")
        XCTAssertGreaterThan(c.firstRerunAsUnblanked, 0, "a blank first read must be re-run to the unblanked answer")
        XCTAssertGreaterThan(c.firstRerunPhantom, 0, "the blank-first-read class must reach phantom pages")
        XCTAssertEqual(c.firstRerunPhantomRedactedLossHealthy, 0, "a blank first read on a phantom page lost a .redacted box main's unblanked run painted")
    }

    func testDifferentialAgainstMain() throws {
        check(try differential(seed: 152, pages: 3000), minimumRedacting: 600)
    }

    /// About 20,000 pages: runs when CHEAPSHOT_LARGE_FUZZ=1 is set.
    func testLargeDifferentialAgainstMain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1", "set CHEAPSHOT_LARGE_FUZZ=1")
        check(try differential(seed: 2_026_152, pages: 20_000), minimumRedacting: 4000)
    }

    // MARK: - CHE-133: banded passes that read more than main's

    /// Swift. A scripted page where main's unbanded passes miss some lines (`small`, the text
    /// Vision drops on a tall image) and the banded passes read them, plus readings `Bands.merge`
    /// set aside (`alternates`, each with the box of the line it re-reads). The checked read and
    /// the floor read are banded, as `OCRSource.vision`'s are. Same pixel rule as `Script`.
    /// On an image with no bands a banded read is the unbanded one (`OCR.recognize`), so there
    /// the script reads `small` lines nowhere, the way Vision would not.
    struct BandedScript {
        var lines: [OCRLine]
        var small: Set<Int> = []
        var alternates: [OCRLine] = []
        let pixels = Pixels()

        func visible(_ img: CGImage, banded: Bool) -> [OCRLine] {
            let bands = banded && !Bands.plan(height: img.height).isEmpty
            return lines.enumerated().filter { i, l in (bands || !small.contains(i)) && !pixels.isBlack(img, at: l.bbox) }.map(\.element)
        }

        var ocr: Masker.OCRSource {
            Masker.OCRSource(
                checked: { img, f in
                    OCR.CheckedLayout(lines: Layout.render(visible(img, banded: true).filter { $0.confidence >= f }),
                                      retried: false, screenshotLike: true, thin: false)
                },
                layout: { img in Layout.render(visible(img, banded: false)) },
                plain: { img, _ in visible(img, banded: false) },
                bandedLayout: { img in Layout.render(visible(img, banded: true)) },
                bandedPlain: { img, _ in
                    OCRResult(lines: visible(img, banded: true), width: img.width, height: img.height,
                              alternates: alternates.filter { !pixels.isBlack(img, at: $0.bbox) })
                },
                floor: { img, f in Layout.render(visible(img, banded: true).filter { $0.confidence >= f }) },
                mainFloor: { img, f in Layout.render(visible(img, banded: false).filter { $0.confidence >= f }) })
        }

        /// What main itself reads: main has no bands, so its checked and floor reads are the
        /// unbanded page too. The frozen main runs on this source; `ocr`'s banded checked page is a
        /// read main never made.
        var mainOCR: Masker.OCRSource {
            var source = ocr
            source.checked = { img, f in
                OCR.CheckedLayout(lines: Layout.render(visible(img, banded: false).filter { $0.confidence >= f }),
                                  retried: false, screenshotLike: true, thin: false)
            }
            source.floor = source.mainFloor
            return source
        }
    }

    struct BandedCounts: CustomStringConvertible {
        var pages = 0, losses = 0
        var unbanded = 0, unbandedEqual = 0
        var banded = 0, bandedEqual = 0, bandedPaintsMore = 0, bandedRoundsDiffer = 0
        var bandedUnconfirmed = 0, mainThrewBranchReturned = 0, other = 0
        var smallLines = 0, alternatePages = 0, alternatePaintedOnlyByBranch = 0
        var legacyLosses = 0, legacyThrewBranchReturned = 0
        var roundsMain: [Int: Int] = [:], roundsBranch: [Int: Int] = [:]
        var description: String {
            "\(pages) pages, losses \(losses); unbanded pages \(unbanded), equal to main \(unbandedEqual); "
                + "banded pages \(banded): equal \(bandedEqual), branch paints more \(bandedPaintsMore), "
                + "rounds differ \(bandedRoundsDiffer), branch throws .unconfirmed where main returned \(bandedUnconfirmed), "
                + "main threw and branch returned \(mainThrewBranchReturned), other \(other); "
                + "lines only the bands read \(smallLines); pages with alternates \(alternatePages), "
                + "alternate painted only by the branch \(alternatePaintedOnlyByBranch); "
                + "against main fed the banded checked page: losses \(legacyLosses), "
                + "it threw and the branch returned \(legacyThrewBranchReturned); "
                + "rounds on banded pages both returned, main \(roundsMain.sorted { $0.key < $1.key }), "
                + "branch \(roundsBranch.sorted { $0.key < $1.key })"
        }
    }

    private func bandedDifferential(seed: UInt64, pages: Int) throws -> BandedCounts {
        var g = LCG(s: seed)
        var c = BandedCounts()
        for _ in 0..<pages {
            // Three pages in four are tall: a second generated page below the first, past one band.
            var lines = page(&g)
            if g.below(4) != 0 {
                let offset = CGFloat(500 + g.below(700))
                lines += page(&g).map { var l = $0; l.bbox.origin.y += offset; return l }
            }
            let r: Redactor = g.below(2) == 0 ? Redactor() : Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(
                withJSONObject: [["name": "SPAN", "pattern": g.pick(Self.patterns)]])))
            var script = BandedScript(lines: lines)
            // One line in three is one main's unbanded passes miss.
            for i in lines.indices where g.below(3) == 0 { script.small.insert(i) }
            c.smallLines += script.small.count
            // One page in three: a set-aside reading of one line, sometimes secret-shaped.
            if g.below(3) == 0, !lines.isEmpty {
                let home = lines[g.below(lines.count)].bbox
                script.alternates = [OCRLine(text: g.pick([Self.password, Self.mail, "alpha", "zz123456", "bravo head"]),
                                             bbox: home, confidence: 0.9, cellWidth: 7, cellVariation: 0.2)]
            }
            c.pages += 1
            let image = Self.canvas(for: lines)
            let ocr = script.ocr
            let live = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            let main = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: script.mainOCR) }
            if case let .result(mb, _) = main, case let .result(lb, _) = live { c.losses += Self.losses(main: mb, branch: lb) }
            // The old yardstick, reported only: frozen main fed the banded checked page.
            let legacy = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            if case let .result(mb, _) = legacy, case let .result(lb, _) = live { c.legacyLosses += Self.losses(main: mb, branch: lb) }
            if case .threw = legacy, case .result = live { c.legacyThrewBranchReturned += 1 }
            if Bands.plan(height: image.height).isEmpty {
                // No bands: the banded passes are never read, so the loop is main's exactly.
                c.unbanded += 1
                if live == main { c.unbandedEqual += 1 } else if c.unbanded - c.unbandedEqual <= 3 {
                    print("loop mismatch, no bands: page \(lines.map(\.text)) main \(main) branch \(live)")
                }
                continue
            }
            c.banded += 1
            if !script.alternates.isEmpty { c.alternatePages += 1 }
            switch (main, live) {
            case _ where main == live:
                c.bandedEqual += 1
            case let (.result(mb, mr), .result(lb, lr)):
                c.roundsMain[mr, default: 0] += 1; c.roundsBranch[lr, default: 0] += 1
                if lb.contains(where: { b in !mb.contains { Masker.covered(b.rect, by: $0.rect) } }) { c.bandedPaintsMore += 1 }
                if mr != lr { c.bandedRoundsDiffer += 1 }
                if let alt = script.alternates.first, lb.contains(where: { Masker.covered(alt.bbox, by: $0.rect) }),
                   !mb.contains(where: { Masker.covered(alt.bbox, by: $0.rect) }) { c.alternatePaintedOnlyByBranch += 1 }
            case let (.result, .threw(.unconfirmed, why)):
                c.bandedUnconfirmed += 1
                if c.bandedUnconfirmed <= 3 { print("banded page, branch fails closed: \(why); page \(lines.map(\.text))") }
            case (.threw, .result):
                c.mainThrewBranchReturned += 1
                if c.mainThrewBranchReturned <= 3 { print("main threw, branch returned: page \(lines.map(\.text)) main \(main) branch \(live)") }
            default:
                c.other += 1
                if c.other <= 3 { print("banded page, other difference: page \(lines.map(\.text)) main \(main) branch \(live)") }
            }
        }
        print("mask differential, banded: seed \(seed): \(c)")
        return c
    }

    private func check(_ c: BandedCounts) {
        XCTAssertEqual(c.losses, 0, "the banded branch painted less than main")
        XCTAssertEqual(c.unbandedEqual, c.unbanded, "a page with no bands came out different from main")
        XCTAssertEqual(c.mainThrewBranchReturned, 0, "the branch returned a copy where main refused")
        XCTAssertEqual(c.other, 0, "a banded page differed in a way that is neither more paint nor a fail-closed throw")
        XCTAssertGreaterThan(c.unbanded, 0); XCTAssertGreaterThan(c.banded, 0)
        XCTAssertGreaterThan(c.bandedPaintsMore, 0, "the banded passes never added anything: the arm proves nothing")
        XCTAssertGreaterThan(c.alternatePaintedOnlyByBranch, 0, "no alternate reading reached the paint")
    }

    /// Large-fuzz page 75 (seed 2_026_133), cut to the seven lines that still show it. Main's
    /// passes miss "bravo222" (a `small` line), so its first round paints only the mail line and
    /// "alpha"; with "alpha" painted, its second read joins "x" and "bravo" across the pane break
    /// into a hit on the rule `alpha\nbravo` and paints "bravo" at (600, 1062). Banded passes that
    /// paint more in round one change the page that second read sees, and the hit never forms:
    /// paint order decides it. The branch must still paint every box main paints.
    func testBandedPassesKeepMainsLaterRoundHits() throws {
        func l(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ cw: CGFloat) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 0.95, cellWidth: cw,
                    cellVariation: cw == 7 ? 0.2 : 0.01)
        }
        let lines = [l("alpha", 8, 1062, 40, 8), l("bravo222", 16, 1082, 64, 8), l("", 8, 1122, 8, 8),
                     l("echo3333", 8, 1142, 64, 8), l(Self.mail, 600, 1022, 80, 7), l("x", 600, 1042, 80, 7),
                     l("bravo", 600, 1062, 80, 7)]
        var script = BandedScript(lines: lines)
        script.small = [1]
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(
            withJSONObject: [["name": "SPAN", "pattern": #"alpha\nbravo"#]])))
        let image = Self.canvas(for: lines)
        XCTAssertFalse(Bands.plan(height: image.height).isEmpty, "the page must be banded")
        let bravo = CGRect(x: 600, y: 1062, width: 80, height: 16)
        let main = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: script.ocr) }
        guard case let .result(mainBoxes, _) = main else { return XCTFail("main must return: \(main)") }
        XCTAssertTrue(mainBoxes.contains { Masker.covered(bravo, by: $0.rect) }, "main paints bravo: the page proves nothing otherwise")
        let live = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: script.ocr) }
        guard case let .result(liveBoxes, _) = live else { return XCTFail("the branch must return: \(live)") }
        XCTAssertTrue(liveBoxes.contains { Masker.covered(bravo, by: $0.rect) }, "the branch left bravo unpainted")
        XCTAssertEqual(Self.losses(main: mainBoxes, branch: liveBoxes), 0)
    }

    func testBandedDifferentialAgainstMain() throws {
        check(try bandedDifferential(seed: 133, pages: 3000))
    }

    func testLargeBandedDifferentialAgainstMain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1", "set CHEAPSHOT_LARGE_FUZZ=1")
        check(try bandedDifferential(seed: 2_026_133, pages: 20_000))
    }

    // MARK: - CHE-133: the thin refusal only adds refusals

    struct ThinCounts: CustomStringConvertible {
        var pages = 0, thin = 0, newRefusals = 0, bothThrew = 0, notThin = 0, notThinDiffer = 0
        var mainThrewBranchReturned = 0, wrongThrow = 0, thinReturned = 0
        var description: String {
            "\(pages) pages, \(thin) thin: new refusals \(newRefusals), both threw \(bothThrew); "
                + "not thin \(notThin), different from main \(notThinDiffer); main threw and branch returned \(mainThrewBranchReturned), "
                + "a new throw that is not the thin refusal \(wrongThrow), thin page returned \(thinReturned)"
        }
    }

    /// Main has no thin rule (plan 2R): every page main refuses is still refused, every new
    /// refusal is `.unconfirmed` on a page whose checked read is thin, and a page that is not thin
    /// comes out as main's.
    private func thinDifferential(seed: UInt64, pages: Int) throws -> ThinCounts {
        var g = LCG(s: seed)
        var c = ThinCounts()
        for _ in 0..<pages {
            let lines = page(&g)
            var script = Script(lines: lines)
            script.thin = g.below(2) == 0
            // Some pages read nothing at all, so the blank refusal fires on main too.
            if g.below(10) == 0 { script.lines = [] }
            let image = Self.canvas(for: lines)
            let ocr = script.ocr
            let r = Redactor()
            let live = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            let main = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            c.pages += 1
            if script.thin { c.thin += 1 } else {
                c.notThin += 1
                if main != live { c.notThinDiffer += 1 }
            }
            switch (main, live) {
            case (.threw, .threw): c.bothThrew += 1
            case (.threw, .result): c.mainThrewBranchReturned += 1
            case (.result, .threw(.unconfirmed, Masker.thinRefusal)) where script.thin: c.newRefusals += 1
            case (.result, .threw): c.wrongThrow += 1
            case (.result, .result):
                if script.thin { c.thinReturned += 1 }
            }
        }
        print("mask differential, thin: seed \(seed): \(c)")
        return c
    }

    private func check(_ c: ThinCounts) {
        XCTAssertEqual(c.mainThrewBranchReturned, 0, "the branch returned a copy where main refused")
        XCTAssertEqual(c.wrongThrow, 0, "a new refusal is not the thin refusal on a thin page")
        XCTAssertEqual(c.thinReturned, 0, "a thin read was masked")
        XCTAssertEqual(c.notThinDiffer, 0, "a page that is not thin came out different from main")
        XCTAssertGreaterThan(c.newRefusals, 0); XCTAssertGreaterThan(c.bothThrew, 0)
    }

    func testThinDifferentialAgainstMain() throws {
        check(try thinDifferential(seed: 1330, pages: 3000))
    }

    func testLargeThinDifferentialAgainstMain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1", "set CHEAPSHOT_LARGE_FUZZ=1")
        check(try thinDifferential(seed: 2_026_1330, pages: 20_000))
    }
}
