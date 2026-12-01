// Swift. Gate G1 for banded OCR (CHE-133, CHE-203), revision 2R (2026-11-30, Ryan pick A): measure
// before building. Skipped unless CHEAPSHOT_MEASURE=1. Run it under the Vision lock, one run at a
// time, twice; both runs must print the same decision:
//   CHEAPSHOT_MEASURE=1 vision-lock.sh swift test --filter OCRBandingMeasurementTests
//
// For each synthetic card shape (BandingFixtures) it reads the whole image (accurate, and the fast
// probe's boxes), then for H in {1024, 768, 512} reads bands on crops with the default
// minimumTextHeight, merges them by the plan's rules 1-4 (mirrored here so this file stands on its
// own), and applies the rules, all through `ReadCoverage`, the measure the runtime guard uses:
//   R1  every drawn row (and the headline) is covered by the merged read;
//   R2  every planted token row and both rows of every two-line pair are covered (named on failure);
//   R3  banded: not thin and probe-box covered share >= 0.95; whole pass alone: thin on the tall
//       fixtures, not thin on the Menlo control.
// Decision: the largest H passing R1-R3 on all four fixtures. No H: XCTFail (STOP).
// Reported, not gating: exact token reads (misreads are CHE-207), the leave-one-out share, and
// a 5120x2880 26 px fixture. The earlier rule (banded count >= 0.95 of the fast count) is in git
// history; runs 1 and 2 under it stopped.
import XCTest
import Vision
import CoreGraphics
@testable import CheapshotCore

final class OCRBandingMeasurementTests: XCTestCase {
    static let heights = [1024, 768, 512]
    static let floor: Float = 0.3
    static let edge: CGFloat = 3
    static let gateShare = 0.95

    struct Whole {
        var name: String, lines: [OCRLine], probe: [CGRect]?, seconds: Double, probeSeconds: Double
        var thin: Bool, share: Double, tokensExact: Int, headlineRead: Bool
    }

    struct Arm {
        var fixture: String, h: Int, bands: Int, merged: Int, oldRows: Int, rows: Int
        var unreadRows: [CGRect], secretMisses: [String]
        var probe: Int, covered: Int, thin: Bool, tokensExact: Int, tokens: Int, misreads: [String]
        var leaveOneOut: Double, seconds: Double
        var share: Double { probe == 0 ? 0 : Double(covered) / Double(probe) }
        var r1: Bool { unreadRows.isEmpty }
        var r2: Bool { secretMisses.isEmpty }
        var r3: Bool { !thin && share >= gateShare }
    }

