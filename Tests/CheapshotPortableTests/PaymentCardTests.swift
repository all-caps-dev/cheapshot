import XCTest
@testable import CheapshotPortable

/// CHE-809: payment card redaction validates card network IIN/length on top of Luhn and ignores
/// unspaced numeric resource IDs inside URL paths (such as AliExpress `/item/<digits>.html`),
/// without weakening detection of real payment cards.
final class PaymentCardTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    func testRealPaymentCardNetworksAreStillMasked() {
        let cards = [
            Self.assemble("411111" + Self.m + "1111119"),               // Visa 13
            Self.assemble("411111" + Self.m + "1111111111"),            // Visa 16
            Self.assemble("4111 1111" + Self.m + " 1111 1111"),         // Visa 16 spaced
            Self.assemble("4111-1111" + Self.m + "-1111-1111"),         // Visa 16 dashed
            Self.assemble("411111111" + Self.m + "1111111110"),         // Visa 19
            Self.assemble("510510" + Self.m + "5105105100"),            // Mastercard 51-55
            Self.assemble("222100" + Self.m + "0000000009"),            // Mastercard 2-series
            Self.assemble("378282" + Self.m + "246310005"),             // Amex 15
            Self.assemble("3782 822463" + Self.m + " 10005"),           // Amex 15 spaced
            Self.assemble("601111" + Self.m + "1111111117"),            // Discover 16
            Self.assemble("305693" + Self.m + "09025904"),              // Diners Club 14
            Self.assemble("353011" + Self.m + "1333300000"),            // JCB 16
            Self.assemble("620000" + Self.m + "0000000005"),            // UnionPay 62
            Self.assemble("810000" + Self.m + "0000000002"),            // UnionPay 81
            Self.assemble("501800" + Self.m + "0000000009"),            // Maestro 16
            Self.assemble("220000" + Self.m + "0000000004"),            // Mir 16
        ]
        for card in cards {
            let r = Redactor().redact("pay \(card) now")
            XCTAssertEqual(r.text, "pay [CARD] now", "real card should mask: \(card)")
            XCTAssertEqual(r.report.counts, ["CARD": 1], card)
        }
        // Invalid Luhn still stays untouched.
        XCTAssertEqual(Redactor().redact("pay 4111 1111 1111 1112 now").text, "pay 4111 1111 1111 1112 now")
    }

    func testURLPathProductIDsAndNonCardNumbersStayClear() {
        // Every number below passes Luhn on purpose, proving Luhn alone would have false-positived.
        let ali100500 = "1005006824910350"
        let ali325680 = "3256806123456787"
        let aliVisa = "4000123456789017"
        let mcLike = "5105105105105100"
        let epochMs = "1733875200003"
        let epochUs = "1733875200000005"
        let snowflake = "1847291038472910380"
        for n in [ali100500, ali325680, aliVisa, mcLike, epochMs, epochUs, snowflake] {
            XCTAssertTrue(Validators.luhn(n), "fixture must be Luhn-valid: \(n)")
        }

        let clearLines = [
            // AliExpress URLs with non-card IINs (`100500...`, `325680...`) and Visa-prefix IIN (`4000...`).
            "https://www.aliexpress.us/item/\(ali100500).html",
            "https://www.aliexpress.us/item/\(ali325680).html?spm=a2g0o.detail",
            "https://www.aliexpress.com/item/\(aliVisa).html",
            "aliexpress.us/item/\(aliVisa).html?gatewayAdapt=glo2usa",
            "/item/\(aliVisa).html",
            "\(aliVisa).html",
            // Slugged web page and non-HTML resource paths.
            "https://shop.example.com/product/wireless-mouse-\(aliVisa).html",
            "https://shop.example.com/products/\(mcLike)",
            "See https://shop.example.com/products/\(mcLike).",
            "GET /item/\(mcLike) HTTP/1.1",
            // Non-card IINs even outside URLs (item IDs, timestamps, snowflakes, all-zeros).
            "item \(ali100500)",
            "item \(ali325680)",
            "ts=\(epochMs) us=\(epochUs) id=\(snowflake)",
            "zeros 0000000000000000",
        ]
        for line in clearLines {
            let r = Redactor().redact(line)
            XCTAssertEqual(r.text, line, "should not mask as CARD: \(line)")
            XCTAssertNil(r.report.counts["CARD"], line)
        }
    }

    func testCardsInCardPathsQueryParamsAndWithFormatCharsStillMask() {
        let visa = Self.assemble("411111" + Self.m + "1111111111")
        let cases: [(String, String)] = [
            ("https://pay.example.com/cards/\(visa)", "https://pay.example.com/cards/[CARD]"),
            ("https://pay.example.com/api/v1/card/\(visa).html", "https://pay.example.com/api/v1/card/[CARD].html"),
            ("https://pay.example.com/checkout?card=\(visa)", "https://pay.example.com/checkout?card=[CARD]"),
            ("https://pay.example.com/checkout?n=\(visa)", "https://pay.example.com/checkout?n=[CARD]"),
            ("https://pay.example.com/checkout?page=\(visa).html", "https://pay.example.com/checkout?page=[CARD].html"),
            ("visa/\(visa)", "visa/[CARD]"),
            // Grouped card numbers are never skipped even beside punctuation.
            ("4111 1111 1111 1111", "[CARD]"),
            ("4111-1111-1111-1111", "[CARD]"),
            // CHE-625 format character beside a card number.
            ("card \(visa)\u{200B}X", "card [CARD]\u{200B}X"),
        ]
        for (input, want) in cases {
            XCTAssertEqual(Redactor().redact(input).text, want, input)
        }
    }

    func testLuhnRemainsPureChecksumWhilePaymentCardChecksIIN() {
        XCTAssertTrue(Validators.luhn("0000000000000000"))
        XCTAssertFalse(Validators.paymentCard("0000000000000000"))
        XCTAssertTrue(Validators.luhn("1005006824910350"))
        XCTAssertFalse(Validators.paymentCard("1005006824910350"))
        XCTAssertTrue(Validators.luhn("3256806123456787"))
        XCTAssertFalse(Validators.paymentCard("3256806123456787"))
        XCTAssertTrue(Validators.paymentCard("4111 1111 1111 1111"))
        XCTAssertFalse(Validators.paymentCard("4111 1111 1111 1112"))
    }
}
