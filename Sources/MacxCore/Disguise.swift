import Foundation

// MARK: - What the bytes are

/// What a file really is, from its first bytes (and, for disk images, its last 512). Magic numbers are stable facts
/// of each format, so this never depends on the name. Research: research/sharper-checks/RESEARCH.md.
public enum ContentKind: String, Sendable {
    case machO, script, pdf, png, jpeg, gif, ole, rtf, html, zip, gzip, xar, diskImage, plist, appleScript, text, unknown

    public static func sniff(head: Data, tail: Data = Data()) -> ContentKind {
        let b = [UInt8](head.prefix(64))
        func starts(_ m: [UInt8]) -> Bool { b.starts(with: m) }
        func starts(_ s: String) -> Bool { b.starts(with: Array(s.utf8)) }
        let thin: [[UInt8]] = [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE]]
        if thin.contains(where: starts) { return .machO }
        // Universal binaries share CAFEBABE with Java class files; a universal one has a small architecture count after it
        // (a class file has its version there, 45 or more), which is how `file` tells them apart.
        if starts([0xCA, 0xFE, 0xBA, 0xBE]) || starts([0xCA, 0xFE, 0xBA, 0xBF]), b.count >= 8 {
            let count = b[4...7].reduce(0) { $0 << 8 | Int($1) }
            if (1..<20).contains(count) { return .machO }
        }
        if starts("#!") { return .script }
        if starts("%PDF-") { return .pdf }
        if starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts("GIF87a") || starts("GIF89a") { return .gif }
        if starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return .ole }
        if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) { return .zip }
        if starts([0x1F, 0x8B]) { return .gzip }
        if starts("xar!") { return .xar }
        if starts("bplist0") { return .plist }
        if starts("FasdUAS") { return .appleScript }
        if starts("{\\rtf") { return .rtf }
        // A UDIF disk image keeps its "koly" block in the last 512 bytes.
        if tail.count >= 512, tail.suffix(512).starts(with: Array("koly".utf8)) { return .diskImage }
        guard !head.isEmpty, !head.contains(0), String(data: head, encoding: .utf8) != nil else { return .unknown }
        let start = String(decoding: head.prefix(512), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if start.hasPrefix("<!doctype html") || start.hasPrefix("<html") { return .html }
        return .text
    }

    /// Reads the first 4 KB and the last 512 bytes. Nil when the file can't be read.
    public static func of(_ url: URL) -> ContentKind? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4096)) ?? Data()
        var tail = Data()
        if let end = try? handle.seekToEnd(), end >= 512 {
            try? handle.seek(toOffset: end - 512)
            tail = (try? handle.read(upToCount: 512)) ?? Data()
        }
        return sniff(head: head, tail: tail)
    }
}

// MARK: - Disguises in a checked file

/// Files that open something else: a bookmark's link, or a Terminal settings file's command.
public enum OpenerFile {
    public static let bookmarkExtensions: Set<String> = ["webloc", "inetloc", "fileloc"]
    public static let terminalExtensions: Set<String> = ["terminal", "term"]

    static func plist(_ url: URL) -> [String: Any]? {
        regularFileData(url, max: 1 << 20).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    }

