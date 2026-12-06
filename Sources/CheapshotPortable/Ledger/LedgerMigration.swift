import Foundation

extension Ledger {
    /// Where v0.4.x wrote its daily TSV files.
    public static func defaultTSVDirectory(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(".claude/cheapshot-ledger")
    }

    /// Written once a real import has happened. It lists every directory imported, so a later
    /// migrate from one of them is a no-op (see ``isMigrated(from:)``).
    public var migrationMarker: URL { url.deletingLastPathComponent().appendingPathComponent("migrated-tsv.json") }

    /// True when the marker lists `dir`. A marker written before CHE-332 holds only `from`, which
    /// still counts. A marker that cannot be read counts as covering every directory, as the old
    /// existence-only check did, since importing again could count every row twice.
    public func isMigrated(from dir: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: migrationMarker.path) else { return false }
        guard let sources = markedSources() else { return true }
        return sources.contains(dir.standardizedFileURL.path)
    }

    /// The directories the marker lists, or nil when it cannot be read.
    private func markedSources() -> [String]? {
        guard let data = try? Data(contentsOf: migrationMarker),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var paths = (o["sources"] as? [String]) ?? []
        if let from = o["from"] as? String, !paths.contains(from) { paths.insert(from, at: 0) }
        guard !paths.isEmpty else { return nil }
        return paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    /// Imports every `*.tsv` line (ISO time, mode, inputs, image tokens, text tokens, saved,
    /// redactions) once. Leaves the TSV files in place. Returns the number of lines imported;
    /// 0 when already migrated or when the directory does not exist.
    public func migrate(fromTSVDirectory dir: URL) throws -> Int {
        try migrateReport(fromTSVDirectory: dir).imported
    }

    /// What one migrate did. `imported` rows were appended; `alreadyPresent` rows matched rows the
    /// ledger already held (usually an earlier import that stopped before its marker, but a match
    /// only means equal fields) and were not added again; `dropped` rows did not parse and were
    /// skipped.
    public struct MigrationReport: Equatable {
        public var imported = 0, alreadyPresent = 0, dropped = 0
        public init(imported: Int = 0, alreadyPresent: Int = 0, dropped: Int = 0) {
            self.imported = imported; self.alreadyPresent = alreadyPresent; self.dropped = dropped
        }
    }

    public func migrateReport(fromTSVDirectory dir: URL) throws -> MigrationReport {
        var report = MigrationReport()
        guard FileManager.default.fileExists(atPath: dir.path) else { return report }
        guard !isMigrated(from: dir) else { return report }
        // Skip directories: one named *.tsv used to abort the whole import (CHE-332). Only an entry
        // that exists and is a directory is skipped; anything else, a dangling symlink included, is
        // read and throws, so a missing file never ends in a marker that locks it out.
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { name in
            guard name.hasSuffix(".tsv") else { return false }
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path, isDirectory: &isDir)
            return !(exists && isDir.boolValue)
        }.sorted()

        // Decode and parse every file before the first append, so a file that fails to decode leaves
        // ledger.jsonl untouched (CHE-246). Only UTF-8 is decoded: a UTF-16 file from Windows
        // PowerShell 5.1 still throws, and with nothing written the rerun after a fix is clean.
        var entries: [LedgerEntry] = []
        for f in files {
            let body = try Self.readUTF8KeepingBOM(dir.appendingPathComponent(f))
            for c in Self.tsvLines(body) {
                guard c.count >= 7, let inputs = Int(c[2]), let img = Int(c[3]), let txt = Int(c[4]), let red = Int(c[6]) else {
                    report.dropped += 1
                    continue
                }
                entries.append(LedgerEntry(ts: c[0], mode: c[1], inputs: inputs, imageTokens: img, textTokens: txt, redactions: red))
            }
        }
        // Only a real import gets a marker. Writing one after importing nothing locked out every
        // later `--migrate`, and the 0.4.x files may simply not be there yet the first time a
        // summary is asked for.
        guard !entries.isEmpty else { return report }

        // CHE-332: an import that stopped part way (a failed append, or a marker write that failed
        // after every append) left rows with no marker, and the rerun imported them again. With no
        // marker for this directory, every row the ledger already holds is skipped, counted per row
        // so two identical TSV rows (two runs in one second) still import as two. A live run with
        // no --session or --via writes the same keys, so one with the same second and counts as a
        // not-yet-imported row would be taken as that row (CHANGELOG, known limits).
        // Keyed on the encoded line, the form the ledger stores (LedgerEntry is not Hashable).
        func key(_ e: LedgerEntry) throws -> Data { try Ledger.encoder.encode(e) }
        var present: [Data: Int] = [:]
        for e in try self.entriesSkippingUndecodable() { present[try key(e), default: 0] += 1 }
        var fresh: [LedgerEntry] = []
        for e in entries {
            let k = try key(e)
            if let n = present[k], n > 0 { present[k] = n - 1; report.alreadyPresent += 1 } else { fresh.append(e) }
        }
        try append(contentsOf: fresh)
        report.imported = fresh.count

        var sources = markedSources() ?? []
        let path = dir.standardizedFileURL.path
        if !sources.contains(path) { sources.append(path) }
        let marker: [String: Any] = ["from": path, "sources": sources, "count": entries.count, "at": LedgerEntry.now()]
        try FileManager.default.createDirectory(at: migrationMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: marker, options: [.sortedKeys]).write(to: migrationMarker, options: .atomic)
        return report
    }

    /// Reads a file as UTF-8 with any byte order mark still in the text, so `tsvLines` is the one
    /// place a BOM is dropped on every platform. Darwin's `String(contentsOf:encoding:)` drops a
    /// leading BOM itself and other Foundations may not, which would make a file starting with two
    /// BOMs import differently by platform. Invalid UTF-8 still throws, as the old read did.
    static func readUTF8KeepingBOM(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard String(data: data, encoding: .utf8) != nil else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSFilePathErrorKey: url.path])
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Splits a TSV body into lines of tab-separated fields.
    ///
    /// Swift reads "\r\n" as one Character, so split(separator: "\n") never split a file with
    /// Windows line ends and imported 0 lines from it (CHE-174). isNewline matches "\n", "\r\n"
    /// and a lone "\r" alike.
    ///
    /// A file saved by Windows PowerShell 5.1 (`-Encoding utf8`), Excel or older Notepad starts with a UTF-8 BOM.
    /// Left in, it would sit in the first entry's timestamp as U+FEFF (CHE-241), so one leading
    /// U+FEFF is dropped here. A U+FEFF anywhere else (a second one, the start of a later line or
    /// field) is left as it is.
    static func tsvLines(_ body: String) -> [[String]] {
        // Compared as a scalar, not a Character, so a BOM is found whatever follows it.
        var text = Substring(body)
        if text.unicodeScalars.first == "\u{FEFF}" { text = Substring(text.unicodeScalars.dropFirst()) }
        return text.split(whereSeparator: \.isNewline).map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
    }
}
