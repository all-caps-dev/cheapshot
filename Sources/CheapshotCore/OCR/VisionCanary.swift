// Swift. A known-answer Vision read for `mask` (CHE-837).
//
// On 2026-12-12 the mini's disk filled, macOS kept purging the Neural Engine's compiled text
// models, and Vision degraded for every client on the machine. Some reads came back with fewer
// lines and no error (kind A): mask on the 2880x5800 banding fixture left four token rows
// unpainted, because mask paints only what it read. Every other mask gate compares the read with
// another Vision read of the same image, which a degraded Vision can shorten too.
//
// This check reads a page whose rows are known: drawn here, in code, from fixed words (no path,
// no input, nothing a rule redacts), 24 px rows on a page 2880 px wide: the width of the
// 2880x5800 banding fixture whose rows leaked, so each band crop holds its rows in the same
// proportion as that fixture's band crops (Vision's smallest readable text scales with the request's
// size, so a narrower page would be easier than the image it stands for). It makes the requests a banded read makes (the whole page, then each band's crop) and
// judges each one alone, so a short band read cannot hide behind the whole pass or the reverse:
// the whole read must cover every row, and each band read every row inside that band. When a
// row is left unread, or a request fails, `mask` refuses with `Masker.degradedRefusal` instead of
// painting a partial read; a request that ran out of time refuses as a timeout, not as a degraded
// Vision. No row sits within `Bands.edge` of a band edge.
//
// What it does not prove: that every degradation shortens this page. One that drops only rows
// unlike these (smaller, fainter, other fonts, a taller whole-image request) passes the check, and
// then only the fast probe's paint stands between a dropped row and the copy. The 2026-12-12 reads
// were not kept, so the page has not been read on a degraded Mac.
//
// A healthy verdict is kept for `healthyFor` seconds in this process only, so a `#pixels` run of
// several images pays for one check; each `cheapshot mask` run is its own process and pays once.
// A degraded verdict is never kept. Nothing is kept on disk, where a stale "healthy" would outlive
// a purge that started after it. The clock counts sleep, so a long-lived process that slept while
// the disk filled does not trust a verdict from before.
import Foundation
import CoreGraphics
import CoreText

enum VisionCanary {
    static let width = 2880, height = 600
    static let margin: CGFloat = 40
    /// Row sizes, top to bottom, with the pitch each takes: the banding fixture's 24 px on 40 px.
    static let sizes: [(px: CGFloat, pitch: CGFloat)] = Array(repeating: (24, 40), count: 12)

    /// How long a healthy verdict is trusted in one process.
    static let healthyFor: TimeInterval = 60

    /// The read's confidence floor. Clean text reads near 1.0 on a working Vision; a line under
    /// this counts as unread, which only ever refuses.
    static let floor: Float = 0.3

    private static let words = ["the", "release", "notes", "describe", "how", "redaction", "works", "on", "every",
                                "capture", "window", "settings", "account", "profile", "network", "server", "update",
                                "message", "archive", "project", "status", "with", "and", "from", "into", "after"]

    struct Page {
        let image: CGImage
        /// Ink box of every drawn row, top-left pixels, top to bottom.
        let rows: [CGRect]
        /// What each row says.
        let texts: [String]
    }

    /// The regions a banded read of the page requests: the whole page, then each band.
    static func regions() -> [(name: String, rect: CGRect)] {
        [("whole page", CGRect(x: 0, y: 0, width: width, height: height))]
            + Bands.plan(height: height).enumerated().map { i, top in
                ("band \(i + 1)", CGRect(x: 0, y: top, width: width, height: Bands.height))
            }
    }

    /// Interior band edges: a row's ink must keep `Bands.edge` (plus a pixel) clear of each.
    static func bandEdges() -> [CGFloat] {
        let tops = Bands.plan(height: height)
        return (tops.dropFirst().map { CGFloat($0) } + tops.map { CGFloat($0 + Bands.height) })
            .filter { $0 > 0 && $0 < CGFloat(height) }
    }

