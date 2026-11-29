// Swift. Strict baseline JPEG scan walk (CHE-145). Stub: the API the red tests build against,
// with no checks yet. The walk lands in the next commit.
import Foundation

public enum JPEGScanVerifier {
    /// Why a file was refused. Carries a kind and an offset into the input, never a byte of content.
    public struct ScanError: Error, Equatable, CustomStringConvertible {
        public enum Kind: String {
            case notClean, progressive, unexpectedSegment, jfif, badFrame
            case badTable, badSymbol, unusedTable, missingTable
            case notBaseline, scanSet, tooManyBlocks
            case badCode, runPastBlock, zrlBeforeEnd
            case padding, extraData, fillByte
            case restartMissing, restartIndex, restartMisplaced, restartAfterLast
            case truncatedScan, secondScan, notEOI
        }
        public let kind: Kind
        public let offset: Int
        public init(_ kind: Kind, at offset: Int) { self.kind = kind; self.offset = offset }
        public var description: String { "\(kind.rawValue) at offset \(offset)" }
    }

    /// The JFIF APP0 payload ImageIO writes (measured; see the full comment in the real file).
    public static let jfifAPP0Payload: [UInt8] = [0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00,
                                                  0x00, 0x48, 0x00, 0x48, 0x00, 0x00]

    /// Stub: accepts everything, which is what the exit does today (nothing reads the scan).
    @discardableResult
    public static func verify(_ data: Data) throws -> Int {
        return 0
    }
}
