import Foundation

extension Ledger {
    /// Where v0.4.x wrote its daily TSV files.
    public static func defaultTSVDirectory(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(".claude/cheapshot-ledger")
    }

    /// Written once a real import has happened; its presence is what makes a later migrate a no-op.
    public var migrationMarker: URL { url.deletingLastPathComponent().appendingPathComponent("migrated-tsv.json") }

    /// Imports every `*.tsv` line (ISO time, mode, inputs, image tokens, text tokens, saved,
    /// redactions) once. Leaves the TSV files in place. Returns the number of lines imported;
    /// 0 when already migrated or when the directory does not exist.
    public func migrate(fromTSVDirectory dir: URL) throws -> Int {
        guard FileManager.default.fileExists(atPath: dir.path) else { return 0 }
        guard !FileManager.default.fileExists(atPath: migrationMarker.path) else { return 0 }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".tsv") }.sorted()

        // Decode and parse every file before the first append, so a file that fails to decode leaves
        // ledger.jsonl untouched.
        // Appending inside the loop left the earlier files' lines in ledger.jsonl when a later file
        // threw, and the throw skipped the marker, so the rerun after the fix imported those lines
        // again (CHE-246). The likely culprit is UTF-16LE from Windows PowerShell 5.1, which is still
        // a throw: only UTF-8 is decoded. Still open (CHE-332): an append that fails part way, or a
        // marker write that fails after every append, leaves rows with no marker, and the rerun
        // imports them again.
        var entries: [LedgerEntry] = []
        for f in files {
            let body = try Self.readUTF8KeepingBOM(dir.appendingPathComponent(f))
            for c in Self.tsvLines(body) {
                guard c.count >= 7, let inputs = Int(c[2]), let img = Int(c[3]), let txt = Int(c[4]), let red = Int(c[6]) else { continue }
                entries.append(LedgerEntry(ts: c[0], mode: c[1], inputs: inputs, imageTokens: img, textTokens: txt, redactions: red))
            }
        }
        for entry in entries { try append(entry) }
        let count = entries.count
        // Only a real import gets a marker. Writing one after importing nothing locked out every
        // later `--migrate`, and the 0.4.x files may simply not be there yet the first time a
        // summary is asked for.
        if count > 0 {
            let marker: [String: Any] = ["from": dir.path, "count": count, "at": LedgerEntry.now()]
            try FileManager.default.createDirectory(at: migrationMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: marker, options: [.sortedKeys]).write(to: migrationMarker)
        }
        return count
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
