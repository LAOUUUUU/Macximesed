import ArgumentParser
import Darwin
import Foundation
import MacxCore

struct Watch: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Watch live for stealer behaviour (needs sudo and Full Disk Access for macx).",
        discussion: """
            Runs Apple's eslogger and checks every program start, launch-item write, quarantine removal and new
            background item as it happens: pasted download-and-run or hidden base64 commands, fake password
            prompts, dscl password checks, fake com.apple launch items and folders, unsigned programs starting from
            hidden or temporary folders. Alerts print here and are saved to ~/Library/Logs/Macximesed/watch.jsonl.

            It can't block anything before it runs (that needs Apple's restricted Endpoint Security entitlement),
            but --suspend freezes the process behind a critical alert straight away so you can decide.

            Run it as:  sudo macx watch
            eslogger needs Full Disk Access for the app responsible for it. The installed macx (scripts/install.sh)
            is its own responsible app, so grant it to ~/.local/bin/macx (macx privacy --open).
            """
    )

    @Flag(help: "Freeze (SIGSTOP) the process behind each critical alert.")
    var suspend = false

    @Option(help: "Lowest severity to show: info, low, medium, high, critical.")
    var minSeverity: String = "medium"

    @Option(help: "Check a saved eslogger JSON Lines file instead of watching live (no sudo needed).", completion: .file())
    var replay: String?

    @Flag(help: .hidden) var background = false

    @Flag(help: "Don't check finished downloads in ~/Downloads (they're checked, and dangerous ones quarantined, by default).")
    var noDownloads = false

    @Option(help: "Milliseconds between looks at the network connections of flagged processes (0 = off).")
    var netInterval: Int = 20

    @Option(help: "Write alerts to this JSON Lines file instead of ~/Library/Logs/Macximesed/watch.jsonl.", completion: .file())
    var log: String?

    func run() throws {
        // Line-buffer stdout so alerts reach a log file or pipe straight away, not when macx exits.
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let minimum = Severity.allCases.first(where: { String(describing: $0) == minSeverity.lowercased() }) else {
            throw UserError("Unknown severity \"\(minSeverity)\". Use info, low, medium, high or critical.")
        }
        let user = Self.invokingUser()
        // The hash feed cached in the real user's home (not root's, under sudo).
        // Only a feed the saved signed channel vouches for: the folder is the user's, and this may run as root. It's
        // looked at again every minute, so a newer feed is used without restarting the watch.
        let feedSource = HashFeedSource(file: user.home.appendingPathComponent("Library/Application Support/Macximesed/hashfeed.json"))
        let badSites = IndicatorFeedSource(
            file: user.home.appendingPathComponent("Library/Application Support/Macximesed/\(IndicatorFeed.cacheName)"))
        let rules = WatchRules(home: user.home, feedSource: feedSource, indicators: badSites)
        let log = AlertLog(
            home: user.home, uid: user.uid, gid: user.gid,
            file: self.log.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) })

        if let replay {
            guard let text = try? String(contentsOfFile: (replay as NSString).expandingTildeInPath, encoding: .utf8) else {
                throw UserError("Can't read \(replay).")
            }
            var count = 0
            var events = 0
            for line in text.split(separator: "\n") {
                guard let e = ESEvent.parse(String(line)) else { continue }
                events += 1
                for raw in rules.evaluate(e) {
                    let a =
                        QuarantineReview.needsReview(raw)
                        ? QuarantineReview.review(
                            raw, gatekeeper: SpctlAssessor().assess(raw.detail ?? "", kind: QuarantineReview.kind(for: raw.detail ?? "")))
                        : raw
                    guard a.severity >= minimum else { continue }
                    Self.printAlert(a)
                    count += 1
                }
            }
            print("\nReplayed \(events) events: \(count) alerts.")
            return
        }

        if let why = Requirements.liveWatch() { throw UserError(why) }
        guard geteuid() == 0 else {
            throw UserError("Live watching needs root. Run: sudo \(Responsibility.executablePath ?? "macx") watch")
        }

        let es = Process()
        es.executableURL = URL(fileURLWithPath: "/usr/bin/eslogger")
        let events = WatchRules.supportedEvents(listOutput: ProcessRunner.capture("/usr/bin/eslogger", ["--list-events"])?.stdout)
        es.arguments = events
        let out = Pipe()
        let err = Pipe()
        es.standardOutput = out
        es.standardError = err
        try es.run()

        // Stop eslogger with us on Ctrl-C or a kill.
        let child = es.processIdentifier
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            // Not .main: the main thread is blocked reading eslogger, so a main-queue handler would never run.
            let src = DispatchSource.makeSignalSource(signal: sig, queue: Self.signalQueue)
            src.setEventHandler {
                kill(child, SIGTERM)
                // Never leave AirDrop's radio off behind us.
                let marker = DaemonPlan.logDir.appendingPathComponent("awdl-down")
                if FileManager.default.fileExists(atPath: marker.path), GameNetwork.apply(.bringUp) {
                    try? FileManager.default.removeItem(at: marker)
                }
                // Nor Time Machine paused.
                let paused = DaemonPlan.logDir.appendingPathComponent("backups-paused")
                if FileManager.default.fileExists(atPath: paused.path), BackupPause.apply(.bringUp) {
                    try? FileManager.default.removeItem(at: paused)
                }
                print("\nStopped watching.")
                Darwin.exit(0)
            }
            src.resume()
            Self.keep.append(src)
        }

        let screenUser = background ? WatchUser.resolve() : nil
        let screen = ScreenNotifier(user: screenUser, honoursPause: background)
        // After an update swaps the binary, restart on the new version: exit non-zero and launchd starts it again
        // (KeepAlive SuccessfulExit = false). No sudo needed, and the watch is never left on old code.
        if background, let exe = Responsibility.executablePath.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath() }),
            let stamp = BinaryStamp(of: exe)
        {
            let timer = DispatchSource.makeTimerSource(queue: Self.signalQueue)
            timer.schedule(deadline: .now() + 30, repeating: 30)
            var ticks = 0
            // The minute-by-minute work runs here, not on the queue that also handles SIGTERM.
            let work = DispatchQueue(label: "dev.macximesed.watch.records", qos: .utility)
            let heat = HeatHistory.Recorder()
            let energy = EnergyLedger.Recorder()
            timer.setEventHandler {
                // Every 5 minutes, give memory freed after a burst of events back to macOS, so the watch stays small
                // while nothing is happening.
                ticks += 1
                if ticks % 10 == 0 { malloc_zone_pressure_relief(nil, 0) }
                // Its own CPU time and memory, for `macx daemon status` and the app (round 4 item 10).
                if ticks == 1 || ticks % 10 == 0 { work.async { try? SelfFootprint.current()?.write() } }
                // What heated the Mac in the last hour, a minute at a time (round 4 item 6).
                if ticks % 2 == 0 { work.async { heat.tick() } }
                // Energy per app, every 5 minutes (experimental, round 4 item 8; `macx top --energy`).
                if ticks % 10 == 5 { work.async { energy.tick() } }
                // The signed-in user's login items, for Starts at login (only root can list them; round 4 item 4).
                // On the records queue: sfltool can take up to 8 s, and this queue also handles SIGTERM.
                if ticks % 120 == 2, let user = WatchUser.resolve() {
                    work.async {
                        guard let dump = try? ProcessRunner(timeout: 8).run("/usr/bin/sfltool", ["dumpbtm"]) else { return }
                        try? StartupWeight.save(
                            loginItems: StartupWeight.loginItems(fromDump: dump, uid: user.uid),
                            to: StartupWeight.loginItemsPath(uid: user.uid), owner: (user.uid, user.gid))
                    }
                }
                guard stamp.changed() else { return }
                Log.info("watch", "binary changed after an update; restarting")
                print("macx was updated; restarting on the new version.")
                try? DaemonStatus(state: .starting, message: "Restarting on the updated macx.").write()
                kill(child, SIGTERM)
                Darwin.exit(75)
            }
            timer.resume()
            Self.keepTimer = timer

            // Game network: AWDL off while a game started with Play runs, if the user switched it on.
            let marker = DaemonPlan.logDir.appendingPathComponent("awdl-down")
            let net = DispatchSource.makeTimerSource(queue: Self.signalQueue)
            net.schedule(deadline: .now() + 5, repeating: 5)
            var backupTried = false  // one try per game, so a failure isn't retried (and logged) every 5 s
            net.setEventHandler {
                let hooks = GameHooks.load(from: GameHooks.file(home: user.home))
                let alive = GameSessionGuard.load(from: GameSessionGuard.file(home: user.home)).map { kill($0.pid, 0) == 0 } ?? false
                let tookDown = FileManager.default.fileExists(atPath: marker.path)
                // Pause backups while playing (only ones that were on; checked after, since it can fail silently).
                let paused = DaemonPlan.logDir.appendingPathComponent("backups-paused")
                let wePaused = FileManager.default.fileExists(atPath: paused.path)
                if !alive { backupTried = false }
                if hooks.pauseBackups == true || wePaused, !(backupTried && !wePaused) {
                    let b = BackupPause.decide(
                        enabled: hooks.pauseBackups == true, gameAlive: alive, weTookItDown: wePaused,
                        autoBackupOn: alive && !wePaused ? BackupPause.autoBackupOn() : false)
                    if b == .takeDown { backupTried = true }
                    if b == .takeDown, BackupPause.apply(.takeDown) {
                        FileManager.default.createFile(atPath: paused.path, contents: Data(), attributes: [.posixPermissions: 0o600])
                        Log.info("watch", "backups paused while a game runs")
                    } else if b == .bringUp, BackupPause.apply(.bringUp) {
                        try? FileManager.default.removeItem(at: paused)
                        Log.info("watch", "backups back on")
                    } else if b != .nothing {
                        Log.warning("watch", "couldn't \(b == .takeDown ? "pause" : "restart") Time Machine backups")
                    }
                }
                let step = GameNetwork.decide(enabled: hooks.gameNetwork, gameAlive: alive, weTookItDown: tookDown)
                guard step != .nothing, GameNetwork.apply(step) else { return }
                if step == .takeDown {
                    FileManager.default.createFile(atPath: marker.path, contents: Data(), attributes: [.posixPermissions: 0o600])
                    Log.info("watch", "game network: AWDL off while a game runs")
                } else {
                    try? FileManager.default.removeItem(at: marker)
                    Log.info("watch", "game network: AWDL back on")
                }
            }
            net.resume()
            Self.keepNetTimer = net
        }
        let notify: @Sendable (WatchAlert) -> Void = { screen.send($0) }
        let downloadsDir = user.home.appendingPathComponent("Downloads").path
        let downloads = DownloadChecker(
            home: user.home, owner: (user.uid, user.gid), feed: feedSource, indicators: badSites, minimum: minimum, log: log,
            notify: notify)
        if background {
            try? DaemonStatus(state: .starting, message: "Starting eslogger.").write()
            // macx crashes as root land in the computer's crash folder, which only admins can read. Leave short,
            // redacted summaries where the app and `macx report` can offer them; nothing is sent from here.
            let crashes = CrashReports.summaries(in: CrashReports.systemFolder, since: Date().addingTimeInterval(-7 * 86_400))
            if !crashes.isEmpty {
                Log.info("watch", "found \(crashes.count) macx crash report(s) from the last week")
                try? CrashQueue().add(crashes, role: "background watch (or macx run with sudo)")
            }
        }
        print("Watching (\(events.joined(separator: ", "))). Showing \(minSeverity) and above. Ctrl-C stops.")
        if suspend { print("Critical alerts freeze the process behind them.") }
        print("Alerts are also saved to \(log.file.path)\n")
        Log.info(
            "watch",
            "starting eslogger (background \(background), freeze \(suspend), downloads \(!noDownloads), showing \(minSeverity)+)")

        // Network: follow each process behind a high or critical alert, and what it starts, for 5 minutes.
        // A followed process talking to an address on the bad-site list gets its own, stronger alert.
        let lookUp: (String) -> IndicatorFeed.Hit? = { badSites.current?.match(ip: $0) }
        let net = NetFollower(intervalMS: netInterval, lookup: lookUp) { e in
            let a = e.alert
            log.append(a)
            if a.severity >= minimum { Self.printAlert(a) }
            notify(a)
        }

        // One alert at a time, whether it comes from the event loop or from a Gatekeeper review finishing later.
        let handleAlert = AlertHandler { a in
            Log.debug("watch", "alert \(a.rule) (\(a.severity.label)) by \(a.processPath ?? "?")")
            log.append(a)
            if a.severity >= .high, let pid = a.pid { net?.watch(pid: pid, reason: a.rule, path: a.processPath ?? "") }
            guard a.severity >= minimum else { return }
            Self.printAlert(a)
            if a.severity >= .high { notify(a) }
            // Critical: stop it first (if asked), then keep the evidence while the process is still there.
            if a.severity == .critical {
                var frozen: [Int] = []
                if suspend, screen.effects.freeze {
                    frozen = Self.freeze(a)
                    if !frozen.isEmpty { log.appendFreeze(alertRule: a.rule, pids: frozen) }
                }
                let recent =
                    (try? String(contentsOf: log.file, encoding: .utf8))?.split(separator: "\n").suffix(50).map(String.init) ?? []
                if let c = IncidentCapture.fromAlert(
                    a, frozen: frozen, home: user.home, uid: user.uid, gid: user.gid, timeline: recent)
                {
                    print("           Evidence kept: macx incident show \(c.id)")
                }
            }
        }
        // spctl takes up to a few seconds on a big app, so a removed quarantine flag is judged here, not in the loop.
        let reviews = DispatchQueue(label: "macx.watch.gatekeeper")

        let started = Date()
        let prefilter = WatchPrefilter(folders: rules.fileFolders + [downloadsDir])
        // Every line eslogger sends counts as a sign of life, even one the prefilter skips.
        var seen = 0
        // Until eslogger exits. Each chunk gets its own autorelease pool (see LineReader).
        LineReader.forEachLine(out.fileHandleForReading) { line in
            seen += 1
            if seen == 1 {
                Log.info("watch", "first event from eslogger: watching")
                if background { try? DaemonStatus(state: .watching, message: "Watching; alerts go to \(log.file.path).").write() }
            }
            guard prefilter.worthDecoding(line), let e = ESEvent.parse(line) else { return }
            Log.trace("watch", "event \(e.kind) pid \(e.process?.pid ?? 0)")
            if !noDownloads, let path = DownloadWatch.finishedDownload(e, downloads: downloadsDir) {
                downloads.check(URL(fileURLWithPath: path))
            }
            for a in rules.evaluate(e) {
                if QuarantineReview.needsReview(a) {
                    reviews.async {
                        let path = a.detail ?? ""
                        handleAlert(
                            QuarantineReview.review(a, gatekeeper: SpctlAssessor().assess(path, kind: QuarantineReview.kind(for: path)))
                        )
                    }
                } else {
                    handleAlert(a)
                }
            }
        }
        es.waitUntilExit()
        reviews.sync {}  // report any Gatekeeper review still running
        let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if seen == 0, Date().timeIntervalSince(started) < 10 {
            var hint = "eslogger stopped: \(message.isEmpty ? "exit \(es.terminationStatus)" : message)"
            if message.lowercased().contains("not permitted") || message.contains("TCC") || message.contains("Full Disk") {
                hint += "\nGive Full Disk Access to "
                let exe = Responsibility.executablePath ?? "macx"
                hint +=
                    Responsibility.isOwnResponsibleProcess
                    ? (UpdateInstaller.enclosingApp(of: URL(fileURLWithPath: exe))?.path ?? exe) : "your terminal app"
                hint += " (macx privacy --open), then try again."
                hint +=
                    "\nIf it's already on: macOS keeps the signature the app had when it was first added. Remove it (−) and add it again (+),"
                    + " or run: sudo tccutil reset SystemPolicyAllFiles dev.macximesed.macx, then add it again."
                    + "\nOn macOS 27.3 and later, give it full access, not specific folders: eslogger needs full Full Disk Access."
            }
            Log.error("watch", hint)
            if background {
                // Exit cleanly so launchd doesn't restart it every 30 s; the status file says why.
                print(hint)
                try? DaemonStatus(state: .refused, message: hint).write()
                if let screenUser {
                    AlertNotifier.notify(user: screenUser, title: "Macximesed can't watch", message: "Run: macx daemon status")
                }
                return
            }
            throw UserError(hint)
        }
        print("eslogger stopped (\(es.terminationStatus)).")
        Log.warning("watch", "eslogger stopped (\(es.terminationStatus)) after \(seen) events: \(message.prefix(300))")
        if background {
            try? DaemonStatus(state: .stopped, message: "eslogger stopped (\(es.terminationStatus)).").write()
            throw ExitCode(1)  // launchd restarts it
        }
    }

    nonisolated(unsafe) static var keep: [DispatchSourceSignal] = []
    nonisolated(unsafe) static var keepTimer: DispatchSourceTimer?
    nonisolated(unsafe) static var keepNetTimer: DispatchSourceTimer?
    static let signalQueue = DispatchQueue(label: "macx.watch.signals")

    static func printAlert(_ a: WatchAlert) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        print("[\(time)] \(a.severity.label.padding(toLength: 8, withPad: " ", startingAt: 0)) \(a.title)  [\(a.rule)]")
        if let p = a.processPath { print("           by \(p)\(a.pid.map { " (pid \($0))" } ?? "")") }
        if a.isSystemProgram { print("           (\(WatchAlert.systemProgramNote))") }
        if let d = a.detail { d.split(separator: "\n").forEach { print("           \($0)") } }
    }

    /// Stops the process and everything it started, top-down, and shows who started it.
    @discardableResult
    static func freeze(_ a: WatchAlert) -> [Int] {
        guard let pid = a.pid, pid > 1, pid != Int(getpid()) else { return [] }
        let before = ProcessTree.snapshot()
        let chain = ProcessTree.ancestry(of: pid, in: before).dropFirst().prefix(6)
        let frozen = ProcessTree.freeze(root: pid)
        guard !frozen.isEmpty else { return [] }
        let list = frozen.map(String.init).joined(separator: " ")
        print("           Froze \(frozen.count) process\(frozen.count == 1 ? "" : "es"): \(list)")
        if !chain.isEmpty {
            print(
                "           Started by: " + chain.map { "\(($0.path as NSString).lastPathComponent) (\($0.pid))" }.joined(separator: " ← "))
        }
        print("           Resume: sudo kill -CONT \(list)    End them: sudo kill -KILL \(list)")
        return frozen
    }

    /// The real user behind sudo, so ~/ paths and the log file are theirs, not root's.
    static func invokingUser() -> (home: URL, uid: uid_t, gid: gid_t) {
        if let u = WatchUser.resolve() { return (u.home, u.uid, u.gid) }
        if let name = ProcessInfo.processInfo.environment["SUDO_USER"], let pw = getpwnam(name), let dir = pw.pointee.pw_dir {
            return (URL(fileURLWithPath: String(cString: dir)), pw.pointee.pw_uid, pw.pointee.pw_gid)
        }
        return (FileManager.default.homeDirectoryForCurrentUser, getuid(), getgid())
    }
}

