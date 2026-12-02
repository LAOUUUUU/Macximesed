import Foundation
import Testing

@testable import MacxCore

/// A throwaway folder per test, removed afterwards.
final class TempDir {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("macx-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ path: String, _ contents: String = "x") throws -> URL {
        let f = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: f)
        return f
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(path).path)
    }

    func read(_ path: String) throws -> String {
        try String(contentsOf: url.appendingPathComponent(path), encoding: .utf8)
    }
}

@Suite("Undo store")
struct UndoStoreTests {
    /// Round 4 item 2: Go keeps its module cache read-only. A cleaned one must still empty and purge.
    @Test func emptyAndPurgeDeleteReadOnlyFoldersToo() throws {
        let tmp = try TempDir()
        let fm = FileManager.default
        for name in ["a", "b"] {
            let module = try tmp.file("home/go/pkg/mod-\(name)/example.com/m@v1/m.go").deletingLastPathComponent()
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: module.appendingPathComponent("m.go").path)
            try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: module.path)
        }
        let root = tmp.url.appendingPathComponent("undo")
        let start = Date(timeIntervalSince1970: 1_000_000)
        try UndoStore(root: root, now: { start }).stash([tmp.url.appendingPathComponent("home/go/pkg/mod-a")], reason: "clean: go:cache")
        let later = UndoStore(root: root, now: { start.addingTimeInterval(30 * 86_400) })
        try later.stash([tmp.url.appendingPathComponent("home/go/pkg/mod-b")], reason: "clean: go:cache")
        let store = later
        #expect(try store.purge(olderThan: 14 * 86_400).count == 1)
        #expect(try store.batches().count == 1)
        #expect(try store.empty().count == 1)
        #expect(try store.batches().isEmpty)
    }

    @Test func stashMovesItemsOutAndRestorePutsThemBackIdentical() throws {
        let tmp = try TempDir()
        try tmp.file("home/Library/Caches/AppA/blob.bin", "hello cache")
        try tmp.file("home/Library/Caches/AppA/sub/deep.txt", "deep")
        try tmp.file("home/Library/Logs/app.log", "log line")
        let store = UndoStore(root: tmp.url.appendingPathComponent("undo"))

        let batch = try store.stash(
            [
                tmp.url.appendingPathComponent("home/Library/Caches/AppA"),
                tmp.url.appendingPathComponent("home/Library/Logs/app.log"),
            ],
            reason: "test clean"
        )
        #expect(!tmp.exists("home/Library/Caches/AppA"))
        #expect(!tmp.exists("home/Library/Logs/app.log"))
        #expect(batch.items.count == 2)
        #expect(batch.totalBytes > 0)
        #expect(batch.reason == "test clean")

        let result = try store.restore(id: batch.id)
        #expect(result.restored.count == 2)
        #expect(result.skipped.isEmpty)
        #expect(try tmp.read("home/Library/Caches/AppA/blob.bin") == "hello cache")
        #expect(try tmp.read("home/Library/Caches/AppA/sub/deep.txt") == "deep")
        #expect(try tmp.read("home/Library/Logs/app.log") == "log line")
        #expect(try store.batches().isEmpty)
    }

    @Test func batchesSurviveANewStoreInstance() throws {
        let tmp = try TempDir()
        try tmp.file("a/one.txt")
        let root = tmp.url.appendingPathComponent("undo")
        let batch = try UndoStore(root: root).stash([tmp.url.appendingPathComponent("a/one.txt")], reason: "r")
        let listed = try UndoStore(root: root).batches()
        #expect(listed.map(\.id) == [batch.id])
        #expect(listed[0].items[0].originalPath == tmp.url.appendingPathComponent("a/one.txt").path)
    }

    @Test func restoreSkipsWhenSomethingNewIsAlreadyThere() throws {
        let tmp = try TempDir()
        try tmp.file("a/one.txt", "old")
        let store = UndoStore(root: tmp.url.appendingPathComponent("undo"))
        let batch = try store.stash([tmp.url.appendingPathComponent("a/one.txt")], reason: "r")
        try tmp.file("a/one.txt", "new")

        let result = try store.restore(id: batch.id)
        #expect(result.restored.isEmpty)
        #expect(result.skipped.count == 1)
        #expect(try tmp.read("a/one.txt") == "new")
        // The stashed copy is kept so nothing is lost.
        #expect(try store.batches().map(\.id) == [batch.id])
    }

    @Test func stashSkipsMissingPathsAndReportsThem() throws {
        let tmp = try TempDir()
        try tmp.file("a/real.txt")
        let store = UndoStore(root: tmp.url.appendingPathComponent("undo"))
        let batch = try store.stash(
            [tmp.url.appendingPathComponent("a/real.txt"), tmp.url.appendingPathComponent("a/ghost.txt")],
            reason: "r"
        )
        #expect(batch.items.count == 1)
        #expect(batch.failed.count == 1)
    }

    @Test func emptyStashCreatesNoBatch() throws {
        let tmp = try TempDir()
        let store = UndoStore(root: tmp.url.appendingPathComponent("undo"))
        #expect(throws: UndoError.nothingToStash) {
            try store.stash([tmp.url.appendingPathComponent("nope")], reason: "r")
        }
        #expect(try store.batches().isEmpty)
    }

    @Test func unknownIdThrows() throws {
        let tmp = try TempDir()
        let store = UndoStore(root: tmp.url.appendingPathComponent("undo"))
        #expect(throws: UndoError.unknownBatch("nope")) { try store.restore(id: "nope") }
    }

    @Test func purgeDeletesOnlyBatchesOlderThanTheLimit() throws {
        let tmp = try TempDir()
        try tmp.file("a/old.txt")
        try tmp.file("a/new.txt")
        let root = tmp.url.appendingPathComponent("undo")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let old = try UndoStore(root: root, now: { start }).stash([tmp.url.appendingPathComponent("a/old.txt")], reason: "r")
        let new = try UndoStore(root: root, now: { start.addingTimeInterval(6 * 86400) })
            .stash([tmp.url.appendingPathComponent("a/new.txt")], reason: "r")

        let later = UndoStore(root: root, now: { start.addingTimeInterval(8 * 86400) })
        let purged = try later.purge(olderThan: 7 * 86400)
        #expect(purged.map(\.id) == [old.id])
        #expect(try later.batches().map(\.id) == [new.id])
    }

    @Test func emptyDeletesEveryBatchAndSaysHowMuch() throws {
        let tmp = try TempDir()
        try tmp.file("a/one.txt", String(repeating: "1", count: 9000))
        try tmp.file("a/two.txt", "2")
        let store = UndoStore(root: tmp.url.appendingPathComponent("undo"))
        try store.stash([tmp.url.appendingPathComponent("a/one.txt")], reason: "clean")
        try store.stash([tmp.url.appendingPathComponent("a/two.txt")], reason: "clean")  // made this very second: still emptied

        let before = store.usage()
        #expect(before.batches == 2)
        #expect(before.bytes >= 9000)
        let gone = try store.empty()
        #expect(gone.count == 2)
        #expect(try store.batches().isEmpty)
        #expect(store.usage() == UndoUsage(batches: 0, bytes: 0))
    }

    @Test func emptyingAnEmptyOrMissingStoreIsFine() throws {
        let tmp = try TempDir()
        let store = UndoStore(root: tmp.url.appendingPathComponent("never-made"))
        #expect(try store.empty().isEmpty)
        #expect(store.usage() == UndoUsage(batches: 0, bytes: 0))
    }

    @Test func sizeCountsNestedFiles() throws {
        let tmp = try TempDir()
        try tmp.file("d/a.txt", String(repeating: "a", count: 5000))
        try tmp.file("d/e/b.txt", String(repeating: "b", count: 5000))
        #expect(allocatedSize(of: tmp.url.appendingPathComponent("d")) >= 10000)
        #expect(allocatedSize(of: tmp.url.appendingPathComponent("missing")) == 0)
    }

    /// Review fix: a manifest whose id isn't its own folder's name is ignored, so purge and empty can't be pointed
    /// outside the undo folder by an edited manifest.
    @Test func aManifestNamingAnotherFolderIsIgnored() throws {
        let tmp = try TempDir()
        let root = tmp.url.appendingPathComponent("undo")
        try tmp.file("a/x", "a")
        let store = UndoStore(root: root, now: { Date(timeIntervalSince1970: 1) })
        let batch = try store.stash([tmp.url.appendingPathComponent("a")], reason: "clean: x")
        let manifest = root.appendingPathComponent(batch.id).appendingPathComponent("manifest.json")
        let text = try String(contentsOf: manifest, encoding: .utf8).replacingOccurrences(of: batch.id, with: "../../victim")
        try text.write(to: manifest, atomically: true, encoding: .utf8)
        #expect(try store.batches().isEmpty)
    }
}
