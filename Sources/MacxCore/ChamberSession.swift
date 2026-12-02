import Foundation

/// One chamber run, the same for `macx chamber run` and the app's Check page: pin the file, check the malware feed,
/// build the image, run the VM and judge what it did. Blocks until the VM is done (seconds + 30 at most), so the app
/// calls it off the main thread.
public enum ChamberSession {
    public enum Problem: Error, Equatable, CustomStringConvertible {
        case notSetUp
        case unreadable
        case knownMalware(String)
        case cantRun(String)
        case vm(String)
        case didNotStart(seconds: Int)

        public var description: String {
            switch self {
            case .notSetUp: "The chamber isn't set up yet, or is out of date. Run: macx chamber setup"
            case .unreadable: "The file can't be read."
            case .knownMalware(let name): "Known malware (\(name)). It doesn't need the chamber: don't open it."
            case .cantRun(let why): why
            case .vm(let why): why
            case .didNotStart(let s): "The chamber didn't get as far as running the script (it stopped after \(s) s)."
            }
        }
    }

    /// Where a run is, for the app's status bar.
    public enum Stage: Sendable, Equatable {
        case preparing
        case building
        case booting
        case running(limit: Int)
        case judging
        /// `--follow`: fetching what the script asked for, on this Mac, read only.
        case fetching(count: Int)
        /// `--follow`: the next round, with what was fetched inside.
        case rerunning(round: Int)

        public var label: String {
            switch self {
            case .preparing: "Pinning the file and checking the malware list"
            case .building: "Building the throwaway VM"
            case .booting: "Starting the VM (no network)"
            case .running(let limit): "Running the script (\(limit) s at most)"
            case .judging: "Reading what it did"
            case .fetching(let n): "Fetching what it downloads (\(n) web address\(n == 1 ? "" : "es"), read only)"
            case .rerunning(let round): "Running it again with what it downloaded (round \(round) of \(ChamberAnswers.maxRounds))"
            }
        }
    }

    public struct Outcome: Sendable {
        public var sample: ChamberSample
        public var report: ChamberReport
        /// The last round's run (with `--follow`, the one with the most of its stages inside).
        public var run: ChamberVM.Run
        public var rounds: Int = 1
        /// What `--follow` fetched: each server that answered saw a request from this Mac.
        public var fetched: [ChamberFetch] = []
        /// For an installer package: the scripts that ran, those that couldn't, the payload stood in for.
        public var package: ChamberPackageSummary?
    }

    /// Whether the chamber can take this file at all: a script it has an interpreter for, or an installer package.
    public static func canRun(_ url: URL) -> Bool {
        if ChamberPackage.isPackage(url) { return true }
        guard let head = try? FileHandle(forReadingFrom: url).read(upToCount: 512) else { return false }
        return (try? ChamberImage.kind(of: head, name: url.lastPathComponent)) != nil
    }

    /// The interpreter's name ("zsh", "python3", "perl"), or nil when the chamber can't run it.
    static func interpreter(of url: URL) -> String? {
        guard let head = try? FileHandle(forReadingFrom: url).read(upToCount: 512),
            case .script(let path) = try? ChamberImage.kind(of: head, name: url.lastPathComponent)
        else { return nil }
        return (path as NSString).lastPathComponent
    }

    public static func isSetUp(store: ChamberStore = ChamberStore()) -> Bool {
        guard let manifest = try? ChamberManifest.bundled() else { return false }
        return store.isInstalled(for: manifest)
    }

    /// `follow`: fetch what the script asks for between rounds (`macx chamber run --follow`); nil never fetches.
    public static func run(
        _ url: URL, seconds: Int = 60, store: ChamberStore = ChamberStore(), feed: HashLookup? = HashFeed.loadCached(),
        follow: ChamberFollow? = nil, progress: @escaping @Sendable (Stage) -> Void = { _ in }
    ) throws -> Outcome {
        guard isSetUp(store: store) else { throw Problem.notSetUp }
        progress(.preparing)
        let sample: ChamberSample
        do { sample = try ChamberSample(pinning: url) } catch { throw Problem.unreadable }
        if let feed, let name = try? feed.lookup(sha256: sample.sha256) { throw Problem.knownMalware(name) }
        let package = try ChamberPackage.isPackage(url) ? Self.packagePlan(sample) : nil
        let judge = ChamberJudge(guestHome: URL(fileURLWithPath: ChamberImage.guestHome))
        let onFetch: (Int) -> Void = { progress(.fetching(count: $0)) }
        let result = try ChamberRounds.run(follow: follow, onFetch: onFetch) { answers, round in
            progress(round == 1 ? .building : .rerunning(round: round))
            let image: Data
            do {
                image = try ChamberImage.build(rootfs: store.rootfs, sample: sample, seconds: seconds, answers: answers, package: package)
            } catch let p as ChamberImage.Problem {
                throw Problem.cantRun(p.description)
            }
            let run = try boot(store: store, image: image, seconds: seconds, progress: progress)
            progress(.judging)
            let parsed = StraceLog.parse(run.console.trace)
            let requests = ChamberRequest.parse(run.console.requests)
            let report = judge.judge(
                events: parsed.events, samplePID: parsed.events.first?.process?.pid, skipped: parsed.skipped,
                truncated: !run.console.complete, requests: requests, sleeps: ChamberSleeps.parse(run.console.sleeps),
                answerTexts: answers.texts)
            return ChamberRound(report: report, requests: requests, output: run.console.output, seconds: run.seconds, run: run)
        }
        var report = result.report
        if report.verdict == .nothingSeen, ["python3", "perl"].contains(Self.interpreter(of: sample.url)) {
            report.summary += " Python's and Perl's own waits aren't skipped yet, so a long one can outlast the run."
        }
        guard let last = result.rounds.last?.run else { throw Problem.didNotStart(seconds: 0) }
        return Outcome(
            sample: sample, report: report, run: last, rounds: result.rounds.count, fetched: result.fetched, package: package?.summary)
    }

    /// Expands the pinned package on this Mac (read only) and plans its scripts' run.
    static func packagePlan(_ sample: ChamberSample) throws -> ChamberPackagePlan {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("macx-chamber-pkg-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let expanded = dir.appendingPathComponent("expanded")
        do {
            try ChamberPackage.expand(sample.url, into: expanded)
            try sample.verifyUnchanged()
        } catch {
            throw Problem.cantRun(
                "macOS's pkgutil couldn't open this package, so its install scripts can't run. The file checks still apply.")
        }
        let plan = ChamberPackage.plan(expanded: expanded, packageName: sample.url.lastPathComponent)
        guard !plan.scripts.isEmpty else {
            let why = plan.skipped.isEmpty ? "has no install scripts" : "has only install scripts that are Mac programs"
            throw Problem.cantRun(
                "This package \(why), so there's nothing the chamber can run. Its app and programs can't run here; the file checks still apply."
            )
        }
        return plan
    }

    /// One boot of the VM, until the agent powers off or the time limit passes.
    static func boot(store: ChamberStore, image: Data, seconds: Int, progress: @escaping @Sendable (Stage) -> Void) throws -> ChamberVM.Run
    {
        let run: ChamberVM.Run
        do {
            progress(.booting)
            run = try ChamberVM.run(
                kernel: store.kernel, initramfs: image, timeLimit: TimeInterval(seconds + 30),
                onReady: { progress(.running(limit: seconds)) })
        } catch let p as ChamberVM.Problem {
            throw Problem.vm(p.description)
        }
        guard run.console.ready else { throw Problem.didNotStart(seconds: Int(run.seconds)) }
        return run
    }
}