/// Notifications for the background watch, grouped by NotificationThrottle. Called from the eslogger loop
/// and the network queue, so it locks.
final class ScreenNotifier: @unchecked Sendable {
    let user: WatchUser?
    let lock = NSLock()
    var throttle = NotificationThrottle()
    /// `sudo macx daemon pause`: only the background watch honours it (a terminal watch is stopped with Ctrl-C).
    var gate: PauseGate?

    init(user: WatchUser?, honoursPause: Bool = false) {
        self.user = user
        gate = honoursPause ? PauseGate() : nil
    }

    /// While paused, alerts are still logged, but nothing pops up and nothing is frozen.
    var effects: PauseGate.Effects {
        lock.withLock { PauseGate.effects(paused: gate?.isPaused() ?? false) }
    }

    func send(_ a: WatchAlert) {
        guard let user, effects.notify else { return }
        // While the Mac app is open it shows alerts itself, under its own notification permission.
        guard !AppPresence.isAppRunning(userUID: user.uid) else { return }
        let message = lock.withLock { throttle.offer(a.title) }
        if let message { AlertNotifier.notify(user: user, title: "Macximesed: \(a.severity.label)", message: message) }
    }
}

/// Checks finished downloads one at a time on its own queue, so the eslogger loop never waits on a check.
final class DownloadChecker: @unchecked Sendable {
    let queue = DispatchQueue(label: "macx.downloads", qos: .utility)
    let home: URL
    let owner: (uid: uid_t, gid: gid_t)
    let feed: HashFeedSource
    let indicators: IndicatorFeedSource
    let minimum: Severity
    let log: AlertLog
    let notify: @Sendable (WatchAlert) -> Void

