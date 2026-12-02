import Foundation
import IOKit
import IOKit.ps

/// Small boosts (research/performance-v3/RESEARCH.md item 8, "a boost is a boost"): things that cost a little heat
/// or memory all the time. Report only: macx says what it costs and opens the Settings pane where you can change it;
/// it never changes these settings itself.
public enum SmallBoosts {
    public enum Kind: String, Sendable, Equatable {
        case widgets, brightness, charging, lowPowerPluggedIn, batteryWorn
    }

    public struct Note: Sendable, Equatable, Identifiable {
        public var kind: Kind
        public var title: String
        public var detail: String
        public var settings: SettingsPane?
        public var id: String { kind.rawValue }
    }

    /// The battery's full-charge capacity against its design capacity, and its charge cycles.
    public struct BatteryHealth: Sendable, Equatable {
        public var fraction: Double
        public var cycles: Int?

        public init(fraction: Double, cycles: Int?) {
            self.fraction = fraction
            self.cycles = cycles
        }
    }

    /// What the Mac says right now, read by the app (see `Facts.current`).
    public struct Facts: Sendable, Equatable {
        /// Desktop & Dock > Show widgets on the desktop (`com.apple.WindowManager` `StandardHideWidgets` = 0).
        public var desktopWidgetsShown: Bool
        /// The built-in screen's brightness, 0 to 1 (nil on a Mac without one, or when it can't be read).
        public var brightness: Double?
        /// The battery is charging now (IOKit power sources).
        public var charging: Bool
        public var thermal: ThermalLevel
        public var onBattery = false
        public var lowPowerMode = false
        public var battery: BatteryHealth?

        public init(
            desktopWidgetsShown: Bool = true, brightness: Double? = nil, charging: Bool = false, thermal: ThermalLevel = .nominal
        ) {
            self.desktopWidgetsShown = desktopWidgetsShown
            self.brightness = brightness
            self.charging = charging
            self.thermal = thermal
        }

        /// From the Mac: a preference read and two IOKit lookups, all quick (no root, no privacy prompt).
        public static func current(thermal: ThermalLevel = .current) -> Facts {
            var f = Facts(
                desktopWidgetsShown: desktopWidgetsShownNow(), brightness: builtInBrightness(), charging: chargingNow(),
                thermal: thermal)
            f.onBattery = PowerSource.onBattery
            f.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            f.battery = smartBattery()
            return f
        }
    }

    /// AppleARMBacklight's `IODisplayParameters` > `brightness` {min, max, value}, as a fraction.
    static func brightness(fromDisplayParameters p: [String: Any]) -> Double? {
        guard let b = p["brightness"] as? [String: Any], let value = (b["value"] as? NSNumber)?.doubleValue,
            let top = (b["max"] as? NSNumber)?.doubleValue
        else { return nil }
        let bottom = (b["min"] as? NSNumber)?.doubleValue ?? 0
        guard top > bottom else { return nil }
        return min(1, max(0, (value - bottom) / (top - bottom)))
    }

    /// AppleSmartBattery's raw maximum capacity against its design capacity (the usual reading; Apple doesn't publish
    /// how Battery settings works out its own figure). Older layouts keep them inside `BatteryData`.
    static func batteryHealth(fromSmartBattery p: [String: Any]) -> BatteryHealth? {
        let data = p["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String, _ d: [String: Any]) -> Double? { (d[key] as? NSNumber)?.doubleValue }
        guard let design = number("DesignCapacity", p) ?? number("DesignCapacity", data), design > 0,
            let full = number("AppleRawMaxCapacity", p) ?? number("FullChargeCapacity", data), full > 0
        else { return nil }
        return BatteryHealth(fraction: full / design, cycles: (p["CycleCount"] as? NSNumber)?.intValue)
    }

    static func smartBattery() -> BatteryHealth? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
            let dict = props?.takeRetainedValue() as? [String: Any]
        else { return nil }
        return batteryHealth(fromSmartBattery: dict)
    }

