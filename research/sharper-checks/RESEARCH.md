# Research: Sharper checks (bad sites, where a download came from, disguised files)
**Date:** 2026-12-01
**Status:** Approved by Lao 2026-12-01 with the recommended picks; built 2026-12-02 (see *As built* at the end).
**Researcher:** Claude Code (session "sharper checks", branch `claude/sharper-checks-1b072f`)

## Question
ROADMAP "Next" item 5: make `macx check`, `macx guard`, the Downloads watch and the network follower sharper with
1. **known-bad sites**: a list of bad domains, links and addresses, shipped and checked offline;
2. **where a download came from**: the page and link it was downloaded from, shown and judged;
3. **disguised files**: a file whose name, extension or icon lies about what it is.

And for each new rule: how its false alarms are measured before it ships.

## Context
- AMOS and its relatives (Odyssey, MacSync, SHub, PamStealer) now arrive four ways: a pasted Terminal command (ClickFix), a `.dmg` with a self-signed or ad-hoc app, a `.scpt` that opens in Script Editor, and `applescript://` links that open Script Editor pre-filled. Operators rotate domains to dodge URL lists (Trend Micro, Unit 42).
- The README says "Why not a blocklist of bad sites?": lists go stale, so macx judges behaviour. That stays true. A list is one more signal on top, never the defence, and that section gets reworded, not deleted.
- Lao, 2026-12-01: "just the app not the os". Read as: the checks look at the file in hand and its own metadata; macx (and this session) doesn't go reading macOS's own databases. One read of the QuarantineEventsV2 database had already happened (schema and counts only, see below); nothing else of macOS's was read, and the plan doesn't use it.

## Findings