    func testMeasureBanding() throws {
        guard ProcessInfo.processInfo.environment["CHEAPSHOT_MEASURE"] == "1" else {
            throw XCTSkip("measurement only: set CHEAPSHOT_MEASURE=1 and run under the Vision lock")
        }
        var arms: [Arm] = [], wholes: [Whole] = []
        var wholeOK: [String: Bool] = [:]
        for (spec, gating) in BandingFixtures.specs.map({ ($0, true) }) + BandingFixtures.extraSpecs.map({ ($0, false) }) {
            let fx = BandingFixtures.make(spec)
            let img = fx.image
            let drawn = fx.rows + (fx.headline.map { [$0.row] } ?? [])
            // Warm Vision on this image first, so no timing below holds a cold compile.
            _ = try OCR.recognize(image: img, minConfidence: Self.floor, banded: false, budget: ReadBudget())
            var t = Date()
            let whole = try OCR.recognize(image: img, minConfidence: Self.floor, banded: false, budget: ReadBudget()).lines
            let wholeSeconds = Date().timeIntervalSince(t)
            t = Date()
            let probe = try Self.fastBoxes(img)
            let probeSeconds = Date().timeIntervalSince(t)
            let w = Whole(name: fx.name, lines: whole, probe: probe, seconds: wholeSeconds, probeSeconds: probeSeconds,
                          thin: ReadCoverage.isThin(probe: probe, read: whole.map(\.bbox)),
                          share: Self.share(probe, whole.map(\.bbox)),
                          tokensExact: fx.tokens.filter { tok in whole.contains { $0.text.contains(tok.text) } }.count,
                          headlineRead: fx.headline.map { h in whole.contains { $0.text.contains(h.text) } } ?? false)
            wholes.append(w)
            wholeOK[fx.name] = gating ? (w.thin == spec.wholeThin) : true
            for h in Self.heights where img.height > h {
                let t0 = Date()
                let tops = Self.tops(height: img.height, h: h)
                var bands: [(top: Int, lines: [OCRLine])] = []
                for top in tops { bands.append((top, try Self.readBand(img, top: top, h: h))) }
                let merged = Self.merge(whole: whole, bands: bands, h: h, imageHeight: img.height)
                let seconds = Date().timeIntervalSince(t0)
                let readBoxes = merged.map(\.bbox)
                let unreadRows = ReadCoverage.unread(probe: drawn, read: readBoxes)
                var secretMisses: [String] = []
                for tok in fx.tokens where !ReadCoverage.unread(probe: [tok.row], read: readBoxes).isEmpty {
                    secretMisses.append("token row y=\(Int(tok.row.minY))")
                }
                for p in fx.pairs {
                    for (label, r) in [("top", p.rows.0), ("bottom", p.rows.1)]
                    where !ReadCoverage.unread(probe: [r], read: readBoxes).isEmpty {
                        secretMisses.append("pair \(label) row y=\(Int(r.minY))")
                    }
                }
                let usable = (probe ?? []).filter { Self.isUsable($0) }
                let covered = usable.count - ReadCoverage.unread(probe: usable, read: readBoxes).count
                var misreads: [String] = []
                for tok in fx.tokens where !merged.contains(where: { $0.text.contains(tok.text) }) {
                    let near = merged.filter { abs($0.bbox.midY - tok.row.midY) < tok.row.height / 2 + 2 }.map(\.text)
                    misreads.append("\(tok.text) row y=\(Int(tok.row.minY)) read: \(near)")
                }
                let arm = Arm(fixture: fx.name, h: h, bands: tops.count, merged: merged.count,
                              oldRows: fx.rows.filter { r in merged.contains { abs($0.bbox.midY - r.midY) < r.height / 2 + 2 } }.count,
                              rows: drawn.count, unreadRows: unreadRows, secretMisses: secretMisses,
                              probe: usable.count, covered: covered,
                              thin: ReadCoverage.isThin(probe: probe, read: readBoxes),
                              tokensExact: fx.tokens.count - misreads.count, tokens: fx.tokens.count, misreads: misreads,
                              leaveOneOut: Self.leaveOneOut(drawn: drawn, probe: usable, merged: readBoxes), seconds: seconds)
                arms.append(arm)
                let verdict = !gating ? "reported" : (arm.r1 && arm.r2 && arm.r3 ? "PASS" : "fail")
                print(String(format: "G1 %@ H=%d bands=%d merged=%d R1 unread=%d/%d R2 misses=%d R3 covered=%d/%d share=%.3f thin=%@ exact=%d/%d loo=%.3f %.1fs %@",
                             arm.fixture, h, arm.bands, arm.merged, arm.unreadRows.count, arm.rows, arm.secretMisses.count,
                             arm.covered, arm.probe, arm.share, arm.thin ? "yes" : "no", arm.tokensExact, arm.tokens,
                             arm.leaveOneOut, seconds, verdict))
                for r in unreadRows { print("G1   R1 unread row: y=\(Int(r.minY)) h=\(Int(r.height))") }
                for m in secretMisses { print("G1   R2 unread secret: \(m)") }
            }
        }

        print("G1 whole pass (accurate lines, fast probe boxes, covered share, thin):")
        for w in wholes {
            print(String(format: "G1   %@ whole accurate=%d (%.2fs) probe=%@ (%.2fs) share=%.3f thin=%@ tokens exact=%d headline %@ | R3 whole %@",
                         w.name, w.lines.count, w.seconds, w.probe.map { "\($0.count)" } ?? "failed", w.probeSeconds, w.share,
                         w.thin ? "yes" : "no", w.tokensExact, w.headlineRead ? "read" : "missed",
                         (wholeOK[w.name] ?? false) ? "ok" : "FAIL"))
        }
        print("G1 table (fixture | H | bands | merged | old midY rows | R1 drawn rows covered | R2 secret misses | R3 probe covered | share | thin | exact tokens | leave-one-out | s | verdict):")
        for a in arms {
            let gating = BandingFixtures.specs.contains { $0.name == a.fixture }
            print(String(format: "G1 | %@ | %d | %d | %d | %d | %d/%d | %d | %d/%d | %.3f | %@ | %d/%d | %.3f | %.1f | %@",
                         a.fixture, a.h, a.bands, a.merged, a.oldRows, a.rows - a.unreadRows.count, a.rows, a.secretMisses.count,
                         a.covered, a.probe, a.share, a.thin ? "yes" : "no", a.tokensExact, a.tokens, a.leaveOneOut, a.seconds,
                         !gating ? "reported" : (a.r1 && a.r2 && a.r3 && (wholeOK[a.fixture] ?? false) ? "PASS" : "fail")))
        }
        print("G1 exact token misreads (reported, not gating; CHE-207):")
        for a in arms { for m in a.misreads { print("G1   CHE-207 \(a.fixture) H=\(a.h): \(m)") } }

        // The rule: the largest H passing R1-R3 on every gating fixture.
        func passes(_ name: String, _ h: Int) -> Bool {
            guard wholeOK[name] ?? false,
                  let a = arms.first(where: { $0.fixture == name && $0.h == h }) else { return false }
            return a.r1 && a.r2 && a.r3
        }
        let chosen = Self.heights.first { h in BandingFixtures.specs.allSatisfy { passes($0.name, h) } }
        for spec in BandingFixtures.specs {
            print("G1 fixture \(spec.name): passing H = \(Self.heights.filter { passes(spec.name, $0) })")
        }
        if let h = chosen {
            let loo = arms.filter { $0.h == h && BandingFixtures.specs.map(\.name).contains($0.fixture) }.map(\.leaveOneOut).min() ?? 0
            print(String(format: "G1 leave-one-out at H = %d: min %.3f over the gating fixtures (%@)", h, loo,
                         loo >= Self.gateShare ? "at or over 0.95" : "UNDER 0.95: report before build"))
            print("G1 decision: H = \(h)")
            // The built constant is the pick (runs 3 and 4, 2026-11-30, both H = 512).
            XCTAssertEqual(Bands.height, h, "Bands.height must equal the G1 pick")
        } else {
            print("G1 decision: no H passes R1-R3 on every fixture: STOP")
            XCTFail("G1: no H passes R1-R3 on every fixture (STOP; see the G1 table above)")
        }
    }

