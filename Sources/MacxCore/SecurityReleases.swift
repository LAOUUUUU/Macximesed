import Foundation

/// The newest security release for each macOS version Apple still patches, so `macx scan` and the app can say when this
/// Mac is missing updates. Macximesed can't fix Apple's bugs; it can say they're there. The list is built in
/// (`data/security-releases.json` is the same list) and a newer one in the signed update channel replaces it.
public struct SecurityReleases: Codable, Sendable, Equatable {
    /// The day Apple released the newest entry, `YYYY-MM-DD`.
    public var date: String
    /// Major version ("15") to its newest security release ("15.8.4"). A version older than all of these gets no fixes.
    public var latest: [String: String]

    public init(date: String, latest: [String: String]) {
        self.date = date
        self.latest = latest
    }

    public static let builtIn = SecurityReleases(date: "2026-12-14", latest: ["15": "15.8.4", "26": "26.7.4", "27": "27.3"])

    /// The last update each dropped version got.
    static let finalReleases = [11: "11.7.11", 12: "12.7.6", 13: "13.7.8", 14: "14.8.9"]

    public enum Status: Equatable, Sendable {
        case current
        case behind(latest: String)
        case noLongerPatched
    }

    public func status(for os: OperatingSystemVersion) -> Status {
        if let newest = latest[String(os.majorVersion)] {
            return Self.isOlder(os, than: newest) ? .behind(latest: newest) : .current
        }
        guard let oldest = latest.keys.compactMap({ Int($0) }).min(), os.majorVersion < oldest else { return .current }
        return .noLongerPatched
    }

    public func warning(for os: OperatingSystemVersion) -> String? {
        // "System Settings" arrived with macOS 13.
        let where_ = os.majorVersion >= 13 ? "System Settings > General > Software Update" : "System Preferences > Software Update"
        let running = "\(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : "")
        switch status(for: os) {
        case .current:
            return nil
        case .behind(let newest):
            return "macOS \(running) is missing security updates. Install \(newest) in \(where_)."
        case .noLongerPatched:
            var text =
                "Apple's security updates of \(date) don't include macOS \(os.majorVersion), so their fixes are missing here. "
                + "Upgrade macOS if this Mac can."
            if let last = Self.finalReleases[os.majorVersion], Self.isOlder(os, than: last) {
                text += " Until then, install \(last), its last update, in \(where_)."
            }
            return text
        }
    }

    static func isOlder(_ os: OperatingSystemVersion, than release: String) -> Bool {
        let parts = release.split(separator: ".").map { Int($0) ?? 0 }
        let wanted = (0..<3).map { $0 < parts.count ? parts[$0] : 0 }
        return [os.majorVersion, os.minorVersion, os.patchVersion].lexicographicallyPrecedes(wanted)
    }

    /// The built-in list, or a newer one from a signed channel file saved next to the downloaded lists.
    public static func load(
        from folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/Macximesed"), verifier: ChannelVerifier = ChannelVerifier()
    ) -> SecurityReleases {
        var best = builtIn
        for name in [HashFeed.channelName, IndicatorFeed.channelName] {
            let file = folder.appendingPathComponent(name)
            guard let json = regularFileData(file, max: 1 << 20),
                let signature = regularFileData(file.appendingPathExtension("sig"), max: 4096),
                let listed = try? verifier.verify(json: json, signature: signature).securityReleases, listed.date > best.date
            else { continue }
            best = listed
        }
        return best
    }
}
