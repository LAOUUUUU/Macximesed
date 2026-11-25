import Foundation
import Testing

@testable import MacxCore

@Suite("Why it's slow")
struct SlowdownAdvisorTests {
    func use(_ path: String, _ cpu: Double, pid: Int32 = 100, mem: UInt64 = 0) -> CPUUse {
        CPUUse(pid: pid, uid: 501, path: path, cpuPercent: cpu, memoryBytes: mem)
    }

    @Test func photosAnalysisIsNamedByItsExactPath() {
        let found = SlowdownAdvisor.explain(
            uses: [use("/System/Library/PrivateFrameworks/PhotoAnalysis.framework/Versions/A/Support/photoanalysisd", 80)], front: nil)
        #expect(found.first?.kind == .photosAnalysis)
        #expect(found.first?.advice.contains("plugged in") == true)
        // A program that only borrows the name isn't Apple's.
        let fake = SlowdownAdvisor.explain(uses: [use("/Users/v/Library/.x/photoanalysisd", 80)], front: nil)
        #expect(!fake.contains { $0.kind == .photosAnalysis })
    }

    @Test func aBackgroundAppIsAHogButTheFrontOneIsNot() {
        let roblox = "/Applications/Roblox.app/Contents/MacOS/RobloxPlayer"
        let bg = SlowdownAdvisor.explain(uses: [use(roblox, 30, pid: 10050)], front: "/Applications/Safari.app")
        let hog = bg.first { $0.kind == .backgroundApp }
        #expect(hog?.appPath == "/Applications/Roblox.app")
        #expect(hog?.title.contains("Roblox") == true)
        #expect(hog?.title.contains("30%") == true)
        let front = SlowdownAdvisor.explain(uses: [use(roblox, 30)], front: "/Applications/Roblox.app")
        #expect(!front.contains { $0.kind == .backgroundApp })
    }

    @Test func helpersCountTowardsTheirApp() {
        let uses = [
            use(
                "/Applications/Discord.app/Contents/Frameworks/Discord Helper (Renderer).app/Contents/MacOS/Discord Helper (Renderer)", 9,
                pid: 1),
            use("/Applications/Discord.app/Contents/Frameworks/Discord Helper (GPU).app/Contents/MacOS/Discord Helper (GPU)", 8, pid: 2),
        ]
        let hog = SlowdownAdvisor.explain(uses: uses, front: nil).first { $0.kind == .backgroundApp }
        #expect(hog?.appPath == "/Applications/Discord.app")
        #expect(hog?.title.contains("17%") == true)
    }

    @Test func quietAppsAndAppleAppsAreNotHogs() {
        let found = SlowdownAdvisor.explain(
            uses: [
                use("/Applications/Spotify.app/Contents/MacOS/Spotify", 3), use("/System/Applications/Mail.app/Contents/MacOS/Mail", 40),
            ],
            front: nil)
        #expect(!found.contains { $0.kind == .backgroundApp })
    }

    /// Steam's real bundle isn't a .app: its helpers' outermost .app is "Steam Helper.app", which is never front.
    @Test func helpersInsideANonAppFrontBundleAreNotHogs() {
        let steam = "/Users/v/Library/Application Support/Steam/Steam.AppBundle/Steam"
        let helper = steam + "/Contents/MacOS/Frameworks/Steam Helper.app/Contents/MacOS/Steam Helper"
        let found = SlowdownAdvisor.explain(uses: [use(helper, 20)], front: steam)
        #expect(!found.contains { $0.kind == .backgroundApp })
    }

    /// The front app nested inside another (GeForce NOW's streamer): its launcher isn't a background hog.
    @Test func theAppAroundTheFrontOneIsNotAHog() {
        let launcher = "/Applications/GeForceNOW.app"
        let streamer = launcher + "/Contents/MacOS/GeForceNOWStreamer.app"
        let found = SlowdownAdvisor.explain(
            uses: [
                use(streamer + "/Contents/MacOS/GeForceNOWStreamer", 40, pid: 1), use(launcher + "/Contents/MacOS/GeForceNOW", 16, pid: 2),
            ],
            front: streamer)
        #expect(!found.contains { $0.kind == .backgroundApp })
    }

