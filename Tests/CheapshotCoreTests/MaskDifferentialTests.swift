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
// CHE-218, banded arm: the old yardstick (frozen main fed the banded checked page, a read main
// never made) can paint a box the branch does not, because its later rounds read a page its own
// first round painted. Each such loss is classified (`classifyLoss`): order-dependent when every
// match that paints it spans original lines that sat apart, with a line painted out between them,
// and main reading the original page whole does not paint it. Order-dependent losses are counted
// and printed; any other loss fails. Its refusals where the branch returned are printed only,
// with the verdicts of the boxes its last round still found (`lastRoundFresh`), and counted as
// order-dependent when every one of those is.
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

        /// The scripted source with the checked read's `retried` and `screenshotLike` flags as
        /// given. The differential's own arm reads a warm screenshot-like page; CHE-215's case
        /// feeds a retried non-screenshot one through the same loop.
        func scripted(retried: Bool, screenshotLike: Bool) -> Masker.OCRSource {
            Masker.OCRSource(
                checked: { img, f in
                    OCR.CheckedLayout(lines: Layout.render(visible(img, phantoms: false).filter { $0.confidence >= f }),
                                      retried: retried, screenshotLike: screenshotLike, thin: thin)
                },
                // As `OCR.recognizeLayout`, the layout passes lay out `OCR.readLines` only: an
                // unread box (CHE-71) reaches the plain passes and never a layout pass.
                layout: { img in Layout.render(OCR.readLines(visible(img, phantoms: true))) },
                plain: { img, _ in visible(img, phantoms: true) },
                // The scripted page has no band misses: the banded passes see what main's see.
                bandedLayout: { img in Layout.render(OCR.readLines(visible(img, phantoms: true))) },
                bandedPlain: { img, _ in OCRResult(lines: visible(img, phantoms: true), width: img.width, height: img.height) },
                // The masked copy's text output at the floor (CHE-152): never the phantom.
                floor: { img, f in
                    floorReads.n += 1
                    return Layout.render(visible(img, phantoms: false).filter { $0.confidence >= f })
                },
                // Main's unbanded page at the floor: the same page here, since nothing is band-only.
                mainFloor: { img, f in Layout.render(visible(img, phantoms: false).filter { $0.confidence >= f }) })
        }

        /// The differential's own arm: a warm, screenshot-like checked read.
        var ocr: Masker.OCRSource { scripted(retried: false, screenshotLike: true) }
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
    static func losses(main: [MaskBox], branch: [MaskBox]) -> Int { lostBoxes(main: main, branch: branch).count }

    /// The main boxes `losses` counts, for a caller that needs to look at each one (CHE-218).
    static func lostBoxes(main: [MaskBox], branch: [MaskBox]) -> [MaskBox] {
        main.filter { m in
            let cover = branch.filter { Masker.covered(m.rect, by: $0.rect) }
            if cover.isEmpty { return true }
            return m.reason == .redacted && !cover.contains { $0.reason == .redacted }
        }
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
        /// Swift: every count above, for `Sharded.sum`.
        static let fields: [WritableKeyPath<Counts, Int>] = [
            \.pages, \.redacting, \.level1Mismatch, \.losses, \.plain, \.plainEqual, \.phantom, \.phantomEqual,
            \.phantomPaintsMore, \.phantomUnconfirmed, \.phantomOther, \.phantomFloorRead, \.plainFloorRead, \.empty,
            \.emptyEqual, \.emptyPaintsMore, \.emptyUnconfirmed, \.emptyBothThrow, \.emptyReturnsWhereMainThrew,
            \.emptyOther, \.emptyPhantom, \.allBlank, \.allBlankReturned, \.allBlankMainReturned,
            \.firstRerunAsUnblanked, \.firstRerunLessThanBlankedMain, \.firstRerunReturnsAsHealthyMain,
            \.firstRerunPhantom, \.firstRerunPhantomRedactedLossHealthy, \.firstRerunPhantomRedactedLossBlanked,
            \.firstRerunPhantomRedactedOffenders,
        ]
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

    /// Every page once, shared out over several cores (Sharded.swift): the same seed and pages as a serial run.
    private func differential(seed: UInt64, pages: Int) throws -> Counts {
        let c = Sharded.sum(try Sharded.run { try differential(seed: seed, pages: pages, shard: $0, of: $1) }, into: Counts(), Counts.fields)
        print("mask differential: seed \(seed): \(c)")
        return c
    }

    private func differential(seed: UInt64, pages: Int, shard: Int, of: Int) throws -> Counts {
        var g = LCG(s: seed)
        // The CHE-64 arm's own generator, so `g`'s stream stays what it was.
        var eg = LCG(s: seed ^ 0x6_4)
        var c = Counts()
        for p in 0..<pages {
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
            let blankPattern = eg.below(6)
            // Both generators have drawn all this page needs: another shard's page ends here.
            guard p % of == shard else { continue }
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
            switch blankPattern {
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
            // would. Those runs are counted (`firstRerunLessThanBlankedMain`), not losses: against
            // main's healthy read the branch paints the same. On phantom pages the branch may also
            // lose no `.redacted` box against main's unblanked run. Against main blanked the count
            // is printed (`firstRerunPhantomRedactedLossBlanked`), not asserted; `check` bounds the
            // wider classes `firstRerunLessThanBlankedMain` and `firstRerunReturnsAsHealthyMain`
            // (CHE-215). It is never required to be zero: on seed 152 a fenced phantom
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
        return c
    }

    /// `firstRerunBound` and `firstRerunHealthyBound` are the values measured on this arm's pinned
    /// seed (CHE-215). They are pinned, not targets: a change may not grow the runs that paint less
    /// than blanked main, or the runs that return main's own unblanked copy where blanked main threw.
    private func check(_ c: Counts, minimumRedacting: Int, firstRerunBound: Int, firstRerunHealthyBound: Int) {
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
        XCTAssertLessThanOrEqual(c.firstRerunLessThanBlankedMain, firstRerunBound,
                                 "the blank-first-read class grew past its pinned \(firstRerunBound) on this seed")
        XCTAssertLessThanOrEqual(c.firstRerunReturnsAsHealthyMain, firstRerunHealthyBound,
                                 "returns where blanked main threw grew past its pinned \(firstRerunHealthyBound) on this seed")
    }

    func testDifferentialAgainstMain() throws {
        // Measured on seed 152 at 3,000 pages: 2 and 0 (CHE-215).
        check(try differential(seed: 152, pages: 3000), minimumRedacting: 600,
              firstRerunBound: 2, firstRerunHealthyBound: 0)
    }

    /// About 20,000 pages: runs when CHEAPSHOT_LARGE_FUZZ=1 is set.
    func testLargeDifferentialAgainstMain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1", "set CHEAPSHOT_LARGE_FUZZ=1")
        // Measured on seed 2_026_152 at 20,000 pages: 12 and 1 (CHE-215; re-run on this branch
        // 2026-12-04, 1,218 s, same counts, 3 phantom `.redacted` losses against blanked main,
        // 0 against unblanked). The large arm is skipped by default, so it is not re-measured on
        // every run.
        check(try differential(seed: 2_026_152, pages: 20_000), minimumRedacting: 4000,
              firstRerunBound: 12, firstRerunHealthyBound: 1)
    }

    // MARK: - CHE-215: a retried, non-screenshot checked read

    /// A checked read that was `retried` and is not `screenshotLike`: a cold empty read on a
    /// photo, which CHE-34 retries whatever the classifier says. The frozen main predates CHE-64,
    /// so it keys the blank gate on `screenshotLike` alone and returns a copy of a page with
    /// nothing to paint; the branch fails closed. That is the only direction the two may differ.
    /// On a page whose checked read is empty but whose warm passes see a faint line, the gate must
    /// not refuse, and on a page with text the same read masks as main does.
    func testRetriedNonScreenshotCheckedRead() throws {
        // A text-free photo: the checked read is empty, and `retried` alone must refuse it.
        let blankImage = Self.canvas(for: [])
        let blankOCR = Script(lines: []).scripted(retried: true, screenshotLike: false)
        let liveBlank = Self.run { try Masker.mask(blankImage, redactor: Redactor(), minConfidence: Self.floor, ocr: blankOCR) }
        let mainBlank = Self.run { try MaskerMainCE8487D.mask(blankImage, redactor: Redactor(), minConfidence: Self.floor, ocr: blankOCR) }
        XCTAssertEqual(liveBlank, .threw(.unconfirmed, Masker.blankRefusal),
                       "a retried non-screenshot read that came back empty must fail closed")
        // Re-freezing `MaskerMainCE8487D` against current main (card item 3) flips this guard:
        // current main refuses here too, so the re-freeze must expect `.threw(.unconfirmed, ...)`.
        guard case let .result(mainBlankBoxes, _) = mainBlank else {
            return XCTFail("frozen main ignores `retried` and must return a copy: \(mainBlank)")
        }
        XCTAssertTrue(mainBlankBoxes.isEmpty, "there is nothing to paint on a text-free page")
        // Control: the same photo without `retried` must not be refused, so the refusal above is
        // `retried`'s doing and not the empty read's. Branch and main agree on an empty copy.
        let calmOCR = Script(lines: []).scripted(retried: false, screenshotLike: false)
        let liveCalm = Self.run { try Masker.mask(blankImage, redactor: Redactor(), minConfidence: Self.floor, ocr: calmOCR) }
        let mainCalm = Self.run { try MaskerMainCE8487D.mask(blankImage, redactor: Redactor(), minConfidence: Self.floor, ocr: calmOCR) }
        guard case let .result(liveCalmBoxes, _) = liveCalm else {
            return XCTFail("an empty read that was not retried must return a copy: \(liveCalm)")
        }
        XCTAssertTrue(liveCalmBoxes.isEmpty, "there is nothing to paint on a text-free page")
        XCTAssertEqual(liveCalm, mainCalm, "an empty read that was not retried differs from main")

        // The cell where `retried` is read without deciding the answer: the checked read comes
        // back empty (its only line is under the floor), so the status is `.empty`, but the
        // confidence-0 passes still see the line, so there are boxes and the blank gate must not
        // refuse. Branch and main must agree there.
        let faint = [prose(Self.password, row: 0, confidence: 0.1)]
        let faintImage = Self.canvas(for: faint)
        let faintOCR = Script(lines: faint).scripted(retried: true, screenshotLike: false)
        let liveFaint = Self.run { try Masker.mask(faintImage, redactor: Redactor(), minConfidence: Self.floor, ocr: faintOCR) }
        let mainFaint = Self.run { try MaskerMainCE8487D.mask(faintImage, redactor: Redactor(), minConfidence: Self.floor, ocr: faintOCR) }
        guard case let .result(liveFaintBoxes, _) = liveFaint else {
            return XCTFail("an empty checked read with boxes from the warm passes must not refuse: \(liveFaint)")
        }
        XCTAssertFalse(liveFaintBoxes.isEmpty, "the warm passes must give the branch something to paint")
        XCTAssertEqual(liveFaint, mainFaint, "a retried non-screenshot read with an empty checked read differs from main")

        // A page the checked read keeps whole and every line of it redacts: the status is `.ok`
        // and every box is `.redacted`, so the flags change nothing there either.
        let secret = [prose(Self.password, row: 0)]
        let secretImage = Self.canvas(for: secret)
        let secretOCR = Script(lines: secret).scripted(retried: true, screenshotLike: false)
        let liveSecret = Self.run { try Masker.mask(secretImage, redactor: Redactor(), minConfidence: Self.floor, ocr: secretOCR) }
        let mainSecret = Self.run { try MaskerMainCE8487D.mask(secretImage, redactor: Redactor(), minConfidence: Self.floor, ocr: secretOCR) }
        guard case let .result(liveSecretBoxes, _) = liveSecret else {
            return XCTFail("an all-redacted page must return a copy: \(liveSecret)")
        }
        XCTAssertFalse(liveSecretBoxes.isEmpty, "the password line must be painted")
        XCTAssertTrue(liveSecretBoxes.allSatisfy { $0.reason == .redacted }, "every box on the page is a redaction")
        XCTAssertEqual(liveSecret, mainSecret, "a retried non-screenshot read on an all-redacted page differs from main")

        // The same cell on a page with text the checked read keeps: the status is `.ok`, so the
        // flags change nothing; this half pins that the loop still matches main there.
        let lines = [mono("alpha111", row: 0), prose(Self.password, row: 1)]
        let image = Self.canvas(for: lines)
        let ocr = Script(lines: lines).scripted(retried: true, screenshotLike: false)
        let r = Redactor()
        let live = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
        let main = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
        guard case let .result(mainBoxes, _) = main else {
            return XCTFail("main must return on a page with text: \(main)")
        }
        guard case let .result(liveBoxes, liveRounds) = live else {
            return XCTFail("the branch must return where main does: \(live)")
        }
        XCTAssertGreaterThanOrEqual(liveRounds, 1, "the loop ran")
        XCTAssertFalse(mainBoxes.isEmpty, "the page must give main something to paint")
        XCTAssertEqual(Self.losses(main: mainBoxes, branch: liveBoxes), 0,
                       "the branch painted less than main on a retried non-screenshot read")
        // No phantom on this page, so the flags may change nothing else: as on the arm's
        // no-phantom pages, the branch's copy equals main's, boxes and rounds alike.
        XCTAssertEqual(live, main, "a retried non-screenshot read on a page with text differs from main")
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
        /// CHE-218: the old yardstick's losses split by `classifyLoss`. Order-dependent ones are
        /// counted, never failed; every other verdict is unexplained and fails `check`.
        var legacyOrderDependent = 0, legacyUnexplained = 0, legacyThrewOrderDependent = 0
        var legacyVerdicts: [String: Int] = [:]
        var roundsMain: [Int: Int] = [:], roundsBranch: [Int: Int] = [:]
        /// Swift: every count above, for `Sharded.sum`.
        static let fields: [WritableKeyPath<BandedCounts, Int>] = [
            \.pages, \.losses, \.unbanded, \.unbandedEqual, \.banded, \.bandedEqual, \.bandedPaintsMore,
            \.bandedRoundsDiffer, \.bandedUnconfirmed, \.mainThrewBranchReturned, \.other, \.smallLines,
            \.alternatePages, \.alternatePaintedOnlyByBranch, \.legacyLosses, \.legacyThrewBranchReturned,
            \.legacyOrderDependent, \.legacyUnexplained, \.legacyThrewOrderDependent,
        ]
        var description: String {
            "\(pages) pages, losses \(losses); unbanded pages \(unbanded), equal to main \(unbandedEqual); "
                + "banded pages \(banded): equal \(bandedEqual), branch paints more \(bandedPaintsMore), "
                + "rounds differ \(bandedRoundsDiffer), branch throws .unconfirmed where main returned \(bandedUnconfirmed), "
                + "main threw and branch returned \(mainThrewBranchReturned), other \(other); "
                + "lines only the bands read \(smallLines); pages with alternates \(alternatePages), "
                + "alternate painted only by the branch \(alternatePaintedOnlyByBranch); "
                + "against main fed the banded checked page: losses \(legacyLosses) "
                + "(order-dependent \(legacyOrderDependent), unexplained \(legacyUnexplained), "
                + "verdicts \(legacyVerdicts.sorted { $0.key < $1.key })), "
                + "it threw and the branch returned \(legacyThrewBranchReturned) "
                + "(order-dependent \(legacyThrewOrderDependent)); "
                + "rounds on banded pages both returned, main \(roundsMain.sorted { $0.key < $1.key }), "
                + "branch \(roundsBranch.sorted { $0.key < $1.key })"
        }
    }

    // MARK: - CHE-218: old-yardstick losses that only paint order makes

    /// Swift: one OCR read the old yardstick (frozen main fed the banded checked page) made in its
    /// loop: the image it read and what came back. A rendered read (the checked page, the layout
    /// pass) is read as main reads it, with its ``` fence lines; a plain pass is read sorted.
    struct YardstickRead {
        let image: CGImage
        let rendered: [RenderedLine]?
        let plain: [OCRLine]?
    }

    final class ReadLog { var reads: [YardstickRead] = [] }

    /// `base` with every checked, layout and plain read logged in `log`. Those are the only reads
    /// frozen main makes (it predates the banded and floor reads).
    static func recorded(_ base: Masker.OCRSource, _ log: ReadLog) -> Masker.OCRSource {
        var s = base
        s.checked = { img, f in
            let c = try base.checked(img, f)
            log.reads.append(YardstickRead(image: img, rendered: c.lines, plain: nil))
            return c
        }
        s.layout = { img in
            let l = try base.layout(img)
            log.reads.append(YardstickRead(image: img, rendered: l, plain: nil))
            return l
        }
        s.plain = { img, c in
            let l = try base.plain(img, c)
            log.reads.append(YardstickRead(image: img, rendered: nil, plain: l))
            return l
        }
        return s
    }

    /// How one lost box was judged. Only `.orderDependent` is tolerated; every other verdict is
    /// a loss that fails the test.
    enum LossVerdict: Equatable {
        /// Every match that paints the box spans original lines that sat apart on the original
        /// page, with only painted-out lines between them, every read that paints the box does
        /// so through a match the classifier checked, main reading the original page whole does
        /// not paint the box, and main re-reading the branch's own copy does not find it.
        case orderDependent
        /// A line could not be tied to exactly one line of the original page.
        case unknownLine
        /// No window of any read redacts in a way that paints the box (a `.lowConfidence` box,
        /// or a paint path the window model does not cover).
        case noWitness
        /// A match that paints the box holds one line of a read only: one page line, or one
        /// ``` fence line however many page lines that fence paints (Neon N1-1).
        case singleLine
        /// A match that paints the box spans lines that are in a row on the original page.
        case consecutive
        /// A line between the match's lines, in a reading of the original page of the same kind
        /// as the reading the match came from, was not painted out in the image the match was
        /// read from: unread, not painted (Neon N1-2).
        case notPaintedBetween
        /// Main reading the original page whole paints the box: the secret is on the page.
        case onOriginalPage
        /// The box's own text holds a rule's placeholder (`[SPAN]`): frozen `flag` paints such
        /// a line next to a hit through a path the window model does not cover.
        case placeholderLine
        /// Frozen main reading one logged read paints the box only through its backstop (the
        /// read with `FlagOptions(backstop: false)` does not paint it).
        case backstop
        /// A read holds a match, but frozen main reading that read whole (backstop off) does not
        /// paint the box: the match is a window main never reads (Neon N1-4, such as a rule
        /// anchored with `\A` that matches only a window from the read's middle).
        case notReproduced
        /// Frozen main reading one logged read paints the box (backstop off), but no match in
        /// that read is confirmed by the read whole: a path the window model does not cover
        /// (a gap pair, a fence window, the lines between two touched lines) painted it.
        case notModelled
        /// Frozen main re-reading the branch's own masked copy still finds the box, unpainted:
        /// the branch's output shows it (bot comment 1).
        case branchStillShows
    }

    /// One line of a read as main reads it: a page line (its index in the original page) or a
    /// ``` fence line, which carries the page lines main paints when a hit touches it.
    private struct Entry {
        let text: String
        let line: Int?
        let confidence: Float
        let fenceNeighbours: [Int]
    }

    /// Which of `flag`'s readings a reading is: every line, blank lines out, lines under the
    /// floor out, or both. A sequence already read without its faint lines has no `all` or
    /// `nonBlank` of its own: its every-line reading is the read's `shown` one.
    enum ReadingKind: Hashable { case all, nonBlank, shown, shownNonBlank }

    /// One match: the page lines it paints and spans, how many entries of the read (page lines
    /// and fence lines) its window holds, whether the read whole paints the box the same way
    /// (`confirmed`), and the kinds of reading it was found in.
    private struct Witness {
        let lines: Set<Int>
        let entries: Int
        let confirmed: Bool
        let kinds: Set<ReadingKind>
        let image: CGImage
    }

    /// The sequences frozen main's `boxes` reads for one read: a rendered read with its fence
    /// lines (`renderedBoxes`), a plain pass sorted (`readSorted`), and either again sorted
    /// without its faint lines when it has any (`faintFree`). Nil when a line maps to no page
    /// line, or to more than one.
    ///
    /// A fence line carries all four lines frozen `renderedBoxes` paints for it (the nearest
    /// line on each side, and the nearest line at or above the floor on each side): it paints
    /// all four on every hit in every reading, so the merged list is what main paints (Neon
    /// N1-3 asked for the two lists apart; frozen does not keep them apart).
    private static func sequences(_ read: YardstickRead, index: (CGRect) -> Int?,
                                  minConfidence: Float) -> [(entries: [Entry], faintFree: Bool)]? {
        func sortedSequence(_ ls: [OCRLine]) -> [Entry]? {
            var out: [Entry] = []
            for l in Layout.sorted(ls) {
                guard let i = index(l.bbox) else { return nil }
                out.append(Entry(text: l.text, line: i, confidence: l.confidence, fenceNeighbours: []))
            }
            return out
        }
        var seqs: [(entries: [Entry], faintFree: Bool)] = []
        if let r = read.rendered {
            let parts = Layout.textParts(r)
            // `renderedBoxes.nearestPart`: the nearest page line on one side of part `k`.
            func nearest(_ k: Int, before: Bool, floorOnly: Bool) -> Int? {
                var j = before ? k - 1 : k + 1
                while j >= 0 && j < parts.count {
                    if let i = parts[j].line, !floorOnly || r[i].confidence >= minConfidence { return i }
                    j += before ? -1 : 1
                }
                return nil
            }
            var seq: [Entry] = []
            for (k, p) in parts.enumerated() {
                if let i = p.line {
                    guard let line = index(r[i].bbox) else { return nil }
                    seq.append(Entry(text: p.text, line: line, confidence: r[i].confidence, fenceNeighbours: []))
                } else {
                    var near: [Int] = []
                    for floorOnly in [false, true] {
                        for before in [true, false] {
                            if let i = nearest(k, before: before, floorOnly: floorOnly) {
                                guard let line = index(r[i].bbox) else { return nil }
                                near.append(line)
                            }
                        }
                    }
                    seq.append(Entry(text: p.text, line: nil, confidence: 1, fenceNeighbours: near))
                }
            }
            seqs.append((seq, false))
            if r.contains(where: { $0.confidence < minConfidence }) {
                guard let s = sortedSequence(r.filter { $0.confidence >= minConfidence }
                    .map { OCRLine(text: $0.text, bbox: $0.bbox, confidence: $0.confidence) }) else { return nil }
                seqs.append((s, true))
            }
        }
        if let p = read.plain {
            guard let s = sortedSequence(p) else { return nil }
            seqs.append((s, false))
            if p.contains(where: { $0.confidence < minConfidence }) {
                guard let s = sortedSequence(p.filter { $0.confidence >= minConfidence }) else { return nil }
                seqs.append((s, true))
            }
        }
        return seqs
    }

    /// `flag`'s readings of one sequence: every line, blank lines taken out, lines under the
    /// floor taken out (fence lines count as confidence 1, as in `renderedBoxes`), and both,
    /// each with the kinds it stands for (one reading can be several kinds when they coincide).
    private static func readings(count: Int, text: (Int) -> String, confidence: (Int) -> Float,
                                 minConfidence: Float, faintFree: Bool) -> [(idx: [Int], kinds: Set<ReadingKind>)] {
        let all = Array(0..<count)
        let nonBlank = all.filter { !MaskerMainCE8487D.isBlank(text($0)) }
        let shown = all.filter { confidence($0) >= minConfidence }
        let shownNonBlank = shown.filter { !MaskerMainCE8487D.isBlank(text($0)) }
        let labelled: [([Int], ReadingKind)] = faintFree
            ? [(all, .shown), (nonBlank, .shownNonBlank), (shown, .shown), (shownNonBlank, .shownNonBlank)]
            : [(all, .all), (nonBlank, .nonBlank), (shown, .shown), (shownNonBlank, .shownNonBlank)]
        var out: [(idx: [Int], kinds: Set<ReadingKind>)] = []
        for (r, kind) in labelled {
            if let k = out.firstIndex(where: { $0.idx == r }) { out[k].kinds.insert(kind) } else { out.append((r, [kind])) }
        }
        return out
    }

    /// The page lines frozen `flag` paints from reading `reading` of `seq` through its line-up
    /// (`spanLines`) of the reading whole: the touched entries, and every entry between two
    /// touched entries that sit next to each other in the reading, each mapped to its page line
    /// or, for a fence line, to the page lines `renderedBoxes` paints for it. The whole-page
    /// check `flag` also makes is this one on the every-line reading (a page that kept its line
    /// count is lined up one to one).
    private static func wholeReadingPaints(_ seq: [Entry], reading: [Int], redactor: Redactor) -> Set<Int> {
        let texts = reading.map { seq[$0].text }
        let joined = texts.joined(separator: "\n")
        let redacted = redactor.redact(joined).text
        guard redacted != joined else { return [] }
        let touched = MaskerMainCE8487D.spanLines(texts, redacted).filter { texts.indices.contains($0) }.sorted()
        var entries = Set(touched.map { reading[$0] })
        for (x, y) in zip(touched, touched.dropFirst()) where y == x + 1 { entries.formUnion(reading[x]...reading[y]) }
        var out = Set<Int>()
        for e in entries {
            if let l = seq[e].line { out.insert(l) } else { out.formUnion(seq[e].fenceNeighbours) }
        }
        return out
    }

    /// The matches in one reading that paint page line `target`. A match is a smallest window of
    /// the reading (no smaller window inside it also paints `target`) whose text the redactor
    /// changes so that, line by line (`spanLines`), it touches `target`, or touches a fence line
    /// that main paints `target` for. Its lines are every page line in the window, plus the
    /// lines a touched fence paints; `entries` counts the window's entries, fence lines included.
    /// It is confirmed when frozen `flag` reading the reading whole paints `target` through it:
    /// a one-entry window (`flag`'s single-line check), a two-entry window whose pair redacts
    /// differently from its halves (`flag`'s pair and gap-pair checks), or any window when the
    /// reading whole, lined up, paints `target` (`wholeReadingPaints`). A window that matches
    /// only on its own (a rule anchored with `\A` or `\z`, Neon N1-4) is kept unconfirmed.
    private static func matches(painting target: Int, in seq: [Entry], reading: [Int],
                                redactor: Redactor) -> [(lines: Set<Int>, entries: Int, confirmed: Bool)] {
        var found: [(lo: Int, hi: Int, lines: Set<Int>, confirmed: Bool)] = []
        let n = reading.count
        guard n > 0 else { return [] }
        var whole: Set<Int>?
        for len in 1...n {
            for lo in 0...(n - len) {
                let hi = lo + len - 1
                if found.contains(where: { $0.lo >= lo && $0.hi <= hi }) { continue }
                let window = reading[lo...hi].map { seq[$0] }
                // Only a window that holds the target or a fence that paints it can paint it.
                guard window.contains(where: { $0.line == target || $0.fenceNeighbours.contains(target) }) else { continue }
                let texts = window.map(\.text)
                let joined = texts.joined(separator: "\n")
                let redacted = redactor.redact(joined).text
                guard redacted != joined else { continue }
                var paints = Set<Int>()
                for k in MaskerMainCE8487D.spanLines(texts, redacted) where window.indices.contains(k) {
                    if let l = window[k].line { paints.insert(l) } else { paints.formUnion(window[k].fenceNeighbours) }
                }
                guard paints.contains(target) else { continue }
                let fenceLines = paints.subtracting(window.compactMap(\.line))
                var confirmed = len == 1
                if len == 2 {
                    let halves = redactor.redact(texts[0]).text + "\n" + redactor.redact(texts[1]).text
                    confirmed = redacted != halves
                }
                if !confirmed {
                    if whole == nil { whole = wholeReadingPaints(seq, reading: reading, redactor: redactor) }
                    confirmed = whole!.contains(target)
                }
                found.append((lo, hi, Set(window.compactMap(\.line)).union(fenceLines), confirmed))
            }
        }
        return found.map { ($0.lines, $0.hi - $0.lo + 1, $0.confirmed) }
    }

    /// True when frozen main's `boxes`, reading one logged read alone, paints `box`: a rendered
    /// read as the layout pass (its fence lines, and again sorted without its faint lines), a
    /// plain pass sorted (and again without its faint lines). `.redacted` boxes only, for a
    /// `.redacted` loss.
    static func frozenPaints(_ box: MaskBox, read: YardstickRead, redactor: Redactor, minConfidence: Float,
                             backstop: Bool) -> Bool {
        let boxes = MaskerMainCE8487D.boxes(layout: read.rendered ?? [], plain: read.plain.map { [$0] } ?? [],
                                            redactor: redactor, minConfidence: minConfidence,
                                            options: MaskerMainCE8487D.FlagOptions(backstop: backstop))
        return boxes.contains { Masker.covered(box.rect, by: $0.rect) && (box.reason != .redacted || $0.reason == .redacted) }
    }

    /// Bot comment 2 and Neon N1-4: one logged read against frozen main reading it alone. Nil
    /// when the read is accounted for. Frozen `flag` paints through paths the window model
    /// does not follow (gap pairs, fence windows, the lines between two touched lines,
    /// placeholder neighbours, the backstop), so each read is replayed through frozen main
    /// itself, once as shipped and once with `FlagOptions(backstop: false)`:
    /// 1. it paints the box only with the backstop on: `.backstop`;
    /// 2. it holds a match but does not paint the box with the backstop off: `.notReproduced`;
    /// 3. it paints the box with the backstop off but holds no confirmed match: `.notModelled`.
    static func readVerdict(_ box: MaskBox, read: YardstickRead, witnessed: Bool, confirmed: Bool,
                            redactor: Redactor, minConfidence: Float) -> LossVerdict? {
        let on = frozenPaints(box, read: read, redactor: redactor, minConfidence: minConfidence, backstop: true)
        let off = frozenPaints(box, read: read, redactor: redactor, minConfidence: minConfidence, backstop: false)
        if on && !off { return .backstop }
        if witnessed && !off { return .notReproduced }
        if off && !confirmed { return .notModelled }
        return nil
    }

    /// CHE-218: judges one old-yardstick loss, a box the yardstick painted and the branch did not.
    /// The box is order-dependent only when all of these hold, so a doubt keeps it a loss:
    /// 1. it is one line of the original page, and every line of every read maps to exactly one;
    /// 2. some read holds a match that paints it, and every such match, in every read and every
    ///    `flag` reading, holds two or more entries of the read and spans two or more page lines;
    /// 3. in every reading of the original page (every line, sorted as main sorts it, and again
    ///    without the faint lines; each with and without blank and faint lines) that holds all of
    ///    a match's lines, some page line the match does not include sits between two of them,
    ///    and at least one of those lines was painted out in the image the match was read from;
    ///    in each such reading of the same kind as the one the match came from (every line,
    ///    blank lines out, faint lines out, both), every one of those lines was painted out;
    /// 4. frozen main reading the original page whole (its layout, the page as two plain passes,
    ///    which main sorts, so they differ only where `Layout.sorted` keeps input order on a
    ///    tie, and the text output's lines) does not paint the box;
    /// 5. the box's text holds no rule's placeholder;
    /// 6. every logged read passes `readVerdict`: frozen main replaying it paints the box without
    ///    the backstop wherever it paints it at all, wherever it holds a match, and only where a
    ///    match is confirmed by the read whole.
    /// So the match exists only on a page that earlier paint made: lines apart on the original
    /// came together once the lines between were painted. `judgeLoss` adds the branch's copy.
    static func classifyLoss(_ box: MaskBox, page: [OCRLine], reads: [YardstickRead], redactor: Redactor,
                             minConfidence: Float, isPainted: (CGImage, CGRect) -> Bool) -> LossVerdict {
        func index(_ r: CGRect) -> Int? {
            let hits = page.indices.filter { page[$0].bbox == r }
            return hits.count == 1 ? hits[0] : nil
        }
        guard let target = index(box.rect) else { return .unknownLine }
        // The original page's readings, as page-line indices, with their kinds.
        var originals: [(order: [Int], kinds: Set<ReadingKind>)] = []
        for (base, faintFree) in [(page, false), (page.filter { $0.confidence >= minConfidence }, true)] {
            var order: [Int] = []
            for l in Layout.sorted(base) {
                guard let i = index(l.bbox) else { return .unknownLine }
                order.append(i)
            }
            for r in readings(count: order.count, text: { page[order[$0]].text }, confidence: { page[order[$0]].confidence },
                              minConfidence: minConfidence, faintFree: faintFree) {
                let o = r.idx.map { order[$0] }
                if let k = originals.firstIndex(where: { $0.order == o }) { originals[k].kinds.formUnion(r.kinds) }
                else { originals.append((o, r.kinds)) }
            }
        }
        var witnesses: [Witness] = []
        var perRead: [(witnessed: Bool, confirmed: Bool)] = []
        for read in reads {
            guard let seqs = sequences(read, index: index, minConfidence: minConfidence) else { return .unknownLine }
            var witnessed = false, confirmed = false
            for (seq, faintFree) in seqs {
                for r in readings(count: seq.count, text: { seq[$0].text }, confidence: { seq[$0].confidence },
                                  minConfidence: minConfidence, faintFree: faintFree) {
                    for m in matches(painting: target, in: seq, reading: r.idx, redactor: redactor) {
                        witnesses.append(Witness(lines: m.lines, entries: m.entries, confirmed: m.confirmed,
                                                 kinds: r.kinds, image: read.image))
                        witnessed = true
                        if m.confirmed { confirmed = true }
                    }
                }
            }
            perRead.append((witnessed, confirmed))
        }
        guard !witnesses.isEmpty else { return .noWitness }
        for w in witnesses {
            if w.entries < 2 || w.lines.count < 2 { return .singleLine }
            let holding = originals.filter { w.lines.isSubset(of: $0.order) }
            let sameKind = holding.filter { !$0.kinds.isDisjoint(with: w.kinds) }
            for o in holding {
                let at = o.order.indices.filter { w.lines.contains(o.order[$0]) }
                let between = o.order[at.first!...at.last!].filter { !w.lines.contains($0) }
                if between.isEmpty { return .consecutive }
                if !between.contains(where: { isPainted(w.image, page[$0].bbox) }) { return .notPaintedBetween }
                // Neon N1-2: in a reading of the same kind as the match's (every holding reading
                // when none is), one painted line is not enough: every line between was painted.
                if sameKind.isEmpty || sameKind.contains(where: { $0.order == o.order }),
                   !between.allSatisfy({ isPainted(w.image, page[$0].bbox) }) { return .notPaintedBetween }
            }
        }
        let whole = MaskerMainCE8487D.boxes(layout: Layout.render(page), plain: [page, page.reversed()],
                                            textOutput: Layout.render(page.filter { $0.confidence >= minConfidence }),
                                            redactor: redactor, minConfidence: minConfidence)
        if whole.contains(where: { Masker.covered(box.rect, by: $0.rect) }) { return .onOriginalPage }
        if redactor.rules.contains(where: { page[target].text.contains("[\($0.name)]") }) { return .placeholderLine }
        for (read, seen) in zip(reads, perRead) {
            if let v = readVerdict(box, read: read, witnessed: seen.witnessed, confirmed: seen.confirmed,
                                   redactor: redactor, minConfidence: minConfidence) { return v }
        }
        return .orderDependent
    }

    /// Bot comment 1: true when frozen main, re-reading the branch's own masked copy the way its
    /// re-read rounds do (`findBoxes`, no text output), still finds `box` on a line the branch
    /// left unpainted (a box that is not inside one of the branch's padded paints).
    static func branchCopyShows(_ box: MaskBox, image: CGImage, branch: [MaskBox], redactor: Redactor,
                                minConfidence: Float, ocr: Masker.OCRSource) throws -> Bool {
        let copy = try Masker.paint(image, boxes: branch)
        let reread = try MaskerMainCE8487D.findBoxes(in: copy, redactor: redactor, minConfidence: minConfidence,
                                                     textOutput: [], ocr: ocr)
        let painted = branch.map { Masker.painted($0.rect, width: copy.width, height: copy.height) }
        return reread.contains { b in
            Masker.covered(box.rect, by: b.rect) && !painted.contains { Masker.covered(b.rect, by: $0) }
        }
    }

    /// CHE-218: `classifyLoss`, then, for a box it finds order-dependent, the branch's own copy
    /// (`branchCopyShows`, read with `ocr`, main's own source): a box main still finds there
    /// is shown by the branch's output, whatever order made it, so it is a loss.
    static func judgeLoss(_ box: MaskBox, page: [OCRLine], reads: [YardstickRead], image: CGImage, branch: [MaskBox],
                          redactor: Redactor, minConfidence: Float, ocr: Masker.OCRSource,
                          isPainted: (CGImage, CGRect) -> Bool) throws -> LossVerdict {
        let v = classifyLoss(box, page: page, reads: reads, redactor: redactor, minConfidence: minConfidence, isPainted: isPainted)
        guard v == .orderDependent else { return v }
        if try branchCopyShows(box, image: image, branch: branch, redactor: redactor, minConfidence: minConfidence, ocr: ocr) {
            return .branchStillShows
        }
        return v
    }

    /// CHE-218: the boxes the old yardstick's last re-read still found, the ones that made it
    /// refuse after its last round. A re-read round reads the painted image once with the layout
    /// pass and both plain passes (`findBoxes`, no text output), so its reads are the last three
    /// logged, all of one image that is not the original. A painted-out line is not read back,
    /// so the boxes left unpainted on that image are the round's fresh ones. Nil when the log
    /// does not have that shape (a refusal before any re-read).
    static func lastRoundFresh(_ reads: [YardstickRead], redactor: Redactor, minConfidence: Float,
                               isPainted: (CGImage, CGRect) -> Bool) -> [MaskBox]? {
        guard reads.count >= 4 else { return nil }
        let last = Array(reads.suffix(3))
        guard let layout = last[0].rendered, let first = last[1].plain, let second = last[2].plain,
              last.allSatisfy({ $0.image === last[0].image }), last[0].image !== reads[0].image else { return nil }
        return MaskerMainCE8487D.boxes(layout: layout, plain: [first, second], redactor: redactor, minConfidence: minConfidence)
            .filter { !isPainted(last[0].image, $0.rect) }
    }

    /// Every page once, as `differential` shares them out.
    private func bandedDifferential(seed: UInt64, pages: Int) throws -> BandedCounts {
        let shards = try Sharded.run { try bandedDifferential(seed: seed, pages: pages, shard: $0, of: $1) }
        var c = Sharded.sum(shards, into: BandedCounts(), BandedCounts.fields)
        for s in shards {
            c.legacyVerdicts.merge(s.legacyVerdicts, uniquingKeysWith: +)
            c.roundsMain.merge(s.roundsMain, uniquingKeysWith: +)
            c.roundsBranch.merge(s.roundsBranch, uniquingKeysWith: +)
        }
        print("mask differential, banded: seed \(seed): \(c)")
        return c
    }

    private func bandedDifferential(seed: UInt64, pages: Int, shard: Int, of: Int) throws -> BandedCounts {
        var g = LCG(s: seed)
        var c = BandedCounts()
        for p in 0..<pages {
            // Three pages in four are tall: a second generated page below the first, past one band.
            var lines = page(&g)
            if g.below(4) != 0 {
                let offset = CGFloat(500 + g.below(700))
                lines += page(&g).map { var l = $0; l.bbox.origin.y += offset; return l }
            }
            // Same generator calls as before: the pattern is picked only for a custom-rule page.
            let pattern: String? = g.below(2) == 0 ? nil : g.pick(Self.patterns)
            let r: Redactor = try pattern.map { try span($0) } ?? Redactor()
            var script = BandedScript(lines: lines)
            // One line in three is one main's unbanded passes miss.
            for i in lines.indices where g.below(3) == 0 { script.small.insert(i) }
            // One page in three: a set-aside reading of one line, sometimes secret-shaped.
            if g.below(3) == 0, !lines.isEmpty {
                let home = lines[g.below(lines.count)].bbox
                script.alternates = [OCRLine(text: g.pick([Self.password, Self.mail, "alpha", "zz123456", "bravo head"]),
                                             bbox: home, confidence: 0.9, cellWidth: 7, cellVariation: 0.2)]
            }
            guard p % of == shard else { continue }
            c.pages += 1
            c.smallLines += script.small.count
            let image = Self.canvas(for: lines)
            let ocr = script.ocr
            let live = Self.run { try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: ocr) }
            let main = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor, ocr: script.mainOCR) }
            if case let .result(mb, _) = main, case let .result(lb, _) = live { c.losses += Self.losses(main: mb, branch: lb) }
            // The old yardstick: frozen main fed the banded checked page, a read main never made, so
            // its later rounds read pages main never painted. CHE-218: each box it paints that the
            // branch does not is judged from the reads it made (logged here) and the branch's own
            // copy; only a loss whose every match exists because paint brought apart lines together,
            // and that main does not find on the branch's copy, is let through.
            let log = ReadLog()
            let legacy = Self.run { try MaskerMainCE8487D.mask(image, redactor: r, minConfidence: Self.floor,
                                                               ocr: Self.recorded(ocr, log)) }
            if case let .result(mb, _) = legacy, case let .result(lb, _) = live {
                for lost in Self.lostBoxes(main: mb, branch: lb) {
                    c.legacyLosses += 1
                    let verdict = try Self.judgeLoss(lost, page: lines, reads: log.reads, image: image, branch: lb,
                                                     redactor: r, minConfidence: Self.floor, ocr: script.mainOCR,
                                                     isPainted: script.pixels.isBlack)
                    c.legacyVerdicts["\(verdict)", default: 0] += 1
                    if verdict == .orderDependent { c.legacyOrderDependent += 1 } else { c.legacyUnexplained += 1 }
                    print("old yardstick loss: page \(p), rule \(pattern ?? "default"), box \(lost.rect) \(lost.reason), "
                          + "verdict \(verdict)")
                }
            }
            if case let .threw(kind, why) = legacy, case let .result(lb, _) = live {
                // Reported, never failed, as before. Judged the same way (`judgeLoss`) when the boxes
                // its last round still found are each order-dependent: then paint order is also why
                // it never settled.
                c.legacyThrewBranchReturned += 1
                let fresh = Self.lastRoundFresh(log.reads, redactor: r, minConfidence: Self.floor, isPainted: script.pixels.isBlack)
                let verdicts = try (fresh ?? []).map {
                    try Self.judgeLoss($0, page: lines, reads: log.reads, image: image, branch: lb, redactor: r,
                                       minConfidence: Self.floor, ocr: script.mainOCR, isPainted: script.pixels.isBlack)
                }
                if !verdicts.isEmpty, verdicts.allSatisfy({ $0 == .orderDependent }) { c.legacyThrewOrderDependent += 1 }
                print("old yardstick refused where the branch returned: page \(p), rule \(pattern ?? "default"), \(kind): \(why); "
                      + "last round still found \(fresh.map { $0.map(\.rect) }.map { "\($0)" } ?? "unknown"), verdicts \(verdicts)")
            }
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
        return c
    }

    private func check(_ c: BandedCounts) {
        XCTAssertEqual(c.losses, 0, "the banded branch painted less than main")
        XCTAssertEqual(c.legacyUnexplained, 0, "the branch painted less than the old yardstick, and paint order does not explain it")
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

    // MARK: - CHE-218: the classifier for old-yardstick losses

    /// Swift: one prose line at a free position, so rows can sit far enough apart that paint
    /// padding never reaches the next row's centre.
    private func at(_ text: String, y: CGFloat) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 0, y: y, width: max(7, CGFloat(text.count) * 7.5), height: 16),
                confidence: 0.95, cellWidth: 7, cellVariation: 0.2)
    }

    /// One plain read of `page` with the lines at `paintedOut` painted black: what the yardstick's
    /// re-read of its masked copy sees.
    private func readAfterPainting(_ page: [OCRLine], paintedOut: [Int]) throws -> YardstickRead {
        let image = try Masker.paint(Self.canvas(for: page), boxes: paintedOut.map { MaskBox(rect: page[$0].bbox, reason: .redacted) })
        let shown = page.indices.filter { !paintedOut.contains($0) }.map { page[$0] }
        return YardstickRead(image: image, rendered: nil, plain: shown)
    }

    private func span(_ pattern: String) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [["name": "SPAN", "pattern": pattern]])))
    }

    /// The 13131 shape: `alpha` and `charlie1` have two lines between them on the original page,
    /// so `alpha\n[^\n]*\ncharlie` never matches there. With `mid` painted out, the re-read puts
    /// `alpha`, `bravo head` and `charlie1` in a row and the rule matches across the gap.
    func testYardstickLossAcrossPaintedLineIsOrderDependent() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie1", y: 120)]
        let read = try readAfterPainting(page, paintedOut: [1])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[3].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"alpha\n[^\n]*\ncharlie"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .orderDependent)
    }

    /// The same match on a page where its three lines are already in a row: the secret is on the
    /// original page, so the loss is real whatever was painted before the read.
    func testYardstickLossOnConsecutiveLinesIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("bravo head", y: 40), at("charlie1", y: 80), at("zz123", y: 120)]
        let read = try readAfterPainting(page, paintedOut: [3])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[2].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"alpha\n[^\n]*\ncharlie"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .consecutive)
    }

    /// A secret on one line is a real loss, even when the read it was found in had paint in it.
    func testYardstickLossOnOneLineIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("x", y: 40), at(Self.password, y: 80)]
        let read = try readAfterPainting(page, paintedOut: [1])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[2].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: Redactor(), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .singleLine)
    }

    /// Lines merely unread between the matched ones (nothing painted) are not paint order: the
    /// read that formed the match saw an unpainted page, so the loss is not tagged.
    func testYardstickLossAcrossUnreadLineIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie1", y: 120)]
        let read = YardstickRead(image: Self.canvas(for: page), rendered: nil, plain: [page[0], page[2], page[3]])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[3].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"alpha\n[^\n]*\ncharlie"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .notPaintedBetween)
    }

    /// A box no read can account for (here a faint line the yardstick painted `.lowConfidence`)
    /// has no witness and stays a loss.
    func testYardstickLossWithNoMatchIsNotTagged() throws {
        var page = [at("alpha", y: 0), at("mid", y: 40), at("bravo", y: 80)]
        page[1].confidence = 0.1
        let read = try readAfterPainting(page, paintedOut: [0])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[1].bbox, reason: .lowConfidence), page: page, reads: [read],
                                  redactor: try span(#"alpha\nbravo"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .noWitness)
    }

    private func rules(_ pairs: [(String, String)]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(
            withJSONObject: pairs.map { ["name": $0.0, "pattern": $0.1] })))
    }

    /// Bot comment 1: the 13131 shape, judged against the branch's own copy. A branch that paints
    /// only `mid` leaves `alpha`, `bravo head` and `charlie1` in a row on its copy, so main
    /// re-reading that copy finds the match and the copy shows `charlie1`: a loss, whatever order
    /// made it. A branch that also paints `alpha` leaves nothing to match: order-dependent.
    func testYardstickLossTheBranchCopyStillShowsIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie1", y: 120)]
        let read = try readAfterPainting(page, paintedOut: [1])
        let script = BandedScript(lines: page)
        let pixels = Pixels()
        let r = try span(#"alpha\n[^\n]*\ncharlie"#)
        let box = MaskBox(rect: page[3].bbox, reason: .redacted)
        func judge(_ painted: [Int]) throws -> LossVerdict {
            try Self.judgeLoss(box, page: page, reads: [read], image: Self.canvas(for: page),
                               branch: painted.map { MaskBox(rect: page[$0].bbox, reason: .redacted) }, redactor: r,
                               minConfidence: Self.floor, ocr: script.mainOCR, isPainted: pixels.isBlack)
        }
        XCTAssertEqual(try judge([1]), .branchStillShows)
        XCTAssertEqual(try judge([0, 1]), .orderDependent)
    }

    /// Bot comment 2: a read where frozen main paints the box only through its backstop. `\S\n\S`
    /// takes `aa` and `bb ` into one token; the backstop then finds the rule still matching
    /// across the sentinels and paints every line, `" z"` too, which no pair or span touches.
    func testYardstickReadPaintedOnlyByTheBackstopIsNotTagged() throws {
        let page = [at("aa", y: 0), at("bb ", y: 40), at(" z", y: 80)]
        let read = YardstickRead(image: Self.canvas(for: page), rendered: nil, plain: page)
        let r = try span(#"\S\n\S"#)
        let box = MaskBox(rect: page[2].bbox, reason: .redacted)
        XCTAssertTrue(Self.frozenPaints(box, read: read, redactor: r, minConfidence: Self.floor, backstop: true),
                      "frozen main must paint the box, or the page proves nothing")
        XCTAssertEqual(Self.readVerdict(box, read: read, witnessed: false, confirmed: false, redactor: r,
                                        minConfidence: Self.floor), .backstop)
    }

    /// Bot comment 2 and Neon N1-4: a rule anchored at the start of the text matches the window
    /// `a`, `m`, `c` from the middle of the re-read, but frozen main reads the read whole, where
    /// `z` comes first, so it never paints `c` from that read: the match does not explain the box.
    func testYardstickMatchFrozenMainDoesNotReproduceIsNotTagged() throws {
        let page = [at("z", y: 0), at("a", y: 40), at("x", y: 80), at("m", y: 120), at("c", y: 160)]
        let read = try readAfterPainting(page, paintedOut: [2])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[4].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"\Aa\n[^\n]*\nc"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .notReproduced)
    }

    /// Bot comment 2: a read frozen main paints the box from, with no match in it the window
    /// model confirms, is a path the classifier does not follow, so it stays a loss.
    func testYardstickReadPaintedWithoutAConfirmedMatchIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie1", y: 120)]
        let read = try readAfterPainting(page, paintedOut: [1])
        let r = try span(#"alpha\n[^\n]*\ncharlie"#)
        let box = MaskBox(rect: page[3].bbox, reason: .redacted)
        XCTAssertNil(Self.readVerdict(box, read: read, witnessed: true, confirmed: true, redactor: r, minConfidence: Self.floor))
        XCTAssertEqual(Self.readVerdict(box, read: read, witnessed: false, confirmed: false, redactor: r,
                                        minConfidence: Self.floor), .notModelled)
    }

    /// Second review: `.notModelled` worked out by `classifyLoss` itself, end to end. The first
    /// read is the 13131 shape, order-dependent on its own. In the second read `charlie1` is
    /// faint, so `flag`'s `shown` reading puts `bravo head` and `omega` together: the gap pair
    /// matches `PAIR` and paints the lines between, `charlie1` too. No window of that read that
    /// holds `charlie1` matches a rule, so frozen main paints the box there through a path the
    /// window model does not follow, and the loss must stay a failure.
    func testYardstickLossPaintedThroughAFaintGapPairIsNotModelled() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie1", y: 120), at("omega", y: 160)]
        let first = try readAfterPainting(page, paintedOut: [1])
        var faint = page[3]
        faint.confidence = 0.1
        let second = YardstickRead(image: Self.canvas(for: page), rendered: nil, plain: [page[2], faint, page[4]])
        let r = try rules([("SPAN", #"alpha\n[^\n]*\ncharlie"#), ("PAIR", #"bravo head\nomega"#)])
        let box = MaskBox(rect: page[3].bbox, reason: .redacted)
        let pixels = Pixels()
        XCTAssertTrue(Self.frozenPaints(box, read: second, redactor: r, minConfidence: Self.floor, backstop: false),
                      "frozen main must paint the box from the second read, or the page proves nothing")
        XCTAssertEqual(Self.classifyLoss(box, page: page, reads: [first], redactor: r, minConfidence: Self.floor,
                                         isPainted: pixels.isBlack), .orderDependent,
                       "the first read alone must be order-dependent, or the second read proves nothing")
        XCTAssertEqual(Self.classifyLoss(box, page: page, reads: [first, second], redactor: r, minConfidence: Self.floor,
                                         isPainted: pixels.isBlack), .notModelled)
    }

    /// Bot comment 2: a box whose own text holds the rule's placeholder can be painted by
    /// `flag`'s placeholder-neighbour path, which the window model does not follow.
    func testYardstickLossOnAPlaceholderLineIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie [SPAN]", y: 120)]
        let read = try readAfterPainting(page, paintedOut: [1])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[3].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"alpha\n[^\n]*\ncharlie"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .placeholderLine)
    }

    /// Bot comment 3: the 13131 shape with a second rule that matches `mid`, `bravo head` and
    /// `charlie1`, in a row on the original page. The re-read's match is still order-dependent,
    /// but main reading the original page whole paints `charlie1`: the secret is on the page.
    func testYardstickLossMainFindsOnTheOriginalPageIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("mid", y: 40), at("bravo head", y: 80), at("charlie1", y: 120)]
        let read = try readAfterPainting(page, paintedOut: [1])
        let pixels = Pixels()
        let r = try rules([("SPAN", #"alpha\n[^\n]*\ncharlie"#), ("MID", #"mid\nbravo head\ncharlie"#)])
        let v = Self.classifyLoss(MaskBox(rect: page[3].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: r, minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .onOriginalPage)
    }

    /// Neon N1-1: a rule that matches a ``` fence line on its own. With `mid` painted out, the
    /// re-read's fence sits between `alpha` and the code, so the hit paints `alpha` there and
    /// not on the original page (where `mid` is against the fence). The match is one line of
    /// the read, a fence, even though the fence paints two page lines.
    func testYardstickLossFromOneFenceLineIsSingleLine() throws {
        func code(_ t: String, y: CGFloat) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: 0, y: y, width: 64, height: 16), confidence: 0.95, cellWidth: 8, cellVariation: 0.01)
        }
        let page = [at("alpha", y: 0), at("mid", y: 40), code("code1111", y: 80), code("code2222", y: 120),
                    code("code3333", y: 160), at("omega is a long prose line", y: 200)]
        let image = try Masker.paint(Self.canvas(for: page), boxes: [MaskBox(rect: page[1].bbox, reason: .redacted)])
        let rendered = Layout.render(page.indices.filter { $0 != 1 }.map { page[$0] })
        XCTAssertTrue(Layout.textParts(rendered).contains { $0.line == nil }, "the code must be fenced, or the page proves nothing")
        let read = YardstickRead(image: image, rendered: rendered, plain: nil)
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[0].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"(?m)^```$"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .singleLine)
    }

    /// Neon N1-2: one painted line between the matched ones is not enough. `secret1` was painted
    /// out, but `tiny` was only unread (main's passes miss it), so the re-read's page is not one
    /// paint made: the match would form on a read that misses `tiny` with nothing painted.
    func testYardstickLossAcrossOnePaintedAndOneUnreadLineIsNotTagged() throws {
        let page = [at("alpha", y: 0), at("secret1", y: 40), at("bravo", y: 80), at("tiny", y: 120), at("charlie", y: 160)]
        let image = try Masker.paint(Self.canvas(for: page), boxes: [MaskBox(rect: page[1].bbox, reason: .redacted)])
        let read = YardstickRead(image: image, rendered: nil, plain: [page[0], page[2], page[4]])
        let pixels = Pixels()
        let v = Self.classifyLoss(MaskBox(rect: page[4].bbox, reason: .redacted), page: page, reads: [read],
                                  redactor: try span(#"alpha\nbravo\ncharlie"#), minConfidence: Self.floor, isPainted: pixels.isBlack)
        XCTAssertEqual(v, .notPaintedBetween)
    }

    // MARK: - CHE-133: the thin refusal only adds refusals

    struct ThinCounts: CustomStringConvertible {
        var pages = 0, thin = 0, newRefusals = 0, bothThrew = 0, notThin = 0, notThinDiffer = 0
        var mainThrewBranchReturned = 0, wrongThrow = 0, thinReturned = 0
        /// Swift: every count above, for `Sharded.sum`.
        static let fields: [WritableKeyPath<ThinCounts, Int>] = [
            \.pages, \.thin, \.newRefusals, \.bothThrew, \.notThin, \.notThinDiffer, \.mainThrewBranchReturned,
            \.wrongThrow, \.thinReturned,
        ]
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
        let c = Sharded.sum(try Sharded.run { try thinDifferential(seed: seed, pages: pages, shard: $0, of: $1) }, into: ThinCounts(), ThinCounts.fields)
        print("mask differential, thin: seed \(seed): \(c)")
        return c
    }

    private func thinDifferential(seed: UInt64, pages: Int, shard: Int, of: Int) throws -> ThinCounts {
        var g = LCG(s: seed)
        var c = ThinCounts()
        for p in 0..<pages {
            let lines = page(&g)
            var script = Script(lines: lines)
            script.thin = g.below(2) == 0
            // Some pages read nothing at all, so the blank refusal fires on main too.
            if g.below(10) == 0 { script.lines = [] }
            guard p % of == shard else { continue }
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
