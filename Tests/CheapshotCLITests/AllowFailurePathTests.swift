// Swift. CHE-773: the failure exits of `allow` (Sources/CheapshotCLI/Runner.swift, runAllow) that
// docs/analysis/test-gaps-cli-runner rows 28-32 list as not covered. Each test pins one exit code
// and its stated side effect, with isInteractive true (a non-interactive `allow` returns 2 and is
// covered in RunnerTests). The success paths stay in StripMetadataTests. Fixtures are synthetic and
// drawn in code; nothing touches the network.
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCLI

final class AllowFailurePathTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        // No VisionWarmUp: allow goes through Masker.strippedPNG (ImageIO only) or fails first,
        // so no test here reads with Vision.
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-allowfail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// One CLI run with captured stdout and stderr. The `environment` dict is what the runner
    /// reads (TMPDIR included), so no test writes the real /tmp.
    func run(_ args: [String], env: [String: String] = [:]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        var env = env
        env["CHEAPSHOT_HOME"] = env["CHEAPSHOT_HOME"] ?? tmp.path   // never write the real ledger
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: env, home: tmp.path, isInteractive: true)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    /// A tiny valid PNG (4x4 white), drawn with CGContext and written through ImageIO.
    func makePNG(named name: String) throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let img = try XCTUnwrap(ctx.makeImage())
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    /// Row 28: a pdf path holding a tab is refused by writeAllowEntry before any line is
    /// appended: exit 1, and no allow file in the grants folder (CHE-798).
    func testTabInPdfPathExitsOneAndWritesNoAllowFile() async throws {
        let url = tmp.appendingPathComponent("a\tb.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: url)
        let r = await run(["allow", url.path], env: ["TMPDIR": tmp.path])
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("refusing to allow"), "stderr was: \(r.err)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("grants/allow").path),
                       "a refused path must not create the allow file")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("grants/allowed").path), [],
                       "a refused path must not leave its copy")
    }

    /// The decode failure before any copy is made (no row of its own; StripMetadataTests'
    /// testAllowOfAnUnreadableImageAllowsNothing takes the same exit with a .jpg): a text file named
    /// .png passes the extension gate but fails the ImageIO decode, so the catch prints "nothing was
    /// allowed" and exits 1.
    func testTextFileNamedPngExitsOneWithNothingAllowed() async throws {
        let url = tmp.appendingPathComponent("note.png")
        try "hello".write(to: url, atomically: true, encoding: .utf8)
        let r = await run(["allow", url.path], env: ["TMPDIR": tmp.path])
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("nothing was allowed"), "stderr was: \(r.err)")
    }

    /// Row 31: the copy folder is a regular file. Since PR #327 (Astra review) the copy goes in
    /// <home>/grants/allowed, not $TMPDIR/cheapshot-allowed, so a file planted there is refused by
    /// ensurePrivateDir ("not a plain directory") and nothing is allowed. A $TMPDIR that is a
    /// regular file no longer matters to `allow`: the old row 31 case, kept as the control.
    func testCopyFolderThatIsAFileExitsOneAndTmpdirNoLongerMatters() async throws {
        let png = try makePNG(named: "shot.png")
        let grants = tmp.appendingPathComponent("grants")
        try FileManager.default.createDirectory(at: grants, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data("x".utf8).write(to: grants.appendingPathComponent("allowed"))
        let r = await run(["allow", png.path])
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("is not a plain directory"), "stderr was: \(r.err)")
        XCTAssertTrue(r.err.contains("nothing was allowed"), "stderr was: \(r.err)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: grants.appendingPathComponent("allow").path))

        try FileManager.default.removeItem(at: grants.appendingPathComponent("allowed"))
        let ok = await run(["allow", png.path], env: ["TMPDIR": png.path])
        XCTAssertEqual(ok.code, 0, "stderr was: \(ok.err)")
    }

    /// Row 30: a valid PNG whose path holds a tab still gets its stripped copy written, then
    /// the entry is refused by the control-character check, which removes the copy: exit 1, an
    /// empty copy folder (<home>/grants/allowed) and no allow file in the grants folder.
    func testTabInPngPathExitsOneAndLeavesNoCopy() async throws {
        let png = try makePNG(named: "shot\t1.png")
        let r = await run(["allow", png.path], env: ["TMPDIR": tmp.path])
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("refusing to allow"), "stderr was: \(r.err)")
        // The folder itself is made before the refusal; only the copy must be gone.
        let folder = tmp.appendingPathComponent("grants/allowed")
        let names = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: folder.path))
        XCTAssertTrue(names.isEmpty, "the refused allow must leave no copy behind: \(names)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("grants/allow").path),
                       "a refused image entry must not create the allow file")
    }
}
