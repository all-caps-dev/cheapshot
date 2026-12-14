import Foundation

/// Swift. The Cookie header rule (SECRET): every `name=value` pair on a `Cookie:` line whose
/// value `Validators.secretValue` accepts. Only the value goes; names, separators and the rest
/// of the line stay.
///
/// The Cookie rule has two parts (CHE-132):
/// - Its own pass is ``referencePattern``, a regex that chains each pair to the end of the
///   previous match with `\G` and a `;`. That chain needs a well-formed pair right after every
///   `;`, so a segment with no `=` (`HttpOnly`), an empty segment (`;;`), a JSON value or a value
///   with a space ends it, and the regex alone leaves every later value on the line in the clear.
/// - This hand-written scanner (rules 1 to 11 below with rule 10b, ``chainRanges(in:)``, plus
///   rule 13's loose pairs, rule 14's other sources and rule 15's JSON values, together
///   ``scannerRanges(in:)``) reads past those segments. Its ranges are the rule's late hits (`Rule.lateMatcher`): the redactor replaces
///   them only after every other rule has run. So every later rule reads exactly the text it
///   reads with the regex alone, and a value or tail the scanner takes never hides another
///   rule's cue word (`sid=<v> account; <number>`: BANK_ACCT still finds the number). Through the
///   whole redactor the result hides at least what the regex pass and the rules after it hide,
///   by construction.
///
/// The scanner judges the same head the regex judged and widens a hit from there. That alone is
/// not always a superset of the regex (rule 12 names the case); in the redactor the regex pass
/// covers that case. `CookieChainTests.testScannerCoversTheChainedRegex` checks rules 1 to 11
/// against the regex on seeded input. Rule 10b's second reading and rules 13, 14 and 15 are
/// passes whose ranges are unioned with rules 1 to 11, so they can only add hits;
/// `CookieChainDifferentialTests` checks the result against frozen copies of the scanner before
/// any of them (ce8487d), before rule 14 (85b3121) and before rule 15 (af48ce4).
///
/// Terms, all on UTF-16 units:
/// - WS: Unicode White_Space (U+0009 to U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000 to
///   U+200A, U+2028, U+2029, U+202F, U+205F, U+3000), which is what ICU's `\s` matches
///   (measured on macOS; wider than ICU's documentation says). SP: space or tab. Line end: LF,
///   CR or the end of the text.
/// - Name unit: not WS and not `=` `;` `,` `"`. Value unit: not WS and not `;` `"`.
/// - Closer: `,` `)` `]` `}`. A `"` closes when the next unit is the end, WS, `;` or a closer.
///
/// Rules:
/// 1. Start (cue): `cookie` in ASCII any case, where the `k` may also be the Kelvin sign
///    U+212A (case-insensitive ICU matches it); the unit before it is not an ASCII letter,
///    digit or `_`; the four units before it are not `Set-` in ASCII any case. Then an optional
///    `"` or `'`, SP*, `:`, SP*, an optional `"` or `'`. All cues are found in one pass first.
/// 2. The header's own quote Q: the quote taken after the colon; otherwise, when no quote was
///    taken right after the word, the unit right before `cookie` if it is `"`, `'` or a
///    backtick (`-H 'Cookie: ...'`); otherwise none.
/// 3. Pair: at a position p, the longest run of name units (it may be empty) directly followed
///    by `=`. This wins even when a cue lies inside the name (`Cookie: x-Cookie:=v`). No `=`
///    there: rule 8 from p.
/// 4. Head: after the `=`, if the next unit is `"` and another `"` comes before the line end,
///    the text between them (quoted). Otherwise the longest run of value units, maybe empty,
///    after a `"` that never closes on the line, if one is there (`sid="<v>`: the quote stays),
///    unless that `"` is the header's own closing quote (rule 6d). Inline WS (White_Space,
///    not a line end) right after that `"` is skipped first (`sid=" <v>`, CHE-146 item 5). A head moved this way, or by rule 7's doubled
///    quote, stops at the next cue start; reaching one, it is a hit if accepted and that cue
///    starts its own chain (rule 8 stopped there before the fix).
/// 5. Verdict: `Validators.secretValue` on the head's first 4096 code points (the regex's own
///    cap, so the verdict is the regex's). An accepted head is redacted whole, however long.
/// 6. After an unquoted head, the first that applies:
///    a. rule 9;
///    b. SP* then `;`: an accepted head is one hit, exactly the head; read the next pair after
///       the `;` and SP*;
///    c. SP* then a line end: an accepted head is one hit; the chain ends;
///    d. the head stopped at a `"` that closes: an accepted head is one hit; if Q is `"` the
///       chain ends (the header closed), otherwise rule 8 from after that `"`;
///    e. Q is `'` or a backtick, the head ends with Q followed only by closers, and WS follows
///       the head: an accepted head is one hit, quote included (as the regex did); the chain ends;
///    f. otherwise the segment is malformed. A refused head: no hit, rule 8 from its end. An
///       accepted head takes its tail too: one hit up to the first `;`, line end, next cue
///       start, `"` that closes, or (Q is `'` or a backtick) Q followed by the end, WS or a
///       closer, with trailing WS dropped. So `card=4111 1111...` goes whole, and so do the
///       words after a value on a bare header (`retry=<v> after the timeout`). If the tail
///       stopped at the header's own closing quote the chain ends, otherwise rule 8 from there.
/// 7. After a quoted head: an accepted head is one hit, the inside only (the quotes stay). Then
///    rule 9; else SP* then `;` reads the next pair; else rule 8 from after the closing quote.
///    An empty pair, or one holding only inline WS, followed (after any inline WS and further
///    `"`) by a value unit (`sid=""<v>`, `sid="" <v>`, `sid="""<v>`, `sid=" "<v>`, CHE-146
///    item 6) instead reads that value as rule 4's unquoted head.
///    A head, accepted or not, whose inside ends with `;` or `,`, inline WS*, a name (or none:
///    `; ="`), inline WS*, `=` and inline WS* (`sid="<v> <v>; b="<v2> <v3>`, CHE-149: two
///    dropped closing quotes, so the head's closing quote is b's opening one; NBSP or ideographic
///    space by the `=` and the empty name, CHE-402) also adds b's value: after the closing quote, inline WS and
///    further `"`, up to the first `;`, line end, next cue start, `"` that closes, or the header's
///    own `'` or backtick as 6f stops at it; a hit on that whole stretch (trailing WS dropped)
///    when any of its value runs is accepted, so a short first word from an OCR space does not
///    save the rest. The reading then goes on as above, so this only adds a hit.
/// 8. Resync: from s, look for a `;` before the next cue start and the line end. Found: read a
///    pair after it and SP*. Not found: the chain ends, and a cue at or after s starts its own.
///    A pair is read only right after a cue or a `;`, so prose after a refused value stays.
/// 9. Straddling start: a cue that begins inside a head and ends after it (the head stopped at
///    the cue's own space or quote) is never swallowed. After the head (a hit if accepted),
///    scanning resumes at that cue. Quoted heads the same, for a cue that begins inside the
///    quotes and ends after the closing quote.
/// 10. Cut mode: a head, quoted or not, refused whole and holding a cue start (a URL value
///    `next=https://x/?Cookie:sid=<v>`): everything up to its end is cut. Its piece up to the
///    first cue start is judged alone (a hit if accepted, trailing WS dropped), and scanning
///    resumes at that cue. Inside a cut stretch a head stops at the next cue start too, and no
///    head is judged whole again, so each unit is judged at most twice. A cue inside an
///    accepted head is ignored, as the regex did; rule 10b reads it.
/// 10b. Second reading (CHE-175): when an accepted head, quoted or not, kept a cue start
///    inside it, the text is read again under rules 1 to 11 with rule 10's cut applied to every
///    head that holds a cue start, accepted or refused, and those hits are added to the first
///    reading's (overlaps merged). The nested cue then reads its own value: in
///    `Cookie: sid=" <v> Cookie:=" <v2>"` the quoted head ` <v> Cookie:=` is accepted and its
///    closing quote is the nested pair's opening one, so `<v2>` lay after the head and the
///    first reading never judged it. The first reading is unchanged and a union only adds, so
///    the scanner never redacts less than rules 1 to 11 alone.
/// 11. Output: ranges sorted, disjoint, non-empty, none holding LF or CR, so the rule never
///    joins two lines.
/// 12. Floor, for ``ranges(in:)`` only: every value the regex (``referencePattern``) accepts is
///    added, and ranges that overlap are merged. The redactor does not need it (the regex is the
///    rule's own pass there), so its late hits are ``scannerRanges(in:)``. Rules 1 to 11 alone
///    are not a superset of the regex: when a cut
///    stretch (rule 10) comes from a pair the regex never read (one reached through rule 8),
///    the regex had its own match at a nested cue and judged that head whole, while rule 10
///    cuts it at the next cue: a URL value after `flag;` that holds `?Cookie:sid=` and then a
///    value with `-Cookie:` inside was kept whole, where the regex took that last value. The
///    regex was the rule before and is linear on its own; it runs only when a cue was found.
///    Its values hold no LF or CR, so rule 11 still holds.
/// 13. Loose pairs (CHE-146 items 1 to 4a, CHE-151), a second pass whose ranges are unioned
///    with rules 1 to 11 (and, in ``ranges(in:)``, rule 12), so it never removes a hit. Rules 1
///    to 11 read a pair only right after a cue or a `;` with nothing around `=`; OCR and hand
///    typing also give `a=b, sid=<v>`, `sid = <v>`, `sid= <v>`, `s id=<v>` (a name split by
///    one space) and `a=b sid=<v>` or `a="b" sid=<v>` (a dropped `;`).
///    a. Cues: rule 1's, plus assignment cues (CHE-146 item 4c, `headers['Cookie'] = '...'`,
///       `document.cookie = "..."`): `cookie` under rule 1's word test (the unit before is not
///       an ASCII word unit, the four before are not `Set-`), an optional `"` or `'`, an
///       optional `]`, SP*, one `=` not followed by `=`, SP*, then a required `"`, `'` or
///       backtick, which is Q. Assignment cues are rule 13's only: they are never added to the
///       list rules 1 to 11 read, where a new cue start would shorten main's tails and cut
///       stretches. An assignment cue inside a rule 1 cue's region (13b, worked out with rule 1
///       cues only) is dropped: it is a pair whose name ends in `cookie` (`Cookie: a=b,
///       x-cookie="<v>"`), and cutting the region there would split that pair's name from its
///       value. So every rule 1 region is exactly what it is with no assignment cues.
///    b. Region: from a cue's end to the first of a line end, the next cue's start, or, when
///       the cue has a Q (rule 2), the first Q not right after a backslash whose next unit is
///       the end, WS, `;` or a closer. Regions are disjoint (cues of both kinds never overlap:
///       each is `cookie` followed only by quotes, `]`, SP, `:` or `=`).
///    c. Pair: a run of 1 to 256 name units (or none at a hard boundary, 13d: CHE-606,
///       `Cookie:= <v>`, or right after a value, 13e: CHE-626, `a=1 = <v>`), then `=` whose
///       next unit is not `=`, then an optional single `"`, then the value: the longest run of
///       value units, also stopping at `,` and at the region's end.
///    d. Hard boundary: a name at the region start or after `;` or `,`, each plus inline WS.
///       Inline WS may also stand between the name and `=` and between `=` and the value.
///    e. Soft boundary: a name after inline WS that follows the previous pair's value (or, when
///       13c took an opening `"`, the `"` right after that value: `sid="abc" tok=<v>`), or
///       after exactly one bare word (1 to 256 name units, then inline WS, with no `=` next)
///       that itself starts at a hard boundary or right after a value. The pair must be tight
///       here: nothing between the name, `=` and the value, except that an empty name after a
///       value may have inline WS between its `=` and the value (`a=1 = <v>`, CHE-626).
///       Anywhere else the pass skips to the next `;` or `,` in the region.
///    f. Verdict: rule 5 on the value. An accepted value is one hit, the value only: no tail,
///       no quote. Ranges hold only value units, so rule 11's shape holds after the union.
///       Second reading (CHE-178): at a hard boundary, or for an empty name after a value
///       (`a=1 = " <v>"`), when that value is empty or refused and
///       the text after `=` (and its inline WS) is a run of `"`, `'` and inline WS holding a
///       quote with WS after it (`sid=' <v>`, `sid=' '<v>`, the single-quote twin of rule 4's
///       `sid=" <v>`), the value after the run is judged too, and with its whole comma run when
///       it stopped at a `,` (trailing commas dropped); when the run held a `'`, a closing `'` at
///       the value's end (closers after it too) is dropped. The pass then goes on from the
///       first value's end exactly as before.
///    g. Commas: where rules 1 to 11 judge a head with its commas (`Cookie: sid=abc,<v>`), rule
///       13 stopped at the `,` and judged only `abc` when the same pair sat where no chain reads
///       it: in `document.cookie = "..."` or a rule 14 region, or in a header after a `,` or a
///       dropped `;` (`Cookie: a=b, sid=abc,<v>`, CHE-180). So in every region, when a value stopped at a
///       `,`, the whole run of value units from the value's start
///       (commas included, up to the region end) is judged too, and an accepted run is one hit,
///       merged with the hits inside it. A later pair inside a judged run shares that run's end,
///       so its run is not measured again; while no accepted run reaches that end (the outer run
///       was refused: `next=https://x,sid=abc,<v>`), the later pair's value is judged up to that
///       end too, and once one is accepted the pairs after it are inside its hit. At most K = 4
///       inner pairs per run are judged that way (``innerPairCap``): each verdict reads up to
///       4096 code points, and judging every pair of a long refused run (`a=/x/y,` repeated)
///       cost about 300 times 9f00428's time. The cap's own worst case is many short refused
///       runs of more than K pairs each, measured at 400k units: K = 4 about 3 to 3.6 times
///       9f00428 (K = 16: about 8.6). Past the cap an inner pair is judged only at its own
///       comma, as before this rule, so a run whose secret pair comes after 4 refused inner
///       pairs (`next=https://x,` then 4 `a=https://y,` then `sid=abc,<v>`) is left to 13h,
///       which judges that pair up to its next pair or URL, or up to the run's end. In a rule 1
///       region the run's trailing commas are dropped before the verdict, and a run that is
///       only trailing commas is not judged, so the list shape `Cookie: a=b, theme=light,
///       lang=en` keeps `light`; an assignment region keeps
///       them, as #80 did. A run of words after a `,` is judged whole now (`Cookie: a=b,
///       theme=dark,light`), as main judges `Cookie: theme=dark,light`.
///    h. Up to the next pair (CHE-181): in a refused run (`sid=abc,<v>,ret=https://z`: the URL
///       refused it), every pair's value is judged again up to the `,` before the run's first
///       later piece that starts a pair as 13c reads it (so not `<v>==` padding) or holds `://`,
///       or up to the run's end when no such piece follows, trailing commas dropped, when the value's own piece holds no `://` and that prefix
///       reaches past it and past the last prefix judged; an accepted prefix is one more hit.
///       Those pieces are listed once per refused run; each pair then moves a pointer forward.
/// 14. Other sources (CHE-176, CHE-177): rule 13's pairs (13c to 13h, with 13g as for an
///    assignment cue, since no chain reads these regions either) in regions that follow cues of
///    their own. Rule 14 is a separate pass over its own cue list, unioned with the rest: its
///    cues never cut a rule 13 region, and no other rule reads them.
///    a. curl's cookie flags: `-b` or `--cookie`, starting a shell word (the text start or WS
///       before it), SP+ (or, for `--cookie=`, nothing; and `\` with a line break may follow the
///       SP+), then a quote Q (`'`, `"`, bash's `$'` or cmd's `^"`): the region is rule 13b's for
///       that Q. Unquoted, the region is one shell word: up to the first WS that has no `\`
///       before it and is outside any `'` or `"` opened in the word (that quote runs to its
///       close), and never past a line end (CHE-402). `-b` is shared with other tools (`git checkout -b`, `sed -b`,
///       `grep -b`). When `curl` (any case) came earlier in the same command (the line, or lines
///       joined by a trailing `\`, `^` or backtick), a short-flag cluster ending in `b` counts
///       (`-sSLb`), the value may follow the flag with no space (`-b'...'`), and the argument is
///       read whatever its first pair is (a backtick continues a line only after a space, as in
///       PowerShell, not after Markdown's inline `curl`). There an unquoted value may also be
///       attached (CHE-199): curl takes the rest of a short-flag word as `-b`'s value, so after
///       the word's first `b` a tight pair (as below) opens a one-word region (`-bsid=<v>`,
///       `-sSLbsid=<v>`, `-b_ga=<v>`, and `-b-sid=<v>`, where the name may start with `-`), unless
///       one of curl's value-taking short flags (`-o`, `-d`, `-H`, `-u` and the rest) comes before
///       that `b`, and unless an unquoted `|`, `&&` or `;` came between `curl` and the word
///       (`curl -O <url> && go test -bench=<v>` stays; a doubt about the quoting
///       around a separator keeps the reading on, and a quote open on a line that is not blank
///       stays open past its end). CHE-402: the name may start with `^`, `[`, `:` or a backtick
///       (`-b^sid=<v>`); the whole flag word may be quoted (`"-bsid=<v>; t=<v2>"`, then the
///       region is rule 13b's for that quote); the flag may end its line with `\` (`-b\⏎sid=<v>`,
///       read as a value after SP+ is); a glued `|` stays in the attached word's region, as on
///       main (`-bsid=<v>|jq .` masks `|jq`). CHE-482 leaves a trailing unquoted `&` or `&&` visible
///       on a simple attached pair only when the value before it is independently accepted. curl's no-value short flags that are not letters (`0` to `4`, `6`, `#`, `:`)
///       count as letters in a short-flag word (`-s4bsid=<v>`, `-4b '<pairs>'`). These CHE-199 cues are a second cue list, read on its own and
///       unioned, so they never cut a region the first list reads. Without `curl`, only a lone `-b` and
///       SP+ counts, the value must be quoted, and it must open with a tight pair (1 to 256 name units, none of
///       `/ : ? @ \ ' $ ( ) [ ] { } < >`, the first not `-`, then `=` not followed by `=`).
///    b. The header name as a quoted call argument: `cookie` (rule 1's word) with the same
///       quote on both sides, SP*, `,`, SP* with at most one line end, an opening quote Q
///       (`'`, `"` or a backtick): `setRequestHeader('Cookie', '<pairs>')`, `Header.Set("Cookie", "<pairs>")`. The region
///       is rule 13b's for that Q.
/// 15. JSON values (CHE-146 item 4b), one more pass over rule 13's cues and over rule 14's,
///    unioned with the rest, so it only adds. Main judged `prefs={"sid":"<v>"}` as one head
///    that the validator refused, and the chain read on past it, so the secret inside stayed.
///    a. Pair: in a cue's region (13b), at the region start or after `;`, `,` or inline WS, 1 to
///       256 name units, inline WS, `=` not followed by `=`, inline WS, an optional `"`, then
///       `{` or `[`.
///    b. Value: from that bracket to its matching close bracket, counting `{` `[` against `}`
///       `]` outside JSON strings. A string opens with `"` (a backslash escapes the next unit)
///       or, written inside a string literal (`document.cookie = "p={\"a\":1}"`), with `\"`,
///       closing at a `"` after a run of backslashes of length 1, 5, 9 and so on; after a run of
///       3, 7 and so on (`\\\"`) the `"` is an escaped quote inside it. The value may
///       run past the next cue's start. Unbalanced, it ends at a `;` outside a string, the
///       header's closing quote when Q is `'` or a backtick, an unescaped `"` that closes (13b)
///       inside an escaped string, the first WS for rule 14's unquoted flag, or the line end,
///       whichever comes first; a string that never closes runs to the line end (fails closed).
///    c. Hit: the value whole, with no verdict, trailing inline WS dropped, when it holds an
///       ASCII letter, digit or `_` or a non-ASCII unit that is not WS (`{}` and `[]` stay).
///       The cost: a value with nothing secret in it goes too (`prefs={"theme":"dark"}`).
///    d. Two readings, unioned (PR #135 review): 15a to 15c as written above, and the same with
///       15e's widenings. The first is rule 15 as it first landed, so the second only adds.
///    e. Widened reading. Each change ends a value later or finds one more pair:
///       1. The close ends the value only when a value end follows it: the text or line end, WS,
///          `;`, `,` or the header's closing quote Q (as 13b reads it), after the pair's own
///          opening `"` or `\"` closes, if it had one. Otherwise (`p={"a":1}.<v>`,
///          `p={"a":1}{"sid":"<v>"}`) the tail starts: no close ends the value any more, and it
///          ends as an unbalanced value does, at a `;` outside a string, Q outside a string (also
///          when Q is `"`) or the line end.
///       2. Brackets match as a stack: a `]` for a `{` (or `}` for `[`) never closes it and
///          starts the tail (`p={"a":1],"sid":"<v>"}`).
///       3. Rule 14's unquoted flag: WS ends the value only in the tail with every bracket
///          closed, outside a string, so `-b p={"sid": "<v>"} url` is masked to its `}` and an
///          unbalanced one runs to a `;` outside a string or the line end.
///       4. Inside an escaped string (`\"`), an unescaped `"` ends the value only when Q is `"`
///          or the pair opened with `"` or `\"`; under a `'` header it is text in the string.
///       5. The value may open after an escaped `\"` as well as a `"` (`prefs=\"{...}\"` in a
///          string literal), and after express's `j:` (cookie-parser's JSON cookie,
///          `prefs=j:{"sid":"<v>"}`), which is masked with it. 15c's test still reads from the
///          bracket, so `j:{}` stays.
///       6. A value that runs past later cues leaves its own cue reading on to the first cue past
///          the value: a cue inside a JSON string (`a={"h":"Cookie: "}; b="x"; c={...}`) never
///          takes over the region with its own Q.
///
/// Linear: one forward pass over the precomputed cue list. Rule 3 reads a name's end from a
/// table built in one backward pass, so a run of cues with no space between them
/// (`Cookie:Cookie:...`) is not read again from every later cue. The `;` search in rule 8 never
/// looks past the next cue start (`Cookie: ` repeated would be quadratic without that bound). A
/// failed closing-quote search in rule 4 runs to the line end, and the next one on that line
/// would have to start at a `"` it already passed, so it fails at most once per line. Verdict
/// input is capped at 4096 code points. Rule 10b's second reading is one more such pass, run
/// only when the first kept a cue inside an accepted head. Rule 13 reads each region once,
/// forward (finding the region's end is a second forward read of the same units, a third for
/// rule 1 regions when assignment cues are filtered, and 13g's whole runs a fourth, since each
/// run is measured once), and regions are disjoint, so it adds a constant number of reads per
/// unit. 13g's verdicts for the pairs inside a refused run are at most K per run, each reading
/// at most 4096 code points and no more than the run, so they add at most K reads per unit.
/// 13f's second reading reads ahead from a pair once, over a run of quotes and inline WS and
/// then one value, only at a hard boundary whose first value was empty or refused. Rule 14 finds
/// its cues in one forward pass (a line's last unit is carried forward, never looked back for)
/// and reads its own disjoint regions the same way. Rule 15 walks each region forward and reads
/// each JSON value once; a value that runs past the next cue moves that region's start to the
/// value's end, so no unit is read again. Its two readings (15d) make that twice; 15e's tail
/// and bracket stack are read in the same forward walk, and 15e.6 moves the region's end only
/// forward.
/// 13h lists a refused run's pieces once and judges at most one prefix per pair, only when its
/// end moves past the last one's (each stop piece's cut worked out once); a prefix ends before
/// the next pair's piece, so prefixes barely overlap and its verdicts read each unit a constant
/// number of times.
///
/// With the floor (rule 12), ``ranges(in:)`` is a superset of the regex by construction, also for
/// values longer than 4096 code points, where the regex resumed mid-value.
public enum CookieChain {
    /// Commands that run a later argument as the program. After `|` or `&&`, where main already
    /// ended the attached reading, a command that starts with one of these may still be curl for
    /// cmd's reading of digit clusters (CHE-482). An unlisted command keeps that reading off only
    /// up to its first other argument, which may be the program (`gtimeout 5 "$C"`: Astra review).
    static let launchers: Set<String> = [
        "env", "command", "exec", "sudo", "xargs", "nohup", "time", "nice", "timeout", "doas",
        "setsid", "stdbuf", "ionice", "taskset", "chrt", "caffeinate", "unbuffer", "builtin",
        "eval", "su", "runuser", "pkexec", "run-one", "chroot", "flock", "watch", "parallel",
        "proxychains", "torsocks", "strace", "ltrace", "valgrind", "firejail", "arch",
        // Shells, remote and Windows launchers take the command as a later (often quoted)
        // argument: `bash -c "$CURL -bsid=<v>"`, `cmd /c "%CURL% ..."` (Neon review).
        "sh", "bash", "dash", "zsh", "ksh", "fish", "cmd", "pwsh", "powershell", "start", "call",
        "ssh",
    ]

