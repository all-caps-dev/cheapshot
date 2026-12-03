// Swift. Tests for the counter and naming-mode arms of OutputNaming.outputName (CHE-161). The
// planner reaches these arms through its suffix candidates (-2 to -999) and the --out-dir naming;
// here they are pinned directly, as pure text. Nothing touches the disk: the name is a string in,
// a string out. Fixture names are ASCII only, so CHE-138's format-character naming change cannot
// move them.
import XCTest
@testable import CheapshotPortable

final class OutputNameCounterTests: XCTestCase {
    // MARK: helper

    /// The planned name, or nil, from the same entry point the planner uses.
    private func name(_ input: String, counter: Int? = nil,
                      naming: OutDirNaming = .redactedSuffix, sameFolder: Bool = false,
                      webP: UnwritableFormatPolicy = .writePNG) -> String? {
        OutputNaming.outputName(forInputName: input, counter: counter, naming: naming,
                                sameFolder: sameFolder, webP: webP)?.name
    }

    // MARK: redacted suffix, counters

    func testRedactedSuffixAndCounter() {
        // The base name carries the marker; the counter is appended after it.
        XCTAssertEqual(name("Shot 1.JPG"), "Shot 1-redacted.jpg")
        XCTAssertEqual(name("Shot 1.JPG", counter: 2), "Shot 1-redacted-2.jpg")
        XCTAssertEqual(name("Shot 1.JPG", counter: 999), "Shot 1-redacted-999.jpg")
        // The first candidate has no counter, so 1 and anything below it are refused.
        for counter in [1, 0, -1, -5] {
            XCTAssertNil(name("Shot 1.JPG", counter: counter), "counter \(counter)")
        }
        // A nil counter is the base name, and leaving out outputName's own counter argument is the
        // same thing (called directly, so the helper's default plays no part). naming and webP are
        // passed explicitly so only the counter default is pinned, not the Q3 naming default.
        XCTAssertEqual(OutputNaming.outputName(forInputName: "Shot 1.JPG", counter: nil, naming: .redactedSuffix,
                                               sameFolder: false, webP: .writePNG)?.name,
                       "Shot 1-redacted.jpg")
        XCTAssertEqual(OutputNaming.outputName(forInputName: "Shot 1.JPG", naming: .redactedSuffix,
                                               sameFolder: false, webP: .writePNG)?.name,
                       "Shot 1-redacted.jpg")
    }

    // MARK: original name

    func testOriginalNameDropsTheMarkerAndKeepsTheCounter() {
        // .originalName never adds the marker, so the base name is the input's own stem.
        XCTAssertEqual(name("Shot 1.JPG", naming: .originalName), "Shot 1.jpg")
        XCTAssertEqual(name("Shot 1.JPG", counter: 3, naming: .originalName), "Shot 1-3.jpg")
        XCTAssertEqual(name("Shot 1.JPG", counter: 2, naming: .originalName), "Shot 1-2.jpg")
        // sameFolder plays no part in .originalName.
        XCTAssertEqual(name("Shot 1.JPG", naming: .originalName, sameFolder: true), "Shot 1.jpg")
        // The counter floor is the same as under the suffix.
        for counter in [1, 0] {
            XCTAssertNil(name("Shot 1.JPG", counter: counter, naming: .originalName), "counter \(counter)")
        }
    }

    // MARK: original unless same folder

