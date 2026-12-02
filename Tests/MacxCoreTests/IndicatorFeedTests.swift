import Foundation
import Testing

@testable import MacxCore

/// Reserved names only (RFC 2606 / 5737): no real site or address appears in these tests.
func indicatorFeedJSON(
    domains: [String: Int] = ["bad.example": 0, "community.example": 2], urls: [String: Int] = ["https://shared.example/x/payload.sh": 0],
    ips: [String: Int] = ["198.51.100.7": 1]
) -> Data {
    let file: [String: Any] = [
        "schema": 1, "generated": "2026-12-01T00:00:00Z",
        "labels": [
            ["family": "AMOS", "source": "https://report.example/amos", "confidence": "curated"],
            ["family": "botnet C2", "source": "abuse.ch SSL Blacklist", "confidence": "tracker"],
            ["family": "ClickFix", "source": "TweetFeed", "confidence": "community"],
        ],
        "domains": domains, "urls": urls, "ips": ips,
    ]
    return try! JSONSerialization.data(withJSONObject: file, options: [.sortedKeys])
}

@Suite("Indicator feed: matching")
struct IndicatorMatchTests {
    let feed = try! IndicatorFeed.parse(indicatorFeedJSON())

    @Test func countsEveryEntry() { #expect(feed.count == 4) }

    @Test func domainsMatchThemselvesAndTheirSubdomains() throws {
        #expect(feed.match(host: "bad.example")?.value == "bad.example")
        #expect(feed.match(host: "cdn.dl.BAD.example.")?.value == "bad.example")
        #expect(feed.match(host: "notbad.example") == nil)
        #expect(feed.match(host: "example") == nil)
        #expect(feed.match(host: "good.example") == nil)
    }

    @Test func linksMatchExactlyOrByHost() {
        #expect(feed.match(url: "https://shared.example/x/payload.sh")?.kind == .url)
        #expect(feed.match(url: "HTTPS://Shared.Example:443/x/payload.sh#top")?.kind == .url)
        #expect(feed.match(url: "https://shared.example/x/other.sh") == nil)
        #expect(feed.match(url: "https://a.bad.example/anything?q=1")?.kind == .domain)
        #expect(feed.match(url: "http://198.51.100.7:8080/gate")?.kind == .ip)
        #expect(feed.match(url: "blob:https://bad.example/1234")?.value == "bad.example")
        #expect(feed.match(url: "not a link") == nil)
    }

    @Test func addressesMatchInAnyNotation() {
        #expect(feed.match(ip: "198.51.100.7")?.value == "198.51.100.7")
        #expect(feed.match(ip: "::ffff:198.51.100.7")?.value == "198.51.100.7")
        #expect(feed.match(host: "[::ffff:198.51.100.7]") != nil)
        #expect(feed.match(ip: "198.51.100.8") == nil)
        #expect(feed.match(ip: "nonsense") == nil)
    }

    @Test func severityFollowsWhoListedIt() {
        #expect(feed.match(host: "bad.example")?.severity == .critical)
        #expect(feed.match(ip: "198.51.100.7")?.severity == .high)
        #expect(feed.match(host: "community.example")?.severity == .medium)
        #expect(feed.match(host: "bad.example")?.label.family == "AMOS")
    }

    @Test func refusesBrokenFeeds() {
        #expect(throws: (any Error).self) { try IndicatorFeed.parse(Data("{}".utf8)) }
        #expect(throws: (any Error).self) { try IndicatorFeed.parse(indicatorFeedJSON(domains: ["x.example": 9])) }
        let good = indicatorFeedJSON()
        #expect(throws: UpdateError.hashMismatch) { try IndicatorFeed.verified(good, expectedSHA256: String(repeating: "0", count: 64)) }
        #expect(throws: Never.self) { try IndicatorFeed.verified(good, expectedSHA256: sha256(good)) }
    }
}

@Suite("Indicator feed: signed cache for the root watch")
struct IndicatorSignedCacheTests {
    func save(_ feed: Data, sequence: Int, signer: TestSigner, in dir: URL) throws -> URL {
        var c = channel(sequence: sequence)
        c.indicatorFeed = .init(url: "https://x/feed/indicators-v1.json", sha256: sha256(feed), count: nil)
        let (json, sig) = try signer.sign(c)
        let file = dir.appendingPathComponent("indicators.json")
        try IndicatorFeed.store(feed, signedChannel: json, signature: sig, to: file)
        return file
    }

    @Test func acceptsOnlyTheFeedTheSignedChannelNames() throws {
        let tmp = try TempDir()
        let s = TestSigner()
        let v = ChannelVerifier(publicKeys: [s.publicKey])
        let file = try save(indicatorFeedJSON(), sequence: 3, signer: s, in: tmp.url)
        #expect(IndicatorFeed.loadSigned(from: file, verifier: v)?.feed.count == 4)
        try indicatorFeedJSON(domains: [:]).write(to: file)  // emptied by something running as the user
        #expect(IndicatorFeed.loadSigned(from: file, verifier: v) == nil)
    }

    @Test func aHashFeedChannelDoesNotVouchForIt() throws {
        let tmp = try TempDir()
        let s = TestSigner()
        let feed = indicatorFeedJSON()
        var c = channel(sequence: 3)
        c.hashFeed = .init(url: "https://x/feed/v1.json", sha256: sha256(feed), count: nil)
        let (json, sig) = try s.sign(c)
        let file = tmp.url.appendingPathComponent("indicators.json")
        try IndicatorFeed.store(feed, signedChannel: json, signature: sig, to: file)
        #expect(IndicatorFeed.loadSigned(from: file, verifier: ChannelVerifier(publicKeys: [s.publicKey])) == nil)
    }

    @Test func theWatchPicksUpANewerListAndNeverAnOlderOne() throws {
        let tmp = try TempDir()
        let s = TestSigner()
        let v = ChannelVerifier(publicKeys: [s.publicKey])
        let file = try save(indicatorFeedJSON(domains: [:]), sequence: 4, signer: s, in: tmp.url)
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let source = IndicatorFeedSource(file: file, verifier: v, interval: 60, clock: { now })
        #expect(source.current?.match(host: "bad.example") == nil)
        _ = try save(indicatorFeedJSON(), sequence: 5, signer: s, in: tmp.url)
        now += 61
        #expect(source.current?.match(host: "bad.example") != nil)
        _ = try save(indicatorFeedJSON(domains: [:]), sequence: 2, signer: s, in: tmp.url)
        now += 61
        #expect(source.current?.match(host: "bad.example") != nil)
    }

    @Test func olderChannelsWithoutTheListStillDecode() throws {
        let s = TestSigner()
        let (json, sig) = try s.sign(channel(sequence: 1))
        let c = try ChannelVerifier(publicKeys: [s.publicKey]).verify(json: json, signature: sig)
        #expect(c.indicatorFeed == nil)
    }
}
