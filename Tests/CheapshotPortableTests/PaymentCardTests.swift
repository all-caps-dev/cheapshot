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
            // Slugged web page and non-HTML resource paths.
            "https://shop.example.com/product/wireless-mouse-\(aliVisa).html",
            "https://shop.example.com/products/\(mcLike)",
            "See https://shop.example.com/products/\(mcLike).",
            "GET /item/\(mcLike) HTTP/1.1",
            // Non-card IINs even outside URLs (item IDs, timestamps, snowflakes, all-zeros).
            "item \(ali100500)",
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
        // A `3...` ID outside a product URL path reads as a card (accepted cost: no IIN table).
        XCTAssertTrue(Validators.paymentCard("3256806123456787"))
        XCTAssertTrue(Validators.paymentCard("1000 0000 0000 0008"))  // grouped: Luhn only
        XCTAssertTrue(Validators.paymentCard("100000000000009"))      // UATP 15 digits
        XCTAssertTrue(Validators.paymentCard("4111 1111 1111 1111"))
        XCTAssertFalse(Validators.paymentCard("4111 1111 1111 1112"))
    }

    /// Review of CHE-809: a real card in a URL path is masked unless the segment right before it
    /// names a product-like resource or a web extension follows, before any `?` or `#`, with no
    /// card or payment cue in the host or path.
    func testRealCardsInNonProductURLPathsStillMask() {
        let visa = Self.assemble("411111" + Self.m + "1111111111")
        let mc = Self.assemble("555555" + Self.m + "5555554444")
        let lines: [(String, String)] = [
            ("https://pay.example.com/cards/lookup/\(visa)", "https://pay.example.com/cards/lookup/[CARD]"),
            ("https://api.example.com/v1/charge/\(visa)", "https://api.example.com/v1/charge/[CARD]"),
            ("https://checkout.stripe.com/pay/\(visa)", "https://checkout.stripe.com/pay/[CARD]"),
            ("https://x.example.com/card/number/\(visa)", "https://x.example.com/card/number/[CARD]"),
            ("https://x.example.com/u/\(visa)", "https://x.example.com/u/[CARD]"),
            ("Name: j.smith/\(mc)", "Name: j.smith/[CARD]"),
            ("https://x.example.com/login?next=/confirm/\(visa)", "https://x.example.com/login?next=/confirm/[CARD]"),
            ("https://x.example.com/a#/item/\(visa)", "https://x.example.com/a#/item/[CARD]"),
            ("docs/\(visa)", "docs/[CARD]"),
            // pre-push review: a relative path with no scheme, host or leading `/` is not a URL.
            ("notes: photos/\(visa)", "notes: photos/[CARD]"),
            ("item/\(visa)", "item/[CARD]"),
            ("receipts/\(visa).html", "receipts/[CARD].html"),
            ("https://shop.example.com/checkout/item/\(visa).html", "https://shop.example.com/checkout/item/[CARD].html"),
            // Claude bot review of #288: chat, media and post paths, non-web schemes, a card cue
            // before the URL, and a bare `<digits>.php` with no URL all mask.
            ("https://chat.example.com/messages/\(visa)", "https://chat.example.com/messages/[CARD]"),
            ("https://example.com/attachments/\(visa)", "https://example.com/attachments/[CARD]"),
            ("/posts/\(visa)", "/posts/[CARD]"),
            ("https://x.example.com/status/\(visa)", "https://x.example.com/status/[CARD]"),
            ("file:///tmp/item/\(visa)", "file:///tmp/item/[CARD]"),
            ("s3://bucket/item/\(visa)", "s3://bucket/item/[CARD]"),
            ("card number /item/\(visa)", "card number /item/[CARD]"),
            ("my card: https://example.com/item/\(visa)", "my card: https://example.com/item/[CARD]"),
            ("see \(visa).php", "see [CARD].php"),
            ("4000123456789017.html", "[CARD].html"),
            // Second review of #288: the extension branch also needs a shop product segment.
            ("https://chat.example.com/messages/\(visa).html", "https://chat.example.com/messages/[CARD].html"),
            ("https://example.com/attachments/\(visa).php", "https://example.com/attachments/[CARD].php"),
            ("/posts/\(visa).html", "/posts/[CARD].html"),
            ("/receipts/\(visa).html", "/receipts/[CARD].html"),
            ("https://shop.example.com/orders/\(visa).html", "https://shop.example.com/orders/[CARD].html"),
            ("https://example.com/order-\(visa).html", "https://example.com/order-[CARD].html"),
            ("example.com/\(visa).php", "example.com/[CARD].php"),
        ]
        for (input, want) in lines {
            XCTAssertEqual(Redactor().redact(input).text, want, input)
        }
    }

    /// Review of CHE-809: every Luhn-valid card main masked still masks, whatever its network
    /// prefix, and fullwidth or Arabic-Indic digits read as digits.
    func testUncommonPrefixesAndNonASCIIDigitsStillMask() {
        let numbers = [
            Self.assemble("970400" + Self.m + "0000000000"),            // Napas 16
            Self.assemble("220500" + Self.m + "0000000009"),            // 2205
            Self.assemble("100000" + Self.m + "000000009"),             // UATP 15
            Self.assemble("590000" + Self.m + "0000000000"),            // 59
            Self.assemble("700000" + Self.m + "0000000005"),            // 7 (fleet)
            Self.assemble("411111111" + Self.m + "111111118"),          // 18 digits starting 4
            "\u{FF14}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}\u{FF11}",
        ]
        for card in numbers {
            XCTAssertTrue(Validators.luhn(card), "fixture must be Luhn-valid: \(card)")
            XCTAssertEqual(Redactor().redact("pay \(card) now").text, "pay [CARD] now", card)
        }
    }

    /// Review of CHE-809: the URL check reads a bounded window, so a line of many cards joined
    /// by `/` costs linear time (four times the input takes about four times as long).
    func testManyCardsOnOneLineIsLinear() {
        let visa = "4111111111111111"
        func fastest(_ s: String) -> Double {
            var best = Double.infinity
            for _ in 0..<3 {
                let t0 = Date()
                _ = PaymentCard.ranges(in: s)
                best = min(best, Date().timeIntervalSince(t0))
            }
            return best
        }
        for sep in ["/", "|"] {
            let small = fastest("https://x.example.com/item/" + Array(repeating: visa, count: 500).joined(separator: sep))
            let large = fastest("https://x.example.com/item/" + Array(repeating: visa, count: 2_000).joined(separator: sep))
            XCTAssertLessThan(large / max(small, 1e-6), 8, "sep \(sep): 4x input time ratio")
        }
        // A token longer than the window is not read, so its digits mask (fails closed).
        let long = "https://x.example.com/" + String(repeating: "a", count: PaymentCard.maxLookBehind) + "/item/" + visa
        XCTAssertEqual(PaymentCard.ranges(in: long).count, 1)
    }
}
