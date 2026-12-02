import Darwin
import Foundation

/// Detonation chamber, phase 2: the scripts inside an installer package, run in the chamber the way Installer
/// runs them (research/detonation-chamber/PHASE2.md). The package is only expanded on the Mac, never installed.
public struct PackageScript: Sendable, Equatable {
    public enum Phase: String, Sendable, Equatable { case preinstall, postinstall }
    public var phase: Phase
    /// Which component package it belongs to ("" for a flat package's own Scripts).
    public var component: String
    public var url: URL

    /// Installer's arguments: the package, where it installs, the target volume and the startup disk.
    public static func arguments(packagePath: String, destination: String) -> [String] { [packagePath, destination, "/", "/"] }
}

/// What a package puts in the chamber: its scripts folders, its payload's file list (as empty files) and a runner
/// that starts each script the way Installer does.
public struct ChamberPackagePlan: Sendable {
    public struct File: Sendable, Equatable {
        public var path: String
        public var data: Data
        public var mode: UInt32
    }

    /// The package's file name, made safe for the guest.
    public var packageName: String
    /// The scripts that run, every preinstall before every postinstall.
    public var scripts: [PackageScript]
    /// Scripts that can't run in Linux ("Tool.pkg/postinstall: A Mac program (Mach-O)").
    public var skipped: [String]
    /// The scripts folders, at their place in the guest (relative paths).
    public var files: [File]
    /// The payload's files, at their install place in the guest (relative paths), placed as empty files.
    public var payload: [String]
    /// The shell script the agent runs instead of a sample.
    public var runner: String

    public var packagePath: String { "\(ChamberImage.guestHome)/Downloads/\(packageName)" }

    /// For the report: which scripts ran, which couldn't, how many payload files were stood in for.
    public var summary: ChamberPackageSummary {
        ChamberPackageSummary(
            scripts: scripts.map { $0.component.isEmpty ? $0.phase.rawValue : "\($0.component)/\($0.phase.rawValue)" }, skipped: skipped,
            payloadFiles: payload.count)
    }
}

public struct ChamberPackageSummary: Sendable, Equatable {
    public var scripts: [String]
    public var skipped: [String]
    public var payloadFiles: Int
}

public enum ChamberPackage {
    /// Where Installer's sandbox is on a Mac: the scripts folders and INSTALLER_TEMP. Not under /tmp, which the
    /// agent mounts afresh.
    public static let sandbox = "/private/tmp/PKInstallSandbox.macx"
    public static let runnerPath = "/var/macx/run-package.sh"
    public static let maxPayloadFiles = 5000
    public static let maxScriptBytes = 20_000_000

    /// A flat package starts with the xar header.
    public static func isPackage(_ url: URL) -> Bool {
        guard let head = try? FileHandle(forReadingFrom: url).read(upToCount: 4) else { return false }
        return head == Data("xar!".utf8)
    }

