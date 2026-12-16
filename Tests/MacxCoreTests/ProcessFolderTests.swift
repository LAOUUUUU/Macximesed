import Foundation
import Testing

@testable import MacxCore

/// Launching a program makes Foundation open the current folder. In Documents, Desktop or Downloads without Full
/// Disk Access, that set off a privacy popup and macx waited behind it. Tools are launched from `/` instead.
@Suite("Launching tools")
struct ProcessFolderTests {
    @Test func toolsStartInTheRootFolder() throws {
        #expect(try ProcessRunner().run("/bin/pwd", ["-P"]) == "/\n")
    }

    @Test func macxStaysInTheUsersFolder() throws {
        let before = FileManager.default.currentDirectoryPath
        _ = try ProcessRunner().run("/usr/bin/true", [])
        #expect(FileManager.default.currentDirectoryPath == before)
        // Relative paths the user typed still resolve against their folder, on this thread too.
        #expect(URL(fileURLWithPath: "x").deletingLastPathComponent().path == URL(fileURLWithPath: before).path)
        var here = stat()
        var there = stat()
        #expect(stat(".", &here) == 0 && stat(before, &there) == 0 && here.st_ino == there.st_ino)
    }
}
