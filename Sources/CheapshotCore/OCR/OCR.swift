import Foundation
import Vision
import CoreGraphics

public enum OCR {
    /// Words shorter than this are too short for width / count to mean anything. `wordCells`
    /// skips the Vision box lookup for them and `cellStatistics` drops them, one constant for both.
    public static let minimumWordChars = 3

    public struct Failure: Error, CustomStringConvertible {
        public let message: String
        /// True when Vision gave no answer within `requestDeadline`, or an earlier request is
        /// still stuck so no new one was started, or the read spent its budget (CHE-135).
        public let timedOut: Bool
        /// True when the whole read spent `readBudget`. Always comes with `timedOut`. Nothing in
        /// the read swallows it, not even the retry or the probe: the read fails.
        public let outOfBudget: Bool
        /// True only for a failure Vision's own `perform` threw (`performUnbounded`), the cold-start
        /// error a retry can clear (CHE-653). Everything else, such as a band that could not be cut,
        /// fails the same way again, so `checked` does not retry it.
        public let transient: Bool
        public var description: String { message }

        init(message: String, timedOut: Bool = false, outOfBudget: Bool = false, transient: Bool = false) {
            self.message = message
            self.timedOut = timedOut || outOfBudget
            self.outOfBudget = outOfBudget
            self.transient = transient && !timedOut && !outOfBudget
        }
    }

    /// The most one Vision request may take (CHE-135). Equal to `readBudget` (CHE-201): a request's
    /// deadline is already cut to what is left of the budget, so a larger value changes nothing,
    /// and a smaller one only stops a slow first pass sooner with no gain, because a first-pass
    /// timeout fails the read (`checked`) instead of retrying it. A cold start (25 to 41 s, see
    /// `coldSeconds`) can now outlast it: that read fails and the hook tells the user to retry.
    /// The plugin's warm-up hooks run one small read when a session starts and on prompts without
    /// images, so the read that matters usually finds Vision warm (0.2 to 0.6 s).
    static let requestDeadline: TimeInterval = 25

    /// The most one OCR read of one image may spend in Vision, all requests together: first pass,
    /// region passes, probe, retry and its region passes (CHE-135). Each request's deadline is
    /// `requestDeadline` or what is left of this, whichever is less, so a read ends by the budget
    /// plus one cancel grace (27 s). That has to end before the Claude Code hook's own watchdog
    /// (`budget=` in `plugin/hooks/cheapshot-read.sh`, 30 s) stops the binary, so the user gets
    /// this read's "took too long" refusal and not a bare kill; the watchdog in turn fires before
    /// Claude Code's 120 s hook timeout (`plugin/hooks/hooks.json`), after which the Read would
    /// go ahead with the pixels. Cut from 100 s (CHE-201): a hook that held a Read for up to two
    /// minutes cost more than a retry does. The hook gets no environment override, on purpose: a
    /// larger value could outlast it and fail open, so `CHEAPSHOT_READ_BUDGET` (below) is for CLI
    /// and MCP reads only and both plugin hooks unset it. `VisionGateTests` pins all three numbers. Each image
    /// is its own read: a PDF page, a video frame and each of the mask's passes get a fresh budget.
    static let readBudget: TimeInterval = 25

    /// Swift. Opt-in longer budget for a read outside the Claude Code hook (Option B, CHE-287
    /// follow-up): a cold Vision start takes 25 to 41 s (`coldSeconds`), so a CLI user's first read
    /// after a pause, or after another Vision client ran, can spend all of `readBudget`.
    /// `CHEAPSHOT_READ_BUDGET=<seconds>` raises the read budget and the per-request deadline
    /// together, from `readBudget` up to `maxReadBudget` (the pre-CHE-201 100 s). It can only
    /// raise: a value under `readBudget`, over `maxReadBudget`, or not a finite number is ignored.
    /// It cannot reach the hooks: `cheapshot-read.sh`, which fails open if a read outlasts it,
    /// unsets the variable before it runs the binary (`ReadBudgetEnvironmentTests` pins that line),
    /// and so does `cheapshot-warm.sh`, whose fallback read must stay inside `warm_stale`.
    /// cheapshot-mcp returns text or an error, never pixels, so a longer read there fails closed.
    static let readBudgetEnvironmentKey = "CHEAPSHOT_READ_BUDGET"
    static let maxReadBudget: TimeInterval = 100

    /// The budget a user read gets: `readBudget`, or a valid `CHEAPSHOT_READ_BUDGET`.
    static func userReadBudget(environment: [String: String] = ProcessInfo.processInfo.environment) -> TimeInterval {
        guard let raw = environment[readBudgetEnvironmentKey]?.trimmingCharacters(in: .whitespaces),
              let value = TimeInterval(raw), value.isFinite,
              value >= readBudget, value <= maxReadBudget else { return readBudget }
        return value
    }

    /// The budget, and the per-request deadline, of `cheapshot warm` only (#109 follow-up): long
    /// enough for a cold start (25 to 41 s) to finish loading Vision's models, which is the whole
    /// point of a warm-up, where `readBudget` would stop it half way. Safe where 60 s would not be
    /// for a user read, because `WarmUp` reads only its built-in image (embedded bytes, no path
    /// and no input), so this budget can never reach a user's image, and nothing waits on it: the
    /// plugin's warm-up hook runs it detached and the Read hook waits on it at most
    /// `warm_wait` seconds (`plugin/hooks/cheapshot-read.sh`) before going ahead on its own clock.
    /// It ends (plus one cancel grace) before the Read hook stops trusting the run's pid file
    /// (`warm_stale`, 90 s); `WarmUpTests` pins that. No environment override.
    static let warmBudget: TimeInterval = 60

