import XCTest
@testable import CheapshotPortable

/// Pins the edges of the token estimate: non-positive and tiny sizes, partial
/// patches, the edge and token limits of the downscale, and grapheme counting for
/// text. Guard rails so a later refactor cannot quietly charge more or less.
final class TokensEdgeTests: XCTestCase {
    func testImageNonPositiveAndTinySizes() {
        // Any non-positive dimension means no image tokens at all.
        XCTAssertEqual(Tokens.image(width: -5, height: 10, tier: .standard), 0)
        XCTAssertEqual(Tokens.image(width: 10, height: 0, tier: .standard), 0)
        // Either axis, and both at once.
        XCTAssertEqual(Tokens.image(width: 0, height: 10, tier: .standard), 0)
        XCTAssertEqual(Tokens.image(width: 10, height: -5, tier: .standard), 0)
        XCTAssertEqual(Tokens.image(width: -100, height: -100, tier: .standard), 0)
        // A partial patch costs a whole token: 1x1 is one patch, 28x28 is one, 29x28 is two.
        XCTAssertEqual(Tokens.image(width: 1, height: 1, tier: .standard), 1)
        XCTAssertEqual(Tokens.image(width: 28, height: 28, tier: .standard), 1)
        XCTAssertEqual(Tokens.image(width: 29, height: 28, tier: .standard), 2)
        XCTAssertEqual(Tokens.image(width: 750, height: 1, tier: .standard), 27)
    }

    func testImageDownscaleAtAndBeyondTheLimits() {
        // 1092x1092 is 39 x 39 = 1521 patches, under 1568: not resized. 1093 needs 40 x 40 = 1600,
        // over the token limit, so it shrinks back to 1092. This pins the token limit.
        XCTAssertEqual(Tokens.image(width: 1092, height: 1092, tier: .standard), 1521)
        XCTAssertEqual(Tokens.image(width: 1093, height: 1093, tier: .standard), 1521)
        // 3136x1568 is exactly 2:1 and lands on 1568x784, 56 x 28 = 1568: both limits at once.
        XCTAssertEqual(Tokens.image(width: 3136, height: 1568, tier: .standard), 1568)
        // A 1x1568 strip fits (1 x 56 patches, 1568 px padded edge); 1x1569 pads to 1596 px and shrinks.
        XCTAssertEqual(Tokens.image(width: 1, height: 1568, tier: .standard), 56)
        XCTAssertEqual(Tokens.image(width: 1, height: 1569, tier: .standard), 56)
        // No size ever costs more than the standard tier's 1568 tokens.
        for (w, h) in [(5000, 5000), (8000, 100), (100, 8000), (4032, 3024), (6016, 3384)] {
            XCTAssertLessThanOrEqual(Tokens.image(width: w, height: h, tier: .standard), Tokens.Tier.standard.maxTokens, "\(w)x\(h)")
        }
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
