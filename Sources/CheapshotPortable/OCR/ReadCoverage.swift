import Foundation
// CGRect and CGFloat come from CoreGraphics on Apple platforms and from Foundation itself on
// Windows and Linux, as in Layout.swift.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Swift. Whether a read covers the text a probe found (CHE-133, CHE-203; plan 2R "Thin read").
// The probe is the fast recognizer's whole-image boxes; the read is the accurate pass's lines.
// Counting lines fails where the fast pass splits one line into several boxes (775 boxes over
// 460 rows in G1), so the rule measures place, not count: a row split into k boxes adds k to both
// sides when it was read and k to the denominator only when it was not.
public enum ReadCoverage {
    /// Share of a probe box's area that must lie under read lines for the box to count as read.
    public static let boxShare: CGFloat = 0.5
    /// Share of usable probe boxes that must be covered; the same number as `OCR.shortRatio`.
    public static let minShare = 0.85
    /// Fewer usable probe boxes than this is never thin (photos); the same as `OCR.minProbeLines`.
    public static let minProbe = 5

    /// The usable probe boxes that less than `boxShare` of whose area lies under the union of
    /// the usable read boxes, in probe order. Boxes that are non-finite or have no area are
    /// dropped from both sides, so garbage never counts as read and is never asked for.
    public static func unread(probe: [CGRect], read: [CGRect]) -> [CGRect] {
        let reads = read.compactMap(usable)
        var out: [CGRect] = []
        for original in probe {
            guard let p = usable(original) else { continue }
            let clipped = reads.compactMap { r -> CGRect? in
                let i = r.intersection(p)
                return i.isNull || i.width <= 0 || i.height <= 0 ? nil : i
            }
            if unionArea(clipped) < boxShare * p.width * p.height { out.append(original) }
        }
        return out
    }

    /// How many probe boxes are usable: finite with a non-zero area.
    public static func usableCount(_ probe: [CGRect]) -> Int { probe.filter { usable($0) != nil }.count }

    /// True when the probe failed (nil), or when at least `minProbe` usable probe boxes exist and
    /// fewer than `minShare` of them are covered.
    public static func isThin(probe: [CGRect]?, read: [CGRect]) -> Bool {
        guard let probe else { return true }
        let usableProbe = probe.filter { usable($0) != nil }
        guard usableProbe.count >= minProbe else { return false }
        let covered = usableProbe.count - unread(probe: usableProbe, read: read).count
        return Double(covered) < minShare * Double(usableProbe.count)
    }

    /// The box standardized, or nil when any part is non-finite or its area is zero or overflows.
    static func usable(_ r: CGRect) -> CGRect? {
        guard r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite else { return nil }
        let s = r.standardized
        guard s.width > 0, s.height > 0, (s.width * s.height).isFinite, s.maxX.isFinite, s.maxY.isFinite else { return nil }
        return s
    }

    /// Exact area of the union of `boxes`: sweep the x-edges, and in each slab merge the y-ranges
    /// of the boxes spanning it. A sum of intersections would count overlaps twice, which is
    /// the loosening direction.
    static func unionArea(_ boxes: [CGRect]) -> CGFloat {
        guard !boxes.isEmpty else { return 0 }
        let xs = Array(Set(boxes.flatMap { [$0.minX, $0.maxX] })).sorted()
        var area: CGFloat = 0
        for (x0, x1) in zip(xs, xs.dropFirst()) where x1 > x0 {
            let spans = boxes.filter { $0.minX <= x0 && $0.maxX >= x1 }
                .map { ($0.minY, $0.maxY) }.sorted { $0.0 < $1.0 }
            var covered: CGFloat = 0
            var current: (CGFloat, CGFloat)?
            for s in spans {
                if let c = current, s.0 <= c.1 { current = (c.0, max(c.1, s.1)) } else {
                    if let c = current { covered += c.1 - c.0 }
                    current = s
                }
            }
            if let c = current { covered += c.1 - c.0 }
            area += covered * (x1 - x0)
        }
        return area
    }
}
