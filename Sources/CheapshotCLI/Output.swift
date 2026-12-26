import Foundation
import CheapshotCore

public struct OutputError: Error, CustomStringConvertible {
    public let message: String
    public init(message: String) { self.message = message }
    public var description: String { message }
}

public enum Output {
    public static func usage() -> String {
        """
        cheapshot \(cheapshotVersion) - on-device screenshot OCR for AI agents

        USAGE
          cheapshot setup [--yes]          connect cheapshot to Claude Code and the desktop app's Code
                                           tab: adds the marketplace and both plugins, then checks.
                                           Shows what it will run and asks first (--yes does not ask)
          cheapshot <file.png|file.pdf> [more ...]
          cheapshot [options] -- <file> ...  everything after -- is a file, even one starting with -
          cheapshot --newest [dir] [n]     a bare number is a count, not a dir (the MCP tool needs an absolute dir)
          cheapshot --cleanshot [n]
          cheapshot --video <file.mp4>
          cheapshot --text <file|->        redact text instead of an image (- is stdin)
          cheapshot --text <file|-> --cost-of <image|pdf>  and write one ledger line pricing the
                                           file the text came from
          cheapshot --clipboard            read the one file copied in Finder, else the image on the clipboard,
                                           redacted (--raw is refused; see cheapshot redaction
                                           off). Never reads clipboard text: use
                                           pbpaste | cheapshot --text - for that. macOS only
          cheapshot --clipboard --clipboard-out  then put the result back as the clipboard's only
                                           item: a masked PNG for an image, redacted text for a
                                           copied PDF (nothing is hidden while redaction is off).
                                           Untouched on any failure or if the clipboard
                                           changed during the read
          cheapshot --ledger [--json] [--migrate] [--days <n>] [--by-mode] [--by-session]
          cheapshot --list-rules [--json] [--rules <file>] [--preset <name>]
          cheapshot allow <path>           let the next Claude Code Read of <path> see the pixels (5 minutes;
                                           needs a foreground terminal; a speed bump, not a sandbox).
                                           An image is shown as a copy: pixels re-encoded as an
                                           8-bit sRGB PNG, first frame, upright, no metadata
                                           (no GPS, camera or date); a PDF as a copy of the
                                           whole file, its metadata included
          cheapshot mask [--out <f.png>] <image>  write a copy with every redacted or low-confidence
                                           line painted black, allow only that copy (5 minutes),
                                           print its path. The copy, default or --out, is mode 0600.
                                           Default folder: <cheapshot home>/cheapshot-masked/; each run without
                                           --out deletes copies there older than 1 hour. Every line of
                                           a hit over several lines is painted (a custom rule over 3+
                                           lines, a secret split by a blank OCR line or a line under
                                           the confidence floor, a rule across the ``` lines the text
                                           output puts around code), those lines in it too; 0.6.0 and
                                           earlier painted none of them
          cheapshot redaction [on|off]     off turns redaction off for every read (command line, plugins,
                                           MCP server, clipboard, paste, #pixels) until on, whatever the
                                           rules file, --preset or --all-rules says; mask and redact
                                           still hide. off needs a foreground terminal and a typed
                                           confirmation: a speed bump, not a sandbox, since an agent
                                           running as you can get around it. Alone, it shows the state.
                                           While off, reads say so on stderr, in --json ("redacted":
                                           false, "redaction_switch": "off") and in the ledger
          cheapshot warm                   load Vision's models by reading a built-in image, for the
                                           Claude Code plugin's warm-up hook. Takes no arguments,
                                           prints nothing, writes no ledger line; exit 3 if it fails
          cheapshot prompt-pixels [--cwd <dir>] [--session <id>] [--tool <name>]  plumbing for the
                                           plugin's #pixels prompt hook: reads the prompt on stdin,
                                           masks each image it names after #pixels (at most 4, 40
                                           seconds in all) and prints one JSON line. Each masked copy
                                           gets a one-time ticket. With redaction on, nothing is
                                           allowed raw; with it off, the copies hide nothing.
                                           CHEAPSHOT_NO_PIXELS=1 turns #pixels off
          cheapshot prompt-originals --list | --copy <path> --sha256 <hex> --out <file>  plumbing
                                           for the plugin's #originals hooks: --list reads
                                           {"paths":[...]} on stdin (1 to 4) and prints what the
                                           masker holds back in each, names and counts only; --copy
                                           writes the image, unchanged since it was listed, as a
                                           0600 PNG with no metadata. CHEAPSHOT_NO_ORIGINALS=1 turns
                                           #originals off
          cheapshot mask --redeem <path> [--via <how>] [--session <id>] [--sha256] [--sealed]  plumbing
                                           for the plugin's view hooks: use the ticket for <path> once
                                           (only one cheapshot sealed; --sealed says so), print
                                           its masked copy's path (with --sha256, the ticket's SHA-256
                                           of it on a second line) and write one passthrough ledger line;
                                           exit 1 with no ticket. A terminal `cheapshot mask` writes
                                           a ticket too

        OPTIONS
          --raw             do not redact this run (redaction is ON by default). To turn it off for
                            every run, see cheapshot redaction off
          --json            emit JSON
          --stats           print token savings to stderr. Image tokens count at Claude 4.7+ limits;
                            $CHEAPSHOT_IMAGE_TIER=standard counts at 4.6 and earlier.
                            A PDF page counts as its image, at most 1,568 tokens on every
                            model, plus the page's own text
          --min-conf <f>    confidence floor, default 0.3
          --rules <file>    rules file: a JSON array of extra rules [{name, pattern, caseInsensitive}],
                            or (0.6.5 and later) a version 2 object that can also switch built-in
                            rules off: {version, preset, disabled, presets, rules}. Without it:
                            $CHEAPSHOT_RULES, else rules.json next to the ledger if present
                            (a default file that cannot be read or parsed is an error too)
          --preset <name>   use this preset instead of the file's: everything (default),
                            secrets-only (keys, tokens and passwords only), or one the file defines.
                            Not with --raw, which runs no rule
          --all-rules       ignore every preset and switch in the rules file; all built-in rules run
          --list-rules      list the built-in rules, on, off or partial under the file and --preset
                            (with --json: as JSON). When any built-in rule is off, a run says so on
                            stderr, in a "rules" key in --json and as rules_off in the ledger
          --pages <N|N-M>   PDF page range, default all
          --cost-of <file>  with --text: the image or PDF the text came from. Writes one ledger
                            line pricing it with no render and no OCR (--pages applies): an
                            image by its pixel size, a PDF by its page sizes and own text;
                            text tokens are the 4-chars-per-token estimate. If the file cannot be
                            priced, the text still prints, stderr warns, no line, exit 3
          $CHEAPSHOT_SPEED  automatic (default), low-memory or fastest: how many helper processes
                            read an image taller than 512 px, or a PDF of four pages or more,
                            side by side, at 105 to 310 MB each. low-memory uses none, automatic
                            one (two for a PDF on a larger Mac), fastest more on a very tall
                            image or a long PDF. Without it: "speed" in settings.json next to
                            the ledger. It never changes the text or what is redacted
          --force-ocr       OCR every PDF page, even one whose text layer checks out
          --scene <f>       video scene-change threshold, default 0.25
          --frames-at <list>  with --video: read these times instead of scene detection
                              (SS, MM:SS or HH:MM:SS, comma separated)
          --chapters <meta.json>  with --video: one frame per chapter, at its midpoint
                              (reads yt-cc's meta.json). Scene detection fires on cuts, so
                              it walks past a summary screen that is scrolled, not cut.
          --max-frames <n>  video frame cap, default 200
          --dedupe <f>      drop a screen this similar to the last, default 0.90
          --ledger          print cumulative savings across every run
          --days <n>        with --ledger: only the last n days
          --by-mode         with --ledger: split the totals by video / image / pdf, because a
                            video frame is not a screenshot you would have uploaded anyway
          --by-session      with --ledger: split the totals by the --session id on each line;
                            runs with no id group under (untagged)
          --session <id>    tag this run's ledger line with an opaque caller id, so a later
                            tool can attribute the saving to whoever asked for it
          --via <how>       with a run: record how it was asked for on the ledger line, one of
                            read_hook, prompt_hook, mcp, cli or auto_ocr. prompt_hook marks text
                            added beside a pasted image, reported apart from real savings;
                            auto_ocr marks a prompt hook that read a file named by path, whose
                            pixels never went to the model, so it counts as real savings
          --no-ledger       do not record this run
          --no-text-files   send text names (.txt, .json, ...) to the image decoder; the MCP
                            server passes it, so its tool reads images and PDFs only
          -h, --help        print this text
          --version

        REDACT
          cheapshot redact (--out-dir <dir> | --beside) [options] [--] <file> ...
            Writes a redacted copy of each image or PDF, every redacted line painted black. The
            original is never changed and nothing is replaced: a copy is <name>-redacted.<ext>.
          --out-dir <dir>   put every copy in this folder (made when the first copy lands)
          --beside          put each copy next to its original
          --on-clash <how>  suffix (default: -2, -3, ...), skip or error when a copy's name is taken
          --quality <f>     JPEG and HEIC quality, \(Options.qualityBoundsText), default \(RedactDefaults.quality);
                            for a PDF, the quality of its page pictures, default \(Redact.PDFOptions().quality)
          --dry-run         run the engine and name each copy; write nothing
          --rules, --min-conf (can only raise the floor), --json, --no-ledger: as above
          --pages <N|N-M>   PDF only: redact these pages, default all
          --max-pages <n>   PDF only: fail a PDF when more pages than this are chosen (all of
                            them, or the --pages range), default \(Redact.PDFOptions().maxPages)
          --dpi <n>         PDF only: page picture resolution, \(Int(Redact.PDFOptions.dpiRange.lowerBound)) to \(Int(Redact.PDFOptions.dpiRange.upperBound)), default \(Int(Redact.PDFOptions().dpi))
            A PDF copy is a new PDF of page pictures (JPEG), one per page, at the same page size.
            The output PDF is pictures of pages. Search, copy and screen readers find no text in it.
            Exit 3 when any copy was refused (a refused PDF writes nothing), else 1 when any failed.

        EXIT CODES
          0 ok   1 an input failed   2 usage error
          3 redact: a copy was refused (nothing written for it)
          3 --text --cost-of: the text printed, but no ledger line (the file or the text
            could not be priced); 1 means no text was printed
          3 with --clipboard: the read was retried and still came back blank (a cold-start OCR
            failure is likely; try again), or --clipboard-out could not prove a safe masked copy
            (a blank screenshot, where a retry may work, or the mask kept finding new text)
          With --clipboard-out, 1 and 3 leave the clipboard untouched (a failed write says so if
          not), and once the clipboard is written the exit is 0

        """
    }

