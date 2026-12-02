import Foundation

// Detonation chamber, phase 2 (research/detonation-chamber/PHASE2.md): the fake internet, skipped sleeps and the
// verdict rules that read what the stand-ins recorded. The guest still has no network device: the stand-ins write
// what a script asked for to ChamberImage.recordsDir (requests, sleeps), and the agent prints those after the trace.

/// One request a script made through a stand-in (`curl`, `wget`, `nscurl`). Read from the guest, so untrusted.
public struct ChamberRequest: Sendable, Equatable {
    public var tool: String
    public var method: String
    public var url: String
    /// Files it tried to send (`-d @file`, `-F x=@file`, `--data-binary @file`, `-T file`), as guest paths.
    public var uploads: [String]
    /// Where it saved the answer (`-o file`, `-O`, wget's default name), if anywhere; nil for the screen or a pipe.
    public var output: String?
    /// What the stand-in found in what it would send: "canary" (the password the fake dialog typed) and "bait"
    /// (the content of a bait file, also inside an uncompressed copy).
    public var carries: Set<String>

    public init(
        tool: String, method: String, url: String, uploads: [String] = [], output: String? = nil, carries: Set<String> = []
    ) {
        self.tool = tool
        self.method = method
        self.url = url
        self.uploads = uploads
        self.output = output
        self.carries = carries
    }

    public static let maxLines = 500

    /// The stand-ins' log: one request per line, tab-separated: tool, method, url, output ("-" for the screen),
    /// what the body carried (comma-separated), then the files it would send. Lines that don't fit are skipped, the
    /// URL must be http(s), and nothing with control characters is believed (it would be printed in a terminal).
    /// Repeats are one request, and a flood of plain requests can't push out the ones that send something.
    public static func parse(_ text: String) -> [ChamberRequest] {
        var seen: Set<Substring> = []
        let parsed = text.split(whereSeparator: \.isNewline).prefix(20_000).compactMap { line -> ChamberRequest? in
            guard seen.insert(line).inserted else { return nil }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 4, ["curl", "wget", "nscurl"].contains(f[0]), f[2].count <= 2048, !ChamberText.hasControls(f[2]),
                let u = URL(string: f[2]), ["http", "https"].contains(u.scheme?.lowercased() ?? "")
            else { return nil }
            let carries = f.count > 4 ? Set(f[4].split(separator: ",").map(String.init)).intersection(["canary", "bait"]) : []
            let output = f[3].isEmpty || f[3] == "-" || ChamberText.hasControls(f[3]) ? nil : String(f[3].prefix(1024))
            return ChamberRequest(
                tool: f[0], method: f[1].isEmpty ? "GET" : String(f[1].uppercased().prefix(16)), url: f[2],
                uploads: f.dropFirst(5).filter { !$0.isEmpty && !ChamberText.hasControls($0) }.map { String($0.prefix(1024)) },
                output: output, carries: carries)
        }
        guard parsed.count > maxLines else { return parsed }
        // Over the cap: every request that sends something stays, plain ones fill what's left, in the log's order.
        let sends = parsed.filter { !$0.uploads.isEmpty || !$0.carries.isEmpty }.count
        var plainLeft = max(0, maxLines - sends)
        var sendsLeft = maxLines
        return parsed.filter { r in
            if !r.uploads.isEmpty || !r.carries.isEmpty {
                sendsLeft -= 1
                return sendsLeft >= 0
            }
            plainLeft -= 1
            return plainLeft >= 0
        }
    }
}

/// Answers the host fetched for `--follow`, baked into the next round's image. In the guest they're numbered
/// files in `ChamberImage.answersDir` with an `index` of "number<TAB>url" lines, which the stand-ins read with
/// the shell alone.
public struct ChamberAnswers: Sendable, Equatable {
    public static let maxURLs = 10
    public static let maxBytesPerURL = 5_000_000
    public static let maxRounds = 3

    public private(set) var bodies: [String: Data] = [:]

    public init() {}

    /// The files for the guest: `index` and one numbered file per answer, in URL order.
    public func guestFiles() -> [(name: String, data: Data)] {
        let urls = bodies.keys.filter { !$0.contains("\t") && !$0.contains("\n") && !$0.contains("\r") }.sorted()
        guard !urls.isEmpty else { return [] }
        var index = ""
        var out: [(String, Data)] = []
        for (i, url) in urls.enumerated() {
            index += "\(i + 1)\t\(url)\n"
            out.append(("\(i + 1)", bodies[url] ?? Data()))
        }
        return [("index", Data(index.utf8))] + out
    }

    /// False when the limits are reached: the answer isn't kept.
    @discardableResult
    public mutating func add(url: String, body: Data) -> Bool {
        guard bodies[url] != nil || bodies.count < Self.maxURLs, body.count <= Self.maxBytesPerURL else { return false }
        bodies[url] = body
        return true
    }

