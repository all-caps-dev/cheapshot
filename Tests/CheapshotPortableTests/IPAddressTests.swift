// Swift. CHE-237 (Ryan, 2026-12-01: "a full ipv4 and ipv6 should be redacted"): every complete
// IPv4 and IPv6 address goes, public or private; a cut-off one stays; version strings stay.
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

    func testVersionStringsAreNotIPv4() {
        XCTAssertEqual(r("version 1.2.3.4"), "version 1.2.3.4")
        XCTAssertEqual(r("Version: 1.2.3.4"), "Version: 1.2.3.4")
        XCTAssertEqual(r("v1.2.3.4"), "v1.2.3.4")
        XCTAssertEqual(r("ver=4.0.2.1"), "ver=4.0.2.1")
        XCTAssertEqual(r("Windows 10.0.19041.1"), "Windows 10.0.19041.1", "19041 is no octet")
    }

    func testHostAndFieldWordsDoNotShieldAnAddress() {
        // build, release and firmware are host names and router fields too (bot review, PR #104).
        for s in ["ssh build 10.0.0.5", "Build: 10.20.30.40", "release=10.1.2.3", "Firmware 192.168.1.1"] {
            XCTAssertTrue(r(s).contains("[IPV4]"), s)
        }
        // A longer dotted run loses its first four parts: an OID or a 5-part version is a
        // false positive, and a leaked address would be worse.
        XCTAssertEqual(r("10.0.0.1.80.1"), "[IPV4].80.1")
        XCTAssertEqual(r("pkg 1.2.3.4.5"), "pkg [IPV4].5")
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
                  "x[1::2]", "arr[0::3]", "a::b", "A::B", "Face::Add", "dead::beef"] {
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

    func testEUI64IsNotIPv6() {
        // CHE-239 gap 5: eight colon-separated pairs of hex digits are an EUI-64 (a hardware id),
        // not an address. A real address has a group of three or four digits or a "::".
        for s in ["eui 02:1a:2b:ff:fe:3c:4d:5e", "guid 00:11:22:33:44:55:66:77", "id AA:BB:CC:FF:FE:DD:EE:FF"] {
            XCTAssertEqual(r(s), s, s)
        }
        XCTAssertEqual(r("a 2001:db8:1:2:3:4:5:6"), "a [IPV6]", "short groups are fine when one is long")
        XCTAssertEqual(r("a 1:2:3:4:5:6:7:8"), "a [IPV6]", "single-digit groups are not an EUI-64")
        XCTAssertEqual(r("a 2a:1b:3c:4d:5e:6f::1"), "a [IPV6]", "a :: makes it an address")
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
        XCTAssertFalse(Validators.ipv6("Face::Add"), "mixed case is code, not an address")
        XCTAssertFalse(Validators.ipv6("02:1a:2b:ff:fe:3c:4d:5e"), "eight two-digit pairs are an EUI-64")
        XCTAssertTrue(Validators.ipv6("02:1a:2b:ff:fe:3c:4d:5e0"), "one longer group makes it an address")
    }
}
