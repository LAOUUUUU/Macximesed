import ArgumentParser
import Darwin
import Foundation
import MacxCore

struct Chamber: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run a suspicious script in a throwaway virtual machine and see what it does (the detonation chamber).",
        discussion: """
            The light chamber is a tiny Linux VM (about 130 MB) with no network, no disk and nothing shared with this Mac. A shell, Python or Perl script, or an installer package's install scripts, runs there once, with Mac-only commands replaced by stand-ins, waits skipped, a fake internet that writes down every request, and bait files where a stealer looks (keychain, browser passwords, wallets). Everything it does is recorded and judged here. A bad result can quarantine the file into a restorable incident case. Mac apps and programs keep the regular file checks (macx check). A clean result means nothing was seen, not that the file is safe.
            """,
        subcommands: [Status.self, Setup.self, Run.self, Remove.self],
        defaultSubcommand: Status.self
    )

    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Is the chamber set up?")
        func run() throws {
            let store = ChamberStore()
            guard let manifest = try? ChamberManifest.bundled() else {
                print("The light chamber isn't available for this Mac's processor (\(ChamberManifest.hostArch)) yet.")
                return
            }
            if store.isInstalled(for: manifest) {
                print("Light chamber: ready (Alpine \(manifest.alpine), \(manifest.arch)), \(allocatedSize(of: store.root) / 1_000_000) MB")
                print("  \(store.root.path)")
                print("Run a script in it: macx chamber run FILE")
            } else if store.isOutdated(for: manifest) {
                let mb = manifest.files.reduce(0) { $0 + $1.bytes } / 1_000_000
                print("Light chamber: out of date (this macx pins newer files, with Python and Perl).")
                print("`macx chamber setup` downloads about \(mb) MB from Alpine Linux again.")
            } else {
                let mb = manifest.files.reduce(0) { $0 + $1.bytes } / 1_000_000
                print("Light chamber: not set up. `macx chamber setup` downloads about \(mb) MB from Alpine Linux.")
            }
        }
    }

    struct Setup: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Download, check and unpack the chamber (about 70 MB, once).")
        @Flag(name: .shortAndLong, help: "Don't ask before downloading.") var yes = false

        func run() throws {
            setvbuf(stdout, nil, _IOLBF, 0)
            if let why = Requirements.chamber() { throw UserError(why) }
            let manifest = try ChamberManifest.bundled()
            let mirror = ProcessInfo.processInfo.environment["MACX_CHAMBER_MIRROR"].map { URL(fileURLWithPath: $0) }
            let setup = ChamberSetup(
                manifest: manifest, downloader: mirror.map { LocalMirrorDownloader(folder: $0) } ?? URLSessionChamberDownloader())
            let plan = setup.plan()
            print("The light chamber needs \(plan.files.count) files from Alpine Linux \(manifest.alpine) (\(manifest.arch)):")
            for f in plan.files { print("  \(f.name) \(f.version)  \(String(format: "%.1f", Double(f.bytes) / 1e6)) MB") }
            print(
                "Download: \(String(format: "%.1f", Double(plan.downloadBytes) / 1e6)) MB from dl-cdn.alpinelinux.org. Every file is checked against its SHA-256 pinned in macx before it's used."
            )
            print("Stored in: \(setup.store.root.path) (about 130 MB after unpacking)")
            if let mirror { print("Reading the files from \(mirror.path) instead of downloading (MACX_CHAMBER_MIRROR).") }
            guard yes || askYes("Download and set it up?") else {
                print("Nothing downloaded.")
                return
            }
            do {
                try setup.run { print("  \($0)") }
            } catch let p as ChamberSetup.Problem {
                throw UserError(p.description)
            }
            print("Done. Try it: macx chamber run FILE")
        }
    }

    struct Run: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Run a script in the chamber and judge what it did.")
        @Argument(help: "The script or installer package (.pkg) to run.", completion: .file()) var file: String
        @Option(help: "Seconds the script may run (5-300).") var seconds: Int = 60
        @Flag(name: .shortAndLong, help: "Quarantine without asking when the verdict is DON'T OPEN THIS.") var yes = false
        @Flag(help: "Never quarantine, just report.") var noQuarantine = false
        @Flag(
            help:
                "Fetch what the script downloads (read only, on this Mac, like guard inspect) and run it again with that inside. The site sees your IP."
        )
        var follow = false

        func run() throws {
            setvbuf(stdout, nil, _IOLBF, 0)
            if let why = Requirements.chamber() { throw UserError(why) }
            guard (5...300).contains(seconds) else { throw UserError("--seconds must be between 5 and 300.") }
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
            if let pinned = try? ChamberSample(pinning: url) { print("\(url.lastPathComponent)  SHA-256 \(pinned.sha256)") }
            if ChamberSession.isSetUp() { print("Running it in the chamber (no network, \(seconds) s at most)...") }
            if follow {
                print(
                    "--follow: what it downloads is fetched on this Mac (read only, no cookies, like guard inspect) and run again in the chamber, \(ChamberAnswers.maxRounds) rounds and \(ChamberAnswers.maxURLs) web addresses at most. Those servers see a request from your IP."
                )
            }
            let outcome: ChamberSession.Outcome
            do {
                outcome = try ChamberSession.run(url, seconds: seconds, follow: follow ? ChamberFollow() : nil) { stage in
                    switch stage {
                    case .fetching, .rerunning: print("  \(stage.label)...")
                    default: break
                    }
                }
            } catch let p as ChamberSession.Problem {
                switch p {
                case .knownMalware:
                    print(p.description)
                    throw ExitCode(2)
                case .cantRun(let why): throw UserError(why + " Try: macx check \(file)")
                case .unreadable: throw UserError("Can't read \(file).")
                default: throw UserError(p.description)
                }
            }
            let (sample, report) = (outcome.sample, outcome.report)
            Self.show(outcome)
            if outcome.package != nil { Self.showFileCheck(url) }

            guard report.verdict != .nothingSeen, !noQuarantine else {
                if report.verdict == .dangerous { throw ExitCode(2) }
                return
            }
            if report.verdict == .dangerous,
                yes || askYes("Quarantine \(url.lastPathComponent)? It moves into a case folder and the undo folder, restorable.")
            {
                let (incident, batch) = try ChamberQuarantine().quarantine(sample, report: report)
                print("Quarantined. Case: macx incident show \(incident.id)    Undo: macx undo restore \(batch.id)")
            }
            if report.verdict == .dangerous { throw ExitCode(2) }
        }

        /// A package's script verdict sits next to the file check's verdict for the same file.
        static func showFileCheck(_ url: URL) {
            let checker = FileChecker(signatures: GuardedSignatureChecker(), lookup: HashFeed.loadCached())
            guard let r = try? checker.check(url) else { return }
            Swift.print("\nThe file check (macx check) on the package itself: \(r.verdict.rawValue)")
            for f in r.findings.sorted(by: { $0.severity > $1.severity }).prefix(5) {
                Swift.print("  \(f.severity.label.padding(toLength: 8, withPad: " ", startingAt: 0)) \(f.title)")
            }
        }

        static func show(_ o: ChamberSession.Outcome) {
            let (r, run) = (o.report, o.run)
            let rounds = o.rounds > 1 ? ", \(o.rounds) rounds" : ""
            Swift.print(
                "\nVerdict: \(r.verdict.label)  (\(String(format: "%.1f", run.seconds)) s\(rounds)\(run.stoppedByTimeLimit ? ", stopped at the time limit" : ""))"
            )
            // Details, output, URLs and names come from the guest: never let them drive the terminal.
            let p = ChamberText.printable
            for a in r.alerts {
                Swift.print("  \(a.severity.label.padding(toLength: 8, withPad: " ", startingAt: 0)) \(p(a.title))  [\(a.rule)]")
                if let d = a.detail, !d.isEmpty { Swift.print("           \(p(String(d.prefix(200))))") }
            }
            Swift.print("\n\(r.summary)")
            if let pkg = o.package {
                Swift.print("\nInstall scripts run the way Installer runs them (as root): \(p(pkg.scripts.joined(separator: ", "))).")
                for s in pkg.skipped { Swift.print("  Couldn't run \(p(s)).") }
                let files = pkg.payloadFiles == 1 ? "1 file was" : "\(pkg.payloadFiles) files were"
                Swift.print(
                    "The payload's \(files) in place as empty files: the apps and programs in a package can't run in the light chamber.")
            }
            if !o.fetched.isEmpty {
                Swift.print("\nFetched for --follow (each server that answered saw a request from your IP):")
                for f in o.fetched {
                    if let e = f.error {
                        Swift.print("  \(p(f.url))\n      \(p(e))")
                        continue
                    }
                    let size = f.bytes < 1000 ? "\(f.bytes) bytes" : "\(f.bytes / 1000) KB"
                    var facts = [size, "SHA-256 \(f.sha256?.prefix(16) ?? "")…"]
                    if let name = f.knownMalware { facts.append("known malware: \(name)") }
                    if let v = f.checkVerdict { facts.append("file check: \(v.rawValue)") }
                    Swift.print("  \(p(f.url))\(f.finalURL.map { " → \(p($0))" } ?? "")\n      \(p(facts.joined(separator: ", ")))")
                }
            }
            let out = run.console.output.split(separator: "\n").prefix(8)
            if !out.isEmpty {
                Swift.print("\nWhat it printed (first lines):")
                out.forEach { Swift.print("  | \(p(String($0.prefix(160))))") }
            }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete the chamber's files (setup can download them again).")
        @Flag(name: .shortAndLong, help: "Don't ask.") var yes = false
        func run() throws {
            let store = ChamberStore()
            guard FileManager.default.fileExists(atPath: store.root.path) else {
                print("Nothing to remove.")
                return
            }
            guard yes || askYes("Delete \(store.root.path)? This is a permanent delete of the chamber's downloaded files.") else { return }
            try FileManager.default.removeItem(at: store.root)
            print("Removed.")
        }
    }
}
