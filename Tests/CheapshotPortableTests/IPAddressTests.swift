// Swift. CHE-237 (Ryan, 2026-12-01: "a full ipv4 and ipv6 should be redacted"): every complete
// IPv4 and IPv6 address goes, public or private; a cut-off one stays. CHE-244 drops the version
// shield and takes long dotted runs whole, OCR-spaced IPv6 and more two-group forms.
import XCTest
@testable import CheapshotPortable

final class IPAddressTests: XCTestCase {
    private func r(_ s: String) -> String { Redactor().redact(s).text }

    func testFullIPv4PublicAndPrivateIsRedacted() {
        for ip in ["10.10.1.20", "172.16.0.1", "192.168.1.10", "100.101.102.103", "8.8.8.8", "203.0.113.7"] {
            XCTAssertEqual(r("host \(ip) up"), "host [IPV4] up", ip)
        }
        XCTAssertEqual(r("ping 10.0.0.1."), "ping [IPV4].", "a sentence period after an address")
        XCTAssertEqual(r("http://10.0.0.5:8080/ui"), "http://[IPV4]:8080/ui")
    }

    func testTruncatedIPv4IsLeftAlone() {
        XCTAssertEqual(r("TrueNAS - 10.10.1...."), "TrueNAS - 10.10.1....")
        XCTAssertEqual(r("TrueNAS - 10.10.1…"), "TrueNAS - 10.10.1…")
        XCTAssertEqual(r("subnet 10.10.1"), "subnet 10.10.1")
    }

    func testVersionWordsDoNotShieldAnAddress() {
        // CHE-244 gap 1: "version" or "ver" before a dotted quad used to keep it, so a server
        // banner leaked its address. A four-part version string now redacts too (a false
        // positive, accepted: a leaked address costs more).
        XCTAssertEqual(r("Server version: 10.0.0.1"), "Server version: [IPV4]")
        XCTAssertEqual(r("version 1.2.3.4"), "version [IPV4]")
        XCTAssertEqual(r("Version: 1.2.3.4"), "Version: [IPV4]")
        XCTAssertEqual(r("ver=4.0.2.1"), "ver=[IPV4]")
        // The old shield moved the quad one part right, so main hid parts two to five of a
        // five-part run after the word; a run there goes whole, so nothing main hid shows now.
        XCTAssertEqual(r("version 255.127.50.3.115%en0"), "version [IPV4]%en0")
        XCTAssertEqual(r("Version: 3.5.122.4.5.1.240.7.5.6x"), "Version: [IPV4]x")
        // Not a quad: a glued "v" and a part over 255 still keep the string.
        XCTAssertEqual(r("v1.2.3.4"), "v1.2.3.4")
        XCTAssertEqual(r("Windows 10.0.19041.1"), "Windows 10.0.19041.1", "19041 is no octet")
    }

    func testHostAndFieldWordsDoNotShieldAnAddress() {
        // build, release and firmware are host names and router fields too (bot review, PR #104).
        for s in ["ssh build 10.0.0.5", "Build: 10.20.30.40", "release=10.1.2.3", "Firmware 192.168.1.1"] {
            XCTAssertTrue(r(s).contains("[IPV4]"), s)
        }
        // A five-part run loses its first four parts (address.port, or a 5-part version as a
        // false positive).
        XCTAssertEqual(r("pkg 1.2.3.4.5"), "pkg [IPV4].5")
    }

    func testLongDottedRunIsRedactedWhole() {
        // CHE-244 gap 2: a run of six or more dotted parts goes whole. Read four parts at a
        // time from its start, an address later in the run (an SNMP OID indexed by address)
        // was split across two quads and left partly in the clear.
        XCTAssertEqual(r("oid 1.3.6.1.4.1"), "oid [IPV4]")
        XCTAssertEqual(r("10.0.0.1.80.1"), "[IPV4]")
        XCTAssertEqual(r("ipAdEntAddr 1.3.6.1.2.1.4.20.1.1.192.168.1.10 up"), "ipAdEntAddr [IPV4] up")
        XCTAssertEqual(r("a.1.3.6.1.4.1.311.21.20"), "a.[IPV4]")
        XCTAssertEqual(r("x 999.1.2.3.4.5."), "x [IPV4].", "a sentence period stays outside")
        // netstat's address.port keeps its port.
        XCTAssertEqual(r("tcp4 10.0.0.5.443 ESTABLISHED"), "tcp4 [IPV4].443 ESTABLISHED")
        // A run with no complete quad in it is not an address, as before.
        XCTAssertEqual(r("ver 999.999.999.999.999.999"), "ver 999.999.999.999.999.999")
        XCTAssertEqual(r("v1.2.3.4.5.6.7"), "v1.[IPV4].6.7", "a glued v: the run is read as before")
    }

