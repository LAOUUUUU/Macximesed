import AppKit
import ArgumentParser
import Foundation
import MacxCore

extension Tier: ExpressibleByArgument {}

/// Bundle IDs of running apps, straight from the system.
func runningBundleIDs() -> Set<String> {
    Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
}

/// A plain message for the user. Unlike ValidationError, ArgumentParser prints it without the usage text.
struct UserError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

/// Reads one line from the terminal. Returns false when there's no terminal to ask.
func askYes(_ question: String) -> Bool {
    guard isatty(STDIN_FILENO) != 0 else { return false }
    print("\(question) [y/N] ", terminator: "")
    let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased()
    return answer == "y" || answer == "yes"
}

struct Clean: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Free space. Caches and logs move to the undo folder; only macx undo empty or purge deletes them for good."
    )

    @Option(name: .shortAndLong, help: "Risk level: safe (only safe is built so far).")
    var tier: Tier = .safe

    @Flag(name: .long, help: "List what would be cleaned and change nothing.")
    var dryRun = false

    @Option(name: .long, parsing: .upToNextOption, help: "Only these item IDs (from --dry-run).")
    var only: [String] = []

    @Flag(name: .long, help: "Also clean items a running app or open file is using.")
    var includeInUse = false

    @Flag(name: .long, help: "Also clean caches whose owner can't be identified (shown as \"unknown owner\").")
    var includeUnknown = false

    @Flag(name: [.short, .long], help: "Don't ask before moving.")
    var yes = false

    @Option(
        name: .long,
        help:
            "Weekly clean: on, off or status. On, the Safe clean runs every Sunday at 03:30 (or at the next wake), and what a weekly clean moved more than 14 days ago is deleted for good. Your own cleans are never deleted by it."
    )
    var schedule: String?

    /// What the weekly launch agent runs.
    @Flag(name: .long, help: .hidden) var scheduled = false

    func run() throws {
        if let schedule { return try Self.setSchedule(schedule) }
        if scheduled {
            let all = CleanupCatalog.safe(.current(runningBundleIDs: runningBundleIDs()))
            let r = try ScheduledClean.run(all, store: UndoStore())
            print(
                "\(ISO8601DateFormatter().string(from: Date())) weekly clean: moved \(r.moved?.items.count ?? 0) paths "
                    + "(\(formatBytes(r.moved?.totalBytes ?? 0))) to the undo folder; deleted \(r.purged.count) weekly batches older than 14 days."
            )
            return
        }
        guard tier == .safe else {
            throw UserError("The \(tier.rawValue) tier isn't built yet. See STATUS.md.")
        }
        let all = CleanupCatalog.safe(.current(runningBundleIDs: runningBundleIDs()))
        let unknown = Set(only).subtracting(all.map(\.id))
        if !unknown.isEmpty {
            throw UserError("Unknown item ID: \(unknown.sorted().joined(separator: ", ")). Run with --dry-run to see the IDs.")
        }
        let chosen = CleanupCatalog.select(all, only: Set(only), includeInUse: includeInUse, includeUnknown: includeUnknown)
        let chosenIDs = Set(chosen.map(\.id))

        print("Safe cleanup (\(dryRun ? "dry run, nothing changes" : "items are moved to the undo folder"))\n")
        for item in all.sorted(by: { $0.bytes > $1.bytes }) {
            let mark = chosenIDs.contains(item.id) ? "+" : " "
            let size = formatBytes(item.bytes).padding(toLength: 9, withPad: " ", startingAt: 0)
            var line = "  \(mark) \(size)  \(item.id.padding(toLength: 40, withPad: " ", startingAt: 0))  \(item.owner.label)"
            if let user = item.inUseBy, !chosenIDs.contains(item.id) { line += "   (in use: \(user))" }
            print(line)
        }
        let total = chosen.reduce(0) { $0 + $1.bytes }
        print("\n  \(chosen.count) items, \(formatBytes(total)) to free. Lines marked + are included.")
        if !includeUnknown, only.isEmpty, all.contains(where: { $0.owner == .unknown }) {
            print("  Items with an unknown owner are left out; add them with --include-unknown or pick them with --only.")
        }
        let developer = DeveloperStorage.report(
            home: FileManager.default.homeDirectoryForCurrentUser, fullDiskAccess: PrivacyPolicy.current.fullDiskAccess)
        if !developer.isEmpty {
            print("\nDeveloper storage (not moved: the only clean way out deletes for good)")
            for e in developer {
                print("  \(formatBytes(e.bytes).padding(toLength: 9, withPad: " ", startingAt: 0))  \(e.title): \(e.how)")
            }
        }

        guard !dryRun, !chosen.isEmpty else { return }
        guard yes || askYes("Move these \(chosen.count) items to the undo folder?") else {
            print("Nothing changed.")
            return
        }
        let batch = try CleanupCatalog.run(chosen, store: UndoStore())
        print("\nMoved \(batch.items.count) paths (\(formatBytes(batch.totalBytes))). Undo with: macx undo restore \(batch.id)")
        if !batch.failed.isEmpty {
            print("Could not move \(batch.failed.count) paths (in use or no permission); they were left alone.")
        }
        print("The space comes back once it's deleted for good: macx undo empty (everything) or macx undo purge (older than 7 days).")
    }
}

