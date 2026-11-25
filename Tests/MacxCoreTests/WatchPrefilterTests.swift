import Foundation
import Testing

@testable import MacxCore

/// The watch skips decoding file creates and renames that can't matter (most of eslogger's stream on a busy Mac).
@Suite("Watch prefilter")
struct WatchPrefilterTests {
    let rules = WatchRules(home: URL(fileURLWithPath: "/Users/v"), signatures: FakeSignatures(byPath: [:]))
    var filter: WatchPrefilter { WatchPrefilter(folders: rules.fileFolders + ["/Users/v/Downloads"]) }

    /// An eslogger-shaped line, slashes escaped the way eslogger writes them.
    /// `existing`: the shape a create usually has (the file already made, its full path in `existing_file`);
    /// otherwise `new_path` (a folder and a name).
    func line(_ kind: String, dir: String, name: String, source: String? = nil, existing: Bool = false) -> String {
        let esc = { (s: String) in s.replacingOccurrences(of: "/", with: "\\/") }
        let src = source.map { #""source":{"path":"\#(esc($0))"},"# } ?? ""
        let dest =
            existing
            ? #"{"existing_file":{"path":"\#(esc(dir + "/" + name))","path_truncated":false}}"#
            : #"{"new_path":{"dir":{"path":"\#(esc(dir))"},"filename":"\#(name)","mode":420}}"#
        return
            #"{"process":{"executable":{"path":"\/usr\/bin\/touch"},"audit_token":{"pid":42},"is_platform_binary":false},"event":{"\#(kind)":{\#(src)"destination_type":\#(existing ? 0 : 1),"destination":\#(dest)}}}"#
    }

    /// Folders where persistence or a payload could land, well beyond what the rules read today. Any line the rules
    /// or the Downloads check would act on must be kept, whichever folder a future rule names.
    static let manyFolders = [
        "/Library/LaunchDaemons", "/Library/LaunchAgents", "/Users/v/Library/LaunchAgents", "/Library/StartupItems",
        "/Library/Application Support", "/Users/v/Library/Application Support", "/Users/v/Library/Application Support/Foo",
        "/Users/v", "/Users/v/Downloads", "/Users/v/Downloads/sub", "/private/etc/periodic/daily", "/usr/local/bin",
        "/Library/Security/SecurityAgentPlugins", "/Users/v/Library/Caches/x", "/private/tmp", "/Users/v/x/LaunchAgents",
        "/Applications/X.app/Contents/Library/LoginItems", "/private/etc", "/private/etc/sudoers.d",
        "/usr/lib/cron/tabs",
    ]

    @Test func launchItemsHiddenAppleFoldersAndDownloadsAreKept() {
        #expect(filter.worthDecoding(line("create", dir: "/Users/v/Library/LaunchAgents", name: "x.plist")))
        #expect(filter.worthDecoding(line("create", dir: "/Library/LaunchDaemons", name: "com.apple.x.plist")))
        #expect(filter.worthDecoding(line("create", dir: "/Users/v/Library/Application Support", name: ".com.apple.x")))
        #expect(
            filter.worthDecoding(
                line("rename", dir: "/Users/v/Downloads", name: "a.dmg", source: "/Users/v/Downloads/a.dmg.download/a.dmg")))
    }

    @Test func everydayFileCreatesAreSkipped() {
        #expect(!filter.worthDecoding(line("create", dir: "/Users/v/Library/Caches/com.spotify.client", name: "data.0")))
        #expect(!filter.worthDecoding(line("rename", dir: "/private/var/folders/x/T", name: "tmp", source: "/private/var/folders/x/T/a")))
    }

    @Test func otherEventsAreAlwaysKept() {
        #expect(filter.worthDecoding(#"{"event":{"exec":{"target":{"executable":{"path":"\/bin\/sh"}}}}}"#))
        #expect(filter.worthDecoding(#"{"event":{"deleteextattr":{"extattr":"com.apple.quarantine"}}}"#))
    }

    /// The safety property: a skipped line never raises an alert and is never a finished download.
    @Test func aSkippedLineCouldNeverHaveMattered() {
        let watched = rules.fileFolders + ["/Users/v/Downloads"]
        let dirs =
            [
                "/Users/v/Library/Caches/x", "/private/tmp", "/Users/v/Documents", "/Users/v/.cargo/bin", "/Applications/X.app/Contents",
                "/Users/v/Library/Application Support/Foo", "/Users/v/Downloads/sub", "/Users/v/x/LaunchAgents",
            ] + watched
        let names = ["a.plist", "com.apple.a.plist", ".com.apple.a", "a.dmg", "b", ".zshrc", "sudoers", "v"]
        for kind in ["create", "rename"] {
            for d in dirs + Self.manyFolders {
                for n in names {
                    for existing in [false, true] {
                        let l = line(kind, dir: d, name: n, source: kind == "rename" ? "/Users/v/x/\(n)" : nil, existing: existing)
                        guard !filter.worthDecoding(l) else { continue }
                        let e = ESEvent.parse(l)
                        #expect(e != nil)
                        if let e {
                            #expect(rules.evaluate(e).isEmpty, "\(kind) \(d)/\(n)")
                            #expect(DownloadWatch.finishedDownload(e, downloads: "/Users/v/Downloads") == nil)
                        }
                    }
                }
            }
        }
    }

    /// The folders come from the rules themselves, so a new create/rename rule can't be filtered out unseen.
    @Test func theRulesFoldersAreAllKept() {
        for d in rules.fileFolders {
            #expect(filter.worthDecoding(line("create", dir: d, name: "x.plist")), "\(d)")
            #expect(filter.worthDecoding(line("create", dir: d, name: ".com.apple.x")), "\(d)")
        }
        // A folder that only shares the name (some app's own LaunchAgents) and a deeper subfolder are skipped.
        #expect(!filter.worthDecoding(line("create", dir: "/Users/v/x/LaunchAgents", name: "a.plist")))
        #expect(!filter.worthDecoding(line("create", dir: "/Users/v/Library/Application Support/Discord/Cache", name: "f_1")))
    }

    /// If eslogger ever stops escaping slashes, nothing is lost.
    @Test func unescapedSlashesAreKeptToo() {
        let l = line("create", dir: "/Users/v/Library/LaunchAgents", name: "x.plist").replacingOccurrences(of: "\\/", with: "/")
        #expect(filter.worthDecoding(l))
    }

    /// Creates usually arrive as `existing_file` with the full path: those in the watched folders are kept, and
    /// deeper ones (an app's cache under Application Support) are skipped like their `new_path` twins.
    @Test func existingFileCreatesAreKeptOnlyDirectlyInAWatchedFolder() {
        for d in rules.fileFolders + ["/Users/v/Downloads"] {
            #expect(filter.worthDecoding(line("create", dir: d, name: "x.plist", existing: true)), "\(d)")
        }
        #expect(filter.worthDecoding(line("create", dir: "/Users/v/Library/Application Support", name: ".com.apple.x", existing: true)))
        #expect(
            !filter.worthDecoding(line("create", dir: "/Users/v/Library/Application Support/Discord/Cache", name: "f_1", existing: true)))
        #expect(!filter.worthDecoding(line("create", dir: "/Users/v/Downloads/sub", name: "a.dmg", existing: true)))
        let plain = line("create", dir: "/Users/v/Library/LaunchAgents", name: "x.plist", existing: true)
            .replacingOccurrences(of: "\\/", with: "/")
        #expect(filter.worthDecoding(plain))
    }
}
