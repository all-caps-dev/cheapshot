// Swift. CHE-777: pins Masker.dropMetadataChunks (Sources/CheapshotCore/Mask/Masker.swift),
// the chunk walker behind `pngData`. It throws three distinct Masker.Failure messages (not a
// PNG, a truncated chunk, trailing bytes) and none was tested. Pure: no Vision, no encode,
// every PNG fixture is built by hand from the signature plus [4-byte length][4-byte type]
// [data][4-byte CRC] chunks. The walker copies bytes and never checks a CRC, so the CRC slot
// here is four placeholder bytes; that matches what the function does.
import XCTest
@testable import CheapshotCore

final class MaskerPNGChunkTests: XCTestCase {
    /// The 8-byte PNG signature every file starts with.
    private let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// One chunk as the walker reads it: big-endian length, 4 ASCII type bytes, data, and a
    /// 4-byte CRC slot (value unused by the walker, so zeros).
    private func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let n = UInt32(data.count)
        var out: [UInt8] = [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF),
                            UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        out += Array(type.utf8)
        out += data
        out += [0, 0, 0, 0]
        return out
    }

    /// The chunk types of a parsed PNG, in order, read with the same layout the walker uses.
    private func chunkTypes(_ png: [UInt8]) -> [String] {
        var types = [String]()
        var i = 8
        while i + 12 <= png.count {
            let length = png[i ..< i + 4].reduce(0) { $0 << 8 | Int($1) }
            types.append(String(decoding: png[i + 4 ..< i + 8], as: UTF8.self))
            i += 12 + length
        }
        return types
    }

    /// A 13-byte IHDR body: 2x2, 8-bit, no interlace. Values do not matter to the walker.
    private var ihdrBody: [UInt8] { [0, 0, 0, 2, 0, 0, 0, 2, 8, 2, 0, 0, 0] }

    // MARK: - Failure messages

    /// Under 8 bytes: the signature guard fails, "not a PNG". The 7-byte case is the first seven
    /// bytes of the real signature, one short of the guard's edge.
    func testUnderEightBytesThrowsNotAPNG() throws {
        for short in [Data(), Data([0x89, 0x50, 0x4E]), Data(pngSignature.prefix(7))] {
            XCTAssertThrowsError(try Masker.dropMetadataChunks(short)) { error in
                let failure = try? XCTUnwrap(error as? Masker.Failure)
                XCTAssertEqual(failure?.message, "the PNG encoder wrote something that is not a PNG")
            }
        }
    }

    /// 8 bytes with one wrong: same message. The last byte here is 0x0B, not 0x0A.
    func testWrongSignatureThrowsNotAPNG() throws {
        var wrong = pngSignature
        wrong[7] = 0x0B
        XCTAssertThrowsError(try Masker.dropMetadataChunks(Data(wrong))) { error in
            let failure = try? XCTUnwrap(error as? Masker.Failure)
            XCTAssertEqual(failure?.message, "the PNG encoder wrote something that is not a PNG")
        }
    }

    /// A chunk header whose declared length runs past the end of the buffer. The walker sees
    /// 12 bytes from the chunk start (so it enters the loop), then end = start + 12 + length
    /// exceeds the count: "truncated chunk".
    func testChunkLengthPastTheEndThrowsTruncated() throws {
        // length 5, but only the 4-byte CRC slot follows: 20 bytes total, end would be 25.
        var bytes = pngSignature
        bytes += [0x00, 0x00, 0x00, 0x05]
        bytes += Array("IHDR".utf8)
        bytes += [0, 0, 0, 0]
        XCTAssertEqual(bytes.count, 20)
        XCTAssertThrowsError(try Masker.dropMetadataChunks(Data(bytes))) { error in
            let failure = try? XCTUnwrap(error as? Masker.Failure)
            XCTAssertEqual(failure?.message, "the PNG encoder wrote a truncated chunk")
        }
    }

    /// A complete file plus stray bytes after IEND. The walker stops when fewer than 12 bytes
    /// remain, and i != count: "trailing bytes".
    func testBytesAfterIENDThrowTrailing() throws {
        var bytes = pngSignature
        bytes += chunk("IEND", [])
        bytes += [0xAA, 0xBB, 0xCC] // 3 stray bytes: too few for a chunk, so trailing
        XCTAssertThrowsError(try Masker.dropMetadataChunks(Data(bytes))) { error in
            let failure = try? XCTUnwrap(error as? Masker.Failure)
            XCTAssertEqual(failure?.message, "the PNG encoder wrote trailing bytes")
        }
    }

    // MARK: - Round trip

    /// A hand-built PNG with a tEXt chunk comes back without tEXt, with IHDR, IDAT and IEND
    /// in order, and the kept chunks byte for byte the same.
    func testRoundTripDropsTextKeepsImageChunksInOrder() throws {
        let idatBody: [UInt8] = [0x78, 0x9C, 0x62, 0x00]
        // A tEXt body as the PNG spec lays it out: keyword, one NUL byte, then the text.
        let textBody = Array("Title".utf8) + [0x00] + Array("Sample".utf8)

        var bytes = pngSignature
        bytes += chunk("IHDR", ihdrBody)
        bytes += chunk("tEXt", textBody)
        bytes += chunk("IDAT", idatBody)
        bytes += chunk("IEND", [])

        let out = try Masker.dropMetadataChunks(Data(bytes))
        let outBytes = [UInt8](out)

        // Signature kept, chunk order kept, tEXt gone.
        XCTAssertEqual(Array(outBytes[0 ..< 8]), pngSignature)
        XCTAssertEqual(chunkTypes(outBytes), ["IHDR", "IDAT", "IEND"])
        XCTAssertFalse(String(decoding: outBytes, as: UTF8.self).contains("tEXt"))

        // Kept chunks are byte for byte the originals: the walker copies [start ..< end].
        let ihdr = chunk("IHDR", ihdrBody)
        let idat = chunk("IDAT", idatBody)
        let iend = chunk("IEND", [])
        XCTAssertEqual(Array(outBytes[8 ..< 8 + ihdr.count]), ihdr)
        XCTAssertEqual(Array(outBytes[8 + ihdr.count ..< 8 + ihdr.count + idat.count]), idat)
        XCTAssertEqual(Array(outBytes[8 + ihdr.count + idat.count ..< outBytes.count]), iend)
        // tEXt was the only chunk dropped, so the rest of the sizes add up.
        XCTAssertEqual(outBytes.count, bytes.count - chunk("tEXt", textBody).count)
    }

    /// Every metadata kind in `Masker.metadataChunks` drops; image chunks stay, in order.
    func testAllMetadataChunkKindsDrop() throws {
        var bytes = pngSignature
        bytes += chunk("IHDR", ihdrBody)
        bytes += chunk("eXIf", [1, 2, 3, 4])
        bytes += chunk("tEXt", [5])
        bytes += chunk("zTXt", [6])
        bytes += chunk("iTXt", [7])
        bytes += chunk("tIME", [8, 9, 10, 11])
        bytes += chunk("IDAT", [0x78, 0x9C])
        bytes += chunk("IEND", [])

        let out = try Masker.dropMetadataChunks(Data(bytes))
        XCTAssertEqual(chunkTypes([UInt8](out)), ["IHDR", "IDAT", "IEND"])
    }
}
