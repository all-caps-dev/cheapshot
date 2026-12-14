// Swift. Tests for OutputNaming: where the redact command writes each copy and what it calls it.
// Plan sections 3.7 and 4 (rules 22 to 24), P5 test table. Two traps from earlier attempts are
// pinned here: a second percent-decode let `%2E%2E%2Fx.png` plan a file outside the out dir (T1),
// and names compared case-sensitively let two inputs plan one APFS name (T8).
//
// Nothing here touches the disk but `testKeyJoinsWhatTheVolumeJoins`, which checks the key against
// the volume itself in a fresh temp folder: elsewhere `exists` is a closure, and paths like /in and
// /out are never created. URL(fileURLWithPath:) is how the CLI builds its inputs, so the tests build
// them the same way.
import XCTest
@testable import CheapshotPortable

final class OutputNamingTests: XCTestCase {
    // MARK: helpers

    private func file(_ path: String) -> URL { URL(fileURLWithPath: path) }
    private let outDir = URL(fileURLWithPath: "/out")
    private let inDir = URL(fileURLWithPath: "/in")
    private let allNamings: [OutDirNaming] = [.redactedSuffix, .originalName, .originalUnlessSameFolder]

    /// The folder a write must land in, worked out here independently of the code under test.
    private func expectedFolder(for input: URL, mode: OutputNaming.Mode) -> String {
        switch mode {
        case .beside: return input.deletingLastPathComponent().standardizedFileURL.path
        case .outDir(let dir): return dir.standardizedFileURL.path
        }
    }

    /// Runs `plan` and checks the two properties every plan must have, on every fixture in this file:
    /// each write target is a direct child of its folder (T1, rule 22), and no write target is any
    /// input of the run, compared case-folded and NFC (rule 24, M10). A `claimed` row's target is
    /// checked the same way: publish writes it when the earlier row wrote nothing.
    @discardableResult
    private func checkedPlan(_ inputs: [URL], _ mode: OutputNaming.Mode,
                             onClash: ClashPolicy = .suffix, naming: OutDirNaming = .redactedSuffix,
                             webP: UnwritableFormatPolicy = .writePNG,
                             exists: @escaping (URL) -> Bool = { _ in false },
                             file: StaticString = #filePath, line: UInt = #line) -> [OutputNaming.Planned] {
        let planned = OutputNaming.plan(inputs: inputs, mode: mode, onClash: onClash, naming: naming,
                                        webP: webP, exists: exists)
        XCTAssertEqual(planned.count, inputs.count, "one row per input", file: file, line: line)
        let inputKeys = Set(inputs.map(OutputNaming.key))
        for (input, row) in zip(inputs, planned) {
            let target: OutputNaming.Target
            switch row {
            case .write(let t), .claimed(let t, _): target = t
            case .skip, .fail: continue
            }
            let folder = expectedFolder(for: input, mode: mode)
            let name = target.url.lastPathComponent
            XCTAssertFalse(name.contains("/"), "\(name) holds a separator", file: file, line: line)
            XCTAssertFalse(name == "." || name == "..", "\(name) is a dot name", file: file, line: line)
            XCTAssertEqual(target.url.path, (folder == "/" ? "" : folder) + "/" + name,
                           "\(target.url.path) is not directly inside \(folder)", file: file, line: line)
            XCTAssertEqual(target.url.standardizedFileURL.path, target.url.path,
                           "\(target.url.path) changes when standardized", file: file, line: line)
            XCTAssertFalse(inputKeys.contains(OutputNaming.key(target.url)),
                           "\(target.url.path) is an input of the run", file: file, line: line)
        }
        return planned
    }

    /// The file name of a `.write` row, or a readable description of any other row.
    private func names(_ planned: [OutputNaming.Planned]) -> [String] {
        planned.map { row in
            switch row {
            case .write(let t): return t.url.lastPathComponent
            case .skip(let existing): return "skip:" + existing.lastPathComponent
            case .claimed(let t, let earlier): return "claimed:" + t.url.lastPathComponent + " by " + earlier.path
            case .fail(let reason): return "fail:" + reason.rawValue
            }
        }
    }

    /// An `exists` closure for a set of paths, matched the way APFS matches names.
    private func existing(_ paths: [String]) -> (URL) -> Bool {
        let keys = Set(paths.map { OutputNaming.key(URL(fileURLWithPath: $0)) })
        return { keys.contains(OutputNaming.key($0)) }
    }

    /// Every input name used anywhere in this file, gathered for the direct-child sweep.
    private static let fixtureNames: [String] = [
        "x.png", "Shot 1.JPG", "a.jpeg", "A.Jpeg", "x.webp", "x.HEIF", "a.b.c.png", "a-redacted.png",
        "Shot.png", "shot.png", "caf\u{E9}.png", "cafe\u{301}.png",
        "%2E%2E%2Fx.png", "a%2Fb.png", "50%20off.png", "a%07b.png", "%2e%2e.png",
        "a\nb.png", "a\tb.png", "a\u{2028}b.png", "a\u{2029}b.png", "a\u{7F}b.png", "a\u{85}b.png",
        "README", "x.txt", ".png", "x.png.", "..", ".",
        "a\\b.png", "a:b.png", "\u{1E9E}.png", "\u{DF}.png", "SS.png",
        String(repeating: "a", count: 238) + ".png", String(repeating: "a", count: 243) + ".png",
        "invoice\u{202E}gnp.png", "a\u{200B}b.png", "\u{FEFF}x.png",
    ]

    // MARK: T1, rule 22

    func testLiteralPercentNamesAreKeptVerbatimAndStayInside() {
        // Each name is a literal file name with a percent sign in it. It is taken once from
        // lastPathComponent and never decoded again, so `%2E%2E%2F` stays text, not `../`.
        let cases: [(String, String)] = [
            ("%2E%2E%2Fx.png", "%2E%2E%2Fx-redacted.png"),
            ("a%2Fb.png", "a%2Fb-redacted.png"),
            ("50%20off.png", "50%20off-redacted.png"),
            ("a%07b.png", "a%07b-redacted.png"),
            ("%2e%2e.png", "%2e%2e-redacted.png"),
        ]
        for (name, want) in cases {
            let input = file("/in/" + name)
            XCTAssertEqual(input.lastPathComponent, name, "Foundation gives the literal name back")
            XCTAssertEqual(OutputNaming.outputName(forInputName: name, sameFolder: false)?.name, want, name)
            // Into an out dir and beside the input: both land directly in their folder, same name.
            for (mode, folder) in [(OutputNaming.Mode.outDir(outDir), "/out"), (.beside, "/in")] {
                let planned = checkedPlan([input], mode)
                guard case .write(let target)? = planned.first else {
                    return XCTFail("\(name) in \(mode): \(planned)")
                }
                XCTAssertEqual(target.url.path, folder + "/" + want, name)
                XCTAssertEqual(target.url.lastPathComponent, want, name)
            }
        }
    }

    func testEveryPlannedTargetIsADirectChildOfItsFolder() {
        // The sweep: every fixture name, both modes (plus an out dir written with a trailing slash
        // and with a `..` in it), every clash policy, every Q3 value. checkedPlan asserts the
        // direct-child and never-an-input properties on each write.
        let inputs = Self.fixtureNames.map { file("/in/" + $0) }
        let modes: [OutputNaming.Mode] = [.beside, .outDir(outDir), .outDir(inDir),
                                          .outDir(file("/out/")), .outDir(file("/out/sub/.."))]
        var writes = 0
        for mode in modes {
            for policy in ClashPolicy.allCases {
                for naming in allNamings {
                    for row in checkedPlan(inputs, mode, onClash: policy, naming: naming) {
                        if case .write = row { writes += 1 }
                    }
                }
            }
        }
        XCTAssertGreaterThan(writes, 0, "the sweep planned writes")

        // The guard itself, which the public entry points cannot reach because bad names are
        // refused first: a name that would leave the folder is escapesFolder, never a target.
        let folder = outDir.standardizedFileURL
        for bad in ["../x.png", "a/b.png", "..", ".", "/x.png", "a/../../x.png"] {
            XCTAssertEqual(OutputNaming.child(named: bad, in: folder), .failure(.escapesFolder), bad)
        }
        XCTAssertEqual(OutputNaming.child(named: "x.png", in: folder), .success(file("/out/x.png")))
        XCTAssertEqual(OutputNaming.child(named: "%2E%2E%2Fx.png", in: folder),
                       .success(file("/out/%2E%2E%2Fx.png")))
    }