    /// Vision text recognition on one image. Boxes come back in pixels with a top-left origin.
    /// Banded by default (CHE-133): an image taller than `Bands.height` is also read as
    /// full-width bands at native scale, so small text on a tall capture is read.
    public static func recognize(image: CGImage, minConfidence: Float, languageCorrection: Bool = true,
                                 banded: Bool = true) throws -> OCRResult {
        try recognize(image: image, minConfidence: minConfidence, languageCorrection: languageCorrection,
                      banded: banded, budget: ReadBudget())
    }

    /// `banded` has no default here, for the reason `budget` has none: every internal call site
    /// says which read it is. Unbanded, or banded on an image at or under `Bands.height`, this is
    /// one whole-image request, byte for byte as before. Banded on a taller image: the whole
    /// request, then one request per band on a crop, merged by `Bands.merge`. Any band that
    /// fails or times out fails the read: there is no partial page.
    /// `wholeRead`, when given, is told the whole-image request's line count and seconds on a
    /// banded read (R2-2: the request main made, which `checked`'s cold count trigger reads).
    /// `frame` is where `image` sits in the image `budget.ahead` holds answers for; nil means it is
    /// not part of that image, so every request runs.
    static func recognize(image: CGImage, minConfidence: Float, languageCorrection: Bool = true,
                          banded: Bool, budget: ReadBudget, wholeRead: ((WholeRead) -> Void)? = nil,
                          at frame: CGRect? = nil) throws -> OCRResult {
        let tops = banded ? Bands.plan(height: image.height) : []
        // Checked before any request runs, so a refused image costs no Vision time.
        guard tops.count <= Bands.maxBands else {
            throw Failure(message: "vision: the image is \(image.height) px tall, over the \(Bands.maxBands)-band limit "
                          + "(\(Bands.height + (Bands.maxBands - 1) * Bands.stride) px), so it was not read")
        }
        let t0 = Date().timeIntervalSinceReferenceDate
        let whole = try accurate(image, minConfidence: minConfidence, languageCorrection: languageCorrection, budget: budget, at: frame)
        guard !tops.isEmpty else { return OCRResult(lines: whole, width: image.width, height: image.height) }
        // Main's trigger counts read lines only: an unread box (CHE-71) is not a line main saw.
        let read = WholeRead(count: readLines(whole).count, elapsed: Date().timeIntervalSinceReferenceDate - t0)
        wholeRead?(read)
        // Only the read's own first request: a code re-read of the whole image, with correction off, comes here too.
        if languageCorrection, let ahead = budget.ahead, let frame, frame == ahead.frame(of: image) {
            readAhead(ahead, whole: whole, elapsed: read.elapsed, tops: tops, minConfidence: minConfidence, budget: budget)
        }
        var next = tops.makeIterator()       // `readBands` reads every band once, in this order
        return try readBands(image, tops: tops, whole: whole, minConfidence: minConfidence) { band in
            let top = next.next()!
            return try accurate(band, minConfidence: minConfidence, languageCorrection: languageCorrection, budget: budget,
                         at: frame.map { CGRect(x: $0.minX, y: $0.minY + CGFloat(top), width: $0.width, height: CGFloat(Bands.height)) })
        }
    }

    /// The band half of a banded read, the request taken out so a test can drive it with a stub:
    /// crop each band at full width, read it with `read`, move its boxes down by the band's top,
    /// and merge with the whole pass. A crop that fails or comes back the wrong size, or a band
    /// read that throws, ends the read: there is no partial page. `minConfidence` is the read's
    /// floor: merge rule 5 keeps a cut fragment at confidence 0, and a read at a floor above 0
    /// drops it here, so the text output and the thin check never count a sliced reading as a
    /// read line. Mask's banded passes read at 0 and keep it, so it is still painted.
    static func readBands(_ image: CGImage, tops: [Int], whole: [OCRLine], minConfidence: Float,
                          read: (CGImage) throws -> [OCRLine]) throws -> OCRResult {
        var bands: [(top: Int, lines: [OCRLine])] = []
        for top in tops {
            // CGImage crops in its own pixel space, top-left origin, the same space as our boxes.
            let rect = CGRect(x: 0, y: top, width: image.width, height: Bands.height)
            guard let crop = image.cropping(to: rect), crop.width == image.width, crop.height == Bands.height else {
                throw Failure(message: "vision: could not cut the band at y = \(top), so the image was not read")
            }
            let lines = try read(crop)
            bands.append((top, lines.map { var l = $0; l.bbox = l.bbox.offsetBy(dx: 0, dy: CGFloat(top)); return l }))
        }
        // CHE-71: unread boxes (`observationLine`, empty text at confidence 0) stay out of the
        // merge, where a box with no text could stand in for a read line in the same place, and
        // are kept beside it: the floor below drops them on any read above 0.
        let unread = whole.filter(isUnread) + bands.flatMap { $0.lines.filter(isUnread) }
        let merged = Bands.merge(whole: readLines(whole), bands: bands.map { ($0.top, readLines($0.lines)) },
                                 imageHeight: image.height)
        // Every Vision line already passed the floor, so only rule 5's confidence-0 fragments and
        // the unread boxes can fall under it.
        return OCRResult(lines: (merged.lines + unread).filter { $0.confidence >= minConfidence }, width: image.width,
                         height: image.height, alternates: merged.alternates)
    }

