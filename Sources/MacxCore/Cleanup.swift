import Foundation

/// How much can go wrong. Higher tiers ask more before acting.
public enum Tier: String, CaseIterable, Sendable, Codable {
    case safe, medium, risky, extreme
}

/// Who a cleanup item belongs to. Decided only from facts (bundle IDs on disk, tools' own answers),
/// never from how a name looks.
public enum Ownership: Sendable, Equatable {
    case app(name: String, bundleID: String)
    case tool(String)
    case system
    case unknown

    public var label: String {
        switch self {
        case .app(let name, _): name
        case .tool(let tool): tool
        case .system: "macOS"
        case .unknown: "unknown owner"
        }
    }
}

public struct CleanupItem: Sendable, Equatable {
    public var id: String
    public var title: String
    public var tier: Tier
    public var paths: [URL]
    public var bytes: UInt64
    public var owner: Ownership
    /// Why moving it now could upset something: a process with files open inside, or its app running.
    public var inUseBy: String?

    /// Why it isn't picked by itself, in words for its row (nil: it is).
    public var holdBack: String? {
        if let user = inUseBy {
            if case .app(let name, _) = owner, user == name { return "\(name) is running, so it's left alone until it quits." }
            return "In use by \(user), so it's left alone."
        }
        if owner == .unknown { return "Owner unknown, so it's only cleaned if you pick it." }
        return nil
    }
}

public enum CleanupCatalog {
    /// Things that are rebuilt automatically when needed. Apple's caches (`com.apple.*`, or owned by
    /// an Apple bundle), `~/.cache` and Macximesed's own data are never included.
    public static func safe(_ ctx: SystemContext) -> [CleanupItem] {
        var items: [CleanupItem] = []
        let toolByPath = Dictionary(ctx.toolCaches.map { ($0.url.standardizedFileURL.path, $0.tool) }, uniquingKeysWith: { a, _ in a })

        func inUse(_ paths: [URL], owner: Ownership) -> String? {
            if case .app(let name, let id) = owner, ctx.runningBundleIDs.contains(id) { return name }
            for p in paths {
                if let f = OpenFiles.holder(of: p, in: ctx.openFiles) { return "\(f.process) (pid \(f.pid))" }
            }
            return nil
        }

        func add(_ id: String, _ title: String, _ candidates: [URL], owner: Ownership) {
            let paths = candidates.filter { ctx.policy.allows($0) }
            let bytes = paths.reduce(0) { $0 + allocatedSize(of: $1) }
            guard !paths.isEmpty, bytes > 0 else { return }
            items.append(
                CleanupItem(
                    id: id, title: title, tier: .safe, paths: paths, bytes: bytes,
                    owner: owner, inUseBy: inUse(paths, owner: owner)))
        }

        let caches = ctx.library.appendingPathComponent("Caches", isDirectory: true)
        for url in children(of: caches) {
            let name = url.lastPathComponent
            if name == "Macximesed" || name.hasPrefix(".") { continue }
            let owner = ownership(of: url, ctx: ctx, toolByPath: toolByPath)
            if owner == .system { continue }
            // By its app's name when the owner is known ("Spotify cache"), else by its folder.
            let title = if case .app(let app, _) = owner { "\(app) cache" } else { "\(name) cache" }
            add("cache:\(name)", title, [url], owner: owner)
        }

        add("logs:user", "Your app logs and crash reports", children(of: ctx.library.appendingPathComponent("Logs")), owner: .system)
        let derived = ctx.derivedData ?? ctx.library.appendingPathComponent("Developer/Xcode/DerivedData")
        add("xcode:derived-data", "Xcode build data (DerivedData)", children(of: derived), owner: .tool("Xcode"))
        add(
            "xcode:device-support", "Xcode iOS device support files",
            children(of: ctx.library.appendingPathComponent("Developer/Xcode/iOS DeviceSupport")), owner: .tool("Xcode"))
        add(
            "simulator:caches", "Simulator caches",
            children(of: ctx.library.appendingPathComponent("Developer/CoreSimulator/Caches")), owner: .tool("Xcode"))

        // Tool caches outside ~/Library/Caches (npm, pnpm...). Ones inside it were handled above.
        for tc in ctx.toolCaches where !tc.url.standardizedFileURL.path.hasPrefix(caches.standardizedFileURL.path + "/") {
            add(
                "\(tc.tool):cache", "\(tc.tool) download cache", FileManager.default.fileExists(atPath: tc.url.path) ? [tc.url] : [],
                owner: .tool(tc.tool))
        }
        // Two folders of one app (its cache and its updater's) keep their folder name to tell them apart.
        let titles = Dictionary(grouping: items, by: \.title).mapValues(\.count)
        for i in items.indices where titles[items[i].title, default: 0] > 1 && items[i].id.hasPrefix("cache:") {
            items[i].title += " (\(items[i].id.dropFirst(6)))"
        }
        return items
    }

    /// `only` empty means every item with a known owner. Naming items in `only` is an explicit choice,
    /// so unknown owners are allowed then. Items in use are left out unless asked for.
    public static func select(_ items: [CleanupItem], only: Set<String>, includeInUse: Bool, includeUnknown: Bool) -> [CleanupItem] {
        items.filter { item in
            let wanted = only.isEmpty ? (item.owner != .unknown || includeUnknown) : only.contains(item.id)
            return wanted && (item.inUseBy == nil || includeInUse)
        }
    }

