import Foundation
import Testing

@testable import MacxCore

@Suite("Small boosts")
struct SmallBoostsTests {
    func use(_ path: String, _ cpu: Double, pid: Int32 = 100, mem: UInt64 = 0) -> CPUUse {
        CPUUse(pid: pid, uid: 501, path: path, cpuPercent: cpu, memoryBytes: mem)
    }

    static let aerials =
        "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension"

    /// Aerials only move while the Mac locks or unlocks, so the note goes by what the wallpaper is using now,
    /// even a little, and offers the Wallpaper pane.
    @Test func aMovingWallpaperIsNamedWhenItUsesCPU() {
        let found = SlowdownAdvisor.explain(uses: [use(Self.aerials, 4)], front: nil)
        let wallpaper = found.first { $0.kind == .movingWallpaper }
        #expect(wallpaper?.title.contains("4%") == true)
        #expect(wallpaper?.settings == .wallpaper)
        #expect(SlowdownAdvisor.explain(uses: [use(Self.aerials, 0.5)], front: nil).isEmpty)
    }

    static let weather = "/System/Applications/Weather.app/Contents/PlugIns/WeatherWidget.appex/Contents/MacOS/WeatherWidget"
    static let stocks = "/System/Applications/Stocks.app/Contents/PlugIns/StocksWidget.appex/Contents/MacOS/StocksWidget"
    static let startupDisk =
        "/System/Library/ExtensionKit/Extensions/StartupDiskWidgetExtension.appex/Contents/MacOS/StartupDiskWidgetExtension"

    /// Report only: the widget programs running now, the apps they belong to, and the memory they hold.
    @Test func widgetProgramsAreCountedWhileDesktopWidgetsShow() {
        let uses = [
            use(Self.weather, 0, pid: 1, mem: 10 << 20), use(Self.stocks, 0.4, pid: 2, mem: 11 << 20),
            use(Self.startupDisk, 0, pid: 3, mem: 1 << 20),
            // Not widgets: an app, an XPC service whose name only contains "Widget", a plain extension.
            use("/Applications/Discord.app/Contents/MacOS/Discord", 3, pid: 4, mem: 400 << 20),
            use(
                "/System/Library/Frameworks/AppKit.framework/Versions/C/XPCServices/ThemeWidgetControlViewService.xpc/Contents/MacOS/ThemeWidgetControlViewService",
                0, pid: 5, mem: 3 << 20),
            use("/System/Library/ExtensionKit/Extensions/WallpaperImageExtension.appex/Contents/MacOS/WallpaperImageExtension", 0, pid: 6),
        ]
        let note = SmallBoosts.notes(SmallBoosts.Facts(desktopWidgetsShown: true), uses: uses).first { $0.kind == .widgets }
        #expect(note?.title == "3 widget programs are running (22.0 MB)")
        let one = SmallBoosts.notes(SmallBoosts.Facts(), uses: [uses[0]]).first
        #expect(one?.title == "1 widget program is running (10.0 MB)")
        #expect(note?.detail.contains("Weather, Stocks") == true)
        // The app can pass Finder's names ("Find My" for FindMy.app).
        let named = SmallBoosts.notes(SmallBoosts.Facts(), uses: uses, displayName: { "[\(SlowdownAdvisor.name(of: $0))]" })
        #expect(named.first?.detail.contains("[Weather], [Stocks]") == true)
        #expect(note?.settings == .desktopAndDock)
        #expect(SmallBoosts.notes(SmallBoosts.Facts(desktopWidgetsShown: false), uses: uses).isEmpty)
        #expect(SmallBoosts.notes(SmallBoosts.Facts(desktopWidgetsShown: true), uses: [uses[3]]).isEmpty)
    }

    /// The built-in screen's brightness, named when it's high, or middling while the Mac is warm.
    @Test func aBrightScreenIsNamed() {
        func note(_ b: Double?, _ t: ThermalLevel = .nominal) -> SmallBoosts.Note? {
            SmallBoosts.notes(SmallBoosts.Facts(desktopWidgetsShown: false, brightness: b, thermal: t), uses: []).first {
                $0.kind == .brightness
            }
        }
        #expect(note(0.8)?.title == "Screen at 80% brightness")
        #expect(note(0.8)?.settings == .displays)
        #expect(note(0.5) == nil)
        #expect(note(0.5, .fair)?.title == "Screen at 50% brightness")
        #expect(note(0.3, .serious) == nil)
        #expect(note(nil, .serious) == nil)
    }