    static func isCharging(powerSource d: [String: Any]) -> Bool { d[kIOPSIsChargingKey] as? Bool == true }

    /// The built-in screen's brightness on Apple silicon (nil on Intel, or with the lid closed and no backlight).
    static func builtInBrightness() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleARMBacklight"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard
            let p = IORegistryEntryCreateCFProperty(service, "IODisplayParameters" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any]
        else { return nil }
        return brightness(fromDisplayParameters: p)
    }

    static func chargingNow() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return list.contains { source in
            (IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]).map(isCharging(powerSource:)) ?? false
        }
    }

    /// Desktop & Dock > Show widgets > On Desktop. `StandardHideWidgets` is 1 when they're hidden; shown by default.
    static func desktopWidgetsShownNow() -> Bool {
        let v = CFPreferencesCopyAppValue("StandardHideWidgets" as CFString, "com.apple.WindowManager" as CFString)
        return !((v as? Bool) ?? ((v as? NSNumber)?.intValue == 1))
    }

    /// A WidgetKit extension: a `.appex` whose name has "Widget" in it (XPC services and plain extensions aren't).
    static func isWidget(_ path: String) -> Bool {
        guard let r = path.range(of: ".appex/Contents/MacOS/") else { return false }
        let appex = ((String(path[..<r.lowerBound]) as NSString).lastPathComponent)
        return appex.range(of: "widget", options: .caseInsensitive) != nil
    }

    /// - displayName: what to call an app bundle; the app passes Finder's name ("Find My" for FindMy.app).
    public static func notes(
        _ facts: Facts, uses: [CPUUse], displayName: (String) -> String = SlowdownAdvisor.name(of:)
    ) -> [Note] {
        var out: [Note] = []
        let widgets = uses.filter { isWidget($0.path) }
        if facts.desktopWidgetsShown, !widgets.isEmpty {
            var apps: [String] = []
            for w in widgets {
                if let app = SlowdownAdvisor.appBundle(of: w.path).map(displayName), !apps.contains(app) { apps.append(app) }
            }
            let memory = widgets.reduce(0) { $0 + $1.memoryBytes }
            out.append(
                Note(
                    kind: .widgets,
                    title: widgets.count == 1
                        ? "1 widget program is running (\(formatMemory(memory)))"
                        : "\(widgets.count) widget programs are running (\(formatMemory(memory)))",
                    detail: (apps.isEmpty ? "" : "From " + apps.joined(separator: ", ") + ". ")
                        + "They keep widgets up to date in the background. Widgets you don't look at can go: remove them, or hide the desktop ones in Desktop & Dock.",
                    settings: .desktopAndDock))
        }
        if let b = facts.brightness, b >= (facts.thermal == .nominal ? 0.6 : 0.4) {
            out.append(
                Note(
                    kind: .brightness, title: "Screen at \(Int((b * 100).rounded()))% brightness",
                    detail:
                        "A dimmer screen uses less power: a little less heat on a Mac without a fan, and longer on battery. The brightness keys change it.",
                    settings: .displays))
        }
        if facts.charging, facts.thermal != .nominal {
            out.append(
                Note(
                    kind: .charging, title: "Charging while the Mac is warm",
                    detail:
                        "Charging makes some heat of its own, so a warm Mac has a little less room before it slows down. If you often play plugged in, Battery settings can hold the charge lower (Charge Limit, macOS 26.4 and later) or let Optimized Battery Charging wait.",
                    settings: .battery))
        }
        if facts.lowPowerMode, !facts.onBattery {
            out.append(
                Note(
                    kind: .lowPowerPluggedIn, title: "Low Power Mode is on while plugged in",
                    detail:
                        "It keeps the chip slower even on the charger. In Battery settings, Low Power Mode can be set to Only on Battery.",
                    settings: .battery))
        }
        if let b = facts.battery, b.fraction < 0.8 {
            out.append(
                Note(
                    kind: .batteryWorn,
                    title: "The battery holds about \(Int((b.fraction * 100).rounded()))% of its original charge"
                        + (b.cycles.map { " (\($0) cycles)" } ?? ""),
                    detail:
                        "Apple designs Mac batteries to keep up to 80% of their capacity at their maximum cycle count. Battery settings shows Apple's own verdict on its health.",
                    settings: .battery))
        }
        return out
    }
}