    /// URLs from this round that still need fetching, in the order the script asked for them.
    public func toFetch(from requests: [ChamberRequest]) -> [String] {
        var seen = Set(bodies.keys)
        var out: [String] = []
        for r in requests where r.method == "GET" && !seen.contains(r.url) {
            seen.insert(r.url)
            out.append(r.url)
        }
        return Array(out.prefix(max(0, Self.maxURLs - bodies.count)))
    }
}

/// Reads stage 2 for `--follow`, on the host: like `macx guard inspect`, nothing it fetches is run there.
public protocol ChamberFetching: Sendable {
    func fetch(_ url: String) throws -> Data
}

/// What a sleep stand-in recorded: the seconds asked for, which it didn't wait.
public enum ChamberSleeps {
    public static let suspiciousTotal: Double = 60
    public static let maxCalls = 10_000

    /// One line per call, its arguments as `sleep` got them. Like busybox's and macOS's sleep, several numbers add up
    /// and `s`, `m`, `h` and `d` are units. A call with nothing readable is skipped.
    public static func parse(_ text: String) -> [Double] {
        text.split(whereSeparator: \.isNewline).prefix(maxCalls).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).compactMap { seconds(String($0)) }
            return parts.isEmpty ? nil : parts.reduce(0, +)
        }
    }

    static func seconds(_ word: String) -> Double? {
        let w = word.lowercased()
        if w == "inf" || w == "infinity" { return .infinity }
        let units: [Character: Double] = ["s": 1, "m": 60, "h": 3600, "d": 86400]
        var number = Substring(w)
        var unit: Double = 1
        if let last = w.last, let u = units[last] {
            number = w.dropLast()
            unit = u
        }
        guard number.count <= 20, let n = Double(number), n.isFinite, n >= 0 else { return nil }
        return n * unit
    }

    /// "45 s", "10 min", "3 h", "2 days", "forever".
    public static func describe(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds < 1e12 else { return "forever" }
        switch seconds {
        case ..<120: return "\(Int(seconds)) s"
        case ..<7200: return "\(Int(seconds / 60)) min"
        case ..<172_800: return "\(Int(seconds / 3600)) h"
        default: return "\(Int(seconds / 86400)) days"
        }
    }
}

extension ChamberJudge {
    /// Rules for what the fake internet and the sleep stand-in recorded.
    public func networkAndSleepRules(requests: [ChamberRequest], sleeps: [Double], canary: String = ChamberImage.canaryPassword)
        -> [WatchAlert]
    {
        var out: [WatchAlert] = []
        let home = guestHome.path
        for r in requests {
            let stolen = r.uploads.filter { path in
                let full = path.hasPrefix("/") ? path : home + "/Downloads/" + path
                return ChamberJudge.isBait(full, home: home)
            }
            if !stolen.isEmpty {
                out.append(
                    WatchAlert(
                        rule: "uploads-stolen-data", severity: .critical, title: "Tried to upload your passwords, cookies or wallet",
                        detail: "\(stolen.joined(separator: ", ")) to \(r.url)", pid: nil, processPath: r.tool))
            } else if r.carries.contains("bait") {
                let what = r.uploads.isEmpty ? "" : r.uploads.joined(separator: ", ") + " "
                out.append(
                    WatchAlert(
                        rule: "uploads-stolen-data", severity: .critical,
                        title: "Tried to upload a copy of your passwords, cookies or wallet",
                        detail: "\(what)to \(r.url)", pid: nil, processPath: r.tool))
            }
            if r.url.contains(canary) || r.carries.contains("canary") {
                out.append(
                    WatchAlert(
                        rule: "uploads-stolen-data", severity: .critical, title: "Tried to send the password it was given",
                        detail: r.url, pid: nil, processPath: r.tool))
            }
        }
        let waited = sleeps.reduce(0, +)
        if waited >= ChamberSleeps.suspiciousTotal {
            let wait = ChamberSleeps.describe(waited)
            out.append(
                WatchAlert(
                    rule: "waits-before-acting", severity: .medium,
                    title:
                        "Tried to wait \(wait == "forever" ? wait : wait + " in all") before acting (outwaiting a sandbox); the chamber skipped the wait",
                    detail: "\(sleeps.count) wait\(sleeps.count == 1 ? "" : "s")", pid: nil, processPath: nil))
        }
        return out
    }

    /// A bait file the chamber plants for stealers: keychain, browser data or wallet.
    static func isBait(_ path: String, home: String) -> Bool {
        path.hasPrefix(home + "/Library/Keychains/") || ChamberImage.bait.keys.contains { "/" + $0 == path }
    }
}

