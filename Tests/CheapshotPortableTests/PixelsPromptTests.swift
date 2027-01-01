// Swift. Tests for PixelsPrompt: the `#pixels` keyword grammar and the path finder behind it.
// Nothing here touches the disk: cwd, home, environment and the exists check are all injected,
// and paths like /work and /home/me are never created. Every row of the keyword fixture table in
// the #pixels brief is one assertion below.
import XCTest
@testable import CheapshotPortable

final class PixelsPromptTests: XCTestCase {
    // MARK: helpers

    private let cwd = "/work"
    private let home = "/home/me"

    /// Parses `prompt` with a fake file system: a path "exists" only when it is in `files`.
    private func parse(_ prompt: String, files: Set<String> = [],
                       env: [String: String] = [:]) -> PixelsRequest {
        PixelsPrompt.parse(prompt, cwd: cwd, home: home, environment: env,
                           fileExists: { files.contains($0) })
    }

    private func mode(_ prompt: String) -> PixelsMode { parse(prompt).mode }

    // MARK: keyword table

    func testPlainKeywordIsMasked() { XCTAssertEqual(mode("#pixels"), .masked) }
    func testUpperCaseKeywordIsMasked() { XCTAssertEqual(mode("#PIXELS"), .masked) }
    func testMixedCaseKeywordIsMasked() { XCTAssertEqual(mode("look #PiXeLs"), .masked) }
    func testKeywordGluedToAWordIsNone() { XCTAssertEqual(mode("x#pixels"), .none) }
    func testKeywordFollowedByDigitIsNone() { XCTAssertEqual(mode("#pixels2"), .none) }
    func testKeywordFollowedByUnderscoreIsNone() { XCTAssertEqual(mode("#pixels_raw"), .none) }
    func testKeywordFollowedByLetterIsNone() { XCTAssertEqual(mode("#pixelsy"), .none) }
    func testNewlineBeforeRawIsFoldedToRaw() { XCTAssertEqual(mode("#pixels\nraw"), .raw) }
    func testCRLFBeforeRawIsFoldedToRaw() { XCTAssertEqual(mode("#pixels\r\nraw"), .raw) }
    func testRawrIsNotRaw() { XCTAssertEqual(mode("#pixels rawr"), .masked) }
    func testRawIsRaw() { XCTAssertEqual(mode("#pixels raw"), .raw) }
    func testRawIsCaseInsensitive() { XCTAssertEqual(mode("#Pixels RAW"), .raw) }
    func testRawFollowedByPunctuationIsRaw() { XCTAssertEqual(mode("#pixels raw, please"), .raw) }
    func testRawFollowedByDigitIsMasked() { XCTAssertEqual(mode("#pixels raw2"), .masked) }
    func testSeveralSpacesBeforeRawIsRaw() { XCTAssertEqual(mode("#pixels   raw"), .raw) }
    func testNoKeywordIsNone() { XCTAssertEqual(mode("look at this picture"), .none) }
    func testKeywordMidSentenceAfterSpaceTriggers() { XCTAssertEqual(mode("please check #pixels on it"), .masked) }
    func testKeywordAfterNewlineTriggers() { XCTAssertEqual(mode("first line\n#pixels"), .masked) }
    func testKeywordFollowedByPunctuationTriggers() { XCTAssertEqual(mode("check this, #pixels."), .masked) }

    /// Pinned on purpose: the grammar does not know markdown, so a keyword inside a code fence or
    /// after a quote marker still triggers. Quoting someone's `#pixels` asks for pixels too.
    func testKeywordInsideCodeFenceStillTriggers() {
        XCTAssertEqual(mode("```\n#pixels\n```"), .masked)
    }
    func testKeywordAfterQuoteMarkerStillTriggers() { XCTAssertEqual(mode("> #pixels"), .masked) }

    /// A punctuation mark right before the keyword is not whitespace, so it does not trigger.
    func testKeywordAfterPunctuationIsNone() { XCTAssertEqual(mode("(#pixels)"), .none) }

    /// The first keyword decides the mode, as a regex search would: a later `#pixels raw` does
    /// not turn a plain `#pixels` raw.
    func testFirstKeywordDecides() {
        XCTAssertEqual(mode("#pixels then #pixels raw"), .masked)
        XCTAssertEqual(mode("#pixels raw then #pixels"), .raw)
    }

    /// Only ASCII letters fold: U+017F (long s) is not matched as `s`.
    func testCaseFoldingIsASCIIOnly() { XCTAssertEqual(mode("#pixel\u{017F}"), .none) }

    // MARK: skips and the off switch