    // MARK: rule 24, M10

    func testOutputNeverEqualsAnyInput() {
        // Beside: `a.png` would become `a-redacted.png`, which is itself an input. Under suffix it
        // moves on to -2; under skip and error it is refused as collidesWithInput, never written.
        let a = file("/in/a.png"), aRedacted = file("/in/a-redacted.png")
        let onDisk = existing(["/in/a.png", "/in/a-redacted.png"])
        XCTAssertEqual(names(checkedPlan([a, aRedacted], .beside, exists: onDisk)),
                       ["a-redacted-2.png", "a-redacted-redacted.png"])
        for policy in [ClashPolicy.skip, .error] {
            XCTAssertEqual(names(checkedPlan([a, aRedacted], .beside, onClash: policy, exists: onDisk)),
                           ["fail:collides_with_input", "a-redacted-redacted.png"], "\(policy)")
        }
        // The plain beside name, with no clash, carries the marker (M10: never the input's own name).
        XCTAssertEqual(names(checkedPlan([a], .beside)), ["a-redacted.png"])
        // A case variant of an input still counts as that input (T8 meets M10).
        let upper = file("/in/A-REDACTED.PNG")
        XCTAssertEqual(names(checkedPlan([a, upper], .beside)), ["a-redacted-2.png", "A-REDACTED-redacted.png"])

        // An out dir that is the input folder, spelled three ways, under every Q3 value and every
        // clash policy. originalName maps a.png onto itself: suffix takes a-2.png, skip and error refuse.
        for dir in [inDir, file("/in/"), file("/in/sub/..")] {
            for naming in allNamings {
                for policy in ClashPolicy.allCases {
                    let got = names(checkedPlan([a, aRedacted], .outDir(dir), onClash: policy,
                                                naming: naming, exists: onDisk))
                    switch (naming, policy) {
                    case (.originalName, .suffix):
                        XCTAssertEqual(got, ["a-2.png", "a-redacted-2.png"], "\(dir.path) \(naming) \(policy)")
                    case (.originalName, _):
                        XCTAssertEqual(got, ["fail:collides_with_input", "fail:collides_with_input"],
                                       "\(dir.path) \(naming) \(policy)")
                    case (_, .suffix):
                        XCTAssertEqual(got, ["a-redacted-2.png", "a-redacted-redacted.png"],
                                       "\(dir.path) \(naming) \(policy)")
                    case (_, _):
                        XCTAssertEqual(got, ["fail:collides_with_input", "a-redacted-redacted.png"],
                                       "\(dir.path) \(naming) \(policy)")
                    }
                }
            }
        }

        // candidates never offers an input, whatever is claimed.
        guard case .tryInOrder(let list) = OutputNaming.candidates(for: a, mode: .outDir(inDir), inputs: [a, aRedacted],
                                                                   claimed: [:], onClash: .suffix,
                                                                   naming: .originalName) else {
            return XCTFail("candidates failed")
        }
        XCTAssertEqual(list.first?.url.lastPathComponent, "a-2.png")
        let inputKeys = Set([a, aRedacted].map(OutputNaming.key))
        XCTAssertTrue(list.allSatisfy { !inputKeys.contains(OutputNaming.key($0.url)) })
    }

    // MARK: T8, rule 23

    func testCaseAndNormalizationVariantsCollide() {
        // The key folds case and normalization, the way APFS compares names.
        XCTAssertEqual(OutputNaming.key(file("/x/Shot.png")), OutputNaming.key(file("/x/shot.png")))
        XCTAssertEqual(OutputNaming.key(file("/X/SHOT.PNG")), OutputNaming.key(file("/x/shot.png")))
        let nfc = file("/x/caf\u{E9}.png"), nfd = file("/x/cafe\u{301}.png")
        // Swift's == already treats NFC and NFD as equal, so compare the bytes: the key is the same
        // text whoever stores or compares it later.
        XCTAssertEqual(Array(OutputNaming.key(nfc).utf8), Array(OutputNaming.key(nfd).utf8))
        // The same on plain text, where no URL has normalized it first (macOS URLs hand back NFD;
        // Windows and Linux keep what they were given). Both spellings fold to the NFC bytes.
        let nfcBytes = Array("caf\u{E9}.png".utf8)
        XCTAssertEqual(Array(OutputNaming.fold("cafe\u{301}.png").utf8), nfcBytes)
        XCTAssertEqual(Array(OutputNaming.fold("CAFE\u{301}.PNG").utf8), nfcBytes)
        XCTAssertEqual(Array(OutputNaming.fold("Caf\u{C9}.png").utf8), nfcBytes)

        // German sharp s: capital ẞ (U+1E9E), small ß, ss and SS are all one name on APFS
        // ("straße.png" and "strasse.png" share an inode). Upper then lower alone sends ẞ to ß but
        // ß to ss, which split one APFS name into two keys.
        let ss = Array("ss.png".utf8)
        for spelling in ["\u{1E9E}.png", "\u{DF}.png", "ss.png", "SS.png", "Ss.png"] {
            XCTAssertEqual(Array(OutputNaming.fold(spelling).utf8), ss, spelling)
        }
        XCTAssertEqual(names(checkedPlan([file("/a/\u{1E9E}.png"), file("/b/\u{DF}.png"), file("/c/ss.png"),
                                          file("/d/SS.png")], .outDir(outDir))),
                       ["\u{1E9E}-redacted.png", "\u{DF}-redacted-2.png", "ss-redacted-3.png", "SS-redacted-4.png"])
        XCTAssertNotEqual(OutputNaming.key(file("/x/a.png")), OutputNaming.key(file("/x/b.png")))

        // Two inputs from different folders whose names differ only by case: the second gets -2.
        XCTAssertEqual(names(checkedPlan([file("/a/Shot.png"), file("/b/shot.png")], .outDir(outDir))),
                       ["Shot-redacted.png", "shot-redacted-2.png"])
        // NFC and NFD spellings of one name: the second gets -2.
        XCTAssertEqual(names(checkedPlan([file("/a/caf\u{E9}.png"), file("/b/cafe\u{301}.png")], .outDir(outDir))),
                       ["caf\u{E9}-redacted.png", "cafe\u{301}-redacted-2.png"])
        // Beside, in one case-sensitive folder: same rule.
        XCTAssertEqual(names(checkedPlan([file("/in/Shot.png"), file("/in/shot.png")], .beside)),
                       ["Shot-redacted.png", "shot-redacted-2.png"])
    }

    /// Names whose characters are spelled with more than one code point (CHE-206). Each pair is one
    /// name on APFS, which compares names canonically equivalent (NFD) and case-folded, so each
    /// pair must get one key, byte for byte, or two inputs would plan one file.
    static let canonicalTwins: [(String, String)] = [
        ("cafe\u{301}.png", "caf\u{E9}.png"),                  // decomposed and precomposed e acute
        ("CAFE\u{301}.PNG", "caf\u{E9}.png"),                  // and in another case
        ("e\u{323}\u{301}.png", "e\u{301}\u{323}.png"),        // two marks, either order
        ("\u{1EB9}\u{301}.png", "e\u{301}\u{323}.png"),        // e with dot below, plus acute
        ("A\u{30A}.png", "\u{212B}.png"),                      // A with ring, and the angstrom sign
        ("\u{C5}.png", "\u{E5}.png"),                          // capital and small A with ring
        ("\u{1100}\u{1161}.png", "\u{AC00}.png"),              // Hangul jamo and the syllable
    ]

    func testMultiCodePointNamesKeyLikeAPFS() {
        for (a, b) in Self.canonicalTwins {
            let label = "\(a.debugDescription) vs \(b.debugDescription)"
            XCTAssertEqual(Array(OutputNaming.fold(a).utf8), Array(OutputNaming.fold(b).utf8), label)
            XCTAssertEqual(Array(OutputNaming.key(file("/x/" + a)).utf8), Array(OutputNaming.key(file("/x/" + b)).utf8), label)
        }
        // Through the plan: one out-dir, two inputs whose copies are one APFS name. The second gets -2.
        XCTAssertEqual(names(checkedPlan([file("/a/e\u{323}\u{301}.png"), file("/b/\u{1EB9}\u{301}.png")], .outDir(outDir))),
                       ["e\u{323}\u{301}-redacted.png", "\u{1EB9}\u{301}-redacted-2.png"])
        // A skin tone is a visible part of the name, not a spelling: those stay two keys.
        XCTAssertNotEqual(OutputNaming.fold("\u{1F44D}.png"), OutputNaming.fold("\u{1F44D}\u{1F3FD}.png"))
    }

