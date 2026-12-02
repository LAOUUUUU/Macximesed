import Foundation
import Testing

@testable import MacxCore

/// What a browser writes: a binary plist of [download link, page it came from].
func setWhereFroms(_ url: URL, _ links: [String]) throws {
    let data = try PropertyListSerialization.data(fromPropertyList: links, format: .binary, options: 0)
    let r = data.withUnsafeBytes { setxattr(url.path, DownloadOrigin.attribute, $0.baseAddress, data.count, 0, 0) }
    #expect(r == 0)
}

func setQuarantine(_ url: URL) {
    _ = "0083;6afdebf1;Safari;ABC".withCString { setxattr(url.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
}

@Suite("Where a download came from")
struct DownloadOriginTests {
    func rules(_ r: FileReport) -> Set<String> { Set(r.findings.map(\.rule)) }
    func finding(_ r: FileReport, _ rule: String) -> CheckFinding? { r.findings.first { $0.rule == rule } }

    /// One folder per test (Swift Testing makes a new suite value for each).
    let tmp: TempDir
    init() throws { tmp = try TempDir() }

    func download(_ name: String, from links: [String], contents: String = "x") throws -> URL {
        let f = try tmp.file(UUID().uuidString + "/" + name, contents)
        try setWhereFroms(f, links)
        setQuarantine(f)
        return f
    }

    @Test func parsesTheBrowsersList() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["https://203.0.113.7/a.dmg", "https://page.example/"], format: .binary, options: 0)
        let o = try #require(DownloadOrigin.parse(data))
        #expect(o.link == "https://203.0.113.7/a.dmg")
        #expect(o.page == "https://page.example/")
        #expect(o.shownHost == "page.example")
        #expect(DownloadOrigin.parse(Data("junk".utf8)) == nil)
        #expect(DownloadOrigin.parse(try PropertyListSerialization.data(fromPropertyList: [String](), format: .binary, options: 0)) == nil)
    }

    @Test func readsTheFilesOwnAttribute() throws {
        let f = try download("App.dmg", from: ["https://dl.example/App.dmg"])
        #expect(DownloadOrigin.read(f.path)?.link == "https://dl.example/App.dmg")
        #expect(DownloadOrigin.read(f.path)?.page == nil)
        #expect(DownloadOrigin.read(try tmp.file("plain.txt", "x").path) == nil)
    }

    @Test func shownInTheReport() throws {
        let f = try download("App.dmg", from: ["https://dl.example/App.dmg", "https://vendor.example/download"])
        let r = try checker().check(f)
        #expect(r.origin?.page == "https://vendor.example/download")
        #expect(rules(r).isDisjoint(with: DownloadOrigin.rules))
    }

    @Test func fromABareIPAddress() throws {
        let f = try download("App.dmg", from: ["http://203.0.113.7/App.dmg"])
        #expect(finding(try checker().check(f), "from-ip-address")?.severity == .medium)
    }

    @Test func fromAThrowawayFileHost() throws {
        let dmg = try download("Setup.dmg", from: ["https://files.catbox.moe/abc.dmg"])
        #expect(finding(try checker().check(dmg), "from-file-drop")?.severity == .medium)
        let pdf = try download("notes.pdf", from: ["https://pastebin.com/raw/abc"], contents: "%PDF-1.7\n")
        #expect(finding(try checker().check(pdf), "from-file-drop")?.severity == .low)
        // A look-alike host isn't the file host.
        let other = try download("Setup.dmg", from: ["https://notcatbox.moe.example/abc.dmg"])
        #expect(finding(try checker().check(other), "from-file-drop") == nil)
    }

    @Test func madeByThePagesOwnScript() throws {
        let f = try download("Setup.dmg", from: ["blob:https://page.example/9f1c-77"])
        #expect(finding(try checker().check(f), "from-page-script")?.severity == .medium)
    }

    @Test func linkSaysDocumentButTheFileRuns() throws {
        let f = try download("invoice.dmg", from: ["https://cdn.example/files/invoice.pdf?x=1"])
        #expect(finding(try checker().check(f), "link-type-mismatch")?.severity == .medium)
        let same = try download("App.dmg", from: ["https://cdn.example/App.dmg"])
        #expect(finding(try checker().check(same), "link-type-mismatch") == nil)
    }

    @Test func runnableOverPlainHTTP() throws {
        let f = try download("App.dmg", from: ["http://dl.example/App.dmg"])
        #expect(finding(try checker().check(f), "from-plain-http")?.severity == .low)
        let doc = try download("notes.txt", from: ["http://dl.example/notes.txt"], contents: "hello")
        #expect(finding(try checker().check(doc), "from-plain-http") == nil)
    }

    @Test func noOriginMeansNothing() throws {
        let f = try tmp.file("App.dmg", "x")
        setQuarantine(f)  // a private window: quarantined, no WhereFroms
        let r = try checker().check(f)
        #expect(r.origin == nil)
        #expect(rules(r).isDisjoint(with: DownloadOrigin.rules))
    }
}
