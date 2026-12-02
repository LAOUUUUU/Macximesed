import Foundation
import Testing

@testable import MacxCore

/// Round 4 item 8 (experimental): each app's share of the energy macOS bills to processes, by the hour.
@Suite("Energy ledger")
struct EnergyLedgerTests {
    static let roblox = "/Applications/Roblox.app/Contents/MacOS/RobloxPlayer"
    static let helper = "/Applications/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/Discord Helper"

    func r(_ path: String, _ energy: UInt64) -> EnergySampler.Reading { EnergySampler.Reading(path: path, energy: energy) }

    @Test func deltasGoIntoHourlyBucketsByApp() {
        var l = EnergyLedger()
        let t = Date(timeIntervalSince1970: 3600 * 1000 + 600)  // 10 minutes into an hour
        l.add(before: [1: r(Self.roblox, 100), 2: r(Self.helper, 10)], after: [1: r(Self.roblox, 400), 2: r(Self.helper, 110)], at: t)
        // A process that restarted (counter went down) or a new pid with another program isn't counted.
        l.add(before: [1: r(Self.roblox, 400), 3: r(Self.helper, 50)], after: [1: r(Self.roblox, 10), 3: r(Self.roblox, 90)], at: t + 300)
        #expect(l.hours.count == 1)
        #expect(l.hours[0].byApp == ["Roblox": 300, "Discord": 100])
        let shares = l.shares()
        #expect(shares.map(\.name) == ["Roblox", "Discord"])
        #expect(abs(shares[0].share - 0.75) < 0.0001)
    }

    @Test func itKeepsADayAndRoundTrips() throws {
        var l = EnergyLedger()
        let start = Date(timeIntervalSince1970: 3600 * 1000)
        for h in 0..<30 {
            l.add(before: [1: r(Self.roblox, 0)], after: [1: r(Self.roblox, 10)], at: start + Double(h) * 3600 + 60)
        }
        #expect(l.hours.count == 24)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macx-energy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try l.write(to: file)
        #expect(EnergyLedger.read(from: file)?.hours.count == 24)
        #expect(EnergyLedger().shares().isEmpty)
    }

    @Test func itReadsItsOwnProcessesEnergy() {
        // Billed energy is undocumented; only check the sampler sees this process.
        #expect(EnergySampler.snapshot()[getpid()] != nil)
    }

    /// Review fix: hours with nothing recorded aren't kept as buckets, so trim by time, not by count.
    @Test func bucketsOlderThanADayBeforeTheNewestGo() {
        var l = EnergyLedger()
        let start = Date(timeIntervalSince1970: 3600 * 1000)
        l.add(before: [1: r(Self.roblox, 0)], after: [1: r(Self.roblox, 10)], at: start + 60)
        l.add(before: [1: r(Self.roblox, 10)], after: [1: r(Self.roblox, 20)], at: start + 7 * 86_400)
        #expect(l.hours.count == 1)
        // Processes whose path couldn't be read aren't counted under a blank name.
        l.add(before: [2: r("", 0)], after: [2: r("", 50)], at: start + 7 * 86_400 + 60)
        #expect(!l.shares().contains { $0.name.isEmpty })
    }
}
