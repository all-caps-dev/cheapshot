import XCTest
@testable import CheapshotPortable

final class TokensTests: XCTestCase {
    // Expected values come from Anthropic's reference resized_size (vision-coordinates docs) and
    // match the token columns of the docs' "Resolution and token cost" table. Standard tier first.
    func testImageTokensUseThePatchRule() {
        XCTAssertEqual(Tokens.image(width: 200, height: 200, tier: .standard), 64, "docs table: not resized")
        XCTAssertEqual(Tokens.image(width: 1000, height: 1000, tier: .standard), 1296, "docs table: 36 x 36 patches")
        XCTAssertEqual(Tokens.image(width: 1092, height: 1092, tier: .standard), 1521, "docs table: not resized")
        XCTAssertEqual(Tokens.image(width: 0, height: 0, tier: .standard), 0)
    }

    func testSquareAtTheEdgeLimitIsCappedByTokens() {
        // 1568x1568 fits the edge limit but is 56 x 56 = 3136 patches, so it shrinks to
        // 1092x1092 (39 x 39 = 1521). The old long-edge-only rule reported 3278.
        XCTAssertEqual(Tokens.resizedSize(width: 1568, height: 1568, maxEdge: 1568, maxTokens: 1568).width, 1092)
        XCTAssertEqual(Tokens.image(width: 1568, height: 1568, tier: .standard), 1521)
    }

    func testRetinaScreenshot() {
        // A 2880x1800 Retina capture shrinks to 1389x868: 50 x 31 = 1550. Old rule: 2049.
        let size = Tokens.resizedSize(width: 2880, height: 1800, maxEdge: 1568, maxTokens: 1568)
        XCTAssertEqual(size.width, 1389); XCTAssertEqual(size.height, 868)
        XCTAssertEqual(Tokens.image(width: 2880, height: 1800, tier: .standard), 1550)
    }

    func testDocsTableLargeImages() {
        XCTAssertEqual(Tokens.image(width: 1920, height: 1080, tier: .standard), 1560, "docs table: 1456x819")
        XCTAssertEqual(Tokens.image(width: 2000, height: 1500, tier: .standard), 1564, "docs table: 1,564 tokens")
        XCTAssertEqual(Tokens.image(width: 3840, height: 2160, tier: .standard), 1560, "docs table: 1456x819")
        // The docs' A4 scan: both sides under 1568, but 39 x 55 = 2145 patches, so 924x1307.
        let a4 = Tokens.resizedSize(width: 1075, height: 1520, maxEdge: 1568, maxTokens: 1568)
        XCTAssertEqual(a4.width, 924); XCTAssertEqual(a4.height, 1307)
    }

    func testDocsTableMismatchFollowsReferenceCode() {
        // The docs' "Resolution and token cost" table lists 2000x1500 as 1269x952, but the
        // reference resized_size code gives 1270x952 (both are 1,564 tokens). cheapshot follows
        // the reference code.
        let size = Tokens.resizedSize(width: 2000, height: 1500, maxEdge: 1568, maxTokens: 1568)
        XCTAssertEqual(size.width, 1270); XCTAssertEqual(size.height, 952)
    }

    func testTallImagesHitTheEdgeLimit() {
        // A phone screenshot: the 1568 px edge decides, 725x1568 is 26 x 56 = 1456.
        XCTAssertEqual(Tokens.image(width: 1170, height: 2532, tier: .standard), 1456)
        // A very tall strip: 105x1568 is 4 x 56 = 224.
        XCTAssertEqual(Tokens.image(width: 400, height: 6000, tier: .standard), 224)
        // Portrait and landscape of the same image cost the same.
        XCTAssertEqual(Tokens.image(width: 1000, height: 3000, tier: .standard), Tokens.image(width: 3000, height: 1000, tier: .standard))
        XCTAssertEqual(Tokens.image(width: 3000, height: 1000, tier: .standard), 1064)
    }

