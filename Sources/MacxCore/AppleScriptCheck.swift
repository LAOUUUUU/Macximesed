import Foundation

/// Tricks that hide what a script does from someone reading it: code pushed below a screenful of blank lines or far to the
/// right, and AppleScript written as raw Apple-event codes or hex data. Odyssey, MacSync and PamStealer ship `.scpt` files
/// that do this and ask you to press Run in Script Editor. Research: research/sharper-checks/RESEARCH.md.
public enum ScriptDisguise {
    /// More blank lines than Script Editor or a terminal shows at once.
    static let paddingLines = 40
    /// More spaces than any window is wide.
    static let paddingSpaces = 200

    public static func findings(_ text: String, appleScript: Bool) -> [CheckFinding] {
        var out: [CheckFinding] = []
        // Windows (CRLF) and classic Mac (CR) line endings too, so padding can't hide behind them.
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.split(separator: "\n", omittingEmptySubsequences: false)
        if let n = codeAfterPadding(lines, appleScript: appleScript) {
            out.append(
                CheckFinding(
                    rule: "hidden-by-padding", severity: .high, title: "Hides code below a long run of blank lines",
                    detail: "line \(n + 1): \(lines[n].trimmingCharacters(in: .whitespaces).prefix(200))"))
        } else if let n = lines.firstIndex(where: { $0.range(of: "[ \\t]{\(paddingSpaces),}\\S", options: .regularExpression) != nil }) {
            let shown = lines[n].replacingOccurrences(of: "[ \\t]{20,}", with: " … ", options: .regularExpression)
            out.append(
                CheckFinding(
                    rule: "hidden-by-padding", severity: .high, title: "Hides code far to the right, past a long run of spaces",
                    detail: "line \(n + 1): \(shown.prefix(200))"))
        }
        if let n = lines.firstIndex(where: { $0.range(of: rawCodes, options: .regularExpression) != nil }) {
            out.append(
                CheckFinding(
                    rule: "raw-apple-event", severity: .high,
                    title: "Writes AppleScript as raw codes so a reader doesn't see what it runs",
                    detail: "line \(n + 1): \(lines[n].trimmingCharacters(in: .whitespaces).prefix(200))"))
        }
        return out
    }

    /// `«event sysoexec»` is `do shell script`: Standard Additions always show by name, so a raw code is written that way
    /// on purpose. `«data utxt…»` is text spelled out as hex.
    static let rawCodes = #"«event syso[A-Za-z]{4}»|«data (?:utxt|TEXT|utf8)[0-9A-Fa-f]{8,}»"#

    /// The line of code that follows at least `paddingLines` blank lines. In AppleScript, comment lines between them don't
    /// break the run (attackers mix them in) but don't count either, so a long comment header is never padding.
    static func codeAfterPadding(_ lines: [Substring], appleScript: Bool) -> Int? {
        var blanks = 0
        for (i, raw) in lines.enumerated() {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                blanks += 1
                continue
            }
            if appleScript, t.hasPrefix("--") || t.hasPrefix("#") || t.hasPrefix("(*") && t.hasSuffix("*)") { continue }
            if blanks >= paddingLines { return i }
            blanks = 0
        }
        return nil
    }
}

extension FileChecker {
    /// A compiled AppleScript (or an AppleScript app's main.scpt), decompiled with macOS's osadecompile and read. One saved
    /// run-only can't be decompiled, so what it does stays unknown.
    func appleScriptFindings(_ file: URL, downloaded: Bool) -> [CheckFinding] {
        guard let out = ProcessRunner.capture("/usr/bin/osadecompile", [file.path]), out.status == 0 else {
            return [
                downloaded
                    ? CheckFinding(
                        rule: "run-only-applescript-downloaded", severity: .medium,
                        title: "A compiled AppleScript saved so it can't be read, and it was downloaded")
                    : CheckFinding(
                        rule: "run-only-applescript", severity: .medium, title: "A compiled AppleScript saved so it can't be read")
            ]
        }
        return scan(text: out.stdout) + ScriptDisguise.findings(out.stdout, appleScript: true)
    }
}