    func testIPv4WithDottedPortIsRedacted() {
        // netstat and tcpdump print address.port (pre-push review finding 1).
        XCTAssertEqual(r("tcp4 0 0 192.168.1.10.51234 17.253.144.10.443 ESTABLISHED"),
                       "tcp4 0 0 [IPV4].51234 [IPV4].443 ESTABLISHED")
        XCTAssertEqual(r("IP 10.0.0.5.51820 > 203.0.113.7.443:"), "IP [IPV4].51820 > [IPV4].443:")
    }

    func testFlagsAndLabelsAreNotVersionWords() {
        // A "-v" verbose flag, "fw" or "rev" must not shield an address (pre-push review finding 2).
        for s in ["nc -v 10.0.0.5 443", "curl -v 10.0.0.1", "fw: 10.0.0.1", "fw 192.168.1.1", "rev 8.8.8.8",
                  "Server build 10.0.0.1"] {
            XCTAssertTrue(r(s).contains("[IPV4]"), s)
        }
    }

    func testFullIPv6IsRedacted() {
        XCTAssertEqual(r("addr 2001:0db8:85a3:0000:0000:8a2e:0370:7334 up"), "addr [IPV6] up")
        XCTAssertEqual(r("addr 2001:DB8:85A3:0:0:8A2E:370:7334"), "addr [IPV6]")
        XCTAssertEqual(Redactor().redact("a 2001:db8:1:2:3:4:5:6").report.counts["IPV6"], 1)
    }

    func testCompressedIPv6IsRedacted() {
        XCTAssertEqual(r("gw fe80::1"), "gw [IPV6]")
        XCTAssertEqual(r("net 2001:db8::/32"), "net [IPV6]/32")
        XCTAssertEqual(r("tailnet fd7a:115c:a1e0::1234:abcd ok"), "tailnet [IPV6] ok")
        XCTAssertEqual(r("ll fe80::1c2b:3d4e:5f60:7182%en0"), "ll [IPV6]%en0")
        XCTAssertEqual(r("peer [2001:db8::42]:51820"), "peer [[IPV6]]:51820")
        XCTAssertEqual(r("route 2001:db8::"), "route [IPV6]")
        XCTAssertEqual(r("dns ::ffff:abcd"), "dns [IPV6]")
        XCTAssertEqual(r("addr:fe80::1"), "addr:[IPV6]")
    }

    func testIPv6WithPortOrTrailingColonIsRedacted() {
        XCTAssertEqual(r("tcp6 0 0 2001:db8:1::5.443 2001:db8:2::9.51234 ESTABLISHED"),
                       "tcp6 0 0 [IPV6].443 [IPV6].51234 ESTABLISHED")
        XCTAssertEqual(r("IP6 2001:db8::1.443 > fe80::1c2b:3d4e:5f60:7182.51234: Flags"),
                       "IP6 [IPV6].443 > [IPV6].51234: Flags")
        XCTAssertEqual(r("from 2001:db8::1: Connection closed"), "from [IPV6]: Connection closed")
        XCTAssertEqual(r("addr 2001:db8:85a3:0:0:8a2e:370:7334:"), "addr [IPV6]:")
        XCTAssertEqual(r("ping ::ffff:10.0.0.1.443"), "ping [IPV6].443")
        // A sentence period or more dotted parts after the port (second bot review, PR #104).
        XCTAssertEqual(r("Accepted connection from 2001:db8::1.51234."), "Accepted connection from [IPV6].51234.")
        XCTAssertEqual(r("Connected to fe80::1c2b:3d4e:5f60:7182.443."), "Connected to [IPV6].443.")
        XCTAssertEqual(r("sshd: from 2001:db8:85a3::8a2e:370:7334.22."), "sshd: from [IPV6].22.")
        XCTAssertEqual(r("peer 2001:db8::1.443.5"), "peer [IPV6].443.5")
        XCTAssertEqual(r("t 12:34:56.789."), "t 12:34:56.789.")
    }

