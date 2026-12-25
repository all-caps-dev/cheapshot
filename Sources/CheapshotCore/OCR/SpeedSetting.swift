// Swift, macOS only. How many helper processes a read may use (`VisionPool`): the person's choice, and
// what `automatic` makes of this Mac. Speed and memory only: every value asks Vision for the same
// requests and runs the same merge and redaction, so the text and the masking never depend on it.
#if os(macOS)
import Foundation
import CheapshotPortable

public enum SpeedSetting: String, CaseIterable, Sendable {
    /// One helper, unless the Mac is small or out of memory.
    case automatic
    /// No helpers: every request runs in this process, one after another.
    case lowMemory = "low-memory"
    /// As many helpers as the image and the cores can use, whatever the memory.
    case fastest

    public static let environmentKey = "CHEAPSHOT_SPEED"
    /// `{"speed": "low-memory"}`, beside rules.json and the ledger. Other keys are left alone, so
    /// another program (the app) can keep its own settings there.
    public static let fileName = "settings.json"

    /// First match wins: a non-empty `CHEAPSHOT_SPEED`, then `speed` in settings.json, then
    /// `automatic`. A value or file that cannot be used calls `warn` and means `automatic`: this
    /// setting never fails a read.
    public static func load(environment: [String: String], home: String, warn: (String) -> Void) -> SpeedSetting {
        let names = allCases.map(\.rawValue).joined(separator: ", ")
        if let v = environment[environmentKey], !v.isEmpty {
            if let s = SpeedSetting(rawValue: v.lowercased()) { return s }
            warn("\(environmentKey) is not one of \(names); using automatic")
            return .automatic
        }
        let url = Ledger.resolveURL(environment: environment, home: home)
            .deletingLastPathComponent().appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return .automatic }
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            warn("\(url.path) is not a JSON object; using automatic speed")
            return .automatic
        }
        guard let v = file["speed"] else { return .automatic }
        if let s = (v as? String).flatMap({ SpeedSetting(rawValue: $0.lowercased()) }) { return s }
        warn("speed in \(url.path) is not one of \(names); using automatic")
        return .automatic
    }

    /// What `automatic` looks at.
    struct Machine: Equatable {
        var cores: Int
        /// Bytes of memory in the Mac.
        var memory: UInt64
        /// macOS's memory pressure: 1 normal, 2 warning, 4 critical.
        var pressure: Int32

        static var current: Machine {
            var level: Int32 = 1, size = MemoryLayout<Int32>.size
            if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) != 0 { level = 1 }
            let info = ProcessInfo.processInfo
            return Machine(cores: info.activeProcessorCount, memory: info.physicalMemory, pressure: level)
        }
    }

    /// The most helpers beside this process for an image this tall. Measured on an M4 with 16 GB
    /// (2026-12-23), each helper adding 105 to 310 MB to a read's peak, more on a larger image.
    ///
    /// `automatic` is one, on a Mac with 8 GB or more: at 1440x900 and 2880x1800 a second or third
    /// was no faster, and with six reads at once two helpers each were slower than none. At memory
    /// pressure `critical` it starts none; `warning` is a normal state on a busy Mac.
    /// `fastest` is one for every three bands, up to one per three cores: more than one only pays
    /// off on a very tall image (1440x9640: 3.4 s with one, 2.7 s with three).
    func helpers(on mac: Machine, height: Int) -> Int {
        switch self {
        case .lowMemory: return 0
        case .fastest: return max(1, min(mac.cores / 3, (Bands.plan(height: height).count + 2) / 3))
        case .automatic: return mac.cores >= 3 && mac.memory >> 33 >= 1 && mac.pressure <= 2 ? 1 : 0
        }
    }

    /// The most helpers beside this process for a PDF with this many pages still to read, once one page
    /// was read here. Measured on an M4 Pro with 24 GB (2026-12-25, scanned Letter pages), each helper
    /// adding about 150 MB: with four pages in all one helper was fastest (1.35 s, 1.6 s without), from
    /// five on two were (16 pages: 3.4 s, 5.6 s without), and more than two only pay off on a long PDF
    /// (16 pages: 3.1 s with three).
    ///
    /// `automatic` keeps the limits it has for images, and takes the second helper only on a Mac with
    /// 16 GB and 8 cores or more. Up to three pages are read here alone, whatever the setting.
    func helpers(on mac: Machine, pages: Int) -> Int {
        guard pages >= 3 else { return 0 }
        switch self {
        case .lowMemory: return 0
        case .fastest: return pages < 4 ? 1 : max(1, min(mac.cores / 3, max(2, pages / 4)))
        case .automatic:
            guard mac.cores >= 3, mac.memory >> 33 >= 1, mac.pressure <= 2 else { return 0 }
            return pages >= 4 && mac.cores >= 8 && mac.memory >> 34 >= 1 ? 2 : 1
        }
    }
}
#endif