    /// One accurate whole-image request: the unbanded read.
    static func accurate(_ image: CGImage, minConfidence: Float, languageCorrection: Bool, budget: ReadBudget,
                         at frame: CGRect? = nil) throws -> [OCRLine] {
        try perform(.init(frame ?? .zero, correction: languageCorrection, minConfidence: minConfidence), on: image,
                    known: frame != nil, budget: budget)
    }

    /// The Vision request a job describes.
    static func request(_ job: ReadAhead.Job) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = job.fast ? .fast : .accurate
        request.usesLanguageCorrection = job.correction
        if let roi = job.roi { request.regionOfInterest = roi }
        return request
    }

    /// One job on `image`, its part of the read image already cut out. When its place in that image
    /// is `known`, what the read already has for it, an answer or this process's own failure, is
    /// used instead of a new request. Not once the budget is spent: the request then says so.
    static func perform(_ job: ReadAhead.Job, on image: CGImage, known: Bool, budget: ReadBudget) throws -> [OCRLine] {
        if known, budget.remaining > 0, let ahead = budget.ahead {
            if let failure = ahead.failure(job) { throw failure }
            if let lines = ahead.lines(job) { return lines }
        }
        if !job.fast, budget.remaining > 0, let remote = budget.remote { return try remote(job, image) }
        return try perform(request(job), on: image, minConfidence: job.minConfidence, roi: job.roi, budget: budget)
    }

    /// Runs what a banded read asks for after its whole-image request, side by side: the bands, the
    /// fast probe, and the region requests the CHE-133 guard's unbanded page will make. That page's
    /// own whole-image request is a second, separate one, as before: a helper's first (`VisionPool.run`).
    /// Nothing is sent for the rest of the read after a cold whole-image request (`elapsed`), or one
    /// that found no text: `checked` tells a blank image from a cold start by the seconds a pass took,
    /// so that pass runs one request after another, as before. A pass with helpers is judged by its
    /// seconds in one case, a Vision error (CHE-653): either way that ends in a retry or an error,
    /// never in a blank page.
    static func readAhead(_ ahead: ReadAhead, whole: [OCRLine], elapsed: Double, tops: [Int], minConfidence: Float,
                          budget: ReadBudget) {
        guard elapsed < coldSeconds, !readLines(whole).isEmpty else { ahead.close(); return }
        let image = ahead.image, full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ahead.whole = (ReadAhead.Job(full, minConfidence: minConfidence), whole)
        // The probe first: this process always takes the first job, so the check on what was read never
        // rests on a helper.
        var jobs = [ReadAhead.Job(full, fast: true, correction: false, minConfidence: minConfidence)]
        jobs += tops.map { ReadAhead.Job(CGRect(x: 0, y: $0, width: image.width, height: Bands.height), minConfidence: minConfidence) }
        if ahead.guarded {
            let lines = Layout.sorted(readLines(whole))
            jobs += Layout.monospaceRuns(lines).compactMap { runRegion(lines, $0, in: full) }.map {
                .init(full, correction: false, minConfidence: minConfidence, roi: normalized($0, width: image.width, height: image.height))
            }
        }
        fetch(jobs, ahead, budget: budget)
    }

    /// Runs `jobs` through `ahead`, this process's share in its own Vision.
    static func fetch(_ jobs: [ReadAhead.Job], _ ahead: ReadAhead, budget: ReadBudget) {
        ahead.fetch(jobs, budget: budget) { job in
            guard let part = job.rect == ahead.frame(of: ahead.image) ? ahead.image : ahead.image.cropping(to: job.rect),
                  part.width == job.width, part.height == job.height else { throw Failure(message: "vision: could not cut a part") }
            return try perform(job, on: part, known: false, budget: budget)
        }
    }

    /// The part of the image a monospace run is read again on: its lines' boxes and 4 px around them.
    static func runRegion(_ lines: [OCRLine], _ run: Range<Int>, in full: CGRect) -> CGRect? {
        let region = run.reduce(CGRect.null) { $0.union(lines[$1].bbox) }.insetBy(dx: -4, dy: -4).intersection(full)
        return region.isEmpty ? nil : region
    }

    /// A run's region in whole pixels, the crop a banded read cuts.
    static func cropRegion(_ region: CGRect, in full: CGRect) -> CGRect { region.integral.intersection(full) }

    /// Full screenshot pipeline: recognize with correction on, find monospace runs, recognize each
    /// run's region again with correction off (so hashes and tokens are not "corrected" into words),
    /// then lay out with indentation and fences. Banded by default, as `recognize`.
    public static func recognizeLayout(image: CGImage, minConfidence: Float, banded: Bool = true) throws -> [RenderedLine] {
        try recognizeLayout(image: image, minConfidence: minConfidence, banded: banded, budget: ReadBudget())
    }

    /// `recognizeLayout` inside a read that may already have spent part of `budget`.
    static func recognizeLayout(image: CGImage, minConfidence: Float, banded: Bool, budget: ReadBudget,
                                wholeRead: ((WholeRead) -> Void)? = nil,
                                alternates: (([OCRLine]) -> Void)? = nil) throws -> [RenderedLine] {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let ahead = budget.ahead?.image === image ? budget.ahead : nil
        let first = try recognize(image: image, minConfidence: minConfidence, banded: banded, budget: budget,
                                  wholeRead: wholeRead, at: ahead.map { _ in full })
        // CHE-816: the readings the band merge set aside, for the text path's alternates pass.
        alternates?(first.alternates)
        // A banded image re-reads its runs on a crop through the banded reader; any other image
        // keeps the region-of-interest request exactly as before.
        let cropRuns = banded && !Bands.plan(height: image.height).isEmpty
        var lines = Layout.sorted(readLines(first.lines))
        // Detected once, on the first pass, and then used verbatim for the render. Re-detecting
        // after the replacement would judge different strings: the uncorrected text has different
        // character counts, so a region that was worth re-OCR'ing could come back unfenced.
        let runs = Layout.monospaceRuns(lines)
        if cropRuns, let ahead {
            // The requests `regionRead` makes below: each run's crop whole, then its bands.
            var jobs: [ReadAhead.Job] = []
            for run in runs {
                guard let r = runRegion(lines, run, in: full).map({ cropRegion($0, in: full) }) else { continue }
                jobs.append(.init(r, correction: false, minConfidence: minConfidence))
                for top in Bands.plan(height: Int(r.height)) {
                    let band = CGRect(x: r.minX, y: r.minY + CGFloat(top), width: r.width, height: CGFloat(Bands.height))
                    jobs.append(.init(band, correction: false, minConfidence: minConfidence))
                }
            }
            fetch(jobs, ahead, budget: budget)
        }
        for run in runs.reversed() {                             // reversed so earlier indices stay valid
            guard let region = runRegion(lines, run, in: full) else { continue }
            // Only a line-for-line replacement is safe to take. The confidence floor, the pad, and
            // Vision merging or splitting rows inside a crop can all return fewer lines than the
            // run had, and swapping that in would silently drop text from the output and the
            // ledger. A short replacement falls back to the corrected first-pass lines, which stay
            // fenced, and keeps every run range valid for the render below.
            let attempt: () throws -> [OCRLine]
            if cropRuns {
                attempt = { try regionRead(image, region: region, minConfidence: minConfidence, budget: budget) }
            } else {
                let job = ReadAhead.Job(full, correction: false, minConfidence: minConfidence,
                                        roi: normalized(region, width: image.width, height: image.height))
                attempt = { try perform(job, on: image, known: ahead != nil, budget: budget) }
            }
            guard let replacement = try regionLines(attempt).map(readLines), replacement.count == run.count else { continue }
            lines.replaceSubrange(run, with: Layout.sorted(replacement))
        }
        return Layout.render(lines, runs: runs)
    }

    /// The monospace re-read on a banded image: crop the run's region (whole pixels) and read it
    /// with correction off through the banded reader, boxes moved back into image pixels.
    static func regionRead(_ image: CGImage, region: CGRect, minConfidence: Float, budget: ReadBudget) throws -> [OCRLine] {
        let r = cropRegion(region, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isEmpty, let crop = image.cropping(to: r) else { throw Failure(message: "vision: could not cut a run region") }
        let read = try recognize(image: crop, minConfidence: minConfidence, languageCorrection: false, banded: true, budget: budget,
                                 at: budget.ahead?.image === image ? r : nil)
        return read.lines.map { var l = $0; l.bbox = l.bbox.offsetBy(dx: r.minX, dy: r.minY); return l }
    }

    /// The region re-OCR's error policy: an ordinary failure means "keep the first-pass lines"
    /// (nil); a timeout is rethrown, because a wedged Vision would cost one deadline per run.
    static func regionLines(_ attempt: () throws -> [OCRLine]) throws -> [OCRLine]? {
        do { return try attempt() } catch let f as Failure where f.timedOut { throw f } catch { return nil }
    }

    // MARK: - Cold-start retry

    /// Whether a run found text. `empty` after a run that `retried` is a screenshot-like image, or
    /// any image read cold (CHE-34), that still read as blank: a caller should treat that as a
    /// likely OCR failure, not as a photo.
    public enum Status: String { case ok, empty }

    /// `recognizeLayout` plus the cold-start check. `retried` is true when a second pass ran;
    /// `screenshotLike` is the image heuristic most retries are gated on (a cold empty pass is
    /// retried whatever it says, CHE-34). `thin` is true when the kept pass leaves too much of
    /// the fast probe's text unread (`ReadCoverage.isThin`), or the probe failed: mask refuses
    /// such a read. It has no default, so every source states it.
    public struct CheckedLayout {
        public let lines: [RenderedLine]
        public let retried: Bool
        public let screenshotLike: Bool
        public let thin: Bool
        /// The fast probe's boxes (nil: the probe failed), once `checked` ran it. CHE-227: the
        /// text path measures `thin` again with them when it emits main's unbanded page instead
        /// of `lines`. `probed` false (a stub that ran no probe) keeps `thin` as it is.
        var probe: [CGRect]? = nil
        var probed = false
        /// CHE-816: the readings `Bands.merge` set aside on this read (every pass that ran), which
        /// the text path's redaction also reads. Empty on an unbanded read.
        /// Kept from every attempt, a discarded cold-start pass included, and taken from the
        /// language-corrected pass only (monospace crop re-reads set none aside). Both only add
        /// hiding: an alternate the emitted boxes do not hold blanks its box (fails closed).
        var alternates: [OCRLine] = []
        /// CHE-837: the fast probe's read lines, text included (nil: no probe ran, or it failed),
        /// so mask can paint what the probe read and the kept pass did not.
        var probeLines: [OCRLine]? = nil
        public var status: Status { lines.isEmpty ? .empty : .ok }

        /// `thin` for the page the caller emits: `lines` itself, or another read of the same
        /// image (main's unbanded page) measured against the same probe.
        func thin(emitting other: [RenderedLine]?) -> Bool {
            guard let other, probed else { return thin }
            return ReadCoverage.isThin(probe: probe, read: other.map(\.bbox))
        }
    }

    /// A first pass slower than this was a cold start: macOS `aned` was compiling Vision's models.
    /// Warm runs take 0.2 to 0.6 s on a 1500x2000 image; cold runs 25 to 41 s.
    static let coldSeconds: Double = 3
    /// A cold pass with fewer lines than this share of the fast probe's count dropped lines.
    /// The fast recognizer over-counts slightly (94 vs 81 lines on an 80-line image), so a
    /// healthy accurate pass sits near 0.86 to 1.0 of it; 8 of 40 dropped is 0.8.
    static let shortRatio: Double = 0.85
    /// Below this many probe lines the ratio is noise.
    static let minProbeLines = 5

    /// The full pipeline with one in-process retry. On some cold starts (`aned` compiling the
    /// accurate recognizer twice under contention) Vision returns no lines, or drops lines, with
    /// no error. By the time the first pass returns the models are compiled, so a second pass in
    /// the same process is warm and cheap. An empty pass is retried on a screenshot-like image,
    /// or on any image when the pass was cold (CHE-34: a wide strip or a terminal over a busy
    /// wallpaper is not screenshot-like, and a cold start can drop every line there). A warm empty
    /// pass on a photo is an answer: a photo with no text is expected to come back empty. A
    /// short, non-empty pass is retried on screenshot-like images only, and any pass that leaves
    /// the fast probe's text unread (`ReadCoverage.isThin`) is retried whatever the image.
    public static func recognizeLayoutChecked(image: CGImage, minConfidence: Float, banded: Bool = true) throws -> CheckedLayout {
        try recognizeLayoutChecked(image: image, minConfidence: minConfidence, banded: banded, budget: ReadBudget())
    }

    /// One read, one budget: both passes, their region passes and the probe all draw on `budget`.
    static func recognizeLayoutChecked(image: CGImage, minConfidence: Float, banded: Bool, budget: ReadBudget) throws -> CheckedLayout {
        let shot = isScreenshotLike(image)
        var whole: WholeRead? = nil
        var alts: [OCRLine] = []          // CHE-816: set-aside readings, kept across a retry
        var probed: [OCRLine]? = nil      // CHE-837: the last probe's lines, which `checked` judged with
        var passes = 0
        var result = try checked(
            screenshotLike: shot,
            run: {
                passes += 1
                if passes > 1 { budget.ahead?.close() }      // a retry asks Vision again for everything
                return try recognizeLayout(image: image, minConfidence: minConfidence, banded: banded, budget: budget,
                                           wholeRead: { whole = $0 }, alternates: { alts += $0 })
            },
            whole: { whole },
            probe: {
                probed = nil
                probed = try fastLines(image: image, minConfidence: minConfidence, budget: budget).map(readLines)
                return probed.map { $0.map(\.bbox) }
            },
            now: { Date().timeIntervalSinceReferenceDate })
        result.alternates = alts
        result.probeLines = probed
        return result
    }

    /// The decision and the retry with Vision taken out, so tests can drive it with stubs.
    /// A first pass that throws a cold Vision error is retried once, inside the same budget
    /// (CHE-653); a warm error, a timeout and a spent budget are not.
    /// `probe` (the fast recognizer, untiled, about 0.1 to 0.7 s, no Neural Engine compile) runs
    /// once on every read, after the first pass: the thin check needs its boxes whatever the
    /// classifier or the clock say (plan 2R).
    /// `whole` gives the first run's whole-image request (line count, seconds) on a banded read,
    /// nil on an unbanded one; it is read once, right after the first run.
    /// A probe that fails (nil) is run once more before the read is judged (CHE-222, N1-6), so a
    /// passing re-probe spares a full retry that a nil probe always forces. Still nil, the read is
    /// retried as before: it stays thin, but the text path prints the retry's lines, and callers
    /// read `retried` with an empty status as a likely OCR failure, not as a photo.
    static func checked(screenshotLike: Bool, run: () throws -> [RenderedLine], whole: () -> WholeRead? = { nil },
                        probe: () throws -> [CGRect]?, now: () -> Double) throws -> CheckedLayout {
        var t0 = now()
        var first: [RenderedLine]
        var retried = false
        do {
            first = try run()
        } catch let f as Failure where f.timedOut {
            // A timeout or a spent budget is the read's answer (CHE-201): a retry would cost
            // another deadline, and nothing starts once the budget is gone.
            throw f
        } catch let f as Failure {
            // CHE-653: a cold Vision start can throw before it reads anything (Vision's
            // CRImageReaderError 1 at about 25 s, an `aned` compile); a warm failure takes a
            // fraction of a second. By the time a cold pass throws the models are compiled, so
            // one retry in the same process is warm and cheap. It draws on the same budget, so
            // the read still ends inside the hook's watchdog. A warm error is the read's answer,
            // and so is any failure `perform` did not throw (a band that could not be cut): it
            // would only fail again and spend the rest of the budget doing so.
            guard f.transient, now() - t0 >= coldSeconds else { throw f }
            retried = true
            t0 = now()                        // the retry is timed on its own, not on the failed pass
            first = try run()                 // exactly one retry; a second throw fails the read
        }
        let elapsed = now() - t0
        let firstWhole = whole()
        var boxes = try probe()
        if boxes == nil { boxes = try probe() }
        guard try needsRetry(first: first, elapsed: elapsed, whole: firstWhole, screenshotLike: screenshotLike,
                             probe: boxes) else {
            return CheckedLayout(lines: first, retried: retried, screenshotLike: screenshotLike, thin: false,
                                 probe: boxes, probed: true)
        }
        // A retry that throws keeps the first answer: the first pass did not fail, it was thin.
        // A timed-out retry costs at most one deadline and never turns into a passing empty read.
        // A spent read budget is the exception: the read has run out of time, so it fails.
        let second: [RenderedLine]
        do { second = try run() } catch let f as Failure where f.outOfBudget { throw f } catch { second = [] }
        let kept = keep(first: first, second: second, probe: boxes)
        return CheckedLayout(lines: kept, retried: true, screenshotLike: screenshotLike,
                             thin: ReadCoverage.isThin(probe: boxes, read: kept.map(\.bbox)), probe: boxes, probed: true)
    }

    /// The pass a retried read keeps (CHE-222, N1-5). With probe boxes, the pass that leaves fewer
    /// of them unread (`ReadCoverage.unread`), so a complete retry in fewer, merged lines beats a
    /// thin first pass, and a thin retry in more, fragmented lines does not replace a complete
    /// one. A tie on coverage, no probe, or a probe below `ReadCoverage.minProbe` usable boxes
    /// (noise to `isThin` too) goes to the pass with more lines, then to the first.
    static func keep(first: [RenderedLine], second: [RenderedLine], probe: [CGRect]?) -> [RenderedLine] {
        if let probe, ReadCoverage.usableCount(probe) >= ReadCoverage.minProbe {
            let a = ReadCoverage.unread(probe: probe, read: first.map(\.bbox)).count
            let b = ReadCoverage.unread(probe: probe, read: second.map(\.bbox)).count
            if a != b { return b < a ? second : first }
        }
        return second.count > first.count ? second : first
    }

    /// The line count and seconds of a banded read's whole-image request.
    struct WholeRead: Equatable {
        var count: Int
        var elapsed: Double
    }

    /// Main's trigger, unchanged and fed the probe's box count, or a thin first pass
    /// (`ReadCoverage.isThin`, which no classifier or clock gates). Main's trigger reads main's
    /// own read: the pass itself on an unbanded read, the whole-image request (`whole`, its count
    /// and its own seconds) on a banded one (R2-2). The band requests run warm after it, so
    /// counting their time would call every tall read cold, and their lines would hide a short
    /// whole pass. The empty branch also reads the full pass: a banded pass that is empty means the
    /// whole pass was empty too, so that only adds retries. On an unbanded read, main retrying
    /// implies this retries (`OCRRetryDifferentialTests`). On a banded read main's trigger is fed
    /// the whole-image request's own count and seconds, taken before main's monospace region
    /// re-reads, which main's clock and count also covered; the cold starts measured (25 to 41 s)
    /// all land on that request. The one case where main retries and this may not is a warm whole
    /// request within a region re-read's time (about 0.2 to 0.6 s) of 3 s on a page with
    /// monospace runs; there the thin check still applies.
    static func needsRetry(first: [RenderedLine], elapsed: Double, whole: WholeRead? = nil, screenshotLike: Bool,
                           probe: [CGRect]?) throws -> Bool {
        let main = whole ?? WholeRead(count: first.count, elapsed: elapsed)
        return try shouldRetry(firstCount: main.count, elapsed: main.elapsed, screenshotLike: screenshotLike, probe: { probe?.count })
            || (first.isEmpty && shouldRetry(firstCount: 0, elapsed: elapsed, screenshotLike: screenshotLike, probe: { probe?.count }))
            || ReadCoverage.isThin(probe: probe, read: first.map(\.bbox))
    }

    /// Retry when a pass read as empty on a screenshot-like image or cold on any image (CHE-34),
    /// or when a cold pass on a screenshot-like image came back well short of the fast probe's
    /// line count. An empty pass needs no probe count. Only a spent read budget escapes the probe
    /// (see `fastBoxes`). `checked` runs this check once, so at most one retry comes from it,
    /// whatever it says. A first pass that threw a cold error (CHE-653) is the one other retry:
    /// then this judges that warm re-run, and a read runs at most three passes in all.
    static func shouldRetry(firstCount: Int, elapsed: Double, screenshotLike: Bool, probe: () throws -> Int?) throws -> Bool {
        if firstCount == 0 { return screenshotLike || elapsed >= coldSeconds }
        guard screenshotLike else { return false }
        guard elapsed >= coldSeconds, let p = try probe(), p >= minProbeLines else { return false }
        return Double(firstCount) < shortRatio * Double(p)
    }

    /// The fast recognizer's whole-image boxes: no language correction, no Neural Engine compile,
    /// never banded. Used only to check a read's coverage (`fastLines` without the text).
    /// Read lines only, like the read it is compared with: an unread box (CHE-71) at
    /// `--min-confidence 0` would otherwise count as coverage the read missed.
    static func fastBoxes(image: CGImage, minConfidence: Float, budget: ReadBudget) throws -> [CGRect]? {
        try fastLines(image: image, minConfidence: minConfidence, budget: budget).map { readLines($0).map(\.bbox) }
    }

    /// The fast recognizer's whole-image lines, text included. Its text is never output: it
    /// misreads IPs as "192. 168. 42.17", which would slip past redaction. The one reader of the
    /// text is the redact engine (CHE-68), which only ever adds paint from it (a rule match, or a
    /// line the accurate read missed), so a misread can cost a box, never remove one.
    static func fastLines(image: CGImage, minConfidence: Float, budget: ReadBudget) throws -> [OCRLine]? {
        let frame = budget.ahead?.frame(of: image)
        let job = ReadAhead.Job(frame ?? .zero, fast: true, correction: false, minConfidence: minConfidence)
        // A failed or timed-out probe is nil, which is thin. A spent read budget is rethrown: the
        // read has run out of time and must fail, not return its first pass late.
        do { return try perform(job, on: image, known: frame != nil, budget: budget) }
        catch let f as Failure where f.outOfBudget { throw f }
        catch { return nil }
    }

    /// At least 200 x 200 px and mostly flat colour. A UI screenshot is dominated by a few exact
    /// background and text colours; a photo spreads over many. Measured on a 64 x 64 thumbnail
    /// with each channel cut to 4 bits: the 4 most common colours must cover half the pixels.
    public static func isScreenshotLike(_ image: CGImage) -> Bool {
        guard image.width >= 200, image.height >= 200 else { return false }
        return flatColorShare(image) >= 0.5
    }

    /// Share of a 64 x 64 thumbnail covered by its 4 most common 12-bit colours.
    static func flatColorShare(_ image: CGImage) -> Double {
        let side = 64
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
        ctx.interpolationQuality = .none            // nearest neighbour: keep exact UI colours
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data else { return 0 }
        let px = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var counts: [Int: Int] = [:]
        for i in 0..<(side * side) {
            let r = Int(px[i * 4] >> 4), g = Int(px[i * 4 + 1] >> 4), b = Int(px[i * 4 + 2] >> 4)
            counts[(r << 8) | (g << 4) | b, default: 0] += 1
        }
        let top = counts.values.sorted(by: >).prefix(4).reduce(0, +)
        return Double(top) / Double(side * side)
    }

    /// Every Vision request goes through here, under a deadline: `gate` runs it on its own thread
    /// and fails with `Failure.timedOut` when Vision has no answer in time, or `outOfBudget` when
    /// the read's `budget` is spent (CHE-135). `budget` has no default on purpose: every request
    /// must name the read it belongs to, so a new call site cannot silently get a fresh budget.
    /// `deadline` nil means the budget's own per-request deadline (`ReadBudget.requestDeadline`:
    /// `requestDeadline` for a user read, `warmBudget` for the warm-up).
    static func perform(_ request: VNRecognizeTextRequest, on image: CGImage, minConfidence: Float, roi: CGRect?,
                        deadline: TimeInterval? = nil, gate: VisionGate = .shared,
                        budget: ReadBudget) throws -> [OCRLine] {
        try bounded(budget: budget, deadline: budget.deadline(for: deadline), gate: gate, cancel: { request.cancel() }) {
            try performUnbounded(request, on: image, minConfidence: minConfidence, roi: roi)
        }
    }

    /// One request under the read's budget: no request starts once the budget is spent, the
    /// request's deadline is cut to what is left, and an answer that lands after the budget is
    /// refused. Each of those throws `Failure.outOfBudget`. The seam the tests drive with stubs.
    static func bounded<T>(budget: ReadBudget, deadline: TimeInterval, gate: VisionGate,
                           cancel: @escaping () -> Void, _ body: @escaping () throws -> T) throws -> T {
        func spent(_ detail: String = "") -> Failure {
            // The hook matches the words up to "so it was stopped" (cheapshot-read.sh,
            // said_out_of_time); the remedy after them is for a person at a terminal (CHE-201).
            Failure(message: "vision: the read used up its \(String(format: "%g", budget.total)) s budget, so it was stopped\(detail): "
                    + "the image took too long to read; retry, or crop it",
                    outOfBudget: true)
        }
        let left = budget.remaining
        guard left > 0 else { throw spent() }
        let value: T
        do { value = try gate.run(deadline: min(deadline, left), cancel: cancel, body) }
        catch {
            // Any failure once the budget is spent (the cut deadline firing, or an error that
            // landed with it) is the budget's: the retry and the probe must not swallow it.
            guard budget.remaining <= 0 else { throw error }
            throw spent(" (\(error))")
        }
        guard budget.remaining > 0 else { throw spent() }
        return value
    }

    /// The request itself, with no time limit. Runs on the gate's worker thread: the handler, the
    /// results and the word boxes are all touched there, and only `[OCRLine]` values come back.
    static func performUnbounded(_ request: VNRecognizeTextRequest, on image: CGImage, minConfidence: Float, roi: CGRect?) throws -> [OCRLine] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch {
            throw Failure(message: "vision: \(error.localizedDescription)", transient: true)
        }
        var lines: [OCRLine] = []
        for o in request.results ?? [] {
            let top = o.topCandidates(1).first
            guard var line = observationLine(box: o.boundingBox, candidate: top.map { ($0.string, $0.confidence) },
                                             minConfidence: minConfidence, roi: roi,
                                             width: image.width, height: image.height) else { continue }
            if let top {
                let cells = wordCells(top, lineWidth: line.bbox.width, roi: roi, width: image.width, height: image.height)
                line.cellWidth = cells?.width
                line.cellVariation = cells?.variation
            }
            lines.append(line)
        }
        return lines
    }

    /// One Vision observation as a line, Vision taken out so a test can drive it with a stub.
    /// `box` is Vision's normalized, bottom-left box, relative to `roi` when there is one;
    /// `candidate` is its top candidate's string and confidence.
    ///
    /// CHE-71 (CS-48): an observation with a box and no candidate is text Vision found and could
    /// not read. It used to be dropped, so the mask never painted it. It is now a line with empty
    /// text at confidence 0: under every read path's floor (0.3 by default, so the text output
    /// is unchanged), and kept by mask's confidence-0 passes, which paint it as low confidence.
    /// `readLines` keeps it out of the text output even at `--min-confidence 0`.
    static func observationLine(box normalizedBox: CGRect, candidate: (text: String, confidence: Float)?,
                                minConfidence: Float, roi: CGRect?, width: Int, height: Int) -> OCRLine? {
        let text = candidate.map { OCRConfusables.foldMixedASCII($0.text) } ?? ""
        let confidence = candidate?.confidence ?? 0
        guard confidence >= minConfidence else { return nil }
        // With a regionOfInterest, Vision reports boxes relative to that region.
        var box = normalizedBox
        if let roi = roi {
            box = CGRect(x: roi.minX + box.minX * roi.width, y: roi.minY + box.minY * roi.height,
                         width: box.width * roi.width, height: box.height * roi.height)
        }
        // The layout arithmetic quantizes rows with Int(minY / pitch), which traps on a
        // non-finite value. Vision never gets to feed one in.
        let bbox = pixels(box, width: width, height: height)
        guard bbox.origin.x.isFinite, bbox.origin.y.isFinite, bbox.width.isFinite, bbox.height.isFinite else { return nil }
        return OCRLine(text: text, bbox: bbox, confidence: confidence)
    }

    /// True for a line from an observation with no text candidate (`observationLine`): empty text
    /// at confidence 0. A line Vision read as empty at a real confidence is not one, and keeps the
    /// treatment it had before CHE-71.
    static func isUnread(_ line: OCRLine) -> Bool { line.text.isEmpty && line.confidence == 0 }

    /// The lines the text output lays out: every line but the unread boxes (CHE-71), so a read
    /// at `--min-confidence 0` prints no empty line and its fences and indents are as before.
    static func readLines(_ lines: [OCRLine]) -> [OCRLine] { lines.filter { !isUnread($0) } }

    /// The per-character cell width measured from Vision's word boxes, and how much those words
    /// disagree. `boundingBox(for:)` resolves at word granularity, which is the only estimate
    /// that separates a fixed-width font from prose: the whole-line width over the string length
    /// is skewed by inserted spaces, corrected tokens and ink-fit boxes, and lands in the same
    /// range for both. This half only walks the string and asks Vision for each word's box; the
    /// thresholds and the statistics live in `cellStatistics`, which has no Vision in it.
    static func wordCells(_ top: VNRecognizedText, lineWidth: CGFloat, roi: CGRect?,
                          width: Int, height: Int) -> (width: CGFloat, variation: CGFloat)? {
        let s = top.string
        var words: [(width: CGFloat, count: Int)] = []
        var i = s.startIndex
        while i < s.endIndex {
            guard !s[i].isWhitespace else { i = s.index(after: i); continue }
            var j = i
            while j < s.endIndex, !s[j].isWhitespace { j = s.index(after: j) }
            defer { i = j }
            let n = s.distance(from: i, to: j)
            guard n >= minimumWordChars, let word = try? top.boundingBox(for: i..<j) else { continue }
            var box = word.boundingBox
            if let roi = roi {
                box = CGRect(x: roi.minX + box.minX * roi.width, y: roi.minY + box.minY * roi.height,
                             width: box.width * roi.width, height: box.height * roi.height)
            }
            words.append((box.width * CGFloat(width), n))
        }
        return cellStatistics(words: words, lineWidth: lineWidth)
    }

    /// The pure half of `wordCells`: each word's box width in pixels and its character count,
    /// into the line's median per-word cell width and the coefficient of variation of those cells.
    /// Words under `minimumWordChars` are too short for the division to mean anything, and a box wider
    /// than 90% of the line is Vision handing back the line box for a range it could not resolve;
    /// a non-positive or non-finite width is no box at all. Fewer than three usable words is no
    /// evidence at all.
    static func cellStatistics(words: [(width: CGFloat, count: Int)], lineWidth: CGFloat)
        -> (width: CGFloat, variation: CGFloat)? {
        var cells: [CGFloat] = []
        for (w, n) in words {
            guard n >= minimumWordChars, w.isFinite, w > 0, w <= 0.9 * lineWidth else { continue }
            cells.append(w / CGFloat(n))
        }
        guard cells.count >= 3 else { return nil }
        let mean = cells.reduce(0, +) / CGFloat(cells.count)
        guard mean > 0 else { return nil }
        let variance = cells.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / CGFloat(cells.count)
        return (Layout.median(cells), variance.squareRoot() / mean)
    }

    /// Vision: normalized, bottom-left origin. Ours: pixels, top-left origin.
    static func pixels(_ r: CGRect, width: Int, height: Int) -> CGRect {
        let w = CGFloat(width), h = CGFloat(height)
        return CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
    }

    static func normalized(_ r: CGRect, width: Int, height: Int) -> CGRect {
        let w = CGFloat(width), h = CGFloat(height)
        return CGRect(x: r.minX / w, y: (h - r.maxY) / h, width: r.width / w, height: r.height / h)
    }
}
