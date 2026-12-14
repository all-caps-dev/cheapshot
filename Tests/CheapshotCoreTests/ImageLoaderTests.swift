// Swift. ImageLoader reads image files with ImageIO only, so Core builds on iOS (AppKit's NSImage
// does not exist there). Until this change it used NSImage. These tests pin the ImageIO loader to
// NSImage's output on every EXIF orientation in PNG, JPEG and HEIC, so the switch cannot change
// what Vision reads and therefore cannot change what gets redacted.
//
// The fixtures are synthetic: a white 300x100 image with a red block in its stored top-left corner
// and a thin blue bar, so a wrong rotation or mirror moves pixels and fails the comparison.
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif
@testable import CheapshotCore

final class ImageLoaderTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-loader-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    static let width = 300, height = 100

    /// The stored (not rotated) pixels every fixture starts from.
    func storedImage() throws -> CGImage {
        let w = Self.width, h = Self.height
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // CoreGraphics is bottom-left, so the stored top-left corner is y = h - 20.
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: h - 20, width: 30, height: 20))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 100, y: 40, width: 7, height: 50))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Writes the stored image as `type` with EXIF `orientation` and returns the file URL.
    func fixture(_ type: UTType, orientation: Int) throws -> URL {
        let url = tmp.appendingPathComponent("o\(orientation).\(type.preferredFilenameExtension ?? "img")")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try storedImage(), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest), "could not write \(url.lastPathComponent)")
        return url
    }

    /// Every pixel drawn into one 8-bit sRGB RGBA buffer, so two decodes that differ only in
    /// alpha layout or row padding compare equal, and any real pixel difference does not.
    func rgba(_ image: CGImage) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        // CGContext keeps the pointer past init, so create and draw inside one access to buf.
        try buf.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                              bytesPerRow: image.width * 4,
                                              space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buf
    }

    static let types: [UTType] = [.png, .jpeg, .heic]

    // MARK: - ImageIO decode, on every platform

    func testDecodeTurnsEveryOrientationUpright() throws {
        for type in Self.types {
            for o in 1...8 {
                let url = try fixture(type, orientation: o)
                let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                let image = try XCTUnwrap(ImageLoader.decode(src), "\(url.lastPathComponent) did not decode")
                // Orientations 5 to 8 turn the image a quarter, so width and height swap.
                let (w, h) = o >= 5 ? (Self.height, Self.width) : (Self.width, Self.height)
                XCTAssertEqual(image.width, w, url.lastPathComponent)
                XCTAssertEqual(image.height, h, url.lastPathComponent)
                XCTAssertEqual(ImageLoader.orientedSize(src)?.width, w, url.lastPathComponent)
                XCTAssertEqual(ImageLoader.orientedSize(src)?.height, h, url.lastPathComponent)
            }
        }
    }

    func testOrientationOneIsTheFileDecodedAsIs() throws {
        // The common case (every macOS screenshot) must be ImageIO's own decode, untouched.
        let url = try fixture(.png, orientation: 1)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let plain = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let loaded = try XCTUnwrap(ImageLoader.decode(src))
        XCTAssertEqual(loaded.dataProvider?.data as Data?, plain.dataProvider?.data as Data?)
        XCTAssertEqual(loaded.alphaInfo, plain.alphaInfo)
    }

    func testLoadDataMatchesLoadPath() throws {
        // A pasted image arrives as bytes, never a file; it must decode exactly like the file.
        for type in Self.types {
            let url = try fixture(type, orientation: 6)
            let fromPath = try XCTUnwrap(ImageLoader.load(path: url.path))
            let fromData = try XCTUnwrap(ImageLoader.load(data: try Data(contentsOf: url)))
            XCTAssertEqual(try rgba(fromPath), try rgba(fromData), url.lastPathComponent)
            XCTAssertEqual(ImageLoader.pixelSize(data: try Data(contentsOf: url))?.width, Self.height)
        }
    }

    /// CHE-65: one decode path. `cheapshot mask` and `cheapshot allow` decode through
    /// `decodeFile`, a plain read through `load(path:)`; both must give the same pixels on every
    /// orientation. The old mask loader used ImageIO's "thumbnail with transform" shortcut, which
    /// decodes rotated lossy HEIC slightly differently.
    func testDecodeFileMatchesLoadPathOnEveryOrientation() throws {
        for type in Self.types {
            for o in 1...8 {
                let url = try fixture(type, orientation: o)
                let file = try XCTUnwrap(ImageLoader.decodeFile(path: url.path), url.lastPathComponent)
                let read = try XCTUnwrap(ImageLoader.load(path: url.path), url.lastPathComponent)
                XCTAssertEqual(file.frames, 1, url.lastPathComponent)
                XCTAssertEqual(file.image.width, read.width, url.lastPathComponent)
                XCTAssertEqual(file.image.height, read.height, url.lastPathComponent)
                // Count differing bytes rather than compare arrays, so a failure prints a number.
                let a = try rgba(file.image), b = try rgba(read)
                XCTAssertEqual(zip(a, b).filter { $0 != $1 }.count, 0, "\(url.lastPathComponent): mask and read decode different pixels")
            }
        }
    }

    /// An EXIF orientation outside 1 to 8 is read as upright by both paths (the CHANGELOG says
    /// mask and allow used to refuse such a file). ImageIO will not write such a tag, so the test
    /// writes a JPEG tagged 6 and patches the tag's value in the EXIF bytes (JPEG has no checksum).
    func testOutOfRangeOrientationIsUprightOnBothPaths() throws {
        for o in [0, 9] {
            var bytes = [UInt8](try Data(contentsOf: try fixture(.jpeg, orientation: 6)))
            // TIFF entry: tag 0x0112, type 3 (SHORT), count 1, value 6, in either byte order.
            let be: [UInt8] = [0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, 0x06]
            let le: [UInt8] = [0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, 0x06, 0x00]
            let at = try XCTUnwrap((0..<(bytes.count - 10)).first { i in
                Array(bytes[i..<(i + 10)]) == be || Array(bytes[i..<(i + 10)]) == le
            }, "no orientation entry in the JPEG")
            if bytes[at] == 0x01 { bytes[at + 9] = UInt8(o) } else { bytes[at + 8] = UInt8(o) }
            let url = tmp.appendingPathComponent("out\(o).jpg")
            try Data(bytes).write(to: url)
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            XCTAssertNotEqual(props?[kCGImagePropertyOrientation] as? Int, 6, "orientation \(o): patch did not take")

            let file = try XCTUnwrap(ImageLoader.decodeFile(path: url.path), "orientation \(o) refused")
            let read = try XCTUnwrap(ImageLoader.load(path: url.path))
            XCTAssertEqual([file.image.width, file.image.height], [Self.width, Self.height], "orientation \(o): not upright")
            XCTAssertEqual(try rgba(file.image), try rgba(read), "orientation \(o)")
        }
    }

    func testDecodeFileCountsFramesAndRefusesJunk() throws {
        // Two frames in one TIFF: `allow` keeps the first and says how many there were.
        let url = tmp.appendingPathComponent("two.tiff")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(dest, try storedImage(), nil)
        CGImageDestinationAddImage(dest, try storedImage(), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        XCTAssertEqual(ImageLoader.decodeFile(path: url.path)?.frames, 2)

        let junk = tmp.appendingPathComponent("junk.png")
        try Data("not an image".utf8).write(to: junk)
        XCTAssertNil(ImageLoader.decodeFile(path: junk.path))
        XCTAssertNil(ImageLoader.decodeFile(path: tmp.appendingPathComponent("missing.png").path))
    }

    func testUnreadableInputIsNil() throws {
        let junk = tmp.appendingPathComponent("junk.png")
        try Data("not an image".utf8).write(to: junk)
        XCTAssertNil(ImageLoader.load(path: junk.path))
        XCTAssertNil(ImageLoader.pixelSize(path: junk.path))
        XCTAssertNil(ImageLoader.load(path: tmp.appendingPathComponent("missing.png").path))
        XCTAssertNil(ImageLoader.load(data: Data()))
    }

    // MARK: - parity with the NSImage loader it replaced (macOS only, where NSImage exists)

    #if os(macOS)
    func testImageIODecodeMatchesNSImagePixelForPixelOnEveryOrientation() throws {
        for type in Self.types {
            for o in 1...8 {
                let url = try fixture(type, orientation: o)
                let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                let ours = try XCTUnwrap(ImageLoader.decode(src))
                let ns = try XCTUnwrap(NSImage(contentsOfFile: url.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
                XCTAssertEqual(ours.width, ns.width, url.lastPathComponent)
                XCTAssertEqual(ours.height, ns.height, url.lastPathComponent)
                XCTAssertEqual(try rgba(ours), try rgba(ns), "\(url.lastPathComponent): pixels differ from NSImage")
                let rep = try XCTUnwrap(NSImage(contentsOfFile: url.path)?.representations.first)
                XCTAssertEqual(ImageLoader.orientedSize(src)?.width, rep.pixelsWide, url.lastPathComponent)
                XCTAssertEqual(ImageLoader.orientedSize(src)?.height, rep.pixelsHigh, url.lastPathComponent)
            }
        }
    }

    func testSVGStillLoadsThroughTheAppKitFallbackOnMacOS() throws {
        // ImageIO cannot open SVG; NSImage can, and the CLI used to accept it. Keep that on macOS.
        let svg = tmp.appendingPathComponent("t.svg")
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="50"><rect width="200" height="50" fill="white"/></svg>"#.utf8).write(to: svg)
        XCTAssertNil(CGImageSourceCreateWithURL(svg as CFURL, nil).flatMap { ImageLoader.decode($0) })
        let image = try XCTUnwrap(ImageLoader.load(path: svg.path))
        XCTAssertEqual(image.width, 200)
        // NSImage reports an SVG's pixel size as 0x0, and the CLI has always used that.
        XCTAssertEqual(ImageLoader.pixelSize(path: svg.path)?.width, 0)
        // mask and allow decode through ImageIO only, so they still refuse an SVG, as before.
        XCTAssertNil(ImageLoader.decodeFile(path: svg.path))
    }

    func testDecodeFileRefusesARealPDFUnderAnImageName() throws {
        // `mask` refuses a PDF with no `.pdf` name anywhere by its bytes (CHE-802,
        // decodeFileRefusingPDF below). decodeFile itself also returns no image for one: ImageIO
        // types it as com.adobe.pdf and does not render it. This pins that backstop behind the
        // byte check with a real one-page PDF; if a later macOS starts rendering page 1, this fails first.
        let pdf = try PDFFixtures.cardPage(in: tmp).data
        // A real, renderable PDF, so a nil below is ImageIO refusing it, not a broken fixture.
        let doc = try XCTUnwrap(CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init))
        XCTAssertEqual(doc.numberOfPages, 1)
        for name in ["shot.png", "shot.jpg", "shot"] {
            let url = tmp.appendingPathComponent(name)
            try pdf.write(to: url)
            XCTAssertNil(ImageLoader.decodeFile(path: url.path), "\(name): a real PDF decoded as an image")
        }
    }
    #endif

    // MARK: - decodeFileRefusingPDF (CHE-802)

    #if os(macOS)
    func testDecodeFileRefusingPDFTypesByBytesNotName() throws {
        // A real one-page PDF under image names and no name: ImageIO types it by its bytes.
        let pdf = try PDFFixtures.cardPage(in: tmp).data
        for name in ["shot.png", "shot"] {
            let url = tmp.appendingPathComponent(name)
            try pdf.write(to: url)
            guard case .pdf = ImageLoader.decodeFileRefusingPDF(path: url.path) else {
                return XCTFail("\(name): a real PDF was not typed as a PDF")
            }
        }

        // A real PNG named .pdf decodes as an image: the name guard is the caller's job.
        let png = tmp.appendingPathComponent("named.pdf")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try storedImage(), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        guard case .image(let image, let frames) = ImageLoader.decodeFileRefusingPDF(path: png.path) else {
            return XCTFail("a real PNG did not decode")
        }
        XCTAssertEqual(image.width, Self.width)
        XCTAssertEqual(frames, 1)

        // Text bytes and a missing file are unreadable, not PDFs.
        let text = tmp.appendingPathComponent("notes.png")
        try Data("not an image\n".utf8).write(to: text)
        guard case .unreadable = ImageLoader.decodeFileRefusingPDF(path: text.path) else { return XCTFail("text bytes") }
        guard case .unreadable = ImageLoader.decodeFileRefusingPDF(path: tmp.appendingPathComponent("missing.png").path) else {
            return XCTFail("missing file")
        }
    }
    #endif
}