    // High-resolution tier (Claude 4.7 and later): 2576 px and 4784 tokens.
    func testHighTierDocsTable() {
        XCTAssertEqual(Tokens.image(width: 200, height: 200, tier: .high), 64)
        XCTAssertEqual(Tokens.image(width: 1000, height: 1000, tier: .high), 1296)
        XCTAssertEqual(Tokens.image(width: 1920, height: 1080, tier: .high), 2691, "docs table: not resized")
        XCTAssertEqual(Tokens.image(width: 2000, height: 1500, tier: .high), 3888, "docs table: not resized")
        XCTAssertEqual(Tokens.image(width: 3840, height: 2160, tier: .high), 4784, "docs table: 2576x1449")
        let uhd = Tokens.resizedSize(width: 3840, height: 2160, maxEdge: 2576, maxTokens: 4784)
        XCTAssertEqual(uhd.width, 2576); XCTAssertEqual(uhd.height, 1449)
    }

    func testHighTierSquareRetinaAndTall() {
        // 1568x1568 is 3136 patches, inside the 4784 budget: not resized. Old rule: 3278.
        XCTAssertEqual(Tokens.image(width: 1568, height: 1568, tier: .high), 3136)
        // 2880x1800 shrinks to 2420x1512: 87 x 54 = 4698. Old rule: 2049.
        XCTAssertEqual(Tokens.image(width: 2880, height: 1800, tier: .high), 4698)
        // A large square is capped by tokens: 1932x1932 is 69 x 69 = 4761.
        XCTAssertEqual(Tokens.image(width: 5000, height: 5000, tier: .high), 4761)
        // Tall: a phone screenshot fits as is (42 x 91 = 3822); a long strip hits the edge.
        XCTAssertEqual(Tokens.image(width: 1170, height: 2532, tier: .high), 3822)
        XCTAssertEqual(Tokens.image(width: 400, height: 6000, tier: .high), 644)
        XCTAssertEqual(Tokens.image(width: 1, height: 2577, tier: .high), 92)
    }

    func testTierFromEnvironment() {
        XCTAssertEqual(Tokens.Tier.from(environment: [:]), .high, "default: the tier of current models")
        XCTAssertEqual(Tokens.Tier.from(environment: ["CHEAPSHOT_IMAGE_TIER": "standard"]), .standard)
        XCTAssertEqual(Tokens.Tier.from(environment: ["CHEAPSHOT_IMAGE_TIER": "STANDARD"]), .standard)
        XCTAssertEqual(Tokens.Tier.from(environment: ["CHEAPSHOT_IMAGE_TIER": "high"]), .high)
        XCTAssertEqual(Tokens.Tier.from(environment: ["CHEAPSHOT_IMAGE_TIER": "bogus"]), .high)
    }

    func testTwoArgumentImageUsesProcessTier() {
        // The two-argument form (used by the CLI) reads the tier from this process's environment,
        // so a hardcoded tier would fail here: 1224x1584 is 2508 high, 1496 standard.
        let expected = Tokens.Tier.from(environment: ProcessInfo.processInfo.environment)
        XCTAssertEqual(Tokens.tier, expected)
        XCTAssertEqual(Tokens.image(width: 1224, height: 1584), expected == .high ? 2508 : 1496)
        XCTAssertEqual(Tokens.image(width: 1224, height: 1584, tier: .standard), 1496)
    }

    // A PDF page: the standard-tier image on every model, plus the page's extracted text.
    func testPDFPageIsStandardTierImagePlusText() {
        // A Letter page at 2x is 1496 at the standard tier, 2508 at the high one.
        XCTAssertEqual(Tokens.pdfPage(width: 1224, height: 1584, text: "12345678"), 1496 + 2)
        XCTAssertEqual(Tokens.pdfPage(width: 1224, height: 1584, text: nil), 1496, "no text layer adds nothing")
        XCTAssertEqual(Tokens.pdfPage(width: 1224, height: 1584, text: " \n"), 1496, "a blank layer adds nothing")
    }

    func testHugeSizesDoNotTrap() {
        XCTAssertEqual(Tokens.image(width: Int.max, height: 100, tier: .high), 92)
        XCTAssertEqual(Tokens.image(width: 100, height: Int.max, tier: .standard), 56)
        XCTAssertLessThanOrEqual(Tokens.image(width: Int.max, height: Int.max, tier: .high), 4784)
    }

    func testTextTokens() {
        XCTAssertEqual(Tokens.text(""), 1)
        XCTAssertEqual(Tokens.text("12345678"), 2)
        XCTAssertEqual(Tokens.text("123456789"), 2)
        XCTAssertEqual(Tokens.text("1234567890"), 3)
    }
}
