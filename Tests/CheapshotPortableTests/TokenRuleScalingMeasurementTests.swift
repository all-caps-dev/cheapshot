import XCTest
import Foundation
@testable import CheapshotPortable

/// Measurement only: how the Redactor scales on one line of repeated "token: ".
///
/// The question is whether the cost on that shape grows faster than linearly, and which rule
/// carries it. No timing is asserted, because CI runners are noisy; each run only has to finish
/// and return output. The test is gated: without CHEAPSHOT_MEASURE_OUT it is skipped, and with it
/// set the numbers are written as markdown to that path (the Verify command sets it).
final class TokenRuleScalingMeasurementTests: XCTestCase {
    /// Lengths in characters. Each consecutive doubling gives one ratio time(2n)/time(n).
    private static let lengths = [12_500, 25_000, 50_000, 100_000, 200_000]

    /// Swift: the fixture join marker, U+27E6 U+27E7, the same one GoldenTests uses. A committed
    /// fixture never holds a whole secret-shaped string for scanners to flag.
    private static let joinMarker = "\u{27E6}\u{27E7}"

    private static func assemble(_ raw: String) -> String {
        raw.replacingOccurrences(of: joinMarker, with: "")
    }

    /// Swift: the target unit. Assembled from parts so the whole string is not written raw.
    private static var tokenUnit: String { assemble("to" + joinMarker + "ken: ") }

    /// Swift: the control unit. Lorem words only, with no "token" substring in it.
    private static let loremUnit =
        "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor "

    /// Swift: repeat `unit` to exactly `length` characters, cutting the last copy short.
    private static func line(_ unit: String, length: Int) -> String {
        guard !unit.isEmpty, length > 0 else { return "" }
        var s = String(repeating: unit, count: length / unit.count + 1)
        if s.count > length { s = String(s.prefix(length)) }
        return s
    }

    private static func seconds(_ v: Double) -> String { String(format: "%.3f", v) }
    private static func ratio(_ v: Double) -> String { String(format: "%.2f", v) }

    private struct Row {
        let length: Int
        let fullToken, fullControl, tokenAlone, secretAlone: Double
    }

    private struct Doubling {
        let to: Int
        let fullToken, fullControl, tokenAlone, secretAlone: Double
    }

    /// Swift: best of three runs, in seconds. Only sanity is asserted: the call returns a
    /// non-empty string and nothing crashes. Timing is never asserted.
    private func bestOfThree(_ label: String, _ run: () -> String) -> Double {
        var best = Double.infinity
        for _ in 0..<3 {
            let start = DispatchTime.now().uptimeNanoseconds
            let out = run()
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            XCTAssertFalse(out.isEmpty, "\(label): redact returned empty output")
            if elapsed < best { best = elapsed }
        }
        return best
    }

