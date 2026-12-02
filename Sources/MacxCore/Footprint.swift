import Darwin
import Foundation

/// Round 4 item 10: what Macximesed itself costs. A process can always read its own counters, so the root watch
/// writes its own every 5 minutes (`watchPath`, readable by anyone) and the app reads its own when asked.
public struct SelfFootprint: Codable, Sendable, Equatable {
    public var pid: Int32
    public var startedAt: Date
    public var sampledAt: Date
    /// CPU time used since it started (user + system).
    public var cpuSeconds: Double
    /// As Activity Monitor's Memory column, now and at its highest.
    public var footprintBytes: UInt64
    public var peakFootprintBytes: UInt64

    public init(pid: Int32, startedAt: Date, sampledAt: Date, cpuSeconds: Double, footprintBytes: UInt64, peakFootprintBytes: UInt64) {
        self.pid = pid
        self.startedAt = startedAt
        self.sampledAt = sampledAt
        self.cpuSeconds = cpuSeconds
        self.footprintBytes = footprintBytes
        self.peakFootprintBytes = peakFootprintBytes
    }

    /// Average CPU since it started; 100 = one core.
    public var averageCPUPercent: Double {
        let up = sampledAt.timeIntervalSince(startedAt)
        return up > 0 ? cpuSeconds / up * 100 : 0
    }

    public var summary: String {
        let up = sampledAt.timeIntervalSince(startedAt)
        let span = up >= 3600 ? "\(Int((up / 3600).rounded())) h" : "\(max(1, Int((up / 60).rounded()))) min"
        return String(format: "%.2f%% CPU on average since it started ", averageCPUPercent) + span
            + " ago, \(formatMemory(footprintBytes)) now (peak \(formatMemory(peakFootprintBytes)))"
    }

    public static func current(now: Date = Date()) -> SelfFootprint? {
        let pid = getpid()
        var usage = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &usage) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) == 0 }
        }
        guard ok, let info = ProcessTree.bsdInfo(pid) else { return nil }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        // ri_*_time is in Mach absolute-time units on Apple silicon.
        let nanos = Double(usage.ri_user_time + usage.ri_system_time) * Double(tb.numer) / Double(max(tb.denom, 1))
        let started = Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
        return SelfFootprint(
            pid: pid, startedAt: started, sampledAt: now, cpuSeconds: nanos / 1e9, footprintBytes: usage.ri_phys_footprint,
            peakFootprintBytes: max(usage.ri_lifetime_max_phys_footprint, usage.ri_phys_footprint))
    }

    /// Where the background watch leaves its own.
    public static var watchPath: URL { DaemonPlan.logDir.appendingPathComponent("footprint.json") }

    public func write(to url: URL = SelfFootprint.watchPath) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        try enc.encode(self).write(to: url, options: .atomic)
        chmod(url.path, 0o644)
    }

    public static func read(from url: URL = SelfFootprint.watchPath) -> SelfFootprint? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(SelfFootprint.self, from: data)
    }
}