    func testMixedCaseLongIPv6IsRedacted() {
        // Vision reads small c as C; only the two-group form gets the case guard.
        XCTAssertEqual(r("ll fe80::1C2b:3d4e:5f60:7182"), "ll [IPV6]")
        XCTAssertEqual(r("a 2001:0DB8:85a3::8a2e:370:7334"), "a [IPV6]")
    }

    func testV4MappedIPv6IsRedactedWhole() {
        let (text, report) = Redactor().redact("from ::ffff:192.168.1.10 and 64:ff9b::203.0.113.7")
        XCTAssertEqual(text, "from [IPV6] and [IPV6]")
        XCTAssertEqual(report.counts["IPV6"], 2)
        XCTAssertNil(report.counts["IPV4"], "the v4 tail is part of the IPv6 address")
        XCTAssertEqual(r("x 0:0:0:0:0:ffff:10.1.2.3"), "x [IPV6]")
    }

    func testIPv6LookalikesAreLeftAlone() {
        for s in ["uptime 12:34:56", "at 10:30", "12:34:56.789", "mac aa:bb:cc:dd:ee:ff",
                  "a[::2]", "a[::-1]", "loopback ::1", "any ::", "std::vector", "Foo::Bar",
                  "A::foo()", "1:2:3:4:5:6:7", "1::2::3", "2001:db8:::1",
                  "12345::1", "fe80::1:2:3:4:5:6:7:8",
                  "x[1::2]", "arr[0::3]", "a::b", "A::B", "Face::Add", "Dead::Beef", "abc::de"] {
            XCTAssertEqual(r(s), s, s)
        }
    }

    func testIPv6GluedToALabelIsRedacted() {
        // CHE-239 gap 3: a label glued to the address with a colon, where the label ends in a
        // hex digit or letter (IPv6, src, Source), used to hide the address.
        XCTAssertEqual(r("IPv6:2001:db8::1"), "IPv6:[IPV6]")
        XCTAssertEqual(r("ipv6:fe80::1c2b:3d4e:5f60:7182%en0"), "ipv6:[IPV6]%en0")
        XCTAssertEqual(r("src:2001:db8:85a3::8a2e:370:7334 dst:fe80::1"), "src:[IPV6] dst:[IPV6]")
        XCTAssertEqual(r("Source:2001:0db8:85a3:0000:0000:8a2e:0370:7334"), "Source:[IPV6]")
        XCTAssertEqual(r("inet6:::ffff:192.168.1.10"), "inet6:[IPV6]")
        XCTAssertEqual(r("Interface:fd7a:115c:a1e0::1234:abcd ok"), "Interface:[IPV6] ok")
    }

    func testGluedLabelKeepsTheRunGuards() {
        // The label route needs a letter outside a-f in the word before the colon, so a run of
        // nine hex groups still never redacts from its second group, and lookalikes stay.
        for s in ["1:2:3:4:5:6:7:8:9", "ff:1:2:3:4:5:6:7:8", "abc:1:2:3:4:5:6:7:8",
                  "time:12:34:56", "mac:aa:bb:cc:dd:ee:ff", "items:a::2", "Source::1",
                  "case:Face::Add", "std::vector"] {
            XCTAssertEqual(r(s), s, s)
        }
    }

