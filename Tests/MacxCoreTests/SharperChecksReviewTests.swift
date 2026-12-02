import Foundation
import Testing

@testable import MacxCore

/// Regressions from the review of the sharper checks (2026-12-02): each test is a concrete input that went wrong.
@Suite("Sharper checks: review fixes")
struct SharperChecksReviewTests {
    let tmp: TempDir
    init() throws { tmp = try TempDir() }

    func rules(_ name: String) -> [String: Severity] {
        Dictionary(NameCheck.findings(name).map { ($0.rule, $0.severity) }, uniquingKeysWith: { a, _ in a })
    }
    func check(_ f: URL) throws -> FileReport {
        try FileChecker(
            gatekeeper: FakeGatekeeper(result: GatekeeperResult(accepted: true, source: "Notarized Developer ID")),
            signatures: FakeSignatures(byPath: [:]), mounter: FakeMounter(contents: nil), indicators: badSites()
        ).check(f)
    }
    func finding(_ r: FileReport, _ rule: String) -> CheckFinding? { r.findings.first { $0.rule == rule } }

    // MARK: guard inspect never reaches a listed site, even through a redirect

    @Test func aRedirectToAListedSiteIsStoppedBeforeTheRequest() throws {
        let recorder = RedirectRecorder(avoiding: badSites())
        let task = URLSession.shared.dataTask(with: URL(string: "https://short.example/go")!)
        let response = HTTPURLResponse(url: URL(string: "https://short.example/go")!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        nonisolated(unsafe) var followed: URLRequest? = URLRequest(url: URL(string: "https://placeholder.example")!)
        recorder.urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: URL(string: "https://cdn.bad.example/i.sh")!), completionHandler: { followed = $0 })
        #expect(followed == nil)
        #expect(recorder.blocked?.value == "bad.example")
    }

    struct RedirectingFetcher: ScriptFetching {
        func fetch(_ url: URL) throws -> FetchResult { throw FetchError.status(500) }
        func fetch(_ url: URL, avoiding list: IndicatorFeed?) throws -> FetchResult {
            // What URLSessionFetcher does when the server sends it on to a listed site.
            if let hit = list?.match(url: "https://cdn.bad.example/i.sh") { throw FetchError.listed(hit) }
            return FetchResult(finalURL: url, status: 200, data: Data("#!/bin/sh\necho hi\n".utf8))
        }
    }

    @Test func inspectReportsTheStoppedRedirect() {
        let inspector = PasteInspector(fetcher: RedirectingFetcher(), saveDir: tmp.url, knownHosts: [], indicators: badSites())
        let report = inspector.inspect(command: "curl -fsSL https://short.example/go | sh")
        #expect(report.runs.first?.listed?.value == "bad.example")
        #expect(report.verdict == .dangerous)
        #expect(report.findings.filter { $0.rule == "known-bad-site" }.count == 1)
    }

    // MARK: false alarms on ordinary files

    @Test func scriptEditorLinksWithoutAScriptAreJustText() throws {
        #expect(
            !PasteGuard.check("Docs: applescript://com.apple.scripteditor?action=new opens a blank window").patterns.contains(
                .opensScriptEditor))
        #expect(
            PasteGuard.check("open 'applescript://com.apple.scripteditor?action=new&script=beep'").patterns.contains(.opensScriptEditor))
        let notes = try tmp.file("notes.md", "Open applescript://com.apple.scripteditor?action=new to start.\n")
        #expect(finding(try check(notes), "opens-script-editor") == nil)
    }

    @Test func bookmarksToOrdinaryLocalFilesAreLow() throws {
        let page = try tmp.plist("Local docs.webloc", ["URL": "file:///Users/me/site/index.html"])
        #expect(finding(try check(page), "link-file-to-local")?.severity == .low)
        for target in ["file:///Applications/Evil.app", "file:///Volumes/Installer/run.command", "file:///tmp/x.sh"] {
            let f = try tmp.plist("\(UUID().uuidString).fileloc", ["URL": target])
            #expect(finding(try check(f), "link-file-to-local")?.severity == .high, "\(target)")
        }
    }

    @Test func bidiMarksInRealNamesAreNotTheAttack() {
        #expect(rules("\u{202A}+972 50 123 4567\u{202C}.vcf")["name-direction-trick"] == nil)
        #expect(rules("\u{202A}+972 50 123 4567\u{202C}.vcf").values.allSatisfy { $0 <= .low })
        #expect(rules("\u{2067}שלום\u{2069}.txt").values.allSatisfy { $0 <= .low })
        #expect(rules("photo\u{202E}gpj.app")["name-direction-trick"] == .high)
        #expect(rules("a\u{202D}b.txt")["name-direction-trick"] == .high)
        // Thai separates words with zero-width spaces; a recipe writes halves with a fraction slash.
        #expect(rules("สวัสดี\u{200B}ครับ.txt").isEmpty)
        #expect(rules("1\u{2044}2 cup.txt").isEmpty)
        #expect(rules("inv\u{200B}oice.pdf")["name-hidden-characters"] == .medium)
    }

    @Test func longCommentHeadersAreNotPadding() throws {
        let header = (1...45).map { "-- Copyright line \($0)" }.joined(separator: "\n")
        let lib = try tmp.file("Lib.applescript", header + "\nreturn 1\n")
        #expect(finding(try check(lib), "hidden-by-padding") == nil)
        let mixed = try tmp.file(
            "Mixed.applescript", "return 1\n" + String(repeating: "-- x\n\n", count: 20) + "do shell script \"echo hi\"\n")
        #expect(finding(try check(mixed), "hidden-by-padding") == nil)  // only 20 blank lines
        let padded = try tmp.file("Pad.applescript", "return 1\n" + String(repeating: "\n", count: 41) + "do shell script \"echo hi\"\n")
        #expect(finding(try check(padded), "hidden-by-padding") != nil)
    }

    @Test func windowsAndClassicLineEndingsDontHidePadding() throws {
        let crlf = try tmp.file(
            "crlf.applescript", "return 1\r\n" + String(repeating: "\r\n", count: 60) + "do shell script \"echo hi\"\r\n")
        #expect(finding(try check(crlf), "hidden-by-padding") != nil)
        let cr = try tmp.file("cr.applescript", "return 1\r" + String(repeating: "\r", count: 60) + "do shell script \"echo hi\"\r")
        #expect(finding(try check(cr), "hidden-by-padding") != nil)
    }

    @Test func aDocumentMentioningABadSiteIsOnlyCareful() throws {
        let page = try tmp.file("saved.html", "<html><body>Avoid https://bad.example/ it is a scam</body></html>\n")
        #expect(finding(try check(page), "links-to-known-bad-site")?.severity == .medium)
        let script = try tmp.file("stage.sh", "#!/bin/sh\nnext=https://bad.example/stage2\n")
        #expect(finding(try check(script), "links-to-known-bad-site")?.severity == .critical)
    }

    // MARK: the bad-site list

    @Test func linksFoundationCantParseAreStillLookedUp() {
        #expect(badSites().match(url: "https://bad.example/a%zz")?.value == "bad.example")
        #expect(badSites().match(url: "https://cdn.bad.example/путь")?.value == "bad.example")
        #expect(badSites().hits(inText: "x https://bad.example/a%zz y").count == 1)
    }

    @Test func linkNormalFormsMatchTheBuildScript() throws {
        let feed = try IndicatorFeed(
            labels: [.init(family: "t", source: "t", confidence: .curated)],
            urls: ["http://[2001:db8::1]/x": 0, "http://plain.example/a": 0])
        #expect(feed.match(url: "http://[2001:db8::1]/x") != nil)
        #expect(feed.match(url: "http://plain.example/a?") != nil)
    }

    @Test func anUnknownConfidenceCountsAsCommunity() throws {
        let json =
            #"{"schema":1,"generated":"x","labels":[{"family":"f","source":"s","confidence":"brand-new"}],"domains":{"new.example":0},"urls":{},"ips":{}}"#
        let feed = try IndicatorFeed.parse(Data(json.utf8))
        #expect(feed.match(host: "new.example")?.severity == .medium)
    }

    @Test func aCommunityListedAddressKeepsTheUsualNetworkAlert() throws {
        let feed = try IndicatorFeed(labels: [.init(family: "c2", source: "TweetFeed", confidence: .community)], ips: ["198.51.100.9": 0])
        let c = NetConnection(proto: .tcp, localPort: 50000, remoteAddress: "198.51.100.9", remotePort: 443, state: "established")
        var tracker = NetTracker(connections: { _ in [c] }, children: { _ in [] }, followFor: 60, lookup: { feed.match(ip: $0) })
        tracker.watch(pid: 4242, reason: "download-to-shell", path: "/tmp/x")
        let e = try #require(tracker.poll().first)
        #expect(e.alert.rule == "network")
        #expect((e.alert.detail ?? "").contains("TweetFeed"))
    }

    @Test func aListThatIsntARegularFileIsNotRead() throws {
        let file = tmp.url.appendingPathComponent("indicators.json")
        #expect(mkfifo(file.path, 0o600) == 0)
        #expect(IndicatorFeed.loadCached(from: file) == nil)  // a FIFO would block a plain read forever
        #expect(IndicatorFeed.loadSigned(from: file, verifier: ChannelVerifier(publicKeys: [])) == nil)
    }

    // MARK: smaller fixes

    @Test func anEmptyDownloadLinkDoesntShiftThePage() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: ["", "https://page.example/"], format: .binary, options: 0)
        let o = try #require(DownloadOrigin.parse(data))
        #expect(o.link == nil)
        #expect(o.page == "https://page.example/")
    }
}
