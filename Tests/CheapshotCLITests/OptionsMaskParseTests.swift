// Swift. Tests for `Options.parse` on the `mask` subcommand (CHE-162): the parsed fields and the
// usage messages, pinned as the parser behaves today. No images are read, so no Vision runs.
import XCTest
@testable import CheapshotCLI

final class OptionsMaskParseTests: XCTestCase {
    /// Parse the arguments as a `mask` run (everything after the word "mask").
    private func mask(_ args: [String]) throws -> Options {
        try Options.parse(["mask"] + args)
    }

    /// Assert the arguments throw exactly `message`. Every usage error becomes exit 2 in CLI.run.
    private func assertUsage(_ args: [String], _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try mask(args), "expected a usage error for \(args)", file: file, line: line) { e in
            XCTAssertEqual((e as? UsageError)?.message, message, file: file, line: line)
        }
    }

    func testMaskDefaults() throws {
        let o = try mask(["a.png"])
        XCTAssertEqual(o.command, .mask(path: "a.png", out: nil))
        XCTAssertTrue(o.noLedger, "a mask is not a savings run")
        XCTAssertTrue(o.redact, "a mask always redacts")
        XCTAssertFalse(o.json)
        XCTAssertEqual(o.minConfidence, 0.3)
        XCTAssertNil(o.rulesPath)
    }

    func testMaskAcceptsOutAndFlags() throws {
        // The extension check is case-insensitive.
        XCTAssertEqual(try mask(["--out", "/t/x.PNG", "a.png"]).command, .mask(path: "a.png", out: "/t/x.PNG"))
        let o = try mask(["--json", "--rules", "r.json", "--all-rules", "--min-conf", "0.5", "a.png"])
        XCTAssertEqual(o.command, .mask(path: "a.png", out: nil))
        XCTAssertTrue(o.json)
        XCTAssertEqual(o.rulesPath, "r.json")
        XCTAssertTrue(o.allRules)
        XCTAssertEqual(o.minConfidence, 0.5)
        // After "--" every token is a path, even one that looks like an option.
        XCTAssertEqual(try mask(["--", "-odd.png"]).command, .mask(path: "-odd.png", out: nil))
        XCTAssertEqual(try mask(["--help"]).command, .help)
    }

    func testMaskNeedsExactlyOneImage() {
        assertUsage([], "mask takes exactly one image")
        assertUsage(["a.png", "b.png"], "mask takes exactly one image")
        assertUsage(["--json"], "mask takes exactly one image")
    }

    func testMaskOutMustEndInPNG() {
        assertUsage(["--out", "/t/x.jpg", "a.png"],
                    "mask: --out must end in .png (the copy is always a lossless PNG)")
        assertUsage(["--out", "x.png.txt", "a.png"],
                    "mask: --out must end in .png (the copy is always a lossless PNG)")
    }

    func testMaskValueFlagsNeedValues() {
        assertUsage(["--rules"], "mask: --rules needs a value")
        assertUsage(["--rules", "--json", "a.png"], "mask: --rules needs a value")
        assertUsage(["--out", "--json", "a.png"], "mask: --out needs a value")
    }

    func testMaskUnknownOption() {
        assertUsage(["--raw", "a.png"], "mask: unknown option --raw")
    }

    func testMaskMinConfBounds() {
        assertUsage(["--min-conf", "0.1", "a.png"],
                    "mask: --min-conf can only raise the floor (at least 0.3): 0.1")
        assertUsage(["--min-conf", "abc", "a.png"],
                    "mask: --min-conf must be between 0 and 1: abc")
    }

    func testMaskOutRejectsControlCharacters() {
        assertUsage(["--out", "/t/x\u{7}.png", "a.png"],
                    "mask: --out must not contain control characters, bidi overrides, tag characters or variation selectors")
    }

    /// CHE-349: --out uses the same refused set as redact's names (CHE-138), so an RGI flag name
    /// (U+1F3F4 plus tag characters) or a joined emoji is accepted, as redact accepts it.
    func testMaskOutAcceptsNamesRedactAccepts() throws {
        let england = "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        for name in ["/t/\(england).png", "/t/\(family).png"] {
            XCTAssertEqual(try mask(["--out", name, "a.png"]).command, .mask(path: "a.png", out: name),
                           name.debugDescription)
        }
    }

    /// Accepted on purpose, as redact names accept them (CHE-138): the bidi marks and zero-width
    /// characters. Allow paths are compared byte for byte, so they unlock nothing (CHE-349 review).
    func testMaskOutAcceptsBidiMarksAndZeroWidthOnPurpose() throws {
        for name in ["/t/a\u{200E}b.png", "/t/a\u{200F}b.png", "/t/a\u{061C}b.png", "/t/a\u{200B}b.png",
                     "/t/\u{2764}\u{FE0F}.png"] {   // one U+FE0F after an emoji (CHE-348)
            XCTAssertEqual(try mask(["--out", name, "a.png"]).command, .mask(path: "a.png", out: name),
                           name.debugDescription)
        }
    }

    /// The characters that could forge or reorder an allow line are still refused.
    func testMaskOutStillRefusesForgingCharacters() {
        let msg = "mask: --out must not contain control characters, bidi overrides, tag characters or variation selectors"
        for bad in ["/t/a\nb.png", "/t/a\tb.png", "/t/a\rb.png", "/t/a\u{85}b.png",
                    "/t/a\u{202E}b.png", "/t/a\u{2066}b.png",
                    "/t/a\u{E0067}b.png",            // a tag character outside a flag
                    "/t/a\u{E0100}.png", "/t/a\u{FE0F}.png"] {   // variation selectors (CHE-348)
            assertUsage(["--out", bad, "a.png"], msg)
        }
    }
}
