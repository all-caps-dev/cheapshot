// Swift. The binary half of `#originals` (CHE-903): `cheapshot prompt-originals`. Plumbing for
// the plugin's prompt and Read hooks, not a command for people.
//
// `prompt-originals --list` reads `{"paths":[...]}` (1 to 4 absolute paths) on stdin, runs the real
// masker on each image inside one 40 s budget and prints one JSON line: per file, the SHA-256 of
// the bytes it read, whether the masker could vouch for the image, and the names and counts of
// what it held back. Never a value: names, counts and line counts only.
//
// `prompt-originals --copy <path> --sha256 <hex> --out <file>` reads the bytes once, refuses them
// unless they hash to <hex>, decodes those same bytes (never a PDF) and writes an upright 0600 PNG
// with no metadata. Any failure is one stderr line, exit 1 and no file. No ledger line: the Read
// hook writes it once the reply is out.
import Foundation
import CoreGraphics
import CryptoKit
import CheapshotCore

enum PromptOriginals {
    static let maxImages = 4
    /// The most stdin bytes read for the path list.
    static let maxRequestBytes = 64 * 1024

    /// What a test may swap. The defaults are the real warm-up, the real masker and the budget.
    struct Dependencies {
        var warm: () throws -> Void = { try WarmUp.run() }
        /// The held-back list for one decoded image. nil means `Masker.heldBack` with every rule.
        var heldBack: ((CGImage) throws -> HeldBack)? = nil
        var budget: TimeInterval = PromptPixels.budget
    }

    enum Status: String { case checked, unchecked, timeout, unreadable }

    struct Tag: Equatable { var name: String; var count: Int?; var key: Bool }

    struct FileResult: Equatable {
        var path: String
        var sha256: String?
        var status: Status
        var tags: [Tag] = []
        var lowConfidenceLines = 0
        var hiddenLines = 0
    }

    // MARK: --list

    static func list(io: CLIIO, deps: Dependencies = Dependencies()) -> Int32 {
        let paths: [String]
        switch readPaths(io) {
        case .success(let p): paths = p
        case .failure(let e): io.err("cheapshot: prompt-originals: \(e.message)\n"); return 2
        }
        let deadline = Date().addingTimeInterval(deps.budget)
        var heldBack = deps.heldBack
        if heldBack == nil {
            switch realHeldBack(io) {
            case .success(let f): heldBack = f
            case .failure(let e):
                io.err("cheapshot: prompt-originals: \(e)\n")
                return emit(paths.map { FileResult(path: $0, sha256: nil, status: .unchecked) }, io: io)
            }
        }
        // Cold Vision is the slow part, so it loads first, inside the same budget.
        var timedOut = PromptPixels.runBefore(deadline) { Result { try deps.warm() } } == nil
        var results: [FileResult] = []
        for path in paths {
            // Read once: these bytes are hashed and decoded, so the hash names the listed picture.
            guard let data = FileManager.default.contents(atPath: path) else {
                results.append(FileResult(path: path, sha256: nil, status: .unreadable)); continue
            }
            let hash = sha256(data)
            guard case .image(let image, _) = ImageLoader.decodeRefusingPDF(data: data) else {
                results.append(FileResult(path: path, sha256: hash, status: .unreadable)); continue
            }
            guard !timedOut, let heldBack else {
                results.append(FileResult(path: path, sha256: hash, status: .timeout)); continue
            }
            guard let r = PromptPixels.runBefore(deadline, { Result { try heldBack(image) } }) else {
                timedOut = true
                results.append(FileResult(path: path, sha256: hash, status: .timeout)); continue
            }
            switch r {
            case .failure:
                // A refusal or any other masker failure: nobody can say what it holds.
                results.append(FileResult(path: path, sha256: hash, status: .unchecked))
            case .success(let h):
                results.append(FileResult(path: path, sha256: hash, status: .checked, tags: tags(h),
                                          lowConfidenceLines: h.lowConfidenceLines, hiddenLines: h.hiddenLines))
            }
        }
        return emit(results, io: io)
    }

