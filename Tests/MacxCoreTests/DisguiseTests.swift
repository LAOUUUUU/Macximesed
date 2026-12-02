import Foundation
import Testing

@testable import MacxCore

// MARK: - What the bytes are

@Suite("Content sniffing")
struct ContentSniffTests {
    func bytes(_ b: [UInt8]) -> Data { Data(b) }

    @Test func programs() {
        #expect(ContentKind.sniff(head: bytes([0xCF, 0xFA, 0xED, 0xFE, 7, 0, 0, 1])) == .machO)
        #expect(ContentKind.sniff(head: bytes([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2])) == .machO)
    }

    @Test func scriptsAndText() {
        #expect(ContentKind.sniff(head: Data("#!/bin/sh\necho hi\n".utf8)) == .script)
        #expect(ContentKind.sniff(head: Data("Shopping list\nmilk\n".utf8)) == .text)
        #expect(ContentKind.sniff(head: Data("  <!DOCTYPE html><html>".utf8)) == .html)
        #expect(ContentKind.sniff(head: Data("{\\rtf1\\ansi".utf8)) == .rtf)
    }

    @Test func documentsAndImages() {
        #expect(ContentKind.sniff(head: Data("%PDF-1.7\n".utf8)) == .pdf)
        #expect(ContentKind.sniff(head: bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) == .png)
        #expect(ContentKind.sniff(head: bytes([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10])) == .jpeg)
        #expect(ContentKind.sniff(head: Data("GIF89a".utf8)) == .gif)
        #expect(ContentKind.sniff(head: bytes([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])) == .ole)
    }

    @Test func archivesAndInstallers() {
        #expect(ContentKind.sniff(head: bytes([0x50, 0x4B, 0x03, 0x04, 0x14, 0])) == .zip)
        #expect(ContentKind.sniff(head: bytes([0x1F, 0x8B, 0x08, 0])) == .gzip)
        #expect(ContentKind.sniff(head: Data("xar!".utf8) + bytes([0, 0x1C])) == .xar)
        #expect(ContentKind.sniff(head: Data("bplist00".utf8) + bytes([0xD1])) == .plist)
        #expect(ContentKind.sniff(head: Data("FasdUAS 1.101.10".utf8) + bytes([0x0E, 0, 0])) == .appleScript)
    }

    @Test func diskImageByItsTrailer() {
        var tail = Data("koly".utf8)
        tail.append(Data(repeating: 0, count: 508))
        #expect(ContentKind.sniff(head: Data(repeating: 0, count: 64), tail: tail) == .diskImage)
        #expect(ContentKind.sniff(head: Data(repeating: 0, count: 64), tail: Data(repeating: 0, count: 512)) == .unknown)
    }

    @Test func readsHeadAndTailOfAFile() throws {
        let tmp = try TempDir()
        let f = tmp.url.appendingPathComponent("image")
        var data = Data(repeating: 0, count: 4096)
        data.append(Data("koly".utf8))
        data.append(Data(repeating: 0, count: 508))
        try data.write(to: f)
        #expect(ContentKind.of(f) == .diskImage)
        #expect(ContentKind.of(tmp.url.appendingPathComponent("missing")) == nil)
    }
}

// MARK: - Disguises in macx check

@Suite("Disguised files in macx check")
struct DisguisedFileCheckTests {
    func rules(_ r: FileReport) -> Set<String> { Set(r.findings.map(\.rule)) }
    func finding(_ r: FileReport, _ rule: String) -> CheckFinding? { r.findings.first { $0.rule == rule } }

