import Foundation
import IOKit.ps

/// "Why it's slow" (research/performance-v3/RESEARCH.md): plain-words explanations of what's slowing the Mac, from
/// the live CPU list and a few system facts. Apple's processes are recognised by their exact path under /System,
/// never by name, and macx never stops them: the advice says what actually helps. Spotlight (`mds`, `mds_stores`)
/// and WindowServer run as other users, so the app can't read their CPU time and doesn't try to explain them.
public enum SlowdownAdvisor {
    public enum Kind: String, Sendable, Equatable, Hashable {
        case photosAnalysis, webPage, videoDecoding, movingWallpaper, backgroundApp, memoryTight, swapGrowing, lastHour, onBattery,
            diskNearlyFull
    }

    public struct Insight: Sendable, Equatable, Identifiable {
        public var kind: Kind
        public var title: String
        public var advice: String
        /// For a background app: the .app it belongs to, so the page can offer Quit.
        public var appPath: String?
        /// The System Settings pane where you can change what this is about (macx only opens it).
        public var settings: SettingsPane?
        public var id: String { kind.rawValue + (appPath ?? "") }
    }

    /// CPU (100% = one core) above which a known process is worth explaining, and a background app worth naming.
    static let busy: Double = 15
    /// Once shown, an insight stays until it drops below this, so one hovering near 15% doesn't blink every 2 s.
    static let calm: Double = 10

    /// Known Apple processes: kind, exact paths, title, advice, and the CPU (100% = one core) from which it's named.
    static let known: [(kind: Kind, paths: [String], title: String, advice: String, from: Double)] = [
        (
            .photosAnalysis,
            [
                "/System/Library/PrivateFrameworks/PhotoAnalysis.framework/Versions/A/Support/photoanalysisd",
                "/System/Library/PrivateFrameworks/MediaAnalysis.framework/Versions/A/mediaanalysisd",
            ],
            "Photos is analysing your library",
            "It recognises faces, objects and text, and can run for hours after an update. Leave the Mac plugged in overnight and it finishes; quitting it doesn't help, macOS restarts it.",
            busy
        ),
        (
            .webPage,
            [
                "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
            ],
            "A web page is busy",
            "A Safari tab, or a web view in an app, is doing a lot (video, ads, a heavy site). Closing that tab cools the Mac fastest.",
            busy
        ),
        (
            .videoDecoding,
            [
                "/System/Library/Frameworks/VideoToolbox.framework/Versions/A/XPCServices/VTDecoderXPCService.xpc/Contents/MacOS/VTDecoderXPCService"
            ],
            "Video is playing somewhere",
            "A video still running in a tab or app, or a moving (Aerial) wallpaper. A still wallpaper saves GPU work all the time.",
            busy
        ),
        (
            .movingWallpaper,
            ["/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension"],
            "The moving wallpaper is working",
            "Aerial wallpapers play a video when the Mac locks and unlocks, and as the screen saver. A still picture costs nothing; it's your choice in Wallpaper settings.",
            2
        ),
    ]