    init(
        home: URL, owner: (uid: uid_t, gid: gid_t), feed: HashFeedSource, indicators: IndicatorFeedSource, minimum: Severity,
        log: AlertLog, notify: @escaping @Sendable (WatchAlert) -> Void
    ) {
        self.home = home
        self.owner = owner
        self.feed = feed
        self.indicators = indicators
        self.minimum = minimum
        self.log = log
        self.notify = notify
    }

    func check(_ file: URL) {
        queue.async { [self] in
            DownloadWatch.waitUntilSettled(file)
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let checker = FileChecker(signatures: GuardedSignatureChecker(), lookup: feed.current, indicators: indicators.current)
            Log.debug("downloads", "finished download: \(file.path)")
            let report: FileReport
            do { report = try checker.check(file) } catch {
                Log.warning("downloads", "couldn't check \(file.lastPathComponent): \(error)")
                return
            }
            if DownloadWatch.isAllowed(report, home: home) {
                Log.info("downloads", "\(file.lastPathComponent) is on the allow list (restored before)")
                return
            }
            var alert = DownloadWatch.alert(for: report)
            Log.info("downloads", "\(file.lastPathComponent): \(report.verdict) [\(alert.rule)]")
            if alert.rule == "download-dangerous" {
                // Lao's choice: quarantine automatically, so it can't be opened by accident. Restorable.
                do {
                    let q = try DownloadWatch.quarantine(file, report: report, home: home, owner: owner)
                    Log.info("downloads", "quarantined \(file.lastPathComponent): case \(q.caseID), batch \(q.batchID)")
                    alert.title = "Dangerous download quarantined: \(file.lastPathComponent)"
                    alert.detail =
                        (alert.detail ?? "") + "\n  Case: macx incident show \(q.caseID)\n  Put it back: macx undo restore \(q.batchID)"
                } catch {
                    Log.error("downloads", "couldn't quarantine \(file.lastPathComponent): \(error)")
                }
            }
            log.append(alert)
            guard alert.severity >= minimum else { return }
            Watch.printAlert(alert)
            if alert.severity >= .high { notify(alert) }
        }
    }
}