    /// Keys and passwords first, then by name. A count of nil is a name some other reading fired.
    static func tags(_ h: HeldBack) -> [Tag] {
        var out = h.counts.map { Tag(name: shown($0.key), count: $0.value, key: isKey($0.key)) }
        out += h.alsoFound.map { Tag(name: shown($0), count: nil, key: isKey($0)) }
        return out.sorted { a, b in a.key != b.key ? a.key : a.name < b.name }
    }

    static func isKey(_ name: String) -> Bool { RuleCatalog.entry(named: name)?.group == .credentials }

    /// A custom rule's name, escaped to ASCII as `RuleFile.shown` does, so it cannot split a line.
    static func shown(_ name: String) -> String { name.unicodeScalars.map { $0.escaped(asASCII: true) }.joined() }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    struct RequestError: Error { var message: String }

    static func readPaths(_ io: CLIIO) -> Result<[String], RequestError> {
        let data: Data
        do {
            if let prefix = io.readStdinPrefix { data = try prefix(maxRequestBytes + 1) }
            else if let read = io.readStdinData { data = try read() }
            else { data = Data(io.readStdin().utf8) }
        } catch { return .failure(RequestError(message: "cannot read stdin")) }
        guard data.count <= maxRequestBytes,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let paths = obj["paths"] as? [String] else {
            return .failure(RequestError(message: "stdin must be {\"paths\":[...]}"))
        }
        guard (1...maxImages).contains(paths.count) else {
            return .failure(RequestError(message: "takes 1 to \(maxImages) paths, not \(paths.count)"))
        }
        guard paths.allSatisfy({ $0.hasPrefix("/") }) else { return .failure(RequestError(message: "paths must be absolute")) }
        return .success(paths)
    }

    /// `Masker.heldBack` with every built-in rule (the same policy as `mask` and `prompt-pixels`).
    static func realHeldBack(_ io: CLIIO) -> Result<(CGImage) throws -> HeldBack, Error> {
        var opts = Options(command: .promptOriginals)
        opts.allRules = true
        do {
            let redactor = try CLI.makeRedactor(opts, io).0 ?? Redactor()
            let floor = opts.minConfidence
            return .success { try Masker.heldBack(in: $0, redactor: redactor, minConfidence: floor) }
        } catch { return .failure(error) }
    }

    static func emit(_ results: [FileResult], io: CLIIO) -> Int32 {
        let files: [[String: Any]] = results.map { r in
            ["path": r.path, "sha256": r.sha256 ?? NSNull(), "status": r.status.rawValue,
             "tags": r.tags.map { ["name": $0.name, "count": $0.count.map { $0 as Any } ?? NSNull(), "key": $0.key] },
             "low_confidence_lines": r.lowConfidenceLines, "hidden_lines": r.hiddenLines]
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: ["files": files], options: [.sortedKeys, .withoutEscapingSlashes])
            io.out(String(decoding: data, as: UTF8.self) + "\n")
            return 0
        } catch {
            io.err("cheapshot: prompt-originals: \(error)\n")
            return 1
        }
    }

    // MARK: --copy

    static func copy(path: String, sha256 expected: String, out: String, io: CLIIO) -> Int32 {
        func fail(_ why: String) -> Int32 { io.err("cheapshot: prompt-originals --copy: \(why)\n"); return 1 }
        guard let data = FileManager.default.contents(atPath: path) else { return fail("cannot read the image") }
        guard sha256(data) == expected.lowercased() else { return fail("the image changed since it was listed") }
        let image: CGImage
        switch ImageLoader.decodeRefusingPDF(data: data) {
        case .image(let i, _): image = i
        case .pdf: return fail("PDFs are not covered")
        case .unreadable: return fail("cannot decode the image")
        }
        let png: Data
        // A fresh sRGB canvas with no boxes: the pixels, upright, with no metadata (as `allow`).
        do { png = try Masker.pngData(try Masker.paint(image, boxes: [])) }
        catch { return fail("cannot encode the copy") }
        // Never over an existing file or through a link; removed again on a short write.
        let fd = open(out, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return fail("cannot create the copy: \(String(cString: strerror(errno)))") }
        let ok = png.withUnsafeBytes { buf -> Bool in
            var off = 0
            while off < buf.count {
                let n = write(fd, buf.baseAddress! + off, buf.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        if close(fd) != 0 || !ok {
            unlink(out)
            return fail("cannot write the copy")
        }
        return 0
    }
}
