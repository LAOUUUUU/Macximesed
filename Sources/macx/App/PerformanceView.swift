import AppKit
import MacxCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Performance: what's using the Mac and whether it's throttling, Boost, the reversible tweaks, and games.
/// Every action runs the app's own `macx` (the same code as `macx top`, `boost`, `tune` and `games`).
struct PerformanceView: View {
    @ObservedObject var model: AppModel
    @State private var uses: [CPUUse] = []
    @State private var level = ThermalLevel.current
    @State private var pressure = ThermalPressure.current()
    @State private var memory = MemoryState.current()
    @State private var swapTrend = SwapTrend()
    @State private var allUses: [CPUUse] = []
    @State private var insights: [SlowdownAdvisor.Insight] = []
    @State private var quitting: SlowdownAdvisor.Insight?
    @State private var diskFree: Double?
    @State private var diskReadAt: Date?
    /// The background watch's heat history, read once a minute with the disk.
    @State private var lastHour: SlowdownAdvisor.Insight?
    @State private var facts: SmallBoosts.Facts?
    @State private var factsReadAt: Date?
    @State private var boosts: [SmallBoosts.Note] = []
    @State private var agents: [StartupWeight.Agent]?
    @State private var agentCosts: [StartupWeight.Cost] = []
    /// Listed by the background watch (nil: it hasn't, or isn't installed).
    @State private var loginItems: [StartupWeight.LoginItem]?
    @State private var loginCosts: [StartupWeight.LoginItemCost] = []
    /// Biggest first as of the first sample, then kept: rows don't move under the pointer every 2 s.
    @State private var agentOrder: [String]?
    @State private var byMemory = false
    @State private var boostOn = TweakLedger.load(at: Boost.defaultLedger) != nil
    @State private var applied = Set(Tune.applied())
    @State private var games: [GameEntry]?
    @State private var minecraft: [(instance: MinecraftInstance, notes: [String])] = []
    @State private var timeMachineSetUp = false
    @State private var busy: String?
    @State private var note: String?
    /// The last failed action of a row, shown under that row (in ink) instead of at the top of the page.
    @State private var failure: Failure?

    struct Failure: Equatable {
        var key: String
        var text: String
    }
    @State private var hooks = GameHooks.load()
    @State private var jitter: String?
    @State private var socdPermitted = SOCDController.permitted

    /// Macximesed's own bundle, so "Why it's slow" never offers to quit the app you're in.
    static let ownApp: String? = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL.path : nil

    /// Serious or critical: macOS is slowing the chip down to cool it.
    var hot: Bool { level == .serious || level == .critical }

    var headline: String {
        switch level {
        case .nominal: "Running cool."
        case .fair: "Warm."
        case .serious: "Throttling."
        case .critical: "Throttling hard."
        }
    }

    var sentence: String {
        let total = uses.reduce(0) { $0 + $1.cpuPercent }
        var s = "CPU \(Int(total))% across all cores (100% = one core)."
        if let p = pressure { s += " Heat: \(p.label)." }
        if hot { s += " macOS is slowing the chip down to cool it: less load or a cooler spot helps." }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { s += " Low Power Mode is on, which caps the CPU." }
        if let m = memory {
            s += " \(m.pressure.label)"
            s += m.swapUsedBytes > 0 ? ", \(formatMemory(m.swapUsedBytes)) swapped to disk." : "."
            if m.pressure != .normal { s += " Quitting the biggest memory users below will help more than Boost." }
        }
        return s
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(label: "Performance", headline: headline, sentence: sentence, headlineColor: hot ? Ink.signal : Ink.text) {
                if boostOn {
                    Button("Boost off") { boostOff() }.buttonStyle(PlainButtonStyle(kind: .primary)).disabled(busy != nil)
                } else {
                    Menu {
                        ForEach(Self.runningApps(), id: \.self) { name in
                            Button(name) { boostOn(name) }
                        }
                    } label: {
                        Text("Boost an app…")
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .disabled(busy != nil)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let note { Text(note).font(Fonts.sans(13)).foregroundStyle(Ink.text).padding(.top, 18).transition(.opacity) }
                    if !insights.isEmpty { whySlow.transition(.opacity) }
                    live.reveal(0)
                    if !boosts.isEmpty { smallBoosts.transition(.opacity) }
                    tune.reveal(1)
                    if !agentCosts.isEmpty || loginItems != nil { startsAtLogin.reveal(2) }
                    gamesSection.reveal(3)
                    whilePlaying.reveal(4)
                    gameTips.reveal(5)
                    RiskySection(model: model).reveal(6)
                }
                .padding(.horizontal, 48).padding(.bottom, 32)
            }
        }
        .background { quitDialog }
        .motion(value: note)
        .task { await sample() }
        .task { if games == nil { loadGames() } }
        .task { if agents == nil { await loadAgents() } }
    }

