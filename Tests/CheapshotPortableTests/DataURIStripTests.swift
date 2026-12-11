import XCTest
@testable import CheapshotPortable

/// CHE-809: inline `data:image/...;base64,...` URIs are stripped to `[IMAGE]` before redaction
/// and truncation so embedded image blobs cannot crowd out real text or trip `[TOKEN]` hits.
final class DataURIStripTests: XCTestCase {
    func testMarkdownHTMLAndBareBase64ImageURIsAreStripped() {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let svg = "PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjwvc3ZnPg=="
        let cases: [(String, String)] = [
            ("# Slide 1\n\n![Image](data:image/png;base64,\(png))\n\nReal text here.",
             "# Slide 1\n\n![Image]([IMAGE])\n\nReal text here."),
            ("<img alt=\"chart\" src=\"data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD==\">",
             "<img alt=\"chart\" src=\"[IMAGE]\">"),
            ("background: url('data:image/svg+xml;charset=utf-8;base64,\(svg)');",
             "background: url('[IMAGE]');"),
            ("DATA:IMAGE/WEBP;BASE64,UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAfQ",
             "[IMAGE]"),
            ("url-encoded data:image/png;base64,AAAA%2B%2F%3D%3D done",
             "url-encoded [IMAGE] done"),
        ]
        for (input, want) in cases {
            let out = DataURIStrip.stripBase64Images(input)
            XCTAssertEqual(out, want)
            XCTAssertFalse(out.lowercased().contains("data:image"), out)
        }
    }

    func testDocsPlaceholdersNonImageAndShortURIsStayIntact() {
        let untouched = [
            "",
            "plain text with no data URI",
            "Format: `![Image](data:image/png;base64,...)`",
            "Prefix only: data:image/png;base64,",
            "Too short: data:image/png;base64,ab",
            "Non-image data URI: data:text/plain;base64,SGVsbG8=",
            "Non-base64 SVG: data:image/svg+xml,<svg></svg>",
            "UTF-8 prose beside nothing: café Привет 🚀",
        ]
        for s in untouched {
            XCTAssertEqual(DataURIStrip.stripBase64Images(s), s, s)
        }
    }

    func testLargeMultiImageDumpStripsLinearlyWithZeroFalseRedactions() {
        // High-entropy mixed-case base64 (would trip TOKEN repeatedly if not stripped first).
        let chunk = String(repeating: "aB3dE6gH9jK2mN5pQ8sT1vW4yZ7bC0eF3hI6kL9nO2qR5tU8wX1z", count: 600)
        var doc = ""
        for i in 1...40 {
            doc += "## Slide \(i)\n![Image](data:image/png;base64,\(chunk)==)\nSlide \(i) visible text.\n\n"
        }
        // Over 1.2 MB of inline base64 images.
        XCTAssertGreaterThan(doc.utf8.count, 1_200_000)

        let t0 = Date()
        let stripped = DataURIStrip.stripBase64Images(doc)
        let elapsed = Date().timeIntervalSince(t0)
        XCTAssertLessThan(elapsed, 20.0) // loose bound, as in RedactorTests (slow Windows runners)
        XCTAssertFalse(stripped.contains("data:image"))
        XCTAssertTrue(stripped.contains("Slide 40 visible text."))
        XCTAssertLessThan(stripped.utf8.count, 4_000)

        let redacted = Redactor().redact(stripped)
        XCTAssertEqual(redacted.report.total, 0, "stripped placeholders must not trigger false redactions")
        XCTAssertTrue(redacted.text.contains("Slide 40 visible text."))
    }

    func testStrippingDoesNotHideRealSecretsElsewhereOnTheLine() {
        let secret = GoldenTests.assemble("hunter2" + GoldenTests.joinMarker + "xQ9z")
        let line = "![Image](data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB) password=\(secret)"
        let stripped = DataURIStrip.stripBase64Images(line)
        let redacted = Redactor().redact(stripped)
        XCTAssertEqual(redacted.text, "![Image]([IMAGE]) password=[SECRET]")
        XCTAssertEqual(redacted.report.counts, ["SECRET": 1])
    }
}