    /// Charging makes heat of its own: worth a line once the Mac is warm, not while it's cool.
    @Test func chargingWhileWarmIsNamed() {
        func note(_ charging: Bool, _ t: ThermalLevel) -> SmallBoosts.Note? {
            SmallBoosts.notes(SmallBoosts.Facts(desktopWidgetsShown: false, charging: charging, thermal: t), uses: []).first {
                $0.kind == .charging
            }
        }
        #expect(note(true, .serious)?.settings == .battery)
        #expect(note(true, .fair)?.detail.contains("Charge Limit") == true)
        #expect(note(true, .nominal) == nil)
        #expect(note(false, .critical) == nil)
    }

    /// Biggest first, by what each agent's own program holds in memory right now; ones not running go last.
    @Test func launchAgentsAreRankedByWhatTheirProgramUsesNow() {
        let updater = "/Users/v/Library/Application Support/Google/GoogleUpdater/Current/GoogleUpdater.app/Contents/MacOS/GoogleUpdater"
        let helper = "/Applications/Spotify.app/Contents/MacOS/SpotifyWebHelper"
        let agents = [
            StartupWeight.Agent(label: "com.example.idle", program: "/usr/local/bin/idle-thing", plist: "/Library/LaunchAgents/a.plist"),
            StartupWeight.Agent(label: "com.google.keystone.agent", program: updater, plist: "/Library/LaunchAgents/b.plist"),
            StartupWeight.Agent(label: "com.spotify.webhelper", program: helper, plist: "/Users/v/Library/LaunchAgents/c.plist"),
        ]
        let uses = [
            use(updater, 0.2, pid: 1, mem: 30 << 20), use(helper, 1, pid: 2, mem: 40 << 20), use(helper, 0, pid: 3, mem: 20 << 20),
            // Spotify itself isn't the agent's program: running it yourself doesn't count against the agent.
            use("/Applications/Spotify.app/Contents/MacOS/Spotify", 5, pid: 4, mem: 300 << 20),
        ]
        let ranked = StartupWeight.rank(agents, uses: uses)
        #expect(ranked.map(\.agent.label) == ["com.spotify.webhelper", "com.google.keystone.agent", "com.example.idle"])
        #expect(ranked[0].memoryBytes == 60 << 20)
        #expect(ranked[0].processes == 2)
        #expect(ranked[0].agent.name == "Spotify")
        #expect(ranked[2].processes == 0)
        #expect(ranked[2].agent.name == "idle-thing")
    }