    func testOriginalUnlessSameFolderFollowsTheFolder() {
        // Another folder: the original name, no marker.
        XCTAssertEqual(name("Shot 1.JPG", naming: .originalUnlessSameFolder, sameFolder: false), "Shot 1.jpg")
        // The input's own folder: fall back to the marker, so the copy never takes the input's name.
        XCTAssertEqual(name("Shot 1.JPG", naming: .originalUnlessSameFolder, sameFolder: true), "Shot 1-redacted.jpg")
        // The counter appends in both arms.
        XCTAssertEqual(name("Shot 1.JPG", counter: 2, naming: .originalUnlessSameFolder, sameFolder: false),
                       "Shot 1-2.jpg")
        XCTAssertEqual(name("Shot 1.JPG", counter: 2, naming: .originalUnlessSameFolder, sameFolder: true),
                       "Shot 1-redacted-2.jpg")
        for counter in [1, 0] {
            for sameFolder in [false, true] {
                XCTAssertNil(name("Shot 1.JPG", counter: counter, naming: .originalUnlessSameFolder,
                                  sameFolder: sameFolder), "counter \(counter) sameFolder \(sameFolder)")
            }
        }
    }

    // MARK: converted types

    func testWebPConvertsToPNGUnlessRefused() {
        // webp is read but not written: the name says .png and the output says converted.
        let made = OutputNaming.outputName(forInputName: "a.webp", naming: .redactedSuffix, sameFolder: false,
                                           webP: .writePNG)
        XCTAssertEqual(made?.name, "a-redacted.png")
        XCTAssertEqual(made?.output, ImageFormat.Output(format: .png, fileExtension: "png", converted: true))
        // Under refuse there is no output at all, whatever the counter or naming.
        XCTAssertNil(name("a.webp", webP: .refuse))
        XCTAssertNil(name("a.webp", counter: 2, webP: .refuse))
        XCTAssertNil(name("a.webp", naming: .originalName, webP: .refuse))
        // Without refuse the same input converts under .originalName too: the policy, not the naming,
        // decides whether a name is made.
        XCTAssertEqual(name("a.webp", naming: .originalName), "a.png")
        // .originalUnlessSameFolder converts the same way, with the marker only in the input's folder.
        XCTAssertEqual(name("a.webp", naming: .originalUnlessSameFolder, sameFolder: false), "a.png")
        XCTAssertEqual(name("a.webp", naming: .originalUnlessSameFolder, sameFolder: true), "a-redacted.png")
        XCTAssertNil(name("a.webp", naming: .originalUnlessSameFolder, sameFolder: true, webP: .refuse))
    }

    func testDotsInTheStemAreKeptAndOnlyTheLastDotSplits() {
        // The split is at the last dot, so a stem that holds dots keeps them.
        XCTAssertEqual(name("archive.tar.png"), "archive.tar-redacted.png")
        XCTAssertEqual(name("archive.tar.png", counter: 2), "archive.tar-redacted-2.png")
        XCTAssertEqual(name("archive.tar.png", naming: .originalName), "archive.tar.png")
        // A real jpeg keeps its extension, lowercased.
        XCTAssertEqual(name("x.jpeg"), "x-redacted.jpeg")
        XCTAssertEqual(name("x.JPEG"), "x-redacted.jpeg")
        let jpeg = OutputNaming.outputName(forInputName: "x.jpeg", sameFolder: false)
        XCTAssertEqual(jpeg?.output, ImageFormat.Output(format: .jpeg, fileExtension: "jpeg", converted: false))
    }

    // MARK: names with no usable extension, and types never written

    func testNamesWithNoUsableExtensionOrTypeGiveNil() {
        // Nothing after the dot, nothing before it, no dot at all, and a type the engine never writes.
        for input in ["x.", ".png", "noext", "doc.pdf"] {
            XCTAssertNil(name(input), input)
            XCTAssertNil(name(input, counter: 2), input)
            XCTAssertNil(name(input, naming: .originalName), input)
            XCTAssertNil(name(input, naming: .originalUnlessSameFolder, sameFolder: true), input)
        }
        // Empty, "." and ".." never reach the split: the text check the planner shares refuses them first.
        for input in ["", ".", ".."] {
            XCTAssertTrue(OutputNaming.isBadName(input), input.debugDescription)
            XCTAssertNil(name(input), input.debugDescription)
            XCTAssertNil(name(input, naming: .originalName), input.debugDescription)
        }
    }
}
