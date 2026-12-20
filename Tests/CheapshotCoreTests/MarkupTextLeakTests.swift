// Swift. CHE-254: the text-file lane (CHE-44) types RTF, HTML and XML as text, and used to redact
// their source as written. A secret written with an escape (an HTML or XML character reference,
// an RTF \'hh or \uN escape) or split by markup (two CDATA sections, an empty tag, an RTF group or
// optional hyphen) never appears in the source as one token, so no rule saw it, and the reader of
// the output (a model) decodes it straight back.
//
// Each case plants one fake AWS key, escaped or split the way its format allows, and checks the
// key's body is gone from the read. On main before CHE-254 every one of these leaked.
//
// The fake secrets are built from parts so no scanner reads them as real; none is a credential.
import XCTest
@testable import CheapshotCore

final class MarkupTextLeakTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-markup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// AWS's documented example key, in parts. `body` is what must never reach the output.
    static let head = "AKIA", mid = "IOSF", body = "ODNN7EXAMPLE"
    static var key: String { head + mid + body }
    /// A GitHub token whose tail is lowercase only, so the generic TOKEN rule cannot catch the
    /// tail alone: only GITHUB_PAT, which needs the `_`, can.
    static let ghTail = "abcdefghijklmnopqrstuvwxyz0123456789"

    struct NotText: Error, CustomStringConvertible {
        let name: String
        var description: String { "\(name) did not dispatch to the text reader" }
    }

    func read(_ body: String, _ name: String, redaction: Pipeline.Redaction = .redact(Redactor())) throws -> Pipeline.TextRead {
        let url = tmp.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        guard case .text(let r) = try Pipeline.read(path: url.path, redaction: redaction, minConfidence: 0.3) else {
            // A failure, not a skip: a routing regression must not hide the leak cases (Neon N1-9).
            throw NotText(name: name)
        }
        return r
    }

    /// The read must not hold the key's body in any piece the case split it into.
    func assertMasked(_ body: String, _ name: String, leak: [String] = [MarkupTextLeakTests.body],
                      file: StaticString = #filePath, line: UInt = #line) throws {
        let r = try read(body, name)
        for piece in leak {
            XCTAssertFalse(r.text.contains(piece), "\(name) leaks \(piece):\n\(r.text)", file: file, line: line)
        }
        XCTAssertGreaterThan(r.report.total, 0, "\(name): no redaction counted", file: file, line: line)
    }

    // MARK: - HTML

    func testHTMLHexCharacterReference() throws {
        try assertMasked("<p>key &#x41;KIA\(Self.mid)\(Self.body)</p>\n", "page.html")
    }

    func testHTMLDecimalCharacterReference() throws {
        try assertMasked("<p>key &#65;KIA\(Self.mid)\(Self.body)</p>\n", "page.htm")
    }

    func testHTMLReferenceWithoutSemicolonAndLeadingZeros() throws {
        // Browsers decode a numeric reference without its `;`, and with leading zeros.
        try assertMasked("<p>key &#x0041KIA\(Self.mid)\(Self.body)</p>\n", "page.html")
    }

    func testHTMLEveryCharacterEscaped() throws {
        let escaped = Self.key.unicodeScalars.map { "&#\($0.value);" }.joined()
        try assertMasked("<p>\(escaped)</p>\n", "page.html", leak: ["ODNN", "&#79;&#68;&#78;&#78;"])
    }

    func testHTMLNamedEntityInsideAToken() throws {
        try assertMasked("<p>token ghp&lowbar;\(Self.ghTail)</p>\n", "page.html", leak: [Self.ghTail])
    }

    func testHTMLEscapedKeyInAnAttribute() throws {
        try assertMasked("<input type=\"hidden\" value=\"&#x41;KIA\(Self.mid)\(Self.body)\">\n", "form.html")
    }

    func testHTMLTagSplittingAToken() throws {
        // Renders as one word: the inline tag adds no space.
        try assertMasked("<p>key \(Self.head)<b></b>\(Self.mid)\(Self.body)</p>\n", "page.html")
    }

    func testHTMLCommentSplittingAToken() throws {
        try assertMasked("<p>key \(Self.head)\(Self.mid)<!-- x -->\(Self.body)</p>\n", "page.html")
    }

    func testHTMLTagSplitKeyGluedToTheCellBefore() throws {
        // With every tag removed this reads IDAKIA...: no word boundary before the key.
        try assertMasked("<table><tr><td>ID</td><td>\(Self.head)<b></b>\(Self.mid)\(Self.body)</td></tr></table>\n", "page.html")
    }

    func testHTMLSplitTokenGluedToTheCellBefore() throws {
        try assertMasked("<table><tr><td>user</td><td>ghp<i></i>_\(Self.ghTail)</td></tr></table>\n", "page.html", leak: [Self.ghTail])
    }

    // MARK: - XML

    func testXMLCharacterReferences() throws {
        try assertMasked("<?xml version=\"1.0\"?>\n<cfg><key>&#x41;&#x4B;IA\(Self.mid)\(Self.body)</key></cfg>\n", "cfg.xml")
    }

    func testXMLCDATASplittingAToken() throws {
        try assertMasked("<cfg><key><![CDATA[\(Self.head)\(Self.mid)]]><![CDATA[\(Self.body)]]></key></cfg>\n", "cfg.xml")
    }

    func testXMLFamilyTypeIsDecodedToo() throws {
        // .rss is public.rss, a system type that conforms to public.xml on macOS and iOS.
        try assertMasked("<rss><channel><title>&#65;KIA\(Self.mid)\(Self.body)</title></channel></rss>\n", "feed.rss")
        // .storyboard is typed as XML by an app's declaration (Xcode's), so it is checked on macOS
        // only: the iOS Simulator has no type for it (CHE-497).
        #if os(macOS)
        try assertMasked("<document><string key=\"k\">&#65;KIA\(Self.mid)\(Self.body)</string></document>\n", "Main.storyboard")
        #endif
    }

    // MARK: - RTF

    func testRTFHexEscape() throws {
        try assertMasked("{\\rtf1\\ansi\\ansicpg1252 key \\'41KIA\(Self.mid)\(Self.body)\\par\n}\n", "notes.rtf")
    }

    func testRTFUnicodeEscapeWithFallback() throws {
        // \u65 is A; the `?` after it is the fallback a reader skips (\uc1, the default).
        try assertMasked("{\\rtf1\\ansi key \\u65?KIA\(Self.mid)\(Self.body)\\par\n}\n", "notes.rtf")
    }

    func testRTFGroupSplittingAToken() throws {
        try assertMasked("{\\rtf1\\ansi key \(Self.head){\\b \(Self.mid)}\(Self.body)\\par\n}\n", "notes.rtf")
    }

    func testRTFOptionalHyphenSplittingAToken() throws {
        try assertMasked("{\\rtf1\\ansi key \(Self.head)\\-\(Self.mid)\(Self.body)\\par\n}\n", "notes.rtf")
    }

    func testRTFControlWordAsTheUnicodeFallback() throws {
        // \b0 is \u65's one fallback character; the K after it is text.
        try assertMasked("{\\rtf1\\ansi key \\u65\\b0 KIA\(Self.mid)\(Self.body)\\par\n}\n", "notes.rtf")
    }

    func testRTFSplitKeyGluedToTheFontTable() throws {
        try assertMasked("{\\rtf1\\ansi{\\fonttbl{\\f0 Arial}}\(Self.head){\\b}\(Self.mid)\(Self.body)\\par\n}\n", "notes.rtf")
    }

    func testRTFLineBreakInSourceSplittingAToken() throws {
        // A newline in RTF source is not text: readers drop it, so the key is one word.
        try assertMasked("{\\rtf1\\ansi key \(Self.head)\(Self.mid)\n\(Self.body)\\par\n}\n", "notes.rtf")
    }

    // MARK: - never less, and unchanged when there is nothing new

    /// A file with no hidden secret reads exactly as before CHE-254: its source, redacted.
    func testNothingHiddenLeavesTheSourceAsItWas() throws {
        let html = "<p>Tom &amp; Jerry &lt;3 &#x2014; key \(Self.key)</p>\n"
        XCTAssertEqual(try read(html, "page.html").text, "<p>Tom &amp; Jerry &lt;3 &#x2014; key [AWS_KEY]</p>")
        let rtf = "{\\rtf1\\ansi\\deff0 {\\fonttbl {\\f0 Helvetica;}} key \(Self.key)\\par\n}\n"
        XCTAssertEqual(try read(rtf, "notes.rtf").text, "{\\rtf1\\ansi\\deff0 {\\fonttbl {\\f0 Helvetica;}} key [AWS_KEY]\\par\n}")
        let xml = "<cfg><![CDATA[a < b]]><k>\(Self.key)</k></cfg>\n"
        XCTAssertEqual(try read(xml, "cfg.xml").text, "<cfg><![CDATA[a < b]]><k>[AWS_KEY]</k></cfg>")
    }

    /// A literal secret the source pass masks stays masked when a hidden one is found too.
    func testALiteralSecretStaysMaskedBesideAHiddenOne() throws {
        let mail = "jane.doe" + "@example.com"
        let r = try read("<p>\(mail) key &#65;KIA\(Self.mid)\(Self.body)</p>\n", "page.html")
        XCTAssertFalse(r.text.contains(mail), r.text)
        XCTAssertFalse(r.text.contains(Self.body), r.text)
        XCTAssertEqual(r.report.counts["EMAIL"], 1)
        XCTAssertEqual(r.report.counts["AWS_KEY"], 1)
    }

    /// --raw is still the text as written.
    func testRawIsStillVerbatim() throws {
        let html = "<p>&#65;KIA\(Self.mid)\(Self.body)</p>\n"
        XCTAssertEqual(try read(html, "page.html", redaction: .raw).text, "<p>&#65;KIA\(Self.mid)\(Self.body)</p>")
    }

    // MARK: - symlinks take the markup format of their target (CHE-463)

    /// `notes.txt -> page.html` is typed as text by its target (CHE-253), so the markup format
    /// must come from the target too: the link's own name used to skip the decode, and a key
    /// written with a character reference printed whole. A chain resolves to the end.
    func testALinkToMarkupIsDecodedByItsTarget() throws {
        let page = tmp.appendingPathComponent("page.html")
        try "<p>key &#65;KIA\(Self.mid)\(Self.body)</p>\n".write(to: page, atomically: true, encoding: .utf8)
        let link = tmp.appendingPathComponent("notes.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: page)
        let hop = tmp.appendingPathComponent("chain.log")
        try FileManager.default.createSymbolicLink(at: hop, withDestinationURL: link)
        XCTAssertEqual(Pipeline.markupFormat(ofPath: link.path), .markup)
        XCTAssertEqual(Pipeline.markupFormat(ofPath: hop.path), .markup)
        for path in [link.path, hop.path] {
            guard case .text(let r) = try Pipeline.read(path: path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
                throw NotText(name: path)
            }
            XCTAssertFalse(r.text.contains(Self.body), "\(path) leaks the key:\n\(r.text)")
            XCTAssertEqual(r.report.counts["AWS_KEY"], 1, path)
        }
    }

    /// The other way round: a markup-named link keeps its decode when the target's name says
    /// nothing (an extensionless blob, a `.bak` or `.1` copy, plain `.txt`), so the fix for the
    /// link's name never drops a decode the name used to give. The target's format wins when it
    /// has one. A dangling link and a path that is not a link keep their own name.
    func testAMarkupNamedLinkKeepsItsDecode() throws {
        let blobs = tmp.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        let blob = blobs.appendingPathComponent("3f9a1c")
        try "<p>key &#65;KIA\(Self.mid)\(Self.body)</p>\n".write(to: blob, atomically: true, encoding: .utf8)
        let bak = tmp.appendingPathComponent("config.xml.bak")
        try "<k>&#65;KIA\(Self.mid)\(Self.body)</k>\n".write(to: bak, atomically: true, encoding: .utf8)
        let txt = tmp.appendingPathComponent("notes.txt")
        try "see &#65; here\n".write(to: txt, atomically: true, encoding: .utf8)
        let rtf = tmp.appendingPathComponent("doc.rtf")
        try "{\\rtf1 x}\n".write(to: rtf, atomically: true, encoding: .utf8)
        let cases: [(String, URL, MarkupDecode.Format)] = [
            ("page.html", blob, .markup), ("config.xml", bak, .markup),
            ("plain.html", txt, .markup), ("odd.html", rtf, .rtf),
        ]
        for (name, target, want) in cases {
            let link = tmp.appendingPathComponent(name)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            XCTAssertEqual(Pipeline.markupFormat(ofPath: link.path), want, name)
        }
        for name in ["page.html", "config.xml"] {
            let r = try Pipeline.readTextFile(path: tmp.appendingPathComponent(name).path,
                                              redaction: .redact(Redactor()))
            XCTAssertFalse(r.text.contains(Self.body), "\(name) leaks the key:\n\(r.text)")
            XCTAssertEqual(r.report.counts["AWS_KEY"], 1, name)
            // The file lane types these by their target, which is not text, so they go to the
            // image decoder and fail closed; pin that so a change to `kind` cannot start reading
            // them as plain text without the decode.
            XCTAssertThrowsError(try Pipeline.read(path: tmp.appendingPathComponent(name).path,
                                                   redaction: .redact(Redactor()), minConfidence: 0.3), name) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .unknownType, name)
            }
        }
        let dangling = tmp.appendingPathComponent("gone.html")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: tmp.appendingPathComponent("missing.txt"))
        XCTAssertEqual(Pipeline.markupFormat(ofPath: dangling.path), .markup)
        XCTAssertEqual(Pipeline.markupFormat(ofPath: tmp.appendingPathComponent("absent.rtf").path), .rtf)
        XCTAssertNil(Pipeline.markupFormat(ofPath: txt.path))
    }

    /// A markup name in the middle of a chain counts too: `a.txt -> b.html -> c.txt` is typed as
    /// text by c.txt, and b.html's name gives the decode, in both lanes. A link loop ends.
    func testAMarkupNameMidChainIsDecoded() throws {
        let c = tmp.appendingPathComponent("c.txt")
        try "<p>key &#65;KIA\(Self.mid)\(Self.body)</p>\n".write(to: c, atomically: true, encoding: .utf8)
        let b = tmp.appendingPathComponent("b.html")
        try FileManager.default.createSymbolicLink(atPath: b.path, withDestinationPath: "c.txt")
        let a = tmp.appendingPathComponent("a.txt")
        try FileManager.default.createSymbolicLink(atPath: a.path, withDestinationPath: "b.html")
        XCTAssertEqual(Pipeline.markupFormat(ofPath: a.path), .markup)
        guard case .text(let r) = try Pipeline.read(path: a.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
            throw NotText(name: a.path)
        }
        XCTAssertFalse(r.text.contains(Self.body), "file lane leaks the key:\n\(r.text)")
        let t = try Pipeline.readTextFile(path: a.path, redaction: .redact(Redactor()))
        XCTAssertFalse(t.text.contains(Self.body), "--text leaks the key:\n\(t.text)")
        let x = tmp.appendingPathComponent("x.txt"), y = tmp.appendingPathComponent("y.txt")
        try FileManager.default.createSymbolicLink(atPath: x.path, withDestinationPath: "y.txt")
        try FileManager.default.createSymbolicLink(atPath: y.path, withDestinationPath: "x.txt")
        XCTAssertNil(Pipeline.markupFormat(ofPath: x.path))
    }

    /// A plain text type is not decoded: `&#65;` in a .txt is just those characters.
    func testPlainTextIsNotDecoded() throws {
        let txt = "see &#65; and \\'41 here\n"
        XCTAssertEqual(try read(txt, "notes.txt").text, "see &#65; and \\'41 here")
    }
}