    @Test func agentsAreReadFromTheirFolders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("macx-agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ plist: [String: Any]) throws {
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: dir.appendingPathComponent(name))
        }
        try write(
            "com.example.a.plist", ["Label": "com.example.a", "ProgramArguments": ["/opt/a/bin/a", "--daemon"], "RunAtLoad": true])
        try write(
            "com.example.b.plist",
            ["Label": "com.example.b", "Program": "/opt/b/b", "ProgramArguments": ["b"], "KeepAlive": ["SuccessfulExit": false]])
        try write("com.apple.c.plist", ["Label": "com.apple.c", "Program": "/usr/libexec/c", "RunAtLoad": true])
        try write("com.example.off.plist", ["Label": "com.example.off", "Program": "/opt/off", "Disabled": true, "RunAtLoad": true])
        // Only on a schedule, not at login.
        try write(
            "com.example.yearly.plist",
            ["Label": "com.example.yearly", "Program": "/opt/y", "StartCalendarInterval": ["Month": 10, "Day": 8]])
        try Data("not a plist".utf8).write(to: dir.appendingPathComponent("broken.plist"))
        try Data().write(to: dir.appendingPathComponent("notes.txt"))
        let found = StartupWeight.agents(in: [dir, dir.appendingPathComponent("missing")])
        #expect(found.map(\.label).sorted() == ["com.example.a", "com.example.b"])
        #expect(found.first { $0.label == "com.example.a" }?.program == "/opt/a/bin/a")
        #expect(found.first { $0.label == "com.example.b" }?.program == "/opt/b/b")
    }

    /// The shapes the Mac gives: AppleARMBacklight's IODisplayParameters, and an IOKit power source description.
    @Test func brightnessAndChargingAreReadFromWhatIOKitGives() {
        let params: [String: Any] = [
            "brightness": ["min": 0, "max": 65536, "value": 32768],
            "BrightnessMilliNits": ["min": 8233, "max": 2_166_927, "value": 168_864],
        ]
        #expect(SmallBoosts.brightness(fromDisplayParameters: params) == 0.5)
        #expect(SmallBoosts.brightness(fromDisplayParameters: ["brightness": ["min": 0, "max": 0, "value": 0]]) == nil)
        #expect(SmallBoosts.brightness(fromDisplayParameters: [:]) == nil)
        #expect(SmallBoosts.isCharging(powerSource: ["Is Charging": true, "Type": "InternalBattery"]))
        #expect(!SmallBoosts.isCharging(powerSource: ["Is Charging": false]))
        #expect(!SmallBoosts.isCharging(powerSource: [:]))
    }

    /// Agents that only run `open -a App`: `open` quits at once, so they're named and costed by the app they open.
    @Test func anAgentThatOpensAnAppCountsAsThatApp() {
        let ngenuity = StartupWeight.Agent(
            label: "com.example.autolaunch", program: "/usr/bin/open", plist: "/Users/v/Library/LaunchAgents/a.plist",
            arguments: ["/usr/bin/open", "-a", "/Users/v/Applications/NGENUITY.app", "--args", "-b"])
        let opal = StartupWeight.Agent(
            label: "com.example.launcher", program: "/usr/bin/open", plist: "/Users/v/Library/LaunchAgents/b.plist",
            arguments: ["/usr/bin/open", "-g", "-a", "Opal"])
        #expect(ngenuity.name == "NGENUITY")
        #expect(opal.name == "Opal")
        let uses = [
            use("/Users/v/Applications/NGENUITY.app/Contents/MacOS/NGENUITY", 1, pid: 1, mem: 90 << 20),
            use("/Users/v/Applications/NGENUITY.app/Contents/Frameworks/H.app/Contents/MacOS/H", 0, pid: 2, mem: 10 << 20),
            use("/Applications/Opal.app/Contents/MacOS/Opal", 0, pid: 3, mem: 50 << 20),
            use("/usr/bin/open", 0, pid: 4, mem: 1 << 20),
        ]
        let ranked = StartupWeight.rank([opal, ngenuity], uses: uses)
        #expect(ranked.map(\.agent.name) == ["NGENUITY", "Opal"])
        #expect(ranked[0].memoryBytes == 100 << 20)
        #expect(ranked[1].memoryBytes == 50 << 20)
    }

    /// Review fixes: an interpreter runs much else besides the agent, so its cost isn't claimed; a symlinked program
    /// is matched by where it really is.
    @Test func interpreterAgentsAreNotCostedAndSymlinksAreFollowed() {
        let script = StartupWeight.Agent(
            label: "com.example.sync", program: "/bin/bash", plist: "/p", arguments: ["/bin/bash", "/Users/v/bin/sync.sh"])
        #expect(!script.measurable)
        #expect(script.name == "sync.sh")
        let linked = StartupWeight.Agent(
            label: "homebrew.mxcl.postgresql", program: "/opt/homebrew/opt/postgresql/bin/postgres", plist: "/p",
            resolvedProgram: "/opt/homebrew/Cellar/postgresql/16.4/bin/postgres")
        let uses = [
            use("/bin/bash", 0, pid: 1, mem: 700 << 20),
            use("/opt/homebrew/Cellar/postgresql/16.4/bin/postgres", 1, pid: 2, mem: 80 << 20),
        ]
        let ranked = StartupWeight.rank([script, linked], uses: uses)
        #expect(ranked.map(\.agent.label) == ["homebrew.mxcl.postgresql", "com.example.sync"])
        #expect(ranked[0].memoryBytes == 80 << 20)
        #expect(ranked[1].memoryBytes == 0)
        #expect(!ranked[1].agent.measurable)
    }

    /// `open`'s other shapes: combined flags, a trailing slash, a name in other case, `-b`, and option values.
    @Test func openArgumentsAreReadLikeOpenReadsThem() {
        func agent(_ args: [String]) -> StartupWeight.Agent {
            StartupWeight.Agent(label: "com.example.x", program: "/usr/bin/open", plist: "/p", arguments: ["/usr/bin/open"] + args)
        }
        #expect(agent(["-ga", "/Applications/Foo.app/"]).opens == "/Applications/Foo.app")
        #expect(agent(["-g", "/Applications/Foo.app/", "--args", "x.app"]).opens == "/Applications/Foo.app")
        #expect(agent(["--env", "X=y.app", "/Applications/Foo.app"]).opens == "/Applications/Foo.app")
        let byName = agent(["-a", "spotify"])
        #expect(byName.owns("/Applications/Spotify.app/Contents/MacOS/Spotify"))
        #expect(agent(["-a", "/applications/foo.app"]).owns("/Applications/Foo.app/Contents/MacOS/Foo"))
        let byID = agent(["-b", "com.example.app"])
        #expect(byID.opens == nil)
        #expect(!byID.measurable)
        #expect(byID.name == "com.example.app")
    }

    /// One row per label (yours wins over the computer-wide copy); labels `macx tune` refuses get no switch.
    @Test func agentsAreListedOncePerLabelAndOnlySwitchableWhenTuneAcceptsThem() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("macx-agents-\(UUID().uuidString)")
        let system = home.appendingPathComponent("system")
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ dir: URL, _ name: String, _ plist: [String: Any]) throws {
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: dir.appendingPathComponent(name))
        }
        try write(home, "a.plist", ["Label": "com.example.same", "Program": "/opt/mine", "RunAtLoad": true])
        try write(system, "a.plist", ["Label": "com.example.same", "Program": "/opt/theirs", "RunAtLoad": true])
        try write(home, "b.plist", ["Label": "odd label", "Program": "/opt/odd", "RunAtLoad": true])
        // A program reached through a symlink is matched where it really is.
        let real = home.appendingPathComponent("real-tool")
        try Data().write(to: real)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("tool"), withDestinationURL: real)
        try write(home, "c.plist", ["Label": "com.example.linked", "Program": home.appendingPathComponent("tool").path, "RunAtLoad": true])
        let found = StartupWeight.agents(in: [home, system])
        #expect(found.filter { $0.label == "com.example.same" }.map(\.program) == ["/opt/mine"])
        #expect(found.first { $0.label == "odd label" }?.canTurnOff == false)
        #expect(found.first { $0.label == "com.example.same" }?.canTurnOff == true)
        let linked = found.first { $0.label == "com.example.linked" }
        #expect(linked?.resolvedProgram == real.resolvingSymlinksInPath().path)
    }

    /// Item 9: Low Power Mode left on while plugged in caps the chip for nothing; a worn battery is said plainly.
    @Test func batteryAwareNotes() {
        func kinds(_ f: SmallBoosts.Facts) -> Set<SmallBoosts.Kind> { Set(SmallBoosts.notes(f, uses: []).map(\.kind)) }
        var f = SmallBoosts.Facts(desktopWidgetsShown: false)
        f.lowPowerMode = true
        #expect(kinds(f) == [.lowPowerPluggedIn])
        f.onBattery = true
        #expect(kinds(f).isEmpty)
        f = SmallBoosts.Facts(desktopWidgetsShown: false)
        f.battery = SmallBoosts.BatteryHealth(fraction: 0.76, cycles: 412)
        let worn = SmallBoosts.notes(f, uses: []).first
        #expect(worn?.kind == .batteryWorn)
        #expect(worn?.title == "The battery holds about 76% of its original charge (412 cycles)")
        #expect(worn?.settings == .battery)
        f.battery = SmallBoosts.BatteryHealth(fraction: 0.83, cycles: 300)
        #expect(kinds(f).isEmpty)
    }

    /// AppleSmartBattery's raw maximum against its design capacity (Apple doesn't publish macOS's own formula).
    @Test func batteryHealthIsReadFromAppleSmartBattery() {
        let top: [String: Any] = ["AppleRawMaxCapacity": 3659, "DesignCapacity": 4563, "CycleCount": 412]
        let h = SmallBoosts.batteryHealth(fromSmartBattery: top)
        #expect(h?.cycles == 412)
        #expect(abs((h?.fraction ?? 0) - 3659.0 / 4563.0) < 0.0001)
        // Some versions keep the figures inside BatteryData.
        let nested: [String: Any] = ["BatteryData": ["FullChargeCapacity": 3659, "DesignCapacity": 4563]]
        #expect(SmallBoosts.batteryHealth(fromSmartBattery: nested)?.cycles == nil)
        #expect(SmallBoosts.batteryHealth(fromSmartBattery: nested) != nil)
        #expect(SmallBoosts.batteryHealth(fromSmartBattery: ["DesignCapacity": 0, "AppleRawMaxCapacity": 10]) == nil)
        #expect(SmallBoosts.batteryHealth(fromSmartBattery: [:]) == nil)
    }

    static let dump = """
        ========================
         Records for UID 501 : 1234
        ========================

         Items:

         #1:
                         Name: Opal
                         Type: login item (0x4)
                  Disposition: [enabled, allowed, notified] (0xb)
                          URL: file:///Applications/Opal.app/
            Bundle Identifier: com.withopal.opal

         #2:
                         Name: WireGuardLoginItemHelper
                         Type: login item (0x4)
                  Disposition: [disabled, allowed, notified] (0xa)
                          URL: Contents/Library/LoginItems/WireGuardLoginItemHelper.app

         #3:
                         Name: AnyDesk
                         Type: legacy daemon (0x10010)
                  Disposition: [enabled, disallowed, notified] (0x9)
                          URL: /Library/LaunchDaemons/com.philandro.anydesk.service.plist

        ========================
         Records for UID 502 : 5678
        ========================

         Items:

         #1:
                         Name: SomeoneElsesApp
                         Type: login item (0x4)
                  Disposition: [enabled, allowed, notified] (0xb)
                          URL: file:///Applications/Other.app/
        """

    /// Round 4 item 4: login items come from the watch's `sfltool dumpbtm` (root only), one user's at a time.
    @Test func loginItemsAreOneUsersAndCostedByTheirApp() throws {
        let mine = StartupWeight.loginItems(fromDump: Self.dump, uid: 501)
        #expect(mine.map(\.name) == ["Opal", "WireGuardLoginItemHelper"])
        #expect(mine[0].app == "/Applications/Opal.app")
        #expect(mine[0].enabled && !mine[1].enabled)
        #expect(StartupWeight.loginItems(fromDump: Self.dump, uid: 502).map(\.name) == ["SomeoneElsesApp"])
        let uses = [
            use("/Applications/Opal.app/Contents/MacOS/Opal", 1, pid: 1, mem: 120 << 20),
            use(
                "/Applications/AmneziaWG.app/Contents/Library/LoginItems/WireGuardLoginItemHelper.app/Contents/MacOS/WireGuardLoginItemHelper",
                0, pid: 2, mem: 8 << 20),
        ]
        let ranked = StartupWeight.rank(loginItems: mine, uses: uses)
        #expect(ranked.map(\.item.name) == ["Opal", "WireGuardLoginItemHelper"])
        #expect(ranked[0].memoryBytes == 120 << 20 && ranked[1].memoryBytes == 8 << 20)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macx-login-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try StartupWeight.save(loginItems: mine, to: file, owner: nil)
        #expect(StartupWeight.readLoginItems(from: file) == mine)
        #expect(StartupWeight.loginItemsPath(uid: 501).lastPathComponent == "login-items-501.json")
    }

    /// Review fixes: a login item *named* like a section header doesn't start a section, and an item listed twice
    /// shows once.
    @Test func theDumpsSectionHeadersAreRealHeadersAndDuplicatesGo() {
        let dump = """
            ========================
             Records for UID 501 : 1234
            ========================
             #1:
                             Name: Records for UID 99
                             Type: login item (0x4)
                      Disposition: [enabled, allowed, notified] (0xb)
                              URL: file:///Applications/Tricky.app/
             #2:
                             Name: Opal
                             Type: login item (0x4)
                      Disposition: [enabled, allowed, notified] (0xb)
                              URL: file:///Applications/Opal.app/
             #3:
                             Name: Opal
                             Type: login item (0x4)
                      Disposition: [enabled, allowed, notified] (0xb)
                              URL: file:///Applications/Opal.app/
            """
        #expect(StartupWeight.loginItems(fromDump: dump, uid: 501).map(\.name) == ["Records for UID 99", "Opal"])
    }
}