    func testCheapshotFirstWordSkips() {
        let r = parse("cheapturn mask shot.png #pixels")
        XCTAssertEqual(r.mode, .none)
        XCTAssertEqual(r.skipReason, .commandPrompt)
    }

    func testOldNameFirstWordStillSkips() {
        XCTAssertEqual(parse("cheapshot mask old.png #pixels").skipReason, .commandPrompt)
    }

    func testLastshotFirstWordSkipsAfterLeadingWhitespaceAnyCase() {
        let r = parse("  \n LastShot #pixels")
        XCTAssertEqual(r.mode, .none)
        XCTAssertEqual(r.skipReason, .commandPrompt)
    }

    func testCommandWordFollowedByPunctuationSkips() {
        XCTAssertEqual(parse("cheapshot-paste #pixels").skipReason, .commandPrompt)
        XCTAssertEqual(parse("lastshot: #pixels").skipReason, .commandPrompt)
    }

    func testCommandWordGluedToMoreLettersDoesNotSkip() {
        let r = parse("cheapturns are #pixels")
        XCTAssertEqual(r.mode, .masked)
        XCTAssertNil(r.skipReason)
    }

    func testCommandWordLaterInPromptDoesNotSkip() {
        let r = parse("run cheapturn on it #pixels")
        XCTAssertEqual(r.mode, .masked)
        XCTAssertNil(r.skipReason)
    }

    func testOffSwitchGivesNoneWithReasonOff() {
        let r = parse("#pixels /a/b.png", files: ["/a/b.png"], env: ["CHEAPSHOT_NO_PIXELS": "1"])
        XCTAssertEqual(r.mode, .none)
        XCTAssertEqual(r.skipReason, .off)
        XCTAssertEqual(r.images, [])
    }

    func testOffSwitchOnlyForExactlyOne() {
        XCTAssertEqual(parse("#pixels", env: ["CHEAPSHOT_NO_PIXELS": "0"]).mode, .masked)
        XCTAssertEqual(parse("#pixels", env: ["CHEAPSHOT_NO_PIXELS": ""]).mode, .masked)
    }

    func testNoKeywordFindsNoImages() {
        let r = parse("look at /a/b.png", files: ["/a/b.png"])
        XCTAssertEqual(r.mode, .none)
        XCTAssertNil(r.skipReason)
        XCTAssertEqual(r.images, [])
    }

    // MARK: path finding

    private func usable(_ r: PixelsRequest) -> [String] {
        r.images.filter { $0.status == .selected }.map(\.path)
    }

    func testAbsolutePath() {
        let r = parse("#pixels /a/shot.png", files: ["/a/shot.png"])
        XCTAssertEqual(r.images, [PixelsCandidate(path: "/a/shot.png", kind: .image, status: .selected)])
    }

    func testTildePathExpandsWithInjectedHome() {
        let r = parse("#pixels ~/Desktop/shot.PNG", files: ["/home/me/Desktop/shot.PNG"])
        XCTAssertEqual(usable(r), ["/home/me/Desktop/shot.PNG"])
    }

    func testRelativePathsResolveAgainstInjectedCwd() {
        let r = parse("#pixels shot.jpg ./b.jpeg ../c.webp sub/d.gif",
                      files: ["/work/shot.jpg", "/work/b.jpeg", "/c.webp", "/work/sub/d.gif"])
        XCTAssertEqual(usable(r), ["/work/shot.jpg", "/work/b.jpeg", "/c.webp", "/work/sub/d.gif"])
    }

    func testPathIsStandardized() {
        let r = parse("#pixels /a/./b/../c//shot.png", files: ["/a/c/shot.png"])
        XCTAssertEqual(usable(r), ["/a/c/shot.png"])
    }

    func testDoubleQuotedPathWithSpaces() {
        let r = parse("#pixels \"/a/my shot.png\"", files: ["/a/my shot.png"])
        XCTAssertEqual(usable(r), ["/a/my shot.png"])
    }

    func testSingleQuotedPathWithSpaces() {
        let r = parse("#pixels look at '~/Screen Shot 1.png' now", files: ["/home/me/Screen Shot 1.png"])
        XCTAssertEqual(usable(r), ["/home/me/Screen Shot 1.png"])
    }

    /// A quote right after an opening bracket still opens a quoted path.
    func testQuotedPathInsideParentheses() {
        let r = parse("#pixels (\"/a/my shot.png\")", files: ["/a/my shot.png"])
        XCTAssertEqual(usable(r), ["/a/my shot.png"])
    }

