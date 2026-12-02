import Darwin
import Foundation

// Detonation chamber phase 2, `macx chamber run FILE --follow` (research/detonation-chamber/PHASE2.md): the host
// fetches what the script asked the fake internet for, the way `macx guard inspect` reads a pasted link (read
// only, no cookies, 5 MB at most per URL), and the next round runs with those answers inside the image. At most 3
// rounds and 10 URLs. Nothing fetched ever runs on the Mac, and nothing is fetched without --follow.

/// One URL `--follow` fetched (or refused to): the attacker's server saw a request from this Mac for each one that
/// was actually fetched.
public struct ChamberFetch: Sendable, Equatable {
    public var url: String
    /// Where the redirects ended, when somewhere else.
    public var finalURL: String?
    public var bytes: Int = 0
    public var sha256: String?
    /// The malware feed's name for it.
    public var knownMalware: String?
    /// `macx check`'s verdict for the fetched file, and its first findings.
    public var checkVerdict: Verdict?
    public var checkSummary: String?
    /// Why nothing came back (not fetched, an error, too big).
    public var error: String?

    public init(url: String) { self.url = url }

    /// Whether the request reached the server (a refused URL never left the Mac).
    public var contacted: Bool { error.map { !$0.hasPrefix(ChamberFollow.notFetched) } ?? true }
}

public struct ChamberFollow: Sendable {
    public static let notFetched = "not fetched"

    public var fetcher: ScriptFetching
    public var feed: HashLookup?
    /// `macx check` on each fetched file (in a private temp folder, not executable, deleted afterwards).
    public var check: @Sendable (URL) -> FileReport?
    /// The addresses a host name resolves to, to keep fetches off this Mac and its local network.
    public var resolve: @Sendable (String) -> [String]

    public init(
        fetcher: ScriptFetching = URLSessionFetcher(), feed: HashLookup? = HashFeed.loadCached(),
        check: @escaping @Sendable (URL) -> FileReport? = ChamberFollow.fileCheck,
        resolve: @escaping @Sendable (String) -> [String] = ChamberFollow.addresses
    ) {
        self.fetcher = fetcher
        self.feed = feed
        self.check = check
        self.resolve = resolve
    }

    public static let fileCheck: @Sendable (URL) -> FileReport? = { url in
        try? FileChecker(signatures: GuardedSignatureChecker(), lookup: nil).check(url)
    }

    /// Fetches each URL once and keeps what came back in `answers` (an empty answer for anything that failed or was
    /// refused, so it isn't asked for again).
    public func fetch(_ urls: [String], into answers: inout ChamberAnswers) -> [ChamberFetch] {
        var out: [ChamberFetch] = []
        for u in urls {
            var rec = ChamberFetch(url: u)
            let body = fetchOne(u, &rec)
            answers.add(url: u, body: body ?? Data())
            out.append(rec)
        }
        return out
    }

    func fetchOne(_ u: String, _ rec: inout ChamberFetch) -> Data? {
        guard let url = URL(string: u), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, !host.isEmpty
        else {
            rec.error = "\(Self.notFetched): not a web address"
            return nil
        }
        if Self.isPrivate(host: host) || resolve(host).contains(where: { Self.isPrivate(host: $0) }) {
            rec.error = "\(Self.notFetched): it points at this Mac or a private network"
            return nil
        }
        let result: FetchResult
        do {
            result = try fetcher.fetch(url)
        } catch {
            rec.error = "\(error)"
            return nil
        }
        if result.finalURL.absoluteString != u { rec.finalURL = result.finalURL.absoluteString }
        if let final = result.finalURL.host, Self.isPrivate(host: final) {
            rec.error = "redirected to this Mac or a private network; dropped"
            return nil
        }
        let data = result.data
        rec.bytes = data.count
        rec.sha256 = MacxCore.sha256(data)
        if let feed, let hash = rec.sha256, let name = try? feed.lookup(sha256: hash) { rec.knownMalware = name }
        if let report = checked(data, name: url.lastPathComponent) {
            rec.checkVerdict = report.verdict
            let top = report.findings.sorted { $0.severity > $1.severity }.prefix(3).map(\.title)
            rec.checkSummary = top.isEmpty ? nil : top.joined(separator: "; ")
        }
        return data
    }

