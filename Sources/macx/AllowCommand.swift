import ArgumentParser
import Darwin
import Foundation
import MacxCore

/// `macx allow PATH` (Lao, 2026-12-02: an unsigned game kept being quarantined). You trust this download, so the
/// Downloads watch leaves it alone. It's remembered by what's inside it, so a changed copy is checked again.
struct Allow: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Trust a download (a file, folder or app): the Downloads watch won't quarantine it.",
        discussion: """
            It's remembered by what's inside it (each file's SHA-256), so the same thing downloaded or unpacked again is left alone, and a changed copy (an update, or anything added inside) is checked again. Opening it is still up to macOS: an app without an Apple developer ID needs System Settings > Privacy & Security > Open Anyway the first time.
            """
    )

    @Argument(help: "The file, folder or app.") var path: String

    func run() throws {
        guard geteuid() != 0 else { throw UserError("Run it without sudo: the list of trusted downloads is yours.") }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { throw UserError("Nothing at \(path).") }
        guard let report = DownloadWatch.standardCheck(url) else { throw UserError("Couldn't read \(path).") }
        guard DownloadWatch.allow(report, home: FileManager.default.homeDirectoryForCurrentUser) else {
            throw UserError("Nothing in \(url.lastPathComponent) could be hashed, so there's nothing to remember.")
        }
        print("Trusted \(url.lastPathComponent): the Downloads watch won't quarantine it again.")
        let verdict: String =
            switch report.verdict {
            case .ok: "Looks OK"
            case .partlyUnknown: "Looks OK so far"
            case .caution: "Be careful"
            case .dangerous: "DON'T OPEN THIS"
            }
        print("A changed copy (an update, or anything added inside) is checked again. What macx check says is unchanged: \(verdict).")
    }
}