    /// A quote right after `=` (inside a word such as `file=`) opens a quoted path.
    func testQuotedPathAfterAnEqualsSign() {
        let r = parse("#pixels file=\"/a/b.png\"", files: ["/a/b.png"])
        XCTAssertEqual(usable(r), ["/a/b.png"])
        let spaced = parse("#pixels file='/a/my shot.png'", files: ["/a/my shot.png"])
        XCTAssertEqual(usable(spaced), ["/a/my shot.png"])
    }

    /// A quoted sentence that ends in a file name names no file as a whole; the path inside it
    /// is used instead.
    func testQuotedSentenceFallsBackToThePathInsideIt() {
        let r = parse("#pixels \"please look at /a/b.png\"", files: ["/a/b.png"])
        XCTAssertEqual(r.images, [PixelsCandidate(path: "/a/b.png", kind: .image, status: .selected)])
        // When no word inside exists either, the span is reported missing as written.
        let none = parse("#pixels \"please look at /a/b.png\"")
        XCTAssertEqual(none.images.map(\.status), [.missing])
        XCTAssertEqual(none.images.map(\.path), ["/work/please look at /a/b.png"])
    }

    func testBackslashEscapedSpaces() {
        let r = parse("#pixels /a/my\\ big\\ shot.png", files: ["/a/my big shot.png"])
        XCTAssertEqual(usable(r), ["/a/my big shot.png"])
    }

    func testApostropheInProseDoesNotSwallowAPath() {
        let r = parse("#pixels it's in /a/b.png, isn't it", files: ["/a/b.png"])
        XCTAssertEqual(usable(r), ["/a/b.png"])
    }

    func testTrailingPunctuationAndBackticksAreStripped() {
        let r = parse("#pixels see `/a/b.png`, (/a/c.png). And /a/d.png!",
                      files: ["/a/b.png", "/a/c.png", "/a/d.png"])
        XCTAssertEqual(usable(r), ["/a/b.png", "/a/c.png", "/a/d.png"])
    }

    func testT3AttachmentLine() {
        let prompt = "#pixels what is wrong here\n[Attached image \"shot 1.png\" is saved at: /Users/me/.t3/att/a b.png]"
        let r = parse(prompt, files: ["/Users/me/.t3/att/a b.png"])
        // The name in quotes is not read as a second, cwd-relative candidate.
        XCTAssertEqual(r.images, [PixelsCandidate(path: "/Users/me/.t3/att/a b.png", kind: .image, status: .selected)])
    }

    func testT3AttachmentLineWithEscapedQuotes() {
        let prompt = "#pixels [Attached image \\\"shot.png\\\" is saved at: /t3/att/x.png]"
        let r = parse(prompt, files: ["/t3/att/x.png"])
        XCTAssertEqual(r.images, [PixelsCandidate(path: "/t3/att/x.png", kind: .image, status: .selected)])
    }

    func testURLsAreNotPaths() {
        let r = parse("#pixels https://example.com/a.png file:///a/b.png")
        XCTAssertEqual(r.images, [])
    }

    func testOtherExtensionsAreIgnored() {
        let r = parse("#pixels /a/notes.txt /a/movie.mov /a/archive.png.zip /a/png", files: ["/a/notes.txt"])
        XCTAssertEqual(r.images, [])
    }

    func testImageExtensionsAreCaseInsensitive() {
        let files: Set<String> = ["/a/1.PNG", "/a/2.Jpg", "/a/3.JPEG", "/a/4.WebP", "/a/5.GIF"]
        let r = parse("#pixels /a/1.PNG /a/2.Jpg /a/3.JPEG /a/4.WebP", files: files)
        XCTAssertEqual(usable(r), ["/a/1.PNG", "/a/2.Jpg", "/a/3.JPEG", "/a/4.WebP"])
        XCTAssertEqual(usable(parse("#pixels /a/5.GIF", files: files)), ["/a/5.GIF"])
    }

    func testPDFIsReportedSkipped() {
        let r = parse("#pixels /a/doc.PDF /a/b.png", files: ["/a/doc.PDF", "/a/b.png"])
        XCTAssertEqual(r.images, [
            PixelsCandidate(path: "/a/doc.PDF", kind: .pdf, status: .pdfSkipped),
            PixelsCandidate(path: "/a/b.png", kind: .image, status: .selected),
        ])
    }

    func testMissingFilesAreReportedMissing() {
        let r = parse("#pixels /a/gone.png /a/here.png /a/gone.pdf", files: ["/a/here.png"])
        XCTAssertEqual(r.images, [
            PixelsCandidate(path: "/a/gone.png", kind: .image, status: .missing),
            PixelsCandidate(path: "/a/here.png", kind: .image, status: .selected),
            PixelsCandidate(path: "/a/gone.pdf", kind: .pdf, status: .missing),
        ])
    }

