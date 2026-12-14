// Swift. Reading a FIFO path must fail fast instead of hanging (CHE-355): the text lane used to
// stat the path and then open it by name, so a path swapped to a FIFO between the two blocked in
// open, and the image lane (a text-named FIFO under --no-text-files, or any FIFO name the decoder
// got) never checked at all. These tests make real FIFOs with mkfifo and bound every call, so a
// regression fails here instead of hanging the suite. Fixtures are synthetic.
import XCTest
import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCore

final class PipelineFIFOTests: XCTestCase {
    var tmp: URL!

    /// Two tests read a real image through the product's 25 s budget, and a cold macOS 27 Vision
    /// takes 27 to 52 s to answer its first request (CHE-361): run alone, the first read was
    /// stopped at 25 s and left the gate stuck for the next. So warm Vision once for the class,
    /// on the warm-up's own budget, as the CLI tests' `VisionWarmUp.ensure()` does, waiting for a
    /// free gate before and after. A warm-up that fails is not a test failure: the tests then run
    /// and fail with their own errors.
    override class func setUp() {
        super.setUp()
        func waitForFreeGate() {      // while the gate refuses, not while any request is stuck (CHE-815)
            let t0 = Date()
            while VisionGate.shared.refusing && Date().timeIntervalSince(t0) < 120 { Thread.sleep(forTimeInterval: 0.5) }
        }
        waitForFreeGate()
        do { try WarmUp.run() } catch { print("PipelineFIFOTests: warm-up failed: \(error)") }
        waitForFreeGate()
    }

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-fifo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// One slot for the work's outcome. Only the background queue writes it and the semaphore
    /// wait orders that write before the test reads it.
    private final class Outcome<T> {
        var result: Result<T, Error>?
    }

