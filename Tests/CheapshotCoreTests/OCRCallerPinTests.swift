// Swift. Pins every OCR caller (CHE-133, plan 2 test 6, Neon N1-5): Vision requests and the
// request handler are built only in OCR.swift, and every `OCR.recognize*` call outside it is one
// of the call sites in plan section 0's table, banded or unbanded as that table says. A new
// caller, or a caller that changes its banding, fails here until the table is updated on purpose.
// Comment lines are skipped. Pure: reads the source tree, no Vision.
import XCTest

final class OCRCallerPinTests: XCTestCase {
    /// The package's Sources folder, found from this file's own path.
    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
    }

    /// Every non-comment line of every Swift file under Sources, with its file name.
    static func codeLines() throws -> [(file: String, line: String)] {
        let e = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var out: [(String, String)] = []
        for case let url as URL in e where url.pathExtension == "swift" {
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { continue }
                out.append((url.lastPathComponent, t))
            }
        }
        return out
    }

    func testVisionRequestsAreBuiltOnlyInOCRSwift() throws {
        let lines = try Self.codeLines()
        XCTAssertFalse(lines.isEmpty, "no sources found at \(Self.sources.path)")
        let outside = lines.filter { $0.file != "OCR.swift" && ($0.line.contains("VNRecognizeTextRequest()") || $0.line.contains("VNImageRequestHandler")) }
        XCTAssertEqual(outside.map { "\($0.file): \($0.line)" }, [])
        XCTAssertTrue(lines.contains { $0.file == "OCR.swift" && $0.line.contains("VNImageRequestHandler(") }, "the pin lost OCR.swift")
    }

    /// Section 0's table, plus the text path guard's unbanded read in `Pipeline.readImage`
    /// (plan section 2, "text path guard") and mask's read of main's unbanded floor page on a
    /// banded image (second review S2). Each entry: file, entry point, banded.
    static let expected: [String] = [
        "Pipeline.swift recognizeLayoutChecked banded",
        "Pipeline.swift recognizeLayout unbanded",            // CHE-133 text path guard
        "Masker.swift recognizeLayoutChecked banded",         // OCRSource.vision checked
        "Masker.swift recognizeLayout unbanded",              // main's layout pass
        "Masker.swift recognize unbanded",                    // main's plain passes
        "Masker.swift recognizeLayout banded",                // bandedLayout
        "Masker.swift recognize banded",                      // bandedPlain
        "Masker.swift recognizeLayout banded",                // floor
        "Masker.swift recognizeLayout unbanded",              // mainFloor (second review S2)
        "PDFSource.swift recognizeLayoutChecked unbanded",  // CHE-41 checked read per page
        "PDFSource.swift recognizeLayoutChecked unbanded",  // the same read, with helper processes
        "VideoTranscriber.swift recognizeLayout unbanded",
        "WarmUp.swift recognizeLayoutChecked banded",         // `cheapshot warm`, built-in image only (#109 follow-up)
        "RedactOCR.swift fastLines fast",                     // redact engine's fast probe (CHE-68)
        "VisionCanary.swift recognize unbanded",              // mask's check page: the whole page and each band crop (CHE-837)
    ]

    func testEveryOCRCallerIsInTheTable() throws {
        // The fast probes (`OCR.fastLines`, `OCR.fastBoxes`) are Vision reads too; they take no
        // banding flag, so they are listed as "fast".
        let call = try NSRegularExpression(pattern: #"OCR\.(recognize\w*|fast\w*)\("#)
        var found: [String] = []
        for (file, line) in try Self.codeLines() where file != "OCR.swift" {
            let ns = line as NSString
            for m in call.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                let name = ns.substring(with: m.range(at: 1))
                let kind = name.hasPrefix("fast") ? "fast" : line.contains("banded: false") ? "unbanded" : "banded"
                found.append("\(file) \(name) \(kind)")
            }
        }
        XCTAssertEqual(found.sorted(), Self.expected.sorted())
    }
}