    /// Commands that never run a later argument as a program. After `|`, `&&` or a background
    /// `&` (and inside a wrapper quote), where main kept the attached reading, only one of these
    /// ends curl's command (CHE-482). Any other word may launch curl from
    /// a later argument (`& gtimeout 5 "$C" -bsid=<v>`, `| retry $C ...`), and no list of
    /// launchers can be complete, so the narrowing fails closed (bot review on #338).
    static let plainCommands: Set<String> = [
        "echo", "printf", "cat", "tail", "head", "grep", "egrep", "fgrep", "jq", "sleep", "wait",
        "tee", "wc", "sort", "uniq", "cut", "tr", "ls", "mkdir", "touch", "cp", "mv", "rm", "kill",
        "true", "false", "git", "go", "less", "more", "diff", "base64", "pbcopy", "open",
    ]

    /// A cookie value: quoted, or up to the next ";" or whitespace. Either may be empty
    /// (`foo=;`, `foo="";`). Set-Cookie still uses it in its regex; here it is half of
    /// ``referencePattern``.
    static let valuePattern = #"(?:"([^"\r\n]{0,4096})"|([^;\s"]{0,4096}))"#

    /// The Cookie rule's own pass, as its `pattern`: the chained regex, unchanged from before the
    /// scanner, so it is also the key `Redactor` uses to tell a builtin, the floor in
    /// ``ranges(in:)`` and the oracle for the superset test. The first pair follows "Cookie:";
    /// each later one is chained with \G (the end of the previous match) and a ";". The scanner
    /// adds its hits as late hits, after every rule.
    public static let referencePattern =
        #"(?:(?<!Set-)\bCookie["']?[ \t]*:[ \t]*["']?|\G(?<=.)[ \t]*;[ \t]*)[^\s=;,"]{1,256}="# + valuePattern

    /// Swift: one cue (rule 1). `start` is the `c` of `cookie`, `end` is just after the cue,
    /// `quote` is Q (rule 2). `assigned` marks a region no chain reads: rule 13a's assignment
    /// cues and rule 14's (13g keeps a run's trailing commas there). `bareWord` (rule 14's unquoted curl flag) ends the cue's region
    /// at the first WS, as the shell ends the argument.
    private struct Cue {
        let start: Int; let end: Int; let quote: UInt16?; var assigned = false; var bareWord = false
        var trailingAmp: Int?
    }

    private static let dq: UInt16 = 0x22, sq: UInt16 = 0x27, backtick: UInt16 = 0x60
    private static let semi: UInt16 = 0x3B, eq: UInt16 = 0x3D, comma: UInt16 = 0x2C, colon: UInt16 = 0x3A
    private static let backslash: UInt16 = 0x5C