/// `downloads-next-stage`: something the script downloaded was then run. Three shapes, all in the sample's tree:
/// - a saved download started by path, or handed to an interpreter as its script;
/// - a download piped into an interpreter reading its code from standard input (`curl … | sh`): a download tool
///   and such an interpreter started by the same parent within 2 s of each other;
/// - `sh -c "$(curl …)"`: an interpreter's `-c` code is empty (nothing was answered) or is exactly an answer the
///   host fetched, started by the download's parent within 2 s.
struct NextStage {
    static let window: TimeInterval = 2
    static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ash", "ksh", "perl", "ruby", "node", "osascript"]

    var outputs: [String]
    var answers: Set<String>
    /// Download tools by parent: when and what.
    var downloads: [Int: [(Date, String)]] = [:]
    /// Interpreters fed by standard input or by an empty or answered `-c`, by parent.
    var fed: [Int: [(Date, String)]] = [:]
    var reported = false

    init(outputs: [String], answers: Set<String>) {
        self.outputs = outputs
        self.answers = Set(answers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    static func isInterpreter(_ tool: String) -> Bool {
        interpreters.contains(tool) || tool == "python" || tool.hasPrefix("python3")
    }

    mutating func see(_ e: ESEvent) -> WatchAlert? {
        guard !reported, e.kind == "exec", let t = e.target else { return nil }
        let tool = (t.path as NSString).lastPathComponent
        let when = e.time ?? .distantPast
        // A saved download run by path or as an interpreter's script.
        if let out = outputs.first(where: { Self.same($0, t.path) }) {
            return report("Saved \(out), then ran it", t)
        }
        if Self.isInterpreter(tool), case .file(let script) = Self.code(e.args), let out = outputs.first(where: { Self.same($0, script) }) {
            return report("Saved \(out), then ran it with \(tool)", t)
        }
        guard let parent = t.ppid else { return nil }
        if ["curl", "wget", "nscurl"].contains(tool) {
            let url = e.args.dropFirst().first { $0.contains("://") || $0.contains(".") && !$0.hasPrefix("-") } ?? tool
            downloads[parent, default: []].append((when, url))
            if let f = fed[parent]?.first(where: { abs($0.0.timeIntervalSince(when)) <= Self.window }) {
                return report("\(url) → \(f.1)", t)
            }
        } else if Self.isInterpreter(tool), let how = feeding(tool, e.args) {
            fed[parent, default: []].append((when, how))
            if let d = downloads[parent]?.first(where: { abs($0.0.timeIntervalSince(when)) <= Self.window }) {
                return report("\(d.1) → \(how)", t)
            }
        }
        return nil
    }

    mutating func report(_ detail: String, _ t: ESProcessInfo) -> WatchAlert {
        reported = true
        return WatchAlert(
            rule: "downloads-next-stage", severity: .high, title: "Downloaded code and ran it (its next stage)", detail: detail, pid: t.pid,
            processPath: t.path)
    }

    /// How an interpreter gets code a download could have given it: standard input, or a `-c` that is empty or an answer.
    func feeding(_ tool: String, _ args: [String]) -> String? {
        switch Self.code(args) {
        case .stdin: return "\(tool) reading it from the pipe"
        case .inline(let code):
            let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty || answers.contains(c) ? "\(tool) -c (the download's text)" : nil
        case .file, .none: return nil
        }
    }

    enum Code: Equatable {
        case stdin
        case file(String)
        case inline(String)
        /// No code at all: `--version`, `-v`, `--help`.
        case none
    }

    /// Where an interpreter takes its code from: standard input (`sh`, `sh -s`, `bash -`, `python3 -`, a shell with
    /// only flags such as `-x`), a script file, the command line (`-c`, `-e`; python's `-m` module counts as inline
    /// too), or nowhere (a version or help question).
    static func code(_ args: [String]) -> Code {
        let tool = ((args.first ?? "") as NSString).lastPathComponent
        let shell = ["sh", "bash", "zsh", "dash", "ash", "ksh"].contains(tool)
        var rest = args.dropFirst()[...]
        while let a = rest.first {
            rest = rest.dropFirst()
            switch a {
            case "-s", "-": return .stdin
            case "--": return rest.first.map { .file($0) } ?? .stdin
            case "-c", "-e", "-E", "-m": return .inline(rest.first ?? "")
            case "-o", "-O", "+o", "+O", "-W", "-X": rest = rest.dropFirst()  // options with a value
            case "--version", "--help", "-V", "-h", "-help": return .none
            case "-v" where !shell: return .none  // perl -v, node -v; a shell's -v is verbose
            default:
                if a.hasPrefix("--") && !shell { return .none }
                if !a.hasPrefix("-") && !a.hasPrefix("+") { return .file(a) }
            }
        }
        return .stdin
    }

    /// The same file: equal paths, or a relative path that ends the saved one.
    static func same(_ saved: String, _ path: String) -> Bool {
        if path.hasPrefix("/") { return path == saved }
        let rel = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        return !rel.isEmpty && saved.hasSuffix("/" + rel)
    }
}
