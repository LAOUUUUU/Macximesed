import Foundation

/// Known macOS malware by SHA-256, published on GitHub Pages next to the update channel. The signed
/// channel carries the feed's own SHA-256, so the feed is only accepted byte-for-byte as signed. Lookups
/// are local: no file or hash ever leaves the Mac. Caching and signature checks: `SignedFeed`.
public struct HashFeed: HashLookup, SignedFeed {
    public struct Entry: Codable, Sendable {
        public var sha256: String
        public var family: String
        public var source: String
    }

    struct File: Codable {
        var schema: Int
        var generated: String
        var entries: [Entry]
    }

    public static let cacheName = "hashfeed.json"
    public static let channelName = "hashfeed-channel.json"
    public static func entry(in channel: UpdateChannel) -> UpdateChannel.Feed? { channel.hashFeed }

    let byHash: [String: Entry]
    public var count: Int { byHash.count }

    public static func parse(_ data: Data) throws -> HashFeed {
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.schema == 1 else { throw UpdateError.badChannel }
        var map: [String: Entry] = [:]
        for e in file.entries {
            let h = e.sha256.lowercased()
            guard h.count == 64, h.allSatisfy({ $0.isHexDigit }) else { throw UpdateError.badChannel }
            map[h] = e
        }
        return HashFeed(byHash: map)
    }

    public func lookup(sha256: String) throws -> String? {
        byHash[sha256.lowercased()].map { "\($0.family) (\($0.source))" }
    }
}

/// The hash feed for a long-running watch (see `SignedFeedSource`).
public typealias HashFeedSource = SignedFeedSource<HashFeed>
