import Foundation
import Testing

@testable import MacxCore

/// Runs the release script `scripts/release/make-indicators.py` offline on small fixture files and reads its output with
/// the same lookups the app uses, so the script and the app agree on how names, links and addresses are written.
/// Every name and address here is reserved for documentation (RFC 2606 / 5737).
@Suite("Bad-site list build script")
struct IndicatorBuildTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func build(_ tmp: TempDir) throws -> (IndicatorFeed, String) {
        let curated = try tmp.file(
            "curated.tsv",
            """
            # value\ttype\tfamily\tsource
            amos-panel.example\tdomain\tAMOS\thttps://report.example/amos
            https://cdn.shared.example/drop/x.dmg\turl\tAMOS\thttps://report.example/amos
            203.0.113.50\tip\tAMOS\thttps://report.example/amos
            popular.example\tdomain\tAMOS\thttps://report.example/typo

            """)
        // TweetFeed: date, user, type, value, tags, tweet (no header).
        let tweets = try tmp.file(
            "tweetfeed.csv",
            """
            2026-11-20 10:00:00,someone,domain,clickfix-verify.example,#ClickFix #malware,https://x.example/1
            2026-11-20 10:00:00,someone,url,hxxps://payload[.]example/a.sh,#infostealer,https://x.example/2
            2026-11-20 10:00:00,someone,ip,198.51.100.23,#C2,https://x.example/3
            2026-11-20 10:00:00,someone,domain,just-phishing.example,#phishing,https://x.example/4
            2026-11-20 10:00:00,someone,domain,untagged.example,,https://x.example/5
            2026-11-20 10:00:00,someone,sha256,\(String(repeating: "a", count: 64)),#malware,https://x.example/6
            2026-01-02 10:00:00,someone,domain,too-old.example,#malware,https://x.example/7
            2026-11-20 10:00:00,someone,domain,user1.pages.example,#malware,https://x.example/8
            2026-11-20 10:00:00,someone,domain,pages.example,#malware,https://x.example/9
            2026-11-20 10:00:00,someone,domain,mail.popular.example,#malware,https://x.example/10
            2026-11-20 10:00:00,someone,ip,10.1.2.3,#C2,https://x.example/11
            2026-11-20 10:00:00,someone,url,https://popular.example/,#malware,https://x.example/12
            2026-11-20 10:00:00,someone,url,hXXps://upper[.]example/b.sh,#malware,https://x.example/13
            2026-11-20 10:00:00,someone,url,http://[2001:db8::7]/gate,#C2,https://x.example/14
            2026-11-20 10:00:00,someone,url,https://unicode.example/путь?q=1,#malware,https://x.example/15
            2026-11-20 10:00:00,someone,ip,192.0.2.77,#C2,https://x.example/16
            2026-11-20 10:00:00,someone,domain,www.pages.example,#malware,https://x.example/17

            """)
        let feodo = try tmp.file("feodo.json", #"[{"ip_address":"192.0.2.77","port":443,"malware":"QakBot"}]"#)
        let misp = tmp.url.appendingPathComponent("misp")
        try tmp.file("misp/tranco10k/list.json", #"{"name":"top","type":"hostname","list":["popular.example","pages.example"]}"#)
        let shared = try tmp.file("shared-hosts.txt", "# platforms where every subdomain is someone else's\npages.example\n")
        let out = tmp.url.appendingPathComponent("indicators-v1.json")
        let r = try #require(
            ProcessRunner.capture(
                "/usr/bin/python3",
                [
                    "-I", Self.root.appendingPathComponent("scripts/release/make-indicators.py").path, out.path, "--offline",
                    "--curated", curated.path, "--tweetfeed", tweets.path, "--feodo", feodo.path, "--misp-dir", misp.path,
                    "--shared-hosts", shared.path, "--today", "2026-12-01", "--allow-documentation-addresses",
                ]))
        #expect(r.status == 0, "\(r.stderr)")
        return (try IndicatorFeed.parse(try Data(contentsOf: out)), r.stdout + r.stderr)
    }

    @Test func keepsWhatShouldBeListed() throws {
        let tmp = try TempDir()
        let (feed, _) = try build(tmp)
        #expect(feed.match(host: "amos-panel.example")?.label.confidence == .curated)
        #expect(feed.match(url: "https://cdn.shared.example/drop/x.dmg")?.kind == .url)
        #expect(feed.match(ip: "203.0.113.50")?.severity == .critical)
        #expect(feed.match(host: "clickfix-verify.example")?.label.confidence == .community)
        #expect(feed.match(url: "https://payload.example/a.sh") != nil)  // refanged
        #expect(feed.match(ip: "198.51.100.23")?.severity == .medium)
        #expect(feed.match(ip: "192.0.2.77")?.label.confidence == .tracker)
        #expect(feed.match(host: "user1.pages.example") != nil)  // someone's own subdomain on a shared platform
        // The app and the script write links the same way.
        #expect(feed.match(url: "https://upper.example/b.sh")?.kind == .url)
        #expect(feed.match(url: "http://[2001:db8::7]/gate")?.kind == .url)
        #expect(feed.match(url: "https://unicode.example/путь?q=1")?.kind == .url)
        // Listed by both TweetFeed and Feodo Tracker: the stronger listing wins.
        #expect(feed.match(ip: "192.0.2.77")?.label.confidence == .tracker)
    }

    @Test func leavesOutWhatWouldCauseFalseAlarms() throws {
        let tmp = try TempDir()
        let (feed, log) = try build(tmp)
        #expect(feed.match(host: "popular.example") == nil)  // a popular site, even from a report
        #expect(feed.match(host: "mail.popular.example") == nil)
        #expect(feed.match(url: "https://popular.example/") == nil)  // the root of a popular site is the whole site
        #expect(feed.match(host: "pages.example") == nil)  // the whole shared platform
        #expect(feed.match(host: "other.pages.example") == nil)
        #expect(feed.match(host: "www.pages.example") == nil)  // the platform's own front door, not a customer's site
        #expect(feed.match(ip: "10.1.2.3") == nil)  // private address
        #expect(feed.match(host: "just-phishing.example") == nil)  // not a tag this list takes
        #expect(feed.match(host: "untagged.example") == nil)
        #expect(feed.match(host: "too-old.example") == nil)  // older than six months
        #expect(log.contains("left out"))
    }
}
