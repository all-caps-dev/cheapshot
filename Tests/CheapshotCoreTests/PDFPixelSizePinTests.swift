import XCTest
import CoreGraphics
import PDFKit
@testable import CheapshotCore

/// Pins `PDFSource.pixelSize` at the edges CHE-143 (#74) left untested: exactly at the side cap,
/// just over it, a quarter-turned page whose long side is over the cap, a quarter-turned page that
/// is accepted with swapped axes, and degenerate boxes (zero width, a negative width PDFKit keeps
/// as a negative size, NaN on the height only).
///
/// Every assertion records the media box PDFKit actually kept, because PDFKit normalises some
/// boxes on read (a zero-width box written through CGContext comes back as an empty
/// (0, 0, 0, 0) box, a NaN box collapses). The pin
/// is the behaviour on main, not the box the fixture asked for.
///
/// No pin here is wrapped in `XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_PIN_GAPS"] != nil)`:
/// all of them pass on main at 2b15cbe. If a future change makes one fail, wrap that one and name
/// it in `docs/analysis/CHE-143-pixelsize-pins.md`.
final class PDFPixelSizePinTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pixel-pins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A one-page PDF with the given media box, drawn with CGContext. Copied from
    /// `PDFSourceTests.makePDF` because that helper is an instance method of another class.
    /// `/Rotate` is set through PDFKit and written back out, the way a real page carries it.
    func makePDF(media: CGRect, rotation: Int = 0, name: String) throws -> URL {
        let source = tmp.appendingPathComponent("source-" + name)
        var box = media
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        ctx.endPDFPage()
        ctx.closePDF()
        if rotation != 0 {
            let doc = try XCTUnwrap(PDFDocument(url: source))
            let page = try XCTUnwrap(doc.page(at: 0))
            page.rotation = rotation
            let out = tmp.appendingPathComponent(name)
            XCTAssertTrue(doc.write(to: out))
            return out
        }
        return source
    }

    func page(_ url: URL) throws -> PDFPage {
        try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
    }

    /// The media box exactly at `maxCropRenderSide` at `renderScale`: 16,384 pt is 32,768 px, the
    /// cap itself, and the guard accepts it (`pw <= maxCropRenderSide`).
    func testSideExactlyAtTheCapIsAccepted() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 16_384, height: 100), name: "at-cap.pdf")
        let p = try page(url)
        let kept = p.bounds(for: .mediaBox)
        let size = PDFSource.pixelSize(p)
        XCTAssertEqual(size?.width, 32_768, "kept media box \(kept)")
        XCTAssertEqual(size?.height, 200, "kept media box \(kept)")
    }

    /// Half a point over the cap rounds to 32,769 px and is refused.
    func testSideHalfAPointOverTheCapIsRefused() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 16_384.5, height: 100), name: "half-over.pdf")
        let p = try page(url)
        let kept = p.bounds(for: .mediaBox)
        // The box must survive the read, or the nil below would not be testing the cap.
        XCTAssertEqual(kept.width, 16_384.5, "kept media box \(kept)")
        XCTAssertNil(PDFSource.pixelSize(p), "kept media box \(kept)")
    }

    /// A full point over the cap is refused too.
    func testSideOverTheCapIsRefused() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 16_400, height: 100), name: "over-cap.pdf")
        let p = try page(url)
        let kept = p.bounds(for: .mediaBox)
        XCTAssertEqual(kept.width, 16_400, "kept media box \(kept)")
        XCTAssertNil(PDFSource.pixelSize(p), "kept media box \(kept)")
    }

    /// A quarter-turned page whose long side is over the cap is refused. This pins the refusal,
    /// not the swap: 16,385 pt is over the cap on either axis, so the result is nil whether or not
    /// `/Rotate 90` swaps the axes. The swap is pinned by `testQuarterTurnedWidePageIsAcceptedAndSwapped`.
    func testQuarterTurnedPageWithHeightOverTheCapIsRefused() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 100, height: 16_385), rotation: 90, name: "turned-tall.pdf")
        let p = try page(url)
        let kept = p.bounds(for: .mediaBox)
        XCTAssertEqual(kept.height, 16_385, "kept media box \(kept)")
        XCTAssertEqual(p.rotation, 90, "kept media box \(kept)")
        XCTAssertNil(PDFSource.pixelSize(p), "kept media box \(kept), /Rotate \(p.rotation)")
    }

    /// The spec's largest page side (14,400 pt) quarter-turned: the swap puts the long side on the
    /// height, both sides stay under the cap, and the size is accepted with swapped axes.
    func testQuarterTurnedWidePageIsAcceptedAndSwapped() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 14_400, height: 100), rotation: 90, name: "turned-wide.pdf")
        let p = try page(url)
        let kept = p.bounds(for: .mediaBox)
        XCTAssertEqual(p.rotation, 90, "kept media box \(kept)")
        let size = PDFSource.pixelSize(p)
        XCTAssertEqual(size?.width, 200, "kept media box \(kept), /Rotate \(p.rotation)")
        XCTAssertEqual(size?.height, 28_800, "kept media box \(kept), /Rotate \(p.rotation)")
    }

    /// A zero-width media box is empty. PDFKit collapses it on read, so the kept box is recorded
    /// for the failure message; either way the guard refuses it.
    func testZeroWidthIsRefused() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 0, height: 100), name: "zero-width.pdf")
        let p = try page(url)
        let kept = p.bounds(for: .mediaBox)
        XCTAssertNil(PDFSource.pixelSize(p), "kept media box \(kept)")
    }

    /// A negative-width media box set through PDFKit is kept as a negative `size.width`, but
    /// `CGRect.width` reads it as the positive magnitude, so the guard's `pw > 0` cannot see it
    /// and the page is accepted at 200 x 200. This pins what main does, which disagrees with the
    /// guard's comment (`PDFSource.swift:111`: a negative side gives no usable size); the mismatch
    /// is a follow-up in `docs/analysis/CHE-143-pixelsize-pins.md`. A fix that makes the guard
    /// refuse a negative side should change this pin to `XCTAssertNil`, not revert the fix.
    func testNegativeWidthAsPDFKitKeepsIt() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 612, height: 792), name: "negative-width.pdf")
        let p = try page(url)
        p.setBounds(CGRect(x: 0, y: 0, width: -100, height: 100), for: .mediaBox)
        let kept = p.bounds(for: .mediaBox)
        XCTAssertEqual(kept.size.width, -100, "PDFKit must keep the negative size.width, kept \(kept)")
        let size = PDFSource.pixelSize(p)
        XCTAssertEqual(size?.width, 200, "kept media box \(kept)")
        XCTAssertEqual(size?.height, 200, "kept media box \(kept)")
    }

    /// NaN on the height only: the width is finite and in range, the height is not finite, so the
    /// guard refuses. Set through PDFKit because a NaN media box in CGContext collapses on write.
    func testNaNHeightOnlyIsRefused() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 612, height: 792), name: "nan-height.pdf")
        let p = try page(url)
        p.setBounds(CGRect(x: 0, y: 0, width: 100, height: CGFloat.nan), for: .mediaBox)
        let kept = p.bounds(for: .mediaBox)
        XCTAssertTrue(kept.width.isFinite, "the width must stay finite so only the height is NaN, kept \(kept)")
        XCTAssertTrue(kept.height.isNaN, "PDFKit must keep the NaN height, kept \(kept)")
        XCTAssertNil(PDFSource.pixelSize(p), "kept media box \(kept)")
    }
}