    func testDuplicatesAreDroppedAfterResolving() {
        let r = parse("#pixels /work/a.png a.png ./a.png \"/work/a.png\"", files: ["/work/a.png"])
        XCTAssertEqual(r.images, [PixelsCandidate(path: "/work/a.png", kind: .image, status: .selected)])
    }

    func testCapSelectsFirstFourAndReportsTheRestOverCap() {
        let names = (1...6).map { "/a/\($0).png" }
        let r = parse("#pixels " + names.joined(separator: " "), files: Set(names))
        XCTAssertEqual(r.images.map(\.status), [.selected, .selected, .selected, .selected, .overCap, .overCap])
        XCTAssertEqual(r.images.map(\.path), names)
    }

    func testMissingAndRefusedDoNotCountTowardTheCap() {
        let present = (1...4).map { "/a/\($0).png" }
        let prompt = "#pixels /a/gone.png /a/bad\u{202E}x.png " + present.joined(separator: " ") + " /a/5.png"
        let r = parse(prompt, files: Set(present + ["/a/5.png"]))
        XCTAssertEqual(r.images.map(\.status), [.missing, .refused, .selected, .selected, .selected, .selected, .overCap])
    }

    func testControlAndBidiCharactersAreRefused() {
        let bad: [UInt32] = [0x07, 0x1B, 0x7F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                             0x2066, 0x2067, 0x2068, 0x2069, 0x200E, 0x200F, 0x061C]
        for value in bad {
            let scalar = String(Character(Unicode.Scalar(value)!))
            let path = "/a/x\(scalar)y.png"
            // The file "exists", so only the refusal can keep it from being selected.
            let r = parse("#pixels \(path)", files: [path])
            XCTAssertEqual(r.images.map(\.status), [.refused], String(format: "U+%04X", value))
        }
    }

    /// A line break inside a quoted path is a control character in that path, not a space: the
    /// path is refused, never folded into some other file's name.
    func testLineBreakInsideAQuotedPathIsRefused() {
        let r = parse("#pixels \"/tmp/a\u{000B}b.png\"", files: ["/tmp/a b.png", "/tmp/a\u{000B}b.png"])
        XCTAssertEqual(r.images.map(\.status), [.refused])
    }

    func testLineBreakInsideAnAttachmentPathIsRefused() {
        let prompt = "#pixels [Attached image \"x.png\" is saved at: /tmp/a\rb.png]"
        let r = parse(prompt, files: ["/tmp/a b.png", "/tmp/a\rb.png"])
        XCTAssertEqual(r.images.map(\.status), [.refused])
    }

    /// A refused path is never handed to the exists check.
    func testRefusedPathIsNeverStatted() {
        var asked: [String] = []
        _ = PixelsPrompt.parse("#pixels /a/x\u{202E}.png /a/ok.png", cwd: cwd, home: home, environment: [:],
                               fileExists: { asked.append($0); return true })
        XCTAssertEqual(asked, ["/a/ok.png"])
    }

    func testCandidatesComeInPromptOrder() {
        let prompt = "#pixels /a/1.png\n[Attached image \"x\" is saved at: /a/2.png]\n/a/3.png"
        let r = parse(prompt, files: ["/a/1.png", "/a/2.png", "/a/3.png"])
        XCTAssertEqual(usable(r), ["/a/1.png", "/a/2.png", "/a/3.png"])
    }

    // MARK: pasted images

    func testPastedOnlyPromptHasNoImagesAndTheFlag() {
        let r = parse("[Image #1] #pixels what is this")
        XCTAssertEqual(r.mode, .masked)
        XCTAssertEqual(r.images, [])
        XCTAssertTrue(r.pastedOnly)
    }

    func testPastedImageWithAPathIsNotPastedOnly() {
        let r = parse("[Image #1] #pixels and /a/b.png", files: ["/a/b.png"])
        XCTAssertFalse(r.pastedOnly)
        XCTAssertEqual(usable(r), ["/a/b.png"])
    }

    func testNoPlaceholderIsNotPastedOnly() {
        XCTAssertFalse(parse("#pixels").pastedOnly)
    }

    // MARK: standardize

    func testStandardizeIsLexical() {
        XCTAssertEqual(PixelsPaths.standardize("/a/b/../../../c"), "/c")
        XCTAssertEqual(PixelsPaths.standardize("/"), "/")
        XCTAssertEqual(PixelsPaths.standardize("/a/b/"), "/a/b")
        XCTAssertEqual(PixelsPaths.absolute("x/../y.png", cwd: "/w/"), "/w/y.png")
        XCTAssertEqual(PixelsPaths.absolute("~/y.png", cwd: "/w", home: "/h"), "/h/y.png")
    }
}
