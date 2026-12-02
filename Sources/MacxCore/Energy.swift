import Darwin
import Foundation

/// Round 4 item 8, experimental: the energy macOS bills to each process (`proc_pid_rusage` v4 `ri_billed_energy`).
/// Apple doesn't document its unit, so macx only ever shows each app's share of the total, never watts, and it isn't
/// on the Performance tab until its ranking has been checked against Activity Monitor's Energy tab.
public enum EnergySampler {
    public struct Reading: Sendable, Equatable {
        public var path: String
        public var energy: UInt64
    }

    /// Every process this one may read (as root: all of them).
    public static func snapshot() -> [Int32: Reading] {
        let size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard size > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 32)
        let got = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var out: [Int32: Reading] = [:]
        for pid in pids.prefix(Int(got) / MemoryLayout<pid_t>.stride) where pid > 0 {
            var usage = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &usage) { p in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) == 0 }
            }
            if ok { out[pid] = Reading(path: ProcessTree.path(of: pid), energy: usage.ri_billed_energy) }
        }
        return out
    }
}

/// Billed energy per app, in hourly buckets, for the last 24 hours.
public struct EnergyLedger: Codable, Sendable, Equatable {
    public struct Hour: Codable, Sendable, Equatable {
        public var start: Date
        public var byApp: [String: Double]
    }

    public var hours: [Hour] = []
    public static let keep = 24

    public init() {}

    /// Adds what each app used between two snapshots to the hour `at` falls in. A process whose counter went down
    /// (it restarted) or whose program changed isn't counted.
    public mutating func add(before: [Int32: EnergySampler.Reading], after: [Int32: EnergySampler.Reading], at: Date) {
        let start = Date(timeIntervalSince1970: (at.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        if hours.last?.start != start { hours.append(Hour(start: start, byApp: [:])) }
        for (pid, a) in after {
            guard !a.path.isEmpty, let b = before[pid], a.path == b.path, a.energy > b.energy else { continue }
            let name = SlowdownAdvisor.appBundle(of: a.path).map(SlowdownAdvisor.name(of:)) ?? (a.path as NSString).lastPathComponent
            hours[hours.count - 1].byApp[name, default: 0] += Double(a.energy - b.energy)
        }
        // Hours with nothing recorded (the Mac asleep or off) have no bucket, so trim by time, not by count.
        let oldest = start.addingTimeInterval(-Double(Self.keep - 1) * 3600)
        hours.removeAll { $0.start < oldest }
    }

    /// Each app's share of all the energy in the ledger, biggest first.
    public func shares(top: Int = 10) -> [(name: String, share: Double)] {
        var total: [String: Double] = [:]
        for h in hours { for (app, e) in h.byApp { total[app, default: 0] += e } }
        let sum = total.values.reduce(0, +)
        guard sum > 0 else { return [] }
        return total.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(top)
            .map { (name: $0.key, share: $0.value / sum) }
    }

    public static var path: URL { DaemonPlan.logDir.appendingPathComponent("energy.json") }

    public func write(to url: URL = EnergyLedger.path) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        try enc.encode(self).write(to: url, options: .atomic)
        chmod(url.path, 0o644)
    }

    public static func read(from url: URL = EnergyLedger.path) -> EnergyLedger? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(EnergyLedger.self, from: data)
    }
}

extension EnergyLedger {
    /// The watch's side, called every 5 minutes on one queue.
    public final class Recorder: @unchecked Sendable {
        var ledger: EnergyLedger
        var last: [Int32: EnergySampler.Reading]?
        let url: URL

        public init(url: URL = EnergyLedger.path) {
            self.url = url
            ledger = EnergyLedger.read(from: url) ?? EnergyLedger()
        }

        public func tick(now: Date = Date()) {
            let snapshot = EnergySampler.snapshot()
            if let last {
                ledger.add(before: last, after: snapshot, at: now)
                try? ledger.write(to: url)
            }
            last = snapshot
        }
    }
}
