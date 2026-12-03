// Swift. `cheapshot warm` (#109 follow-up): loads macOS Vision's models by reading the built-in
// warm-up image (CheapshotCore's WarmUp), for the Claude Code plugin's warm-up hook.
//
// It takes no arguments at all, so nothing can point it at a user's file; that is why it may use
// its own 60 s budget (OCR.warmBudget). It prints nothing on success and writes no ledger line,
// since it reads nothing of the user's. Exit codes: 0 warm, 2 any argument (usage), 3 the
// warm-up failed. The hook reads 3 as "this binary knows warm, and it failed" and anything else
// non-zero as an older binary without `warm` (which says "no such file warm" and exits 1), and
// only then falls back to reading the PNG the old way.
import Foundation
import CheapshotCore

enum Warm {
    /// `warm` is the real warm-up; tests pass a stub.
    static func run(arguments: [String], io: CLIIO, warm: () throws -> Void = { try WarmUp.run() }) -> Int32 {
        guard arguments.isEmpty else {
            io.err("cheapshot: warm takes no arguments: it reads only its built-in image\ntry: cheapshot --help\n")
            return 2
        }
        do { try warm(); return 0 }
        catch { io.err("cheapshot: warm-up failed: \(error)\n"); return 3 }
    }
}