    func testEUI64StillRedacts() {
        // CHE-239 gap 5, kept as a false positive on purpose: an EUI-64 has the shape of an
        // address, and a modified EUI-64 (ff:fe in the middle) carries the device MAC, so
        // exempting it would leak. An explicit label must not change that either.
        XCTAssertEqual(r("eui 02:1a:2b:ff:fe:3c:4d:5e"), "eui [IPV6]")
        XCTAssertEqual(r("IPv6:2a:1b:3c:4d:5e:6f:7a:8b"), "IPv6:[IPV6]")
        XCTAssertEqual(r("a 2001:db8:1:2:3:4:5:6"), "a [IPV6]", "short groups are fine when one is long")
        XCTAssertEqual(r("a 1:2:3:4:5:6:7:8"), "a [IPV6]", "single-digit groups are not an EUI-64")
        XCTAssertEqual(r("a 2a:1b:3c:4d:5e:6f::1"), "a [IPV6]", "a :: makes it an address")
    }

    func testTwoGroupShortFormsThatAreAddresses() {
        // CHE-244 gap 4: two hex words of three or more characters in one letter case
        // (dead::beef) and a mixed-case form with a digit and a long group (OCR reads small c
        // as C: fe80::1C2b) are redacted. A slice (1::2), short code paths (a::b) and mixed
        // case with no digit (Face::Add) stay, as before.
        XCTAssertEqual(r("addr dead::beef up"), "addr [IPV6] up")
        XCTAssertEqual(r("addr DEAD::BEEF"), "addr [IPV6]")
        XCTAssertEqual(r("gw fe80::1C2b"), "gw [IPV6]")
        XCTAssertEqual(r("gw Fe80::1"), "gw [IPV6]")
        for s in ["x[1::2]", "1::2", "a::b", "Face::Add", "Dead::Beef", "abc::de", "fe::1"] {
            XCTAssertEqual(r(s), s, s)
        }
    }

    func testIPv6ReadWithSpacesIsRedacted() {
        // CHE-244 gap 3: OCR reads a space beside a colon. One space either side of a colon is
        // taken; the address must still parse once the spaces are gone.
        XCTAssertEqual(r("addr 2001:db8: 85a3::1"), "addr [IPV6]")
        XCTAssertEqual(r("gw fe80 :: 1c2b:3d4e:5f60:7182%en0"), "gw [IPV6]%en0")
        XCTAssertEqual(r("inet6 addr: fe80 :: 1 Scope:Link"), "inet6 addr: [IPV6] Scope:Link")
        XCTAssertEqual(r("a 2001 : db8 : 85a3 : 0 : 0 : 8a2e : 370 : 7334"), "a [IPV6]")
        XCTAssertEqual(r("from ::ffff: 192.168.1.10"), "from [IPV6]")
        XCTAssertEqual(r("from fe80 :: 1: closed"), "from [IPV6]: closed")
        // A neighbour group that pushes the joined form past eight groups, or adds a second
        // "::", no longer leaves the address in the clear: the whole match goes.
        XCTAssertEqual(r("addr 2001:db8:85a3:0:0:8a2e:370: 7334 : 443"), "addr [IPV6]")
        XCTAssertEqual(r("addr 2001:db8: 85a3::1 : 1 : 2 : 3 : 4"), "addr [IPV6]")
        XCTAssertEqual(r("10:42:17 : 2001:db8:0:1: 85a3::1"), "[IPV6]")
        XCTAssertEqual(r("src :: 2001:db8: 85a3::1"), "src [IPV6]")
        // Spaced lookalikes still parse as nothing.
        for s in ["x ? 1 : 2", "uptime 12 : 34 : 56", "a[1 :: 2]", "std :: vector", "Foo :: Bar",
                  "a :: b", "x :: Int", "loopback :: 1", "case 0x1 : break", "dead :: Beef",
                  "1 : 2 : 3 : 4 : 5 : 6 : 7 : 8 : 9", "a :: makes it", "cafe :: menu", "Base:: cafe"] {
            XCTAssertEqual(r(s), s, s)
        }
    }

