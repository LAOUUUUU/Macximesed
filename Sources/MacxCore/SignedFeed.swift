import Darwin
import Foundation

/// The bytes of a file that is a plain regular file no bigger than `max`, else nil. Lists and settings files live in folders
/// the user (or something running as them) can write, so a FIFO there would block a plain read forever and a huge file
/// would fill memory in the root watch. Symbolic links aren't followed.
func regularFileData(_ url: URL, max: Int) -> Data? {
    var st = stat()
    guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(max) else { return nil }
    return try? Data(contentsOf: url)
}

/// A list published on GitHub Pages next to the update channel (the malware hash feed, the bad-site list). The signed
/// channel carries the list's SHA-256, so the list is only accepted byte-for-byte as signed. Lookups are local.
public protocol SignedFeed: Sendable {
    /// The cached copy's name in `~/Library/Application Support/Macximesed`.
    static var cacheName: String { get }
    /// The name the signed channel that vouches for it is saved under, next to it.
    static var channelName: String { get }
    /// This list's entry in the signed channel.
    static func entry(in channel: UpdateChannel) -> UpdateChannel.Feed?
    static func parse(_ data: Data) throws -> Self
}

extension SignedFeed {
    public static var defaultFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Macximesed/\(cacheName)")
    }

    /// Only the exact bytes the signed channel names.
    public static func verified(_ data: Data, expectedSHA256: String) throws -> Self {
        guard MacxCore.sha256(data) == expectedSHA256.lowercased() else { throw UpdateError.hashMismatch }
        return try parse(data)
    }

    public static func store(_ data: Data, to file: URL = Self.defaultFile) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// Big enough for any list we publish; anything larger isn't one.
    static var maxBytes: Int { 32 << 20 }

    public static func loadCached(from file: URL = Self.defaultFile) -> Self? {
        regularFileData(file, max: maxBytes).flatMap { try? parse($0) }
    }

    /// The signed channel file saved next to the list, and its signature.
    static func channelFiles(for file: URL) -> (json: URL, sig: URL) {
        let json = file.deletingLastPathComponent().appendingPathComponent(channelName)
        return (json, json.appendingPathExtension("sig"))
    }

    /// Saves the list with the signed channel that vouches for it, so a reader that doesn't trust this folder (the root
    /// watch) can check both again. The channel goes first: a half-finished save never pairs a list with a channel that
    /// doesn't name it in a way that passes.
    public static func store(_ data: Data, signedChannel json: Data, signature: Data, to file: URL = Self.defaultFile) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let c = channelFiles(for: file)
        try json.write(to: c.json, options: .atomic)
        try signature.write(to: c.sig, options: .atomic)
        try data.write(to: file, options: .atomic)
    }

    /// The cached list, only if the saved channel's signature checks out with the release key and it names this exact
    /// list. The folder is the user's, so anything running as them could otherwise empty or replace it.
    public static func loadSigned(from file: URL = Self.defaultFile, verifier: ChannelVerifier = ChannelVerifier()) -> (
        feed: Self, sequence: Int
    )? {
        let c = channelFiles(for: file)
        guard let json = regularFileData(c.json, max: 1 << 20), let sig = regularFileData(c.sig, max: 4096),
            let channel = try? verifier.verify(json: json, signature: sig), let named = entry(in: channel),
            let data = regularFileData(file, max: maxBytes), let feed = try? verified(data, expectedSHA256: named.sha256)
        else { return nil }
        return (feed, channel.sequence)
    }

    /// Downloads the list when the signed channel names a different one than the cached copy, and keeps the signed
    /// channel next to it either way.
    @discardableResult
    public static func refresh(from signed: SignedChannel, file: URL = Self.defaultFile) throws -> Self? {
        guard let named = entry(in: signed.channel), let url = URL(string: named.url), url.scheme == "https" else {
            return loadCached(from: file)
        }
        if let cached = regularFileData(file, max: maxBytes), MacxCore.sha256(cached) == named.sha256.lowercased() {
            let parsed = try parse(cached)
            try store(cached, signedChannel: signed.json, signature: signed.signature, to: file)
            return parsed
        }
        let data = try UpdateClient.get(url, timeout: 20)
        let parsed = try verified(data, expectedSHA256: named.sha256)
        try store(data, signedChannel: signed.json, signature: signed.signature, to: file)
        return parsed
    }
}

/// A list for a long-running watch: re-read from the signed cache at most once an `interval`, when the files changed,
/// and never replaced by an older signed list (a replayed pair) or by one that doesn't check out.
public final class SignedFeedSource<Feed: SignedFeed>: @unchecked Sendable {
    let file: URL
    let verifier: ChannelVerifier
    let interval: TimeInterval
    let clock: () -> Date
    private let lock = NSLock()
    private var feed: Feed?
    private var sequence = Int.min
    private var lastLook: Date?
    private var lastStamp: String?

    public init(
        file: URL, verifier: ChannelVerifier = ChannelVerifier(), interval: TimeInterval = 60, clock: @escaping () -> Date = Date.init
    ) {
        self.file = file
        self.verifier = verifier
        self.interval = interval
        self.clock = clock
    }

    /// A fixed list, for `macx watch` started with one and for tests.
    public init(fixed: Feed?) {
        file = URL(fileURLWithPath: "/dev/null")
        verifier = ChannelVerifier(publicKeys: [])
        interval = .infinity
        clock = Date.init
        feed = fixed
        lastLook = .distantFuture
    }

    public var current: Feed? {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        if let last = lastLook, now.timeIntervalSince(last) < interval { return feed }
        lastLook = now
        let stamp = stampOfFiles()
        guard stamp != lastStamp else { return feed }
        lastStamp = stamp
        if let loaded = Feed.loadSigned(from: file, verifier: verifier), loaded.sequence >= sequence {
            feed = loaded.feed
            sequence = loaded.sequence
        }
        return feed
    }

    private func stampOfFiles() -> String {
        let c = Feed.channelFiles(for: file)
        return [file, c.json, c.sig].map { url in
            let a = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (a?[.size] as? NSNumber)?.intValue ?? -1
            let mtime = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(size)@\(mtime)"
        }.joined(separator: " ")
    }
}
