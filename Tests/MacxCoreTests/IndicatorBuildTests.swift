import Foundation
import Testing

@testable import MacxCore

/// Runs the release script `scripts/release/make-indicators.py` offline on small fixture files and reads its output with
/// the same lookups the app uses, so the script and the app agree on how names, links and addresses are written.
/// Every name and address here is reserved for documentation (RFC 2606 / 5737).
@Suite("Bad-site list build script")
struct IndicatorBuildTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func build(_ tmp: TempDir, extra: [String] = []) throws -> (IndicatorFeed, String) {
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
                ] + extra))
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

    // MARK: abuse.ch URLhaus and ThreatFox (macOS entries only)

    /// ThreatFox's CSV export: the column names are in a comment, and fields are quoted with a space after each comma.
    static let threatFox = """
        ################################################################
        # ThreatFox IOCs: full data (CSV)                              #
        ################################################################
        #
        # "first_seen_utc", "ioc_id", "ioc_value", "ioc_type", "threat_type", "fk_malware", "malware_alias", "malware_printable", "last_seen_utc", "confidence_level", "reference", "tags", "anonymous", "reporter"
        "2026-11-20 10:00:00", "1", "stealer.example", "domain", "botnet_cc", "osx.amos", "None", "AMOS", "", "100", "None", "None", "0", "x"
        "2026-11-20 10:00:00", "2", "203.0.113.90:443", "ip:port", "botnet_cc", "osx.poseidon", "None", "Poseidon Stealer", "", "75", "None", "None", "0", "x"
        "2026-11-20 10:00:00", "3", "https://drop.example/get, now", "url", "payload_delivery", "js.clearfake", "None", "ClearFake", "", "90", "None", "ClickFix,macOS", "0", "x"
        "2026-11-20 10:00:00", "4", "windows-c2.example", "domain", "botnet_cc", "win.lumma", "None", "Lumma Stealer", "", "100", "None", "lumma,exe", "0", "x"
        "2026-11-20 10:00:00", "5", "unsure.example", "domain", "botnet_cc", "osx.amos", "None", "AMOS", "", "40", "None", "None", "0", "x"
        "2026-11-20 10:00:00", "6", "popular.example", "domain", "botnet_cc", "osx.amos", "None", "AMOS", "", "100", "None", "None", "0", "x"

        """

    static let urlhaus = """
        ################################################################
        # URLhaus Database Dump (CSV - recent additions (URLs) only)   #
        ################################################################
        #
        # id,dateadded,url,url_status,last_online,threat,tags,urlhaus_link,reporter
        "1","2026-11-20 10:00:00","http://203.0.113.91/update","online","","malware_download","AMOS,stealer","https://urlhaus.abuse.ch/url/1/","x"
        "2","2026-11-20 10:00:00","https://files.example/Setup.dmg","offline","","malware_download","None","https://urlhaus.abuse.ch/url/2/","x"
        "3","2026-11-20 10:00:00","https://files.example/a.exe","online","","malware_download","exe,Mozi","https://urlhaus.abuse.ch/url/3/","x"

        """

    struct Extras: Decodable {
        struct Source: Decodable { var name: String }
        var notice: String?
        var sources: [Source]
    }

    func abuse(_ tmp: TempDir, threatFox: String, urlhaus: String) throws -> (IndicatorFeed, String, Extras) {
        let fox = try tmp.file("full.csv", threatFox)
        let haus = try tmp.file("recent.csv", urlhaus)
        let (feed, log) = try build(tmp, extra: ["--threatfox", fox.path, "--urlhaus", haus.path])
        let data = try Data(contentsOf: tmp.url.appendingPathComponent("indicators-v1.json"))
        return (feed, log, try JSONDecoder().decode(Extras.self, from: data))
    }

    @Test func listsTheMacEntriesFromThreatFoxAndURLhaus() throws {
        let (feed, _, _) = try abuse(try TempDir(), threatFox: Self.threatFox, urlhaus: Self.urlhaus)
        let domain = try #require(feed.match(host: "stealer.example"))
        #expect(domain.label == .init(family: "AMOS", source: "abuse.ch ThreatFox", confidence: .tracker))
        #expect(feed.match(ip: "203.0.113.90")?.label.family == "Poseidon Stealer")  // the port is dropped
        #expect(feed.match(url: "https://drop.example/get,%20now") != nil)  // tagged macOS, with a comma in the link
        #expect(feed.match(url: "http://203.0.113.91/update")?.label.source == "abuse.ch URLhaus")
        #expect(feed.match(url: "https://files.example/Setup.dmg") != nil)  // a disk image is Mac malware
        // Not macOS, not confident enough, or a popular site.
        #expect(feed.match(host: "windows-c2.example") == nil)
        #expect(feed.match(host: "unsure.example") == nil)
        #expect(feed.match(host: "popular.example") == nil)
        #expect(feed.match(url: "https://files.example/a.exe") == nil)
    }

    /// The conditions abuse.ch's consent sets for the published file.
    @Test func labelsTheListAsAbuseChData() throws {
        let (_, _, extras) = try abuse(try TempDir(), threatFox: Self.threatFox, urlhaus: Self.urlhaus)
        let notice = try #require(extras.notice)
        for wanted in ["URLhaus", "ThreatFox", "non-commercial", "https://abuse.ch/terms-of-use/", "MIT", "general-purpose"] {
            #expect(notice.contains(wanted), "missing \(wanted): \(notice)")
        }
        #expect(extras.sources.map(\.name).contains("abuse.ch ThreatFox"))
        #expect(extras.sources.map(\.name).contains("abuse.ch URLhaus"))
    }

    @Test func readsTheZippedExport() throws {
        let tmp = try TempDir()
        let csv = try tmp.file("zip/full.csv", Self.threatFox)
        let zip = tmp.url.appendingPathComponent("full.csv.zip")
        let z = try #require(ProcessRunner.capture("/usr/bin/zip", ["-q", "-j", zip.path, csv.path]))
        #expect(z.status == 0, "\(z.stderr)")
        let (feed, _) = try build(tmp, extra: ["--threatfox", zip.path])
        #expect(feed.match(host: "stealer.example") != nil)
    }

    /// If abuse.ch changes the columns, the run says so instead of quietly listing nothing.
    @Test func saysWhenAnExportLooksDifferent() throws {
        let (feed, log, extras) = try abuse(try TempDir(), threatFox: "# nothing we know\n1,2,3\n", urlhaus: "<html>401</html>\n")
        #expect(log.contains("::warning::abuse.ch ThreatFox"))
        #expect(log.contains("::warning::abuse.ch URLhaus"))
        #expect(extras.notice == nil)
        #expect(feed.match(host: "amos-panel.example") != nil)  // the rest of the list is still built
    }
}