/// Handles alerts one at a time: the eslogger loop and the Gatekeeper reviews both report through it.
final class AlertHandler: @unchecked Sendable {
    private let lock = NSLock()
    private let body: (WatchAlert) -> Void
    init(_ body: @escaping (WatchAlert) -> Void) { self.body = body }
    func callAsFunction(_ a: WatchAlert) {
        lock.lock()
        defer { lock.unlock() }
        body(a)
    }
}

/// Runs a NetTracker on its own queue, so the eslogger loop never waits on it.
final class NetFollower: @unchecked Sendable {
    let queue = DispatchQueue(label: "macx.net")
    var tracker: NetTracker
    let timer: DispatchSourceTimer

    init?(intervalMS: Int, lookup: @escaping (String) -> IndicatorFeed.Hit?, report: @escaping @Sendable (NetEvent) -> Void) {
        guard intervalMS > 0 else { return nil }
        tracker = NetTracker(lookup: lookup)
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(intervalMS), leeway: .milliseconds(10))
        timer.setEventHandler { [unowned self] in
            guard !self.tracker.watched.isEmpty else { return }
            for e in self.tracker.poll() { report(e) }
        }
        timer.resume()
    }

    func watch(pid: Int, reason: String, path: String) {
        queue.async { self.tracker.watch(pid: pid, reason: reason, path: path) }
    }
}