    /// The row is named after the app Quit will actually ask: Steam, not "Steam Helper", and Steam's own
    /// processes (which sit in no .app) count towards it.
    @Test func aHogIsNamedAfterTheRunningAppThatOwnsIt() {
        let steam = "/Users/v/Library/Application Support/Steam/Steam.AppBundle/Steam"
        let uses = [
            use(steam + "/Contents/MacOS/Frameworks/Steam Helper.app/Contents/MacOS/Steam Helper", 12, pid: 1),
            use(steam + "/Contents/MacOS/steam_osx", 6, pid: 2),
        ]
        let hog = SlowdownAdvisor.explain(uses: uses, front: "/Applications/Safari.app", running: [steam, "/Applications/Safari.app"])
            .first { $0.kind == .backgroundApp }
        #expect(hog?.appPath == steam)
        #expect(hog?.title.hasPrefix("Steam is using 18%") == true)
    }

    @Test func macximesedNeverNamesItself() {
        let own = "/Users/v/Applications/Macximesed.app"
        let found = SlowdownAdvisor.explain(
            uses: [use(own + "/Contents/MacOS/macx", 40, pid: 7), use("/Users/v/dev/.build/debug/macx", 40, pid: 8)], front: nil,
            ownApp: own, selfPID: 8)
        #expect(found.isEmpty)
    }

    /// Enter at 15%, leave below 10%: an app hovering around 15% doesn't make the section blink every 2 s.
    @Test func aShownInsightStaysUntilItDropsBelowTen() {
        let roblox = "/Applications/Roblox.app/Contents/MacOS/RobloxPlayer"
        #expect(SlowdownAdvisor.explain(uses: [use(roblox, 12)], front: nil).isEmpty)
        let first = SlowdownAdvisor.explain(uses: [use(roblox, 16)], front: nil)
        let shown = Set(first.map(\.id))
        #expect(SlowdownAdvisor.explain(uses: [use(roblox, 12)], front: nil, shown: shown).map(\.id) == first.map(\.id))
        #expect(SlowdownAdvisor.explain(uses: [use(roblox, 9)], front: nil, shown: shown).isEmpty)
    }

    @Test func quitFindsTheAppThatOwnsAHelper() {
        let running = [
            "/Users/v/Library/Application Support/Steam/Steam.AppBundle/Steam", "/Applications/Docker.app", "/Applications/Safari.app",
        ]
        #expect(
            SlowdownAdvisor.quitTargets(
                for: "/Users/v/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/Frameworks/Steam Helper.app",
                running: running) == ["/Users/v/Library/Application Support/Steam/Steam.AppBundle/Steam"])
        #expect(SlowdownAdvisor.quitTargets(for: "/Applications/Docker.app", running: running) == ["/Applications/Docker.app"])
        #expect(SlowdownAdvisor.quitTargets(for: "/Applications/Spotify.app", running: running).isEmpty)
        // A prefix that isn't a folder boundary doesn't count.
        #expect(SlowdownAdvisor.quitTargets(for: "/Applications/Safari.app2", running: running).isEmpty)
    }

    /// Only the root watch can read Spotlight's and WindowServer's CPU, so the app doesn't claim to explain them.
    @Test func webPagesAndVideoAreExplained() {
        let found = SlowdownAdvisor.explain(
            uses: [
                use(
                    "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent",
                    32),
                use(
                    "/System/Library/Frameworks/VideoToolbox.framework/Versions/A/XPCServices/VTDecoderXPCService.xpc/Contents/MacOS/VTDecoderXPCService",
                    20),
            ], front: nil)
        #expect(Set(found.map(\.kind)) == [.webPage, .videoDecoding])
    }

    @Test func memoryBatteryAndDiskNotes() {
        let tight = MemoryState(pressure: .warning, physicalBytes: 16 << 30, swapUsedBytes: 2 << 30, swapTotalBytes: 3 << 30)
        let found = SlowdownAdvisor.explain(uses: [], front: nil, memory: tight, onBattery: true, diskFreeFraction: 0.06)
        #expect(Set(found.map(\.kind)) == [.memoryTight, .onBattery, .diskNearlyFull])
        #expect(SlowdownAdvisor.explain(uses: [], front: nil, memory: nil, onBattery: false, diskFreeFraction: 0.5).isEmpty)
    }

    @Test func appBundleIsTheOutermostApp() {
        #expect(
            SlowdownAdvisor.appBundle(of: "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/x")
                == "/Applications/Claude.app")
        #expect(SlowdownAdvisor.appBundle(of: "/usr/bin/python3") == nil)
    }
}