    func testSpacedIPv4BesideIPv6KeepsEveryOctetHidden() {
        // CHE-724: the spaced IPV6 rule runs first and could start on the last octet of a
        // spaced-digit IPv4 ("1 : fe80::1") or end on the first, leaving three octets in the
        // clear. The quad now goes with the address as one IPV6 token.
        for (input, want) in [
            ("10 0 0 1 : fe80::1", "[IPV6]"),
            ("192 168 1 20 : 2001:db8::1", "[IPV6]"),
            ("fe80::1 : 10 0 0 1", "[IPV6]"),
            ("10 0 0 1:fe80::1", "[IPV6]"),
            ("10 0 0 1 : 2001:db8: 85a3::1", "[IPV6]"),
            ("10 0 0 1 : fe80::1 : 10 0 0 2", "[IPV6]"),
            ("gw 10 0 0 1 : fe80::1 dev eth0", "gw [IPV6] dev eth0"),
            // Vision also reads the dots as middle dots.
            ("10\u{B7}0\u{B7}0\u{B7}1 : fe80::1", "[IPV6]"),
            ("fe80::1 : 10\u{B7}0\u{B7}0\u{B7}1", "[IPV6]"),
            // Accepted cost: numbers that read as a quad beside the address's own colon go too.
            ("x 2001:db8::1 100 200 50 ms", "x [IPV6] ms"),
            ("fe80::1 10 0 0 2", "[IPV6]"),
        ] {
            XCTAssertEqual(r(input), want, input)
        }
        // Unchanged: a dotted quad never shares a token with the spaced rule, and a spaced quad
        // beside a colon with no address next to it stays an IPV4.
        for (input, want) in [
            ("10.0.0.1 : fe80::1", "[IPV4] : [IPV6]"),
            ("from ::ffff:192.168.1.10", "from [IPV6]"),
            ("2001:db8: 85a3::1", "[IPV6]"),
            ("eth0: 2001:db8: 85a3::1", "eth0: [IPV6]"),
            ("10 0 0 1 : note", "[IPV4] : note"),
            ("10 0 0 1 :: 5", "[IPV4] :: 5"),
            ("1 : 2 : 3 : 4 : 5 : 6 : 7 : 8 : 9", "1 : 2 : 3 : 4 : 5 : 6 : 7 : 8 : 9"),
            ("1:2:3: 4 : 5 : 6 : 7 : 8 : 9 : 10 : 11", "1:2:3: 4 : 5 : 6 : 7 : 8 : 9 : 10 : 11"),
        ] {
            XCTAssertEqual(r(input), want, input)
        }
    }

    func testSpacedIPv4AtASentencePeriodOrAfterADotIsRedacted() {
        // CHE-727: the spaced-digit quad refused a dot on either side, so a quad that ended a
        // sentence or followed a dot stayed in the clear, on its own and beside an IPv6.
        for (input, want) in [
            ("10 0 0 1.", "[IPV4]."),
            ("ip 10 0 0 1. next", "ip [IPV4]. next"),
            ("peer 192 168 1 20.", "peer [IPV4]."),
            ("10\u{B7}0\u{B7}0\u{B7}1.", "[IPV4]."),
            (".10 0 0 1", ".[IPV4]"),
            ("...10 0 0 1", "...[IPV4]"),
            ("x.10 0 0 1 up", "x.[IPV4] up"),
            ("fe80::1 : 10 0 0 1.", "[IPV6]."),
            (".10 0 0 1 : fe80::1", ".[IPV6]"),
        ] {
            XCTAssertEqual(r(input), want, input.debugDescription)
        }
    }

    func testSpacedIPv4WithNoBreakSpacesIsRedacted() {
        // CHE-727: a no-break space (U+00A0) or a narrow one (U+202F) between the octets was no
        // separator, so the quad stayed in the clear.
        for sep in ["\u{A0}", "\u{202F}"] {
            let quad = ["10", "0", "0", "1"].joined(separator: sep)
            for (input, want) in [
                ("host \(quad) up", "host [IPV4] up"),
                ("\(quad).", "[IPV4]."),
                ("\(quad) : fe80::1", "[IPV6]"),
                ("fe80::1 : \(quad)", "[IPV6]"),
            ] {
                XCTAssertEqual(r(input), want, input.debugDescription)
            }
            // The first-octet-0 refusal holds for these separators too.
            let view = ["0", "0", "24", "24"].joined(separator: sep)
            XCTAssertEqual(r("viewBox=\"\(view)\""), "viewBox=\"\(view)\"", sep.debugDescription)
        }
    }

