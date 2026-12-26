import Foundation

/// A switch and a witness for the second readings that are only late hits
/// (``Rule/lateMatcher``): PassPhrase, SpacedKeyName, AuthHeader, KeyBlock, NumberCues, EscapedSlash,
/// ``PaymentCard/lateRanges(in:)`` and ``URLCreds/wideHostRanges(in:)``.
///
/// Inside one ``Redactor/redact(_:)`` a late hit only adds: every rule reads the text it read
/// without it. ``Redactor/redactMarkup(_:format:)`` is different. It reads a file several ways
/// and picks between the readings by whether one of them masked anything, so one more mask in
/// the first reading can keep a later reading from running, and that later reading may be the
/// one that hides a key split across the file's markup. So a markup file is read with these
/// readings, and when any of them found something, once more without them, which is the
/// reading from before they existed. The result with them stands only when it shows nothing
/// that reading hides (``Redactor/addedStands(_:over:input:format:)``); otherwise that reading
/// stands.
///
/// Both values are task-local, as ``MarkupDecode/foldWitness`` is, so a redactor shared between
/// threads keeps them apart.
enum AddedReadings {
    /// True while a reading runs without the added readings.
    @TaskLocal static var off = false

    /// Set when an added reading returned a hit.
    final class Witness { var hit = false }
    @TaskLocal static var witness: Witness? = nil

    /// True while the text read is a join of an image's boxes on one line (`RowRedaction.Keyed`).
    /// A reading that ends its value at a column gap takes nothing there: the join has none.
    @TaskLocal static var joined = false

    /// `body`'s ranges, or none while ``off``. Every added reading goes through here.
    static func ranges(_ body: () -> [NSRange]) -> [NSRange] {
        if off { return [] }
        let found = body()
        if !found.isEmpty { witness?.hit = true }
        return found
    }
}