/// Third-party launch agents that start with your login (your ~/Library/LaunchAgents and /Library/LaunchAgents),
/// ranked by what each one's program is using right now, biggest first. `macx tune apply agent:LABEL` turns one off
/// from the next login, and `macx tune undo` puts it back.
public enum StartupWeight {
    public struct Agent: Sendable, Equatable {
        public let label: String
        public let program: String
        public let plist: String
        public let arguments: [String]
        /// The program with symlinks resolved: what the kernel reports for it while it runs.
        public let resolvedProgram: String
        /// For an agent that only runs `open`: the app it opens, as a path or a name.
        public let opens: String?
        /// The app it belongs to or opens ("Spotify"), the script an interpreter runs, else its program's name.
        public let name: String
        /// False when its cost can't be told apart from other programs': an interpreter (sh, python3, osascript...)
        /// runs plenty besides this agent, and `open -b ID` doesn't say which app it is.
        public let measurable: Bool
        /// Whether `macx tune` accepts its label, so the page can offer Off.
        public let canTurnOff: Bool

        public init(label: String, program: String, plist: String, arguments: [String] = [], resolvedProgram: String? = nil) {
            self.label = label
            self.program = program
            self.plist = plist
            self.arguments = arguments
            self.resolvedProgram = resolvedProgram ?? program
            canTurnOff = (try? Tune.agentLabel("agent:" + label)) != nil
            let base = (program as NSString).lastPathComponent
            if base == "open" {
                let target = StartupWeight.openTarget(
                    arguments.first == program || arguments.first == "open" ? Array(arguments.dropFirst()) : arguments)
                opens = target.app
                measurable = target.app != nil
                name = target.app.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? target.bundleID ?? label
            } else if StartupWeight.isInterpreter(base) {
                opens = nil
                measurable = false
                // The script it runs, when one is named by its path.
                name =
                    arguments.dropFirst().last { $0.hasPrefix("/") || $0.hasPrefix("~") }.map { ($0 as NSString).lastPathComponent }
                    ?? label
            } else {
                opens = nil
                measurable = true
                name = SlowdownAdvisor.appBundle(of: program).map(SlowdownAdvisor.name(of:)) ?? base
            }
        }

        /// Whether a running process is this agent's: its own program, or anything in the app it opens.
        public func owns(_ path: String) -> Bool {
            guard measurable else { return false }
            guard let app = opens else { return path == program || path == resolvedProgram }
            // APFS is case-insensitive by default, and so is `open -a`.
            if app.hasPrefix("/") { return path.lowercased().hasPrefix(app.lowercased() + "/") }
            let wanted = (app as NSString).deletingPathExtension.lowercased()
            return SlowdownAdvisor.appBundle(of: path).map { SlowdownAdvisor.name(of: $0).lowercased() } == wanted
        }
    }

    public struct Cost: Sendable, Equatable {
        public var agent: Agent
        public var memoryBytes: UInt64
        public var cpuPercent: Double
        /// How many of its processes are running now (0: not running, or not measurable).
        public var processes: Int
    }

    /// Programs that run other code: an agent started through one can't be told apart from everything else they run.
    static func isInterpreter(_ name: String) -> Bool {
        [
            "sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "env", "osascript", "python", "python3", "perl", "ruby", "node",
            "java",
        ]
        .contains(name) || name.hasPrefix("python3.")
    }