    func testRedactorScalingOnRepeatedTokenShapeIsMeasured() throws {
        guard let path = ProcessInfo.processInfo.environment["CHEAPSHOT_MEASURE_OUT"], !path.isEmpty else {
            throw XCTSkip("measurement only: set CHEAPSHOT_MEASURE_OUT=<report path> to run it and write the report")
        }
        // The Redactor already takes a rule list, so a single builtin can be run on its own.
        // The keyword-assignment SECRET rule is the one flagged rescansValues, which is the rule
        // that reads the value after "token:".
        guard let tokenRule = Rule.builtin.first(where: { $0.name == "TOKEN" }),
              let secretRule = Rule.builtin.first(where: { $0.name == "SECRET" && $0.rescansValues })
        else {
            return XCTFail("builtin rules missing: TOKEN or the SECRET assignment rule")
        }

        let full = Redactor()
        let tokenOnly = Redactor(rules: [tokenRule])
        let secretOnly = Redactor(rules: [secretRule])

        var rows: [Row] = []
        for n in Self.lengths {
            let tokenLine = Self.line(Self.tokenUnit, length: n)
            let controlLine = Self.line(Self.loremUnit, length: n)
            // Sanity, not timing: exact length, the token shape redacts, the control stays clean.
            XCTAssertEqual(tokenLine.count, n)
            XCTAssertEqual(controlLine.count, n)
            XCTAssertNotEqual(full.redact(tokenLine).text, tokenLine, "token shape should redact at \(n)")
            XCTAssertEqual(full.redact(controlLine).text, controlLine, "control should not redact at \(n)")

            let fullToken = bestOfThree("full token \(n)") { full.redact(tokenLine).text }
            let fullControl = bestOfThree("full control \(n)") { full.redact(controlLine).text }
            let tokenAlone = bestOfThree("TOKEN only \(n)") { tokenOnly.redact(tokenLine).text }
            let secretAlone = bestOfThree("SECRET only \(n)") { secretOnly.redact(tokenLine).text }
            rows.append(Row(length: n, fullToken: fullToken, fullControl: fullControl,
                            tokenAlone: tokenAlone, secretAlone: secretAlone))
            print("n=\(n) fullToken=\(Self.seconds(fullToken)) fullControl=\(Self.seconds(fullControl)) "
                  + "TOKENonly=\(Self.seconds(tokenAlone)) SECRETonly=\(Self.seconds(secretAlone))")
        }

        // Ratios only across a real doubling, never across an uneven step.
        var doublings: [Doubling] = []
        for i in 1..<rows.count where rows[i - 1].length * 2 == rows[i].length {
            let a = rows[i - 1], b = rows[i]
            func r(_ x: Double, _ y: Double) -> Double { y > 0 ? x / y : .nan }
            doublings.append(Doubling(to: b.length,
                                      fullToken: r(b.fullToken, a.fullToken),
                                      fullControl: r(b.fullControl, a.fullControl),
                                      tokenAlone: r(b.tokenAlone, a.tokenAlone),
                                      secretAlone: r(b.secretAlone, a.secretAlone)))
        }

        let md = buildReport(rows: rows, doublings: doublings)
        writeReport(md, path: path)
    }

