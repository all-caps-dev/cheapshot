// Swift. CHE-903: `cheapshot prompt-originals`, the list and the checked copy. The masker is a
// stub, so nothing here needs Vision. Every test works in its own temp folder with images it
// draws itself.
import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CheapshotCLI
@testable import CheapshotCore

final class PromptOriginalsTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("prompt-originals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    final class Box { var out = "", err = "" }

    func io(stdin: String, box: Box) -> CLIIO {
        CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { stdin },
              environment: ["CHEAPSHOT_HOME": tmp.path, "TMPDIR": tmp.path], home: tmp.path, isInteractive: false)
    }

    func list(_ paths: [String], heldBack: @escaping (CGImage) throws -> HeldBack) throws -> (code: Int32, files: [[String: Any]], err: String) {
        let box = Box()
        var deps = PromptOriginals.Dependencies()
        deps.warm = {}
        deps.heldBack = heldBack
        let stdin = String(decoding: try JSONSerialization.data(withJSONObject: ["paths": paths]), as: UTF8.self)
        let code = PromptOriginals.list(io: io(stdin: stdin, box: box), deps: deps)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(box.out.utf8)) as? [String: Any])
        return (code, try XCTUnwrap(obj["files"] as? [[String: Any]]), box.err)
    }

    func image() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// A JPEG carrying a GPS position, so the copy can be checked for metadata.
    func jpegWithGPS(_ name: String) throws -> String {
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 40.75, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 73.88, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImage(dest, try image(), [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    /// The list names each type, keys first, with the hash of the bytes it read.
    func testListsTagsKeysFirst() throws {
        let path = try jpegWithGPS("a.jpg")
        let held = HeldBack(counts: ["IPV4": 3, "EMAIL": 2], alsoFound: ["AWS_KEY"], lowConfidenceLines: 1, hiddenLines: 6)
        let r = try list([path]) { _ in held }
        XCTAssertEqual(r.code, 0)
        let f = try XCTUnwrap(r.files.first)
        XCTAssertEqual(f["status"] as? String, "checked")
        XCTAssertEqual(f["sha256"] as? String, PromptOriginals.sha256(try Data(contentsOf: URL(fileURLWithPath: path))))
        let tags = try XCTUnwrap(f["tags"] as? [[String: Any]])
        XCTAssertEqual(tags.map { $0["name"] as? String }, ["AWS_KEY", "EMAIL", "IPV4"])
        XCTAssertEqual(tags.map { $0["key"] as? Bool }, [true, false, false])
        XCTAssertTrue(tags[0]["count"] is NSNull)
        XCTAssertEqual(tags[2]["count"] as? Int, 3)
        XCTAssertEqual(f["low_confidence_lines"] as? Int, 1)
        XCTAssertEqual(f["hidden_lines"] as? Int, 6)
    }

    /// The failure this guards: a masker refusal lists the image as unchecked, never as clean.
    func testARefusalIsUncheckedNotEmpty() throws {
        let path = try jpegWithGPS("b.jpg")
        let r = try list([path]) { _ in throw Masker.Failure(message: Masker.blankRefusal, kind: .unconfirmed) }
        XCTAssertEqual(r.files.first?["status"] as? String, "unchecked")
    }

    /// The copy is the picture, upright, as a 0600 PNG with no GPS or other metadata.
    func testCopyHasNoMetadata() throws {
        let path = try jpegWithGPS("c.jpg")
        let hash = PromptOriginals.sha256(try Data(contentsOf: URL(fileURLWithPath: path)))
        let out = tmp.appendingPathComponent("original.png").path
        let box = Box()
        XCTAssertEqual(PromptOriginals.copy(path: path, sha256: hash, out: out, io: io(stdin: "", box: box)), 0, box.err)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: out) as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        XCTAssertNil(props[kCGImagePropertyExifDictionary])
        let mode = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: out)[.posixPermissions] as? Int)
        XCTAssertEqual(mode, 0o600)
    }

    /// The failure this guards: bytes that no longer hash to the listed picture get no copy.
    func testCopyRefusesAnotherHash() throws {
        let path = try jpegWithGPS("d.jpg")
        let out = tmp.appendingPathComponent("original.png").path
        let box = Box()
        XCTAssertEqual(PromptOriginals.copy(path: path, sha256: String(repeating: "0", count: 64), out: out,
                                            io: io(stdin: "", box: box)), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out))
        XCTAssertTrue(box.err.contains("changed"), box.err)
    }
}
