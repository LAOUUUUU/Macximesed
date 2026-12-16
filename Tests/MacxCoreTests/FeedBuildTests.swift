import Foundation
import Testing

@testable import MacxCore

/// Runs the release script `scripts/release/make-feed.py` without the network, rebuilding from a published feed
/// (what a channel run that isn't a release does).
@Suite("Hash feed build script")
struct FeedBuildTests {
    struct Notice: Decodable { var notice: String? }

    func rebuild(_ tmp: TempDir, published: String) throws -> Data {
        let old = try tmp.file("published.json", published)
        let out = tmp.url.appendingPathComponent("v1.json")
        let script = IndicatorBuildTests.root.appendingPathComponent("scripts/release/make-feed.py")
        let r = try #require(ProcessRunner.capture("/usr/bin/python3", ["-I", script.path, out.path, "--from", old.path]))
        #expect(r.status == 0, "\(r.stderr)")
        #expect(!r.stderr.contains("MalwareBazaar"), "a rebuild must not query abuse.ch: \(r.stderr)")
        return try Data(contentsOf: out)
    }

    /// abuse.ch's consent: the published file says whose data it is, that it's non-commercial, under their terms, and
    /// not under the project's MIT licence.
    @Test func labelsAbuseChData() throws {
        let hash = String(repeating: "a", count: 64)
        let entry = #"{"sha256":"\#(hash)","family":"AMOS","source":"MalwareBazaar (AMOS)"}"#
        let published = #"{"schema":1,"generated":"2026-12-02T00:00:00Z","entries":[\#(entry)]}"#
        let data = try rebuild(try TempDir(), published: published)
        let notice = try #require(try JSONDecoder().decode(Notice.self, from: data).notice)
        for wanted in ["abuse.ch", "non-commercial", "https://abuse.ch/terms-of-use/", "MIT", "general-purpose"] {
            #expect(notice.contains(wanted), "missing \(wanted): \(notice)")
        }
        // macx reads the labelled file, and the published hashes are kept without asking abuse.ch again.
        #expect(try HashFeed.parse(data).lookup(sha256: hash) == "AMOS (MalwareBazaar (AMOS))")
    }

    @Test func aFeedWithoutAbuseChDataSaysNothingAboutIt() throws {
        let data = try rebuild(try TempDir(), published: #"{"schema":1,"generated":"2026-12-02T00:00:00Z","entries":[]}"#)
        #expect(try JSONDecoder().decode(Notice.self, from: data).notice == nil)
    }
}
