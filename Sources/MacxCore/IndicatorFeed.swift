import Darwin
import Foundation

/// Known bad sites: domains, exact links and IP addresses from published reports and open lists, rebuilt at each release
/// (`scripts/release/make-indicators.py`) and trusted the same way as the hash feed (`SignedFeed`). Every lookup is local:
/// nothing about your links or connections leaves the Mac. Research: research/sharper-checks/RESEARCH.md.
///
/// File (schema 1): `labels` (family, source, confidence) and three maps from indicator to label index: `domains`
/// (matches the domain and every subdomain), `urls` (one exact link) and `ips`.
public struct IndicatorFeed: SignedFeed {
    /// Who listed it, which sets how much a hit counts.
    public enum Confidence: String, Codable, Sendable {
        /// From a published report on macOS malware, added by hand with its link.
        case curated
        /// From a reviewed threat tracker: abuse.ch Feodo Tracker, URLhaus or ThreatFox.
        case tracker
        /// From a community list (TweetFeed): useful, but noisier, so it never decides on its own.
        case community

        public var severity: Severity {
            switch self {
            case .curated: .critical
            case .tracker: .high
            case .community: .medium
            }
        }

        /// A kind a newer list knows and this macx doesn't counts as the weakest, rather than losing the whole list.
        public init(from decoder: Decoder) throws {
            self = Confidence(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .community
        }
    }

    public struct Label: Codable, Sendable, Equatable {
        public var family: String
        public var source: String
        public var confidence: Confidence

        public init(family: String, source: String, confidence: Confidence) {
            self.family = family
            self.source = source
            self.confidence = confidence
        }
    }

    public enum Kind: String, Sendable { case domain, url, ip }

    public struct Hit: Sendable, Equatable {
        /// The listed domain, link or address that matched.
        public var value: String
        public var kind: Kind
        public var label: Label
        public var severity: Severity { label.confidence.severity }
        /// For a finding's detail: what matched and who listed it.
        public var summary: String { "\(value): \(label.family), listed by \(label.source)" }
    }

    struct File: Codable {
        var schema: Int
        var generated: String
        var labels: [Label]
        var domains: [String: Int]
        var urls: [String: Int]
        var ips: [String: Int]
    }

    public static let cacheName = "indicators.json"
    public static let channelName = "indicators-channel.json"
    public static func entry(in channel: UpdateChannel) -> UpdateChannel.Feed? { channel.indicatorFeed }

    let labels: [Label]
    let domains: [String: Int]
    let urls: [String: Int]
    let ips: [String: Int]
    public var count: Int { domains.count + urls.count + ips.count }

    /// Entries are normalised the way lookups are; a label index that doesn't exist is refused.
    public init(labels: [Label], domains: [String: Int] = [:], urls: [String: Int] = [:], ips: [String: Int] = [:]) throws {
        try self.init(labels: labels, domains: domains, urls: urls, ips: ips, normalize: true)
    }

