import Foundation

/// Turns the light chamber's strace output into the events the chamber judge reads. The log comes from the
/// guest, so it's untrusted: anything that doesn't parse is skipped and counted, never followed.
///
/// Expected command: `strace -f -y -ttt -qq -s 4096 -e trace=` + `traceSyscalls`. `-y` names each file handle
/// (`3</Users/chamber/Library>`, `AT_FDCWD</tmp>`), so paths relative to a folder or the working folder resolve.
/// Lines: `PID EPOCH.MICROS syscall(args) = result`, plus `<unfinished ...>` / `<... name resumed>` pairs and
/// `+++ exited with N +++`.
public enum StraceLog {
    /// The syscalls the guest agent traces, for both chamber architectures. Intel (x86_64) programs open files with
    /// the old `open` and `creat`, which arm64 lacks; `?` tells strace to skip a name the architecture doesn't have
    /// instead of refusing to start.
    public static let traceSyscalls =
        "execve,openat,?open,?creat,?rename,renameat,renameat2,connect,clone,clone3,?fork,?vfork,chdir,fchdir"

    public struct Parsed: Sendable {
        public var events: [ESEvent]
        public var skipped: Int
    }

    public static func parse(_ text: String, maxLineBytes: Int = ChamberLog.maxLineBytes) -> Parsed {
        var events: [ESEvent] = []
        var skipped = 0
        var pending: [Int: String] = [:]
        var parent: [Int: Int] = [:]
        var exe: [Int: String] = [:]
        /// Each process's working folder, as `-y` last showed it.
        var cwd: [Int: String] = [:]
        func resolve(_ path: String, handle: String?, pid: Int) -> String {
            guard !path.hasPrefix("/") else { return path }
            if let h = handle, let dir = Self.handlePath(h) {
                if h.hasPrefix("AT_FDCWD") { cwd[pid] = dir }
                return Self.joined(dir, path)
            }
            return cwd[pid].map { Self.joined($0, path) } ?? path
        }

        func process(_ pid: Int) -> ESProcessInfo {
            ESProcessInfo(path: exe[pid] ?? "", pid: pid, ppid: parent[pid], isPlatform: false, teamID: nil, signingID: nil)
        }

        // Any line ending: the VM console writes "\r\n", which Swift sees as a single Character.
        for raw in text.split(whereSeparator: \.isNewline) {
            guard raw.utf8.count <= maxLineBytes, let (pid, time, rest0) = header(raw) else {
                skipped += 1
                continue
            }
            var rest = rest0
            if rest.hasPrefix("+++ exited with") || rest.hasPrefix("+++ killed by") {
                var e = ESEvent(kind: "exit", process: process(pid))
                e.time = time
                events.append(e)
                continue
            }
            if rest.hasPrefix("---") { continue }  // signal notes
            if rest.hasSuffix(" <unfinished ...>") {
                pending[pid] = String(rest.dropLast(" <unfinished ...>".count))
                continue
            }
            if rest.hasPrefix("<... "), let close = rest.range(of: " resumed>") {
                guard let start = pending.removeValue(forKey: pid) else {
                    skipped += 1
                    continue
                }
                rest = start + rest[close.upperBound...]
            }
            guard let call = Call(rest) else {
                skipped += 1
                continue
            }
            var e: ESEvent?
            switch call.name {
            case "clone", "clone3", "fork", "vfork":
                guard call.result > 0 else { break }
                let child = Int(call.result)
                parent[child] = pid
                if let dir = cwd[pid], cwd[child] == nil { cwd[child] = dir }
                // The fork itself, so a child that only forks (a subshell) still links its children to the sample.
                var f = ESEvent(kind: "fork", process: process(pid))
                f.target = ESProcessInfo(path: exe[pid] ?? "", pid: child, ppid: pid, isPlatform: false, teamID: nil, signingID: nil)
                e = f
            case "execve":
                // ENOEXEC: a script without a #! line; the shell then runs it itself, so it ran all the same.
                guard call.result == 0 || call.errno == "ENOEXEC", let raw = call.string(0) else { break }
                let path = resolve(raw, handle: nil, pid: pid)
                exe[pid] = path
                var x = ESEvent(kind: "exec", process: process(pid))
                x.target = ESProcessInfo(path: path, pid: pid, ppid: parent[pid], isPlatform: false, teamID: nil, signingID: nil)
                x.args = call.strings(1)
                e = x
            case "chdir", "fchdir":
                guard call.result == 0 else { break }
                if call.name == "chdir", let raw = call.string(0) {
                    cwd[pid] = resolve(raw, handle: nil, pid: pid)
                } else if let h = call.args.first, let dir = Self.handlePath(h) {
                    cwd[pid] = dir
                }
            case "openat", "open", "creat":
                // openat(dirfd, path, flags), open(path, flags), creat(path, mode): creat always creates.
                let at = call.name == "openat" ? 1 : 0
                guard let raw = call.string(at) else { break }
                let asked = resolve(raw, handle: at == 1 ? call.args.first : nil, pid: pid)
                guard call.result >= 0 else { break }
                // -y names the file the new handle really is: through links, so a link to bait reads as the bait.
                let path = call.resultPath ?? asked
                var o = ESEvent(kind: "open", process: process(pid))
                o.filePath = path
                o.time = time
                events.append(o)
                if call.name == "creat" || (call.args.count > at + 1 ? call.args[at + 1] : "").contains("O_CREAT") {
                    var c = ESEvent(kind: "create", process: process(pid))
                    c.filePath = path
                    e = c
                }
            case "rename", "renameat", "renameat2":
                guard call.result == 0 else { break }
                let (rawFrom, rawTo) = call.name == "rename" ? (call.string(0), call.string(1)) : (call.string(1), call.string(3))
                guard let rawFrom, let rawTo else { break }
                let named = call.name != "rename"
                let from = resolve(rawFrom, handle: named ? call.args.first : nil, pid: pid)
                let to = resolve(rawTo, handle: named && call.args.count > 2 ? call.args[2] : nil, pid: pid)
                var r = ESEvent(kind: "rename", process: process(pid))
                r.sourcePath = from
                r.filePath = to
                e = r
            case "connect":
                guard let endpoint = call.args.count > 1 ? Self.endpoint(call.args[1]) : nil else { break }
                var c = ESEvent(kind: "connect", process: process(pid))
                c.filePath = endpoint
                e = c
            default:
                break
            }
            if var e {
                e.time = time
                events.append(e)
            }
        }
        // A child's first lines can come before its parent's clone result: give them their parent afterwards.
        for i in events.indices {
            if let pid = events[i].process?.pid, events[i].process?.ppid == nil, let p = parent[pid] { events[i].process?.ppid = p }
            if let pid = events[i].target?.pid, events[i].target?.ppid == nil, let p = parent[pid] { events[i].target?.ppid = p }
        }
        return Parsed(events: events, skipped: skipped)
    }