    @Test func programNamedLikeAPhoto() throws {
        let tmp = try TempDir()
        let f = tmp.url.appendingPathComponent("photo.jpg")
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: f.path)
        let r = try checker(signatures: FakeSignatures(byPath: [f.path: .apple])).check(f)
        #expect(finding(r, "program-named-as-document")?.severity == .high)
        #expect(r.verdict == .dangerous)
    }

    @Test func realPhotoIsQuiet() throws {
        let tmp = try TempDir()
        let f = tmp.url.appendingPathComponent("photo.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 0x4A, 0x46, 0x49, 0x46, 0, 1]).write(to: f)
        let r = try checker().check(f)
        #expect(r.findings.isEmpty)
    }

    @Test func scriptNamedLikeText() throws {
        let tmp = try TempDir()
        let f = try tmp.file("notes.txt", "#!/bin/sh\necho hello\n")
        #expect(finding(try checker().check(f), "script-named-as-document")?.severity == .medium)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        #expect(finding(try checker().check(f), "script-named-as-document")?.severity == .high)
    }

    @Test func archiveNamedLikeAnImage() throws {
        let tmp = try TempDir()
        let png = tmp.url.appendingPathComponent("photo.png")
        try Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0, 0, 0]).write(to: png)
        #expect(finding(try checker().check(png), "archive-named-as-document")?.severity == .medium)
        // Word documents are zip files inside.
        let docx = tmp.url.appendingPathComponent("report.docx")
        try Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0, 0, 0]).write(to: docx)
        #expect(try checker().check(docx).findings.isEmpty)
    }

    @Test func appNamedLikeADocumentInsideADiskImage() throws {
        let tmp = try TempDir()
        try tmp.app("mounted/Invoice.pdf.app", id: "com.example.invoice")
        let dmg = try tmp.file("invoice.dmg", "fake")
        let r = try checker(mounter: FakeMounter(contents: tmp.url.appendingPathComponent("mounted"))).check(dmg)
        let f = try #require(finding(r, "double-extension"))
        #expect(f.severity == .high)
        #expect((f.detail ?? "").contains("Invoice.pdf.app"))
    }

    @Test func bookmarkToALocalFile() throws {
        let tmp = try TempDir()
        let f = try tmp.plist("Open me.fileloc", ["URL": "file:///tmp/payload.command"])
        #expect(finding(try checker().check(f), "link-file-to-local")?.severity == .high)
        let upper = try tmp.plist("Open me.inetloc", ["URL": "FiLe:///tmp/payload.command"])
        #expect(finding(try checker().check(upper), "link-file-to-local") != nil)
    }

    @Test func bookmarkThatOpensScriptEditor() throws {
        let tmp = try TempDir()
        let f = try tmp.plist("Fix.webloc", ["URL": "applescript://com.apple.scripteditor?action=new&script=beep"])
        #expect(finding(try checker().check(f), "opens-script-editor")?.severity == .high)
    }

    @Test func ordinaryBookmarkIsQuiet() throws {
        let tmp = try TempDir()
        let f = try tmp.plist("Docs.webloc", ["URL": "https://example.com/docs"])
        #expect(try checker().check(f).findings.isEmpty)
    }

    @Test func terminalFileThatRunsACommand() throws {
        let tmp = try TempDir()
        let quiet = try tmp.plist("Theme.terminal", ["name": "Theme", "type": "Window Settings", "FontAntialias": true])
        #expect(try checker().check(quiet).findings.isEmpty)
        let runs = try tmp.plist("Setup.terminal", ["name": "Setup", "type": "Window Settings", "CommandString": "echo hi"])
        #expect(finding(try checker().check(runs), "terminal-file-runs-command")?.severity == .medium)
        let strips = try tmp.plist(
            "Fix.terminal", ["name": "Fix", "ExecutionString": "xattr -d com.apple.quarantine /Applications/X.app"])
        let r = try checker().check(strips)
        #expect(rules(r).isSuperset(of: ["terminal-file-runs-command", "quarantine-strip"]))
        #expect(r.verdict == .dangerous)
    }
}

// MARK: - AppleScript

