// Swift. Seals a hand-written allow file as cheapshot seals the ones it writes (Seal.swift).
import Foundation
import XCTest
import CheapshotCore

func sealFixture(_ path: String) throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let fd = open(path, O_RDONLY)
    XCTAssertGreaterThanOrEqual(fd, 0)
    defer { close(fd) }
    XCTAssertEqual(Seal.set(fd: fd, data: data), 0)
}