    // MARK: Live

    var live: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(
                "Busiest right now",
                info:
                    "CPU: real time on a core over the last 2 seconds (100% is one core), not Activity Monitor's percentage. Memory: each program's footprint, as Activity Monitor's Memory column."
            )
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    sortButton("CPU", on: !byMemory) { byMemory = false }
                    Text("·").foregroundStyle(Ink.grey)
                    sortButton("Memory", on: byMemory) { byMemory = true }
                }
                .font(Fonts.mono(11.5)).padding(.top, 30)
            }
            if uses.isEmpty && allUses.isEmpty {
                HairlineProgress().padding(.vertical, 14)
            }
            ForEach(Array((byMemory ? CPUUse.byMemory(allUses) : uses).prefix(8).enumerated()), id: \.element.pid) { i, u in
                HStack(spacing: 20) {
                    Text((u.path as NSString).lastPathComponent).font(Fonts.sans(13.5)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if getpriority(PRIO_DARWIN_PROCESS, id_t(u.pid)) == PRIO_DARWIN_BG {
                        Text("background").font(Fonts.mono(11)).foregroundStyle(Ink.grey)
                    }
                    Text(byMemory ? formatMemory(u.memoryBytes) : "\(Int(u.cpuPercent))%").font(Fonts.mono(12))
                        .frame(width: 84, alignment: .trailing)
                }
                .padding(.vertical, 8)
                .background(alignment: .bottom) { Hairline() }
                .reveal(i, rise: 3)
            }
        }
    }

    // MARK: Why it's slow

    var whySlow: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(
                "Why it's slow",
                info:
                    "Plain-words reasons from what's busy right now. Apple's own processes are recognised by their exact place in /System, and macx never stops them; it says what helps instead."
            )
            ForEach(insights) { i in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.title).font(Fonts.sans(13.5))
                        Text(i.advice).font(Fonts.sans(12)).foregroundStyle(Ink.grey).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if i.appPath != nil {
                        Button("Quit…") { quitting = i }.buttonStyle(PlainButtonStyle(kind: .secondary))
                    }
                    if let pane = i.settings { settingsButton(pane) }
                }
                .padding(.vertical, 9)
                .background(alignment: .bottom) { Hairline() }
            }
        }
    }

    // MARK: Small boosts

    var smallBoosts: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(
                "Small boosts",
                info:
                    "Things that cost a little heat or memory all the time. macx only reads them and opens the Settings pane; the choice is yours."
            )
            ForEach(boosts) { n in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.title).font(Fonts.sans(13.5))
                        Text(n.detail).font(Fonts.sans(12)).foregroundStyle(Ink.grey).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let pane = n.settings { settingsButton(pane) }
                }
                .padding(.vertical, 9)
                .background(alignment: .bottom) { Hairline() }
            }
        }
    }

    func settingsButton(_ pane: SettingsPane) -> some View {
        Button("Open \(pane.title)") { NSWorkspace.shared.open(pane.url) }.buttonStyle(PlainButtonStyle(kind: .secondary))
            .fixedSize()
    }

    // MARK: Starts at login

    var startsAtLogin: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(
                "Starts at login",
                info:
                    "Launch agents from other apps that start with your login. Biggest first when the page opened, by what each one's program was using. Off stops it starting from your next login (it keeps running until then), and On puts it back. Ones run by a script interpreter can't be told apart from other scripts, so they're not measured. Login items are listed by the background watch (only root can list them) and switched in Login Items settings. Computer-wide daemons are on the Startup items page."
            )
            ForEach(agentRows, id: \.agent.label) { c in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.agent.name).font(Fonts.sans(13.5)).lineLimit(1)
                        Text(c.agent.label).font(Fonts.mono(11)).foregroundStyle(Ink.grey).lineLimit(1).truncationMode(.middle)
                        failed("agent:" + c.agent.label)
                    }
                    Spacer()
                    Text(
                        !c.agent.measurable ? "not measured" : c.processes == 0 ? "not running" : "\(formatMemory(c.memoryBytes)) now"
                    )
                    .font(Fonts.mono(12)).foregroundStyle(Ink.grey)
                    if c.agent.canTurnOff {
                        TwoState(label: "\(c.agent.name) at login", isOn: !applied.contains("agent:" + c.agent.label)) { on in
                            setAgent(c.agent, startsAtLogin: on)
                        }
                        .disabled(busy != nil)
                    }
                }
                .padding(.vertical, 9)
                .background(alignment: .bottom) { Hairline() }
            }
            ForEach(loginCosts, id: \.item.id) { c in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.item.name).font(Fonts.sans(13.5)).lineLimit(1)
                        Text(c.item.enabled ? "login item" : "login item, switched off").font(Fonts.mono(11)).foregroundStyle(Ink.grey)
                    }
                    Spacer()
                    Text(c.processes == 0 ? "not running" : "\(formatMemory(c.memoryBytes)) now").font(Fonts.mono(12))
                        .foregroundStyle(Ink.grey)
                }
                .padding(.vertical, 9)
                .background(alignment: .bottom) { Hairline() }
            }
            if loginItems == nil {
                Text("Login items show here once the background watch has listed them (only root can).").font(Fonts.sans(12))
                    .foregroundStyle(Ink.grey).padding(.top, 10)
            }
            HStack(spacing: 10) {
                Button("All startup items") { model.section = .startup }.buttonStyle(PlainButtonStyle())
                if loginItems != nil {
                    Button("Login Items settings") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(PlainButtonStyle())
                }
                if agentCosts.count > agentRows.count {
                    Text("and \(agentCosts.count - agentRows.count) more launch agents").font(Fonts.sans(12)).foregroundStyle(Ink.grey)
                }
                Spacer()
            }
            .padding(.vertical, 10)
        }
    }

    /// The five biggest, plus any you turned off, so On is always within reach.
    var agentRows: [StartupWeight.Cost] {
        Array(agentCosts.prefix(5)) + agentCosts.dropFirst(5).filter { applied.contains("agent:" + $0.agent.label) }
    }

    /// Ranked at the next sample, so rows don't all read "not running" first.
    func loadAgents() async {
        agents = await Task.detached(priority: .utility) { StartupWeight.agents() }.value
        loginItems = StartupWeight.readLoginItems(from: StartupWeight.loginItemsPath(uid: getuid()))
    }

    /// On the page, not on the section: the section can leave when the app calms down while the dialog is open.
    var quitDialog: some View {
        Color.clear
            .confirmationDialog(
                "Quit \(quitting?.appPath.map(SlowdownAdvisor.name(of:)) ?? "")?",
                isPresented: Binding(get: { quitting != nil }, set: { if !$0 { quitting = nil } })
            ) {
                Button("Quit") {
                    if let path = quitting?.appPath {
                        switch FrontApp.quit(appAt: path) {
                        case .asked: break
                        case .refused: note = "\(SlowdownAdvisor.name(of: path)) didn't quit. Quit it from its own menu."
                        case .notRunning:
                            note = "\(SlowdownAdvisor.name(of: path)) isn't running as an app. Quit it from its own window or menu."
                        }
                    }
                    quitting = nil
                }
                Button("Cancel", role: .cancel) { quitting = nil }
            } message: {
                Text("An ordinary quit, so it can ask you to save first.")
            }
    }

    // MARK: Tune

    var tune: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Lighter macOS", info: "Each one stores the value it replaced; Off puts it back. Nothing here needs your password.")
            ForEach(Tune.catalog, id: \.id) { t in
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(Fonts.sans(13.5))
                        Text(t.why).font(Fonts.sans(12)).foregroundStyle(Ink.grey)
                        failed(t.id)
                    }
                    Spacer()
                    TwoState(label: t.title, isOn: applied.contains(t.id)) { on in setTweak(t.id, on: on) }
                        .disabled(busy != nil)
                }
                .padding(.vertical, 9)
                .background(alignment: .bottom) { Hairline() }
            }
        }
    }

    // MARK: Games

    var gamesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(
                "Games",
                info:
                    "Play turns Boost on, starts the game, records heat and load while you play, and turns Boost off when it quits. Game Mode turns on by itself when a supported game goes full screen."
            )
            if let games {
                if games.isEmpty {
                    Text("No games found yet.").font(Fonts.sans(13)).foregroundStyle(Ink.grey).padding(.top, 12)
                }
                ForEach(Array(games.enumerated()), id: \.element.url) { i, g in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name).font(Fonts.sans(13.5))
                            Text(g.advice).font(Fonts.sans(12)).foregroundStyle(Ink.grey).lineLimit(2)
                        }
                        Spacer()
                        if let id = g.bundleID {
                            HStack(spacing: 6) {
                                Text("SOCD").font(Fonts.mono(11)).foregroundStyle(Ink.grey)
                                TwoState(label: "SOCD for \(g.name)", isOn: hooks.socdApps.contains(id)) { on in
                                    save { h in
                                        h.socdApps.removeAll { $0 == id }
                                        if on { h.socdApps.append(id) }
                                    }
                                }
                            }
                        }
                        Button("Play") { play(g) }.buttonStyle(PlainButtonStyle()).disabled(busy != nil)
                    }
                    .padding(.vertical, 10)
                    .background(alignment: .bottom) { Hairline() }
                    .reveal(i, rise: 3)
                }
                HStack(spacing: 10) {
                    Button("Add a game…") { addGame() }.buttonStyle(PlainButtonStyle()).disabled(busy != nil)
                    failed("add-game")
                    Spacer()
                }
                .padding(.vertical, 10)
            } else {
                HairlineProgress().padding(.vertical, 14)
            }
        }
    }

    // MARK: While playing

    var whilePlaying: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(
                "While playing", info: "For games started with Play (here or macx games play). Everything is put back when the game quits.")
            row(
                "No mouse acceleration",
                "Your mouse moves the same distance however fast you move it. The trackpad is left as it is.",
                on: hooks.rawMouse
            ) { on in save { $0.rawMouse = on } }
            row(
                "Game network",
                "Turns off AirDrop's radio (AWDL), which stalls Wi-Fi for about 90 ms every second or two. AirDrop and AirPlay are off until the game quits. Needs the background watch.",
                on: hooks.gameNetwork
            ) { on in save { $0.gameNetwork = on } }
            if timeMachineSetUp {
                row(
                    "Pause backups",
                    "Stops a running Time Machine backup and pauses automatic ones until the game quits (only if they were on). Needs the background watch.",
                    on: hooks.pauseBackups == true
                ) { on in save { $0.pauseBackups = on } }
            }
            HStack(spacing: 10) {
                Button(busy == "jitter" ? "Measuring…" : "Measure Wi-Fi lag") { measureJitter() }.buttonStyle(PlainButtonStyle())
                    .disabled(busy != nil)
                if let jitter { Text(jitter).font(Fonts.mono(11.5)).foregroundStyle(Ink.grey).transition(.opacity) }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .background(alignment: .bottom) { Hairline() }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Do Not Disturb").font(Fonts.sans(13.5))
                    Text("Shortcuts to run when a game starts and ends (make them in the Shortcuts app with Set Focus).")
                        .font(Fonts.sans(12)).foregroundStyle(Ink.grey)
                }
                Spacer()
                TextField("Start shortcut", text: binding(\.focusStart)).textFieldStyle(.roundedBorder).frame(width: 150)
                TextField("End shortcut", text: binding(\.focusEnd)).textFieldStyle(.roundedBorder).frame(width: 150)
            }
            .padding(.vertical, 10)
            .background(alignment: .bottom) { Hairline() }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text("SOCD (snap tap)").font(Fonts.sans(13.5))
                    InfoButton(
                        text:
                            "Of A and D (or W and S) held together, the game only sees the one pressed last. Switch it on per game below. CS2 kicks players for it on official servers and ESL bans it, so only use it where it's allowed. Macximesed sees your key presses only while that game is in front, and keeps nothing.",
                        about: "SOCD"
                    )
                }
                if socdPermitted {
                    Text("Allowed. It's active only while a game you switched it on for is in front.").font(Fonts.sans(12)).foregroundStyle(
                        Ink.grey)
                } else {
                    HStack(spacing: 10) {
                        Text("Needs Input Monitoring and Accessibility for Macximesed.").font(Fonts.sans(12)).foregroundStyle(Ink.grey)
                        Button("Allow…") {
                            SOCDController.requestPermissions()
                            Task {
                                try? await Task.sleep(for: .seconds(3))
                                socdPermitted = SOCDController.permitted
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
            }
            // Full width, so its hairline runs to the edge like every other row's.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .background(alignment: .bottom) { Hairline() }
        }
    }

    func row(_ title: String, _ why: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Fonts.sans(13.5))
                Text(why).font(Fonts.sans(12)).foregroundStyle(Ink.grey).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            TwoState(label: title, isOn: on, set: set)
        }
        .padding(.vertical, 9)
        .background(alignment: .bottom) { Hairline() }
    }

    func save(_ change: (inout GameHooks) -> Void) {
        change(&hooks)
        try? hooks.save()
        SOCDController.shared.update()
    }

    func binding(_ key: WritableKeyPath<GameHooks, String?>) -> Binding<String> {
        Binding(get: { hooks[keyPath: key] ?? "" }, set: { v in save { $0[keyPath: key] = v.isEmpty ? nil : v } })
    }

    func measureJitter() {
        busy = "jitter"
        let job = model.begin("Measuring Wi-Fi lag", "30 pings to your router")
        Task.detached {
            let j = Jitter.measure()
            await MainActor.run {
                busy = nil
                let text = j.map { String(format: "average %.0f ms, worst %.0f ms, %.0f%% lost", $0.average, $0.worst, $0.lossPercent) }
                Motion.animate { jitter = text ?? "Couldn't reach your router." }
                model.end(job, "Wi-Fi lag: " + (text ?? "couldn't measure"))
            }
        }
    }

    func sortButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Motion.animate { action() }
        } label: {
            Text(title).foregroundStyle(on ? Ink.text : Ink.grey).underline(on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func header(_ title: String, info: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                SectionLabel(text: title)
                InfoButton(text: info, about: title)
                Spacer()
            }
            .padding(.top, 28).padding(.bottom, 6)
            Hairline(color: Ink.text)
        }
    }

    // MARK: Actions

    /// Every 2 s while the page is open: CPU time per process, and the thermal state.
    func sample() async {
        while !Task.isCancelled {
            let before = CPUSampler.snapshot()
            let started = Date()
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            let found = CPUSampler.uses(before: before, after: CPUSampler.snapshot(), interval: Date().timeIntervalSince(started))
            // Plain updates: animating the whole list every 2 s made SwiftUI re-measure the page each time.
            uses = found.filter { $0.cpuPercent >= 0.5 }
            level = .current
            pressure = ThermalPressure.current()
            memory = MemoryState.current()
            allUses = found
            // The free-space query takes about 5 ms on the main thread, and free space changes slowly: once a minute.
            if diskReadAt.map({ Date().timeIntervalSince($0) >= 60 }) ?? true {
                diskFree = DiskUsage.startupVolume().map { 1 - $0.usedFraction }
                diskReadAt = Date()
                let heat = HeatHistory.read()?.insight()
                if heat != lastHour { lastHour = heat }
                // The watch lists login items hourly; pick up a new list while the page is open.
                let items = StartupWeight.readLoginItems(from: StartupWeight.loginItemsPath(uid: getuid()))
                if items != loginItems { loginItems = items }
            }
            // No reading, no record: a 0 would make the next good one look like a jump.
            if let swap = memory?.swapUsedBytes { swapTrend.record(time: Date(), swapUsed: swap, uses: found) }
            var next = SlowdownAdvisor.explain(
                uses: found, front: FrontApp.shared.lastPath, ownApp: Self.ownApp, selfPID: getpid(), shown: Set(insights.map(\.id)),
                running: NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path },
                memory: memory, onBattery: PowerSource.onBattery, diskFreeFraction: diskFree)
            if let swap = swapTrend.insight() { next.append(swap) }
            if let lastHour { next.append(lastHour) }
            if next.map(\.id) != insights.map(\.id) { Motion.animate { insights = next } } else { insights = next }
            // A preference read and two IOKit lookups: every 10 s is plenty for brightness, charging and widgets.
            if factsReadAt.map({ Date().timeIntervalSince($0) >= 10 }) ?? true {
                facts = SmallBoosts.Facts.current(thermal: level)
                factsReadAt = Date()
            }
            if var facts {
                facts.thermal = level  // read every 2 s; the rest every 10 s
                let notes = SmallBoosts.notes(facts, uses: found, displayName: Self.displayName)
                if notes.map(\.id) != boosts.map(\.id) { Motion.animate { boosts = notes } } else { boosts = notes }
            }
            if let agents, !found.isEmpty {
                let ranked = StartupWeight.rank(agents, uses: found)
                let order = agentOrder ?? ranked.map(\.agent.label)
                agentOrder = order
                let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
                agentCosts = ranked.sorted { (place[$0.agent.label] ?? .max) < (place[$1.agent.label] ?? .max) }
            }
            if let loginItems, !found.isEmpty {
                let ranked = StartupWeight.rank(loginItems: loginItems, uses: found)
                // Same order as when the page opened, like the agents.
                let order = loginCosts.isEmpty ? ranked.map(\.item.id) : loginCosts.map(\.item.id)
                loginCosts = ranked.sorted { (order.firstIndex(of: $0.item.id) ?? .max) < (order.firstIndex(of: $1.item.id) ?? .max) }
            }
            // Only when it changed: writing the page's own state makes SwiftUI rebuild every section.
            let boosted = TweakLedger.load(at: Boost.defaultLedger) != nil
            if boosted != boostOn { boostOn = boosted }
        }
    }

    /// - key: the row the action belongs to; a failure shows under that row (else at the top of the page).
    func run(
        _ title: String, _ args: [String], key: String? = nil, then done: @escaping (Int32, String) -> Void = { _, _ in }
    ) {
        busy = title
        let job = model.begin(title)
        Task {
            let (code, out) = await AppModel.runMacx(args)
            busy = nil
            model.end(job, code == 0 ? title.replacingOccurrences(of: "…", with: "") + ": done" : title + ": didn't work")
            let message = out.split(separator: "\n").last.map(String.init) ?? "It didn't work."
            Motion.animate {
                if code != 0, let key {
                    failure = Failure(key: key, text: message)
                } else if code != 0 {
                    note = message
                } else if failure?.key == key {
                    failure = nil
                }
            }
            done(code, out)
        }
    }

    /// The failure of this row's last action, if it failed.
    @ViewBuilder func failed(_ key: String) -> some View {
        if let failure, failure.key == key {
            Text(failure.text).font(Fonts.sans(12)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
        }
    }

    /// `macx games add PATH` for an app you pick, then the list again.
    func addGame() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run("Adding \(url.deletingPathExtension().lastPathComponent)", ["games", "add", url.path], key: "add-game") { code, _ in
            if code == 0 { loadGames() }
        }
    }

    func boostOn(_ app: String) {
        run("Boosting \(app)", ["boost", "on", "--app", app]) { _, _ in
            boostOn = TweakLedger.load(at: Boost.defaultLedger) != nil
        }
    }

    func boostOff() {
        run("Turning Boost off", ["boost", "off"]) { _, _ in boostOn = TweakLedger.load(at: Boost.defaultLedger) != nil }
    }

    /// `macx tune apply agent:LABEL` (off from the next login) or `tune undo` (back on).
    func setAgent(_ a: StartupWeight.Agent, startsAtLogin: Bool) {
        let id = "agent:" + a.label
        run(
            startsAtLogin ? "Letting \(a.name) start at login" : "Stopping \(a.name) from starting at login",
            ["tune", startsAtLogin ? "undo" : "apply", id], key: id
        ) { _, _ in
            Motion.animate { applied = Set(Tune.applied()) }
        }
    }

    func setTweak(_ id: String, on: Bool) {
        run(on ? "Turning on \(id)" : "Putting back \(id)", ["tune", on ? "apply" : "undo", id], key: id) { _, _ in
            Motion.animate { applied = Set(Tune.applied()) }
        }
    }

    // MARK: Game tips

    var gameTips: some View {
        let hz = NSScreen.main?.maximumFramesPerSecond ?? 60
        return VStack(alignment: .leading, spacing: 0) {
            header(
                "Game tips",
                info:
                    "Advice only: macx reads your launchers' settings and mods folders and never changes them, and never touches a game's files or memory."
            )
            tip("Screen", GameAdvice.refreshNote(hz: hz))
            if GameAdvice.robloxInstalled { tip("Roblox", GameAdvice.roblox(hz: hz)) }
            ForEach(Array(minecraft.enumerated()), id: \.offset) { _, m in
                tip(
                    "Minecraft: \(m.instance.name)",
                    m.notes.isEmpty
                        ? "\(m.instance.launcher), \(m.instance.mods.count) mods. Set up well." : m.notes.joined(separator: "\n"))
            }
        }
    }

    func tip(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Fonts.sans(13.5)).lineLimit(1)
            Text(text).font(Fonts.sans(12)).foregroundStyle(Ink.grey).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
        .background(alignment: .bottom) { Hairline() }
    }

    func loadGames() {
        let job = model.begin("Finding games", "App Store category, Steam, CrossOver bottles, launchers")
        Task.detached(priority: .userInitiated) {
            let found = GameScanner.standard().scan()
            let tm = BackupPause.configured()
            let ram = MemoryState.current()?.physicalBytes ?? ProcessInfo.processInfo.physicalMemory
            let mc = MinecraftCheck.all().map { i in
                (
                    instance: i,
                    notes: MinecraftCheck.advice(i, physicalBytes: ram, javaArchs: i.javaPath.map(MinecraftCheck.archs(of:)) ?? [])
                )
            }
            await MainActor.run {
                Motion.animate(Motion.settle) {
                    games = found
                    minecraft = mc
                    timeMachineSetUp = tm
                }
                model.end(job, "\(found.count) games found")
            }
        }
    }

    /// `macx games play` waits for the game to quit, so it runs on its own; the status bar shows it until then.
    func play(_ g: GameEntry) {
        let job = model.begin("Playing \(g.name) with Boost", "heat and load are being recorded")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: AppModel.executable)
        p.arguments = ["games", "play", g.name]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in Task { @MainActor in model.end(job, "Finished playing \(g.name); Boost is off") } }
        do { try p.run() } catch { model.end(job, "Couldn't start \(g.name)") }
    }

    /// Finder's name for an app ("Find My" for FindMy.app), remembered: the widgets note asks every 2 s.
    static var displayNames: [String: String] = [:]
    static func displayName(_ app: String) -> String {
        if let n = displayNames[app] { return n }
        let n = (FileManager.default.displayName(atPath: app) as NSString).deletingPathExtension
        displayNames[app] = n
        return n
    }

    /// Apps you could boost: regular apps that are running, except this one.
    static func runningApps() -> [String] {
        let mine = Bundle.main.bundleIdentifier
        return Array(
            Set(
                NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != mine }
                    .compactMap(\.localizedName))
        ).sorted()
    }
}
