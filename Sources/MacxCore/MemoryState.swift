import Darwin
import Foundation

/// Whether memory is what's slowing the Mac down: macOS's own pressure level and how much is swapped to disk.
/// On a 16 GB fanless Air, memory is often the bottleneck rather than the CPU.
public struct MemoryState: Sendable, Equatable {
    public enum Pressure: Sendable, Equatable {
        case normal, warning, critical

        /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
        public init(level: Int) {
            switch level {
            case 4: self = .critical
            case 2: self = .warning
            default: self = .normal
            }
        }

        public var label: String {
            switch self {
            case .normal: "Memory is fine"
            case .warning: "Memory is tight"
            case .critical: "Memory is very tight"
            }
        }
    }

    public var pressure: Pressure
    public var physicalBytes: UInt64
    public var swapUsedBytes: UInt64
    public var swapTotalBytes: UInt64

    public static func current() -> MemoryState? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let pressure = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 1
        var physical: UInt64 = 0
        size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &physical, &size, nil, 0) == 0 else { return nil }
        var swap = xsw_usage()
        size = MemoryLayout<xsw_usage>.size
        let gotSwap = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
        return MemoryState(
            pressure: Pressure(level: pressure), physicalBytes: physical, swapUsedBytes: gotSwap ? swap.xsu_used : 0,
            swapTotalBytes: gotSwap ? swap.xsu_total : 0)
    }
}

/// Round 4 item 5: is swap growing fast, and who grew? Readings from the last 10 minutes (the page samples every
/// 2 s); each app's memory is kept once a minute, so the apps that grew most since the window started can be named.
public struct SwapTrend: Sendable {
    struct Reading: Sendable {
        var time: Date
        var swapUsed: UInt64
        /// Memory per app (helpers added up under their app), on some readings only.
        var apps: [String: UInt64]?
    }

    var readings: [Reading] = []
    /// How far back it looks, and how much growth in that time is worth a line.
    public static let window: TimeInterval = 600
    public static let worrying: UInt64 = 1 << 30

    public init() {}

    static func byApp(_ uses: [CPUUse]) -> [String: UInt64] {
        var out: [String: UInt64] = [:]
        for u in uses {
            let name = SlowdownAdvisor.appBundle(of: u.path).map(SlowdownAdvisor.name(of:)) ?? (u.path as NSString).lastPathComponent
            out[name, default: 0] += u.memoryBytes
        }
        return out
    }

    public mutating func record(time: Date, swapUsed: UInt64, uses: [CPUUse]) {
        readings.removeAll { time.timeIntervalSince($0.time) > Self.window }
        let lastApps = readings.last { $0.apps != nil }?.time
        let keepApps = lastApps.map { time.timeIntervalSince($0) >= 60 } ?? true
        readings.append(Reading(time: time, swapUsed: swapUsed, apps: keepApps ? Self.byApp(uses) : nil))
    }

    public func insight() -> SlowdownAdvisor.Insight? {
        guard let first = readings.first, let last = readings.last, last.swapUsed >= first.swapUsed + Self.worrying else { return nil }
        let minutes = max(1, Int((last.time.timeIntervalSince(first.time) / 60).rounded()))
        var advice = "The Mac is writing memory to disk, which is slow."
        if let before = readings.first(where: { $0.apps != nil })?.apps, let now = readings.last(where: { $0.apps != nil })?.apps {
            // Plain steps: CI's compiler gave up type-checking this as one chained expression.
            var growth: [(app: String, bytes: UInt64)] = []
            for (app, bytes) in now {
                let was = before[app, default: 0]
                if bytes > was { growth.append((app: app, bytes: bytes - was)) }
            }
            growth.sort { a, b in a.bytes != b.bytes ? a.bytes > b.bytes : a.app < b.app }
            let grew: [String] = growth.prefix(3).map { $0.app }
            if let lastName = grew.last {
                let names: String = grew.count == 1 ? lastName : grew.dropLast().joined(separator: ", ") + " and " + lastName
                advice = "\(names) grew the most since then. Quitting one of them stops the Mac writing memory to disk, which is slow."
            }
        }
        return SlowdownAdvisor.Insight(
            kind: .swapGrowing, title: "Swap grew \(formatMemory(last.swapUsed - first.swapUsed)) in the last \(minutes) minutes",
            advice: advice)
    }
}