    /// Band tops: stride H - 192, last band anchored to the bottom.
    static func tops(height: Int, h: Int) -> [Int] {
        var tops: [Int] = []
        var t = 0
        while t + h < height { tops.append(t); t += h - BandingFixtures.overlap }
        tops.append(height - h)
        return tops
    }

    /// The fast probe's boxes, configured as `OCR.fastBoxes` is (fast, no language
    /// correction, same floor). Nil when the request fails, as the runtime probe.
    static func fastBoxes(_ img: CGImage) throws -> [CGRect]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do { return try OCR.perform(request, on: img, minConfidence: floor, roi: nil, budget: ReadBudget()).map(\.bbox) }
        catch { return nil }
    }

    /// A box ReadCoverage would use: it is kept by `unread` against an empty read. Uses only the
    /// public API, so the dropped (non-finite or zero-area) boxes match the runtime exactly.
    static func isUsable(_ r: CGRect) -> Bool { !ReadCoverage.unread(probe: [r], read: []).isEmpty }

    /// Covered share of the usable probe boxes.
    static func share(_ probe: [CGRect]?, _ read: [CGRect]) -> Double {
        let usable = (probe ?? []).filter { Self.isUsable($0) }
        guard !usable.isEmpty else { return 0 }
        return Double(usable.count - ReadCoverage.unread(probe: usable, read: read).count) / Double(usable.count)
    }

    /// One band's accurate read on a crop, boxes in full-image pixels.
    static func readBand(_ img: CGImage, top: Int, h: Int) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let band = try XCTUnwrap(img.cropping(to: CGRect(x: 0, y: top, width: img.width, height: h)))
        let lines = try OCR.perform(request, on: band, minConfidence: floor, roi: nil, budget: ReadBudget())
        return lines.map { var l = $0; l.bbox = l.bbox.offsetBy(dx: 0, dy: CGFloat(top)); return l }
    }

    /// Leave-one-out: for each drawn row, drop the merged lines over it and check that some probe
    /// box near it becomes unread. The share of rows where that holds is how much the guard
    /// would notice one missing row. A row with no probe box near it counts as not noticed.
    static func leaveOneOut(drawn: [CGRect], probe: [CGRect], merged: [CGRect]) -> Double {
        guard !drawn.isEmpty else { return 0 }
        var noticed = 0
        for r in drawn {
            let near = probe.filter { $0.intersects(r) }
            guard !near.isEmpty else { continue }
            let kept = merged.filter { m in
                let v = min(m.maxY, r.maxY) - max(m.minY, r.minY)
                return !(v > 0.5 * min(m.height, r.height) && m.intersects(r))
            }
            let before = Set(ReadCoverage.unread(probe: near, read: merged).map { "\($0)" })
            if ReadCoverage.unread(probe: near, read: kept).contains(where: { !before.contains("\($0)") }) { noticed += 1 }
        }
        return Double(noticed) / Double(drawn.count)
    }

    /// The plan's merge rules 1-4 (rule 5's fragments are not kept: they would only add cover).
    static func merge(whole: [OCRLine], bands: [(top: Int, lines: [OCRLine])], h: Int, imageHeight: Int) -> [OCRLine] {
        func area(_ r: CGRect) -> CGFloat { r.isNull || r.isEmpty ? 0 : r.width * r.height }
        func coveredShare(_ r: CGRect, by boxes: [CGRect]) -> CGFloat {
            let a = area(r)
            guard a > 0 else { return 1 }
            return min(1, boxes.reduce(0) { $0 + area($1.intersection(r)) } / a)
        }
        let wholeBoxes = whole.map(\.bbox)
        var added: [(line: OCRLine, band: Int, margin: CGFloat)] = []
        for (k, band) in bands.enumerated() {
            let top = CGFloat(band.top), bottom = CGFloat(band.top + h)
            let topInterior = band.top > 0, bottomInterior = band.top + h < imageHeight
            for l in band.lines {
                let cut = (topInterior && l.bbox.minY < top + edge) || (bottomInterior && l.bbox.maxY > bottom - edge)
                if cut { continue }
                guard coveredShare(l.bbox, by: wholeBoxes) < 0.5 else { continue }
                let margin = min(l.bbox.midY - top, bottom - l.bbox.midY)
                if let j = added.firstIndex(where: { $0.band != k && area($0.line.bbox.intersection(l.bbox)) >= 0.5 * min(area($0.line.bbox), area(l.bbox)) }) {
                    if margin > added[j].margin { added[j] = (l, k, margin) }
                    continue
                }
                added.append((l, k, margin))
            }
        }
        return whole + added.map(\.line)
    }
}
