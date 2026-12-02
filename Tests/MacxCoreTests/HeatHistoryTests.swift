import Foundation
import Testing

@testable import MacxCore

/// Round 4 item 6: what heated the Mac in the last hour.
@Suite("Heat history")
struct HeatHistoryTests {
    func reading(_ path: String, _ seconds: Double) -> CPUSampler.Reading {
        CPUSampler.Reading(cpuNanos: UInt64(seconds * 1e9), uid: 501, path: path)
    }

    static let discord = "/Applications/Discord.app/Contents/MacOS/Discord"
    static let helper = "/Applications/Discord.app/Contents/Frameworks/Discord Helper (GPU).app/Contents/MacOS/Discord Helper (GPU)"
    static let kernel = "/System/Library/Frameworks/X.framework/kernel_task_like"

    /// While warm, a minute keeps the apps that used the most CPU in it, helpers added up under their app.
    @Test func aWarmMinuteKeepsItsBusiestApps() {
        let before: [Int32: CPUSampler.Reading] = [1: reading(Self.discord, 10), 2: reading(Self.helper, 5), 3: reading(Self.kernel, 100)]
        let after: [Int32: CPUSampler.Reading] = [1: reading(Self.discord, 40), 2: reading(Self.helper, 20), 3: reading(Self.kernel, 101)]
        let at = Date(timeIntervalSince1970: 1_000_000)
        let m = HeatHistory.minute(at: at, level: .serious, swapUsed: 7, before: before, after: after)
        #expect(m.top.first?.name == "Discord")
        #expect(abs((m.top.first?.cpuSeconds ?? 0) - 45) < 0.001)
        #expect(m.top.count == 2)
        // Cool minutes record only the level.
        #expect(HeatHistory.minute(at: at, level: .nominal, swapUsed: 7, before: before, after: after).top.isEmpty)
        #expect(HeatHistory.minute(at: at, level: .fair, swapUsed: 7, before: nil, after: after).top.isEmpty)
    }

    @Test func itKeepsAnHourAndSaysWhatHeatedTheMac() throws {
        var h = HeatHistory()
        let start = Date(timeIntervalSince1970: 1_000_000)
        for i in 0..<90 {
            let warm = i >= 60  // the last 30 minutes are warm, the last 6 throttling
            let level: ThermalLevel = i >= 84 ? .serious : warm ? .fair : .nominal
            let top = warm ? [HeatHistory.Use(name: "Roblox", cpuSeconds: 50), HeatHistory.Use(name: "Discord", cpuSeconds: 10)] : []
            h.add(HeatHistory.Minute(at: start + Double(i) * 60, level: level, swapUsed: nil, top: top))
        }
        #expect(h.minutes.count == 61)  // an hour back from the newest, both ends counted
        let now = start + 89 * 60 + 30
        #expect(h.sentence(now: now) == "Warm for 30 of the last 60 minutes, throttling for 6. Most of the work: Roblox, Discord.")
        #expect(h.insight(now: now)?.kind == .lastHour)
        #expect(h.insight(now: now)?.title == "Warm for 30 of the last 60 minutes, throttling for 6")
        #expect(h.insight(now: now)?.advice.hasPrefix("Most of the work: Roblox, Discord.") == true)
        // Review fix: a history the watch stopped adding to isn't "the last hour" any more.
        #expect(h.sentence(now: now + 10 * 60) == nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macx-heat-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try h.write(to: file)
        #expect(HeatHistory.read(from: file)?.minutes.count == 61)
        #expect(HeatHistory().sentence(now: now) == nil)
        var cool = HeatHistory()
        cool.add(HeatHistory.Minute(at: start, level: .nominal, swapUsed: nil, top: []))
        #expect(cool.sentence(now: start) == nil)
        // Just after the watch started: only the minutes it has seen.
        var fresh = HeatHistory()
        for i in 0..<10 { fresh.add(HeatHistory.Minute(at: start + Double(i) * 60, level: .fair, swapUsed: nil, top: [])) }
        #expect(fresh.sentence(now: start + 9 * 60) == "Warm for 10 of the last 10 minutes.")
    }
}