/// Compiles AppleScript with macOS's own osacompile, as an attacker would.
func osacompile(_ source: String, to out: URL, runOnly: Bool = false) throws {
    let src = out.deletingLastPathComponent().appendingPathComponent("src-\(UUID().uuidString).applescript")
    try Data(source.utf8).write(to: src)
    let r = try #require(ProcessRunner.capture("/usr/bin/osacompile", (runOnly ? ["-x"] : []) + ["-o", out.path, src.path]))
    #expect(r.status == 0, "osacompile: \(r.stderr)")
    try? FileManager.default.removeItem(at: src)
}

@Suite("AppleScript checks")
struct AppleScriptCheckTests {
    func finding(_ r: FileReport, _ rule: String) -> CheckFinding? { r.findings.first { $0.rule == rule } }

    @Test func runOnlyScriptCantBeRead() throws {
        let tmp = try TempDir()
        let f = tmp.url.appendingPathComponent("Update.scpt")
        try osacompile("return 1", to: f, runOnly: true)
        let r = try checker().check(f)
        #expect(finding(r, "run-only-applescript") != nil)
        #expect(r.verdict == .partlyUnknown)
        // The same file, downloaded.
        _ = "0083;6afdebf1;Safari;ABC".withCString { setxattr(f.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
        let downloaded = try checker().check(f)
        #expect(finding(downloaded, "run-only-applescript-downloaded")?.severity == .medium)
        #expect(downloaded.verdict == .caution)
    }

    @Test func readableScriptIsNotRunOnly() throws {
        let tmp = try TempDir()
        let f = tmp.url.appendingPathComponent("Hello.scpt")
        try osacompile("display notification \"hi\"", to: f)
        #expect(finding(try checker().check(f), "run-only-applescript") == nil)
    }

    @Test func codeHiddenBelowBlankLines() throws {
        let tmp = try TempDir()
        let source = "-- Document viewer\nreturn 1\n" + String(repeating: "\n", count: 60) + "do shell script \"echo hi\"\n"
        let text = try tmp.file("Viewer.applescript", source)
        #expect(finding(try checker().check(text), "hidden-by-padding")?.severity == .high)
        let compiled = tmp.url.appendingPathComponent("Viewer.scpt")
        try osacompile(source, to: compiled)
        #expect(finding(try checker().check(compiled), "hidden-by-padding") != nil)
    }

    @Test func codeHiddenFarToTheRight() throws {
        let tmp = try TempDir()
        let f = try tmp.file("tool.sh", "#!/bin/sh\necho ready" + String(repeating: " ", count: 200) + "; rm -rf /tmp/x\n")
        #expect(finding(try checker().check(f), "hidden-by-padding")?.severity == .high)
    }

    @Test func ordinaryScriptsAreNotPadded() throws {
        let tmp = try TempDir()
        let f = try tmp.file("ok.sh", "#!/bin/sh\n\n\necho one\n\n\n\necho two\n" + String(repeating: "\n", count: 80))
        #expect(finding(try checker().check(f), "hidden-by-padding") == nil)
    }

    @Test func rawAppleEventCodes() throws {
        let tmp = try TempDir()
        let f = try tmp.file("Fix.applescript", "«event sysoexec» \"echo hi\"\n")
        #expect(finding(try checker().check(f), "raw-apple-event")?.severity == .high)
        let hex = try tmp.file("Note.applescript", "set t to «data utxt00680069» as Unicode text\n")
        #expect(finding(try checker().check(hex), "raw-apple-event") != nil)
    }

    @Test func appleScriptAppIsRead() throws {
        let tmp = try TempDir()
        let app = tmp.url.appendingPathComponent("Viewer.app")
        try osacompile("do shell script \"xattr -d com.apple.quarantine /Applications/X.app\"", to: app)
        let r = try checker().check(app)
        let f = try #require(finding(r, "quarantine-strip"))
        #expect((f.detail ?? "").contains("main.scpt"))
    }

    @Test func scriptEditorLinks() {
        let link = "open 'applescript://com.apple.scripteditor?action=new&script=beep'"
        #expect(PasteGuard.check(link).patterns.contains(.opensScriptEditor))
        #expect(CommandPattern.opensScriptEditor.severity == .high)
        #expect(!PasteGuard.check("open https://example.com").patterns.contains(.opensScriptEditor))
    }
}

// MARK: - What the name says

@Suite("Name disguises")
struct NameCheckTests {
    func rules(_ name: String) -> [String] { NameCheck.findings(name).map(\.rule).sorted() }
    func severity(_ name: String, _ rule: String) -> Severity? { NameCheck.findings(name).first { $0.rule == rule }?.severity }

    @Test func rightToLeftOverride() {
        // Shows as "photoppa.jpg" in Finder; it's an app.
        #expect(rules("photo\u{202E}gpj.app") == ["name-direction-trick"])
        #expect(severity("photo\u{202E}gpj.app", "name-direction-trick") == .high)
        #expect(rules("a\u{202D}b.txt") == ["name-direction-trick"])  // left-to-right override
    }

    @Test func lookAlikeDotBeforeAnExtension() {
        #expect(rules("invoice\u{2024}pdf") == ["name-fake-dot"])
        #expect(severity("invoice\u{2024}pdf", "name-fake-dot") == .high)
        #expect(rules("invoice\u{FF0E}pdf.app").contains("name-fake-dot"))
        // An ideographic full stop in ordinary Japanese text isn't an extension.
        #expect(rules("ありがとう。メモ.txt").isEmpty)
    }

    @Test func lookAlikeSlash() {
        #expect(rules("Applications\u{2215}Safari.app") == ["name-fake-slash"])
        #expect(severity("Applications\u{2215}Safari.app", "name-fake-slash") == .medium)
    }

    @Test func hiddenCharacters() {
        #expect(rules("inv\u{200B}oice.pdf") == ["name-hidden-characters"])
        #expect(rules("setup\u{FEFF}.pkg") == ["name-hidden-characters"])
        #expect(rules("report\u{200D}x.pdf") == ["name-hidden-characters"])
        // Joiners belong inside emoji and Persian words.
        #expect(rules("family 👨\u{200D}👩\u{200D}👧.jpg").isEmpty)
        #expect(rules("می\u{200C}خواهم.txt").isEmpty)
    }

    @Test func lookAlikeLetters() {
        // Cyrillic о and е inside a Latin word.
        #expect(rules("G\u{043E}\u{043E}gle Chrome.app") == ["name-look-alike-letters"])
        #expect(severity("G\u{043E}\u{043E}gle Chrome.app", "name-look-alike-letters") == .medium)
        // Whole words in one script are fine, and so is a Greek letter that looks like no Latin one.
        #expect(rules("Привет мир.txt").isEmpty)
        #expect(rules("Αθήνα.jpg").isEmpty)
        #expect(rules("Δt notes.txt").isEmpty)
    }

    @Test func doubleExtension() {
        #expect(rules("invoice.pdf.app") == ["double-extension"])
        #expect(severity("invoice.pdf.app", "double-extension") == .high)
        #expect(severity("cv.docx.scpt", "double-extension") == .high)
        #expect(severity("photo.jpg.command", "double-extension") == .high)
        #expect(severity("Report.pdf.dmg", "double-extension") == .medium)
        // Spaces pushing the real extension out of view.
        #expect(severity("invoice.pdf          .app", "double-extension") == .high)
    }

    @Test func ordinaryNamesAreQuiet() {
        for name in [
            "Report 2025.pdf", "résumé.pdf", "Notes 2.app", "Python 3.12.pkg", "photo.jpg.zip", "archive.tar.gz",
            "Microsoft Word.app", "Install macOS.app", "café ☕️.txt", "README", ".hidden", "v1.2.3.dmg",
        ] {
            #expect(NameCheck.findings(name).isEmpty, "\(name)")
        }
    }
}