    /// Reads `open`'s arguments the way `open` does: short options can be grouped (`-ga App`), `-a` and `-b` take
    /// a value (from the rest of the group or the next argument), long options such as `--env` take one too, and
    /// everything after `--args` belongs to the app.
    static func openTarget(_ args: [String]) -> (app: String?, bundleID: String?) {
        let shortWithValue: Set<Character> = ["a", "b", "s", "u"]
        let longWithValue: Set<String> = ["--env", "--stdin", "--stdout", "--stderr", "--arch"]
        var app: String?
        var bundleID: String?
        var i = 0
        func trimmed(_ s: String) -> String { s.count > 1 && s.hasSuffix("/") ? String(s.dropLast()) : s }
        while i < args.count {
            let a = args[i]
            i += 1
            if a == "--args" { break }
            if a.hasPrefix("--") {
                if longWithValue.contains(a) { i += 1 }
                continue
            }
            if a.hasPrefix("-"), a.count > 1 {
                for (n, c) in a.dropFirst().enumerated() where shortWithValue.contains(c) {
                    let rest = String(a.dropFirst(n + 2))
                    let value: String?
                    if rest.isEmpty {
                        value = i < args.count ? args[i] : nil
                        i += 1
                    } else {
                        value = rest
                    }
                    if c == "a", let value { app = trimmed(value) }
                    if c == "b" { bundleID = value }
                    break
                }
                continue
            }
            if app == nil, trimmed(a).hasSuffix(".app") { app = trimmed(a) }
        }
        return (app, bundleID)
    }

    /// Your own LaunchAgents folder and the computer-wide one (both start in your login session). Yours comes
    /// first, so its copy of a label wins.
    public static var standardFolders: [URL] {
        [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchAgents"),
        ]
    }

