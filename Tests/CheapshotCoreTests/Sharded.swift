import Dispatch
import Foundation

// Swift. Runs a seeded fuzz loop on several cores (CHE-928 follow-up). Each worker draws the whole
// seeded stream, so every case is the one a serial run draws, and checks only the cases that are
// its own: `i % of == shard`. Every case is checked exactly once, whatever the number of workers.
// The two test targets share no code, so CheapshotPortableTests/Sharded.swift has the same `run`; it adds
// `report` for assertions made inside a shard, and this one adds `sum`.
enum Sharded {
    /// How many workers share a loop. Four at most: on the shared Mac runner other jobs read
    /// screenshots at the same time, and a loop that took every core would starve them.
    static let workers = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))

    /// `body(shard, of)` for every shard at once. The results come back in shard order, and the first
    /// error (in shard order) is rethrown after all of them end. No assertions in here: count in
    /// `body`, and assert on the sums.
    static func run<T>(of n: Int = workers, _ body: (_ shard: Int, _ of: Int) throws -> T) throws -> [T] {
        let lock = NSLock()
        var out: [Result<T, Error>?] = Array(repeating: nil, count: n)
        DispatchQueue.concurrentPerform(iterations: n) { k in
            let r = Result { try body(k, n) }
            lock.lock(); out[k] = r; lock.unlock()
        }
        return try out.map { try $0!.get() }
    }

    /// Swift: the shards' counts added up, field by field. `fields` must name every stored `Int` of
    /// `T`: a count left out would read zero after the merge and its check would pass on nothing,
    /// so this traps when the number of distinct fields is not the number of stored `Int`s.
    static func sum<T>(_ parts: [T], into zero: T, _ fields: [WritableKeyPath<T, Int>]) -> T {
        let stored = Mirror(reflecting: zero).children.filter { $0.value is Int }.count
        precondition(Set(fields).count == stored && fields.count == stored, "\(T.self) has \(stored) counts, \(fields.count) are merged")
        var out = zero
        for f in fields { out[keyPath: f] = parts.reduce(0) { $0 + $1[keyPath: f] } }
        return out
    }
}