    /// The drawn page. Deterministic. A row that would come near a band edge moves below it.
    static func page() -> Page? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let ink = CGColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1)
        let clear = Bands.edge + 1
        let edges = bandEdges()
        var rows: [CGRect] = [], texts: [String] = []
        var y = margin
        for (k, size) in sizes.enumerated() {
            // The row's ink sits inside [y, y + px * 1.3]; push it below any edge that box nears.
            if let e = edges.first(where: { $0 > y - clear && $0 < y + size.px * 1.3 + clear }) { y = e + clear + 2 }
            guard y + size.pitch < CGFloat(height) - margin else { break }
            // Six words per row, picked by a fixed stride, so every row differs.
            let s = (0..<6).map { words[(k * 7 + $0 * 5) % words.count] }.joined(separator: " ")
            let font = CTFontCreateWithName("Helvetica" as CFString, size.px, nil)
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                  kCTForegroundColorAttributeName as NSAttributedString.Key: ink])
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: margin, y: CGFloat(height) - (y + size.px))
            let b = CTLineGetImageBounds(line, ctx)
            CTLineDraw(line, ctx)
            rows.append(CGRect(x: b.minX, y: CGFloat(height) - b.maxY, width: b.width, height: b.height))
            texts.append(s)
            y += size.pitch
        }
        guard let image = ctx.makeImage() else { return nil }
        return Page(image: image, rows: rows, texts: texts)
    }

    /// One request's answer: the line boxes it read (page pixels) or its error.
    typealias Read = (name: String, region: CGRect, result: Result<[CGRect], Error>)

    /// Why the check failed. `timedOut`: a request ran out of time or was refused by `VisionGate`
    /// (`OCR.Failure.timedOut`), which says Vision is slow or stuck, not that it misreads.
    struct Problem: Equatable {
        let detail: String
        var timedOut = false
    }

    /// nil when every read covers every row it should, else what went wrong with the first that
    /// did not. The whole page's read must cover every row; a band's, the rows inside the band.
    static func verdict(rows: [CGRect], reads: [Read]) -> Problem? {
        guard !reads.isEmpty else { return Problem(detail: "nothing was read") }
        for read in reads {
            let expected = rows.filter { read.region.contains($0) }
            switch read.result {
            case .failure(let error):
                let timedOut = (error as? OCR.Failure)?.timedOut ?? false
                return Problem(detail: "the \(read.name) read \(timedOut ? "timed out" : "failed") (\(error))", timedOut: timedOut)
            case .success(let boxes):
                let missed = ReadCoverage.unread(probe: expected, read: boxes)
                if !missed.isEmpty { return Problem(detail: "the \(read.name) read left \(missed.count) of \(expected.count) rows unread") }
            }
        }
        return nil
    }

    /// Whether a failed check runs once more: a cold-start error (`transient`) after the check has
    /// run at least `OCR.coldSeconds`, as `OCR.checked` retries a cold first pass. A timeout or a
    /// spent budget is not transient, so it is the answer.
    static func retriesCold(_ reads: [Read], elapsed: Double) -> Bool {
        guard elapsed >= OCR.coldSeconds else { return false }
        return reads.contains { if case .failure(let f as OCR.Failure) = $0.result { return f.transient }; return false }
    }

    /// The live reads: each region cropped and read alone, unbanded, with one fresh budget for all
    /// of them; read lines only (an unread box, CHE-71, is not a row read), moved into page pixels.
    /// A cold failure (`retriesCold`, timed from the check's start) runs all of it once more; a
    /// second failure is the answer.
    static func liveReads(_ image: CGImage) -> [Read] {
        func once() -> [Read] {
            let budget = ReadBudget()
            var reads: [Read] = []
            for (name, rect) in regions() {
                let result = Result { () throws -> [CGRect] in
                    guard let crop = image.cropping(to: rect) else { throw OCR.Failure(message: "vision: could not cut the \(name)") }
                    return OCR.readLines(try OCR.recognize(image: crop, minConfidence: floor, banded: false, budget: budget).lines)
                        .map { $0.bbox.offsetBy(dx: rect.minX, dy: rect.minY) }
                }
                reads.append((name, rect, result))
                if case .failure = result { break }
            }
            return reads
        }
        let t0 = ProcessInfo.processInfo.systemUptime
        let first = once()
        return retriesCold(first, elapsed: ProcessInfo.processInfo.systemUptime - t0) ? once() : first
    }

    /// The reader `problem()` uses. Test seam; swapped and restored by VisionCanaryTests.
    nonisolated(unsafe) static var reader: (CGImage) -> [Read] = liveReads

    /// Seconds on a clock that keeps counting while the Mac sleeps.
    static func continuousNow() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }

    /// The process's cache: when a healthy verdict was last reached (`continuousNow` seconds).
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var healthyAt: Double?
    }
    private static let cache = Cache()

    /// The check `mask` runs: nil when Vision read the whole page, else the problem.
    static func problem() -> Problem? {
        problem(read: reader, now: continuousNow)
    }

    /// The decision and the cache with Vision and the clock taken out, so tests drive them with
    /// stubs. The lock is held across the read, so two masks in one process never read at once.
    static func problem(read: (CGImage) -> [Read], now: () -> Double) -> Problem? {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if let at = cache.healthyAt, now() >= at, now() - at < healthyFor { return nil }
        cache.healthyAt = nil
        guard let page = page() else { return Problem(detail: "the check page could not be drawn") }
        let p = verdict(rows: page.rows, reads: read(page.image))
        if p == nil { cache.healthyAt = now() }
        return p
    }

    /// Tests only: forget the cached verdict.
    static func reset() {
        cache.lock.lock()
        cache.healthyAt = nil
        cache.lock.unlock()
    }
}
