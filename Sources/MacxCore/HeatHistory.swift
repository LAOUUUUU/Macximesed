import Foundation

extension ThermalLevel: Codable {}

/// Round 4 item 6: what heated the Mac in the last hour. The root watch adds a minute at a time: the heat level and
/// swap always (cheap), and, while the Mac is warm or hotter, the apps that used the most CPU in that minute (root
/// can read every process, WindowServer included). One hour is kept, in a small file anyone can read.
public struct HeatHistory: Codable, Sendable, Equatable {
    public struct Use: Codable, Sendable, Equatable {
        public var name: String
        public var cpuSeconds: Double

        public init(name: String, cpuSeconds: Double) {
            self.name = name
            self.cpuSeconds = cpuSeconds
        }
    }

    public struct Minute: Codable, Sendable, Equatable {
        public var at: Date
        public var level: ThermalLevel
        public var swapUsed: UInt64?
        /// The busiest apps in this minute (helpers under their app), only while warm or hotter.
        public var top: [Use]

        public init(at: Date, level: ThermalLevel, swapUsed: UInt64?, top: [Use]) {
            self.at = at
            self.level = level
            self.swapUsed = swapUsed
            self.top = top
        }
    }

    public var minutes: [Minute] = []
    public static let keep: TimeInterval = 3600

    public init() {}

    /// One minute's record from two CPU snapshots (nil before: the first warm minute has nothing to compare with).
    public static func minute(
        at: Date, level: ThermalLevel, swapUsed: UInt64?, before: [Int32: CPUSampler.Reading]?, after: [Int32: CPUSampler.Reading]
    ) -> Minute {
        guard level != .nominal, let before else { return Minute(at: at, level: level, swapUsed: swapUsed, top: []) }
        var byApp: [String: Double] = [:]
        for (pid, a) in after {
            guard !a.path.isEmpty, let b = before[pid], a.path == b.path, a.cpuNanos > b.cpuNanos else { continue }
            let name = SlowdownAdvisor.appBundle(of: a.path).map(SlowdownAdvisor.name(of:)) ?? (a.path as NSString).lastPathComponent
            byApp[name, default: 0] += Double(a.cpuNanos - b.cpuNanos) / 1e9
        }
        let top = byApp.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5)
            .map { Use(name: $0.key, cpuSeconds: $0.value) }
        return Minute(at: at, level: level, swapUsed: swapUsed, top: top)
    }

    /// Adds a minute and forgets anything more than an hour older than it.
    public mutating func add(_ m: Minute) {
        minutes.append(m)
        minutes.removeAll { m.at.timeIntervalSince($0.at) > Self.keep }
    }

    /// "Warm for 30 of the last 60 minutes, throttling for 6" and who did most of the work, as of `now`. Nil while
    /// it's been cool, and when the watch hasn't added a minute for 3 minutes (stopped, paused, the Mac was off):
    /// then it isn't "the last hour" any more. The span is the minutes actually recorded, at most 60.
    func parts(now: Date) -> (heat: String, work: String?)? {
        guard let newest = minutes.last, now.timeIntervalSince(newest.at) <= 180 else { return nil }
        let recent = minutes.filter { now.timeIntervalSince($0.at) <= Self.keep }
        let warm = recent.filter { $0.level != .nominal }.count
        guard warm > 0 else { return nil }
        let throttling = recent.filter { $0.level.isThrottling }.count
        let heat =
            "Warm for \(warm) of the last \(min(60, recent.count)) minutes" + (throttling > 0 ? ", throttling for \(throttling)" : "")
        var total: [String: Double] = [:]
        for m in recent { for u in m.top { total[u.name, default: 0] += u.cpuSeconds } }
        let names = total.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3)
            .map(\.key)
        return (heat, names.isEmpty ? nil : "Most of the work: " + names.joined(separator: ", ") + ".")
    }

    /// For `macx daemon status`: "Warm for 30 of the last 60 minutes, throttling for 6. Most of the work: Roblox, Discord."
    public func sentence(now: Date = Date()) -> String? { parts(now: now).map { $0.heat + "." + ($0.work.map { " " + $0 } ?? "") } }

    /// For Why it's slow on the Performance tab.
    public func insight(now: Date = Date()) -> SlowdownAdvisor.Insight? {
        parts(now: now).map {
            SlowdownAdvisor.Insight(
                kind: .lastHour, title: $0.heat,
                advice: ($0.work.map { $0 + " " } ?? "") + "Recorded by the background watch, a minute at a time.")
        }
    }

    public static var path: URL { DaemonPlan.logDir.appendingPathComponent("heat-history.json") }

    /// The watch's side, called once a minute on one queue. While the Mac is cool it reads only the heat level and
    /// swap; CPU snapshots start with the first warm minute (which only sets the baseline).
    public final class Recorder: @unchecked Sendable {
        var history: HeatHistory
        var last: [Int32: CPUSampler.Reading]?
        let url: URL

        public init(url: URL = HeatHistory.path) {
            self.url = url
            history = HeatHistory.read(from: url) ?? HeatHistory()
        }

        public func tick(now: Date = Date()) {
            let level = ThermalLevel.current
            let snapshot = level == .nominal ? nil : CPUSampler.snapshot()
            history.add(
                HeatHistory.minute(
                    at: now, level: level, swapUsed: MemoryState.current()?.swapUsedBytes, before: last, after: snapshot ?? [:]))
            last = snapshot
            try? history.write(to: url)
        }
    }

    public func write(to url: URL = HeatHistory.path) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        try enc.encode(self).write(to: url, options: .atomic)
        chmod(url.path, 0o644)
    }

    public static func read(from url: URL = HeatHistory.path) -> HeatHistory? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(HeatHistory.self, from: data)
    }
}
