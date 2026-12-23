// Swift. The answers one read already has, so that several of its Vision requests can run at once.
//
// The read itself stays serial code (`OCR.recognizeLayoutChecked`, `Pipeline.readImage`): it asks
// for one request at a time and decides what to do next. Once the whole-image request has come back
// warm, `ReadAhead` sends the requests that code is about to make to helper processes
// (`VisionPool`), and `OCR.perform` takes the answer from here when there is one. A request with no
// answer here runs in this process, as before, so a helper that fails costs time and never text.
//
// Nothing is sent, and no answer is kept, unless the whole-image request found text and was warm
// (under `OCR.coldSeconds`): on a cold start two processes compiling Vision's models at once is what
// makes Vision drop lines without an error. For the same reason a helper is used only after it has
// read the whole image as this process did: the same text, in the same places. A retry closes it: the second pass, and every request after
// it, asks Vision again.
import Foundation
import CoreGraphics

final class ReadAhead: @unchecked Sendable {
    /// One Vision request on a part of the image. `x`...`height` is the part, in image pixels;
    /// `roi` is Vision's normalized region inside that part, or nil for all of it.
    struct Job: Hashable, Codable, Sendable {
        var x: Int, y: Int, width: Int, height: Int
        var fast = false, correction = true
        var minConfidence: Float
        var roi: CGRect? = nil

        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
        init(_ rect: CGRect, fast: Bool = false, correction: Bool = true, minConfidence: Float, roi: CGRect? = nil) {
            (x, y, width, height) = (Int(rect.minX), Int(rect.minY), Int(rect.width), Int(rect.height))
            (self.fast, self.correction, self.minConfidence, self.roi) = (fast, correction, minConfidence, roi)
        }
        /// By hand: `CGRect` is `Hashable` only from macOS 15, and the package targets 13.
        func hash(into h: inout Hasher) {
            h.combine(x); h.combine(y); h.combine(width); h.combine(height); h.combine(fast); h.combine(correction)
        }
    }

    /// The image being read. A job is about this image and no other, so callers compare identity.
    let image: CGImage
    /// This read and no other: an image's address can be used again for the next one.
    let id = UUID()
    /// True when the caller will also read the page unbanded (the CHE-133 guard), so its region
    /// requests are worth sending with the bands.
    let guarded: Bool
    private let pool: VisionPool?
    private let lock = NSLock()
    private var done: [Job: [OCRLine]] = [:]   // guarded by `lock`
    private var open = true                    // guarded by `lock`
    private var failed: [Job: Error] = [:]     // guarded by `lock`
    /// This process's own whole-image request and its answer. A helper has to give the same one before
    /// it is used. Set by `OCR.readAhead`, before the first `fetch`.
    var whole: (job: Job, lines: [OCRLine])? = nil

    init(image: CGImage, guarded: Bool, pool: VisionPool?) {
        self.image = image; self.guarded = guarded; self.pool = pool
    }

    /// The whole image's own frame when `other` is the image this holds answers for, else nil.
    func frame(of other: CGImage) -> CGRect? {
        other === image ? CGRect(x: 0, y: 0, width: image.width, height: image.height) : nil
    }

    func lines(_ job: Job) -> [OCRLine]? {
        lock.lock(); defer { lock.unlock() }
        return open ? done[job] : nil
    }

    func keep(_ job: Job, _ lines: [OCRLine]) {
        lock.lock(); defer { lock.unlock() }
        if open { done[job] = lines }
    }

    private func keep(_ job: Job, failure: Error) {
        lock.lock(); defer { lock.unlock() }
        if open { failed[job] = failure }
    }

    /// How `job` failed when this process ran it ahead of time. Given once: the read meets the failure
    /// where a serial read would, and asks Vision as many times as one.
    func failure(_ job: Job) -> Error? {
        lock.lock(); defer { lock.unlock() }
        return failed.removeValue(forKey: job)
    }

    /// Drops every answer and takes no more: the read is being retried, started cold or found no text at first.
    func close() {
        lock.lock(); defer { lock.unlock() }
        open = false; done = [:]; failed = [:]
    }

    /// Runs `jobs` side by side, this process taking its share through `own`, and keeps the answers.
    /// Never throws: a job a helper failed has no answer here, so the read makes that request itself,
    /// and one this process failed is met where the read asks for it.
    func fetch(_ jobs: [Job], budget: ReadBudget, own: @escaping (Job) throws -> [OCRLine]) {
        lock.lock()
        let todo = open ? jobs.filter { done[$0] == nil } : []
        lock.unlock()
        guard let pool, let whole, todo.count > 1 else { return }
        pool.run(todo, of: image, read: id, whole: whole, budget: budget, own: { job in
            do { return try own(job) } catch { self.keep(job, failure: error); throw error }
        }, answer: { self.keep($0, $1) })
    }
}