    /// `PID EPOCH.MICROS rest`
    static func header(_ line: Substring) -> (Int, Date, String)? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 3, let pid = Int(parts[0]), parts[1].contains("."), let t = Double(parts[1]) else { return nil }
        return (pid, Date(timeIntervalSince1970: t), String(parts[2]))
    }

    /// `{sa_family=AF_INET, sin_port=htons(443), sin_addr=inet_addr("1.2.3.4")}` → "1.2.3.4:443"; IPv6 in brackets.
    static func endpoint(_ s: String) -> String? {
        let port = s.range(of: #"port=htons\((\d+)\)"#, options: .regularExpression).map { String(s[$0].dropFirst(11).dropLast()) }
        if s.contains("AF_INET6"), let r = s.range(of: #"inet_pton\(AF_INET6, "[^"]*""#, options: .regularExpression) {
            let ip = s[r].split(separator: "\"")[1]
            return "[\(ip)]:\(port ?? "?")"
        }
        if s.contains("AF_INET"), let r = s.range(of: #"inet_addr\("[^"]*"\)"#, options: .regularExpression) {
            let ip = s[r].split(separator: "\"")[1]
            return "\(ip):\(port ?? "?")"
        }
        return nil
    }

    /// The folder `-y` printed for a handle: `3</Users/chamber/Library>` or `AT_FDCWD</tmp>`.
    static func handlePath(_ arg: String) -> String? {
        guard let lt = arg.firstIndex(of: "<"), arg.hasSuffix(">") else { return nil }
        let inner = String(arg[arg.index(after: lt)..<arg.index(before: arg.endIndex)])
        guard inner.hasPrefix("/"), let path = cString("\"" + inner + "\"") else { return nil }
        return path
    }

    /// `dir` + `rel`, with `.` and `..` worked out as text (nothing on this Mac is looked at).
    static func joined(_ dir: String, _ rel: String) -> String {
        var parts: [Substring] = []
        for p in (dir + "/" + rel).split(separator: "/") {
            if p == "." { continue }
            if p == ".." {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(p)
        }
        return "/" + parts.joined(separator: "/")
    }

    /// One syscall: `name(arg, arg, ...) = result [ERRNO (text)]`, arguments split at the top level.
    struct Call {
        var name: String
        var args: [String]
        var result: Int64
        /// For a failed call: `ENOENT`, `ENOEXEC`, ...
        var errno: String?
        /// What -y printed for a returned handle: `= 3</Users/chamber/Library/Keychains/login.keychain-db>`.
        var resultPath: String?

        init?(_ s: String) {
            guard let open = s.firstIndex(of: "("), let close = Self.closingParen(s, from: open) else { return nil }
            name = String(s[..<open])
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
            // strace pads short calls with spaces so results line up: `chdir("/tmp")   = 0`.
            let after = s[s.index(after: close)...].drop { $0 == " " }
            guard after.hasPrefix("= ") else { return nil }
            let tail = after.dropFirst(2)
            let number = tail.prefix { $0 == "-" || $0.isNumber }
            guard let r = Int64(number) else { return nil }
            result = r
            errno = r < 0 ? tail.split(separator: " ").dropFirst().first.map(String.init) : nil
            let rest = tail.dropFirst(number.count)
            if r >= 0, rest.hasPrefix("<"), let end = rest.firstIndex(of: ">") {
                resultPath = StraceLog.handlePath(String(rest[...end]))
            }
            args = Self.split(String(s[s.index(after: open)..<close]))
        }

        /// The parenthesis that ends the arguments: outside quoted strings and outside -y's `<…>` (where strace
        /// escapes `<` and `>`, but not parentheses).
        static func closingParen(_ s: String, from open: String.Index) -> String.Index? {
            var depth = 0
            var inQuote = false
            var inHandle = false
            var escaped = false
            var i = open
            while i < s.endIndex {
                let ch = s[i]
                if inQuote {
                    if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inQuote = false }
                } else if inHandle {
                    if ch == ">" { inHandle = false }
                } else {
                    switch ch {
                    case "\"": inQuote = true
                    case "<": inHandle = true
                    case "(", "[", "{": depth += 1
                    case ")", "]", "}":
                        depth -= 1
                        if depth == 0, ch == ")" { return i }
                    default: break
                    }
                }
                i = s.index(after: i)
            }
            return nil
        }

        func string(_ i: Int) -> String? { i < args.count ? StraceLog.cString(args[i]) : nil }
        func strings(_ i: Int) -> [String] {
            guard i < args.count, args[i].hasPrefix("["), args[i].hasSuffix("]") else { return [] }
            return Self.split(String(args[i].dropFirst().dropLast())).compactMap(StraceLog.cString)
        }

        /// Splits at commas outside quotes and brackets.
        static func split(_ s: String) -> [String] {
            var out: [String] = []
            var cur = ""
            var depth = 0
            var inQuote = false
            var inHandle = false
            var escaped = false
            for ch in s {
                if inQuote {
                    cur.append(ch)
                    if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inQuote = false }
                    continue
                }
                if inHandle {
                    cur.append(ch)
                    if ch == ">" { inHandle = false }
                    continue
                }
                switch ch {
                case "<":
                    inHandle = true
                    cur.append(ch)
                case "\"":
                    inQuote = true
                    cur.append(ch)
                case "[", "{", "(":
                    depth += 1
                    cur.append(ch)
                case "]", "}", ")":
                    depth -= 1
                    cur.append(ch)
                case "," where depth == 0:
                    out.append(cur.trimmingCharacters(in: .whitespaces))
                    cur = ""
                default: cur.append(ch)
                }
            }
            let last = cur.trimmingCharacters(in: .whitespaces)
            if !last.isEmpty { out.append(last) }
            return out
        }
    }

    /// A C string literal as strace prints it, with \n \t \" \\ \ooo \xHH escapes; a trailing `...` means cut off.
    static func cString(_ token: String) -> String? {
        var t = Substring(token)
        if t.hasSuffix("...") { t = t.dropLast(3) }
        guard t.count >= 2, t.first == "\"", t.last == "\"" else { return nil }
        let body = Array(t.dropFirst().dropLast().utf8)
        var bytes: [UInt8] = []
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: b - 48
            case 97...102: b - 87
            case 65...70: b - 55
            default: nil
            }
        }
        while i < body.count {
            let b = body[i]
            guard b == 92, i + 1 < body.count else {
                bytes.append(b)
                i += 1
                continue
            }
            let n = body[i + 1]
            switch n {
            case 110:
                bytes.append(10)
                i += 2  // \n
            case 116:
                bytes.append(9)
                i += 2  // \t
            case 114:
                bytes.append(13)
                i += 2  // \r
            case 118:
                bytes.append(11)
                i += 2  // \v
            case 102:
                bytes.append(12)
                i += 2  // \f
            case 120:  // \xHH
                var v: UInt8 = 0
                var j = i + 2
                while j < body.count, j < i + 4, let h = hex(body[j]) {
                    v = v &* 16 &+ h
                    j += 1
                }
                bytes.append(v)
                i = j
            case 48...55:  // \ooo
                var v = 0
                var j = i + 1
                while j < body.count, j < i + 4, (48...55).contains(body[j]) {
                    v = v * 8 + Int(body[j] - 48)
                    j += 1
                }
                bytes.append(UInt8(truncatingIfNeeded: v))
                i = j
            default:
                bytes.append(n)
                i += 2  // \" \\ and anything else
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
