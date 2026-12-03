import XCTest
@testable import CheapshotCore

/// Pins `PDFSource.words` and `PDFSource.wordPairs` as they behave on main (CHE-171).
///
/// These two feed the PDF lane choice: `layerMisses` compares the OCR lines' word pairs against
/// the ones the text layer has, so a change here moves which pages fall back to the scan lane.
/// The pins are the normalisation the lane relies on: compatibility-decomposed (a ligature spells
/// "fi"), lowercased, letters only, and a token kept only when it has two or more letters and
/// letters are at least half of it. Nothing here asserts what happens to accents.
final class PDFWordPairTests: XCTestCase {
    /// Punctuation and a comma are stripped, and both words survive lowercased.
    func testWordsStripsPunctuationAndLowercases() {
        XCTAssertEqual(PDFSource.words("Hello, World!"), ["hello", "world"])
    }

    /// One line through every token rule: the "fi" ligature decomposes to "file", a bare number,
    /// punctuation and a one-letter word drop out, a dash inside a token leaves its letters, a
    /// token with letters but under half of it drops out (`ab123`), and so does `x1`.
    func testWordsKeepsOnlyWordLikeTokens() {
        XCTAssertEqual(PDFSource.words("\u{FB01}le 42 !! a b\u{2014}c ab12 ab123 x1"),
                       ["file", "bc", "ab"])
    }

    func testWordsOfEmptyLineIsEmpty() {
        XCTAssertEqual(PDFSource.words(""), [])
    }

    func testWordPairsOfNoWordsIsEmpty() {
        XCTAssertEqual(PDFSource.wordPairs([]), [])
    }

    func testWordPairsOfOneWordIsEmpty() {
        XCTAssertEqual(PDFSource.wordPairs(["a"]), [])
    }

    /// Adjacent pairs, in order, joined by one space.
    func testWordPairsOfThreeWords() {
        XCTAssertEqual(PDFSource.wordPairs(["a", "b", "c"]), ["a b", "b c"])
    }
}