    /// Runs `work` off the main thread and gives up after `seconds`. nil means the call was still
    /// blocked: a broken FIFO check fails the test here instead of hanging the whole suite.
    private func bounded<T>(_ work: @escaping () throws -> T, seconds: TimeInterval = 5) -> Result<T, Error>? {
        let done = DispatchSemaphore(value: 0)
        let outcome = Outcome<T>()
        DispatchQueue.global(qos: .userInitiated).async {
            outcome.result = Result { try work() }
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else { return nil }
        return outcome.result
    }

    private func makeFIFO(_ name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        XCTAssertEqual(mkfifo(url.path, 0o600), 0, "mkfifo \(name)")
        return url
    }

    /// A small white PNG, written with ImageIO like the other fixtures.
    private func writePNG(_ url: URL) throws {
        let w = 200, h = 100
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let image = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    /// A FIFO under a text name, and a link to one, is refused by the text lane at once. Opening
    /// it without O_NONBLOCK would wait for a writer forever.
    func testAFIFOInTheTextLaneIsRefusedWithinSeconds() throws {
        let fifo = try makeFIFO("out.log")
        let link = tmp.appendingPathComponent("pipe.txt")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: fifo.path)
        for path in [fifo.path, link.path] {
            guard let outcome = bounded({ try Pipeline.readTextFile(path: path, redaction: .raw) }) else {
                return XCTFail("readTextFile blocked on \(path)")
            }
            XCTAssertThrowsError(try outcome.get(), path) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .notAFile, path)
            }
        }
    }

    /// The image lane is the one the card found: with --no-text-files a text-named FIFO goes to
    /// the decoder, which never checked and could hang. A FIFO image name goes there too, and so
    /// does a link to either.
    func testAFIFOInTheImageLaneIsRefusedWithinSeconds() throws {
        let textFIFO = try makeFIFO("out.log")
        let imageFIFO = try makeFIFO("shot.png")
        let imageLink = tmp.appendingPathComponent("photo.png")
        try FileManager.default.createSymbolicLink(atPath: imageLink.path, withDestinationPath: imageFIFO.path)
        // The one entry point, with the text reader taken out as the MCP server does.
        for path in [textFIFO.path, imageFIFO.path, imageLink.path] {
            guard let outcome = bounded({
                try Pipeline.read(path: path, redaction: .raw, minConfidence: 0, textFiles: false)
            }) else {
                return XCTFail("Pipeline.read blocked on \(path)")
            }
            XCTAssertThrowsError(try outcome.get(), path) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .notAFile, path)
            }
        }
        // The image reader on its own, which the CLI's image lane calls.
        for path in [textFIFO.path, imageFIFO.path, imageLink.path] {
            guard let outcome = bounded({ try Pipeline.readImage(path: path, redaction: .raw, minConfidence: 0) }) else {
                return XCTFail("readImage blocked on \(path)")
            }
            XCTAssertThrowsError(try outcome.get(), path) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .notAFile, path)
            }
        }
    }

    /// A regular file cannot block in open, so its bound only guards against a hang: it is wide
    /// enough for a cold Vision start on a loaded machine, unlike the FIFO bound.
    private let regularBound: TimeInterval = 120

    /// A regular file and a link to a regular file still read, in both lanes.
    func testRegularFilesAndLinksReadAsBefore() throws {
        let text = tmp.appendingPathComponent("notes.log")
        try Data("acct 12345678\n".utf8).write(to: text)
        let textLink = tmp.appendingPathComponent("notes-link.txt")
        try FileManager.default.createSymbolicLink(atPath: textLink.path, withDestinationPath: text.path)
        for path in [text.path, textLink.path] {
            guard let outcome = bounded({ try Pipeline.readTextFile(path: path, redaction: .redact(Redactor())) },
                                        seconds: regularBound) else {
                return XCTFail("readTextFile blocked on \(path)")
            }
            XCTAssertEqual(try outcome.get().text, "acct [BANK_ACCT]", path)
        }

        let png = tmp.appendingPathComponent("shot.png")
        try writePNG(png)
        let pngLink = tmp.appendingPathComponent("shot-link.png")
        try FileManager.default.createSymbolicLink(atPath: pngLink.path, withDestinationPath: png.path)
        for path in [png.path, pngLink.path] {
            guard let outcome = bounded({ try Pipeline.readImage(path: path, redaction: .raw, minConfidence: 0.3) },
                                        seconds: regularBound) else {
                return XCTFail("readImage blocked on \(path)")
            }
            let read = try outcome.get()
            XCTAssertEqual(read.width, 200, path)
            XCTAssertEqual(read.height, 100, path)
        }
    }

    /// Writes a white 300x100 image with a red block in its stored top-left corner as `type`,
    /// with EXIF `orientation`, so a wrong turn or mirror moves pixels.
    private func writeOriented(_ type: UTType, orientation: Int, frames: Int = 1) throws -> URL {
        let w = 300, h = 100
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: h - 20, width: 30, height: 20))
        let image = try XCTUnwrap(ctx.makeImage())
        let url = tmp.appendingPathComponent("o\(orientation)-\(frames).\(type.preferredFilenameExtension ?? "img")")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil))
        for _ in 0..<frames {
            CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest), url.lastPathComponent)
        return url
    }

    /// Every pixel in one 8-bit sRGB RGBA buffer, so two decodes compare by what they show.
    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try buf.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                              bytesPerRow: image.width * 4,
                                              space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buf
    }

    /// The image lane now decodes through the checked descriptor, not the path. That source must
    /// give the path loader's upright pixels and oriented size on every EXIF orientation in PNG,
    /// JPEG and HEIC, and the first frame of a multi-frame file, so the switch cannot change what
    /// Vision reads or the size tokens are billed on.
    func testTheDescriptorSourceDecodesLikeThePathLoader() throws {
        var files: [URL] = []
        for type in [UTType.png, .jpeg, .heic] {
            for orientation in 1...8 { files.append(try writeOriented(type, orientation: orientation)) }
        }
        files.append(try writeOriented(.tiff, orientation: 6, frames: 2))
        for url in files {
            let fd = open(url.path, O_RDONLY)
            XCTAssertGreaterThanOrEqual(fd, 0, url.lastPathComponent)
            defer { close(fd) }
            var info = stat()
            XCTAssertEqual(fstat(fd, &info), 0)
            let src = try XCTUnwrap(Pipeline.imageSource(fd: fd, size: info.st_size), url.lastPathComponent)
            let fromFD = try XCTUnwrap(ImageLoader.decode(src), url.lastPathComponent)
            let fromPath = try XCTUnwrap(ImageLoader.load(path: url.path), url.lastPathComponent)
            XCTAssertEqual(try rgba(fromFD), try rgba(fromPath), url.lastPathComponent)
            let size = try XCTUnwrap(ImageLoader.orientedSize(src))
            let pathSize = try XCTUnwrap(ImageLoader.pixelSize(path: url.path))
            XCTAssertEqual(size.width, pathSize.width, url.lastPathComponent)
            XCTAssertEqual(size.height, pathSize.height, url.lastPathComponent)
        }
        // And through the lane itself: a quarter turn bills the upright 100x300, not the stored size.
        let turned = try writeOriented(.jpeg, orientation: 6)
        guard let outcome = bounded({ try Pipeline.readImage(path: turned.path, redaction: .raw, minConfidence: 0.3) },
                                    seconds: regularBound) else {
            return XCTFail("readImage blocked on \(turned.path)")
        }
        let read = try outcome.get()
        XCTAssertEqual(read.width, 100)
        XCTAssertEqual(read.height, 300)
    }
}