    /// Swift: write the markdown to the path named by CHEAPSHOT_MEASURE_OUT. The parent folder
    /// is created when it does not exist yet.
    private func writeReport(_ md: String, path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            XCTFail("could not write \(expanded): \(error)")
        }
    }

    /// Swift: the markdown the Verify command writes to docs/measurements/.
    private func buildReport(rows: [Row], doublings: [Doubling]) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let cpu = ProcessInfo.processInfo.processorCount
        let stamp = ISO8601DateFormatter().string(from: Date())

        var md = ""
        md += "# TOKEN rule scaling on repeated \"token: \" input\n\n"
        md += "Measured \(stamp).\n\n"
        md += "- macOS version: \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)\n"
        md += "- OS build string: \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        md += "- CPU count: \(cpu)\n"
        md += "- Commit: " + (ProcessInfo.processInfo.environment["CHEAPSHOT_MEASURE_COMMIT"] ?? "not recorded") + "\n"
        md += "- Rerun: CHEAPSHOT_MEASURE_COMMIT=$(git rev-parse --short HEAD) "
        md += "CHEAPSHOT_MEASURE_OUT=$PWD/docs/measurements/token-rule-scaling-2026-11.md "
        md += "swift test --filter TokenRuleScalingMeasurementTests\n"
        md += "- \"SECRET assignment rule\" is the one built-in SECRET rule with rescansValues (the "
        md += "keyword-assignment rule); Rule.builtin has "
        md += "\"\(Rule.builtin.filter { $0.name == "SECRET" }.count)\" rules named SECRET.\n"
        md += "- Redactor: built from Rule.builtin. The isolated runs use Redactor(rules:), which "
        md += "the API already supports, so no API change was needed.\n\n"

        md += "## Timings, best of 3 runs (seconds)\n\n"
        md += "| Length (chars) | Full Redactor, token shape | Full Redactor, lorem control "
        md += "| TOKEN rule alone | SECRET assignment rule alone |\n"
        md += "|---:|---:|---:|---:|---:|\n"
        for r in rows {
            md += "| \(r.length) | \(Self.seconds(r.fullToken)) | \(Self.seconds(r.fullControl)) "
            md += "| \(Self.seconds(r.tokenAlone)) | \(Self.seconds(r.secretAlone)) |\n"
        }
        md += "\n"

        md += "## Doubling ratios time(2n)/time(n)\n\n"
        md += "A ratio near 2 is linear; near 4 is quadratic.\n\n"
        md += "| Doubling (chars) | Full Redactor token | Full Redactor control | TOKEN alone "
        md += "| SECRET alone |\n"
        md += "|---:|---:|---:|---:|---:|\n"
        for d in doublings {
            md += "| \(d.to / 2) to \(d.to) | \(Self.ratio(d.fullToken)) | \(Self.ratio(d.fullControl)) "
            md += "| \(Self.ratio(d.tokenAlone)) | \(Self.ratio(d.secretAlone)) |\n"
        }
        md += "\n"

        md += "## Reading\n\n"
        md += reading(rows: rows, doublings: doublings) + "\n"
        return md
    }

    /// Swift: one paragraph from the measured numbers. It names a growth class from the median
    /// doubling ratio and names the rule with the largest share of the cost, when one dominates.
    private func reading(rows: [Row], doublings: [Doubling]) -> String {
        func median(_ xs: [Double]) -> Double? {
            let s = xs.filter { $0.isFinite }.sorted()
            guard !s.isEmpty else { return nil }
            return s[s.count / 2]
        }
        func verdict(_ r: Double?) -> String {
            guard let r else { return "not measurable" }
            if r >= 3.5 { return "superlinear, close to quadratic" }
            if r >= 2.8 { return "superlinear" }
            if r >= 2.4 { return "slightly above linear" }
            return "linear"
        }

        let fullToken = median(doublings.map(\.fullToken))
        let control = median(doublings.map(\.fullControl))
        let token = median(doublings.map(\.tokenAlone))
        let secret = median(doublings.map(\.secretAlone))

        guard let last = rows.last, last.fullToken > 0 else {
            return "No rows were measured."
        }
        let secretShare = last.secretAlone / last.fullToken
        let tokenShare = last.tokenAlone / last.fullToken
        let secretPercent = Int((secretShare * 100).rounded())
        let tokenPercent = Int((tokenShare * 100).rounded())

        let who: String
        if secretShare >= 0.5 && secretShare >= tokenShare {
            who = "the SECRET keyword-assignment rule, which takes \(secretPercent) percent of the "
                + "full-redactor time at \(last.length) characters"
        } else if tokenShare >= 0.5 {
            who = "the TOKEN rule, which takes \(tokenPercent) percent of the full-redactor time "
                + "at \(last.length) characters"
        } else {
            who = "no single rule, since the cost is spread across the builtin set"
        }

        let overall = verdict(fullToken)
        let growth = overall == "linear"
            ? "The growth is linear on this Mac, on a close proxy of the CI input (one line, without "
                + "the CI input's trailing password= line), which rules out a superlinear rule on that "
                + "shape as the cause of a slow run. CI was not measured here, so a slower CI time is "
                + "not explained beyond that."
            : "The growth is superlinear at the measured lengths."

        return "Full Redactor on the repeated \"token: \" shape scaled with a median doubling "
            + "ratio of \(Self.ratio(fullToken ?? .nan)) (\(overall)). The lorem control scaled "
            + "at \(Self.ratio(control ?? .nan)) (\(verdict(control))). Isolated with "
            + "Redactor(rules:), the SECRET keyword-assignment rule scaled at "
            + "\(Self.ratio(secret ?? .nan)) (\(verdict(secret))) and the TOKEN rule alone scaled "
            + "at \(Self.ratio(token ?? .nan)) (\(verdict(token))). The rule responsible for the "
            + "cost on this shape is \(who). \(growth)"
    }
}
