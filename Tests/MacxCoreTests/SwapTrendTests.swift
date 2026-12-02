import Foundation
import Testing

@testable import MacxCore

@Suite("Swap growth")
struct SwapTrendTests {
    func use(_ app: String, _ mem: UInt64, pid: Int32) -> CPUUse {
        CPUUse(pid: pid, uid: 501, path: "/Applications/\(app).app/Contents/MacOS/\(app)", cpuPercent: 0, memoryBytes: mem)
    }

    /// Round 4 item 5: 1 GB or more of new swap within 10 minutes is worth a line, with the apps that grew most.
    @Test func swapGrowthIsWarnedAndTheGrowersNamed() {
        var t = SwapTrend()
        let start = Date(timeIntervalSince1970: 1_000_000)
        t.record(time: start, swapUsed: 1 << 30, uses: [use("Discord", 300 << 20, pid: 1), use("Safari", 200 << 20, pid: 2)])
        t.record(time: start + 300, swapUsed: (1 << 30) + (600 << 20), uses: [use("Discord", 500 << 20, pid: 1)])
        #expect(t.insight() == nil)  // +600 MB: not yet
        t.record(
            time: start + 540, swapUsed: (2 << 30) + (300 << 20),
            uses: [use("Discord", 900 << 20, pid: 1), use("Safari", 250 << 20, pid: 2), use("Chrome", 400 << 20, pid: 3)])
        let i = t.insight()
        #expect(i?.kind == .swapGrowing)
        #expect(i?.title == "Swap grew 1.3 GB in the last 9 minutes")
        #expect(i?.advice.hasPrefix("Discord, Chrome and Safari grew the most") == true)
        // Readings older than 10 minutes drop out, so a calm Mac stops warning.
        t.record(time: start + 2000, swapUsed: (2 << 30) + (300 << 20), uses: [])
        #expect(t.insight() == nil)
    }
}
