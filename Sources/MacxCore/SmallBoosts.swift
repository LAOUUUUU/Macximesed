import Foundation
import IOKit
import IOKit.ps

/// Small boosts (research/performance-v3/RESEARCH.md item 8, "a boost is a boost"): things that cost a little heat
/// or memory all the time. Report only: macx says what it costs and opens the Settings pane where you can change it;
/// it never changes these settings itself.
public enum SmallBoosts {
    public enum Kind: String, Sendable, Equatable {
        case widgets, brightness, charging
    }

    public struct Note: Sendable, Equatable, Identifiable {
        public var kind: Kind
        public var title: String
        public var detail: String
        public var settings: SettingsPane?
        public var id: String { kind.rawValue }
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
            Facts(
                desktopWidgetsShown: desktopWidgetsShownNow(), brightness: builtInBrightness(), charging: chargingNow(),
                thermal: thermal)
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
                    kind: .widgets, title: "\(widgets.count) widget programs are running (\(formatMemory(memory)))",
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
        return out
    }
}

/// Third-party launch agents (your ~/Library/LaunchAgents and /Library/LaunchAgents), ranked by what each one's
/// program is using right now, biggest first. They start with your login; `macx tune apply agent:LABEL` turns one off
/// from the next login, and `macx tune undo` puts it back.
public enum StartupWeight {
    public struct Agent: Sendable, Equatable {
        public var label: String
        public var program: String
        public var plist: String
        public var arguments: [String]

        public init(label: String, program: String, plist: String, arguments: [String] = []) {
            self.label = label
            self.program = program
            self.plist = plist
            self.arguments = arguments
        }

        /// For an agent that only runs `open -a App` (or `open /path/App.app`): the app it opens, as a path or a name.
        public var opens: String? {
            guard program == "/usr/bin/open" else { return nil }
            var args = arguments.first == program || arguments.first == "open" ? Array(arguments.dropFirst()) : arguments
            if let end = args.firstIndex(of: "--args") { args = Array(args[..<end]) }
            if let a = args.firstIndex(of: "-a"), a + 1 < args.count { return args[a + 1] }
            return args.first { $0.hasSuffix(".app") }
        }

        /// The app it belongs to or opens ("Spotify"), else its program's name.
        public var name: String {
            if let app = opens { return ((app as NSString).lastPathComponent as NSString).deletingPathExtension }
            return SlowdownAdvisor.appBundle(of: program).map(SlowdownAdvisor.name(of:)) ?? (program as NSString).lastPathComponent
        }

        /// Whether a running process is this agent's: its own program, or anything in the app it opens.
        func owns(_ path: String) -> Bool {
            guard let app = opens else { return path == program }
            if app.hasPrefix("/") { return path.hasPrefix(app.hasSuffix("/") ? app : app + "/") }
            return SlowdownAdvisor.appBundle(of: path).map(SlowdownAdvisor.name(of:)) == name
        }
    }

    public struct Cost: Sendable, Equatable {
        public var agent: Agent
        public var memoryBytes: UInt64
        public var cpuPercent: Double
        /// How many copies of its program are running now (0: not running).
        public var processes: Int
    }

    /// Your own LaunchAgents folder and the computer-wide one (both start in your login session).
    public static var standardFolders: [URL] {
        [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchAgents"),
        ]
    }

    /// Reads the plists only (no signature checks, so it's quick). Skips macOS's own (`com.apple.`), ones marked
    /// Disabled, and files it can't read.
    public static func agents(in folders: [URL] = standardFolders) -> [Agent] {
        folders.flatMap { dir in
            CleanupCatalog.children(of: dir).filter { $0.pathExtension == "plist" }.compactMap { f -> Agent? in
                guard let data = try? Data(contentsOf: f),
                    let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                    let label = d["Label"] as? String, !label.hasPrefix("com.apple."), d["Disabled"] as? Bool != true,
                    let program = (d["Program"] as? String) ?? (d["ProgramArguments"] as? [Any])?.first as? String
                else { return nil }
                let args = (d["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
                return Agent(label: label, program: program, plist: f.path, arguments: args)
            }
        }
    }

    /// Only processes running the agent's own program count (an app you opened yourself isn't the agent's cost),
    /// except for agents that just `open` an app at login, which count as that app.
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