/// Alerts as JSON Lines in the user's Logs folder, owned by the user even when macx runs as root.
struct AlertLog {
    /// Millisecond timestamps, so delays can be measured.
    nonisolated(unsafe) static let timeFormat: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    let file: URL
    let uid: uid_t
    let gid: gid_t

    init(home: URL, uid: uid_t, gid: gid_t, file: URL? = nil) {
        self.file = file ?? home.appendingPathComponent("Library/Logs/Macximesed/watch.jsonl")
        self.uid = uid
        self.gid = gid
    }

    /// Records when a freeze happened and what it stopped (used to measure alert-to-stop time).
    func appendFreeze(alertRule: String, pids: [Int]) {
        write([
            "time": Self.timeFormat.string(from: Date()), "epoch": Date().timeIntervalSince1970,
            "rule": "frozen", "severity": "info", "title": "Froze after \(alertRule)", "detail": "", "pid": pids.first ?? -1,
            "process": "", "frozen": pids,
        ])
    }

    func append(_ a: WatchAlert) {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            chown(dir.path, uid, gid)
        }
        let record: [String: Any] = [
            "time": Self.timeFormat.string(from: Date()), "epoch": Date().timeIntervalSince1970,
            "rule": a.rule, "severity": String(describing: a.severity),
            "title": a.title, "detail": a.detail ?? "", "pid": a.pid ?? -1, "process": a.processPath ?? "",
            "systemProgram": a.isSystemProgram,
        ]
        write(record)
    }

    func write(_ record: [String: Any]) {
        let fm = FileManager.default
        guard var line = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        line.append(0x0A)
        if !fm.fileExists(atPath: file.path) {
            fm.createFile(atPath: file.path, contents: nil)
            chown(file.path, uid, gid)
        }
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        }
    }
}
