// Swift. A field name with no colon, apart from its value (`RowRedaction.fields`): straight above it,
// as a sign-up form sets it, or far to its left on the same row, as a settings page does.
//
// The boxes are the ones two drawn screens gave. Secret-shaped values are made up and joined from
// two halves at runtime, as in RowRedactionTests.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionLabelsTests: XCTestCase {
    static let password = "Lantern" + "x7Kq2m"
    static let account = "0004829" + "17365"
    static let hex = "9f3b61c07ad24e58" + "b1c6f02e7d9a4835"
    static let token = GoldenTests.assemble("k7m2xq9d4hbn" + GoldenTests.joinMarker + "3wvz8rt5cy6p")

    /// A form: each field's name over its value, two columns.
    func form(_ fields: [(String, String)]) -> (lines: [String], boxes: [CGRect?]) {
        var lines: [String] = [], boxes: [CGRect?] = []
        for column in 0 ..< 2 {
            for (i, f) in fields.enumerated() where i % 2 == column {
                let x: CGFloat = column == 0 ? 120 : 740, y = 104 + CGFloat(i / 2) * 78
                lines += [f.0, f.1]
                boxes += [CGRect(x: x, y: y, width: CGFloat(f.0.count) * 7, height: 15),
                          CGRect(x: x + 12, y: y + 31, width: CGFloat(f.1.count) * 9, height: 19)]
            }
        }
        return (lines, boxes)
    }

    /// A settings page: a column of names, then a column of values, as the page is read.
    func settings(_ rows: [(String, String)]) -> (lines: [String], boxes: [CGRect?]) {
        func box(_ x: CGFloat, _ i: Int, _ s: String) -> CGRect {
            CGRect(x: x, y: 70 + CGFloat(i) * 36, width: CGFloat(s.count) * 7, height: 16)
        }
        return (rows.map(\.0) + rows.map(\.1),
                rows.enumerated().map { box(286, $0, $1.0) } + rows.enumerated().map { box(760, $0, $1.1) })
    }

    func read(_ page: (lines: [String], boxes: [CGRect?])) -> (plain: RowRedaction.Reading, crossed: RowRedaction.Reading) {
        RowRedaction.readings(page.lines.joined(separator: "\n"), boxes: page.boxes, with: Redactor())
    }

    /// The text hides exactly `values`, and a painter marks exactly their boxes.
    func assertHides(_ values: [String], _ page: (lines: [String], boxes: [CGRect?]), line: UInt = #line) {
        let out = read(page), printed = out.crossed.text.components(separatedBy: "\n")
        let slots = Set(values.map { page.lines.firstIndex(of: $0)! })
        for k in page.lines.indices {
            if slots.contains(k) { XCTAssertFalse(printed[k].contains(page.lines[k]), "shown: line \(k)", line: line) }
            else { XCTAssertEqual(printed[k], page.lines[k], line: line) }
        }
        XCTAssertEqual(out.crossed.report.total, values.count, line: line)
        XCTAssertEqual(out.plain.text, page.lines.joined(separator: "\n"), "decisions are taken on the page as before", line: line)
        XCTAssertEqual(RowRedaction.rowHits(page.lines, boxes: page.boxes, with: Redactor()), slots, line: line)
    }

    func testAValueUnderItsNameOnAFormIsHidden() {
        assertHides([Self.account, Self.password, Self.token],
                    form([("Full name", "Oskar Bellweather"), ("Account number", Self.account),
                          ("IBAN (optional)", ""), ("Portal password", Self.password),
                          ("API token", Self.token), ("Delivery notes", "Ring twice, leave at the side door"),
                          ("Order size", "250 cards, matte, 14 pt"), ("Preferred week", "January 11 to 15")]))
    }

    func testAValueFarRightOfItsNameOnASettingsPageIsHidden() {
        assertHides([Self.password, Self.hex],
                    settings([("Computer name", "harbor-studio"), ("Wi-Fi network", "Harbor Guest"),
                              ("Wi-Fi password", Self.password), ("Client secret", Self.hex),
                              ("Software version", "27.3.1 (26D5034a)"), ("Password last changed", "November 2, 2026"),
                              ("Two-step sign-in", "On")]))
        // The next row's name can look like a value itself: it stays, and its own value goes.
        assertHides([Self.password, Self.hex], settings([("Wi-Fi password", Self.password), ("iCloudKeyChain password", Self.hex)]))
    }

    /// The names the rules know, each over a value, with a note, a star or a colon after it.
    func testTheNamesTheRulesKnow() {
        for name in ["Password", "Confirm new password *", "Passphrase", "API key", "Access token (optional)", "Client Secret (required) *",
                     "Secret access key", "Credentials", "Password:"] {
            assertHides([Self.password], form([(name, Self.password)]))
        }
        for value in ["482913", "Tr0ub&4dor,3x", "Harbor!Lantern", "HarborLantern!", "qLanTernRiVer"] { assertHides([value], form([("Password", value)])) }
        // A value with a space in it goes whole: the text shows no more than a painted picture.
        let spaced = Self.password + " 3x!q"
        XCTAssertEqual(read(form([("Password", spaced)])).crossed.text, "Password\n[SECRET]")
        // A token already in the box stays, and the counts match the text.
        let both = read(form([("Password", Self.password + " oskar@bellweather.example")])).crossed
        XCTAssertEqual(both.text, "Password\n[SECRET] [EMAIL]")
        XCTAssertEqual(both.report.counts, ["SECRET": 1, "EMAIL": 1])
        // An account number printed in groups.
        assertHides(["0004 8291 7365"], form([("Account number", "0004 8291 7365")]))
    }

    /// A tall picture is read whole and again in bands, and one value can come back as two boxes, one
    /// loose around the other (the boxes are a real read's). Both are hidden, whichever reading holds a slip.
    func testAValueReadTwiceIsHiddenTwice() {
        let name = CGRect(x: 120, y: 594, width: 126, height: 20), beside = CGRect(x: 740, y: 594, width: 140, height: 25)
        let loose = CGRect(x: 119, y: 618.2, width: 396.7, height: 45), tight = CGRect(x: 130, y: 636, width: 380, height: 20)
        // The second reading of a value can hold a slip that no longer looks like one.
        for (first, second) in [(Self.hex, Self.hex), (Self.hex, "9f3b 61c07ad24e58"), ("9f3b 61c07ad24e58", Self.hex)] {
            let lines = ["Client secret", first, second, "Delivery notes"], boxes = [name, loose, tight, beside]
            let out = read((lines, boxes)).crossed
            XCTAssertEqual(out.text, "Client secret\n[SECRET]\n[SECRET]\nDelivery notes")
            XCTAssertEqual(out.report.counts, ["SECRET": 2])
            XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [1, 2])
        }
        // The first reading is a key the rules know by itself, so it is hidden before this step.
        let known = "AKIA" + "Q7ZX" + "M4TNP2WRKD6H", slip = known.prefix(7) + " " + known.dropFirst(7)
        XCTAssertEqual(read((["Client secret", known, String(slip)], [name, loose, tight])).crossed.text, "Client secret\n[AWS_KEY]\n[AWS_KEY]")
        // The line under the value is not the value, and neither is a box on the next page.
        let below = CGRect(x: 130, y: 666, width: 200, height: 20)
        XCTAssertEqual(read((["Client secret", Self.hex, "Shown only once"], [name, loose, below])).crossed.text,
                       "Client secret\n[SECRET]\nShown only once")
        XCTAssertEqual(read((["Client secret", Self.hex, "--- page 2 ---", "Harbor Print"], [name, loose, nil, tight])).crossed.text,
                       "Client secret\n[SECRET]\n--- page 2 ---\nHarbor Print")
    }

    func testHarmlessFormsStayReadable() {
        for (name, value) in [("Password", "Use at least 12 characters, with a number"), ("Password", "Your password was changed on 2026-12-01"),
                              ("Password", "2026-12-01"), ("Password", "Change..."), ("Password", "Authentication"), ("Password", "JavaScript"),
                              ("API key", "Created 3 days ago"), ("Access token", "Team plan"), ("Secret", "Oskar Bellweather"),
                              ("Account", "Oskar Bellweather"), ("Account number", "Ends in 7365"), ("Boarding pass", "QX48210077"),
                              ("Compass", "heading240deg"), ("Order number", "QX48210077"), ("Max tokens", "claude4096x")] {
            assertHides([], form([(name, value)]))
        }
        for value in ["On", "Never", "Change...", "Not set", "Last used today", "••••••••••"] {
            assertHides([], settings([("Wi-Fi password", value), ("API key", value), ("Account number", value), ("Language", value)]))
        }
    }

    /// A table: a column named by a key word, over ordinary cells.
    func testATableStaysReadable() {
        let rows = [["Name", "Token", "Created", "Password"], ["ci-deploy", "read-only", "2026-12-01", "expired"],
                    ["nightly", "read-write", "2026-11-14", "never set"], ["docs", "none", "2026-10-02", "2026-09-30"]]
        var lines: [String] = [], boxes: [CGRect?] = []
        for c in 0 ..< 4 { for r in 0 ..< 4 {
            lines.append(rows[r][c])
            boxes.append(CGRect(x: 40 + CGFloat(c) * 200, y: 40 + CGFloat(r) * 26, width: CGFloat(rows[r][c].count) * 8, height: 16))
        } }
        assertHides([], (lines, boxes))
    }

    /// A table set column by column, as a page of rows is read.
    func table(_ rows: [[String]], pitch: CGFloat = 26) -> (lines: [String], boxes: [CGRect?]) {
        var lines: [String] = [], boxes: [CGRect?] = []
        for c in rows[0].indices { for r in rows.indices where !rows[r][c].isEmpty {
            lines.append(rows[r][c])
            boxes.append(CGRect(x: 40 + CGFloat(c) * 200, y: 40 + CGFloat(r) * pitch, width: CGFloat(rows[r][c].count) * 8, height: 16))
        } }
        return (lines, boxes)
    }

    /// The heading stands only at the top of the page: every cell of its column goes, one that lost a digit in
    /// the reading, one after an empty cell and one after a word too.
    func testAColumnOfValuesUnderItsHeadingIsHidden() {
        let numbers = ["48215" + "90377", "61022" + "84519", "73390" + "1265", "2048" + "177", "90417" + "3386\u{0119}\u{0142}"]
        let routing = "4012" + "9385"
        assertHides(numbers + [routing], table([["Name", "Routing number", "Account number"], ["Ada", routing, numbers[0]],
            ["Ben", "none", numbers[1]], ["Cleo", "none", numbers[2]], ["Dario", "", ""], ["Edith", "", numbers[3]],
            ["Felix", "", "Pending"], ["Greta", "", numbers[4]]]))
        assertHides([Self.password, Self.hex, "Tr0ub4dor3x"], table([["Site", "Password"], ["Mail", Self.password], ["Shop", Self.hex],
                                                                    ["Chat", "never set"], ["Door", "Tr0ub4dor3x"]]))
        // A dash in an empty cell is a very low box: the column goes on under it.
        var dash = table([["Account number"], [numbers[0]], [numbers[1]], ["\u{2014}"], [numbers[2]]])
        dash.boxes[3] = CGRect(x: 40, y: 124, width: 8, height: 3)
        assertHides(Array(numbers[..<3]), dash)
        // A page read twice holds a second, looser box over a cell, with a slip in it: both go.
        var twice = table([["Password"], [Self.password], [Self.hex], ["Tr0ub4dor3x"]])
        let slip = "Tr0u b4dor3x"
        twice.lines.append(slip); twice.boxes.append(twice.boxes[3]!.insetBy(dx: -6, dy: -4))
        assertHides([Self.password, Self.hex, "Tr0ub4dor3x", slip], twice)
        // The same when the rules know the values by themselves, so the clean reading is hidden before this step.
        let known = ["M4TNP2WRKD6H", "B8VLC3XSJF5G", "H2WQY6RZTN7K"].map { "AKIA" + "Q7ZX" + $0 }
        var keys = table([["API key"]] + known.map { [$0] })
        let slipped = known[2].prefix(7) + " " + known[2].dropFirst(7)
        keys.lines.append(String(slipped)); keys.boxes.append(keys.boxes[3]!.insetBy(dx: -6, dy: -4))
        XCTAssertEqual(read(keys).crossed.text, "API key" + String(repeating: "\n[AWS_KEY]", count: 4))
    }

    /// A name the rules know under another one reads its own column, with its own token. Inside a list such a name
    /// is a cell and ends nothing, also right after the first value.
    func testANameUnderAnotherName() {
        let accounts = [["Account number"], ["48215" + "90377"], ["61022" + "84519"], ["Shipment"], ["482193"]]
        XCTAssertEqual(read(table([["Password"], [Self.password]] + accounts)).crossed.report.counts, ["SECRET": 1, "BANK_ACCT": 3])
        XCTAssertEqual(read(table([["Password"], [Self.password], [Self.hex]] + accounts)).crossed.report.counts,
                       ["SECRET": 2, "BANK_ACCT": 3])
        let values = [Self.password, Self.hex, "Tr0ub4dor3x"]
        for at in 2 ... 3 {
            var rows = ["Password"] + values
            rows.insert("No account", at: at)
            assertHides(values, table(rows.map { [$0] }))
        }
    }

    /// Harmless numbers in tables and forms: an invoice, an order list, a sheet of ledger accounts.
    func testHarmlessTablesStayReadable() {
        assertHides([], table([["Order number", "Date", "Quantity", "Tracking"], ["2026120418", "2026-12-04", "250", "940011189922"],
                               ["2026120533", "2026-12-05", "1200", "940011189937"], ["2026120761", "2026-12-07", "75", "940011189951"]]))
        assertHides([], table([["Account", "Description", "Debit", "Credit"], ["4000", "Sales", "", "128450.00"], ["5100", "Paper", "20418.50", ""],
                               ["6200", "Rent", "36000.00", ""], ["Total", "", "56418.50", "128450.00"]]))
        // A form: only the account number goes, not the numbers under the names after it.
        assertHides([Self.account], table([["Account number"], [Self.account], ["Invoice number"], ["2026120418"], ["Purchase order"], ["4500128834"]]))
        // The same when the page holds two readings of each place.
        let form = table([["Account manager"], ["Oskar Bellweather"], ["Tax ID"], ["920418" + "553"]])
        XCTAssertEqual(read((form.lines + form.lines, form.boxes + form.boxes)).crossed.report.total, 0)
        // A terminal's prompt over a listing: only the line right under it may be read as its value.
        let listing = ["7c1f9a2be04d web Up 2 hours", "e93b5d18fa67 db Up 2 hours", "41d8ac7f3b90 cache Up 3 days"]
        assertHides([listing[0]], table([["Password:"]] + listing.map { [$0] }))
        // Addresses under `Account` do not make a number beside them an account number.
        let people = table([["Account"], ["oskar@bellweather.example"], ["mara@bellweather.example"], ["4823901"]])
        XCTAssertEqual(read(people).crossed.text, "Account\n[EMAIL]\n[EMAIL]\n4823901")
    }

    /// A monospaced column of values has a ``` line before and after it: the text and the painter
    /// both read a name across it.
    func testAFenceBetweenTheColumns() {
        let page = settings([("Wi-Fi network", "Harbor Guest"), ("Wi-Fi password", Self.password), ("Client secret", Self.hex)])
        let lines = page.lines[..<3] + ["```"] + page.lines[3...] + ["```"], boxes = page.boxes[..<3] + [nil] + page.boxes[3...] + [nil]
        let out = RowRedaction.readings(lines.joined(separator: "\n"), boxes: Array(boxes), fences: [3, 7], with: Redactor())
        XCTAssertEqual(out.crossed.text.components(separatedBy: "\n").suffix(4), ["Harbor Guest", "[SECRET]", "[SECRET]", "```"])
        XCTAssertEqual(RowRedaction.rowHits(Array(lines), boxes: Array(boxes), fences: [3, 7], with: Redactor()), [5, 6])
    }

    /// Too far away, or on the next page of a PDF, a value is not the name's.
    func testReach() {
        let name = CGRect(x: 40, y: 40, width: 80, height: 16)
        func at(_ x: CGFloat, _ y: CGFloat) -> [CGRect?] { [name, CGRect(x: x, y: y, width: 120, height: 16)] }
        for boxes in [at(40, 120), at(300, 70), at(40 + 80 + 61 * 16, 40)] { assertHides([], (["Password", Self.password], boxes)) }
        assertHides([], (["Password", "--- page 2 ---", Self.password], [name, nil, CGRect(x: 40, y: 64, width: 120, height: 16)]))
    }
}