    // MARK: - redact (CHE-75)

    /// Why a copy was refused, as one sentence for stderr and JSON. Every reason is listed with no
    /// default, so a new one does not compile until it has words. Never says clean or safe (rule 31).
    public static func redactRefusal(_ reason: RefusedReason) -> String {
        switch reason {
        case .unread:
            return "no text found after a retry, though it looks like a screenshot; nothing was written"
        case .unstableMask:
            return "new text to paint kept turning up after \(Redact.maxRounds) rounds; nothing was written"
        case .verifyFailed:
            return "the painted copy did not pass its pixel check or could not be read back; nothing was written"
        case .metadataCheckFailed:
            return "the encoded copy held metadata outside the allowed list; nothing was written"
        case .noText:
            return "no text was found and photos without text are not written; nothing was written"
        }
    }

    /// The one summary line on stderr, for example
    /// `cheapshot: 2 written, 1 refused, 0 failed (5 boxes, 3 redactions, metadata removed from 2)`.
    /// Skips are named only when there were some. A dry run says nothing was written.
    public static func redactSummary(dryRun: Bool, written: Int, skipped: Int, refused: Int, failed: Int,
                                     boxes: Int, redactions: Int, metadataFrom: Int) -> String {
        let head = dryRun ? "dry run, nothing written: \(written) would be written" : "\(written) written"
        let skips = skipped > 0 ? ", \(skipped) skipped" : ""
        let metadata = dryRun ? "metadata to remove from \(metadataFrom)" : "metadata removed from \(metadataFrom)"
        return "cheapshot: \(head)\(skips), \(refused) refused, \(failed) failed (\(boxes) boxes, \(redactions) redactions, \(metadata))\n"
    }

    /// The serializer behind `json`, swappable so a test can make it fail.
    // test seam; swapped and restored by RunnerTests
    nonisolated(unsafe) static var serialize: (Any) throws -> Data = { object in
        guard JSONSerialization.isValidJSONObject(object) else {
            throw OutputError(message: "--json payload is not a valid JSON object")
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    /// Every caller builds the object from ints, finite doubles and strings, so a failure here is
    /// a programming error, but it is still reported as one: it used to come back as `{}` with
    /// exit 0, which a caller could take for a run with no results, and a precondition prints
    /// nothing in a release build. Callers turn the throw into a stderr line and exit 1.
    public static func json(_ object: Any) throws -> String {
        let d = try serialize(object)
        guard let s = String(data: d, encoding: .utf8) else { throw OutputError(message: "--json payload is not UTF-8") }
        return s + "\n"
    }
}