    /// Unicode White_Space, which is what ICU's `\s` matches.
    private static func isWS(_ c: UInt16) -> Bool {
        switch c {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: return true
        default: return false
        }
    }
    private static func isLineBreak(_ c: UInt16) -> Bool { c == 0x0A || c == 0x0D }
    private static func isSP(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }
    /// White_Space that is not a line end: what OCR leaves between a dangling quote and a value
    /// (space, tab, NBSP, ideographic space). A value unit stops at any of them.
    private static func isInlineWS(_ c: UInt16) -> Bool { isWS(c) && !isLineBreak(c) }
    private static func isNameUnit(_ c: UInt16) -> Bool { !isWS(c) && c != eq && c != semi && c != comma && c != dq }
    private static func isValueUnit(_ c: UInt16) -> Bool { !isWS(c) && c != semi && c != dq }
    /// ASCII word character. Never narrower than ICU's `\b` word class, so a cue the regex
    /// found is never refused here.
    private static func isASCIIWord(_ c: UInt16) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
    }
    private static func isCloser(_ c: UInt16) -> Bool { c == comma || c == 0x29 || c == 0x5D || c == 0x7D }
    private static func asciiLower(_ c: UInt16) -> UInt16 { (c >= 0x41 && c <= 0x5A) ? c + 32 : c }

    /// Swift: every cue in the text, left to right (rules 1 and 2).
    private static func cues(in u: [UInt16]) -> [Cue] {
        var out: [Cue] = []
        let n = u.count
        let word = Array("cookie".utf16)
        var i = 0
        while i + 6 <= n {
            defer { i += 1 }
            guard asciiLower(u[i]) == word[0] else { continue }
            var isWord = true
            for k in 1..<6 {
                let c = u[i + k]
                // The fourth letter, `k`, may be the Kelvin sign.
                let ok = k == 3 ? (asciiLower(c) == word[3] || c == 0x212A) : asciiLower(c) == word[k]
                if !ok { isWord = false; break }
            }
            guard isWord else { continue }
            if i > 0, isASCIIWord(u[i - 1]) { continue }
            if i >= 4, asciiLower(u[i - 4]) == 0x73, asciiLower(u[i - 3]) == 0x65,
               asciiLower(u[i - 2]) == 0x74, u[i - 1] == 0x2D { continue }        // "Set-"
            var j = i + 6
            var quotedWord = false
            if j < n, u[j] == dq || u[j] == sq { j += 1; quotedWord = true }
            while j < n, isSP(u[j]) { j += 1 }
            guard j < n, u[j] == colon else { continue }
            j += 1
            while j < n, isSP(u[j]) { j += 1 }
            var q: UInt16?
            if j < n, u[j] == dq || u[j] == sq {
                q = u[j]; j += 1
            } else if !quotedWord, i > 0, u[i - 1] == dq || u[i - 1] == sq || u[i - 1] == backtick {
                q = u[i - 1]
            }
            out.append(Cue(start: i, end: j, quote: q))
        }
        return out
    }

    /// Swift: the verdict (rule 5) on `u[a..<b]`, cut to its first 4096 code points.
    private static func accepts(_ u: [UInt16], _ a: Int, _ b: Int) -> Bool {
        var end = a, codePoints = 0
        while end < b, codePoints < 4096 {
            end += 1
            // A surrogate pair is one code point.
            if end < b, u[end] >= 0xDC00, u[end] <= 0xDFFF { end += 1 }
            codePoints += 1
        }
        return Validators.secretValue(String(decoding: u[a..<end], as: UTF16.self))
    }

    /// Swift: ``referencePattern`` compiled once. `Redactor` compiles the same pattern for the
    /// Cookie rule and skips the rule when it does not compile, so this is never nil while the
    /// rule runs.
    private static let referenceRegex = try? NSRegularExpression(pattern: referencePattern, options: [.caseInsensitive])

    /// Swift: rule 12. What the old regex redacted: the first capture group that took part in
    /// each match, kept when `Validators.secretValue` accepts it.
    private static func referenceValues(in text: String) -> [NSRange] {
        guard let re = referenceRegex else { return [] }
        let ns = text as NSString
        var out: [NSRange] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var group: NSRange?
            for i in 1..<m.numberOfRanges where m.range(at: i).location != NSNotFound { group = m.range(at: i); break }
            guard let g = group, g.length > 0, Validators.secretValue(ns.substring(with: g)) else { continue }
            out.append(g)
        }
        return out
    }

    /// Swift: two sorted lists of ranges as one sorted list, overlapping ranges merged.
    private static func union(_ a: [NSRange], _ b: [NSRange]) -> [NSRange] {
        var out: [NSRange] = []
        for r in (a + b).sorted(by: { $0.location < $1.location }) {
            if let last = out.last, r.location < NSMaxRange(last) {
                out[out.count - 1] = NSRange(location: last.location, length: max(NSMaxRange(last), NSMaxRange(r)) - last.location)
            } else {
                out.append(r)
            }
        }
        return out
    }

    /// The Cookie values to redact, as UTF-16 ranges into `text`. See the rules above.
    public static func ranges(in text: String) -> [NSRange] {
        let u = Array(text.utf16)
        let cues = cues(in: u)
        let loose = looseAndSourceRanges(u, cues)
        // The regex's cue is never wider than rule 1's, so with no rule 1 cue it finds nothing
        // either, and neither do rules 1 to 11: only rules 13 and 14 can have hits.
        if cues.isEmpty { return loose }
        return union(union(chainRanges(u, cues), loose), referenceValues(in: text))
    }

    /// Swift: rules 1 to 11 (and 10b), 13, 14 and 15, with no floor: the Cookie rule's late hits
    /// (its own regex pass already holds the floor's values).
    static func scannerRanges(in text: String) -> [NSRange] {
        let u = Array(text.utf16)
        let cues = cues(in: u)
        let loose = looseAndSourceRanges(u, cues)
        if cues.isEmpty { return loose }
        return union(chainRanges(u, cues), loose)
    }

    /// Swift: rule 13 over rule 1's cues and the assignment cues, unioned with rule 14 over its
    /// own cues, and rule 15 over both cue lists. Rule 14 is a separate pass so its cues never
    /// cut a rule 13 region: rule 13's output is exactly what it is without rule 14, and the
    /// union only adds. Rule 15 is unioned the same way, so it only adds too.
    private static func looseAndSourceRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        let looseCues = withAssignmentCues(u, cues)
        var loose: [NSRange] = []
        if !looseCues.isEmpty {
            loose = union(union(looseRanges(u, looseCues), jsonRanges(u, looseCues)), escapedQuoteRanges(u, looseCues))
        }
        // CHE-199's cues (an attached `-bsid=<v>`, curl's digit flags in a cluster) are a second
        // cue list, read on its own and unioned, so a new cue never cuts a region the first list
        // reads (`("Cookie", "note='' -bsid=` keeps main's hit): differential fuzz, case 49834.
        var source: [NSRange] = []
        for attached in [false, true] {
            let (all, kept, keptWord) = sourceCues(in: u, attached: attached)
            for reading in [all, kept, keptWord] where !reading.isEmpty {
                let pairs = union(looseRanges(u, reading), jsonRanges(u, reading))
                source = union(source, union(pairs, escapedQuoteRanges(u, reading)))
            }
        }
        return union(loose, source)
    }

    /// Swift: rule 15 (CHE-146 item 4b), JSON values, over the given cues (sorted by start, as
    /// ``withAssignmentCues(_:_:)`` and ``sourceCues(in:)`` return them): two readings, unioned
    /// (15d). The first is rule 15 as it first landed; the second adds 15e's widenings. Each
    /// only adds, so the second can never cost a value the first masked. CHE-474 adds a third,
    /// 15f (`loose`), unioned the same way.
    private static func jsonRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        union(union(jsonPass(u, cues, widened: false), jsonPass(u, cues, widened: true)),
              jsonPass(u, cues, widened: true, loose: true))
    }

    /// Swift: one reading of rule 15. Inside a cue's region, a pair whose value opens with `{`
    /// or `[` has that value masked whole, with no verdict. `pos` is the furthest unit a JSON
    /// value reached; a value may run past the next cue's start, and the next region then
    /// starts there, so every unit is read a constant number of times. `widened` (15e): a value
    /// that runs past later cues leaves this cue reading on to the next cue past the value, so
    /// a cue inside a JSON string (`a={"h":"Cookie: "}`) never takes over the region.
    /// `loose` (15f, CHE-474, with `widened`): a pair may also start right after a `"`
    /// (`a="b"p={...}`), and ``jsonValue`` takes looser openings.
    private static func jsonPass(_ u: [UInt16], _ cues: [Cue], widened: Bool, loose: Bool = false) -> [NSRange] {
        let n = u.count
        var out: [NSRange] = []
        var pos = 0
        for (k, cue) in cues.enumerated() {
            var next = k + 1
            var limit = next < cues.count ? cues[next].start : n
            var p = max(cue.end, pos)
            while p < limit, !regionCloses(u, cue, at: p) {
                // 15a: a pair may start at the region start or after `;`, `,` or inline WS.
                let atBoundary = p == cue.end || u[p - 1] == semi || u[p - 1] == comma || isInlineWS(u[p - 1])
                    || (loose && u[p - 1] == dq)
                if atBoundary, let (m, v, e) = jsonValue(u, cue, at: p, limit: limit, widened: widened, loose: loose) {
                    // 15c: drop trailing inline WS (an unbalanced value cut at `;` or a quote),
                    // and skip a value with nothing in it but brackets and punctuation (`{}`).
                    var b = e
                    while b > v, isInlineWS(u[b - 1]) { b -= 1 }
                    if (v..<b).contains(where: { isASCIIWord(u[$0]) || (u[$0] >= 0x80 && !isWS(u[$0])) }) {
                        out.append(NSRange(location: m, length: b - m))
                    }
                    p = e
                    pos = max(pos, e)
                    if widened {
                        // 15e: the cues the value swallowed read nothing (their regions end
                        // before `pos`); this cue reads on to the first cue past the value.
                        while next < cues.count, cues[next].start < p { next += 1 }
                        limit = next < cues.count ? cues[next].start : n
                    }
                    continue
                }
                p += 1
            }
            pos = max(pos, p)
        }
        return out
    }

    /// Swift: 13b's region end test at one unit, outside a JSON value: a line end, the first WS
    /// for rule 14's unquoted flag, or the header's own closing quote Q (as ``regionEnd``).
    private static func regionCloses(_ u: [UInt16], _ cue: Cue, at i: Int) -> Bool {
        if isLineBreak(u[i]) { return true }
        if cue.bareWord { return isWS(u[i]) }
        return quoteCloses(u, cue, at: i)
    }

    /// Swift: `u[i]` is the cue's Q, not right after a backslash, and the next unit is the end,
    /// WS, `;` or a closer (13b).
    private static func quoteCloses(_ u: [UInt16], _ cue: Cue, at i: Int) -> Bool {
        guard let q = cue.quote, u[i] == q, i == 0 || u[i - 1] != backslash else { return false }
        return i + 1 >= u.count || isWS(u[i + 1]) || u[i + 1] == semi || isCloser(u[i + 1])
    }

    /// Swift: how a JSON pair's value opened before its bracket: bare, after `"`, or (15e only)
    /// after an escaped `\"`, or (15f only) after `'`.
    private enum JSONOpener { case bare, quote, escapedQuote, singleQuote }

    /// Swift: 15a, a pair at `p` whose value is JSON: 1 to 256 name units, inline WS, `=` not
    /// followed by `=`, inline WS, an optional `"`, then `{` or `[`. `widened` (15e) also takes
    /// an escaped `\"` in place of the `"`, and express's `j:` prefix before the bracket.
    /// Returns where the mask starts (the bracket, or the `j` of `j:`), the bracket, and the
    /// value's end (15b), or nil when the pair is not there.
    /// `loose` (15f, CHE-474) also takes a `'` opener, and inline WS after the opening quote
    /// and after `j:`.
    private static func jsonValue(_ u: [UInt16], _ cue: Cue, at p: Int, limit: Int, widened: Bool,
                                  loose: Bool = false) -> (Int, Int, Int)? {
        let n = u.count
        func isOpen(_ i: Int) -> Bool { i < limit && (u[i] == 0x7B || u[i] == 0x5B) }
        var j = p
        while j < limit, j - p <= 256, isNameUnit(u[j]), !quoteCloses(u, cue, at: j) { j += 1 }
        guard j > p, j - p <= 256 else { return nil }
        while j < limit, isInlineWS(u[j]) { j += 1 }
        guard j < limit, u[j] == eq, !(j + 1 < n && u[j + 1] == eq) else { return nil }
        j += 1
        while j < limit, isInlineWS(u[j]) { j += 1 }
        if !widened {
            if j + 1 < limit, u[j] == dq, isOpen(j + 1) { j += 1 }
            guard isOpen(j) else { return nil }
            return (j, j, jsonEnd(u, cue, from: j, opener: .quote, widened: false))
        }
        var opener = JSONOpener.bare
        // 15f: inline WS skipped after an opening quote and after `j:`; 15e skips none.
        func gap(_ i: Int) -> Int {
            var k = i
            if loose { while k < limit, isInlineWS(u[k]) { k += 1 } }
            return k
        }
        // `j:` may follow the quote: `"j:{`. A quote or `j:` counts only with a bracket after it.
        func opensAt(_ i: Int) -> Bool { isOpen(i) || (i + 2 < limit && u[i] == 0x6A && u[i + 1] == 0x3A && isOpen(gap(i + 2))) }
        if j + 1 < limit, u[j] == dq, opensAt(gap(j + 1)) {
            opener = .quote; j = gap(j + 1)
        } else if j + 2 < limit, u[j] == backslash, u[j + 1] == dq, opensAt(gap(j + 2)) {
            opener = .escapedQuote; j = gap(j + 2)
        } else if loose, j + 1 < limit, u[j] == sq, opensAt(gap(j + 1)) {
            opener = .singleQuote; j = gap(j + 1)
        }
        let m = j
        if !isOpen(j), opensAt(j) { j = gap(j + 2) }
        guard isOpen(j) else { return nil }
        return (m, j, jsonEnd(u, cue, from: j, opener: opener, widened: true))
    }

    /// Swift: 15e, a value end at `j`, just after a JSON value's close bracket. After inline WS:
    /// the text end, a line end, `;` or the header's closing quote Q; or a `,` and then (after
    /// inline WS) one of those or a `name=` pair (``pairFollows``). WS alone, or a `,` before
    /// anything else (more JSON, `sid:<v>`), is no end, so the value runs on as the tail (PR
    /// #135 second review). For rule 14's unquoted flag the first WS still ends it: the shell
    /// word ends there. A value that opened after `"` (or `\"`) may close it first:
    /// `p="{...}"; ...`.
    private static func endsValue(_ u: [UInt16], _ cue: Cue, at j0: Int, opener: JSONOpener) -> Bool {
        let n = u.count
        var j = j0
        if opener == .quote, j < n, u[j] == dq {
            j += 1
        } else if opener == .escapedQuote, j + 1 < n, u[j] == backslash, u[j + 1] == dq {
            j += 2
        } else if opener == .singleQuote, j < n, u[j] == sq {
            j += 1
        }
        if j < n, cue.bareWord, isWS(u[j]) { return true }
        func hardEnd(_ k: Int) -> Bool { k >= n || isLineBreak(u[k]) || u[k] == semi || quoteCloses(u, cue, at: k) }
        while j < n, isInlineWS(u[j]) { j += 1 }
        if hardEnd(j) { return true }
        guard u[j] == comma else { return false }
        j += 1
        while j < n, isInlineWS(u[j]) { j += 1 }
        return hardEnd(j) || pairFollows(u, cue, at: j)
    }

    /// Swift: 15e, a `name=` pair at `j`: 1 to 256 name units (no bracket, and not Q closing),
    /// inline WS, then `=` not followed by `=`.
    private static func pairFollows(_ u: [UInt16], _ cue: Cue, at j0: Int) -> Bool {
        let n = u.count
        var j = j0
        while j < n, j - j0 <= 256, isNameUnit(u[j]), !isBracket(u[j]), !quoteCloses(u, cue, at: j) { j += 1 }
        guard j > j0, j - j0 <= 256 else { return false }
        while j < n, isInlineWS(u[j]) { j += 1 }
        return j < n && u[j] == eq && !(j + 1 < n && u[j + 1] == eq)
    }

    /// Swift: `{`, `[`, `}` or `]`.
    private static func isBracket(_ c: UInt16) -> Bool { c == 0x7B || c == 0x5B || c == 0x7D || c == 0x5D }

    /// Swift: 15b, where a JSON value that opens at `v` ends: just after its matching close
    /// bracket, counting `{` `[` against `}` `]` outside strings. A plain string opens with `"`
    /// and a backslash escapes the next unit in it; a string written inside a string literal
    /// (`document.cookie = "p={\"a\":1}"`) opens with `\"`. In it a run of backslashes before a
    /// `"` is read whole: a length of 1, 5, 9 and so on closes the string (`\"`), 3, 7 and so on
    /// is an escaped quote inside it (`\\\"`, skipped), and an even length leaves the `"` as the
    /// literal's own quote, which ends the value only when it closes as 13b says. Unbalanced, it
    /// ends at the first of: a `;` outside a string, the header's own closing quote Q when it
    /// is `'` or a backtick, outside a string (or, inside an escaped string, an unescaped `"`
    /// that closes as 13b says), the first WS for rule 14's unquoted flag, or a line end. A `"` outside a string always opens one, even when Q is `"`, so a
    /// string that never closes runs to the line end (fails closed). It never ends at the next
    /// cue's start.
    ///
    /// `widened` (15e) changes three things, each only later: (1) brackets are matched as a
    /// stack, so `]` never closes `{`; a close that does not match its opener, and a matching
    /// close with no value end after it (``endsValue``), start the tail, where no close ends
    /// the value any more and it ends as an unbalanced value does (Q outside a string ends the
    /// tail even when Q is `"`); (2) for rule 14's unquoted flag, WS ends the value only in the
    /// tail with every bracket closed, outside a string; (3) inside an escaped string, the
    /// unescaped `"` ends the value only when Q is `"` or the pair opened with `"` or `\"`.
    private static func jsonEnd(_ u: [UInt16], _ cue: Cue, from v: Int, opener: JSONOpener, widened: Bool) -> Int {
        let n = u.count
        let open1: UInt16 = 0x7B, open2: UInt16 = 0x5B, close1: UInt16 = 0x7D, close2: UInt16 = 0x5D
        var depth = 0, i = v
        var inString = false, escaped = false
        // 15e: the open brackets, innermost last, and whether the tail has started.
        var stack: [UInt16] = [], tail = false
        let strayQuoteEnds = !widened || cue.quote == dq || opener != .bare
        while i < n {
            let c = u[i]
            if isLineBreak(c) { return i }
            if inString {
                if escaped {
                    if c == backslash {
                        var k = i
                        while k < n, u[k] == backslash { k += 1 }
                        let run = k - i
                        if k < n, u[k] == dq, run % 2 == 1 {
                            // Swift: an odd run escapes the quote in the literal. Runs of 1, 5,
                            // 9 leave an even number of JSON backslashes, so the quote closes the
                            // JSON string; runs of 3, 7 leave an odd number (`\\\"` is JSON's
                            // `\"`), so it is a quote inside the string and is skipped here,
                            // never judged by the literal-end test below.
                            if run % 4 == 1 { inString = false }
                            i = k + 1
                        } else {
                            // An even run is backslashes only; a `"` after it is the literal's
                            // own, judged below.
                            i = k
                        }
                        continue
                    }
                    // An unescaped `"` ends the string literal itself, and with it the value.
                    if strayQuoteEnds, c == dq, i + 1 >= n || isWS(u[i + 1]) || u[i + 1] == semi || isCloser(u[i + 1]) { return i }
                } else {
                    // A backslash escapes the next unit, but never a line end (rule 11).
                    if c == backslash, i + 1 < n, !isLineBreak(u[i + 1]) { i += 2; continue }
                    if c == dq { inString = false }
                }
                i += 1
                continue
            }
            if tail, quoteCloses(u, cue, at: i) { return i }
            switch c {
            case open1, open2:
                depth += 1
                if widened { stack.append(c) }
            case close1, close2:
                depth -= 1
                if !widened {
                    if depth == 0 { return i + 1 }
                } else if let top = stack.last, top == (c == close1 ? open1 : open2) {
                    stack.removeLast()
                    if stack.isEmpty, !tail {
                        if endsValue(u, cue, at: i + 1, opener: opener) { return i + 1 }
                        tail = true
                    }
                } else {
                    tail = true
                }
            case dq:
                inString = true; escaped = false
            case backslash where i + 1 < n && u[i + 1] == dq:
                inString = true; escaped = true
                i += 2
                continue
            case semi:
                return i
            default:
                if cue.bareWord, isWS(c), !widened || (tail && stack.isEmpty) { return i }
                if quoteCloses(u, cue, at: i) { return i }
            }
            i += 1
        }
        return n
    }

    /// Swift: rules 1 to 11 with rule 10b, and no rule 13, kept reachable so
    /// `testScannerCoversTheChainedRegex` can still aim at exactly these rules.
    static func chainRanges(in text: String) -> [NSRange] {
        let u = Array(text.utf16)
        let cues = cues(in: u)
        if cues.isEmpty { return [] }
        return chainRanges(u, cues)
    }

    /// Swift: rule 13a's assignment cues, left to right: `cookie`, an optional quote and `]`,
    /// `=` (not `==`), and a required opening quote Q. Rule 1's word test is repeated here
    /// rather than shared, so ``cues(in:)`` (rule 1) stays exactly as it was.
    private static func assignmentCues(in u: [UInt16]) -> [Cue] {
        var out: [Cue] = []
        let n = u.count
        let word = Array("cookie".utf16)
        var i = 0
        while i + 6 <= n {
            defer { i += 1 }
            guard asciiLower(u[i]) == word[0] else { continue }
            var isWord = true
            for k in 1..<6 {
                let c = u[i + k]
                // The fourth letter, `k`, may be the Kelvin sign, as in rule 1.
                let ok = k == 3 ? (asciiLower(c) == word[3] || c == 0x212A) : asciiLower(c) == word[k]
                if !ok { isWord = false; break }
            }
            guard isWord else { continue }
            if i > 0, isASCIIWord(u[i - 1]) { continue }                       // `set_cookie`
            if i >= 4, asciiLower(u[i - 4]) == 0x73, asciiLower(u[i - 3]) == 0x65,
               asciiLower(u[i - 2]) == 0x74, u[i - 1] == 0x2D { continue }        // "Set-"
            var j = i + 6
            if j < n, u[j] == dq || u[j] == sq { j += 1 }                     // `['Cookie'`
            if j < n, u[j] == 0x5D { j += 1 }                                  // `]`
            while j < n, isSP(u[j]) { j += 1 }
            guard j < n, u[j] == eq, !(j + 1 < n && u[j + 1] == eq) else { continue }   // `=`, not `==`
            j += 1
            while j < n, isSP(u[j]) { j += 1 }
            guard j < n, u[j] == dq || u[j] == sq || u[j] == backtick else { continue }
            out.append(Cue(start: i, end: j + 1, quote: u[j], assigned: true))
        }
        return out
    }

    /// Swift: rule 1's cues and the assignment cues as one list sorted by start (both inputs
    /// are sorted, so this is a merge). An assignment cue that starts inside a rule 1 cue's own
    /// region is dropped (13a), so it cannot cut that region short.
    private static func withAssignmentCues(_ u: [UInt16], _ cues: [Cue]) -> [Cue] {
        var more = assignmentCues(in: u)
        if more.isEmpty { return cues }
        if !cues.isEmpty {
            // Each rule 1 cue's region as rule 13b draws it with rule 1 cues alone, then keep only
            // the assignment cues outside all of them. Both lists are sorted, so one pointer
            // walks the regions while the filter walks the assignment cues: linear.
            var regions: [(start: Int, end: Int)] = []
            regions.reserveCapacity(cues.count)
            for (k, cue) in cues.enumerated() {
                let limit = k + 1 < cues.count ? cues[k + 1].start : u.count
                regions.append((cue.end, regionEnd(u, cue, limit: limit)))
            }
            var r = 0
            more = more.filter { a in
                while r < regions.count, regions[r].end <= a.start { r += 1 }
                return !(r < regions.count && regions[r].start <= a.start)
            }
            if more.isEmpty { return cues }
        }
        var out: [Cue] = []
        out.reserveCapacity(cues.count + more.count)
        var a = 0, b = 0
        while a < cues.count || b < more.count {
            if b >= more.count || (a < cues.count && cues[a].start < more[b].start) {
                out.append(cues[a]); a += 1
            } else {
                out.append(more[b]); b += 1
            }
        }
        return out
    }

    /// Swift: rule 14's cues, left to right (CHE-176, CHE-177): curl's cookie flags and the
    /// header name as a quoted call argument. They exist for rule 14 only: never added to the
    /// lists rules 1 to 11 or rule 13 read.
    /// `attached` adds CHE-199's cues: the attached `-bsid=<v>` and curl's digit and symbol
    /// flags in a short-flag cluster. Without it the list is main's; the caller reads both.
    private static func sourceCues(in u: [UInt16], attached: Bool) -> (all: [Cue], kept: [Cue], keptWord: [Cue]) {
        var out: [Cue] = []
        let n = u.count
        let word = Array("cookie".utf16), curl = Array("curl".utf16)
        let minus: UInt16 = 0x2D, dollar: UInt16 = 0x24, letterB: UInt16 = 0x62
        // curl's short flags that take a value (curl(1)), apart from `b` itself.
        let curlValueFlags = Set("AcCdDeEFHKmoPQrtTuUwxXyYz".utf16)
        func isASCIILetter(_ x: UInt16) -> Bool { (x >= 0x41 && x <= 0x5A) || (x >= 0x61 && x <= 0x7A) }
        // curl's no-value short flags that are not letters: `-0` to `-4`, `-6`, `-#`, `-:`.
        let curlOtherFlags = Set("012346#:".utf16)
        /// `u[i..<i+w.count]` is `w` exactly (ASCII, case as given).
        func at(_ i: Int, _ w: [UInt16]) -> Bool {
            guard i >= 0, i + w.count <= n else { return false }
            for k in 0..<w.count where u[i + k] != w[k] { return false }
            return true
        }
        /// 14a's guard for `-b`: the argument opens with a tight cookie pair, 1 to 256 name units
        /// (none of them path, URL, shell or code punctuation, the first not `-`) and `=` not
        /// followed by `=`. So `-b cookies.txt`, `sed -b 's/x=1/y/'` and `-b -e` are not read.
        /// `dash` lets the first unit be `-`, for a value attached to the flag (`-b-sid=<v>`),
        /// where it cannot start another option.
        func pairEquals(_ j0: Int, dash: Bool = false) -> Int? {
            var j = j0
            guard j < n, dash || u[j] != minus else { return nil }
            while j < n, j - j0 <= 256, isNameUnit(u[j]) {
                switch u[j] {
                case 0x2F, 0x3A, 0x3F, 0x40, backslash, sq, dollar, 0x28, 0x29, 0x5B, 0x5D, 0x7B, 0x7D, 0x3C, 0x3E:
                    return nil
                default: j += 1
                }
            }
            guard j > j0, j - j0 <= 256, j < n, u[j] == eq, !(j + 1 < n && u[j + 1] == eq) else { return nil }
            return j
        }
        /// 14a: after a flag, from `j0`, the value's opening: SP+ (or, for `--cookie=`, nothing),
        /// then a quote Q (bash's `$'` and cmd's `^"` too) gives a quoted region; otherwise, when
        /// `bare` allows it, one shell word. `guarded` (`-b`) needs ``pairEquals``.
        func flagValue(_ i: Int, _ j0: Int, needSpace: Bool = true, bare: Bool, guarded: Bool) {
            var j = j0
            if needSpace {
                guard j < n, isSP(u[j]) else { return }
                while j < n, isSP(u[j]) { j += 1 }
            }
            // CHE-402: `-b \` and a line break: the value is on the next line.
            if needSpace, j < n, u[j] == backslash, let e = continuationEnd(j) { j = e }
            guard j < n else { return }
            var open = j
            if u[j] == dollar || u[j] == 0x5E, j + 1 < n, u[j + 1] == (u[j] == dollar ? sq : dq) { open = j + 1 }
            if u[open] == sq || u[open] == dq {
                if guarded, pairEquals(open + 1) == nil { return }
                out.append(Cue(start: i, end: open + 1, quote: u[open], assigned: true))
            } else if bare, isNameUnit(u[j]), u[j] != sq, u[j] != backtick {
                if guarded, pairEquals(j) == nil { return }
                out.append(Cue(start: i, end: j, quote: nil, assigned: true, bareWord: true))
            }
        }
        /// CHE-199: in the units `from..<to` of a curl short-flag word, the first `b` when every
        /// unit before it is a curl flag that takes no value. Any of curl's value-taking short
        /// flags before it (`-o`, `-d`, `-H`, `-u` and the rest) would take the `b` as its own value.
        func attachedCookieFlag(_ from: Int, _ to: Int) -> Int? {
            var p = from
            while p < to, u[p] != letterB {
                if curlValueFlags.contains(u[p]) { return nil }
                p += 1
            }
            return p < to ? p : nil
        }
        /// CHE-402: at a `\` that a line break follows (CR LF too), where the joined text goes on:
        /// after the break and any SP. Nil when no break follows.
        func continuationEnd(_ j0: Int) -> Int? {
            var j = j0 + 1
            if j < n, u[j] == 0x0D { j += 1 }
            if j < n, u[j] == 0x0A { j += 1 }
            guard j > j0 + 1, isLineBreak(u[j - 1]) else { return nil }
            while j < n, isSP(u[j]) { j += 1 }
            return j
        }
        // Only a simple, independently accepted value can surrender trailing shell punctuation.
        // Never split a glued tail, an escape, a second pair, or a weak value that only passes
        // the validator with its ampersand included. This is called only for unquoted flags.
        func trailingAmp(afterEquals equals: Int) -> Int? {
            let start = equals + 1
            var end = start
            while end < n, isASCIIWord(u[end]) || u[end] == minus { end += 1 }
            guard end > start, end < n, u[end] == 0x26 else { return nil }
            var after = end + 1
            if after < n, u[after] == 0x26 { after += 1 }
            guard after == n || isSP(u[after]) || isLineBreak(u[after]) else { return nil }
            return accepts(u, start, end) ? end : nil
        }

        // Recognize a quoted command passed to a shell or ssh. Other quoted arguments can
        // contain the text "curl" and shell operators as ordinary data.
        func isCommandWrapper(at quote: Int) -> Bool {
            var end = quote
            func previousWord() -> String {
                while end > 0, isSP(u[end - 1]) { end -= 1 }
                let stop = end
                while end > 0, !isWS(u[end - 1]) { end -= 1 }
                return String(decoding: u[end..<stop], as: UTF16.self)
            }
            guard quote > 0, isSP(u[quote - 1]) else { return false }
            let argument = previousWord()
            guard let executable = previousWord().split(separator: "/").last else { return false }
            if executable == "ssh" { return !argument.isEmpty && !argument.hasPrefix("-") }
            return argument == "-c" && ["sh", "bash", "dash", "zsh", "ksh"].contains(executable)
        }

        // Require a separate operator and a literal following command. If the command name
        // contains escapes, expansion or quotes, it could still invoke curl. A single '&' may
        // touch the next command on its right, but never consume part of a URL or a redirect.
        // Returns the next command's name, lowercased, and the index just after it.
        func commandAfter(_ i: Int) -> (name: String, end: Int)? {
            guard i > 0, isSP(u[i - 1]) else { return nil }
            var j = i + 1
            let doubleAmp = u[i] == 0x26 && j < n && u[j] == 0x26
            if doubleAmp { j += 1 }
            if u[i] == 0x7C || doubleAmp {
                guard j < n, isSP(u[j]) else { return nil }
            }
            while j < n, isSP(u[j]) { j += 1 }
            let start = j
            // A command name starts with a letter: `& -s -bsid=<v>` is more of curl's flags
            // after a stray `&`, not another command (Neon review).
            guard j < n, isASCIILetter(u[j]) else { return nil }
            while j < n, isASCIILetter(u[j]) || u[j] == minus { j += 1 }
            guard j > start, j == n || isWS(u[j]) else { return nil }
            return (String(decoding: u[start..<j], as: UTF16.self).lowercased(), j)
        }
        // Where main kept the attached reading (a background `&`, a separator inside a wrapper
        // quote), only a known plain command ends curl's command, so an unknown launcher fails
        // closed (bot review on #338).
        func startsOtherCommand(at i: Int) -> Bool {
            commandAfter(i).map { Self.plainCommands.contains($0.name) } ?? false
        }
        // `u[i]` (a `|` or `&`) starts a separator: not the second unit of `&&` or `||`, and not
        // part of a redirect (`2>&1`, `&>log`, bash's `>|`).
        func separatorStart(_ i: Int) -> Bool {
            if i > 0, u[i - 1] == 0x26 || u[i - 1] == 0x7C || u[i - 1] == 0x3E || u[i - 1] == 0x3C { return false }
            return !(u[i] == 0x26 && i + 1 < n && u[i + 1] == 0x3E)
        }

        var curlAtLineStart = false  // Text inside a header or prose is not a shell command.
        var curlInCommand = false   // `curl` seen earlier in this command (14a's bare `-b`)
        // CHE-199's attached reading also needs `curl` in the same simple command: an unquoted
        // `|`, `&&`, `;` or background `&` ends it (`curl ... && go test -bench=<v>` stays: Fable review).
        var curlInSimple = false
        // CHE-402: the same, as cmd reads it, where `;` ends nothing (`curl <url>; tool -4b '<v>'`
        // may all be curl's command there). The new readings below go by this one.
        var curlInCmdSimple = false
        // What `curlInSimple` and `curlInCmdSimple` are on main deea99e (`curl` seen; `|`, `&&`
        // or `;` outside a quote ends the first, the line ends both). A plain command clears the
        // two narrowed flags for its own command only: the next separator that does not start
        // another plain command gives these back (Astra review on #338).
        var simpleLive = false, cmdLive = false
        // After `|` or `&&`, a command that is neither plain nor a listed launcher: its own flags
        // up to here are its own, but from its first other argument on, that argument may be
        // the program (`gtimeout 5 "$C" -4b ...`), so the digit reading comes back there.
        var pendingFrom: Int?
        // CHE-402: a shell quote opened or closed since the last `curl`. Its parity may be wrong (a
        // stray `'`), so a later `|`, `&&` or `&` may sit inside a quote: a doubt for the new readings.
        var quoteSinceCurl = false
        // CHE-402: `curl` as text anywhere earlier on the line (`2>&1curl`: cmd reads a `curl` there).
        var curlTextOnLine = false
        var shellQuote: UInt16 = 0  // the shell quote open on this line (`'` or `"`; 0: none)
        var escaped = false         // the unit before was an escape (`\`)
        var ansiQuote = false       // the open `'` is ANSI-C quoting (`$'...'`), where `\` escapes
        var inSubst = false         // a doubt on this line (a substitution, a backtick in `"`, `\` in `$'...'`), kept to its end
        var inBackticks = false     // an unquoted backtick is open (a substitution, or PowerShell's escape)
        var lastOnLine: UInt16 = 0  // the line's last unit that is not SP so far (0: none)
        var spaceBeforeLast = false // that unit starts a word (line start or SP before it)
        // CHE-402: a `curl` that starts inside a quote (`bash -c "curl ..."`), where the quote
        // opened outside curl's simple command. Its separators end that inner command, unless
        // other quoting came anywhere inside that quote so far (`innerDoubt`).
        var wrapperQuote = false
        var innerCurl = false
        var innerDoubt = false
        /// A unit of a curl short-flag word: a letter, or (CHE-199, only in curl's own simple
        /// command as cmd reads it, CHE-402) one of curl's other short flags.
        func isCurlFlagUnit(_ x: UInt16) -> Bool {
            isASCIILetter(x) || (attached && curlInCmdSimple && curlOtherFlags.contains(x))
        }
        var i = 0
        while i < n {
            let c = u[i]
            if isLineBreak(c) {
                curlAtLineStart = false
                // A line ending in `\`, `^` or a backtick (bash, cmd, PowerShell) continues the
                // command. The LF of a CR LF pair was decided at its CR. Carried forward, not
                // looked back for, so a run of line breaks stays linear.
                if !(c == 0x0A && i > 0 && u[i - 1] == 0x0D) {
                    // A PowerShell backtick stands alone after a space; a backtick right after a
                    // word closes Markdown inline code (`curl`) and continues nothing.
                    let continues = lastOnLine == backslash || lastOnLine == 0x5E
                        || (lastOnLine == backtick && spaceBeforeLast)
                    // A quote left open on a curl line that is not blank stays open (CHE-402): the
                    // shell reads on to its close (`-d "a⏎b; c" -bsid=<v>`). A blank line ends it.
                    // Its parity may be wrong (a stray `'`), so the next line's separators are a
                    // doubt and keep the attached reading on. A quote open on a line with no
                    // `curl` (prose: `Here's the request:`) ends there, as before (Fable review).
                    let carried = shellQuote != 0 && lastOnLine != 0 && curlInCommand
                    if carried, !continues {
                        inSubst = true
                    } else if !continues {
                        curlInCommand = false; curlInSimple = false; curlInCmdSimple = false
                        simpleLive = false; cmdLive = false; pendingFrom = nil
                        quoteSinceCurl = false; curlTextOnLine = false
                        shellQuote = 0; ansiQuote = false; inSubst = false; inBackticks = false
                        innerCurl = false
                    }
                    lastOnLine = 0
                    escaped = false
                }
                i += 1; continue
            }
            if !isSP(c) { lastOnLine = c; spaceBeforeLast = i == 0 || isSP(u[i - 1]) || isLineBreak(u[i - 1]) }
            // Where the simple command ends, for CHE-199. Any doubt keeps the attached reading on
            // (a miss here leaks, a wrong hit only over-masks): a quote left open (a dropped closing
            // quote) hides later separators, to the end of the line or, when the line is not
            // blank, past it (CHE-402). So does the rest of the line after: `$'...'` with its `\'`;
            // any backtick inside `"` (bash's substitution or PowerShell's escape); `\"` inside
            // `"` (bash's escaped quote, or PowerShell's `"C:\tmp\"` closing there: CHE-402); and a
            // `$( )` or `<( )` substitution, also a `$(` inside `"` (second review, Fable review).
            // A `\` inside `"` escapes the next unit as bash reads it. Outside quotes a backtick
            // before `;`, `|` or `&` is PowerShell's escape (a bash substitution cannot start with
            // a separator, CHE-402); any other unquoted backtick opens or closes a substitution.
            if escaped {
                escaped = false
            } else if shellQuote != 0 {
                // CHE-402: any unit inside the quote that changes quoting (the other quote, `\`, a
                // backtick, `$`, `^`, `(`) is a doubt for the rest of this quote, a later inner
                // `curl` included (a `'` before it may still be open as the inner shell reads it).
                if c != shellQuote,
                   c == (shellQuote == sq ? dq : sq) || c == backslash || c == backtick || c == dollar || c == 0x5E || c == 0x28 {
                    innerDoubt = true
                }
                if c == shellQuote { shellQuote = 0; ansiQuote = false; innerCurl = false; quoteSinceCurl = true }
                else if c == backslash, ansiQuote { escaped = true; inSubst = true }
                else if c == backslash, shellQuote == dq {
                    escaped = true
                    if i + 1 < n, u[i + 1] == dq { inSubst = true }
                }
                // bash's command substitution or PowerShell's escape: either way the quoting after
                // it is in doubt (Fable review: an escape here let bash's closing backtick hide
                // the closing `"`).
                else if c == backtick, shellQuote == dq { inSubst = true }
                else if c == 0x28, shellQuote == dq, i > 0, u[i - 1] == dollar { inSubst = true }
                // The inner `curl` and this separator share their quoting, whatever the real
                // parity: either both are unquoted (the separator ends curl's command) or both are
                // inside one quote (an inner shell splits there, or curl is only text). Not `;`:
                // cmd reads `'` as text and does not split there. Not after `>` (bash's `>|`).
                // Each later separator in the quote decides again: a plain command there keeps the
                // reading off, anything else gives main's back (`bash -c "curl x & echo ready &
                // $C -bsid=<v>"`: Astra review on #338).
                else if innerCurl, c == 0x7C || c == 0x26, separatorStart(i) {
                    if !innerDoubt, !inSubst, !inBackticks, startsOtherCommand(at: i) {
                        curlInSimple = false; curlInCmdSimple = false
                    } else {
                        curlInSimple = simpleLive; curlInCmdSimple = cmdLive
                    }
                    pendingFrom = nil
                }
            } else if c == sq || c == dq {
                shellQuote = c
                ansiQuote = c == sq && i > 0 && u[i - 1] == dollar
                // As cmd reads it: a quote after `;` is still inside curl's command (review).
                wrapperQuote = attached && !curlInCmdSimple && !quoteSinceCurl && isCommandWrapper(at: i)
                innerDoubt = false
                quoteSinceCurl = true
            } else if c == backslash {
                escaped = true
            } else if c == backtick {
                if !inBackticks, i + 1 < n, u[i + 1] == semi || u[i + 1] == 0x7C || u[i + 1] == 0x26 {
                    escaped = true
                } else {
                    inBackticks.toggle()
                }
            } else if c == 0x28, i > 0, u[i - 1] == dollar || u[i - 1] == 0x3C || u[i - 1] == 0x3E {
                // Quotes inside a substitution nest on their own, so its end is not tracked: once
                // one opens, separators stop counting for the rest of the line.
                inSubst = true
            } else if !inSubst, !inBackticks, c == semi {
                curlInSimple = false; simpleLive = false
            } else if !inSubst, !inBackticks, c == 0x7C || (c == 0x26 && i + 1 < n && u[i + 1] == 0x26) {
                curlInSimple = false; simpleLive = false
                // Not bash's `>|` (a redirect) nor cmd's escaped `^|`, `^&&` (review). A plain
                // command ends the digit reading; a launcher keeps it (`| nohup "$C" -4b ...`);
                // any other command ends it only up to its first other argument (`pendingFrom`).
                curlInCmdSimple = cmdLive; pendingFrom = nil
                if cmdLive, !quoteSinceCurl, separatorStart(i), let next = commandAfter(i),
                   !Self.launchers.contains(next.name) {
                    curlInCmdSimple = false
                    if !Self.plainCommands.contains(next.name) { pendingFrom = next.end }
                }
            } else if !inSubst, !inBackticks, c == 0x26, separatorStart(i) {
                // CHE-402: a single `&` that runs the command in the background (`curl <url> &
                // tool -bx=<v>`) ends curl's command when a plain command follows. Any other `&`
                // gives back main's reading, which a plain command before it may have cleared.
                if !quoteSinceCurl, startsOtherCommand(at: i) {
                    curlInSimple = false; curlInCmdSimple = false
                } else {
                    curlInSimple = simpleLive; curlInCmdSimple = cmdLive
                }
                pendingFrom = nil
            }
            // `curl` as a whole word in any case (`CURL`, `curl.exe`; not `libcurl`, `curl-config`).
            let curlText = asciiLower(c) == curl[0] && i + 4 <= n && (0..<4).allSatisfy({ asciiLower(u[i + $0]) == curl[$0] })

            // CHE-402: also right after cmd's handle redirect (`2>&1curl`), which takes one digit.
            let afterHandle = attached && i >= 3 && u[i - 1] >= 0x30 && u[i - 1] <= 0x39 && u[i - 2] == 0x26 && u[i - 3] == 0x3E
            if curlText,
               afterHandle || !(i > 0 && (isASCIIWord(u[i - 1]) || u[i - 1] == minus)),
               i + 4 >= n || !(isASCIIWord(u[i + 4]) || u[i + 4] == minus) {
                // CHE-402: `curl/` or `curl\` (not a line continuation) is a directory in a path
                // (`~/src/curl/build/tool`), not the command: main's bare `-b` reading keeps it,
                // the CHE-199 readings do not. After `curl` as any text earlier on the line it still
                // counts as before: cmd does not split at `;`, so `curl <url>; C:\curl\ -bx=<v>` may
                // all be curl's command there.
                let next = i + curl.count
                // A JSON or log escape (`"curl\n  -b..."`, `curl\t-s`) is not a directory: `\n`,
                // `\r` or `\t` counts only when a word goes on after it (`C:\curl\tools`; Neon review).
                let escapeLetter = next + 1 < n && [0x6E, 0x72, 0x74].contains(u[next + 1])
                let windowsDirectory = next + 1 < n && u[next] == backslash && isASCIIWord(u[next + 1])
                    && (!escapeLetter || (next + 2 < n && isASCIIWord(u[next + 2])))
                let asDirectory = (next < n && u[next] == 0x2F) || windowsDirectory
                // `quoteSinceCurl` is not cleared here: a `curl` inside a stretch whose quote
                // parity is in doubt (`it's: curl -d 'see curl & x'`) may itself be quoted, so the
                // doubt holds for the rest of the line (pre-push review).
                var start = i
                while start > 0, isSP(u[start - 1]) { start -= 1 }
                curlAtLineStart = !asDirectory && (start == 0 || isLineBreak(u[start - 1]))
                if attached, !asDirectory || curlTextOnLine {
                    curlInSimple = true; curlInCmdSimple = true
                    simpleLive = true; cmdLive = true; pendingFrom = nil
                }
                if !asDirectory, shellQuote != 0, wrapperQuote { innerCurl = true }
                curlInCommand = true
            }
            if curlText { curlTextOnLine = true }
            // 14a: `-b` and `--cookie` (`--cookie=` too), each starting a shell word. With `curl`
            // earlier in the command a short-flag cluster ending in `b` (`-sSLb`) counts too, the
            // value may follow with no space (`-b'...'`), and the argument is read unguarded.
            // CHE-402: the whole flag word quoted (`"-bsid=<v>; t=<v2>"`) is read as attached.
            let wordStart = i == 0 || isWS(u[i - 1])
            // Only a bare flag word (`-s4b`, `--retry`) is still the command's own; any other
            // word, a flag that carries a value included (`--cmd=$C`, `-c$C`: pre-push review),
            // may name the program. Each word is scanned once, so this stays linear.
            if let p = pendingFrom, i >= p, wordStart, !isWS(c) {
                var e = i
                if c == minus {
                    e += 1
                    while e < n, isASCIIWord(u[e]) || u[e] == minus || u[e] == 0x23 || u[e] == colon { e += 1 }
                }
                if c != minus || (e < n && !isWS(u[e])) {
                    curlInCmdSimple = cmdLive; pendingFrom = nil
                }
            }
            let quotedWord = attached && !wordStart && (u[i - 1] == sq || u[i - 1] == dq) && (i == 1 || isWS(u[i - 2]))
            if c == minus, wordStart || quotedWord, i + 1 < n {
                if curlInCommand, isCurlFlagUnit(u[i + 1]) {
                    var k = i + 1
                    while k < n, isCurlFlagUnit(u[k]) { k += 1 }
                    if wordStart, u[k - 1] == letterB {
                        if k < n, isSP(u[k]) {
                            flagValue(i, k, bare: true, guarded: false)
                        } else if k < n, u[k] == backslash, let e = continuationEnd(k) {
                            // CHE-402: `-b\` and a line break, then the value (quoted or one word).
                            flagValue(i, e, needSpace: false, bare: true, guarded: false)
                        } else {
                            flagValue(i, k, needSpace: false, bare: false, guarded: false)
                        }
                    }
                    // CHE-199: curl takes the rest of a short-flag word as `-b`'s value, so
                    // `-bsid=<v>`, `-sSLbsid=<v>`, `-b_ga=<v>` and `-bweb=<v>` (a name that ends in
                    // `b` too) carry a cookie pair after the first `b`. A value-taking flag before
                    // that `b` owns the rest of the word (`-ob_ga=<v>` is `-o`'s file name).
                    // curl's other short flags count as letters here (`-s4bsid=<v>`), and the
                    // name may start with `-` (`-b-sid=<v>`): Neon review. A quote right after the
                    // `b` is the quoted reading above, so it is left to that.
                    // CHE-402: the name may also start with `^`, `[`, `:` or a backtick (`-b^sid=<v>`),
                    // (`-b\⏎sid=<v>`, a `\` and a line break after the flag, is read just above.)
                    // CHE-472: a `$`-led name (`-b$sid=<v>`) is a pair too, as the spaced
                    // `-b $sid=<v>` already is; the pair test runs from after the `$`, so
                    // `$'...'`, `$"..."`, `${X}` and a bare `$COOKIES` stay unread here.
                    if attached, curlInSimple, let p = attachedCookieFlag(i + 1, k), p + 1 < n {
                        let v = p + 1
                        var name = v
                        if name + 1 < n, u[name] == 0x5E || u[name] == 0x5B || u[name] == colon || u[name] == backtick,
                           u[name + 1] != sq, u[name + 1] != dq { name += 1 }
                        let q = (name < n && u[name] == dollar) ? name + 1 : name
                        if q < n, u[q] != sq, u[q] != dq, u[q] != dollar, u[q] != 0x5E,
                           let equals = pairEquals(q, dash: q == name) {
                            let plain = curlAtLineStart && q == v && !quotedWord && shellQuote == 0 && !quoteSinceCurl && !inSubst && !inBackticks
                            out.append(Cue(start: i, end: v, quote: quotedWord ? u[i - 1] : nil,
                                           assigned: true, bareWord: !quotedWord,
                                           trailingAmp: plain ? trailingAmp(afterEquals: equals) : nil))
                        }
                    }
                } else if !wordStart {
                    // A quoted word reads only the attached cue above.
                } else if u[i + 1] == letterB {
                    flagValue(i, i + 2, bare: false, guarded: true)
                } else if u[i + 1] == minus, at(i + 2, word) {
                    if i + 8 < n, u[i + 8] == eq {
                        flagValue(i, i + 9, needSpace: false, bare: true, guarded: false)
                    } else {
                        flagValue(i, i + 8, bare: true, guarded: false)
                    }
                }
            }
            // 14b: `cookie` (rule 1's word, Kelvin sign too) between two equal quotes, SP*, `,`,
            // SP* with at most one line end in it, an opening quote Q:
            // `setRequestHeader('Cookie', '<pairs>')`.
            if asciiLower(c) == word[0], i > 0, i + 6 < n, u[i - 1] == sq || u[i - 1] == dq || u[i - 1] == backtick,
               u[i + 6] == u[i - 1] {
                var isWord = true
                for k in 1..<6 {
                    let x = u[i + k]
                    let ok = k == 3 ? (asciiLower(x) == word[3] || x == 0x212A) : asciiLower(x) == word[k]
                    if !ok { isWord = false; break }
                }
                var j = i + 7
                while isWord, j < n, isSP(u[j]) { j += 1 }
                if isWord, j < n, u[j] == comma {
                    j += 1
                    while j < n, isSP(u[j]) { j += 1 }
                    if j < n, u[j] == 0x0D { j += 1 }
                    if j < n, u[j] == 0x0A { j += 1 }
                    while j < n, isSP(u[j]) { j += 1 }
                    if j < n, u[j] == sq || u[j] == dq || u[j] == backtick {
                        out.append(Cue(start: i, end: j + 1, quote: u[j], assigned: true))
                    }
                }
            }
            i += 1
        }
        // `kept`: a cue inside a kept cue's region (a quoted value holding ` -b `) is dropped, as
        // 13a drops an assignment cue inside a header: cutting the region there would leave the
        // rest of the value in no region. Kept regions are disjoint, so this is linear. `all`
        // keeps every cue; the caller reads both and unions them.
        // `keptWord` is the same list with main's bare-word end, the first WS: a quote opened in a
        // bare word runs past later flags (`--cookie=a'b --cookie '...`), and dropping them would
        // let a later cue in `all` cut their region short (differential fuzz, case 53080). Empty
        // when it equals `kept`, so the caller reads it only when it differs.
        guard out.count > 1 else { return (out, [], []) }
        var kept: [Cue] = [], keptWord: [Cue] = []
        var keptEnd = 0, wordEnd = 0
        for cue in out {
            if cue.start >= keptEnd {
                kept.append(cue)
                keptEnd = regionEnd(u, cue, limit: n)
            }
            if cue.start >= wordEnd {
                keptWord.append(cue)
                if cue.bareWord {
                    var e = cue.end
                    while e < n, !isWS(u[e]) { e += 1 }
                    wordEnd = e
                } else {
                    wordEnd = regionEnd(u, cue, limit: n)
                }
            }
        }
        if keptWord.count == out.count || keptWord.elementsEqual(kept, by: { $0.start == $1.start }) {
            keptWord = []
        }
        if kept.count == out.count { kept = [] }
        return (out, kept, keptWord)
    }

    /// Swift: rule 13, loose pairs, over the given cues (sorted by start and disjoint, as
    /// ``cues(in:)`` returns them).
    private static func looseRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        let n = u.count
        var out: [NSRange] = []
        for (k, cue) in cues.enumerated() {
            // 13b: the region runs from the cue's end up to the next cue's start, cut short at a
            // line end or at the header's own closing quote Q (see regionEnd).
            let limit = k + 1 < cues.count ? cues[k + 1].start : n
            loosePairs(u, from: cue.end, to: regionEnd(u, cue, limit: limit), assigned: cue.assigned, into: &out)
        }
        // 13f's second reading (CHE-178) can add a hit that a later pair's hit overlaps: merge.
        return union(out, [])
    }

    /// Swift: rule 13i (CHE-473), unioned with rule 13, so it only adds. Inside each cue's region
    /// (13b), a pair at the region start or after `;`, `,` or inline WS whose value opens with an
    /// escaped quote, `name=\"<v>`, as a header pasted from a string literal writes it: the
    /// value runs from after the `\"` to the first `\"`, `;`, `"`, WS or the region end, and is
    /// judged by the verdict (rule 5). Rule 13c reads such a value as `\` alone. Each unit
    /// starts at most one name read of up to 256 units, so the pass stays linear.
    private static func escapedQuoteRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        let n = u.count
        var out: [NSRange] = []
        for (k, cue) in cues.enumerated() {
            let limit = k + 1 < cues.count ? cues[k + 1].start : n
            let r1 = regionEnd(u, cue, limit: limit)
            var p = cue.end
            while p < r1 {
                defer { p += 1 }
                guard p == cue.end || u[p - 1] == semi || u[p - 1] == comma || isInlineWS(u[p - 1]) else { continue }
                var j = p
                while j < r1, j - p <= 256, isNameUnit(u[j]), u[j] != backslash { j += 1 }
                guard j > p, j - p <= 256, j + 2 < r1, u[j] == eq, u[j + 1] == backslash, u[j + 2] == dq else { continue }
                let a = j + 3
                var b = a
                while b < r1, isValueUnit(u[b]), !(u[b] == backslash && b + 1 < r1 && u[b + 1] == dq) { b += 1 }
                if b > a, accepts(u, a, b) { out.append(NSRange(location: a, length: b - a)) }
                p = max(p, b - 1)
            }
        }
        return union(out, [])
    }

    /// Swift: 13b, where a cue's region ends: the first line end before `limit` (the next cue's
    /// start), or the header's own closing quote Q (a Q with a backslash before it is an escaped
    /// quote inside the value, `"a=\"x\"; ..."`, and does not close); `limit` when neither.
    private static func regionEnd(_ u: [UInt16], _ cue: Cue, limit: Int) -> Int {
        let n = u.count
        if let amp = cue.trailingAmp { return min(amp, limit) }
        var end = cue.end
        if cue.bareWord {
            // Rule 14's unquoted flag value: one shell word, so the region ends at the first WS
            // the shell splits on (CHE-402): not one after `\` (`-bsid=<v>\;\ t=<v2>`), nor one
            // inside a quote opened in the word (`-bsid="<v>; t=<v2>"`), which runs to its close.
            // A line end always ends it. A `|` does not: it stays in the region, as on main, since
            // a cut there showed values main masks (#196 reviews; the pipe stop is CHE-482).
            var q: UInt16 = 0
            while end < limit, !isLineBreak(u[end]) {
                let x = u[end]
                if q != 0 {
                    if x == q { q = 0 } else if x == backslash, q == dq, end + 1 < limit, !isLineBreak(u[end + 1]) { end += 1 }
                } else if x == backslash {
                    if end + 1 < limit, !isLineBreak(u[end + 1]) { end += 1 }
                } else if isWS(x) {
                    break
                } else if x == sq || x == dq {
                    q = x
                }
                end += 1
            }
            return end
        }
        while end < limit, !isLineBreak(u[end]) {
            if let q = cue.quote, u[end] == q, end == 0 || u[end - 1] != backslash,
               end + 1 >= n || isWS(u[end + 1]) || u[end + 1] == semi || isCloser(u[end + 1]) { break }
            end += 1
        }
        return end
    }

    /// Swift: 13g's cap, K: how many inner pairs of one refused comma run are judged to the
    /// run's end. Each such verdict reads up to 4096 code points, so the cap bounds that work
    /// at K verdicts per run (at most K times the run's length).
    static let innerPairCap = 4

    /// Swift: 13c to 13h inside one region `u[r0..<r1]`, appending accepted values to `out`.
    /// `assigned`: the region belongs to an assignment or rule 14 cue (13g keeps trailing commas
    /// there).
    private static func loosePairs(_ u: [UInt16], from r0: Int, to r1: Int, assigned: Bool, into out: inout [NSRange]) {
        /// Where the pass stands: which kind of pair may start at the current position.
        enum Boundary {
            case hard        // 13d: region start, or after `;` or `,` (spaces allowed around `=`)
            case afterValue  // 13e: after inline WS that follows a pair's value (a dropped `;`)
            case afterWord   // 13e: after one bare word (a name split by one space)
            case none        // anywhere else: skip to the next `;` or `,`
        }
        /// The first position at or after `i` that is not inline WS (r1 at the most).
        func skipWS(_ i: Int) -> Int {
            var j = i
            while j < r1, isInlineWS(u[j]) { j += 1 }
            return j
        }
        /// One accepted range, merged into the last one when they overlap (13g's whole run
        /// holds the pieces after its commas), so `out` stays sorted and disjoint.
        func add(_ a: Int, _ b: Int) {
            if let last = out.last, a < NSMaxRange(last) {
                out[out.count - 1] = NSRange(location: last.location, length: max(NSMaxRange(last), b) - last.location)
            } else {
                out.append(NSRange(location: a, length: b - a))
            }
        }
        /// 13f's second reading from `s` (just after `=`): see the call site.
        func secondReading(after s: Int) {
            var w0 = skipWS(s), sawQuote = false, gapAfterQuote = false, single = false
            while w0 < r1, u[w0] == dq || u[w0] == sq || isInlineWS(u[w0]) {
                if u[w0] == dq || u[w0] == sq {
                    sawQuote = true
                    if u[w0] == sq { single = true }
                } else if sawQuote {
                    gapAfterQuote = true
                }
                w0 += 1
            }
            guard gapAfterQuote else { return }
            var w1 = w0
            while w1 < r1, isValueUnit(u[w1]), u[w1] != comma { w1 += 1 }
            // A closing single quote is the pair's own, not the value's (with any closers after it).
            if single {
                var t = w1
                while t > w0, isCloser(u[t - 1]) { t -= 1 }
                if t > w0, u[t - 1] == sq { w1 = t; while w1 > w0, u[w1 - 1] == sq { w1 -= 1 } }
            }
            if w1 > w0, accepts(u, w0, w1) { add(w0, w1) }
            // A value that stopped at `,` is judged with its whole comma run too, as rule 4 judges
            // `sid=" abc,<v>` (bot review on #81): trailing commas, and a closing `'` with any
            // closers after it, dropped.
            guard w1 < r1, u[w1] == comma else { return }
            var f = w1
            while f < r1, isValueUnit(u[f]) { f += 1 }
            if single {
                var t = f
                while t > w1, isCloser(u[t - 1]) { t -= 1 }
                if t > w1, u[t - 1] == sq { f = t; while f > w1, u[f - 1] == sq { f -= 1 } }
            }
            while f > w1, u[f - 1] == comma { f -= 1 }
            if f > w1, accepts(u, w0, f) { add(w0, f) }
        }
        var p = skipWS(r0)
        var at = Boundary.hard
        var judgedRunEnd = r0   // 13g: the end of the last run of value units judged whole
        var runRefused = false  // 13g: no accepted range reaches that end yet
        var innerLeft = 0       // 13g: inner pairs this refused run may still judge to its end
        var stopPieces: [Int] = []  // 13h: starts of the refused run's later pieces that end a prefix
        var stopNext = 0            // 13h: the first of those not yet behind the current pair
        var lastCut = r0            // 13h: the end of the last prefix judged
        var cutFor = -1, cutAt = r0 // 13h: the stop piece whose trimmed cut is cached, and that cut
        /// `u[a..<b]` holds `://`.
        func holdsURL(_ a: Int, _ b: Int) -> Bool {
            var k = a
            while k + 2 < b { if u[k] == colon, u[k + 1] == 0x2F, u[k + 2] == 0x2F { return true }; k += 1 }
            return false
        }
        /// 13h: the piece `u[a..<b]` starts a pair as 13c reads it (1 to 256 name units, `=` not
        /// followed by `=`, a non-empty value), so base64 padding (`<v>==`) is not one.
        func startsPair(_ a: Int, _ b: Int) -> Bool {
            var e = a
            while e < b, isNameUnit(u[e]) { e += 1 }
            return e > a && e - a <= 256 && e + 1 < b && u[e] == eq && u[e + 1] != eq
        }
        /// 13h: a value `u[v..<own]` (`own` its `,`) in a refused run is judged again up to the
        /// `,` before the run's first later piece that starts a pair or holds `://` (trailing
        /// commas dropped), when its own piece holds no `://` and that prefix reaches past it.
        func judgeUpToNextPair(_ v: Int, _ own: Int) {
            while stopNext < stopPieces.count, stopPieces[stopNext] <= own { stopNext += 1 }
            guard stopNext < stopPieces.count else { return }
            // The cut with trailing commas dropped, worked out once per stop piece: pairs that
            // share a stop (`x=,` pieces are not stops) must not walk its commas again.
            if cutFor != stopNext {
                cutFor = stopNext
                cutAt = stopPieces[stopNext] - 1
                while cutAt > r0, u[cutAt - 1] == comma { cutAt -= 1 }
            }
            let cut = cutAt
            guard cut > own, cut > lastCut, !holdsURL(v, own) else { return }
            lastCut = cut
            if accepts(u, v, cut) { add(v, cut) }
        }
        while p < r1 {
            if at == .none {
                // Resync: only a `;` or `,` starts a new pair here, so prose stays prose.
                while p < r1, u[p] != semi, u[p] != comma { p += 1 }
                if p >= r1 { break }
            }
            if u[p] == semi || u[p] == comma { p = skipWS(p + 1); at = .hard; continue }
            // The name: a run of name units right here (it may be empty).
            var e = p
            while e < r1, isNameUnit(u[e]) { e += 1 }
            let nameOK = e > p && e - p <= 256
            // CHE-606: at a hard boundary the name may be empty (`Cookie:= <v>`, `a=1; = <v>`):
            // rules 1 to 11 read no WS after an empty name, so no reading saw that value.
            // CHE-626: right after a value and inline WS too (`a=1 = <v>`, `a=1 =<v>`).
            let emptyName = e == p && (at == .hard || at == .afterValue)
            // Then `=` (not `==`). After a hard boundary inline WS may come before it.
            let eqAt = at == .hard ? skipWS(e) : e
            if nameOK || emptyName, eqAt < r1, u[eqAt] == eq, !(eqAt + 1 < u.count && u[eqAt + 1] == eq) {
                // The value, after optional inline WS (hard boundary or empty name only) and one
                // optional `"`.
                var v0 = at == .hard || e == p ? skipWS(eqAt + 1) : eqAt + 1
                let opened = v0 < r1 && u[v0] == dq
                if opened { v0 += 1 }
                var v1 = v0
                while v1 < r1, isValueUnit(u[v1]), u[v1] != comma { v1 += 1 }
                let plainHit = v1 > v0 && accepts(u, v0, v1)
                if plainHit { add(v0, v1) }
                // 13f, second reading (CHE-178): after a hard boundary, a run of quotes and inline
                // WS that holds a quote with WS after it (`sid=' <v>`, `sid=' '<v>`, NBSP or an
                // ideographic space as the gap) hides the value from the reading above, which
                // stops at the gap. When that reading found nothing, the value after the run is
                // judged too, with a closing `'` dropped. The flow below is unchanged, so no later
                // pair is lost.
                // Neon review of the CHE-624 branch, N1-8: an empty name after a value too
                // (`a=1 = " <v>"`), the pair CHE-626 let this pass read.
                if !plainHit, at == .hard || emptyName { secondReading(after: eqAt + 1) }
                // 13g: a value that stopped at `,` is judged whole too, where no chain judges the
                // run with its commas: an assignment cue's or rule 14's region, and a header past its first
                // pair (CHE-180; there trailing commas are dropped first). A pair inside a run
                // already judged shares that run's end; it is judged to that end only while no
                // accepted range reaches it (`next=https://x,sid=abc,<v>`: the outer run is
                // refused, the inner one is not), and for at most `innerPairCap` inner pairs per
                // run. Past the cap an inner pair is judged only at its own comma (above), as
                // before. 13h (CHE-181): every pair of a refused run is also judged up to its next
                // pair or URL, or the run's end (`sid=abc,<v>,ret=https://z`: the URL refused the run).
                if v1 < r1, u[v1] == comma {
                    if v1 >= judgedRunEnd {
                        var f = v1
                        while f < r1, isValueUnit(u[f]) { f += 1 }
                        if !assigned { while f > v1 + 1, u[f - 1] == comma { f -= 1 } }
                        if assigned || f > v1 + 1 {
                            judgedRunEnd = f
                            runRefused = !accepts(u, v0, f)
                            innerLeft = innerPairCap
                            if !runRefused { add(v0, f) }
                            // 13h: the refused run's later pieces that start a pair or hold `://`.
                            stopPieces.removeAll(keepingCapacity: true); stopNext = 0; lastCut = v1; cutFor = -1
                            if runRefused {
                                var a = v1 + 1
                                while a < f {
                                    var b = a
                                    while b < f, u[b] != comma { b += 1 }
                                    if startsPair(a, b) || holdsURL(a, b) { stopPieces.append(a) }
                                    a = b + 1
                                }
                                // The run's end is the last cut: a pair with no later stop is
                                // judged up to it once (lastCut keeps that to one verdict per run).
                                stopPieces.append(f + 1)
                                judgeUpToNextPair(v0, v1)
                            }
                        }
                    } else if runRefused {
                        if innerLeft > 0 {
                            innerLeft -= 1
                            if accepts(u, v0, judgedRunEnd) {
                                add(v0, judgedRunEnd)
                                runRefused = false
                            } else {
                                judgeUpToNextPair(v0, v1)
                            }
                        } else {
                            judgeUpToNextPair(v0, v1)
                        }
                    }
                }
                // The closing quote of a value whose opening quote was taken (13e).
                let after = opened && v1 < r1 && u[v1] == dq ? v1 + 1 : v1
                // Inline WS after a value: a pair may follow with its `;` dropped (13e).
                // Anything else (`;`, `,`, a `"` that is not that closing quote, the region end) resyncs.
                if after < r1, isInlineWS(u[after]) { p = skipWS(after); at = .afterValue } else { p = after; at = .none }
                continue
            }
            // No pair here. One bare word after a hard boundary or a value may stand before a
            // tight pair (13e): a name, inline WS, and no `=` after that WS.
            if nameOK, at == .hard || at == .afterValue, e < r1, isInlineWS(u[e]) {
                let next = skipWS(e)
                if next < r1, u[next] != eq { p = next; at = .afterWord; continue }
            }
            p = e; at = .none
        }
    }

    /// Swift: rules 1 to 11, over the cues of rule 1, with rule 10b's second reading unioned in
    /// when the first reading kept a cue inside an accepted head.
    private static func chainRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        let n = u.count
        // Rule 3's name end for every position, built in one backward pass: the first unit at or
        // after i that is not a name unit (n at the end). Both readings share it.
        var nameStop = [Int](repeating: n, count: n + 1)
        var b = n - 1
        while b >= 0 { nameStop[b] = isNameUnit(u[b]) ? nameStop[b + 1] : b; b -= 1 }
        // The first reading is main's scanner, unchanged.
        var keptCue = false
        let first = scan(u, cues, nameStop, cutAccepted: false, keptCue: &keptCue)
        guard keptCue else { return first }
        // Rule 10b (CHE-175): read again, cutting accepted heads at a cue too, and add those
        // hits. A union never takes a range away, so nothing the first reading hid shows.
        var unused = false
        return union(first, scan(u, cues, nameStop, cutAccepted: true, keptCue: &unused))
    }

    /// Swift: one forward reading under rules 1 to 11. With `cutAccepted` (rule 10b's second
    /// reading) a head that holds a cue start is cut at it whatever its verdict, not only when it
    /// is refused. `keptCue` is set when an accepted head kept a cue start inside it (the case
    /// rule 10b reads again).
    private static func scan(_ u: [UInt16], _ cues: [Cue], _ nameStop: [Int], cutAccepted: Bool,
                             keptCue: inout Bool) -> [NSRange] {
        let n = u.count
        var out: [NSRange] = []
        var ci = 0              // index of the next cue to consider
        var p = 0               // scan position
        var cutUntil = 0        // end of the current cut stretch (rule 10)

        /// The start of the first cue at or after `s` (n when none). Moves `ci` forward.
        func nextCueStart(_ s: Int) -> Int {
            while ci < cues.count, cues[ci].start < s { ci += 1 }
            return ci < cues.count ? cues[ci].start : n
        }
        /// Rule 9: the index of a cue that starts in [a, b) and ends after b, if any.
        func straddler(_ a: Int, _ b: Int) -> Int? {
            var k = ci
            while k > 0, cues[k - 1].start >= a { k -= 1 }
            var found: Int?
            while k < cues.count, cues[k].start < b {
                if cues[k].start >= a, cues[k].end > b { found = k }
                k += 1
            }
            return found
        }
        /// After a `"` at i - 1: does it close (end, WS, `;` or a closer next)?
        func closes(after i: Int) -> Bool {
            i >= n || isWS(u[i]) || u[i] == semi || isCloser(u[i])
        }
        /// A hit with trailing WS dropped; nothing when that leaves it empty.
        func hit(_ a: Int, _ b: Int) {
            var e = b
            while e > a, isWS(u[e - 1]) { e -= 1 }
            if e > a { out.append(NSRange(location: a, length: e - a)) }
        }
        /// Rule 7's CHE-149 test: does `u[a..<b]` end with `;` or `,`, inline WS*, name units
        /// (none for an empty name, `; ="`), inline WS*, `=` and inline WS* (the OCR slips rule 13
        /// takes: `; t= "`, `; t ="`, `, t="`, and an NBSP or ideographic space by the `=`: CHE-402)?
        func endsWithPairName(_ a: Int, _ b: Int) -> Bool {
            var k = b
            while k > a, isInlineWS(u[k - 1]) { k -= 1 }
            guard k > a, u[k - 1] == eq else { return false }
            k -= 1
            while k > a, isInlineWS(u[k - 1]) { k -= 1 }
            while k > a, isNameUnit(u[k - 1]) { k -= 1 }
            while k > a, isInlineWS(u[k - 1]) { k -= 1 }
            return k > a && (u[k - 1] == semi || u[k - 1] == comma)
        }
        /// Rule 8. The position to read the next pair at, or nil when the chain ends (p then
        /// moves to where the search stopped: no cue starts before it).
        func resync(_ s: Int) -> Int? {
            let stop = nextCueStart(s)
            var j = s
            while j < stop, !isLineBreak(u[j]) {
                if u[j] == semi {
                    j += 1
                    while j < n, isSP(u[j]) { j += 1 }
                    return j
                }
                j += 1
            }
            p = j
            return nil
        }

        chains: while true {
            guard nextCueStart(p) < n else { break }
            let cue = cues[ci]
            ci += 1
            p = cue.end
            let q = cue.quote
            pairs: while true {
                // Rule 3: the name, then `=`.
                let e = nameStop[p]
                guard e < n, u[e] == eq else {
                    if let np = resync(p) { p = np; continue pairs }
                    continue chains
                }
                let h0 = e + 1
                let inCut = h0 < cutUntil
                var unquotedStart: Int? = nil   // rule 4's start from a doubled quote (CHE-146 item 6)

                // Rule 4, quoted head; then rules 7, 9 and 10.
                if h0 < n, u[h0] == dq {
                    var c = h0 + 1
                    while c < n, u[c] != dq, !isLineBreak(u[c]) { c += 1 }
                    if c < n, u[c] == dq {
                        let i0 = h0 + 1, i1 = c
                        let cueInside = nextCueStart(i0)
                        if inCut, cueInside < i1 {
                            if accepts(u, i0, cueInside) { hit(i0, cueInside) }
                            p = cueInside; continue chains
                        }
                        let quotedAccepted = accepts(u, i0, i1)
                        if quotedAccepted, cueInside < i1, !cutAccepted { keptCue = true }
                        if quotedAccepted, !(cutAccepted && cueInside < i1) {
                            out.append(NSRange(location: i0, length: i1 - i0))
                        } else if cueInside < i1 {
                            cutUntil = i1
                            if accepts(u, i0, cueInside) { hit(i0, cueInside) }
                            p = cueInside; continue chains
                        }
                        if let k = straddler(i0, i1) { ci = k; p = cues[k].start; continue chains }
                        // CHE-149: the closing quote was the next pair's opening one
                        // (`sid="<v> <v>; b="<v2> <v3>`, both closing quotes dropped). The head
                        // ends in `; b=`, so the text after that quote is b's value: an accepted
                        // one is a hit up to rule 6f's tail end. Only a hit is added; the reading
                        // goes on below as before, so nothing hidden before shows now. The head need
                        // not be accepted itself (a cut cue inside it left above) (`a="1; t="<v> <v>`: Neon review); a doubled opening
                        // quote is skipped as CHE-146 item 6 skips it (`t="" <v>`).
                        if endsWithPairName(i0, i1) {
                            var t0 = i1 + 1
                            while t0 < n, isInlineWS(u[t0]) || u[t0] == dq { t0 += 1 }
                            let stop = nextCueStart(t0)
                            var t1 = t0
                            while t1 < stop, !isLineBreak(u[t1]), u[t1] != semi {
                                if u[t1] == dq, closes(after: t1 + 1) { break }
                                // 6f's stop at the header's own `'` or backtick (pre-push review).
                                if let qq = q, qq != dq, u[t1] == qq,
                                   t1 + 1 >= n || isWS(u[t1 + 1]) || isCloser(u[t1 + 1]) { break }
                                t1 += 1
                            }
                            // A hit when any value run in the tail is accepted: a short or
                            // placeholder first word (an OCR space inside the value) does not
                            // save the rest (`t="Xq9 7Lmz2Kp4`: second bot review), a URL later
                            // on the line keeps nothing (`t="<v> <v> via https://...`: bot
                            // review), and prose, every word refused, stays (`t="see RFC 6265
                            // section 4.1`: Fable review).
                            var w = t0
                            while w < t1 {
                                while w < t1, !isValueUnit(u[w]) { w += 1 }
                                let r0 = w
                                while w < t1, isValueUnit(u[w]) { w += 1 }
                                if w > r0, accepts(u, r0, w) { hit(t0, t1); break }
                            }
                        }
                        // CHE-146 item 6: `sid=""<value>`, a doubled opening quote with no closing
                        // quote after it. The empty pair is refused above; when a value unit follows
                        // the second quote, that value is read as an unquoted head (fall through).
                        // Inline WS and further `"` before the value are skipped too (`sid="" <v>`,
                        // `sid="""<v>`: items 5 and 6 together). The skipped stretch holds no `;`,
                        // line end or cue start, so the resync paths below reach the pair main's
                        // rule 8 reached from `i1 + 1`. `sid=""; b=2` and `sid=""  ;` reach `;`
                        // (not a value unit) and keep the path below.
                        var vk = i1 + 1
                        let skipLimit = nextCueStart(vk)
                        while vk < skipLimit, isInlineWS(u[vk]) || u[vk] == dq { vk += 1 }
                        // A pair holding only inline WS (`sid=" "<v>`) is the same OCR failure as an
                        // empty one; it was refused above, so it takes this branch too.
                        if (i0..<i1).allSatisfy({ isInlineWS(u[$0]) }), vk < skipLimit, isValueUnit(u[vk]) {
                            unquotedStart = vk
                        } else {
                            var k = i1 + 1
                            while k < n, isSP(u[k]) { k += 1 }
                            if k < n, u[k] == semi {
                                k += 1
                                while k < n, isSP(u[k]) { k += 1 }
                                p = k; continue pairs
                            }
                            if let np = resync(i1 + 1) { p = np; continue pairs }
                            continue chains
                        }
                    }
                }

                // Rule 4, unquoted head. Inside a cut stretch it also stops at the next cue. A `"`
                // here opens a quote that never closes on this line (the quoted branch above took
                // every closed one): it is skipped, so the value after it is judged (OCR often
                // drops a closing quote; read whole, the head stopped at the `"` and came out empty).
                // Not the header's own closing quote (Q is `"` and the `"` closes): 6d ends the
                // chain there, as before (`-H "Cookie: sid=" ; note=...`).
                let headerCloses = q == dq && h0 < n && u[h0] == dq && closes(after: h0 + 1)
                var v0 = unquotedStart ?? (h0 < n && u[h0] == dq && !headerCloses ? h0 + 1 : h0)
                var skippedSpace = false
                // CHE-146 item 5: inline WS after that opening quote (`sid=" <value>`, also NBSP
                // or an ideographic space from OCR) is skipped, so the value after it is judged
                // instead of the empty head at the space.
                if unquotedStart == nil, v0 > h0 {
                    let before = v0
                    let skipLimit = nextCueStart(v0)
                    while v0 < skipLimit, isInlineWS(u[v0]) { v0 += 1 }
                    skippedSpace = v0 > before
                }
                // A head the item 5 or item 6 fix moved past an empty one. On main that head ended
                // at the space or between the quotes and rule 8 read on, so the chain-end paths
                // below resync for these instead of ending, and a later pair is never lost.
                let newStart = unquotedStart != nil || skippedSpace
                let cueInside = nextCueStart(v0)
                // A new head also stops at the next cue start: main's rule 8 stopped there and
                // read that cue's chain, so an accepted new head must not swallow the cue.
                let limit = inCut || newStart ? cueInside : n
                var h1 = v0
                while h1 < limit, isValueUnit(u[h1]) { h1 += 1 }
                let accepted = accepts(u, v0, h1)
                // A new head that reached a cue: a hit if accepted, then that cue's chain, as main.
                if newStart, h1 == cueInside, h1 < n {
                    if accepted { hit(v0, h1) }
                    p = h1; continue chains
                }
                // Rule 10: inside a cut stretch, a head that reached a cue ends there.
                if inCut, h1 == cueInside, h1 < n {
                    if accepted { hit(v0, h1) }
                    p = h1; continue chains
                }
                // Rule 10: a refused head that holds a cue start begins a cut stretch. In rule
                // 10b's second reading an accepted one does too.
                if accepted, !inCut, cueInside < h1, !cutAccepted { keptCue = true }
                if !accepted || cutAccepted, !inCut, cueInside < h1 {
                    cutUntil = h1
                    if accepts(u, v0, cueInside) { hit(v0, cueInside) }
                    p = cueInside; continue chains
                }
                // 6a, rule 9.
                if let k = straddler(v0, h1) {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    ci = k; p = cues[k].start; continue chains
                }
                var k = h1
                while k < n, isSP(u[k]) { k += 1 }
                // 6b: SP* then `;`.
                if k < n, u[k] == semi {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    k += 1
                    while k < n, isSP(u[k]) { k += 1 }
                    p = k; continue pairs
                }
                // 6c: SP* then a line end.
                if k >= n || isLineBreak(u[k]) {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    p = k; continue chains
                }
                // 6d: the head stopped at a `"` that closes.
                if h1 < n, u[h1] == dq, closes(after: h1 + 1) {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    if q == dq, !newStart { p = h1 + 1; continue chains }
                    if let np = resync(h1 + 1) { p = np; continue pairs }
                    continue chains
                }
                // 6e: a `'` or backtick header whose head ends with that quote, then only
                // closers, then WS.
                if let qq = q, qq != dq, h1 < n, isWS(u[h1]) {
                    var t = h1
                    while t > v0, isCloser(u[t - 1]) { t -= 1 }
                    if t > v0, u[t - 1] == qq {
                        if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                        if newStart {
                            if let np = resync(h1) { p = np; continue pairs }
                            continue chains
                        }
                        p = h1; continue chains
                    }
                }
                // 6f: a malformed segment.
                guard accepted else {
                    if let np = resync(h1) { p = np; continue pairs }
                    continue chains
                }
                let stop = nextCueStart(h1)
                var j = h1
                var headerClosed = false
                while j < stop, !isLineBreak(u[j]), u[j] != semi {
                    if u[j] == dq, closes(after: j + 1) { headerClosed = q == dq; break }
                    if let qq = q, qq != dq, u[j] == qq, j + 1 >= n || isWS(u[j + 1]) || isCloser(u[j + 1]) {
                        headerClosed = true; break
                    }
                    j += 1
                }
                hit(v0, j)
                if headerClosed, !newStart { p = j + 1; continue chains }
                if let np = resync(j) { p = np; continue pairs }
                continue chains
            }
        }
        return out
    }
}