    /// "Discord" for /Applications/Discord.app.
    public static func name(of app: String) -> String { ((app as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// The outermost `.app` a path belongs to (helpers count towards their app), or nil.
    public static func appBundle(of path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    /// The app a process counts towards: the outermost running app it sits in, else its outermost .app.
    static func owner(of path: String, running: [String]) -> String? {
        running.filter { path.hasPrefix($0 + "/") }.min { $0.count < $1.count } ?? appBundle(of: path)
    }

    /// The running apps (their bundle paths) a Quit for `app` should ask to quit: the app itself, or the app it sits
    /// inside (Steam's "Steam Helper.app" lives in Steam.AppBundle/Steam, which isn't a .app). Helpers often aren't
    /// registered as running apps, but quitting the app they belong to quits them.
    public static func quitTargets(for app: String, running: [String]) -> [String] {
        running.filter { $0 == app || app.hasPrefix($0 + "/") }
    }

    /// - front: the bundle of the app you were last in. Its processes, and the app it sits inside, are never
    ///   "background".
    /// - ownApp, selfPID: Macximesed itself, never named.
    /// - shown: ids of the insights on screen now; those stay until they drop below `calm`.
    /// - running: bundle paths of the running apps. A process counts towards the outermost one it sits in, so the
    ///   row names the app Quit will ask (Steam, whose bundle isn't a .app, not "Steam Helper"); otherwise towards
    ///   its outermost .app.
    public static func explain(
        uses: [CPUUse], front: String?, ownApp: String? = nil, selfPID: Int32? = nil, shown: Set<String> = [], running: [String] = [],
        memory: MemoryState? = nil, onBattery: Bool = false, diskFreeFraction: Double? = nil
    ) -> [Insight] {
        func over(_ cpu: Double, _ id: String, from: Double = busy) -> Bool {
            cpu >= (shown.contains(id) ? from * calm / busy : from)
        }
        func inside(_ path: String, _ bundle: String?) -> Bool { bundle.map { path == $0 || path.hasPrefix($0 + "/") } ?? false }
        var out: [Insight] = []
        for k in known {
            let cpu = uses.filter { k.paths.contains($0.path) }.reduce(0) { $0 + $1.cpuPercent }
            if over(cpu, k.kind.rawValue, from: k.from) {
                out.append(
                    Insight(
                        kind: k.kind, title: "\(k.title) (\(Int(cpu.rounded()))%)", advice: k.advice,
                        settings: k.kind == .movingWallpaper ? .wallpaper : nil))
            }
        }
        // Apps working while you're in another one, helpers added up under their app.
        var byApp: [String: Double] = [:]
        for u in uses where !Boost.applePrefixes.contains(where: { u.path.hasPrefix($0) }) {
            guard u.pid != selfPID, !inside(u.path, ownApp), !inside(u.path, front) else { continue }
            if let app = owner(of: u.path, running: running) { byApp[app, default: 0] += u.cpuPercent }
        }
        for (app, cpu) in byApp.sorted(by: { $0.value > $1.value }) {
            // The app around the front one (GeForce NOW's launcher while its streamer is in front) isn't background.
            guard !inside(front ?? "", app) else { continue }
            let insight = Insight(
                kind: .backgroundApp, title: "\(name(of: app)) is using \(Int(cpu))% in the background",
                advice: "It isn't the app you're in. If you're not using it, quitting it frees the CPU and cools the Mac.",
                appPath: app)
            if over(cpu, insight.id) { out.append(insight) }
        }
        if let m = memory, m.pressure != .normal {
            out.append(
                Insight(
                    kind: .memoryTight, title: m.pressure.label,
                    advice:
                        "The Mac is moving memory to disk. Quitting the biggest memory users (switch the list to Memory) helps more than Boost."
                ))
        }
        if onBattery {
            out.append(
                Insight(
                    kind: .onBattery, title: "On battery",
                    advice: "Games and heavy work run slower on battery. Plugged in, the Mac keeps its speed up longer."))
        }
        if let f = diskFreeFraction, f < 0.10 {
            out.append(
                Insight(
                    kind: .diskNearlyFull, title: "The disk is \(Int((1 - f) * 100))% full",
                    advice: "macOS needs free space to swap memory to; a nearly full disk makes a busy Mac much slower. Clean frees some."))
        }
        return out
    }
}

/// A System Settings pane macx can open for you (it never changes the setting itself).
public enum SettingsPane: String, Sendable, Equatable {
    case wallpaper = "com.apple.Wallpaper-Settings.extension"
    case desktopAndDock = "com.apple.Desktop-Settings.extension"
    case battery = "com.apple.Battery-Settings.extension"
    case displays = "com.apple.Displays-Settings.extension"

    public var url: URL { URL(string: "x-apple.systempreferences:" + rawValue)! }

    public var title: String {
        switch self {
        case .wallpaper: "Wallpaper settings"
        case .desktopAndDock: "Desktop & Dock settings"
        case .battery: "Battery settings"
        case .displays: "Displays settings"
        }
    }
}

/// Whether the Mac is running on its battery right now (IOKit power sources; false on a desktop Mac).
public enum PowerSource {
    public static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        else { return false }
        return type == kIOPSBatteryPowerValue
    }
}