    /// Reads the plists only (no signature checks, so it's quick). Keeps agents that start at login (`RunAtLoad`,
    /// or `KeepAlive`); skips macOS's own (`com.apple.`), ones marked Disabled, files it can't read, and a second
    /// copy of a label.
    public static func agents(in folders: [URL] = standardFolders) -> [Agent] {
        var seen = Set<String>()
        return folders.flatMap { dir in
            CleanupCatalog.children(of: dir).filter { $0.pathExtension == "plist" }.compactMap { f -> Agent? in
                guard let data = try? Data(contentsOf: f),
                    let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                    let label = d["Label"] as? String, !label.hasPrefix("com.apple."), d["Disabled"] as? Bool != true,
                    let program = (d["Program"] as? String) ?? (d["ProgramArguments"] as? [Any])?.first as? String
                else { return nil }
                let keepAlive = (d["KeepAlive"] as? Bool) ?? (d["KeepAlive"] is [String: Any])
                guard d["RunAtLoad"] as? Bool == true || keepAlive else { return nil }
                guard seen.insert(label).inserted else { return nil }
                let args = (d["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
                let resolved = program.hasPrefix("/") ? URL(fileURLWithPath: program).resolvingSymlinksInPath().path : program
                return Agent(label: label, program: program, plist: f.path, arguments: args, resolvedProgram: resolved)
            }
        }
    }

    /// Only processes running the agent's own program count (an app you opened yourself isn't the agent's cost),
    /// except for agents that just `open` an app at login, which count as that app. Agents whose cost can't be
    /// told apart count as nothing.
    public static func rank(_ agents: [Agent], uses: [CPUUse]) -> [Cost] {
        agents.map { a in
            let mine = uses.filter { a.owns($0.path) }
            return Cost(
                agent: a, memoryBytes: mine.reduce(0) { $0 + $1.memoryBytes }, cpuPercent: mine.reduce(0) { $0 + $1.cpuPercent },
                processes: mine.count)
        }
        .sorted {
            if $0.memoryBytes != $1.memoryBytes { return $0.memoryBytes > $1.memoryBytes }
            if $0.cpuPercent != $1.cpuPercent { return $0.cpuPercent > $1.cpuPercent }
            return $0.agent.label < $1.agent.label
        }
    }
}

// MARK: - Login items (round 4 item 4)

/// Login items can only be listed as root (`sfltool dumpbtm`), so the background watch lists them once an hour and
/// saves the signed-in user's own in a file only that user can read. The app ranks them by what they use now.
extension StartupWeight {
    public struct LoginItem: Codable, Sendable, Equatable, Identifiable {
        public var id: String { name + "|" + (app ?? bundleID ?? "") }
        public var name: String
        public var bundleID: String?
        /// An absolute path ("/Applications/Opal.app"), or one inside its parent app ("Contents/Library/LoginItems/X.app").
        public var app: String?
        public var enabled: Bool

        /// Whether a running process belongs to it: inside its app, or inside any app of its helper's name.
        public func owns(_ path: String) -> Bool {
            guard let app else { return false }
            if app.hasPrefix("/") { return path.lowercased().hasPrefix(app.lowercased() + "/") }
            return path.lowercased().contains("/" + (app as NSString).lastPathComponent.lowercased() + "/")
        }
    }

    public struct LoginItemCost: Sendable, Equatable {
        public var item: LoginItem
        public var memoryBytes: UInt64
        public var processes: Int
    }

    /// The login items in one user's part of the dump (all of them when it has no per-user sections).
    public static func loginItems(fromDump text: String, uid: uid_t) -> [LoginItem] {
        var sections: [(uid: uid_t?, text: String)] = [(nil, "")]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // Only a real header line, not an item whose name happens to say it.
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let r = trimmed.range(of: #"^Records for UID \d+"#, options: .regularExpression) {
                let digits = trimmed[r].split(separator: " ").last.flatMap { uid_t($0) }
                sections.append((digits, ""))
            } else {
                sections[sections.count - 1].text += line + "\n"
            }
        }
        let perUser = sections.contains { $0.uid != nil }
        let chosen = sections.filter { perUser ? $0.uid == uid : true }.map(\.text).joined()
        var seen = Set<String>()
        return BTMParser.parse(chosen).compactMap { r in
            guard r.type == "login item", let name = r.name else { return nil }
            let app = r.url.map { u in u.hasPrefix("file://") ? (URL(string: u)?.path ?? u) : u }
                .map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            let item = LoginItem(name: name, bundleID: r.bundleID, app: app, enabled: r.enabled)
            return seen.insert(item.id).inserted ? item : nil
        }
    }

    public static func rank(loginItems: [LoginItem], uses: [CPUUse]) -> [LoginItemCost] {
        loginItems.map { item in
            let mine = uses.filter { item.owns($0.path) }
            return LoginItemCost(item: item, memoryBytes: mine.reduce(0) { $0 + $1.memoryBytes }, processes: mine.count)
        }
        .sorted { $0.memoryBytes != $1.memoryBytes ? $0.memoryBytes > $1.memoryBytes : $0.item.name < $1.item.name }
    }

    public static func loginItemsPath(uid: uid_t) -> URL { DaemonPlan.logDir.appendingPathComponent("login-items-\(uid).json") }

    /// - owner: the user the file is for (root hands it over, readable by that user only).
    /// Written to a 0600 file handed to its owner first, then renamed into place, so it's never readable by others.
    public static func save(loginItems: [LoginItem], to url: URL, owner: (uid: uid_t, gid: gid_t)?) throws {
        let data = try JSONEncoder().encode(loginItems)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(getpid()).tmp")
        unlink(tmp.path)
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if let owner { chown(tmp.path, owner.uid, owner.gid) }
        guard rename(tmp.path, url.path) == 0 else {
            unlink(tmp.path)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public static func readLoginItems(from url: URL) -> [LoginItem]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([LoginItem].self, from: $0) }
    }
}