    /// A `file:` link to an app, installer, script or program, or to anything on another disk (`/Volumes/…`).
    static func opensSomethingThatRuns(_ link: String) -> Bool {
        guard let path = URL(string: link)?.path, !path.isEmpty else { return true }  // can't tell: assume the worst
        let ext = (path as NSString).pathExtension.lowercased()
        if FileExtensions.runnable.contains(ext) || ext == "dmg" || path.hasPrefix("/Volumes/") { return true }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// The link in a `.webloc`, `.inetloc` or `.fileloc` (a plist with a `URL` key).
    public static func bookmarkLink(_ url: URL) -> String? {
        (plist(url)?["URL"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Commands a `.terminal` (or older `.term`) file runs when it's opened. Terminal keeps the profile's "Run command" as
    /// `CommandString`; the older `.term` format used `ExecutionString`, sometimes inside a `WindowSettings` list.
    public static func terminalCommands(_ url: URL) -> [String] {
        guard let root = plist(url) else { return [] }
        let dicts = [root] + ((root["WindowSettings"] as? [[String: Any]]) ?? [])
        return dicts.flatMap { d in ["CommandString", "ExecutionString"].compactMap { d[$0] as? String } }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

extension FileChecker {
    /// The file is not what its name says: a program or script with a document's extension, a bookmark to a local file
    /// or to Script Editor, a Terminal file that runs a command.
    func disguiseFindings(_ url: URL, kind: FileKind) -> [CheckFinding] {
        var out: [CheckFinding] = []
        func add(_ rule: String, _ severity: Severity, _ title: String, _ detail: String? = nil) {
            out.append(CheckFinding(rule: rule, severity: severity, title: title, detail: detail))
        }
        let ext = url.pathExtension.lowercased()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return [] }

        if FileExtensions.passive.contains(ext), let content = ContentKind.of(url) {
            switch content {
            case .machO:
                add("program-named-as-document", .high, "It's a program, named like a .\(ext)")
            case .script:
                let runs = FileManager.default.isExecutableFile(atPath: url.path)
                add(
                    "script-named-as-document", runs ? .high : .medium,
                    "It's a script, named like a .\(ext)" + (runs ? ", and it's set to run" : ""))
            case .xar, .diskImage, .appleScript:
                add("archive-named-as-document", .medium, "It's \(content.label), named like a .\(ext)")
            case .zip, .gzip:
                // Word, Pages and EPUB files are zip files inside.
                if !FileExtensions.zipDocuments.contains(ext) {
                    add("archive-named-as-document", .medium, "It's \(content.label), named like a .\(ext)")
                }
            default: break
            }
        }

        if OpenerFile.bookmarkExtensions.contains(ext), let link = OpenerFile.bookmarkLink(url) {
            let scheme = link.split(separator: ":", maxSplits: 1).first.map { $0.lowercased() }
            if scheme == "file" {
                // A bookmark to a local page or document is ordinary (Safari makes one when you drag a local page).
                let runs = OpenerFile.opensSomethingThatRuns(link)
                add(
                    "link-file-to-local", runs ? .high : .low,
                    runs ? "A bookmark file that opens an app or script on this Mac" : "A bookmark file that opens a file on this Mac", link
                )
            } else if scheme == "applescript" {
                // Read from the parsed link: in an XML file the text has `&amp;`, which the text scan can't match.
                if CommandPatterns.match(link).contains(.opensScriptEditor) {
                    add("opens-script-editor", .high, "Opens Script Editor with a script already typed in", String(link.prefix(300)))
                }
            } else {
                out += linkFindings(link)
            }
        }

        if OpenerFile.terminalExtensions.contains(ext) {
            let commands = OpenerFile.terminalCommands(url)
            if !commands.isEmpty {
                add(
                    "terminal-file-runs-command", .medium, "A Terminal settings file that runs a command when it's opened",
                    commands.map { String($0.prefix(200)) }.joined(separator: "\n"))
                // An XML plist was already read as text; a binary one wasn't.
                if kind != .text { out += commands.flatMap { scan(text: $0) } }
            }
        }
        return out
    }
}

extension ContentKind {
    var label: String {
        switch self {
        case .xar: "an installer package"
        case .diskImage: "a disk image"
        case .appleScript: "a compiled AppleScript"
        case .zip: "a zip archive"
        case .gzip: "a gzip archive"
        default: rawValue
        }
    }
}

// MARK: - What the name says

/// Extensions by what opening the file does.
public enum FileExtensions {
    /// Opens in a viewer and never runs: what a disguise pretends to be.
    public static let documents: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "txt", "md", "csv", "pages", "numbers", "key", "odt", "ods",
        "odp", "epub",
    ]
    public static let images: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff", "svg"]
    public static let media: Set<String> = ["mp3", "mp4", "mov", "m4a", "m4v", "wav", "avi", "mkv"]
    public static var passive: Set<String> { documents.union(images).union(media) }
    /// Documents that really are zip files inside.
    public static let zipDocuments: Set<String> = ["docx", "xlsx", "pptx", "pages", "numbers", "key", "odt", "ods", "odp", "epub"]
    /// Runs something when it's opened.
    public static let runnable: Set<String> = [
        "app", "pkg", "mpkg", "command", "tool", "terminal", "scpt", "scptd", "applescript", "sh", "zsh", "bash", "py", "rb", "pl",
        "workflow", "jar",
    ]
}

/// Names that lie about what the file is. Each rule is a fact about the characters in the name, not a guess.
public enum NameCheck {
    /// Overrides reverse what's shown after them (Finder shows `photo<RLO>gpj.app` as "photoppa.jpg"). Embeddings, isolates
    /// and direction marks don't reverse Latin text and are normal around Arabic and Hebrew names and phone numbers.
    static let directionControls: Set<Unicode.Scalar> = Set([0x202D, 0x202E].compactMap(Unicode.Scalar.init))
    static let directionMarks: Set<Unicode.Scalar> = Set(
        ([0x202A, 0x202B, 0x202C, 0x200E, 0x200F, 0x061C] + Array(0x2066...0x2069)).compactMap(Unicode.Scalar.init))
    /// Look like a full stop.
    static let fakeDots: Set<Unicode.Scalar> = Set(
        [0x2024, 0xFF0E, 0xFE52, 0x0701, 0x0702, 0xA4F8, 0x3002].compactMap(Unicode.Scalar.init))
    /// Look like a slash, which a name can't contain.
    static let fakeSlashes: Set<Unicode.Scalar> = Set([0x2215, 0x2044, 0x29F8, 0xFF0F, 0x1735].compactMap(Unicode.Scalar.init))
    /// Invisible on screen.
    static let invisible: Set<Unicode.Scalar> = Set([0x2060, 0xFEFF, 0x180E, 0x00AD, 0x3164, 0x2800].compactMap(Unicode.Scalar.init))
    /// Joiners and the zero-width space: needed inside emoji and Persian, Indic and Thai words, so they only count between
    /// plain ASCII characters.
    static let joiners: Set<Unicode.Scalar> = Set([0x200B, 0x200C, 0x200D].compactMap(Unicode.Scalar.init))
    /// Cyrillic and Greek letters drawn like Latin ones.
    static let lookAlikes: Set<Character> = Set(
        "аеорсухіјѕԁԛԝүһӏвкмнтАВЕКМНОРСТХІЈЅ" + "αονρτυικΑΒΕΖΗΙΚΜΝΟΡΤΥΧ")

    public static func findings(_ name: String) -> [CheckFinding] {
        var out: [CheckFinding] = []
        func add(_ rule: String, _ severity: Severity, _ title: String) {
            out.append(CheckFinding(rule: rule, severity: severity, title: title, detail: shown(name)))
        }
        let scalars = Array(name.unicodeScalars)
        if scalars.contains(where: directionControls.contains) {
            add("name-direction-trick", .high, "Its name has a hidden character that flips how the end of the name is shown")
        }
        if hasFakeDotBeforeExtension(scalars) {
            add("name-fake-dot", .high, "Its name uses a look-alike dot to fake a file type")
        }
        if hasFakeSlash(scalars) {
            add("name-fake-slash", .medium, "Its name has a look-alike slash (real names can't contain one)")
        }
        if hasInvisible(scalars) {
            add("name-hidden-characters", .medium, "Its name has invisible characters")
        }
        if hasLookAlikeLetters(name) {
            add("name-look-alike-letters", .medium, "Its name mixes Latin letters with Cyrillic or Greek ones that look the same")
        }
        if let (shownAs, severity) = doubleExtension(name) {
            add("double-extension", severity, "Its name ends like a .\(shownAs), but it isn't one")
        }
        return out
    }

    /// The name with every unusual character spelled out, so the detail shows what's really there.
    static func shown(_ name: String) -> String {
        name.unicodeScalars.map { s in
            let hidden = directionControls.contains(s) || directionMarks.contains(s) || invisible.contains(s) || joiners.contains(s)
            return hidden ? String(format: "<U+%04X>", s.value) : String(s)
        }.joined()
    }

    static func hasFakeDotBeforeExtension(_ s: [Unicode.Scalar]) -> Bool {
        let known = FileExtensions.passive.union(FileExtensions.runnable).union(["dmg", "zip", "iso"])
        for (i, c) in s.enumerated() where fakeDots.contains(c) {
            var word = ""
            var j = i + 1
            while j < s.count, s[j].isASCII, CharacterSet.alphanumerics.contains(s[j]) {
                word.unicodeScalars.append(s[j])
                j += 1
            }
            let ends = j == s.count || s[j] == "." || CharacterSet.whitespaces.contains(s[j])
            if ends, known.contains(word.lowercased()) { return true }
        }
        return false
    }

    /// A fraction slash between digits is a fraction (`1⁄2 cup`), not a fake path.
    static func hasFakeSlash(_ s: [Unicode.Scalar]) -> Bool {
        s.indices.contains { i in
            guard fakeSlashes.contains(s[i]) else { return false }
            let digits =
                i > 0 && i + 1 < s.count && CharacterSet.decimalDigits.contains(s[i - 1]) && CharacterSet.decimalDigits.contains(s[i + 1])
            return !(s[i] == "\u{2044}" && digits)
        }
    }

    static func hasInvisible(_ s: [Unicode.Scalar]) -> Bool {
        for (i, c) in s.enumerated() {
            if invisible.contains(c) { return true }
            if joiners.contains(c), i > 0, i + 1 < s.count, s[i - 1].isASCII, s[i + 1].isASCII { return true }
        }
        return false
    }

    static func hasLookAlikeLetters(_ name: String) -> Bool {
        for word in name.split(whereSeparator: { !$0.isLetter }) {
            let latin = word.contains { $0.isASCII && $0.isLetter }
            if latin, word.contains(where: lookAlikes.contains) { return true }
        }
        return false
    }

    /// `invoice.pdf.app`, `cv.docx.scpt`, `invoice.pdf      .app`: a runnable file (or a disk image) named like a document.
    /// `photo.jpg.zip` is what Finder's Compress makes, so archives don't count.
    static func doubleExtension(_ name: String) -> (String, Severity)? {
        let ext = (name as NSString).pathExtension.lowercased()
        let severity: Severity
        if FileExtensions.runnable.contains(ext) {
            severity = .high
        } else if ext == "dmg" {
            severity = .medium
        } else {
            return nil
        }
        let stem = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
        let inner = (stem as NSString).pathExtension.lowercased()
        guard FileExtensions.passive.contains(inner) else { return nil }
        return (inner, severity)
    }
}
