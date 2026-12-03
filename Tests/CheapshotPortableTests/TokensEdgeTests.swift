import XCTest
@testable import CheapshotPortable

/// Pins the edges of the token estimate as it behaves today: non-positive and
/// tiny sizes, the long-edge downscale in portrait, the rounding of a half, and
/// grapheme counting for text. No behaviour changes here; these are guard rails
/// so a later refactor cannot quietly start charging more or less than main.
final class TokensEdgeTests: XCTestCase {
    func testImageNonPositiveAndTinySizes() {
        // Any non-positive dimension means no image tokens at all.
        XCTAssertEqual(Tokens.image(width: -5, height: 10), 0)
        XCTAssertEqual(Tokens.image(width: 10, height: 0), 0)
        // Either axis, and both at once: a product check would let -100x-100 through as 13.
        XCTAssertEqual(Tokens.image(width: 0, height: 10), 0)
        XCTAssertEqual(Tokens.image(width: 10, height: -5), 0)
        XCTAssertEqual(Tokens.image(width: -100, height: -100), 0)
        // 1x1 is 1/750, which rounds to zero rather than the text floor of one.
        XCTAssertEqual(Tokens.image(width: 1, height: 1), 0)
        // 27x28 is 756/750, just over one, so it rounds to one.
        XCTAssertEqual(Tokens.image(width: 27, height: 28), 1)
        // Exact halves round away from zero, as text does: 375/750 is 0.5 and 1875/750 is 2.5.
        // Half to even would give 0 and 2.
        XCTAssertEqual(Tokens.image(width: 15, height: 25), 1)
        XCTAssertEqual(Tokens.image(width: 25, height: 75), 3)
    }

    func testImageDownscaleAtAndBeyondTheLongEdge() {
        // A square at the 1568 cap is 1568*1568/750. This does not pin `>` against `>=` in the
        // cap check: at the cap the scale is exactly 1.0, so both give 3278 and no input can
        // tell them apart. It does pin the cap itself (a cap of 1567 would give 3274).
        XCTAssertEqual(Tokens.image(width: 1568, height: 1568), 3278)
        // One pixel over the cap scales back to 1568: unscaled it would be 1569*1569/750 = 3282.
        XCTAssertEqual(Tokens.image(width: 1569, height: 1569), 3278)
        // Portrait and landscape of the same pixel count scale the same way.
        XCTAssertEqual(Tokens.image(width: 3000, height: 1000), 1093)
        XCTAssertEqual(Tokens.image(width: 1000, height: 3000), 1093)
    }

    func testTextCountsAndRounding() {
        // The floor of one: "" and "a" would round to zero without it.
        XCTAssertEqual(Tokens.text(""), 1)
        XCTAssertEqual(Tokens.text("a"), 1)
        XCTAssertEqual(Tokens.text("abc"), 1)
        // Five characters is 1.25, which rounds down: a ceiling would give two.
        XCTAssertEqual(Tokens.text("12345"), 1)
        // Six characters is 1.5 tokens, which rounds up to two.
        XCTAssertEqual(Tokens.text("123456"), 2)
        XCTAssertEqual(Tokens.text("1234567890ab"), 3)
        // Ten characters is 2.5 tokens: half away from zero gives three, where banker's
        // rounding (half to even) would give two. 1.5 alone cannot tell the two apart.
        XCTAssertEqual(Tokens.text("1234567890"), 3)
    }

    func testTextCountsGraphemes() {
        // "cafe" plus a combining acute is four graphemes (five scalars); both round to one.
        XCTAssertEqual(Tokens.text("cafe\u{301}"), 1)
        // Six "e" plus combining acute is six graphemes (1.5, so two) but twelve scalars
        // (three), so this one fails if the count ever moves off graphemes.
        let accented = String(repeating: "e\u{301}", count: 6)
        XCTAssertEqual(accented.count, 6, "each e plus combining acute is one grapheme")
        XCTAssertEqual(Tokens.text(accented), 2)

        // Eight family emoji (man, ZWJ, woman, ZWJ, girl) count as eight
        // graphemes even though each is several scalars joined by ZWJ.
        let family = ["\u{1F468}", "\u{200D}", "\u{1F469}", "\u{200D}", "\u{1F467}"]
            .joined()
        let eight = String(repeating: family, count: 8)
        XCTAssertEqual(eight.count, 8, "each family emoji is one grapheme")
        XCTAssertEqual(Tokens.text(eight), 2)
    }
}
