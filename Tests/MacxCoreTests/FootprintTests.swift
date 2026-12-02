import Foundation
import Testing

@testable import MacxCore

/// Round 4 item 10: what Macximesed itself costs.
@Suite("Own footprint")
struct FootprintTests {
    @Test func theSummarySaysAverageCPUAndMemory() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let f = SelfFootprint(
            pid: 42, startedAt: start, sampledAt: start + 3 * 3600, cpuSeconds: 43.2, footprintBytes: 24 << 20,
            peakFootprintBytes: 31 << 20)
        #expect(abs(f.averageCPUPercent - 0.4) < 0.0001)
        #expect(f.summary == "0.40% CPU on average since it started 3 h ago, 24.0 MB now (peak 31.0 MB)")
        var short = f
        short.sampledAt = start + 12 * 60
        #expect(short.summary.contains("started 12 min ago"))
    }

    @Test func itReadsItsOwnProcessAndRoundTrips() throws {
        let mine = try #require(SelfFootprint.current())
        #expect(mine.pid == getpid())
        #expect(mine.footprintBytes > 0)
        #expect(mine.peakFootprintBytes >= mine.footprintBytes)
        #expect(mine.startedAt <= mine.sampledAt)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macx-footprint-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try mine.write(to: file)
        // Dates come back from JSON to within a hair (seconds since 1970 as a Double), everything else exactly.
        let back = try #require(SelfFootprint.read(from: file))
        #expect(abs(back.startedAt.timeIntervalSince(mine.startedAt)) < 0.001)
        #expect(abs(back.sampledAt.timeIntervalSince(mine.sampledAt)) < 0.001)
        #expect(back.pid == mine.pid && back.cpuSeconds == mine.cpuSeconds && back.footprintBytes == mine.footprintBytes)
        #expect(back.peakFootprintBytes == mine.peakFootprintBytes)
    }
}