    func testSpacedIPv4DotEdgesStillRefuseDottedNumbers() {
        // CHE-727 keeps the dot edges for a digit on the far side: a dot with a digit before
        // it, or after the quad, makes the run a dotted number, not a spaced quad.
        // `10 0 0 1.5` left this list in CHE-856: a dotted tail after a spaced quad is a port
        // now (`[IPV4].5`), pinned in SpacedQuadDifferentialTests.
        for s in ["1.10 0 0 1", "2.10 20 30 40", "10 0 0 1.2.3", "0.10 20 30 40",
                  "1.5 2.5 3.5 4.5", "10 0 0 1000.", "300 102 55 50.", "1 2 3 4.", "v 1 2 3 4.",
                  "version 1 2 3 4.", "page 3 of 4.", "viewBox=\"0 0 24 24\".", "margin: 0 16 24 16.",
                  "in 2024 we had 10 rooms."] {
            XCTAssertEqual(r(s), s, s)
        }
        // A dot before a run of five numbers: the quad is still read from the second number,
        // as before, so the last four stay hidden (a reading from the first would show the fifth).
        XCTAssertEqual(r(".10 20 30 40 50"), ".10 [IPV4]")
        // A no-break space before a spaced run: the run is still read as before.
        XCTAssertEqual(r("1\u{A0}10 20 30 40"), "1\u{A0}[IPV4]")
        // And when that run ends a sentence, all four octets after the no-break space go: the
        // dot-edge rule reads it before the no-break space can join a fifth number (Neon, #CHE-727).
        for sep in ["\u{A0}", "\u{202F}"] {
            XCTAssertEqual(r("1\(sep)192 168 1 20."), "1\(sep)[IPV4].", sep.debugDescription)
            XCTAssertEqual(r("1\(sep)10 20 30 40."), "1\(sep)[IPV4].", sep.debugDescription)
            // The mirror, an accepted cost: no-break spaces first, then more spaced numbers and a
            // period. The dot-edge rule takes the last four, so the leading octets show (Fable
            // review); pinned so the next reorder is a visible decision.
            XCTAssertEqual(r("192\(sep)168 1 20 5."), "192\(sep)[IPV4].", sep.debugDescription)
            XCTAssertEqual(r("10\(sep)0\(sep)0\(sep)12 3 4 5."), "10\(sep)0\(sep)0\(sep)[IPV4].", sep.debugDescription)
            // Also an accepted cost: a run of five with no-break spaces in every gap reads from the
            // left, so the last number shows, as main's rule does to an all-space run
            // (`1 192 168 1 20` prints `[IPV4] 20`). Main showed these lines whole (bot review).
            XCTAssertEqual(r("1\(sep)192\(sep)168\(sep)1\(sep)20"), "[IPV4]\(sep)20", sep.debugDescription)
            XCTAssertEqual(r("1\(sep)192\(sep)168\(sep)1\(sep)20."), "[IPV4]\(sep)20.", sep.debugDescription)
            XCTAssertEqual(r("1 192\(sep)168\(sep)1\(sep)20"), "[IPV4]\(sep)20", sep.debugDescription)
        }
    }