### Internal (dev 91c6b6e)
- **`FileChecker`** (`FileCheck.swift`) picks the file kind **by extension first**, then sniffs content only for unknown extensions. So a Mach-O named `photo.jpg` is `.other` and only hashed; a `#!` script named `notes.txt` is scanned as text but never called a disguise. Names are never looked at.
- **`QuarantineInfo`** already parses `com.apple.quarantine` (flags, time, agent, event UUID) and `macx check` prints "Downloaded: by Safari, …". Nothing reads `kMDItemWhereFroms`, so the link and the page are never shown.
- **Compiled AppleScript** is decompiled with `osadecompile` and scanned with `CommandPatterns`. A run-only script (can't be decompiled) silently gets no findings. AppleScript *apps* (`Contents/Resources/Scripts/main.scpt`) are never decompiled. `.terminal`, `.webloc`, `.inetloc`, `.fileloc` are plain `other`/`text`.
- **`ScriptInspector`** (`guard inspect`) already has `ip-address-host`, `plain-http`, `redirected` (first host vs final host only, not each hop) and `new-host`. `URLSessionFetcher` follows redirects without recording them.
- **`PasteGuard.check`** is used by `guard check/clipboard/history`, the zsh hook (on every Enter) and the live watch's exec rule (`Watch.swift:223`). Anything added there must stay fast: the hook runs it per command.
- **`HashFeed`** is the model to copy: a JSON feed on Pages, its SHA-256 in the signed channel (`UpdateChannel.hashFeed`), cached with the signed channel next to it, re-verified by the root watch (`HashFeedSource`, at most once a minute, never an older sequence). `UpdateChannel` is synthesized `Codable`, so a new optional `indicatorFeed` key is ignored by older clients.
- **`NetTracker`** sees only remote IP addresses and ports (libproc). No host names.
- **Downloads watch**: `DownloadWatch.alert` lists the path and the top 3 finding titles; `DON'T OPEN THIS` (critical **or high**) is quarantined automatically. So any new **high** rule can move a file out of Downloads. That sets the bar for severities below.
- **Feed build**: `channel.yml` runs `make-feed.py` then `make-channel.py --hash-feed`; feeds rebuild only at releases (Lao's choice, 2026-11-24).
- **Static eval** (`scripts/eval/static.sh`) isn't in CI; it serves fake attacks from 127.0.0.1 and needs the live watch paused on Lao's Mac (its command lines hold curl-to-shell text).

### External

**1. Bad-site lists: who allows what (checked 2026-12-01)**

| List | Licence / terms | Can it go in the public feed? |
|---|---|---|
| abuse.ch **URLhaus, ThreatFox** (and MalwareBazaar) | Terms of use effective 2025-11-04, updated 2026-10-21. Access only for registered users with an Auth-Key (bulk exports too). Free "for not-for-profit purposes" within fair use. **Section 7.3: no "derivative works based on the Platforms" without "the express consent of abuse.ch and/or Spamhaus".** No licence is named for these three (CC0 is named only for the three below). | **No, not without written consent.** A filtered list rebuilt into our feed is a derivative work. |
| abuse.ch **Feodo Tracker, SSL Blacklist** | CC0, commercial and non-commercial, no key needed. Feodo's datasets are "currently empty" (5 IPs, last updated 2026-03-04). SSLBL's `sslipblacklist.txt` is deprecated (2025-01-03); the CSV (`dstip,dstport`) is current. | Yes. Little macOS value, but botnet C2 IPs are exactly what the network follower can match. |
| **TweetFeed** (0xDanielLopez) | CC0-1.0 for the data (the optional abuse.ch "external" block excepted). CSVs today/week/month/year: date, user, type (url/domain/ip/sha256/md5), value, tags, tweet URL. Updated every 15 min; asks for polling no more than every 15 min. Top tags: phishing, malware, C2, ClickFix, stealer. | Yes. Community-sourced, so noisier: lower severity, strict filters. |
| **Phishing.Database** (mitchellkrogza) | MIT. ~497k phishing domains; last version stamp 2026-10-02 (slowing). | Licence yes, but too big for the root watch's memory and phishing-only. Not in the first build. |
| **HaGeZi TIF** | GPL-3.0, built from upstreams with their own licences (CC-BY-SA, custom government terms…). 167k–854k entries. | Mixed licences in an MIT repo. No. |
| **Maltrail trails** | Trails moved to a "Maltrail Trails Community Data License 1.0": redistribution needs written permission (older content stays MIT). No AMOS file found. | No. |
| **OpenPhish** community | Personal use only, no redistribution. | No. |
| **Phishing Army**, malware-filter | Phishing Army puts no extra limits but passes on its upstreams' terms; malware-filter is MIT but rebuilt from URLhaus. | No (upstream terms). |
| **Infoblox threat-intelligence** | CC-BY-4.0 (attribution). DNS threat actors, scam and look-alike domains; no macOS stealer reports listed. | Possible later, with attribution. |
| **MISP warninglists** | CC0 (README; search summary, check before use). Lists of popular and shared domains (Tranco top, Google, Microsoft, cloud, dynamic DNS…) meant for "this is probably not malicious". | Yes, **at build time only**, to drop entries that would hit popular sites. |
| **Tranco** top sites | No licence of its own; built from rankings including CC BY-NC data. | Not shipped. (MISP's copy is enough for filtering.) |
| **Vendor reports** (Unit 42, SentinelOne, Jamf, Malwarebytes, Microsoft) | IOCs published for defenders. | Yes, curated by hand with a link per entry, the same rule as `data/hashes/curated.tsv`. |

**Update 2026-12-04:** abuse.ch consented to both lists, with conditions ([STATUS.md](../../STATUS.md)).

**Note on the existing hash feed:** the same Section 7.3 covers MalwareBazaar, and the public `feed/v1.json` already holds MalwareBazaar-derived hashes (668 at 0.4.0). That predates the current terms page and is outside this job, but it's the same question, so it's in the decisions below.

**2. Where a download came from**
- `com.apple.metadata:kMDItemWhereFroms` is a binary-plist array: the download link, then the page it came from (when known). Chrome, Safari and Firefox write it; **private/incognito windows don't** (Safari private browsing, Firefox private since 60, Chromium skips empty URLs). So a missing origin is never a finding.
- `com.apple.quarantine` is `flags;hex time;agent;event UUID`. The high bit of the flags means "still quarantined"; `83` turns into `c3` after the first successful Gatekeeper check (Eclectic Light 2020). Older bits fell out of use in Mojave, so macx keeps showing the flags without reading meaning into them.
- **QuarantineEventsV2** (`~/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2`, keyed by the event UUID): it opened without a popup, but on Lao's macOS 27.2 **none of its rows has a download or page link** (`LSQuarantineDataURLString` and `LSQuarantineOriginURLString` are all empty). It adds nothing, and it's macOS's own file, so it's **not used**.
- So the origin comes only from the file's own two xattrs. Reading them is reading the file being checked, under the same privacy rules as today (`PrivacyPolicy`; the background watch has Full Disk Access).
- **Rules that hold up**: from a listed bad site; from a bare IP address; from a paste site or a throwaway file host (a small hand-kept list, not a feed); a `blob:` or `data:` link (made by the page's own JavaScript, as in HTML smuggling: browser support for recording these isn't confirmed, see Unknowns); the link's file type disagreeing with the saved file's (`…/invoice.pdf` saved as `invoice.dmg`).
- **Rule that doesn't hold up**: "the page doesn't match the file name" in the brand sense (`CleanMyMac.dmg` from `cleanmymac-pro.example`). Telling a vendor's real domain from a look-alike needs a list of vendors and domains, and every mirror and CDN would be a false alarm. Left out; the bad-site list covers the known fake sites.

**3. Disguised files (what's in use now)**
- **`.scpt` in Script Editor**: Odyssey and MacSync ship `.scpt` files named like documents or updates (`.docx.scpt`); the real code sits below long runs of blank lines or comments, and the user is told to press Run (Nopal Cyber, Nov 2025; eSecurityPlanet). PamStealer (Jamf, 2026) is a compiled `.scpt` posing as Maccy. Raw Apple-event codes (`«event sysoexec»` = `do shell script`) hide the command from a casual read (Moonlock via pberba).
- **`applescript://` links** open Script Editor with the payload already typed in (SentinelOne on SHub Reaper, 2026; BleepingComputer and heise on an AMOS variant).
- **`.dmg` with a self-signed app**, often reached from a ClickFix paste that downloads the `.dmg` to `/tmp` and `open`s it (Unit 42, June 2026); unsigned `.pkg`s posing as real apps (Jamf, Sep 2026).
- **Right-to-left override** (U+202E) flips the shown end of a name, so `photo<U+202E>gpj.app` reads as `photoppa.jpg`; macOS still treats it as an app (MITRE T1036.002; F-Secure's OS X case). Look-alike dots and slashes do the same without bidi characters.
- **Bookmark files**: `.inetloc`/`.fileloc` pointing at `file://` targets have been Gatekeeper bypasses before (Intego, Jamf; partly fixed, macOS 14). As of macOS 27.2 and 26.7.2, opening a quarantined `.webloc` shows a Gatekeeper alert (Jeff Johnson via Michael Tsai, 2026-11-05), but 15.8.2 doesn't. `.terminal` files can carry a command that runs when opened.
- **Content vs extension**: magic bytes are stable facts: Mach-O (`cffaedfe`, `cafebabe`…), `#!`, `%PDF-`, PNG, JPEG (`ffd8ff`), GIF, ZIP (`PK\3\4`), gzip, xar (`xar!` = `.pkg`), UDIF disk image (`koly` in the last 512 bytes), `bplist00`, compiled AppleScript (`FasdUAS`), HTML.

## Sources
| Source | URL | Key takeaway |
|---|---|---|
| abuse.ch Terms of Use (fetched) | https://abuse.ch/terms-of-use/ | 7.3 forbids derivative works without consent; CC0 only for Feodo/SSLBL/YARAify; Auth-Key for all |
| URLhaus API page (fetched) | https://urlhaus.abuse.ch/api/ | Bulk dumps need an Auth-Key; every 5 min at most |
| ThreatFox export (fetched) | https://threatfox.abuse.ch/export/ | Auth-Key required; 6 months of IOCs |
| Feodo Tracker blocklist (fetched) | https://feodotracker.abuse.ch/blocklist/ | CC0, no key, currently empty |
| SSL Blacklist (fetched) | https://sslbl.abuse.ch/blacklist/ | CC0, no key; IP CSV current, txt deprecated |
| TweetFeed (fetched) | https://github.com/0xDanielLopez/TweetFeed | CC0 data, tags, poll ≤ every 15 min |
| Phishing.Database (fetched) | https://github.com/mitchellkrogza/Phishing.Database | MIT, ~497k domains |
| HaGeZi DNS blocklists (fetched) | https://github.com/hagezi/dns-blocklists | GPL-3.0, mixed upstream licences |
| stamparm/trails (fetched) | https://github.com/stamparm/trails | Community data licence, redistribution needs permission |
| OpenPhish terms (fetched) | https://openphish.com/terms.html | Personal use only |
| Phishing Army licence (fetched) | https://phishing.army/license/ | Upstream terms still apply |
| Infoblox threat-intelligence (fetched) | https://github.com/infobloxopen/threat-intelligence | CC-BY-4.0 |
| Tranco (fetched) | https://tranco-list.eu/ | Built from rankings incl. CC BY-NC |
| MISP warninglists (search summary) | https://github.com/MISP/misp-warninglists | CC0 false-positive lists |
| Eclectic Light, quarantine flag (fetched) | https://eclecticlight.co/2020/10/29/quarantine-and-the-quarantine-flag/ | Flag bits, quarantine keys and types |
| Eclectic Light, xattr format (fetched) | https://eclecticlight.co/2017/12/11/xattr-com-apple-quarantine-the-quarantine-flag/ | `flags;time;agent;UUID` |
| Michael Tsai, quarantined .webloc (fetched) | https://mjtsai.com/blog/2026/11/05/quarantined-webloc-files/ | 27.2 / 26.7.2 warn on quarantined .webloc |
| Chromium quarantine_mac (search summary) | https://chromium.googlesource.com/chromium/src/+/b6fe54722c4ff89e3d787d047884216edbb8863f/components/services/quarantine/quarantine_mac.mm | WhereFroms skipped for empty URLs |
| Mozilla bugs 1374027 / 1432915 (search summary) | https://bugzilla.mozilla.org/show_bug.cgi?id=1432915 | No WhereFroms in private windows |
| Nopal Cyber advisory (search summary) | https://www.nopalcyber.com/threat-hunting-advisory/november-18th-v8-2025 | `.scpt` padded with blank lines; Odyssey, MacSync |
| Jamf, PamStealer (search summary) | https://www.jamf.com/blog/pamstealer-macos-infostealer-applescript-rust/ | Compiled `.scpt` posing as Maccy |
| pberba, AppleScript vector (search summary) | https://pberba.github.io/security/2025/11/11/macos-infection-vector-applescript-bypass-gatekeeper/ | `sysoexec` raw event code |
| SentinelOne, SHub Reaper (search summary) | https://sentinelone.com/blog/shub-reaper-macos-stealer-spoofs-apple-google-and-microsoft-in-a-single-attack-chain | `applescript://` pre-filled Script Editor |
| Unit 42, AMOS activity (search summary) | https://unit42.paloaltonetworks.com/atomic-macos-amos-stealer-activity/ | ClickFix → `/tmp` `.dmg` → self-signed app |
| Trend Micro, AMOS campaign (search summary) | https://www.trendmicro.com/en_us/research/25/i/an-mdr-analysis-of-the-amos-stealer-campaign.html | Domains rotate to dodge URL lists |
| MITRE T1036.002 (search summary) | https://attack.mitre.org/techniques/T1036/002 | Right-to-left override masquerading |
| Jamf, Gatekeeper flaws (search summary) | https://www.jamf.com/blog/gatekeeper-flaws-on-macos/ | `.fileloc` prompt bug, fixed in 14.0 |

"Search summary" means the page was seen through search results, not opened. Before building on one of those (MISP's licence above all), it gets opened.

## Recommendation

### Bad sites: an "indicator feed" next to the hash feed
- **`feed/indicators-v1.json`** on Pages: `{schema, generated, entries: [{value, type: domain|url|ip, family, source, confidence: curated|community}]}`. Its SHA-256 and count go into the signed channel as **`indicatorFeed`**, exactly like `hashFeed`. It's cached as `indicators.json` with the signed channel next to it, and the root watch re-verifies it the same way (copy of `HashFeedSource`). Rebuilt **at releases only**, like the hash feed.
- **Sources for the first build:** (1) `data/indicators/curated.tsv`, hand-kept, one linked public report per line (seeded from 4–6 2026 vendor reports on macOS stealers); (2) TweetFeed (CC0), last 6 months, only `domain`, `url` and `ip` rows tagged malware, stealer, ClickFix, C2 or a macOS family; (3) SSLBL's IP CSV (CC0). Capped at about 50,000 entries / 3 MB, measured in the build log.
- **Filters at build time:** `data/indicators/never.txt` (GitHub, raw.githubusercontent.com, Google Drive and Docs, Dropbox, Discord's CDN, MEGA, MediaFire, pastebin and the like): a whole shared domain is never listed, only an exact link on it. Entries on MISP's popular-site lists are dropped. Private and documentation addresses are dropped.
- **Matching** (`IndicatorFeed.match(url:)`, `match(host:)`, `match(ip:)`): a host matches an entry for itself or any parent (`a.b.bad.example` hits `bad.example`); a `url` entry matches that exact link (scheme and host lower-cased, query kept); IPs exactly, port ignored. This is the API the chamber can call later on its request log.
- **Severity:** curated → **critical**; community only (TweetFeed) → **medium** (*Be careful*), so a single community listing never auto-quarantines a download; SSLBL IP → **high** in the network follower.
- **Privacy:** every lookup is local. The feed download from Pages carries nothing about you. macx never resolves listed names or looks up your addresses anywhere. `guard inspect` doesn't fetch a link whose host is listed (no reason to touch the attacker's server).

### Where the list is used
| Place | What's looked up | New rule |
|---|---|---|
| `macx check` | the download link and page (from WhereFroms), links inside scripts, `.webloc`/`.inetloc` targets, `.terminal` commands | `from-known-bad-site`, `links-to-known-bad-site` |
| Downloads watch | the same, through `FileChecker`; the alert shows "from page.example" | same |
| `guard inspect` | the pasted link **before** fetching, **every redirect hop** (a `URLSession` redirect delegate records the chain), nested downloads | `known-bad-site` (not fetched) |
| `guard check` / clipboard / history / zsh hook | hosts in the text; the feed is only parsed when the text has a link in it | `known-bad-site` |
| Network follower | remote IPs of followed processes | `known-bad-address` on the network alert |
| Live watch exec rule | hosts in command lines (one line in `Watch.swift` passes the feed to `PasteGuard`) | `known-bad-site`. `Watch.swift` isn't on this session's file list, so this step only goes in if the coordinator agrees. |

**The network follower is IP-only.** It can't see names: there's no DNS event in eslogger, and a DNS proxy needs a Network Extension entitlement. Reverse lookups would send your addresses out and rarely give the real name. Resolving the listed names ahead of time would send DNS queries for malware domains from your Mac, and shared CDN addresses would cause false alarms. So it matches IP entries only.

### Origin (new `DownloadOrigin`)
`FileReport.origin = {link, page, agent, date}` from WhereFroms and the quarantine flag. Shown as **From** in `macx check`, the app's Check facts and the Downloads alert. Rules (on the file and on the disk image it came in):

| Rule | When | Severity |
|---|---|---|
| `from-known-bad-site` | link or page host listed | critical (curated) / medium (community) |
| `from-ip-address` | link host is a bare IP | medium |
| `from-file-drop` | paste site or throwaway file host (hand list in the repo), file can run (app, pkg, dmg, script, program) | medium; low for documents |
| `from-page-script` | `blob:` / `data:` link, file can run | medium |
| `link-type-mismatch` | link ends in a document type (`.pdf`, `.docx`…), saved file can run | medium |
| `from-plain-http` | runnable file over `http://` | low |

No origin means nothing (private windows, curl, AirDrop).

### Disguised files (new `Disguise` checks, on every file, including inside disk images)
| Rule | When | Severity |
|---|---|---|
| `name-direction-trick` | bidi controls in the name (U+202A–202E, U+2066–2069, U+200E/F) | high |
| `name-fake-dot` | look-alike dots or slashes (U+2024, U+FF0E, U+3002, U+2215, U+2044…) | high |
| `name-hidden-characters` | zero-width characters (U+200B–200D, U+FEFF, U+2060) | medium |
| `name-mixed-scripts` | one word mixing Latin with Cyrillic or Greek letters | medium |
| `double-extension` | an app, pkg, script, `.scpt`, `.command` or `.terminal` whose name before the real extension ends in a document type (`invoice.pdf.app`, `cv.docx.scpt`), or a document type followed by many spaces | high |
| `looks-like-document` | app inside a disk image, or the disk image's volume, named like a document | medium |
| `program-named-as-document` | Mach-O content with a document or image extension | high |
| `script-named-as-document` | `#!` script with a document, image or text extension | medium; high when executable |
| `archive-named-as-document` | zip, xar, disk image or AppleScript content under a document extension | medium |
| `terminal-file-runs-command` | `.terminal` file with a command in it (scanned with the command patterns too) | medium, or the pattern's own severity |
| `link-file-to-local` | `.webloc`/`.inetloc`/`.fileloc` pointing at `file://` | high |
| `opens-script-editor` | an `applescript://` link in a bookmark file, script, paste or clipboard | high |
| `run-only-applescript` | `.scpt` that can't be decompiled | unknown (*partly unknown*); medium when downloaded |
| `hidden-by-padding` | 40+ blank lines (or comment-only lines) before code, in a script or decompiled AppleScript | high |
| `raw-apple-event` | `«event sysoexec»`-style raw codes in decompiled AppleScript | high |
| AppleScript apps | `Contents/Resources/Scripts/main.scpt` decompiled and scanned like a `.scpt` | rules as found |

A document-looking icon (an app using a copy of a system document icon) was considered and **left out**: matching it means reading macOS's own icon files, and custom-drawn icons slip past it anyway.

### Build plan (easiest first; each step needs only earlier ones)
1. **Content sniffing:** `ContentKind.sniff(head:tail:)` from magic bytes, and the extension's claimed kind (`UTType(filenameExtension:)`). `FileKind.of` keeps its result; the disguise rules use both.
2. **Name checks:** bidi, fake dots and slashes, zero-width, mixed scripts, double extension, padding before the extension. Pure functions on the name.
3. **Content-vs-extension rules** in `FileChecker`, for top-level and inner files.
4. **Bookmark and Terminal files:** read `.webloc`/`.inetloc`/`.fileloc` (plist) and `.terminal` (plist `CommandString`); `link-file-to-local`, `opens-script-editor`, `terminal-file-runs-command`.
5. **AppleScript:** run-only, padding, raw event codes, AppleScript apps; `opens-script-editor` in `PasteGuard` too.
6. **Origin:** WhereFroms parser, `FileReport.origin`, the origin rules that need no list (IP, file drops, page scripts, type mismatch, plain http); shown in `macx check`.
7. **Indicator feed (client):** `IndicatorFeed` (parse, verified, cache, signed load, source for the watch), `UpdateChannel.indicatorFeed`, refresh in `macx update` and the daily check; `macx update` prints its count.
8. **Indicator feed (build):** `scripts/release/make-indicators.py` (curated + TweetFeed + SSLBL, never-list, MISP filter, cap), `data/indicators/curated.tsv` seeded from linked 2026 reports, `make-channel.py --indicator-feed`, one step in `channel.yml`. Runs at the next release; nothing is published from this branch.
9. **Lookups wired in:** `macx check` and the Downloads watch (origin, links in scripts and bookmark files), `guard inspect` (before fetching, every redirect hop, nested downloads), `guard check`/clipboard/history/hook, the network follower's IP match. The live watch's exec rule only if the coordinator agrees.
10. **App:** a **From** row in the Check page's facts (page host, link behind ⓘ). The new findings already show under Why. Small edits in `CheckView` only.
11. **Evaluation and docs:** `Tests/Evaluation/disguised/` (sample files in git, plus `make-samples.sh` for what git can't hold: xattrs, bidi names, executable bits), `scripts/eval/disguise.sh` writing `research/evaluation/disguise-results.md`; static eval re-run; README (commands, the "Why not a blocklist" section, attribution), CHANGELOG `[Unreleased]`, STATUS.

### False-alarm budget (how each rule earns its place)
Before a rule ships, all four:
1. **Unit tests** with harmless fixtures: reserved names only (`.example`, `.invalid`, `.test`, 192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24), no real user links.
2. **Benign corpus in the eval:** `disguise.sh` also checks ordinary files that look close: `report.pdf`, `photo.jpg`, a real `.webloc` to an https page, an app named `Notes 2.app`, a `.command` that only echoes, names in Russian, Greek and Arabic (mixed-script must stay quiet on a whole word in one script; an Arabic or Hebrew name must not trip the direction rule unless it has the override characters themselves). Target: **0 benign files dangerous, 0 caution.**
3. **Real installers:** the 11 static-eval installers keep 0 dangerous. A new `scripts/eval/installers.sh` checks about 15 well-known Mac downloads (browsers, Zoom, Slack, Discord, VS Code, Steam, VLC, OBS…) fetched from their vendors, each given a WhereFroms pointing at its real vendor page. Target: **no new finding above low.**
4. **Lao's real files** (Lao runs it in Terminal.app, since Downloads is guarded): `scripts/eval/real-files.sh` runs the dev build's check over `~/Downloads` and `/Applications` and replays the Downloads-watch entries in the alert log, printing **only counts per rule and per verdict, no file names**. Target: **no new DON'T OPEN THIS; at most 2% of files move to Be careful.** A rule that misses the target is lowered to low/info or dropped, and the brief's table gets updated.

Done when: the plan is built, static eval still 17/17 attacks flagged and 0/11 installers dangerous, every simulated disguised sample caught, the benign controls quiet, and build (warnings as errors), `swift format lint --strict` and `swift test` pass.

### Decisions for Lao
1. **Bad-site sources.** (a) **Recommended:** curated reports + TweetFeed (CC0) + SSLBL IPs (CC0) now, as above. (b) Also ask abuse.ch/Spamhaus in writing for consent to put a filtered URLhaus/ThreatFox list in the public feed; I can draft the message, you send it. (c) No list at all: origin and disguise rules only.
2. **The existing MalwareBazaar hashes in `feed/v1.json`** fall under the same Section 7.3. Options: include them in the same consent request (recommended), or leave MalwareBazaar out of the next feed builds until abuse.ch answers. This touches the hash feed, so the coordinator merges whatever you pick.
3. **Live watch exec rule** (one line in `Watch.swift`, outside this session's files): in or out? Recommended in, if the coordinator agrees.

## Test plan sketch
- [ ] `ContentKind.sniff` says `machO` for `cffaedfe…`, `pdf` for `%PDF-`, `diskImage` for a `koly` trailer, `appleScript` for `FasdUAS`.
- [ ] `NameCheck` flags `photo\u{202E}gpj.app` (`name-direction-trick`), `invoice\u{2024}pdf` (`name-fake-dot`), `cv.docx.scpt` and `invoice.pdf.app` (`double-extension`); stays quiet on `Report 2025.pdf`, `résumé.pdf`, `Привет.txt`, `Notes 2.app`.
- [ ] A Mach-O saved as `photo.jpg` is `program-named-as-document` (high); a real JPEG named `photo.jpg` has no finding.
- [ ] A `.fileloc` to `file:///tmp/x` is `link-file-to-local`; a `.webloc` to `https://example.com` has no finding.
- [ ] A text `.scpt` with 60 blank lines then `do shell script` is `hidden-by-padding`; `«event sysoexec»` is `raw-apple-event`.
- [ ] `DownloadOrigin` reads a WhereFroms binary plist `["https://203.0.113.7/a.dmg", "https://page.example/"]` → link, page; `from-ip-address`.
- [ ] `IndicatorFeed.match(host: "cdn.bad.example")` hits a `bad.example` domain entry; `good.example` doesn't; a URL entry matches only its exact link; `verified` refuses bytes whose SHA-256 differs from the channel's.
- [ ] `PasteInspector` with a fake fetcher never fetches a listed host and reports `known-bad-site`; a redirect chain `a.example → bad.example → c.example` is flagged on the middle hop.
- [ ] `NetTracker` with a lookup marks a connection to a listed IP.
- [ ] Edge: a file with no WhereFroms (private window) gets no origin finding; a feed that's missing or doesn't verify means no list lookups, never an error.

## Risks & unknowns
- **Stale list:** AMOS rotates domains and the feed only rebuilds at releases, weeks apart. The list mostly catches reused infrastructure and old downloads. That's why community hits stay medium and behaviour rules stay the main defence.
- **TweetFeed noise:** researchers sometimes tweet a legitimate domain. The never-list, the MISP filter and medium severity limit the damage; the real-files run measures it.
- **Memory in the root watch:** 50,000 entries as Swift sets is a few MB. To be measured against the watch's ~20 MB; if it's much more, the watch keeps only domains and IPs and skips full links.
- **`blob:`/`data:` WhereFroms:** whether browsers record these isn't confirmed. Lao's real-files run will show whether any exist; if none, the rule stays but does little.
- **The hook's speed:** `guard check` runs on every Enter. The feed is only parsed when the text holds a link, and parsing time is measured in a test (target under 30 ms).
- **Licences can change:** abuse.ch's terms page shows an update dated 2026-10-21. The build script names each source and its licence in the feed header, and the README says where the data comes from.
- **Static eval needs a paused watch:** its command lines hold curl-to-shell text, which Lao's `--suspend` watch freezes. Lao pauses it (`sudo macx daemon pause --for 30m`) or runs it; until then the unit tests (fake fetcher) stand in.
- **Not checked:** browsers other than Safari, Chrome and Firefox (Arc, Brave, Edge are Chromium, so likely the same); macOS 15 behaviour of `.webloc` warnings (doesn't change the rules).

## Next steps
- [ ] Lao: approve the plan and pick decisions 1–3.
- [ ] Build steps 1–11 test-first on `claude/sharper-checks-1b072f`, committing per step.
- [ ] Lao: pause the watch for the static eval, and run `scripts/eval/real-files.sh` in Terminal.app.

## As built (2026-12-02)
All 11 steps are built on `claude/sharper-checks-1b072f`. Where the build differs from the plan above:
- **SSL Blacklist is gone.** abuse.ch retired its IP list on 2025-01-03 (the CSV is now only a header), so the "tracker" source is Feodo Tracker alone (CC0, a handful of addresses). Network-follower matches come mostly from curated and TweetFeed addresses.
- **Curated seed: 6 entries**, copied from the IOC sections of Unit 42's AMOS report and Malwarebytes' SHub report. Microsoft's ClickFix report was left out because its IOC list couldn't be read word for word; SentinelOne's page refused the fetch. More entries go in by hand, each with its link.
- **First real build** (2026-12-01): 5,298 entries (1,878 domains, 2,525 links, 895 addresses), 140 KB; 78 left out as popular or shared sites. Dynamic-DNS providers (MISP's list) and blog platforms count as shared platforms: only a customer's own subdomain can be listed.
- **`.terminal` key name** (`CommandString`, older `ExecutionString`) couldn't be confirmed from a primary source; both are read, and an XML file's text is scanned anyway.
- **One signed-feed cache** (`SignedFeed.swift`) now serves the hash feed and the bad-site list; `HashFeedSource` is the same class as before under a type alias.
- **The live watch's exec rule** is its own commit (it touches `Watch.swift`, outside this session's files): `curl`, `wget`, `nscurl`, `open` and interpreters fetching or opening a listed site raise `known-bad-site`, and `open applescript://…` raises `opens-script-editor`.
- **Evaluations (2026-12-02, f810ff7):** static eval on a GitHub macOS runner (so the live watch didn't need pausing): 17 of 17 attacks flagged, 0 of 11 installers dangerous, unchanged. Disguise eval: 18 of 18 caught, 14 of 14 controls quiet, on Lao's Mac and on the runner. Real files on Lao's Mac (Terminal.app, with the built list): 52 items, none got a stricter verdict, nothing newly dangerous. The only new rule that fired was `from-page-script` (low, 2 downloads), which settles the open question: browsers do record page-made `blob:` links.
- **Code review** (Sonnet): a redirect to a listed site was still requested, links quoted under `zsh -c` could freeze a shell, and several high rules could fire on ordinary files (documentation mentioning `applescript://`, local-file bookmarks, direction marks in Arabic and Hebrew names, long AppleScript comment headers). All fixed with regression tests (SharperChecksReviewTests.swift).
- **Not checked:** the From row's look in the app (launching a dev build sets off the watch), `osadecompile` run as root under launchd (as the user in the C locale it prints ordinary scripts by name), browsers other than Safari, Chrome and Firefox, IDN (non-ASCII) host names, which aren't converted to punycode on either side.

