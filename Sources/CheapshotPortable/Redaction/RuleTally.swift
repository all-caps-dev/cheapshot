// Swift. CHE-903: the names of every rule that fired across one job's `Redactor.redact` calls.
import Foundation

/// Names only, never values. A class, so every copy of a redactor (and the narrower redactors a
/// row join builds from it, `RowRedaction.Keyed`) writes to the same one. Locked, so a caller
/// that redacts from more than one thread still gets every name.
public final class RuleTally {
    private let lock = NSLock()
    private var seen: Set<String> = []
    public init() {}

    /// Every rule name a `redact` call with this tally counted.
    public var names: Set<String> { lock.lock(); defer { lock.unlock() }; return seen }

    func add<S: Sequence>(_ more: S) where S.Element == String {
        lock.lock(); defer { lock.unlock() }
        seen.formUnion(more)
    }
}
