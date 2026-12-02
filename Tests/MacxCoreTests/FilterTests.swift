import Foundation
import Testing

@testable import MacxCore

/// Round 4 item 12: ⌘F filters on the Apps and Startup items pages.
@Suite("Page filters")
struct FilterTests {
    func app(_ name: String, _ id: String) -> AppInfo {
        AppInfo(
            url: URL(fileURLWithPath: "/Applications/\(name).app"), bundleID: id, name: name, version: nil, bytes: 1,
            architectures: [], lastUsed: nil, isApple: false, fromAppStore: false, lastUsedIsEstimate: false)
    }

    @Test func appsMatchByNameOrBundleIDInAnyCase() {
        let apps = [
            app("Discord", "com.hnc.Discord"), app("Visual Studio Code", "com.microsoft.VSCode"), app("Steam", "com.valvesoftware.steam"),
        ]
        #expect(AppScanner.matching(apps, query: "disc").map(\.name) == ["Discord"])
        #expect(AppScanner.matching(apps, query: "MICROSOFT").map(\.name) == ["Visual Studio Code"])
        #expect(AppScanner.matching(apps, query: "  ").count == 3)
        #expect(AppScanner.matching(apps, query: "zzz").isEmpty)
    }

    @Test func startupItemsMatchByLabelPathOrProgram() {
        let item = PersistenceItem(
            kind: .userLaunchAgent, path: "/Users/v/Library/LaunchAgents/com.example.sync.plist", label: "com.example.sync",
            program: "/opt/sync/bin/syncd", arguments: [], runsAsRoot: false, runAtLoad: true, keepAlive: false, signature: nil,
            teamID: nil, contentHash: "h")
        #expect(item.matches("SYNCD"))
        #expect(item.matches("example.sync"))
        #expect(item.matches("LaunchAgents"))
        #expect(item.matches(""))
        #expect(!item.matches("discord"))
    }
}
