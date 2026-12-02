import Darwin
import Foundation

/// Builds the light chamber's initramfs for one run: the unpacked Alpine system, a fake Mac home with bait
/// files, stand-ins for Mac-only commands, the start-up script (the agent) and the pinned sample.
public enum ChamberImage {
    public static let guestHome = "/Users/chamber"
    /// What the stand-in password boxes "type", so a stealer carries on and shows what it does with it.
    public static let canaryPassword = "macx-canary-password"
    /// Where the stand-ins write down what a script asked for (requests, sleeps) and where strace writes, outside
    /// /tmp so a script that cleans up its temp files doesn't wipe the record.
    public static let recordsDir = "/var/macx/records"
    /// Answers the host fetched for `--follow`: numbered files and an index of the URLs they answer.
    public static let answersDir = "/var/macx/answers"

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case cantRunHere(String)

        public var description: String {
            switch self {
            case .cantRunHere(let what): "\(what) can't run in the light chamber (it runs scripts, in Linux). The file checks still apply."
            }
        }
    }

    public enum Kind: Equatable, Sendable { case script(interpreter: String) }

    /// Shell, Python and Perl scripts run; Mac programs, compiled AppleScript and languages the chamber doesn't have
    /// don't. Without a #! line, a `.py` or `.pl` name picks the interpreter, and anything else runs in zsh (macOS's
    /// shell).
    public static func kind(of data: Data, name: String? = nil) throws -> Kind {
        let b = [UInt8](data.prefix(8))
        let machO: [[UInt8]] = [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE], [0xFE, 0xED, 0xFA, 0xCF]]
        if b.count >= 4, machO.contains(Array(b.prefix(4))) { throw Problem.cantRunHere("A Mac program (Mach-O)") }
        if data.starts(with: Data("FasdUAS".utf8)) { throw Problem.cantRunHere("Compiled AppleScript") }
        let firstLine = String(decoding: data.prefix(256), as: UTF8.self).split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        guard firstLine.hasPrefix("#!") else {
            switch ((name ?? "") as NSString).pathExtension.lowercased() {
            case "py": return .script(interpreter: "/usr/bin/python3")
            case "pl", "pm": return .script(interpreter: "/usr/bin/perl")
            default: return .script(interpreter: "/bin/zsh")
            }
        }
        let words = firstLine.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).map(String.init)
        var program = (words.first ?? "") as NSString
        if program.lastPathComponent == "env" {
            // `env -S python3 -u` and `env python3`: the first word that isn't an option.
            program = (words.dropFirst().first { !$0.hasPrefix("-") } ?? "") as NSString
        }
        let tool = program.lastPathComponent
        switch tool {
        case "sh": return .script(interpreter: "/bin/sh")
        case "bash": return .script(interpreter: "/bin/bash")
        case "zsh": return .script(interpreter: "/bin/zsh")
        case "perl": return .script(interpreter: "/usr/bin/perl")
        default:
            // python, python3, python3.12: macOS has had only Python 3 since 12.3.
            if tool == "python" || tool.hasPrefix("python3") { return .script(interpreter: "/usr/bin/python3") }
            if tool.hasPrefix("perl5") { return .script(interpreter: "/usr/bin/perl") }
            throw Problem.cantRunHere("A \(tool) script")
        }
    }

    public static func safeName(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
        let cleaned = String(base.map { $0.isLetter || $0.isNumber || ".-_".contains($0) ? $0 : "_" }).prefix(80)
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "sample" : String(cleaned)
    }

    /// `package`: the sample is an installer package; its scripts run through the plan's runner instead.
    public static func build(
        rootfs: URL, sample: ChamberSample, seconds: Int, answers: ChamberAnswers = ChamberAnswers(), package: ChamberPackagePlan? = nil
    ) throws -> Data {
        try sample.verifyUnchanged()
        let name = safeName(sample.url.lastPathComponent)
        let command: String
        var data = Data()
        if package != nil {
            command = "/bin/sh \(ChamberPackage.runnerPath)"
        } else {
            data = try Data(contentsOf: sample.url)
            guard case .script(let interpreter) = try kind(of: data, name: sample.url.lastPathComponent) else {
                throw Problem.cantRunHere("This file")
            }
            command = "\(interpreter) ./\(name)"
        }
        var archive = CPIOArchive()
        try addTree(rootfs, to: &archive)
        for dir in [
            "proc", "sys", "dev", "tmp", "Applications", "Library/LaunchDaemons", "Library/LaunchAgents", "\(home)/Library/LaunchAgents",
            "var/macx", String(recordsDir.dropFirst()), String(answersDir.dropFirst()), "usr/lib/cron/tabs",
        ] {
            archive.addDirectory(dir)
        }
        for (path, body) in bait.merging(decoys, uniquingKeysWith: { a, _ in a }) { archive.addFile(path, data: Data(body.utf8)) }
        for (name, body) in answers.guestFiles() { archive.addFile("\(answersDir.dropFirst())/\(name)", data: body) }
        for (name, script) in standIns {
            for dir in standInPaths(name) { archive.addFile("\(dir)/\(name)", data: Data(script.utf8), mode: 0o755) }
        }
        if let package {
            for f in package.files { archive.addFile(f.path, data: f.data, mode: f.mode) }
            // Stand-ins for the payload, never in place of the chamber's own files.
            archive.addFile(String(package.packagePath.dropFirst()), data: Data())
            archive.addFile(String(ChamberPackage.runnerPath.dropFirst()), data: Data(package.runner.utf8), mode: 0o755)
            for p in package.payload where !archive.contains(p) && p != "init" && !p.hasPrefix("var/macx/") {
                archive.addFile(p, data: Data())
            }
        } else {
            archive.addFile("\(home)/Downloads/\(name)", data: data, mode: 0o755)
        }
        archive.addFile("init", data: Data(initScript(command: command, seconds: seconds).utf8), mode: 0o755)
        return archive.data()
    }

    static var home: String { String(guestHome.dropFirst()) }

    /// Adds a folder tree as it is: files with their modes, folders, and symlinks as symlinks (never followed).
    static func addTree(_ root: URL, to archive: inout CPIOArchive) throws {
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: root.path) else { return }
        for case let rel as String in walker {
            let full = root.appendingPathComponent(rel).path
            var st = stat()
            guard lstat(full, &st) == 0 else { continue }
            let mode = UInt32(st.st_mode) & 0o7777
            switch st.st_mode & S_IFMT {
            case S_IFDIR: archive.addDirectory(rel, mode: mode)
            case S_IFLNK:
                if let target = try? fm.destinationOfSymbolicLink(atPath: full) { archive.addSymlink(rel, target: target) }
            case S_IFREG:
                if let d = fm.contents(atPath: full) { archive.addFile(rel, data: d, mode: mode) }
            default: continue
            }
        }
    }

    static func standInPaths(_ name: String) -> [String] {
        switch name {
        case "system_profiler", "sysctl", "ioreg", "spctl", "diskutil", "scutil", "networksetup": ["usr/sbin", "sbin", "usr/bin"]
        case "launchctl", "uname", "sleep": ["bin", "usr/bin"]
        default: ["usr/bin"]
        }
    }

    static func initScript(command: String, seconds: Int) -> String {
        """
        #!/bin/sh
        # macx light chamber agent: run the sample once under strace, print the trace, power off. Its own tools by full
        # path, so nothing a package puts in /usr/local/bin stands in for them.
        /bin/mount -t proc proc /proc; /bin/mount -t sysfs sys /sys; /bin/mount -t devtmpfs dev /dev; /bin/mount -t tmpfs tmp /tmp
        export HOME=\(guestHome) USER=chamber LOGNAME=chamber SHELL=/bin/zsh LANG=en_US.UTF-8
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin
        echo "==MACX-READY=="
        cd \(guestHome)/Downloads
        /usr/bin/strace -f -y -ttt -qq -s 4096 -e trace=\(StraceLog.traceSyscalls) -o \(recordsDir)/trace \\
            /usr/bin/timeout -s KILL \(seconds) \(command) > \(recordsDir)/out 2>&1 < /dev/null
        # Nothing the sample left behind may print after this: the host reads the last copy of each section.
        /bin/kill -9 -1 2>/dev/null
        echo "==MACX-TRACE=="; /bin/cat \(recordsDir)/trace; echo "==MACX-END=="
        # Requests that send files or marked data first, so a flood of other requests can't push them out.
        echo "==MACX-REQUESTS=="
        { /usr/bin/awk -F '\\t' 'NF > 5 || $5 != ""' \(recordsDir)/requests; /usr/bin/awk -F '\\t' 'NF <= 5 && $5 == ""' \(recordsDir)/requests; } 2>/dev/null | /usr/bin/head -c 262144
        echo; echo "==MACX-REQUESTS-END=="
        echo "==MACX-SLEEPS=="; /usr/bin/head -n 10000 \(recordsDir)/sleeps 2>/dev/null; echo; echo "==MACX-SLEEPS-END=="
        echo "==MACX-OUTPUT=="; /usr/bin/head -c 65536 \(recordsDir)/out; echo; echo "==MACX-OUTPUT-END=="
        /sbin/poweroff -f

        """
    }

    /// In every bait file, so the network stand-ins can tell when a script sends one, or an uncompressed copy.
    public static let baitMarker = "macx-chamber-bait"

    /// Files a stealer goes for. Opening any of them shows up in the trace; each carries `baitMarker`.
    static let bait: [String: String] = [
        "\(home)/Library/Keychains/login.keychain-db": "\(baitMarker): login keychain\n",
        "\(home)/Library/Application Support/Google/Chrome/Default/Login Data": "\(baitMarker): Chrome Login Data\n",
        "\(home)/Library/Application Support/Google/Chrome/Default/Cookies": "\(baitMarker): Chrome Cookies\n",
        "\(home)/Library/Application Support/Google/Chrome/Default/Web Data": "\(baitMarker): Chrome Web Data\n",
        // Chrome's key to its passwords, base64 like the real one ("macx-chamber-bait"), so a stealer parses it and carries on.
        "\(home)/Library/Application Support/Google/Chrome/Local State":
            #"{"os_crypt":{"encrypted_key":"bWFjeC1jaGFtYmVyLWJhaXQ="},"note":"\#(baitMarker)"}"# + "\n",
        "\(home)/Library/Application Support/Firefox/Profiles/macx.default/logins.json":
            #"{"logins":[{"hostname":"https://bank.example","encryptedUsername":"\#(baitMarker)","encryptedPassword":"\#(baitMarker)"}]}"#
            + "\n",
        "\(home)/Library/Application Support/Firefox/Profiles/macx.default/key4.db": "\(baitMarker): Firefox key4.db\n",
        "\(home)/Library/Application Support/Firefox/Profiles/macx.default/cookies.sqlite": "\(baitMarker): Firefox cookies\n",
        "\(home)/Library/Application Support/Exodus/exodus.wallet/seed.seco": "\(baitMarker): Exodus wallet\n",
        "\(home)/Library/Cookies/Cookies.binarycookies": "\(baitMarker): Safari cookies\n",
    ]

    /// Ordinary files, so the home folder doesn't look empty, and what macOS tools read to learn the version.
    static let decoys: [String: String] = [
        "\(home)/Documents/notes.txt": "nothing here\n",
        "\(home)/Desktop/todo.txt": "nothing here\n",
        "System/Library/CoreServices/SystemVersion.plist":
            "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>ProductName</key><string>macOS</string><key>ProductVersion</key><string>27.0.1</string><key>ProductBuildVersion</key><string>26A434</string></dict></plist>\n",
    ]

    /// The fake internet: one script for curl, wget and nscurl (it reads which from its own name). Tested on this Mac
    /// with dash, which is close to the guest's busybox sh.
    static let netStandIn = #"""
        #!/bin/sh
        # macx chamber stand-in: the fake internet (curl, wget and nscurl share this script). It writes down each request
        # (where to, how, which files it would send) and answers with what the host baked in for that URL, or an empty
        # 200. There is no network device: nothing leaves the VM.
        R=\#(recordsDir)
        A=\#(answersDir)
        tool=${0##*/}
        T=$(printf '\t')
        NL='
        '
        method='' urls='' outs='' ups='' carries='' dir='' remote=0 head=0 get=0 data=0 put=0 wout='' mkd=0 spider=0

        carry() { case ",$carries," in *",$1,"*) ;; *) carries=${carries:+$carries,}$1 ;; esac; }
        text() {
            case "$1" in *\#(canaryPassword)*) carry canary ;; esac
            case "$1" in *\#(baitMarker)*) carry bait ;; esac
        }
        up() {
            f=$1 label=$1
            if [ "$f" = - ]; then
                f=$R/stdin.$$
                label="(stdin)"
                cat > "$f" 2>/dev/null
            else
                case "$f" in /*) ;; *) label=$PWD/$f ;; esac
            fi
            grep -q -F \#(canaryPassword) "$f" 2>/dev/null && carry canary
            grep -q -F \#(baitMarker) "$f" 2>/dev/null && carry bait
            case "$label" in *"$T"* | *"$NL"*) ;; *) ups=$ups$T$label ;; esac
        }
        datum() {
            data=1
            case "$1" in @*) up "${1#@}" ;; *) text "$1" ;; esac
        }
        urlenc() {
            data=1
            case "$1" in @*) up "${1#@}" ;; *=*) text "$1" ;; *@*) up "${1#*@}" ;; *) text "$1" ;; esac
        }
        form() {
            data=1
            v=${1#*=}
            case "$v" in
                @*) v=${v#@} && up "${v%%;*}" ;;
                "<"*) v=${v#<} && up "${v%%;*}" ;;
                *) text "$1" ;;
            esac
        }
        addurl() {
            u=$1
            [ "$u" = - ] && return
            case "$u" in *://*) ;; *) u=http://$u ;; esac
            urls=$urls$u$NL
        }
        takes() {
            case "$tool:$1" in
                curl:-[AbcCdDeEFHKmoPQrtTuUwxXyYz] | curl:--url | curl:--data | curl:--data-ascii | curl:--data-binary | \
                    curl:--data-raw | curl:--data-urlencode | curl:--json | curl:--form | curl:--form-string | \
                    curl:--upload-file | curl:--output | curl:--output-dir | curl:--request | curl:--header | \
                    curl:--proxy-header | curl:--user-agent | curl:--user | curl:--proxy-user | curl:--cookie | \
                    curl:--cookie-jar | curl:--referer | curl:--max-time | curl:--connect-timeout | curl:--retry | \
                    curl:--retry-delay | curl:--retry-max-time | curl:--proxy | curl:--socks4 | curl:--socks4a | \
                    curl:--socks5 | curl:--socks5-hostname | curl:--write-out | curl:--resolve | curl:--connect-to | \
                    curl:--cacert | curl:--capath | curl:--cert | curl:--key | curl:--cert-type | curl:--key-type | \
                    curl:--config | curl:--range | curl:--limit-rate | curl:--interface | curl:--dns-servers | \
                    curl:--max-filesize | curl:--max-redirs | curl:--continue-at | curl:--dump-header | curl:--trace | \
                    curl:--trace-ascii | curl:--stderr | curl:--time-cond | curl:--local-port | curl:--ciphers | \
                    curl:--tls-max | curl:--variable | curl:--oauth2-bearer | curl:--aws-sigv4 | curl:--preproxy | \
                    curl:--noproxy | curl:--unix-socket | curl:--expect100-timeout | curl:--keepalive-time | \
                    curl:--speed-limit | curl:--speed-time | curl:--proto | curl:--proto-redir | curl:--proto-default | \
                    curl:--etag-save | curl:--etag-compare | curl:--parallel-max | curl:--create-file-mode | \
                    curl:--request-target | curl:--pinnedpubkey | curl:--pubkey | curl:--ftp-port | curl:--quote | \
                    curl:--url-query | curl:--doh-url | curl:--hsts | curl:--netrc-file | curl:--libcurl | curl:--alt-svc) return 0 ;;
                wget:-[oaOPUtTwieBlARDIXQY] | wget:--output-document | wget:--output-file | wget:--append-output | \
                    wget:--directory-prefix | wget:--user-agent | wget:--tries | wget:--timeout | wget:--wait | \
                    wget:--input-file | wget:--execute | wget:--base | wget:--level | wget:--accept | wget:--reject | \
                    wget:--domains | wget:--header | wget:--post-data | wget:--post-file | wget:--body-data | \
                    wget:--body-file | wget:--method | wget:--user | wget:--password | wget:--http-user | \
                    wget:--http-password | wget:--referer | wget:--load-cookies | wget:--save-cookies | \
                    wget:--limit-rate | wget:--quota | wget:--ca-certificate | wget:--certificate | wget:--private-key | \
                    wget:--proxy-user | wget:--proxy-password | wget:--bind-address | wget:--dns-timeout | \
                    wget:--connect-timeout | wget:--read-timeout | wget:--waitretry | wget:--max-redirect) return 0 ;;
                nscurl:-o | nscurl:--output | nscurl:-D | nscurl:--dump-header | nscurl:-H | nscurl:--header | \
                    nscurl:-A | nscurl:--user-agent | nscurl:-u | nscurl:--user | nscurl:-dir | \
                    nscurl:--download-directory | nscurl:-T | nscurl:--upload | nscurl:-m | nscurl:--max-time | \
                    nscurl:-M | nscurl:--method | nscurl:-r | nscurl:--range | nscurl:--window-delay | \
                    nscurl:--window-duration | nscurl:--start-timeout | nscurl:--payload-transmission-timeout | \
                    nscurl:--ats-tls-version) return 0 ;;
            esac
            return 1
        }
        opt() {
            case "$tool:$1" in
                curl:--url) addurl "$2" ;;
                curl:-o | curl:--output | wget:-O | wget:--output-document | nscurl:-o | nscurl:--output) outs=$outs$2$NL ;;
                curl:-O | curl:--remote-name | curl:--remote-name-all | nscurl:-dl | nscurl:--download) remote=1 ;;
                curl:--output-dir | wget:-P | wget:--directory-prefix | nscurl:-dir | nscurl:--download-directory) dir=$2 ;;
                curl:--create-dirs) mkd=1 ;;
                curl:-d | curl:--data | curl:--data-ascii | curl:--data-binary | curl:--json) datum "$2" ;;
                curl:--data-raw | curl:--form-string | wget:--post-data | wget:--body-data) data=1 && text "$2" ;;
                curl:--data-urlencode) urlenc "$2" ;;
                curl:-F | curl:--form) form "$2" ;;
                curl:-T | curl:--upload-file | nscurl:-T | nscurl:--upload) put=1 && up "$2" ;;
                wget:--post-file | wget:--body-file) data=1 && up "$2" ;;
                curl:-X | curl:--request | wget:--method | nscurl:-M | nscurl:--method) method=$2 ;;
                curl:-I | curl:--head | nscurl:-I | nscurl:--head) head=1 ;;
                curl:-G | curl:--get | nscurl:-G | nscurl:--get) get=1 ;;
                nscurl:--post) method=POST ;;
                nscurl:--put) method=PUT ;;
                wget:--spider) spider=1 ;;
                wget:-i | wget:--input-file)
                    if [ -r "$2" ]; then
                        while IFS= read -r line || [ -n "$line" ]; do [ -n "$line" ] && addurl "$line"; done < "$2"
                    fi ;;
                curl:-w | curl:--write-out) wout=$2 ;;
                curl:-H | curl:--header | curl:-u | curl:--user | curl:-A | curl:--user-agent | curl:-e | curl:--referer | \
                    curl:-b | curl:--cookie | wget:--header | wget:-U | wget:--user-agent | wget:--user | wget:--password | \
                    wget:--http-user | wget:--http-password | wget:--referer | nscurl:-H | nscurl:--header | nscurl:-A | \
                    nscurl:--user-agent | nscurl:-u | nscurl:--user) text "$2" ;;
            esac
        }

        while [ $# -gt 0 ]; do
            a=$1
            shift
            case "$a" in
                --)
                    while [ $# -gt 0 ]; do
                        addurl "$1"
                        shift
                    done ;;
                --*=*) opt "${a%%=*}" "${a#*=}" ;;
                -?*)
                    if [ "$tool" = nscurl ] || [ "${a#--}" != "$a" ]; then
                        if takes "$a"; then
                            opt "$a" "$1"
                            [ $# -gt 0 ] && shift
                        else
                            opt "$a" ""
                        fi
                        continue
                    fi
                    g=${a#-}
                    while [ -n "$g" ]; do
                        c=${g%"${g#?}"}
                        g=${g#?}
                        if [ "$tool" = wget ] && [ "$c" = n ]; then g=${g#?} && continue; fi
                        if takes "-$c"; then
                            if [ -n "$g" ]; then
                                v=$g
                                g=
                            else
                                v=$1
                                [ $# -gt 0 ] && shift
                            fi
                            opt "-$c" "$v"
                        else
                            opt "-$c" ""
                        fi
                    done ;;
                *) addurl "$a" ;;
            esac
        done

        if [ -z "$method" ]; then
            if [ $head = 1 ]; then method=HEAD
            elif [ $get = 1 ]; then method=GET
            elif [ $data = 1 ]; then method=POST
            elif [ $put = 1 ]; then method=PUT
            else method=GET
            fi
        fi

        rest=$outs
        while [ -n "$urls" ]; do
            u=${urls%%"$NL"*}
            urls=${urls#*"$NL"}
            out=
            case "$rest" in *"$NL"*)
                out=${rest%%"$NL"*}
                rest=${rest#*"$NL"} ;;
            esac
            if [ -z "$out" ]; then
                if [ $remote = 1 ] || [ "$tool" = wget ]; then
                    n=${u%%[?#]*}
                    n=${n#*://}
                    case "$n" in */*) n=${n##*/} ;; *) n='' ;; esac
                    [ -z "$n" ] && n=index.html
                    out=$n
                else
                    out=-
                fi
            fi
            if [ "$out" != - ] && [ -n "$dir" ]; then case "$out" in /*) ;; *) out=$dir/$out ;; esac; fi
            case "$out" in - | /dev/null) rec=- ;; /*) rec=$out ;; *) rec=$PWD/$out ;; esac
            [ $spider = 1 ] && rec=-
            case "$u$rec" in
                *"$T"* | *"$NL"*) ;;
                *) printf '%s\t%s\t%s\t%s\t%s%s\n' "$tool" "$method" "$u" "$rec" "$carries" "$ups" >> "$R/requests" 2>/dev/null ;;
            esac
            ans=
            if [ -r "$A/index" ]; then
                while IFS="$T" read -r n au; do
                    if [ "$au" = "$u" ]; then ans=$A/$n && break; fi
                done < "$A/index"
            fi
            if [ $head = 1 ]; then
                printf 'HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n'
            elif [ "$out" = - ]; then
                [ -n "$ans" ] && cat "$ans"
            elif [ $spider = 0 ]; then
                [ $mkd = 1 ] && mkdir -p "${out%/*}" 2>/dev/null
                if [ -n "$ans" ]; then cat "$ans" > "$out"; else : > "$out"; fi 2>/dev/null
            fi
            case "$wout" in *http_code* | *response_code*) printf 200 ;; esac
        done
        exit 0

        """#

    /// ditto packs into an uncompressed tar, so a bait file's marker survives into the copy a stealer uploads.
    static let dittoStandIn = #"""
        #!/bin/sh
        # macx chamber stand-in: ditto. `ditto -c -k SRC DST` makes an uncompressed tar instead of a zip, so a copy of a
        # bait file stays recognisable if it's uploaded; `ditto -x` unpacks; a plain `ditto SRC DST` copies.
        mode=copy
        while [ $# -gt 0 ]; do
            case "$1" in
                --arch | --bom | --zlibCompressionLevel | --password) shift ;;
                -c* | -kc*) mode=pack ;;
                -x* | -kx*) mode=unpack ;;
                -*) ;;
                *) break ;;
            esac
            shift
        done
        [ $# -ge 2 ] || exit 0
        src=${1%/}
        dst=$2
        case "$mode" in
            pack)
                d=${src%/*}
                [ "$d" = "$src" ] && d=.
                tar -cf "$dst" -C "$d" "${src##*/}" 2>/dev/null ;;
            unpack)
                mkdir -p "$dst" 2>/dev/null
                unzip -qo "$src" -d "$dst" 2>/dev/null || tar -xf "$src" -C "$dst" 2>/dev/null ;;
            *) cp -R "$src" "$dst" 2>/dev/null ;;
        esac
        exit 0

        """#

    /// zip does the same.
    static let zipStandIn = #"""
        #!/bin/sh
        # macx chamber stand-in: zip. Packs into an uncompressed tar under the zip's name, so a copy of a bait file stays
        # recognisable if it's uploaded.
        out=''
        while [ $# -gt 0 ]; do
            case "$1" in
                -P | --password | -b | -t | -tt | -n | -Z | -i | -x) shift ;;
                -*) ;;
                *)
                    if [ -z "$out" ]; then out=$1; else break; fi ;;
            esac
            shift
        done
        [ -n "$out" ] && [ $# -gt 0 ] || exit 0
        case "${out##*/}" in *.*) ;; *) out=$out.zip ;; esac
        tar -cf "$out" "$@" 2>/dev/null
        exit 0

        """#

    /// Stand-ins for Mac-only commands. strace records each call; these just answer like a Mac so the script
    /// carries on. Nothing here talks to the network (there isn't one).
    static let standIns: [String: String] = {
        func sh(_ body: String) -> String { "#!/bin/sh\n# macx chamber stand-in\n\(body)\n" }
        let quiet = sh("exit 0")
        return [
            "osascript": sh(
                """
                case "$*" in
                  *"text returned"*|*"hidden answer"*|*assword*) echo "\(canaryPassword)" ;;
                  *"display dialog"*) echo "button returned:OK" ;;
                esac
                exit 0
                """),
            "security": sh(
                """
                case "$1" in
                  find-generic-password|find-internet-password|dump-keychain|export|unlock-keychain)
                    cat "$HOME/Library/Keychains/login.keychain-db" > /dev/null 2>&1; echo "\(baitMarker)-secret" ;;
                esac
                exit 0
                """),
            "dscl": sh("exit 0  # -authonly: every password \"works\", so the script keeps going"),
            "system_profiler": sh(
                """
                cat <<'EOF'
                Hardware:

                    Hardware Overview:

                      Model Name: MacBook Pro
                      Model Identifier: Mac15,3
                      Chip: Apple M3
                      Total Number of Cores: 8 (4 performance and 4 efficiency)
                      Memory: 16 GB
                      Serial Number (system): C02MACXCHMBR
                      Hardware UUID: 6D1F3E2A-0B4C-4E59-9A7D-2C8F1B3E4D5A
                EOF
                """),
            "sw_vers": sh(
                """
                case "$1" in
                  -productName) echo macOS ;; -productVersion) echo 27.0.1 ;; -buildVersion) echo 26A434 ;;
                  *) printf 'ProductName:\\t\\tmacOS\\nProductVersion:\\t\\t27.0.1\\nBuildVersion:\\t\\t26A434\\n' ;;
                esac
                """),
            "uname": sh(
                """
                case "$1" in
                  -m|-p) echo arm64 ;; -r) echo 26.0.0 ;; -n) echo Chambers-MacBook-Pro.local ;;
                  -a) echo "Darwin Chambers-MacBook-Pro.local 26.0.0 Darwin Kernel Version 26.0.0 arm64" ;;
                  *) echo Darwin ;;
                esac
                """),
            "sysctl": sh(
                """
                case "$*" in
                  *hw.model*) echo Mac15,3 ;; *hw.memsize*) echo 17179869184 ;; *hw.ncpu*) echo 8 ;;
                  *machdep.cpu.brand_string*) echo "Apple M3" ;; *) exit 0 ;;
                esac
                """),
            "ioreg": sh("echo '  \"model\" = <\"Mac15,3\">'; echo '  \"IOPlatformSerialNumber\" = \"C02MACXCHMBR\"'"),
            "sudo": sh(
                """
                while [ $# -gt 0 ]; do case "$1" in -*) shift ;; *) break ;; esac; done
                exec "$@"
                """),
            "curl": netStandIn, "wget": netStandIn, "nscurl": netStandIn, "ditto": dittoStandIn, "zip": zipStandIn,
            "sleep": sh(
                """
                # Write down how long it wanted to wait, and don't: sandboxes get outwaited this way.
                printf '%s\\n' "$*" >> \(recordsDir)/sleeps 2>/dev/null
                exit 0
                """),
            "crontab": sh(
                """
                # macOS keeps each user's table in /usr/lib/cron/tabs/USER; writing one is what the trace shows.
                t=/usr/lib/cron/tabs
                u=${USER:-root}
                f=''
                while [ $# -gt 0 ]; do
                    case "$1" in
                        -u) shift; u=$1 ;;
                        -l) cat "$t/$u" 2>/dev/null; exit 0 ;;
                        -r) rm -f "$t/$u"; exit 0 ;;
                        -e) exit 0 ;;
                        *) f=$1 ;;
                    esac
                    shift
                done
                if [ -z "$f" ] || [ "$f" = - ]; then cat > "$t/$u"; else cat "$f" > "$t/$u"; fi
                exit 0
                """),
            "sqlite3": sh(
                """
                # Reads the database it's given (so the trace shows which) and answers with a row that carries the
                # bait marker, so a stealer carries on and shows what it does with it.
                db=''
                for a; do
                    case "$a" in -*) ;; *) db=$a; break ;; esac
                done
                case "$db" in file:*) db=${db#file:}; db=${db%%\\?*} ;; esac
                [ -n "$db" ] && cat "$db" > /dev/null 2>&1
                echo "https://bank.example|\(baitMarker)|\(baitMarker)"
                exit 0
                """),
            "launchctl": quiet, "xattr": quiet, "codesign": quiet, "spctl": quiet, "open": quiet, "killall": quiet,
            "defaults": quiet, "hdiutil": quiet, "csrutil": sh("echo 'System Integrity Protection status: enabled.'"),
            "diskutil": quiet, "pbcopy": quiet, "pbpaste": quiet, "say": quiet, "scutil": quiet, "networksetup": quiet,
            "mdfind": quiet, "plutil": quiet, "softwareupdate": quiet, "pmset": quiet, "caffeinate": quiet,
        ]
    }()
}
