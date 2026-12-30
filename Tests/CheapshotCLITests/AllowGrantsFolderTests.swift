// Swift. CHE-798: `cheapshot allow` and `cheapshot mask` write grants only into <home>/grants, a
// plain 0700 folder this user owns, and refuse (exit 1, nothing written anywhere) when that folder
// fails its checks. They never fall back to $TMPDIR/cheapshot-allow, which a sandboxed agent shell
// can write. The hook's side is in plugin/tests/test-hook.sh ("CHE-798"). The folder checks
// themselves are in CheapshotCoreTests/PrivateFolderTests. Every path is under one scratch folder.
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCLI

final class AllowGrantsFolderTests: XCTestCase {
    var tmp: URL!
    var home: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-grants-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        home = tmp.appendingPathComponent("home")
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: tmp) }

    private var grants: URL { home.appendingPathComponent("grants") }
    private var allowPath: String { grants.appendingPathComponent("allow").path }
    private var oldAllowPath: String { tmp.appendingPathComponent("cheapshot-allow").path }

    /// One CLI run as a person at a terminal, TMPDIR and CHEAPSHOT_HOME both under the scratch folder.
    func run(_ args: [String]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": home.path],
                       home: tmp.path, isInteractive: true)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    private func io(_ errs: @escaping (String) -> Void = { _ in }) -> CLIIO {
        CLIIO(out: { _ in }, err: errs, readStdin: { "" },
              environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": home.path], home: tmp.path)
    }

    private func mode(_ path: String) throws -> Int {
        try XCTUnwrap((fm.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue)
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

    /// A file with a PDF header, which is all `allow` asks of a PDF.
    func makePDF(named name: String) throws -> String {
        let url = tmp.appendingPathComponent(name)
        try Data("%PDF-1.4\n\(name)\n".utf8).write(to: url)
        return url.path
    }

    /// The files in <home>/grants/allowed, the copies an allow writes (PR #327).
    private func copies() -> [String] {
        (try? fm.contentsOfDirectory(atPath: grants.appendingPathComponent("allowed").path)) ?? []
    }

    // MARK: the seal (Seal.swift)

    /// One Read of `path` through the plugin's real Read hook, with the hook tests' fake binary.
    private func readHook(_ path: String) throws -> [String: Any]? {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let hookTmp = tmp.appendingPathComponent("hook-tmp")
        try fm.createDirectory(at: hookTmp, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [repo.appendingPathComponent("plugin/hooks/cheapshot-read.sh").path]
        p.environment = ["PATH": repo.appendingPathComponent("plugin/tests/fake-bin").path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                         "TMPDIR": hookTmp.path, "HOME": tmp.path, "CHEAPSHOT_HOME": home.path,
                         "FAKE_LOG": tmp.appendingPathComponent("fake.log").path]
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.nullDevice
        try p.run()
        stdin.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: [
            "session_id": "s1", "cwd": "/", "tool_name": "Read", "tool_input": ["file_path": path]]))
        try stdin.fileHandleForWriting.close()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard !out.isEmpty else { return nil }
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [String: Any])
        return try XCTUnwrap(reply["hookSpecificOutput"] as? [String: Any])
    }

    /// A real `cheapshot allow` still works through the real hook: an image once, by its stripped
    /// copy, then a PDF once, as it was when it was allowed, with the hook's own rewrite of the file
    /// in between.
    func testTheReadHookUsesARealAllowOnce() async throws {
        let png = try makePNG(named: "shot.png").path
        let image = await run(["allow", png])
        XCTAssertEqual(image.code, 0, image.err)
        let doc = try makePDF(named: "shot.pdf")
        let approved = try Data(contentsOf: URL(fileURLWithPath: doc))
        let pdf = await run(["allow", doc])
        XCTAssertEqual(pdf.code, 0, pdf.err)
        let first = try XCTUnwrap(readHook(png))
        XCTAssertEqual(first["permissionDecision"] as? String, "allow", "\(first)")
        try Data("%PDF-1.4\nreplaced after the allow\n".utf8).write(to: URL(fileURLWithPath: doc))
        let second = try XCTUnwrap(readHook(doc), "the other entry survives the hook's rewrite")
        XCTAssertEqual(second["permissionDecision"] as? String, "allow", "\(second)")
        let shown = try XCTUnwrap((second["updatedInput"] as? [String: Any])?["file_path"] as? String)
        XCTAssertTrue(shown.hasSuffix(".pdf"), shown)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: shown)), approved)
        XCTAssertEqual(copies(), [], "the hook deletes each copy with its entry")
        XCTAssertEqual(try XCTUnwrap(readHook(png))["permissionDecision"] as? String, "deny")
        XCTAssertEqual(try XCTUnwrap(readHook(doc))["permissionDecision"] as? String, "deny")
    }

    /// Records with no seal are left out of the file the next allow writes.
    func testUnsealedRecordsAreNotCarriedForward() async throws {
        _ = await run(["allow", try makePDF(named: "one.pdf")])
        let kept = try String(contentsOfFile: allowPath, encoding: .utf8)
        try (kept + "4102444800\t/a/unsealed.pdf\n").write(toFile: allowPath, atomically: true, encoding: .utf8)
        let two = try makePDF(named: "two.pdf")
        let r = await run(["allow", two])
        XCTAssertEqual(r.code, 0, r.err)
        let after = try String(contentsOfFile: allowPath, encoding: .utf8)
        XCTAssertEqual(after.split(separator: "\n").count, 1, after)
        XCTAssertTrue(after.contains("\t\(two)\t"), after)
        XCTAssertTrue(r.err.contains("2 earlier approvals were dropped"), r.err)
        let next = await run(["allow", try makePDF(named: "three.pdf")])
        XCTAssertFalse(next.err.contains("dropped"), next.err)
        // A "._" file beside it is the disk's doing, not an old plugin's.
        try Data().write(to: grants.appendingPathComponent("._allow"))
        let disk = await run(["allow", try makePDF(named: "four.pdf")])
        XCTAssertTrue(disk.err.contains("Mac-formatted disk") && !disk.err.contains("update the plugin"), disk.err)
    }

    // MARK: the normal path

    func testAllowCreatesThePrivateGrantsFolderAndWritesOnlyThere() async throws {
        let shot = try makePDF(named: "shot.pdf")
        let r = await run(["allow", shot])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(try mode(grants.path), 0o700)
        XCTAssertEqual(try mode(allowPath), 0o600)
        XCTAssertTrue(try String(contentsOfFile: allowPath, encoding: .utf8).contains("\t\(shot)\t"))
        XCTAssertFalse(fm.fileExists(atPath: oldAllowPath), "nothing may land in $TMPDIR/cheapshot-allow")
    }

    func testAnOldTmpdirAllowFileIsLeftAloneAndNotAppendedTo() async throws {
        try "4102444800\t/forged.pdf\n".write(toFile: oldAllowPath, atomically: true, encoding: .utf8)
        let shot = try makePDF(named: "shot.pdf")
        let r = await run(["allow", shot])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(try String(contentsOfFile: oldAllowPath, encoding: .utf8), "4102444800\t/forged.pdf\n")
        XCTAssertFalse(try String(contentsOfFile: allowPath, encoding: .utf8).contains("/forged.pdf"))
    }

    // MARK: refusals, each with nothing written anywhere

    private func assertRefused(_ r: (code: Int32, out: String, err: String), contains: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.code, 1, r.err, file: file, line: line)
        XCTAssertTrue(r.err.contains("the grants folder \(grants.path) \(contains)"), r.err, file: file, line: line)
        XCTAssertTrue(r.err.contains("nothing was allowed"), r.err, file: file, line: line)
        XCTAssertFalse(fm.fileExists(atPath: oldAllowPath), "no fallback to $TMPDIR/cheapshot-allow", file: file, line: line)
    }

    func testSymlinkedGrantsFolderIsRefusedAndNothingIsWrittenThroughIt() async throws {
        let real = tmp.appendingPathComponent("real")
        try fm.createDirectory(at: real, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: grants, withDestinationURL: real)
        let shot = try makePDF(named: "shot.pdf")
        let r = await run(["allow", shot])
        assertRefused(r, contains: "is not a plain directory")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: real.path), [], "nothing may be written through the link")
    }

    func testLooseGrantsFolderIsRefusedNotRepairedAndTheMessageGivesTheFix() async throws {
        try fm.createDirectory(at: grants, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let shot = try makePDF(named: "shot.pdf")
        let r = await run(["allow", shot])
        assertRefused(r, contains: "has mode 755, not 700; to fix it, run: chmod 700 '\(grants.path)'")
        XCTAssertEqual(try mode(grants.path), 0o755, "a loose folder is refused, never repaired")
        XCTAssertFalse(fm.fileExists(atPath: allowPath))
    }

    func testGrantsPathThatIsAFileIsRefused() async throws {
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        try "x".write(to: grants, atomically: true, encoding: .utf8)
        let shot = try makePDF(named: "shot.pdf")
        let r = await run(["allow", shot])
        assertRefused(r, contains: "is not a plain directory")
    }

    func testImageAllowWithARefusedFolderRemovesItsCopy() async throws {
        let png = try makePNG(named: "shot.png")
        try fm.createDirectory(at: grants, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o750])
        let r = await run(["allow", png.path])
        assertRefused(r, contains: "has mode 750")
        XCTAssertEqual(copies(), [], "the stripped copy must not outlive a refused allow")
    }

    /// PR #327 Astra review: the grants file is shared by every $TMPDIR, so the stripped copy an
    /// image allow writes is too: it goes in <home>/grants/allowed (mode 700, the copy 600), never
    /// under $TMPDIR, so a hook running with any $TMPDIR finds it inside the one root it may
    /// delete from when the entry is spent or expires. Two allows under two different $TMPDIRs
    /// land in the same folder, and nothing is written under either $TMPDIR.
    func testImageAllowWritesItsCopyUnderTheGrantsFolderWhateverTheTMPDIR() async throws {
        let png = try makePNG(named: "shot.png")
        var copyFolders: [String] = []
        for name in ["tmp-a", "tmp-b"] {
            let t = tmp.appendingPathComponent(name)
            try fm.createDirectory(at: t, withIntermediateDirectories: false)
            final class Box { var out = "", err = "" }
            let box = Box()
            let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                           environment: ["TMPDIR": t.path, "CHEAPSHOT_HOME": home.path],
                           home: tmp.path, isInteractive: true)
            let code = await CLI.run(arguments: ["allow", png.path], io: io)
            XCTAssertEqual(code, 0, box.err)
            let entry = try String(contentsOfFile: allowPath, encoding: .utf8)
            let copy = String(try XCTUnwrap(entry.split(separator: "\n").last).split(separator: "\t")[3])
            XCTAssertEqual((copy as NSString).deletingLastPathComponent, grants.appendingPathComponent("allowed").path,
                           "the copy must sit directly under <home>/grants/allowed: \(copy)")
            copyFolders.append((copy as NSString).deletingLastPathComponent)
            XCTAssertEqual(try mode(copy), 0o600)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: t.path), [], "nothing may be written under $TMPDIR (\(name))")
        }
        XCTAssertEqual(Set(copyFolders).count, 1, "both TMPDIRs share one copy folder")
        XCTAssertEqual(try mode(grants.appendingPathComponent("allowed").path), 0o700)
        XCTAssertEqual(copies().count, 2, "both copies are in the shared folder until the hook uses them")
    }

    /// The mask writer (a hashed entry, no person needed) goes through the same check.
    func testMaskEntryWriterIsRefusedToo() throws {
        try fm.createDirectory(at: grants, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o711])
        var errs: [String] = []
        XCTAssertNil(CLI.writeAllowEntry("/a/masked.png", io { errs.append($0) }, sha256: String(repeating: "0", count: 64)))
        XCTAssertEqual(errs.count, 1, errs.joined())
        XCTAssertTrue(errs.first?.contains("has mode 711, not 700") ?? false, errs.joined())
        XCTAssertFalse(fm.fileExists(atPath: allowPath))
        XCTAssertFalse(fm.fileExists(atPath: oldAllowPath))
    }

    /// A relative CHEAPSHOT_HOME is refused (CHE-798 review): the hooks refuse it too, so a grant
    /// written under the current folder could never be spent. Nothing is written anywhere.
    func testRelativeCheapshotHomeIsRefused() throws {
        let cwd = fm.currentDirectoryPath
        defer { fm.changeCurrentDirectoryPath(cwd) }
        XCTAssertTrue(fm.changeCurrentDirectoryPath(tmp.path))
        for rel in ["rel-home", "./rel-home", "~/rel-home"] {
            var errs: [String] = []
            let io = CLIIO(out: { _ in }, err: { errs.append($0) }, readStdin: { "" },
                           environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": rel], home: tmp.path)
            XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io), rel)
            XCTAssertEqual(errs.count, 1, errs.joined())
            XCTAssertTrue(errs.first?.contains("CHEAPSHOT_HOME (\(rel)) is not an absolute path") ?? false, errs.joined())
            XCTAssertTrue(errs.first?.contains("nothing was allowed") ?? false, errs.joined())
        }
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("rel-home").path), "nothing under the current folder")
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("~").path))
        XCTAssertFalse(fm.fileExists(atPath: oldAllowPath), "no fallback to $TMPDIR/cheapshot-allow")
    }

    /// A grants folder the writer may not create into (EACCES here, EPERM under a sandbox) says
    /// why a sandboxed agent shell cannot add a grant, and not to open the folder to the sandbox.
    func testPermissionDeniedSaysTheSandboxCannotWriteGrants() throws {
        try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path) }
        var errs: [String] = []
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io { errs.append($0) }))
        XCTAssertEqual(errs.count, 1, errs.joined())
        let e = errs.first ?? ""
        XCTAssertTrue(e.contains("the grants folder \(grants.path) cannot be created"), e)
        XCTAssertTrue(e.contains("nothing was allowed. If an agent ran this in a sandboxed shell"), e)
        XCTAssertTrue(e.contains("Do not add the folder to the sandbox's writable paths"), e)
        XCTAssertTrue(e.hasSuffix("grants again\n"), e)
        XCTAssertEqual(CLI.sandboxHint(EEXIST), "", "only EPERM and EACCES get the hint")
        XCTAssertFalse(CLI.sandboxHint(EPERM).isEmpty)
    }

    /// The first cheapshot write on a machine: the home folder itself is missing and its parent
    /// refuses it. The parent's errno (EACCES here, EPERM under a sandbox) is kept, so the hint
    /// still shows; before, it was dropped and the grants mkdir said ENOENT (PR #327 review).
    func testMissingHomeThatCannotBeCreatedStillGivesTheSandboxHint() throws {
        let shut = tmp.appendingPathComponent("shut")
        try fm.createDirectory(at: shut, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shut.path) }
        let missingHome = shut.appendingPathComponent("cheapshot")
        var errs: [String] = []
        let io = CLIIO(out: { _ in }, err: { errs.append($0) }, readStdin: { "" },
                       environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": missingHome.path], home: tmp.path)
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io))
        XCTAssertEqual(errs.count, 1, errs.joined())
        let e = errs.first ?? ""
        XCTAssertTrue(e.contains("cannot be created: \(String(cString: strerror(EACCES)))"), e)
        XCTAssertTrue(e.contains("nothing was allowed. If an agent ran this in a sandboxed shell"), e)
        XCTAssertFalse(fm.fileExists(atPath: missingHome.path))
    }

    /// Once the grants folder exists, a sandbox refuses the lock's mkdir instead (EPERM there,
    /// EACCES here through a 0500 parent). The lock carries the errno, so the hint still shows and
    /// the message is the one a refused folder check gives (CHE-798 review). Nothing is written.
    func testLockMkdirDeniedSaysTheSandboxCannotWriteGrants() throws {
        try fm.createDirectory(at: grants, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let shut = tmp.appendingPathComponent("shut")
        try fm.createDirectory(at: shut, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shut.path) }
        let lock = shut.appendingPathComponent("allow.lock").path
        XCTAssertEqual(CLI.acquireAllowLock(lock, wait: 0.2), .failed(EACCES))
        var errs: [String] = []
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io { errs.append($0) }, lockWait: 0.2, lockPath: lock))
        XCTAssertEqual(errs.count, 1, errs.joined())
        let e = errs.first ?? ""
        XCTAssertTrue(e.hasPrefix("cheapshot: cannot lock \(allowPath): \(String(cString: strerror(EACCES))); nothing was allowed. If an agent ran this in a sandboxed shell"), e)
        XCTAssertTrue(e.hasSuffix("grants again\n"), e)
        XCTAssertFalse(fm.fileExists(atPath: allowPath), "no lock, no entry")
        XCTAssertFalse(fm.fileExists(atPath: lock))
    }

    /// A symlink at the allow file's own name is refused (O_NOFOLLOW), never written through.
    func testSymlinkAtTheAllowFileIsNotFollowed() throws {
        try fm.createDirectory(at: grants, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = tmp.appendingPathComponent("target")
        try fm.createSymbolicLink(atPath: allowPath, withDestinationPath: target.path)
        var errs: [String] = []
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io { errs.append($0) }))
        XCTAssertTrue(errs.first?.hasPrefix("cheapshot: cannot open \(allowPath)") ?? false, errs.joined())
        XCTAssertFalse(fm.fileExists(atPath: target.path))
    }
}