    /// CHE-724: the spaced IPV6 rule's late hits only add. The same builtins with that one
    /// `lateMatcher` stripped redact as before the fix; on seeded lines that mix spaced quads,
    /// dotted quads, IPv6 forms and colons, the full output must be the stripped output with
    /// some stretches turned into tokens, so nothing the stripped run hid shows. Inputs hold no
    /// `[` or `]`, so a literal piece can never line up with a token of the stripped output.
    func testSpacedQuadLateHitsNeverShowWhatTheyHid() throws {
        let stripped = Rule.builtin.map {
            $0.name != "IPV6" ? $0 :
            Rule(name: $0.name, pattern: $0.pattern, options: $0.options, validator: $0.validator,
                 retryShorter: $0.retryShorter, replacesCaptureGroup: $0.replacesCaptureGroup,
                 matcher: $0.matcher, rescansValues: $0.rescansValues,
                 absorbsPlaceholder: $0.absorbsPlaceholder, cueRules: $0.cueRules)
        }
        let full = Redactor(), plain = Redactor(rules: stripped)
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let frags = ["10 0 0 1", "192 168 1 20", "172 16 0 5", "1 2 3 4", "0 0 24 24", "100 102 55 50",
                     "fe80::1", "2001:db8::1", "2001:db8: 85a3::1", "fe80 :: 1", "::ffff:192.168.1.10",
                     "10.0.0.1", "10\u{B7}0\u{B7}0\u{B7}1", "(415) 555-0132", "1", "20", "100", "255", "5", "443", "12:34:56", "dead", "note",
                     " : ", " :: ", ":", "::", " ", " ", ", ", "."]
        var state: UInt64 = 0x724
        func next(_ n: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(n))
        }
        var widened = 0
        for i in 0..<2000 {
            var s = ""
            for _ in 0..<(2 + next(8)) { s += frags[next(frags.count)] }
            let a = plain.redact(s).text, b = full.redact(s).text
            if a == b { continue }
            widened += 1
            let ns = b as NSString
            var pattern = "^", last = 0
            for t in token.matches(in: b, range: NSRange(location: 0, length: ns.length)) {
                pattern += NSRegularExpression.escapedPattern(for: ns.substring(with: NSRange(location: last, length: t.range.location - last))) + "(.+?)"
                last = NSMaxRange(t.range)
            }
            pattern += NSRegularExpression.escapedPattern(for: ns.substring(from: last)) + "$"
            let re = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
            if re.firstMatch(in: a, range: NSRange(location: 0, length: (a as NSString).length)) == nil {
                XCTFail("case \(i): the full output shows text the stripped run hid\n in:    \(s.debugDescription)\n plain: \(a.debugDescription)\n full:  \(b.debugDescription)")
                return
            }
        }
        print("spaced quad late hits: \(widened) of 2000 lines widened")
        XCTAssertGreaterThan(widened, 50, "too few lines where the late hits changed anything")
    }

    func testIPv6StaysOnOneLine() {
        XCTAssertEqual(r("fe80::\n1"), "fe80::\n1".replacingOccurrences(of: "fe80::", with: "[IPV6]"))
        XCTAssertEqual(r("2001:db8:\n:1"), "2001:db8:\n:1")
    }

    func testValidatorIPv6() {
        XCTAssertTrue(Validators.ipv6("::ffff:1.2.3.4"))
        XCTAssertTrue(Validators.ipv6("1:2:3:4:5:6:7:8"))
        XCTAssertTrue(Validators.ipv6("1::"))
        XCTAssertTrue(Validators.ipv6("::1:2"))
        XCTAssertFalse(Validators.ipv6("::1"), "a lone group after :: is too short to tell from a slice")
        XCTAssertFalse(Validators.ipv6("::"))
        XCTAssertFalse(Validators.ipv6("1:2:3:4:5:6:7:8:9"))
        XCTAssertFalse(Validators.ipv6("1:2:3:4:5:6:7::8"))
        XCTAssertFalse(Validators.ipv6("::ffff:256.1.1.1"))
        XCTAssertFalse(Validators.ipv6("1:2:3:4:5:6:7:1.2.3.4"))
        XCTAssertFalse(Validators.ipv6("12:34:56"))
        XCTAssertTrue(Validators.ipv6("fe80::1"))
        XCTAssertTrue(Validators.ipv6("2001::db8"))
        XCTAssertFalse(Validators.ipv6("1::2"), "two short groups read as a slice")
        XCTAssertFalse(Validators.ipv6("Face::Add"), "mixed case with no digit is code, not an address")
        XCTAssertTrue(Validators.ipv6("dead::beef"), "two long single-case hex words (CHE-244)")
        XCTAssertTrue(Validators.ipv6("fe80::1C2b"), "OCR's C for c (CHE-244)")
        XCTAssertFalse(Validators.ipv6("abc::de"), "no digit needs both groups long")
        XCTAssertTrue(Validators.ipv6("02:1a:2b:ff:fe:3c:4d:5e"), "an EUI-64 is redacted: it can carry a MAC")
    }
}