    /// Scripts in a folder made by `pkgutil --expand`: `Scripts/` of a flat component package, or
    /// `<component>.pkg/Scripts/` of each component in a product archive.
    public static func scripts(inExpanded root: URL) -> [PackageScript] {
        components(root).flatMap { c in
            [PackageScript.Phase.preinstall, .postinstall].compactMap { phase -> PackageScript? in
                let u = folder(root, c).appendingPathComponent("Scripts").appendingPathComponent(phase.rawValue)
                var st = stat()
                guard lstat(u.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
                return PackageScript(phase: phase, component: c, url: u)
            }
        }
    }

    static func components(_ root: URL) -> [String] {
        let children = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
        return [""] + children.filter { $0.hasSuffix(".pkg") && !$0.hasPrefix("._") }
    }

    static func folder(_ root: URL, _ component: String) -> URL { component.isEmpty ? root : root.appendingPathComponent(component) }

    /// Every preinstall before every postinstall, as Installer orders the phases.
    public static func plan(
        expanded root: URL, packageName: String, maxScriptBytes: Int = ChamberPackage.maxScriptBytes,
        listBom: (URL) -> [String] = ChamberPackage.bomFiles
    ) -> ChamberPackagePlan {
        let name = ChamberImage.safeName(packageName)
        let pkgPath = "\(ChamberImage.guestHome)/Downloads/\(name)"
        var files: [ChamberPackagePlan.File] = []
        var payload: [String] = []
        var bytes = 0
        var destination: [String: String] = [:]
        var guestDir: [String: String] = [:]
        for c in components(root) {
            let base = folder(root, c)
            let dest = installLocation(base.appendingPathComponent("PackageInfo"))
            destination[c] = dest
            let dir = "\(sandbox.dropFirst())/Scripts/\(ChamberImage.safeName(c.isEmpty ? name : c))"
            guestDir[c] = dir
            for (rel, data, mode) in folderFiles(base.appendingPathComponent("Scripts"), budget: maxScriptBytes - bytes) {
                bytes += data.count
                files.append(.init(path: "\(dir)/\(rel)", data: data, mode: mode))
            }
            for entry in listBom(base.appendingPathComponent("Bom")) where payload.count < maxPayloadFiles {
                let parts = entry.split(separator: "/").filter { $0 != "." }
                guard !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0.hasPrefix("._") }) else { continue }
                let prefix = dest.split(separator: "/").joined(separator: "/")
                payload.append((prefix.isEmpty ? "" : prefix + "/") + parts.joined(separator: "/"))
            }
        }
        var runnable: [PackageScript] = []
        var skipped: [String] = []
        var lines = [
            "#!/bin/sh",
            "# macx chamber: the package's install scripts, run the way Installer runs them: as root, from their own folder,",
            "# with $1 the package, $2 where it installs, $3 the target volume and $4 the startup disk, and Installer's",
            "# environment. The payload's files are in place as empty files. Every script runs, even after one fails.",
            "export INSTALLER_TEMP=\(ChamberHint.shellWord(sandbox)) PACKAGE_PATH=\(ChamberHint.shellWord(pkgPath))",
            "mkdir -p \"$INSTALLER_TEMP\"",
        ]
        let all = scripts(inExpanded: root)
        for phase in [PackageScript.Phase.preinstall, .postinstall] {
            for s in all where s.phase == phase {
                let label = s.component.isEmpty ? s.phase.rawValue : "\(s.component)/\(s.phase.rawValue)"
                let head = (try? FileHandle(forReadingFrom: s.url).read(upToCount: 512)) ?? Data()
                let interpreter: String
                do {
                    guard case .script(let i) = try ChamberImage.kind(of: head, name: nil) else { continue }
                    interpreter = i
                } catch {
                    skipped.append("\(label): \((error as? ChamberImage.Problem).map(Self.what) ?? "\(error)")")
                    continue
                }
                runnable.append(s)
                let dest = destination[s.component] ?? "/"
                let args = PackageScript.arguments(packagePath: pkgPath, destination: dest).map(ChamberHint.shellWord)
                lines.append(
                    "(cd \(ChamberHint.shellWord("/" + (guestDir[s.component] ?? ""))) && SCRIPT_NAME=\(s.phase.rawValue) DSTROOT=\(ChamberHint.shellWord(dest)) DSTVOLUME=/ \(interpreter) ./\(s.phase.rawValue) \(args.joined(separator: " ")))"
                )
            }
        }
        lines.append("exit 0")
        return ChamberPackagePlan(
            packageName: name, scripts: runnable, skipped: skipped, files: files, payload: payload,
            runner: lines.joined(separator: "\n") + "\n")
    }

    static func what(_ p: ChamberImage.Problem) -> String {
        switch p {
        case .cantRunHere(let what): what
        }
    }

    /// `install-location` from PackageInfo when it's a plain absolute path, else "/".
    static func installLocation(_ packageInfo: URL) -> String {
        guard let text = try? String(contentsOf: packageInfo, encoding: .utf8),
            let r = text.range(of: #"install-location="([^"]*)""#, options: .regularExpression)
        else { return "/" }
        let value = String(text[r].dropFirst("install-location=\"".count).dropLast())
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._- ")
        guard value.hasPrefix("/"), value.count <= 256, value.unicodeScalars.allSatisfy(safe.contains),
            !value.split(separator: "/").contains(where: { $0 == ".." })
        else { return "/" }
        return value
    }

    /// The regular files in a folder, with paths relative to it and their modes; links aren't followed and macOS's
    /// AppleDouble files (`._name`) are left out.
    /// Files whose size (from `lstat`, before anything is read) would go over `budget` are left out.
    static func folderFiles(_ dir: URL, budget: Int) -> [(String, Data, UInt32)] {
        guard let walker = FileManager.default.enumerator(atPath: dir.path) else { return [] }
        var out: [(String, Data, UInt32)] = []
        var left = budget
        for rel in ((walker.allObjects as? [String]) ?? []).prefix(10_000).sorted() {
            guard !rel.split(separator: "/").contains(where: { $0.hasPrefix("._") }) else { continue }
            let full = dir.appendingPathComponent(rel).path
            var st = stat()
            guard lstat(full, &st) == 0, st.st_mode & S_IFMT == S_IFREG, Int(st.st_size) <= left,
                let d = FileManager.default.contents(atPath: full), d.count <= left
            else { continue }
            left -= d.count
            out.append((rel, d, UInt32(st.st_mode) & 0o777))
        }
        return out
    }

    /// The payload's files from a component's Bom (`lsbom -s -f`): read only, nothing is unpacked.
    public static let bomFiles: @Sendable (URL) -> [String] = { bom in
        // A Bom over 64 MB lists far more than the 5000 files placed; lsbom's output would all sit in memory.
        guard let size = (try? FileManager.default.attributesOfItem(atPath: bom.path))?[.size] as? Int, size <= 64_000_000,
            let out = try? ProcessRunner(timeout: 60).run("/usr/bin/lsbom", ["-s", "-f", bom.path])
        else { return [] }
        return out.split(whereSeparator: \.isNewline).prefix(maxPayloadFiles * 2).map(String.init)
    }

    /// `pkgutil --expand` into a new folder. Reads the archive only; nothing in it runs.
    public static func expand(_ pkg: URL, into dir: URL, runner: CommandRunner = ProcessRunner(timeout: 60)) throws {
        _ = try runner.run("/usr/sbin/pkgutil", ["--expand", pkg.path, dir.path])
    }
}
