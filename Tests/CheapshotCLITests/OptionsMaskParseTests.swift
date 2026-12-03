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
                    "mask: --out must not contain control characters")
    }
}
