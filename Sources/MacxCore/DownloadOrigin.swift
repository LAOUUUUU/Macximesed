import Foundation

/// Where a download came from, as the browser wrote it on the file: `com.apple.metadata:kMDItemWhereFroms`, a binary plist
/// of [the link that was downloaded, the page it came from]. Safari, Chrome and Firefox write it; private windows don't, so
/// no origin is never a finding. Only the file's own attribute is read, nothing of macOS's.
/// Research: research/sharper-checks/RESEARCH.md.
public struct DownloadOrigin: Sendable, Equatable {
    public static let attribute = "com.apple.metadata:kMDItemWhereFroms"

    /// The link that was downloaded.
    public var link: String?
    /// The page it was downloaded from, when the browser knew it.
    public var page: String?

    public init(link: String?, page: String?) {
        self.link = link
        self.page = page
    }

    public static func parse(_ data: Data) -> DownloadOrigin? {
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any] else { return nil }
        // Positions matter (link, then page), so an empty first entry stays empty rather than moving the page up.
        func entry(_ i: Int) -> String? {
            guard i < list.count, let s = (list[i] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
                return nil
            }
            return s
        }
        guard entry(0) != nil || entry(1) != nil else { return nil }
        return DownloadOrigin(link: entry(0), page: entry(1))
    }

    public static func read(_ path: String) -> DownloadOrigin? {
        let size = getxattr(path, attribute, nil, 0, 0, 0)
        guard size > 0, size < 1 << 20 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard getxattr(path, attribute, &buf, size, 0, 0) == size else { return nil }
        return parse(Data(buf))
    }

    public var linkHost: String? { link.flatMap(Self.host) }
    public var pageHost: String? { page.flatMap(Self.host) }
    /// What to show as "From": the page if known, else where the file itself came from.
    public var shownHost: String? { pageHost ?? linkHost }

    /// The host of a link, lower-cased, without a trailing dot. A `blob:` link names the page that made it.
    static func host(_ link: String) -> String? {
        let inner = link.lowercased().hasPrefix("blob:") ? String(link.dropFirst(5)) : link
        guard let h = URL(string: inner)?.host?.lowercased(), !h.isEmpty else { return nil }
        return h.hasSuffix(".") ? String(h.dropLast()) : h
    }

    static func scheme(_ link: String?) -> String? {
        link?.split(separator: ":", maxSplits: 1).first.map { $0.lowercased() }
    }

    /// Every rule this file can add, so tests and the app can tell origin findings apart.
    public static let rules: Set<String> = [
        "from-known-bad-site", "from-ip-address", "from-file-drop", "from-page-script", "link-type-mismatch", "from-plain-http",
    ]

    /// Paste sites and throwaway file hosts: where a stealer parks a payload for a day. Not Dropbox, Google Drive, MEGA or
    /// GitHub, which ordinary apps ship from all the time.
    static let fileDropHosts: Set<String> = [
        "pastebin.com", "paste.ee", "rentry.co", "rentry.org", "hastebin.com", "controlc.com", "justpaste.it", "dpaste.com",
        "dpaste.org", "paste.rs", "termbin.com", "ix.io", "sprunge.us", "privatebin.net", "0bin.net", "pastes.io",
        "transfer.sh", "file.io", "tmpfiles.org", "catbox.moe", "gofile.io", "bashupload.com", "temp.sh", "filebin.net", "oshi.at",
        "uguu.se", "pixeldrain.com", "0x0.st", "cdn.discordapp.com", "media.discordapp.net",
    ]

    static func isFileDrop(_ host: String) -> Bool {
        fileDropHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Findings about where the file came from. `runnable`: it's an app, installer, disk image, program or script, which is
    /// where these facts matter; for a document most are only worth a low note.
    func findings(runnable: Bool) -> [CheckFinding] {
        var out: [CheckFinding] = []
        func add(_ rule: String, _ severity: Severity, _ title: String, _ detail: String?) {
            out.append(CheckFinding(rule: rule, severity: severity, title: title, detail: detail))
        }
        let scheme = Self.scheme(link)
        if let ip = [linkHost, pageHost].compactMap({ $0 }).first(where: ScriptInspector.isIPAddress) {
            add("from-ip-address", .medium, "Downloaded from a bare IP address, not a website's name", ip)
        }
        if let h = linkHost, Self.isFileDrop(h) {
            add(
                "from-file-drop", runnable ? .medium : .low, "Downloaded from a paste site or a throwaway file host",
                link.map { String($0.prefix(300)) })
        }
        if scheme == "blob" || scheme == "data" {
            add(
                "from-page-script", runnable ? .medium : .low,
                "Made by the web page's own script rather than downloaded from a link", page ?? pageHost)
        }
        if runnable, let l = link, let ext = URL(string: l)?.pathExtension.lowercased(), FileExtensions.passive.contains(ext) {
            add("link-type-mismatch", .medium, "The link was for a .\(ext), but what was saved can run", String(l.prefix(300)))
        }
        if runnable, scheme == "http" {
            add("from-plain-http", .low, "Downloaded over plain http, so anyone on the network could have changed it", link)
        }
        return out
    }
}