    /// The file check on a private, non-executable copy.
    func checked(_ data: Data, name: String) -> FileReport? {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("macx-follow-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
            return nil
        }
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent(ChamberImage.safeName(name.isEmpty || name == "/" ? "download" : name))
        guard fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return nil }
        return check(file)
    }

    /// Verdict lines for what was fetched: known malware, or a file the file check calls dangerous.
    public static func alerts(for fetched: [ChamberFetch]) -> [WatchAlert] {
        fetched.flatMap { f -> [WatchAlert] in
            var out: [WatchAlert] = []
            if let name = f.knownMalware {
                out.append(
                    WatchAlert(
                        rule: "downloads-known-malware", severity: .critical, title: "Downloaded known malware (\(name))", detail: f.url,
                        pid: nil, processPath: nil))
            }
            if f.checkVerdict == .dangerous {
                out.append(
                    WatchAlert(
                        rule: "downloads-flagged-file", severity: .high, title: "Downloaded a file the file check rates dangerous",
                        detail: [f.url, f.checkSummary].compactMap { $0 }.joined(separator: ": "), pid: nil, processPath: nil))
            }
            return out
        }
    }

    // MARK: - This Mac and private networks

    /// localhost, `.local` and other local names, single-label names, and loopback, private, link-local, carrier
    /// NAT (Tailscale) and multicast addresses in any notation `inet_aton` takes (2130706433, 0x7f.1, 0177.0.0.1).
    public static func isPrivate(host raw: String) -> Bool {
        var host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".") { host.removeLast() }
        if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
        if host.isEmpty || host == "localhost" { return true }
        for suffix in [".localhost", ".local", ".internal", ".lan", ".home.arpa", ".intranet"] where host.hasSuffix(suffix) { return true }
        if host.contains(":") {
            var a = in6_addr()
            guard inet_pton(AF_INET6, host, &a) == 1 else { return true }
            let b = withUnsafeBytes(of: a) { Array($0) }
            if b[0..<15].allSatisfy({ $0 == 0 }) { return true }  // :: and ::1
            if b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) || b[0] == 0xFF { return true }
            if b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 0xFF, b[11] == 0xFF { return isPrivateV4(b[12], b[13], b[14], b[15]) }
            return false
        }
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 {
            let b = withUnsafeBytes(of: v4.s_addr) { Array($0) }  // network order
            return isPrivateV4(b[0], b[1], b[2], b[3])
        }
        return !host.contains(".")
    }

    static func isPrivateV4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Bool {
        a == 0 || a == 10 || a == 127 || a >= 224 || (a == 169 && b == 254) || (a == 172 && b & 0xF0 == 16) || (a == 192 && b == 168)
            || (a == 100 && b & 0xC0 == 64) || (a == 192 && b == 0 && c == 0) || (a == 198 && b & 0xFE == 18)
    }

    /// Every address a name resolves to (empty when it doesn't resolve; the fetch then fails on its own).
    public static let addresses: @Sendable (String) -> [String] = { host in
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let a = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(buf.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
            }
            p = a.pointee.ai_next
        }
        return out
    }
}

/// One run in the chamber, as the rounds see it.
public struct ChamberRound: Sendable {
    public var report: ChamberReport
    public var requests: [ChamberRequest]
    public var output: String
    public var seconds: Double
    public var run: ChamberVM.Run?

    public init(report: ChamberReport, requests: [ChamberRequest], output: String, seconds: Double, run: ChamberVM.Run? = nil) {
        self.report = report
        self.requests = requests
        self.output = output
        self.seconds = seconds
        self.run = run
    }
}

/// The rounds of a `--follow` run: run, fetch what it asked for, run again with the answers inside. Without
/// `--follow`, one round and nothing fetched.
public enum ChamberRounds {
    public struct Result: Sendable {
        public var rounds: [ChamberRound]
        public var fetched: [ChamberFetch]
        /// Every round's alerts, plus what the fetched files are known to be.
        public var report: ChamberReport
    }

    public static func run(
        follow: ChamberFollow?, onFetch: (Int) -> Void = { _ in }, once: (ChamberAnswers, Int) throws -> ChamberRound
    ) rethrows -> Result {
        var answers = ChamberAnswers()
        var rounds: [ChamberRound] = []
        var fetched: [ChamberFetch] = []
        for round in 1...ChamberAnswers.maxRounds {
            let r = try once(answers, round)
            rounds.append(r)
            guard let follow, round < ChamberAnswers.maxRounds else { break }
            let urls = answers.toFetch(from: r.requests)
            guard !urls.isEmpty else { break }
            onFetch(urls.count)
            let got = follow.fetch(urls, into: &answers)
            fetched += got
            // Nothing new came back: another round would see the same thing.
            guard got.contains(where: { $0.error == nil }) else { break }
        }
        let report = ChamberJudge.merge(rounds.map(\.report), extra: ChamberFollow.alerts(for: fetched))
        return Result(rounds: rounds, fetched: fetched, report: report)
    }
}

extension ChamberAnswers {
    /// Answers that are text, for the judge's `sh -c "$(curl …)"` check.
    public var texts: Set<String> {
        Set(bodies.values.compactMap { String(data: $0, encoding: .utf8) }.filter { !$0.isEmpty })
    }
}