    /// `normalize: false` is for the published list, which the build script already writes in normal form: the zsh hook
    /// reads it on every Enter that has a link, so it's kept as it is (about half the load time).
    init(labels: [Label], domains: [String: Int], urls: [String: Int], ips: [String: Int], normalize: Bool) throws {
        let valid = labels.indices
        guard (Array(domains.values) + urls.values + ips.values).allSatisfy(valid.contains) else { throw UpdateError.badChannel }
        self.labels = labels
        guard normalize else {
            (self.domains, self.urls, self.ips) = (domains, urls, ips)
            return
        }
        self.domains = Dictionary(domains.compactMap { k, v in Self.normalHost(k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        self.urls = Dictionary(urls.compactMap { k, v in Self.normalURL(k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        self.ips = Dictionary(ips.compactMap { k, v in Self.normalIP(k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }

    public static func parse(_ data: Data) throws -> IndicatorFeed {
        let f = try JSONDecoder().decode(File.self, from: data)
        guard f.schema == 1 else { throw UpdateError.badChannel }
        return try IndicatorFeed(labels: f.labels, domains: f.domains, urls: f.urls, ips: f.ips, normalize: false)
    }

    // MARK: Lookups

    /// A host name or an IP address. A domain entry matches itself and every subdomain (`cdn.bad.example` hits `bad.example`).
    public func match(host: String) -> Hit? {
        if let ip = Self.normalIP(host) { return match(ip: ip) }
        guard let h = Self.normalHost(host) else { return nil }
        var labelsLeft = h.split(separator: ".")
        while labelsLeft.count >= 2 {
            let candidate = labelsLeft.joined(separator: ".")
            if let i = domains[candidate] { return Hit(value: candidate, kind: .domain, label: labels[i]) }
            labelsLeft.removeFirst()
        }
        return nil
    }

    /// A whole link: an exact listed link first, then its host. A `blob:` link is judged by the page that made it.
    public func match(url: String) -> Hit? {
        let inner = url.lowercased().hasPrefix("blob:") ? String(url.dropFirst(5)) : url
        if let u = Self.normalURL(inner), let i = urls[u] { return Hit(value: u, kind: .url, label: labels[i]) }
        // A link Foundation can't parse (a broken %-escape, say) still has a host to look up.
        guard let host = URLComponents(string: Self.encoded(inner))?.host ?? Self.hostByPattern(inner), !host.isEmpty else { return nil }
        return match(host: host)
    }

    static let hostPattern = try? NSRegularExpression(pattern: #"^[A-Za-z][A-Za-z0-9+.-]*://(?:[^/@?#]*@)?(\[[^\]]+\]|[^/:?#]+)"#)

    static func hostByPattern(_ link: String) -> String? {
        guard let re = hostPattern, let m = re.firstMatch(in: link, range: NSRange(link.startIndex..., in: link)),
            let r = Range(m.range(at: 1), in: link)
        else { return nil }
        return String(link[r])
    }

    /// Spaces, control and non-ASCII characters %-encoded (upper-case hex), the way the build script writes links.
    static func encoded(_ s: String) -> String {
        var allowed = CharacterSet(charactersIn: Unicode.Scalar(0x21)...Unicode.Scalar(0x7E))
        allowed.insert(charactersIn: "%")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    public func match(ip: String) -> Hit? {
        guard let a = Self.normalIP(ip), let i = ips[a] else { return nil }
        return Hit(value: a, kind: .ip, label: labels[i])
    }

    /// Every listed site linked anywhere in a piece of text (a script, a paste, a command), each once, worst first.
    public func hits(inText text: String) -> [Hit] {
        guard text.contains("://") else { return [] }
        var out: [Hit] = []
        for link in Self.links(in: text) {
            if let h = match(url: link), !out.contains(h) { out.append(h) }
        }
        return out.sorted { $0.severity > $1.severity }
    }

    static let linkPattern = try? NSRegularExpression(pattern: #"(?:https?|ftp)://[^\s"'<>(){}\[\]\\|^`]+"#, options: [.caseInsensitive])

    /// Links written out in text, without trailing punctuation.
    static func links(in text: String) -> [String] {
        guard let re = linkPattern else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range, in: text).map { String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?")) }
        }
    }

    // MARK: Normal forms (the build script writes the same)

    static func normalHost(_ s: String) -> String? {
        var h = s.trimmingCharacters(in: .whitespaces).lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty, !h.contains("/"), !h.contains(" ") else { return nil }
        return h
    }

    /// `scheme://host[:port]/path[?query]`: scheme and host lower-case, default ports and the fragment dropped.
    static func normalURL(_ s: String) -> String? {
        guard var c = URLComponents(string: encoded(s.trimmingCharacters(in: .whitespaces))), let scheme = c.scheme?.lowercased(),
            var host = c.host.flatMap(normalHost)
        else { return nil }
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }  // IPv6 keeps its brackets in a link
        if (scheme == "http" && c.port == 80) || (scheme == "https" && c.port == 443) { c.port = nil }
        let port = c.port.map { ":\($0)" } ?? ""
        let path = c.percentEncodedPath.isEmpty ? "/" : c.percentEncodedPath
        let query = c.percentEncodedQuery.flatMap { $0.isEmpty ? nil : "?\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)\(path)\(query)"
    }

    /// One spelling per address: IPv4 dotted, IPv6 compressed, an IPv4-mapped IPv6 address as plain IPv4.
    static func normalIP(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        var v4 = in_addr()
        if inet_pton(AF_INET, t, &v4) == 1 {
            return withUnsafePointer(to: &v4) { NetConnections.ntop(AF_INET, $0, Int(INET_ADDRSTRLEN)) }
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, t, &v6) == 1 else { return nil }
        let b = withUnsafeBytes(of: v6) { Array($0) }
        if b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 0xFF, b[11] == 0xFF {
            return "\(b[12]).\(b[13]).\(b[14]).\(b[15])"
        }
        return withUnsafePointer(to: &v6) { NetConnections.ntop(AF_INET6, $0, Int(INET6_ADDRSTRLEN)) }
    }
}

/// The bad-site list for a long-running watch (see `SignedFeedSource`).
public typealias IndicatorFeedSource = SignedFeedSource<IndicatorFeed>
