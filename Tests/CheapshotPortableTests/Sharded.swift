import Dispatch
import Foundation

// Swift. Runs a seeded fuzz loop on several cores (CHE-928 follow-up). Each worker draws the whole
// seeded stream, so every case is the one a serial run draws, and checks only the cases that are
// its own: `i % of == shard`. Every case is checked exactly once, whatever the number of workers. A
// loop that stops at its first loss stops its own shard only, so a failing run may report more
// losses than a serial one.
// CheapshotCoreTests keeps its own copy, since the two test targets share no code.
enum Sharded {
    /// How many workers share a loop. Four at most: on the shared Mac runner other jobs read
    /// screenshots at the same time, and a loop that took every core would starve them.
    static let workers = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))

    /// `body(shard, of)` for every shard at once. The results come back in shard order, and the first
    /// error (in shard order) is rethrown after all of them end. Inside `body`, make every assertion
    /// through `report`.
    static func run<T>(of n: Int = workers, _ body: (_ shard: Int, _ of: Int) throws -> T) throws -> [T] {
        let lock = NSLock()
        var out: [Result<T, Error>?] = Array(repeating: nil, count: n)
        DispatchQueue.concurrentPerform(iterations: n) { k in
            let r = Result { try body(k, n) }
            lock.lock(); out[k] = r; lock.unlock()
        }
        return try out.map { try $0!.get() }
    }

    private static let reporting = NSLock()

    /// Assertions made inside a shard, one shard at a time: XCTest on Linux adds to a test's failure
    /// count without a lock (swift-corelibs-xctest, XCTestRun.swift). Never nested.
    static func report(_ assertions: () -> Void) {
        reporting.lock(); defer { reporting.unlock() }
        assertions()
    }
}