    /// The same twins against the file system itself (CHE-206: multi-code-point names had only been
    /// checked against the fold, never against APFS). The one test here that touches the disk, in a
    /// fresh temp folder. Skipped where the volume keeps the NFC and NFD spellings of one name apart
    /// or is case-sensitive (Linux, Windows, a case-sensitive APFS), since nothing joins them there.
    /// For the twins APFS must join and the key must too; for the extra pairs, whenever the volume
    /// joins two names the key must join them as well (the reverse only costs an extra -2).
    func testKeyJoinsWhatTheVolumeJoins() throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-apfs-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        /// True when creating `a` makes `b` name the same file (one file number).
        func volumeJoins(_ a: String, _ b: String) throws -> Bool {
            let pa = dir.appendingPathComponent(a).path, pb = dir.appendingPathComponent(b).path
            XCTAssertTrue(fm.createFile(atPath: pa, contents: Data()), a.debugDescription)
            defer { try? fm.removeItem(atPath: pa) }
            guard fm.fileExists(atPath: pb) else { return false }
            let na = try fm.attributesOfItem(atPath: pa)[.systemFileNumber] as? NSNumber
            let nb = try fm.attributesOfItem(atPath: pb)[.systemFileNumber] as? NSNumber
            return na != nil && na == nb
        }
        try XCTSkipUnless(try volumeJoins("caf\u{E9}.png", "cafe\u{301}.png") && volumeJoins("Shot.png", "shot.png"),
                          "this volume keeps NFC and NFD or upper and lower case apart")