extension Clean {
    /// Writes or removes ~/Library/LaunchAgents/dev.macximesed.clean.plist and loads or unloads it.
    static func setSchedule(_ what: String) throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = ScheduledClean.plistURL(home: home)
        let domain = "gui/\(getuid())"
        switch what {
        case "status":
            print(ScheduledClean.isOn(home: home) ? "Weekly clean: on (Sundays 03:30, or at the next wake)." : "Weekly clean: off.")
        case "on":
            guard geteuid() != 0 else { throw UserError("Run it without sudo: the weekly clean cleans your own caches.") }
            guard let exe = Responsibility.executablePath, exe.contains(".app/Contents/MacOS/") else {
                throw UserError("Only the installed Macximesed.app can schedule itself (scripts/install.sh), not a development build.")
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("Library/Logs/Macximesed"), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(
                fromPropertyList: ScheduledClean.plist(executable: exe, home: home), format: .xml, options: 0)
            try data.write(to: file, options: .atomic)
            // bootout returns before launchd has unloaded it, and bootstrapping too soon fails with error 5: wait, retry.
            let target = "\(domain)/\(ScheduledClean.label)"
            if Daemon.launchctl(["print", target]).status == 0 {
                _ = Daemon.launchctl(["bootout", target])
                for _ in 0..<25 where Daemon.launchctl(["print", target]).status == 0 { Thread.sleep(forTimeInterval: 0.2) }
            }
            var last = (status: Int32(0), output: "")
            for attempt in 0..<4 {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.5) }
                last = Daemon.launchctl(["bootstrap", domain, file.path])
                if last.status == 0 || Daemon.launchctl(["print", target]).status == 0 { break }
            }
            guard Daemon.launchctl(["print", target]).status == 0 else {
                try? FileManager.default.removeItem(at: file)
                throw UserError(
                    "launchd didn't load the weekly clean (\(last.status)), so it's off. Try again in a moment, from the Mac itself rather than over SSH."
                )
            }
            print("Weekly clean: on. Every Sunday at 03:30 (or when the Mac next wakes) the Safe clean moves what it picks to the undo")
            print("folder, and what a weekly clean moved more than 14 days ago is deleted for good. Your own cleans are never deleted.")
            print("Its log: ~/Library/Logs/Macximesed/scheduled-clean.log   Off: macx clean --schedule off")
        case "off":
            _ = try? ProcessRunner(timeout: 10).run("/bin/launchctl", ["bootout", "\(domain)/\(ScheduledClean.label)"])
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            print("Weekly clean: off.")
        default:
            throw UserError("--schedule takes on, off or status.")
        }
    }
}

struct Undo: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List, restore, purge or empty what cleanups moved aside.",
        subcommands: [List.self, Restore.self, Purge.self, Empty.self],
        defaultSubcommand: List.self
    )

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show undo batches.")
        func run() throws {
            let batches = try UndoStore().batches()
            if batches.isEmpty {
                print("Nothing in the undo folder.")
                return
            }
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            for b in batches {
                print("\(b.id)  \(df.string(from: b.createdAt))  \(formatBytes(b.totalBytes))  \(b.items.count) paths  \(b.reason)")
            }
        }
    }

    struct Restore: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Put a batch back where it came from.")
        @Argument(help: "Batch ID from `macx undo list`.") var id: String
        func run() throws {
            let store = UndoStore()
            let batch = try store.batches().first { $0.id == id }
            let r = try store.restore(id: id)
            print("Restored \(r.restored.count) paths.")
            // A quarantined download you put back is one you decided is fine: the Downloads watch leaves it alone.
            if let batch, batch.reason.contains("download-dangerous") {
                DownloadWatch.allowRestored(batch, home: FileManager.default.homeDirectoryForCurrentUser)
                print("The Downloads watch won't quarantine that file again.")
            }
            if !r.skipped.isEmpty {
                print("Kept \(r.skipped.count) in the undo folder because something new is already at the original place:")
                r.skipped.forEach { print("  \($0)") }
            }
        }
    }

    struct Empty: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Permanently delete everything in the undo folder, to get the space back.")
        @Flag(name: [.short, .long], help: "Don't ask first.") var yes = false
        func run() throws {
            let store = UndoStore()
            let use = store.usage()
            if use.batches == 0 {
                print("Nothing in the undo folder.")
                return
            }
            print("\(use.batches) batches, \(formatBytes(use.bytes)). After this they can't be put back.")
            guard yes || askYes("Delete them for good?") else {
                print("Nothing changed.")
                return
            }
            let gone = try store.empty()
            print("Deleted \(gone.count) batches and freed \(formatBytes(use.bytes)).")
        }
    }

    struct Purge: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Permanently delete batches older than N days.")
        @Option(help: "Age in days.") var days: Int = 7
        @Flag(name: [.short, .long], help: "Don't ask first.") var yes = false
        func run() throws {
            let store = UndoStore()
            let cutoff = Date().addingTimeInterval(-Double(max(days, 0)) * 86400)
            let old = try store.batches().filter { $0.createdAt < cutoff }
            if old.isEmpty {
                print("No batches older than \(days) days.")
                return
            }
            let total = old.reduce(0) { $0 + $1.totalBytes }
            print("\(old.count) batches, \(formatBytes(total)), older than \(days) days. This can't be undone.")
            guard yes || askYes("Delete them for good?") else {
                print("Nothing changed.")
                return
            }
            let purged = try store.purge(olderThan: Double(max(days, 0)) * 86400)
            print("Deleted \(purged.count) batches.")
        }
    }
}