    /// Moves the items into the undo store. Nothing is deleted.
    public static func run(_ items: [CleanupItem], store: UndoStore) throws -> UndoBatch {
        try store.stash(items.flatMap(\.paths), reason: "clean: \(items.map(\.id).joined(separator: ", "))")
    }

    // MARK: - Helpers

    static func ownership(of url: URL, ctx: SystemContext, toolByPath: [String: String]) -> Ownership {
        if let tool = toolByPath[url.standardizedFileURL.path] { return .tool(tool) }
        let name = url.lastPathComponent
        if name.hasPrefix("com.apple.") { return .system }
        if let owner = ctx.bundles.owner(of: name) {
            return owner.bundleID.hasPrefix("com.apple.") ? .system : .app(name: owner.name, bundleID: owner.bundleID)
        }
        return .unknown
    }

    static func children(of dir: URL) -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.filter { $0 != ".DS_Store" }.sorted().map { dir.appendingPathComponent($0) }
    }
}

/// Round 4 item 2: big developer folders whose only clean way out deletes for good. Listed with their size and the
/// tool's own way to remove them; macx never moves them. iOS backups are listed only with Full Disk Access, so
/// looking can't raise a privacy prompt.
public enum DeveloperStorage {
    public struct Entry: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var path: URL
        public var bytes: UInt64
        /// How to remove it, with the tool that owns it.
        public var how: String
    }

    public static func report(home: URL, fullDiskAccess: Bool) -> [Entry] {
        var out: [Entry] = []
        func add(_ id: String, _ title: String, _ relative: String, _ how: String) {
            let url = home.appendingPathComponent(relative, isDirectory: true)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let bytes = CleanupCatalog.children(of: url).reduce(0) { $0 + allocatedSize(of: $1) }
            if bytes > 0 { out.append(Entry(id: id, title: title, path: url, bytes: bytes, how: how)) }
        }
        add(
            "simulators", "Simulator devices", "Library/Developer/CoreSimulator/Devices",
            "Remove ones you don't use in Xcode > Window > Devices and Simulators. `xcrun simctl delete unavailable` removes the ones no installed Xcode can run. Both delete for good."
        )
        add(
            "archives", "Xcode archives", "Library/Developer/Xcode/Archives",
            "Builds you archived to share or submit. Remove old ones in Xcode > Window > Organizer.")
        if fullDiskAccess {
            add(
                "ios-backups", "iPhone and iPad backups", "Library/Application Support/MobileSync/Backup",
                "In Finder, select the device, then Manage Backups. Apple: a deleted backup can't be recovered, so archive one first if unsure."
            )
        }
        return out.sorted { $0.bytes > $1.bytes }
    }
}

/// Round 4 item 7 (Lao's pick, 2026-12-02: clean + purge): a per-user launch agent runs the Safe clean every week, and
/// what a weekly clean moved to the undo folder more than 14 days ago is then deleted for good. Cleans you start
/// yourself are never purged by it. Off until you switch it on.
public enum ScheduledClean {
    public static let label = "dev.macximesed.clean"
    /// Batches it makes say so, so the purge can tell them from yours.
    public static let reasonPrefix = "scheduled clean: "
    public static let purgeAfter: TimeInterval = 14 * 86_400

    public static func plistURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    public static func isOn(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        FileManager.default.fileExists(atPath: plistURL(home: home).path)
    }

    /// Sundays at 03:30; launchd runs a missed time at the next wake. Background priority, low-priority disk use,
    /// never at login.
    public static func plist(executable: String, home: URL) -> [String: Any] {
        let log = home.appendingPathComponent("Library/Logs/Macximesed/scheduled-clean.log").path
        return [
            "Label": label,
            "ProgramArguments": [executable, "clean", "--scheduled"],
            "StartCalendarInterval": ["Weekday": 0, "Hour": 3, "Minute": 30],
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "Nice": 10,
            "StandardOutPath": log,
            "StandardErrorPath": log,
        ]
    }

    /// Moves what the Safe tier picks by itself (known owners, nothing in use), then purges the weekly batches older
    /// than 14 days.
    /// Tool caches a long build may be using right now (an overnight `cargo build`): listed and picked by hand only.
    public static let handPickedOnly: Set<String> = ["cargo", "go"]

    /// Purges first, so a cache that keeps failing to move can't stop the space coming back.
    public static func run(_ items: [CleanupItem], store: UndoStore) throws -> (moved: UndoBatch?, purged: [UndoBatch]) {
        let purged = try store.purge(olderThan: purgeAfter) { $0.reason.hasPrefix(reasonPrefix) }
        let chosen = CleanupCatalog.select(items, only: [], includeInUse: false, includeUnknown: false).filter { item in
            if case .tool(let t) = item.owner, handPickedOnly.contains(t) { return false }
            return true
        }
        var moved: UndoBatch?
        if !chosen.isEmpty {
            do {
                moved = try store.stash(chosen.flatMap(\.paths), reason: reasonPrefix + chosen.map(\.id).joined(separator: ", "))
            } catch UndoError.nothingToStash {
                moved = nil
            }
        }
        return (moved, purged)
    }
}