        for (a, b) in Self.canonicalTwins {
            let label = "\(a.debugDescription) vs \(b.debugDescription)"
            XCTAssertTrue(try volumeJoins(a, b), "the volume keeps \(label) apart")
            XCTAssertEqual(Array(OutputNaming.fold(a).utf8), Array(OutputNaming.fold(b).utf8), label)
        }
        let extra: [(String, String)] = [
            ("\u{1F0}.png", "J\u{30C}.png"),                    // j with caron: one code point, upper case is two
            ("\u{390}.png", "\u{399}\u{308}\u{301}.png"),      // Greek iota with dialytika and tonos
            ("\u{149}.png", "\u{2BC}N.png"),                   // n preceded by apostrophe
            ("\u{FB03}.png", "FFI.png"),                       // the ffi ligature
            ("\u{1F468}\u{200D}\u{1F469}.png", "\u{1F468}\u{1F469}.png"),  // with and without a joiner
            ("\u{1F44D}\u{1F3FD}.png", "\u{1F44D}.png"),       // with and without a skin tone
        ]
        for (a, b) in extra where try volumeJoins(a, b) {
            XCTAssertEqual(Array(OutputNaming.fold(a).utf8), Array(OutputNaming.fold(b).utf8),
                           "the volume joins \(a.debugDescription) and \(b.debugDescription), the key does not")
        }
    }

    // MARK: Q2 and the suffix counter

    func testSuffixCountsTo999ThenFails() {
        let input = file("/in/x.png")
        // candidates: the base name, then -2 to -999, in order.
        guard case .tryInOrder(let list) = OutputNaming.candidates(for: input, mode: .outDir(outDir), inputs: [input],
                                                                   claimed: [:], onClash: .suffix) else {
            return XCTFail("candidates failed")
        }
        XCTAssertEqual(list.count, RedactDefaults.maxSuffix)
        XCTAssertEqual(list.first?.url.lastPathComponent, "x-redacted.png")
        XCTAssertEqual(list.dropFirst().first?.url.lastPathComponent, "x-redacted-2.png")
        XCTAssertEqual(list.last?.url.lastPathComponent, "x-redacted-999.png")
        XCTAssertEqual(list.map { $0.url.lastPathComponent },
                       ["x-redacted.png"] + (2...999).map { "x-redacted-\($0).png" })

        // Everything up to -998 exists: the plan takes -999.
        var taken = ["/out/x-redacted.png"] + (2...998).map { "/out/x-redacted-\($0).png" }
        XCTAssertEqual(names(checkedPlan([input], .outDir(outDir), exists: existing(taken))), ["x-redacted-999.png"])
        // -999 exists too: suffixExhausted, and nothing is written.
        taken.append("/out/x-redacted-999.png")
        XCTAssertEqual(names(checkedPlan([input], .outDir(outDir), exists: existing(taken))), ["fail:suffix_exhausted"])

        // Every name claimed by earlier inputs: candidates itself reports suffixExhausted.
        let other = file("/elsewhere/x.png")
        let claimed = Dictionary(uniqueKeysWithValues: list.map { (OutputNaming.key($0.url), other) })
        XCTAssertEqual(OutputNaming.candidates(for: input, mode: .outDir(outDir), inputs: [input], claimed: claimed,
                                               onClash: .suffix),
                       .fail(.suffixExhausted))
    }

    func testSameBaseNameTwiceInOneRunClashes() {
        // a/x.png and b/x.png into one out dir both want x-redacted.png. Nothing exists on disk yet;
        // the clash is inside the run, so the second input sees the first one's claim.
        let inputs = [file("/a/x.png"), file("/b/x.png")]
        XCTAssertEqual(names(checkedPlan(inputs, .outDir(outDir))), ["x-redacted.png", "x-redacted-2.png"])
        // Under skip and error the second row depends on the first, which may still write nothing,
        // so it names the earlier input, not a file that exists.
        let base = OutputNaming.Target(url: file("/out/x-redacted.png"), format: .png, converted: false)
        for policy in [ClashPolicy.skip, .error] {
            XCTAssertEqual(OutputNaming.plan(inputs: inputs, mode: .outDir(outDir), onClash: policy, exists: { _ in false }),
                           [.write(base), .claimed(base, by: file("/a/x.png"))], "\(policy)")
        }
        // Three of them: -3.
        XCTAssertEqual(names(checkedPlan(inputs + [file("/c/X.png")], .outDir(outDir))),
                       ["x-redacted.png", "x-redacted-2.png", "X-redacted-3.png"])
        // A webp converted to PNG claims the same name as a real PNG.
        XCTAssertEqual(names(checkedPlan([file("/a/x.png"), file("/b/x.webp")], .outDir(outDir))),
                       ["x-redacted.png", "x-redacted-2.png"])
        // Beside, two folders: no clash.
        XCTAssertEqual(names(checkedPlan(inputs, .beside)), ["x-redacted.png", "x-redacted.png"])
    }

    func testSkipAndErrorPolicies() {
        let input = file("/in/x.png")
        let onDisk = existing(["/out/x-redacted.png"])
        XCTAssertEqual(OutputNaming.plan(inputs: [input], mode: .outDir(outDir), onClash: .skip, exists: onDisk),
                       [.skip(existing: file("/out/x-redacted.png"))])
        XCTAssertEqual(OutputNaming.plan(inputs: [input], mode: .outDir(outDir), onClash: .error, exists: onDisk),
                       [.fail(.clash)])
        XCTAssertEqual(names(checkedPlan([input], .outDir(outDir), onClash: .suffix, exists: onDisk)),
                       ["x-redacted-2.png"])
        // An existing name matched case-insensitively is still a clash.
        let upperOnDisk = existing(["/out/X-REDACTED.PNG"])
        XCTAssertEqual(names(checkedPlan([input], .outDir(outDir), onClash: .error, exists: upperOnDisk)), ["fail:clash"])
        // Nothing on disk: every policy writes the base name.
        for policy in ClashPolicy.allCases {
            XCTAssertEqual(names(checkedPlan([input], .outDir(outDir), onClash: policy)), ["x-redacted.png"], "\(policy)")
        }
        // The default follows RedactDefaults.onClash (Q2), the one constant to flip.
        for exists in [onDisk, { _ in false }] {
            XCTAssertEqual(OutputNaming.plan(inputs: [input], mode: .outDir(outDir), exists: exists),
                           OutputNaming.plan(inputs: [input], mode: .outDir(outDir),
                                             onClash: RedactDefaults.onClash, exists: exists))
        }
        XCTAssertEqual(OutputNaming.plan(inputs: [input], mode: .outDir(outDir), exists: onDisk),
                       OutputNaming.plan(inputs: [input], mode: .outDir(outDir), onClash: .suffix, exists: onDisk),
                       "Q2 option A today; edit RedactDefaultsTests if the pick changes")
    }

    // MARK: rule 23

    func testControlCharactersAndSeparatorsAreRefused() {
        // As text: every refused name gives nil from outputName.
        let refused = ["a\nb.png", "a\tb.png", "a\rb.png", "a\u{0}b.png", "a\u{2028}b.png", "a\u{2029}b.png",
                       "a\u{7F}b.png", "a\u{85}b.png", "a\u{1B}b.png", ".", "..", "", "a/b.png", "/x.png",
                       "a\\b.png", "a:b.png", "C:x.png", "x.png:stream"]
        for name in refused {
            XCTAssertNil(OutputNaming.outputName(forInputName: name, sameFolder: false), name.debugDescription)
            XCTAssertNil(OutputNaming.outputName(forInputName: name, naming: .originalName, sameFolder: false),
                         name.debugDescription)
        }
        // As inputs: badName, under every policy and both modes, and no candidates.
        // (Foundation turns NUL in a path into the literal text `%00`, so NUL is covered above as text.)
        var badPaths = ["/in/a\nb.png", "/in/a\tb.png", "/in/a\u{2028}b.png", "/in/a\u{2029}b.png",
                        "/in/a\u{7F}b.png", "/in/a\u{85}b.png", "/in/..", "/in/.", "/"]
        #if !os(Windows)
        // On Windows Foundation reads `\` and `:` as path syntax, so these are not one name there.
        badPaths += ["/in/a\\b.png", "/in/a:b.png"]
        #endif
        for path in badPaths {
            let input = file(path)
            for policy in ClashPolicy.allCases {
                for mode in [OutputNaming.Mode.beside, .outDir(outDir)] {
                    XCTAssertEqual(checkedPlan([input], mode, onClash: policy), [.fail(.badName)],
                                   "\(path.debugDescription) \(policy)")
                }
            }
            for policy in ClashPolicy.allCases {
                XCTAssertEqual(OutputNaming.candidates(for: input, mode: .outDir(outDir), inputs: [input], claimed: [:],
                                                       onClash: policy),
                               .fail(.badName), "\(path.debugDescription) \(policy)")
            }
        }
        // A non-file URL is not an input.
        let web = URL(string: "https://example.com/x.png")!
        XCTAssertEqual(OutputNaming.plan(inputs: [web], mode: .outDir(outDir), exists: { _ in false }), [.fail(.badName)])
        // Spaces, unicode letters and punctuation are fine.
        XCTAssertEqual(OutputNaming.outputName(forInputName: "Résumé v2 (final, ok) #1.png", sameFolder: false)?.name,
                       "Résumé v2 (final, ok) #1-redacted.png")
    }

    func testNamesOver255BytesAreRefused() {
        // APFS and most file systems cap a name at 255 bytes. A plan must never promise a write that
        // publish cannot make, so a name that only fits before the marker is refused as badName.
        let marker = "-redacted.png"   // 13 bytes after the stem
        let fits = String(repeating: "a", count: 242)          // 242 + 13 = 255: the largest that fits
        XCTAssertEqual(names(checkedPlan([file("/in/\(fits).png")], .outDir(outDir))), [fits + marker])
        let tooLong = String(repeating: "a", count: 243)       // 256 bytes once marked
        for policy in ClashPolicy.allCases {
            for mode in [OutputNaming.Mode.beside, .outDir(outDir)] {
                XCTAssertEqual(checkedPlan([file("/in/\(tooLong).png")], mode, onClash: policy), [.fail(.badName)],
                               "\(policy) \(mode)")
            }
        }
        for policy in ClashPolicy.allCases {
            XCTAssertEqual(OutputNaming.candidates(for: file("/in/\(tooLong).png"), mode: .outDir(outDir),
                                                   inputs: [], claimed: [:], onClash: policy), .fail(.badName), "\(policy)")
        }

        // The counter makes names longer. Base 252 bytes: -2 to -9 give 254, -10 to -99 give 255, and
        // -100 would be 256, so the list stops at -99 instead of offering names that cannot exist.
        let input = file("/in/" + String(repeating: "a", count: 239) + ".png")
        guard case .tryInOrder(let list) = OutputNaming.candidates(for: input, mode: .outDir(outDir), inputs: [input],
                                                                   claimed: [:], onClash: .suffix) else {
            return XCTFail("candidates failed")
        }
        XCTAssertEqual(list.count, 1 + 8 + 90)
        XCTAssertEqual(list.last?.url.lastPathComponent, String(repeating: "a", count: 239) + "-redacted-99.png")
        XCTAssertTrue(list.allSatisfy { $0.url.lastPathComponent.utf8.count <= 255 })
        // All 99 taken: suffixExhausted, not a 256-byte -100.
        let taken = list.map { $0.url.path }
        XCTAssertEqual(names(checkedPlan([input], .outDir(outDir), exists: existing(taken))), ["fail:suffix_exhausted"])

        // The byte count is taken on both the name as given and its decomposed (NFD) form, the longer
        // one: macOS hands back NFD names, and HFS+ stores them that way. 127 x "é" is 254 bytes in
        // NFC but 381 in NFD.
        XCTAssertTrue(OutputNaming.fitsOnDisk(String(repeating: "a", count: 255)))
        XCTAssertFalse(OutputNaming.fitsOnDisk(String(repeating: "a", count: 256)))
        let accented = String(repeating: "\u{E9}", count: 127)
        XCTAssertEqual(accented.utf8.count, 254)
        XCTAssertFalse(OutputNaming.fitsOnDisk(accented))
    }

    // MARK: Q4

    func testExtensionKeptLowercasedAndWebPMapsToPNG() {
        let table: [(String, String, ImageFormat, Bool)] = [
            ("Shot 1.JPG", "Shot 1-redacted.jpg", .jpeg, false),
            ("a.jpeg", "a-redacted.jpeg", .jpeg, false),
            ("A.Jpeg", "A-redacted.jpeg", .jpeg, false),
            ("p.PNG", "p-redacted.png", .png, false),
            ("t.TIF", "t-redacted.tif", .tiff, false),
            ("x.webp", "x-redacted.png", .png, true),
            ("x.HEIF", "x-redacted.png", .png, true),
            ("x.avif", "x-redacted.png", .png, true),
        ]
        for (name, want, format, converted) in table {
            let planned = checkedPlan([file("/in/" + name)], .outDir(outDir))
            XCTAssertEqual(planned, [.write(.init(url: file("/out/" + want), format: format, converted: converted))], name)
        }
        // Under the refuse policy the read-only types cannot be written, and the policy reaches the plan.
        for name in ["x.webp", "x.HEIF", "x.jxl"] {
            XCTAssertEqual(checkedPlan([file("/in/" + name)], .outDir(outDir), webP: .refuse), [.fail(.unsupportedType)], name)
            XCTAssertEqual(OutputNaming.candidates(for: file("/in/" + name), mode: .beside, inputs: [], claimed: [:],
                                                   onClash: .suffix, webP: .refuse), .fail(.unsupportedType), name)
        }
        // Types the engine never writes, and names with no usable extension.
        for name in ["x.txt", "x.pdf", "README", ".png", "x.png.", "x."] {
            XCTAssertEqual(checkedPlan([file("/in/" + name)], .outDir(outDir)), [.fail(.unsupportedType)], name)
        }
        // The default follows RedactDefaults.webP (Q4).
        XCTAssertEqual(OutputNaming.plan(inputs: [file("/in/x.webp")], mode: .outDir(outDir), exists: { _ in false }),
                       OutputNaming.plan(inputs: [file("/in/x.webp")], mode: .outDir(outDir),
                                         webP: RedactDefaults.webP, exists: { _ in false }))
    }

    // MARK: Q3

    func testOutDirNamingPolicies() {
        let input = file("/in/Shot.JPG")
        func one(_ mode: OutputNaming.Mode, _ naming: OutDirNaming) -> [String] {
            names(checkedPlan([input], mode, naming: naming, exists: existing([input.path])))
        }
        // A different folder: A keeps the marker, B and C use the original name (extension lowercased).
        XCTAssertEqual(one(.outDir(outDir), .redactedSuffix), ["Shot-redacted.jpg"])
        XCTAssertEqual(one(.outDir(outDir), .originalName), ["Shot.jpg"])
        XCTAssertEqual(one(.outDir(outDir), .originalUnlessSameFolder), ["Shot.jpg"])
        // The input's own folder: B's name is the input itself (case-folded), so it moves to -2;
        // C falls back to the marker.
        XCTAssertEqual(one(.outDir(inDir), .redactedSuffix), ["Shot-redacted.jpg"])
        XCTAssertEqual(one(.outDir(inDir), .originalName), ["Shot-2.jpg"])
        XCTAssertEqual(one(.outDir(inDir), .originalUnlessSameFolder), ["Shot-redacted.jpg"])
        // The same folder spelled in another case (one folder on APFS) is still the same folder.
        XCTAssertEqual(one(.outDir(file("/IN")), .originalUnlessSameFolder), ["Shot-redacted.jpg"])
        XCTAssertEqual(one(.outDir(file("/IN")), .originalName), ["Shot-2.jpg"])
        // Beside: Q3 is about --out-dir only, so every value keeps the marker.
        for naming in allNamings {
            XCTAssertEqual(one(.beside, naming), ["Shot-redacted.jpg"], "\(naming)")
        }
        // The default follows RedactDefaults.outDirNaming (Q3).
        for mode in [OutputNaming.Mode.outDir(outDir), .outDir(inDir)] {
            XCTAssertEqual(OutputNaming.plan(inputs: [input], mode: mode, exists: { _ in false }),
                           OutputNaming.plan(inputs: [input], mode: mode, naming: RedactDefaults.outDirNaming,
                                             exists: { _ in false }))
        }
    }

    // MARK: one clash decision for plan and candidates

    func testCandidatesAndPlanAgreeForEveryClashPolicy() {
        // The PR #49 review: candidates once ignored the policy and walked to -2 where plan said
        // collides_with_input or skip. For each case and policy: the plan row we expect, then that
        // candidates (given the claims plan made before that row) says the same thing.
        typealias Case = (label: String, inputs: [URL], row: Int, mode: OutputNaming.Mode, onDisk: [String],
                          want: [ClashPolicy: String])
        let cases: [Case] = [
            ("base free", [file("/in/x.png")], 0, .outDir(outDir), [],
             [.suffix: "x-redacted.png", .skip: "x-redacted.png", .error: "x-redacted.png"]),
            ("base is an input", [file("/in/a.png"), file("/in/a-redacted.png")], 0, .beside, [],
             [.suffix: "a-redacted-2.png", .skip: "fail:collides_with_input", .error: "fail:collides_with_input"]),
            ("base claimed by an earlier row", [file("/a/x.png"), file("/b/x.png")], 1, .outDir(outDir), [],
             [.suffix: "x-redacted-2.png", .skip: "claimed:x-redacted.png by /a/x.png",
              .error: "claimed:x-redacted.png by /a/x.png"]),
            ("base exists on disk", [file("/in/x.png")], 0, .outDir(outDir), ["/out/x-redacted.png"],
             [.suffix: "x-redacted-2.png", .skip: "skip:x-redacted.png", .error: "fail:clash"]),
            // The earlier row did not write (skip, error) or took -2 (suffix), so it claimed no base.
            ("base on disk, earlier row wanted it too", [file("/a/x.png"), file("/b/x.png")], 1, .outDir(outDir),
             ["/out/x-redacted.png"],
             [.suffix: "x-redacted-3.png", .skip: "skip:x-redacted.png", .error: "fail:clash"]),
            ("bad name", [file("/in/a\u{202E}b.png")], 0, .outDir(outDir), [],
             [.suffix: "fail:bad_name", .skip: "fail:bad_name", .error: "fail:bad_name"]),
        ]
        XCTAssertEqual(Set(cases.flatMap { $0.want.keys }), Set(ClashPolicy.allCases), "every policy covered")

        for c in cases {
            for policy in ClashPolicy.allCases {
                let what = "\(c.label), \(policy)"
                let exists = existing(c.onDisk)
                let rows = checkedPlan(c.inputs, c.mode, onClash: policy, exists: exists)
                XCTAssertEqual(names([rows[c.row]]), [c.want[policy]!], what)

                // The claims plan held before this row: every earlier write, keyed to its input.
                var claimed: OutputNaming.Claims = [:]
                for (input, row) in zip(c.inputs, rows).prefix(c.row) {
                    if case .write(let t) = row { claimed[OutputNaming.key(t.url)] = input }
                }
                let got = OutputNaming.candidates(for: c.inputs[c.row], mode: c.mode, inputs: c.inputs,
                                                  claimed: claimed, onClash: policy)
                switch (got, rows[c.row]) {
                case (.fail(let a), .fail(let b)) where a == b:
                    break
                case (.claimed(let a, let by), .claimed(let b, let byPlan)):
                    XCTAssertEqual(a, b, what)
                    XCTAssertEqual(by, byPlan, what)
                    XCTAssertNotEqual(policy, .suffix, "\(what): suffix never reports claimed")
                case (.tryInOrder(let list), let row):
                    if policy != .suffix {
                        XCTAssertEqual(list.count, 1, "\(what): skip and error offer only the base name")
                    }
                    // What publish does with the list, against the same disk: the first free name.
                    switch (list.first { !exists($0.url) }, row) {
                    case (let free?, .write(let t)):
                        XCTAssertEqual(free, t, what)
                    case (nil, .skip(let at)):
                        XCTAssertEqual(policy, .skip, what)
                        XCTAssertEqual(list.first?.url, at, what)
                    case (nil, .fail(.clash)):
                        XCTAssertEqual(policy, .error, what)
                    case (nil, .fail(.suffixExhausted)):
                        XCTAssertEqual(policy, .suffix, what)
                    default:
                        XCTFail("\(what): candidates \(list.map { $0.url.lastPathComponent }) vs plan \(row)")
                    }
                default:
                    XCTFail("\(what): candidates \(got) vs plan \(rows[c.row])")
                }
            }
        }
    }

    func testClaimedRowNamesTheEarlierInputNotAFile() {
        // Under skip and error a name an earlier row only claimed is not reported as existing: that
        // row may still write nothing. The row names the input it depends on, and its target is the
        // earlier row's target, never a different name (fail closed: publish will not replace it).
        let first = file("/a/Shot.png"), second = file("/b/shot.png"), third = file("/c/SHOT.webp")
        for policy in [ClashPolicy.skip, .error] {
            let rows = checkedPlan([first, second, third], .outDir(outDir), onClash: policy)
            guard case .write(let t) = rows[0] else { return XCTFail("\(policy): \(rows)") }
            XCTAssertEqual(t.url.lastPathComponent, "Shot-redacted.png")
            // Both later rows depend on the first, the one that holds the claim, case-folded.
            for row in rows.dropFirst() {
                guard case .claimed(let target, let earlier) = row else { return XCTFail("\(policy): \(row)") }
                XCTAssertEqual(OutputNaming.key(target.url), OutputNaming.key(t.url), "\(policy)")
                XCTAssertEqual(earlier, first, "\(policy)")
            }
            // A claim never hides a file that really is on disk for a row with no earlier claimant.
            let onDisk = existing(["/out/Shot-redacted.png"])
            XCTAssertEqual(names(checkedPlan([first, second], .outDir(outDir), onClash: policy, exists: onDisk)),
                           policy == .skip ? ["skip:Shot-redacted.png", "skip:shot-redacted.png"]
                                           : ["fail:clash", "fail:clash"], "\(policy)")
        }
        // Suffix moves on instead, so it never reports claimed.
        XCTAssertEqual(names(checkedPlan([first, second, third], .outDir(outDir))),
                       ["Shot-redacted.png", "shot-redacted-2.png", "SHOT-redacted-3.png"])
    }

    // MARK: rule 23, format characters

    /// The refused half of Cf (CHE-138, Ryan's pick A): every bidi override and isolate reorders or
    /// hides the text around it, so `invoice\u{202E}gnp.png` reads differently from the bytes on
    /// disk. One case per scalar, then the trap name under every clash policy and mode.
    func testBidiOverridesAndIsolatesAreRefused() {
        let bidi: [Unicode.Scalar] = ["\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
                                      "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"]
        for scalar in bidi {
            let label = "U+" + String(scalar.value, radix: 16)
            XCTAssertEqual(scalar.properties.generalCategory, .format, label)
            let name = "a" + String(scalar) + "b.png"
            XCTAssertTrue(OutputNaming.isBadName(name), label)
            XCTAssertNil(OutputNaming.outputName(forInputName: name, sameFolder: false), label)
            XCTAssertNil(OutputNaming.outputName(forInputName: name, naming: .originalName, sameFolder: false), label)
        }
        let trap = file("/in/invoice\u{202E}gnp.png")
        XCTAssertEqual(trap.lastPathComponent, "invoice\u{202E}gnp.png")
        XCTAssertTrue(OutputNaming.isBadName("invoice\u{202E}gnp.png"))
        for policy in ClashPolicy.allCases {
            for mode in [OutputNaming.Mode.beside, .outDir(outDir)] {
                XCTAssertEqual(checkedPlan([trap], mode, onClash: policy), [.fail(.badName)], "\(policy) \(mode)")
            }
            XCTAssertEqual(OutputNaming.candidates(for: trap, mode: .outDir(outDir), inputs: [trap], claimed: [:],
                                                   onClash: policy), .fail(.badName), "\(policy)")
        }
    }

    /// The accepted half of Cf (CHE-138, Ryan's pick A): every format character that is not a bidi
    /// override or isolate, a deprecated format control or a tag character, direction marks included. A zero-width joiner in a joined emoji, a zero-width non-joiner in
    /// Persian script and the byte order mark are the real cases this unblocks. One case per scalar.
    func testOtherFormatCharactersAreAccepted() {
        let accepted: [Unicode.Scalar] = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}",
                                          "\u{200E}", "\u{200F}", "\u{00AD}", "\u{2060}"]
        for scalar in accepted {
            let label = "U+" + String(scalar.value, radix: 16)
            XCTAssertEqual(scalar.properties.generalCategory, .format, label)
            let name = "a" + String(scalar) + "b.png"
            XCTAssertFalse(OutputNaming.isBadName(name), label)
            XCTAssertEqual(OutputNaming.outputName(forInputName: name, sameFolder: false)?.name,
                           "a" + String(scalar) + "b-redacted.png", label)
        }
        // A joined emoji name plans a copy, with its joiners kept in the output name.
        let joined = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}.png"
        XCTAssertEqual(names(checkedPlan([file("/in/" + joined)], .outDir(outDir))), [joined.replacingOccurrences(of: ".png", with: "-redacted.png")])
        // Visible non-ASCII is still fine: letters, marks, symbols, an emoji with no joiner.
        for name in ["caf\u{E9}.png", "cafe\u{301}.png", "\u{05D0}\u{05D1}.png", "\u{1F600}.png", "\u{2192}.png"] {
            XCTAssertFalse(OutputNaming.isBadName(name), name.debugDescription)
        }
    }

    /// Joined emoji (CHE-206): families, skin tones, gendered and professional sequences, the ones
    /// with an emoji presentation selector inside. Every one is a valid file name and plans a copy,
    /// beside and into an out-dir, never `bad_name`. What makes `bad_name` stays: the same emoji
    /// with a slash, a colon or a control character is still refused.
    func testJoinedEmojiNamesAreNotBadNames() {
        let emoji = [
            "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}",                   // family of four
            "\u{1F44D}\u{1F3FD}",                                                           // thumbs up, medium skin tone
            "\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB}",                                          // woman technologist, skin tone
            "\u{1F469}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F468}",                           // couple with heart
            "\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FF}", // kiss, two skin tones
            "\u{1F9D1}\u{1F3FB}\u{200D}\u{1F91D}\u{200D}\u{1F9D1}\u{1F3FF}",                // people holding hands
            "\u{1F9D4}\u{1F3FB}\u{200D}\u{2642}\u{FE0F}",                                   // man with beard, skin tone
            "\u{1F3F3}\u{FE0F}\u{200D}\u{26A7}\u{FE0F}",                                    // transgender flag
            "\u{1F441}\u{FE0F}\u{200D}\u{1F5E8}\u{FE0F}",                                   // eye in speech bubble
        ]
        for e in emoji {
            let name = "team " + e + ".png"
            let label = e.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertFalse(OutputNaming.isBadName(name), label)
            XCTAssertFalse(OutputNaming.containsRefusedCharacter(name), label)
            XCTAssertEqual(OutputNaming.outputName(forInputName: name, sameFolder: false)?.name, "team " + e + "-redacted.png", label)
            for mode in [OutputNaming.Mode.beside, .outDir(outDir)] {
                XCTAssertEqual(names(checkedPlan([file("/in/" + name)], mode)), ["team " + e + "-redacted.png"], "\(label) \(mode)")
            }
            for bad in [e + "/x.png", e + ":x.png", e + "\u{1}.png", e + "\u{202E}.png"] {
                XCTAssertTrue(OutputNaming.isBadName(bad), "\(label) in \(bad.debugDescription)")
            }
        }
    }

    /// The deprecated format controls (U+206A to U+206F) and the tag block (U+E0000 to U+E007F) are
    /// refused too (CHE-138 review): invisible, no real name needs them, and tag characters can spell
    /// hidden text in a name. Every scalar of both ranges, as text and through the plan.
    func testDeprecatedFormatControlsAndTagCharactersAreRefused() {
        let values = Array(UInt32(0x206A)...0x206F) + Array(UInt32(0xE0000)...0xE007F)
        for value in values {
            let scalar = Unicode.Scalar(value)!
            let label = "U+" + String(value, radix: 16)
            let name = "a" + String(scalar) + "b.png"
            XCTAssertTrue(OutputNaming.isBadName(name), label)
            XCTAssertTrue(OutputNaming.containsRefusedCharacter(name), label)
            XCTAssertNil(OutputNaming.outputName(forInputName: name, sameFolder: false), label)
        }
        // A name that spells "hi" in tag characters after a visible stem.
        let hidden = file("/in/x\u{E0001}\u{E0068}\u{E0069}.png")
        for mode in [OutputNaming.Mode.beside, .outDir(outDir)] {
            XCTAssertEqual(checkedPlan([hidden], mode), [.fail(.badName)], "\(mode)")
        }
    }

    /// CHE-274: a flag tag sequence is the black flag U+1F3F4, a subdivision code spelled in tag
    /// letters, and the cancel tag U+E007F. The three RGI ones (England `gbeng`, Scotland `gbsct`,
    /// Wales `gbwls`) are accepted everywhere the tag block is refused, so those flags no longer
    /// make a name unredactable. Other codes stay refused (PR #151 review): chained, they would
    /// spell hidden text.
    static func tags(_ code: String) -> String {
        String(String.UnicodeScalarView(code.unicodeScalars.map { Unicode.Scalar(0xE0000 + $0.value)! }))
    }
    static let flagBase = "\u{1F3F4}", cancelTag = "\u{E007F}"
    static func flag(_ code: String) -> String { flagBase + tags(code) + cancelTag }

    func testFlagTagSequencesAreAccepted() {
        let flags = ["gbeng", "gbsct", "gbwls"].map(Self.flag)
        for flag in flags + [flags[0] + flags[1], flags[2] + "x" + flags[2]] {
            let name = "team " + flag + ".png"
            let label = name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertFalse(OutputNaming.isBadName(name), label)
            XCTAssertFalse(OutputNaming.containsRefusedCharacter(name), label)
            XCTAssertEqual(OutputNaming.outputName(forInputName: name, sameFolder: false)?.name,
                           "team " + flag + "-redacted.png", label)
        }
        XCTAssertEqual(names(checkedPlan([file("/in/" + flags[0] + ".png")], .outDir(outDir))), [flags[0] + "-redacted.png"])
        // Two flags are two names: the collision key keeps the tag characters of a flag, so the
        // England and Scotland names do not fold to the same key (no file system ignores them).
        XCTAssertNotEqual(OutputNaming.fold(flags[0] + ".png"), OutputNaming.fold(flags[1] + ".png"))
        XCTAssertEqual(names(checkedPlan([file("/in/" + flags[0] + ".png"), file("/in/" + flags[1] + ".png")], .outDir(outDir))),
                       [flags[0] + "-redacted.png", flags[1] + "-redacted.png"])
    }

    /// Every other use of a tag character stays refused: tags with no black flag before them, a
    /// sequence with no cancel tag or an empty one, uppercase or space or language tags, a code too
    /// short or too long, a well-formed but non-RGI code (`usca`, `jp13`), chained non-RGI flags
    /// spelling text, a stray cancel tag, tags after an accepted flag, and a variation selector
    /// between the flag and its tags.
    func testMalformedTagSequencesAreRefused() {
        let b = Self.flagBase, c = Self.cancelTag, t = Self.tags
        let bad = [
            "x" + t("gbeng") + c,            // no base
            b + t("gbeng"),                  // unterminated
            b + c,                           // empty code
            b + t("GBENG") + c,              // uppercase tag letters (U+E0041 to U+E005A)
            b + t("gb eng") + c,             // tag space
            b + "\u{E0001}" + t("gbeng") + c, // language tag
            b + t("gb") + c,                 // too short
            b + t("gbengxx") + c,            // too long
            b + t("1beng") + c,              // digit in the region part
            Self.flag("usca"),               // well-formed, but not an RGI flag
            Self.flag("jp13"),               // well-formed with a digit, not RGI
            Self.flag("ignor") + Self.flag("eallp") + Self.flag("revio"), // chained flags spelling text
            Self.flag("gbeng") + Self.flag("usca"), // an RGI flag then a non-RGI one
            b + t("gbengx") + c,             // an RGI code with an extra letter
            b + t("gbsc") + c,               // a prefix of an RGI code
            b + t("g1eng") + c,              // a digit in the second place
            b + t("gbeng") + Self.flag("gbsct"), // an unterminated run before an accepted flag
            Self.flag("gbeng") + c,          // stray cancel tag after a flag
            Self.flag("gbeng") + t("hi"),    // hidden tags after a flag
            b + "\u{FE0F}" + t("gbeng") + c,  // variation selector before the tags
            c,                               // lone cancel tag
        ]
        for core in bad {
            let name = "a" + core + "b.png"
            let label = name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertTrue(OutputNaming.isBadName(name), label)
            XCTAssertTrue(OutputNaming.containsRefusedCharacter(name), label)
            XCTAssertNil(OutputNaming.outputName(forInputName: name, sameFolder: false), label)
        }
    }

    // MARK: rule 23, variation selectors (CHE-348)

    /// The 256 variation selectors (U+FE00 to U+FE0F, U+E0100 to U+E01EF) are invisible and enough
    /// to spell any byte, the same hidden-text concern as the tag block. Refused: every selector
    /// that is not a single U+FE0E or U+FE0F right after an emoji (`Emoji=Yes`), so a selector
    /// after a plain letter, a run of selectors, the CJK and math selectors and the whole
    /// supplementary block. One case per scalar, then the card's repro through the plan.
    func testVariationSelectorsAreRefused() {
        let values = Array(UInt32(0xFE00)...0xFE0F) + Array(UInt32(0xE0100)...0xE01EF)
        XCTAssertEqual(values.count, 256)
        for value in values {
            let scalar = Unicode.Scalar(value)!
            let label = "U+" + String(value, radix: 16)
            XCTAssertTrue(scalar.properties.isVariationSelector, label)
            // After a plain letter, which has no emoji form to select.
            let name = "a" + String(scalar) + "b.png"
            XCTAssertTrue(OutputNaming.isBadName(name), label)
            XCTAssertTrue(OutputNaming.containsRefusedCharacter(name), label)
            XCTAssertNil(OutputNaming.outputName(forInputName: name, sameFolder: false), label)
            // After an emoji, only U+FE0E and U+FE0F select a presentation; the rest still hide bytes.
            if value != 0xFE0E && value != 0xFE0F {
                XCTAssertTrue(OutputNaming.isBadName("\u{2764}" + String(scalar) + ".png"), label)
            }
        }
        let bad = [
            "\u{2764}\u{FE0F}\u{FE0F}",          // a run after an emoji
            "\u{2764}\u{FE0E}\u{FE0F}",          // text then emoji selector
            "\u{2764}\u{FE0F}\u{E0100}",         // emoji selector then a supplementary one
            "\u{FE0F}",                          // a selector with nothing before it
            "\u{200D}\u{FE0F}",                  // after a joiner, not an emoji
            "x\u{FE0F}",                         // after a letter
            "\u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}", // still refused (CHE-274)
            "2\u{FE0F}0\u{FE0E}2\u{FE0F}6",    // keycap bases with no U+20E3 after (Neon's review)
            "#\u{FE0F}",                        // a keycap base and selector at the end
            "*\u{FE0E}x",                       // a keycap base, selector, then a letter
            "\u{1820}\u{180B}\u{180C}",         // a run of Mongolian selectors after a letter
            "x\u{180B}",                        // a Mongolian selector after a Latin letter
            "\u{180F}",                         // a Mongolian selector after "a"
            "\u{1885}\u{180B}",                 // after a Mongolian nonspacing mark (bot review)
            "\u{1886}\u{180C}",                 // after the other baluda mark
            "\u{18A9}\u{180D}",                 // after the dagalga mark
        ]
        for core in bad {
            let name = "a" + core + "b.png"
            let label = name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertTrue(OutputNaming.isBadName(name), label)
            XCTAssertTrue(OutputNaming.containsRefusedCharacter(name), label)
        }
        // A selector with nothing before it: index 0 is never exempt and never read out of bounds.
        for name in ["\u{FE0F}", "\u{FE0F}.png", "\u{FE0E}", "\u{180B}.png"] {
            let label = name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertTrue(OutputNaming.isBadName(name), label)
            XCTAssertTrue(OutputNaming.containsRefusedCharacter(name), label)
        }
        // Every Variation_Selector=Yes scalar is refused after a plain letter, so a selector added
        // to Unicode later, or one this list missed (the Mongolian four), fails here (Neon's review).
        for value in UInt32(0)...0x10FFFF {
            guard let scalar = Unicode.Scalar(value), scalar.properties.isVariationSelector else { continue }
            let label = "U+" + String(value, radix: 16)
            XCTAssertTrue(OutputNaming.containsRefusedCharacter("a" + String(scalar) + "b.png"), label)
        }
        // The card's repro: "ignore" hidden as U+E0100 + (byte - 16), one selector per byte.
        let hidden = "a" + String(String.UnicodeScalarView("ignore".utf8.map { Unicode.Scalar(0xE0100 + UInt32($0) - 16)! })) + ".png"
        XCTAssertEqual(hidden.unicodeScalars.count, 11)
        XCTAssertTrue(OutputNaming.containsRefusedCharacter(hidden))
        XCTAssertTrue(OutputNaming.isBadName(hidden))
        for policy in ClashPolicy.allCases {
            for mode in [OutputNaming.Mode.beside, .outDir(outDir)] {
                XCTAssertEqual(checkedPlan([file("/in/" + hidden)], mode, onClash: policy), [.fail(.badName)], "\(policy) \(mode)")
            }
        }
    }

    /// One U+FE0E (text style) or U+FE0F (emoji style) right after an emoji is how real emoji
    /// names are spelled: a red heart, a smiling face, a keycap, a rainbow flag, a heart on fire.
    /// Those stay accepted, and the output name keeps them.
    func testEmojiPresentationSelectorsAreAccepted() {
        let cores = [
            "\u{2764}\u{FE0F}",                          // red heart
            "\u{263A}\u{FE0F}",                          // smiling face
            "\u{2708}\u{FE0E}",                          // airplane, text style
            "\u{2122}\u{FE0F}",                          // trade mark sign
            "#\u{FE0F}\u{20E3}",                         // keycap number sign
            "1\u{FE0F}\u{20E3}",                         // keycap digit one
            "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308}",        // rainbow flag
            "\u{2764}\u{FE0F}\u{200D}\u{1F525}",         // heart on fire
            "\u{2764}\u{FE0F}\u{2764}\u{FE0F}",          // two hearts, one selector each
            "*\u{FE0E}\u{20E3}",                         // keycap asterisk, text style
            "\u{182A}\u{180B}\u{1820}",                  // Mongolian letter with a free variation selector
            "\u{1820}\u{180F}",                          // the fourth Mongolian selector (U+180F)
            "\u{1887}\u{180B}",                          // an Ali Gali letter in the U+1880 block
        ]
        for core in cores {
            let name = "team " + core + ".png"
            let label = name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            XCTAssertFalse(OutputNaming.isBadName(name), label)
            XCTAssertFalse(OutputNaming.containsRefusedCharacter(name), label)
            XCTAssertEqual(OutputNaming.outputName(forInputName: name, sameFolder: false)?.name,
                           "team " + core + "-redacted.png", label)
        }
        let heart = "\u{2764}\u{FE0F}.png"
        XCTAssertEqual(names(checkedPlan([file("/in/" + heart)], .outDir(outDir))), ["\u{2764}\u{FE0F}-redacted.png"])
    }

    /// HFS+ ignores U+200C to U+200F, U+202A to U+202E, U+206A to U+206F and U+FEFF when it compares
    /// names, so the key drops default-ignorable characters before NFC and case (CHE-138 review).
    /// Otherwise the plan misses a collision with an input that publish then refuses.
    func testDefaultIgnorableCharactersFoldAway() {
        for scalar in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}", "\u{FEFF}",
                       "\u{2060}", "\u{206A}", "\u{202E}", "\u{FE0F}", "\u{00AD}"] as [Unicode.Scalar] {
            let label = "U+" + String(scalar.value, radix: 16)
            XCTAssertEqual(Array(OutputNaming.fold("a" + String(scalar) + ".PNG").utf8), Array("a.png".utf8), label)
        }
        XCTAssertEqual(OutputNaming.key(file("/x/a\u{200C}.png")), OutputNaming.key(file("/x/a.png")))
        // Visible characters still keep names apart.
        XCTAssertNotEqual(OutputNaming.key(file("/x/a\u{301}.png")), OutputNaming.key(file("/x/a.png")))

        // Rule 24 under skip and error: the base output of a\u{200C}.png is a\u{200C}-redacted.png,
        // one file with the input a-redacted.png on HFS+.
        let inputs = [file("/in/a-redacted.png"), file("/in/a\u{200C}.png")]
        for policy in [ClashPolicy.skip, .error] {
            XCTAssertEqual(names(checkedPlan(inputs, .beside, onClash: policy)),
                           ["a-redacted-redacted.png", "fail:collides_with_input"], "\(policy)")
        }
        // Under suffix the second input moves past the input's name.
        XCTAssertEqual(names(checkedPlan(inputs, .beside)),
                       ["a-redacted-redacted.png", "a\u{200C}-redacted-2.png"])

        // a.png and a\u{FEFF}.png into one folder no longer both claim the same base output name.
        let pair = [file("/a/a.png"), file("/b/a\u{FEFF}.png")]
        XCTAssertEqual(names(checkedPlan(pair, .outDir(outDir))), ["a-redacted.png", "a\u{FEFF}-redacted-2.png"])
        let first = OutputNaming.Target(url: file("/out/a-redacted.png"), format: .png, converted: false)
        let second = OutputNaming.Target(url: file("/out/a\u{FEFF}-redacted.png"), format: .png, converted: false)
        for policy in [ClashPolicy.skip, .error] {
            XCTAssertEqual(OutputNaming.plan(inputs: pair, mode: .outDir(outDir), onClash: policy, exists: { _ in false }),
                           [.write(first), .claimed(second, by: file("/a/a.png"))], "\(policy)")
        }
    }

    // MARK: Windows-gateable pure text

    func testOutputNameIsPureText() {
        typealias Row = (name: String, counter: Int?, naming: OutDirNaming, sameFolder: Bool, want: String?)
        let rows: [Row] = [
            ("Shot 1.JPG", nil, .redactedSuffix, false, "Shot 1-redacted.jpg"),
            ("Shot 1.JPG", 2, .redactedSuffix, false, "Shot 1-redacted-2.jpg"),
            ("Shot 1.JPG", 999, .redactedSuffix, true, "Shot 1-redacted-999.jpg"),
            ("a.b.c.png", nil, .redactedSuffix, false, "a.b.c-redacted.png"),
            ("x..png", nil, .redactedSuffix, false, "x.-redacted.png"),
            ("Shot.png", nil, .originalName, false, "Shot.png"),
            ("Shot.png", nil, .originalName, true, "Shot.png"),
            ("Shot.png", 3, .originalName, true, "Shot-3.png"),
            ("Shot.png", nil, .originalUnlessSameFolder, false, "Shot.png"),
            ("Shot.png", nil, .originalUnlessSameFolder, true, "Shot-redacted.png"),
            ("Shot.png", 2, .originalUnlessSameFolder, true, "Shot-redacted-2.png"),
            ("x.webp", nil, .originalName, false, "x.png"),
            ("x.txt", nil, .redactedSuffix, false, nil),
            ("noext", nil, .redactedSuffix, false, nil),
            ("x.png", 1, .redactedSuffix, false, nil),   // counters start at 2
            ("x.png", 0, .redactedSuffix, false, nil),
            ("x.png", -5, .redactedSuffix, false, nil),
        ]
        for r in rows {
            let got = OutputNaming.outputName(forInputName: r.name, counter: r.counter, naming: r.naming,
                                              sameFolder: r.sameFolder, webP: .writePNG)
            XCTAssertEqual(got?.name, r.want, "\(r)")
        }
        XCTAssertEqual(OutputNaming.outputName(forInputName: "x.webp", sameFolder: false, webP: .writePNG)?.output,
                       ImageFormat.Output(format: .png, fileExtension: "png", converted: true))
        XCTAssertNil(OutputNaming.outputName(forInputName: "x.webp", sameFolder: false, webP: .refuse))
        XCTAssertEqual(OutputNaming.outputName(forInputName: "a.JPEG", sameFolder: false)?.output,
                       ImageFormat.Output(format: .jpeg, fileExtension: "jpeg", converted: false))
    }

    // MARK: PDF (CHE-13)

    /// A PDF is plannable only when the caller opts in; it keeps `.pdf`, its pages are JPEG, and the
    /// usual marker, counters and rule 24 apply. The default still calls it an unsupported type.
    func testPDFIsPlannableOnlyWhenAskedFor() {
        let input = file("/in/Report.PDF")
        XCTAssertEqual(OutputNaming.candidates(for: input, mode: .beside, inputs: [input], claimed: [:], onClash: .suffix),
                       .fail(.unsupportedType))
        let got = OutputNaming.outputName(forInputName: "Report.PDF", sameFolder: false, pdf: true)
        XCTAssertEqual(got?.name, "Report-redacted.pdf")
        XCTAssertEqual(got?.output, ImageFormat.Output(format: .jpeg, fileExtension: "pdf", converted: false))
        XCTAssertEqual(OutputNaming.outputName(forInputName: "a.pdf", counter: 2, sameFolder: false, pdf: true)?.name,
                       "a-redacted-2.pdf")
        // The opt-in changes nothing for images or for types the engine never writes.
        XCTAssertEqual(OutputNaming.outputName(forInputName: "a.png", sameFolder: false, pdf: true)?.name, "a-redacted.png")
        XCTAssertNil(OutputNaming.outputName(forInputName: "a.txt", sameFolder: false, pdf: true))

        let planned = OutputNaming.plan(inputs: [input], mode: .outDir(outDir), pdf: true, exists: { $0.path == "/out/Report-redacted.pdf" })
        XCTAssertEqual(planned, [.write(.init(url: file("/out/Report-redacted-2.pdf"), format: .jpeg, converted: false))])
        guard case .tryInOrder(let list) = OutputNaming.candidates(for: input, mode: .beside, inputs: [input], claimed: [:],
                                                                  onClash: .error, pdf: true) else {
            return XCTFail("expected candidates")
        }
        XCTAssertEqual(list.map(\.url.path), ["/in/Report-redacted.pdf"])
        XCTAssertTrue(list[0].isPDF)
        XCTAssertFalse(OutputNaming.Target(url: file("/out/a.png"), format: .png, converted: false).isPDF)
        // An unmarked PDF copy under --out-dir in the input's own folder is the input: rule 24 holds.
        let same = OutputNaming.candidates(for: input, mode: .outDir(inDir), inputs: [input], claimed: [:], onClash: .error,
                                           naming: .originalName, pdf: true)
        XCTAssertEqual(same, .fail(.collidesWithInput))
    }
}
