import Foundation
import Testing

@testable import MacxCore

/// Round 4 item 7 (Lao picked "clean + purge"): a weekly Safe clean, and what a weekly clean moved more than 14 days
/// ago deleted for good. Cleans you start yourself are never purged by it.
@Suite("Scheduled clean")
struct ScheduledCleanTests {
    @Test func theAgentRunsWeeklyAtLowPriorityAndNotAtLogin() {
        let p = ScheduledClean.plist(
            executable: "/Users/v/Applications/Macximesed.app/Contents/MacOS/macx", home: URL(fileURLWithPath: "/Users/v"))
        #expect(p["Label"] as? String == ScheduledClean.label)
        #expect(p["ProgramArguments"] as? [String] == ["/Users/v/Applications/Macximesed.app/Contents/MacOS/macx", "clean", "--scheduled"])
        let when = p["StartCalendarInterval"] as? [String: Int]
        #expect(when == ["Weekday": 0, "Hour": 3, "Minute": 30])
        #expect(p["ProcessType"] as? String == "Background")
        #expect(p["LowPriorityIO"] as? Bool == true)
        #expect(p["RunAtLoad"] == nil)
        #expect((p["StandardOutPath"] as? String)?.hasSuffix("Library/Logs/Macximesed/scheduled-clean.log") == true)
    }

    @Test func aScheduledRunMovesThePickedItemsAndPurgesOnlyItsOwnOldBatches() throws {
        let tmp = try TempDir()
        let root = tmp.url.appendingPathComponent("undo")
        let start = Date(timeIntervalSince1970: 1_000_000)
        // Three weeks ago: one weekly clean and one you did yourself.
        try tmp.file("old/a/x", "a")
        try tmp.file("old/b/x", "b")
        let past = UndoStore(root: root, now: { start })
        try past.stash([tmp.url.appendingPathComponent("old/a")], reason: ScheduledClean.reasonPrefix + "cache:A")
        try past.stash([tmp.url.appendingPathComponent("old/b")], reason: "clean: cache:B")
        // Today's items: a known owner's cache is moved, an unknown owner's isn't.
        let known = try tmp.file("home/Library/Caches/Known/x", "k").deletingLastPathComponent()
        let unknown = try tmp.file("home/Library/Caches/Mystery/x", "m").deletingLastPathComponent()
        let items = [
            CleanupItem(id: "cache:Known", title: "Known cache", tier: .safe, paths: [known], bytes: 1, owner: .tool("brew")),
            CleanupItem(id: "cache:Mystery", title: "Mystery cache", tier: .safe, paths: [unknown], bytes: 1, owner: .unknown),
        ]
        let now = UndoStore(root: root, now: { start.addingTimeInterval(21 * 86_400) })
        let result = try ScheduledClean.run(items, store: now)
        #expect(result.moved?.items.count == 1)
        #expect(result.moved?.reason.hasPrefix(ScheduledClean.reasonPrefix) == true)
        #expect(!tmp.exists("home/Library/Caches/Known"))
        #expect(tmp.exists("home/Library/Caches/Mystery"))
        #expect(result.purged.map(\.reason) == [ScheduledClean.reasonPrefix + "cache:A"])
        let left = try now.batches().map(\.reason).sorted()
        #expect(left.contains("clean: cache:B"))  // yours stays
        #expect(left.count == 2)
    }

    /// Startup items lists Macximesed's own weekly clean as its own, but only when it runs exactly this macx.
    @Test func persistListsTheOwnCleanAgentAsOwnOnlyForTheSameProgram() {
        func agent(_ program: String) -> PersistenceItem {
            PersistenceItem(
                kind: .userLaunchAgent, path: "/Users/v/Library/LaunchAgents/\(ScheduledClean.label).plist", label: ScheduledClean.label,
                program: program, arguments: [program, "clean", "--scheduled"], runsAsRoot: false, runAtLoad: false, keepAlive: false,
                signature: .adHoc, teamID: nil, contentHash: "h")
        }
        let own = "/Users/v/Applications/Macximesed.app/Contents/MacOS/macx"
        let mine = PersistenceRules.evaluate([agent(own)], home: URL(fileURLWithPath: "/Users/v"), ownProgram: own)
        #expect(mine.map(\.severity) == [.info])
        let impostor = PersistenceRules.evaluate([agent("/tmp/evil")], home: URL(fileURLWithPath: "/Users/v"), ownProgram: own)
        #expect(!impostor.allSatisfy { $0.severity == .info })
    }

    /// Review fixes: the purge still runs when nothing could be moved, and Cargo's and Go's caches, which a long
    /// build may be using, are only ever cleaned by hand.
    @Test func thePurgeRunsEvenWhenNothingMovesAndBuildCachesAreHandPickedOnly() throws {
        let tmp = try TempDir()
        let root = tmp.url.appendingPathComponent("undo")
        let start = Date(timeIntervalSince1970: 1_000_000)
        try tmp.file("old/a/x", "a")
        try UndoStore(root: root, now: { start }).stash(
            [tmp.url.appendingPathComponent("old/a")], reason: ScheduledClean.reasonPrefix + "x")
        let cargo = try tmp.file("home/.cargo/registry/cache/c.crate").deletingLastPathComponent().deletingLastPathComponent()
        let items = [
            CleanupItem(
                id: "cache:Gone", title: "Gone", tier: .safe, paths: [tmp.url.appendingPathComponent("nope")], bytes: 1,
                owner: .tool("brew")),
            CleanupItem(id: "cargo:cache", title: "cargo", tier: .safe, paths: [cargo], bytes: 1, owner: .tool("cargo")),
        ]
        let r = try ScheduledClean.run(items, store: UndoStore(root: root, now: { start.addingTimeInterval(20 * 86_400) }))
        #expect(r.moved == nil)
        #expect(r.purged.count == 1)
        #expect(tmp.exists("home/.cargo/registry"))
    }

    /// Review fix: the exemption needs the exact plist place, program and arguments, and no injected libraries.
    @Test func theExemptionNeedsTheExactAgent() {
        let home = URL(fileURLWithPath: "/Users/v")
        let own = "/Users/v/Applications/Macximesed.app/Contents/MacOS/macx"
        func agent(path: String? = nil, args: [String]? = nil, inject: [String]? = nil) -> PersistenceItem {
            var i = PersistenceItem(
                kind: .userLaunchAgent, path: path ?? ScheduledClean.plistURL(home: home).path, label: ScheduledClean.label,
                program: own, arguments: args ?? [own, "clean", "--scheduled"], runsAsRoot: false, runAtLoad: false,
                keepAlive: false, signature: .adHoc, teamID: nil, contentHash: "h")
            i.injectedLibraries = inject
            return i
        }
        func isOwn(_ i: PersistenceItem) -> Bool {
            PersistenceRules.evaluate([i], home: home, ownProgram: own).contains { $0.rule == "macximesed-scheduled-clean" }
        }
        #expect(isOwn(agent()))
        #expect(!isOwn(agent(args: [own, "undo", "empty", "-y"])))
        #expect(!isOwn(agent(path: "/Users/v/Library/LaunchAgents/other.plist")))
        #expect(!isOwn(agent(inject: ["/tmp/x.dylib"])))
    }
}
