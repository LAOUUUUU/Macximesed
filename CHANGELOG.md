# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/). The jobs still to do are in [STATUS.md](STATUS.md).

## [Unreleased]

### Added
- **Why it's slow** on the Performance tab: plain-words reasons from what's busy right now (Photos analysing your library, a busy web page, video playing somewhere), with what actually helps. Apple's processes are matched by their exact path in /System and never stopped. Apps using 15%+ CPU while you're in another app get a **Quit…** button (an ordinary quit, after asking). The row is named after the running app Quit will ask (Steam, not "Steam Helper"), and that app's own processes count towards it. A reason stays until it drops below 10%, so it doesn't blink. The app you're in, the app around it (a launcher whose game window is in front) and Macximesed itself are never called background apps. Also notes tight memory, running on battery and a disk over 90% full (read once a minute). Spotlight and window drawing aren't explained: they run as other users, and the app can't read their CPU time.

- **Small boosts on the Performance tab** (research/performance-v3/RESEARCH.md item 8, "a boost is a boost"), report only, each with a button that opens the Settings pane where you can change it:
  - *Moving wallpaper:* Why it's slow names the Aerial wallpaper when it's using even 2% CPU (Aerials play when the Mac locks and unlocks, and as the screen saver), with *Open Wallpaper settings*.
  - *Widgets:* while desktop widgets are shown, how many widget programs are running, whose they are (by Finder's app names) and the memory they hold (24 programs and 315 MB on a test Mac), with *Open Desktop & Dock settings*.
  - *Brightness:* the built-in screen's brightness (read from IOKit) when it's 60% or more, or 40% or more while the Mac is warm, with *Open Displays settings*.
  - *Charging heat:* charging while the Mac is warm, with Battery settings' Charge Limit (macOS 26.4 and later) and Optimized Battery Charging, and *Open Battery settings*.
- **Starts at login** on the Performance tab: other apps' launch agents that start with your login (`RunAtLoad` or `KeepAlive`; ones that only run on a schedule aren't listed), yours and the computer-wide ones, biggest first by what each one's program was using when the page opened (the order then stays put). Agents that only `open` an app are named and counted as that app (NGENUITY, not "open"), read the way `open` reads its arguments; a program reached through a symlink is matched where it really is; agents run by a script interpreter (sh, python3, osascript...) or `open -b` say *not measured* instead of claiming every shell's memory. An On | Off switch turns one off from your next login with `macx tune apply agent:LABEL` and back with `tune undo`, and an agent you turned off keeps its row so On stays within reach. *All startup items* goes to that page.

- **Minecraft check** (`macx games minecraft`, and Game tips on the Performance tab): for each Prism Launcher and Modrinth App instance, whether Java is Apple-silicon native, whether its memory suits the pack (over half your RAM, or a big pack on too little), and which speed mods are missing for its loader. Reads only.
- **Game tips:** your screen's refresh rate (games are capped there), and Roblox advice: use its own Maximum Frame Rate setting, no FPS unlockers.
- **Pause backups while playing** (While playing, shown only when Time Machine has a backup disk): stops a running backup and pauses automatic ones until the game quits, only if they were on, checked afterwards. Done by the background watch, and put back if the watch stops.

- **Risky tier** (`macx risky`, and a folded-away Risky section on the Performance tab): Spotlight indexing off, hibernation off, Power Nap off, and a purge of Time Machine's local snapshots. Three confirmations each; the old values are stored and an undo script is written; the purge is the one thing that can't be undone and says so. Turning off Apple's background agents isn't included: macOS 27 refuses it while SIP is on (tested).

### Changed
- **The background watch does far less work on a busy Mac:** file creates and renames that don't land directly in a folder the rules read (the launch-item folders, your Application Support and Downloads; most of eslogger's stream) are skipped with a byte search (about 1.5 µs) instead of a JSON decode (about 283 µs). The folder list comes from the rules themselves, and a test checks creates and renames in many more places where persistence can land (both shapes eslogger writes), so a new rule for another folder fails the tests until the list includes it. Every line eslogger sends still counts as a sign it's working. Every 5 minutes it hands freed memory back to macOS.
- **Snapshots draw whole pages:** `MACX_APP_SNAPSHOT_SIZE=WxH` sets the window size, the Performance page waits for its second sample before it's drawn (it used to be caught mid-animation), and its whole scrolled content is saved too (`*-performance-full.png`).
- **Closing the app window frees it:** the pages, their memory and their timers are dropped when you close the window, and rebuilt when you open it again.

### Fixed
- **Building on a Mac with only the Command Line Tools:** the macOS 27.2 SDK made SwiftUI's `@State` a macro whose plugin the Command Line Tools don't ship, so `scripts/install.sh` failed. It now builds through `scripts/swift.sh`, which checks a tiny `@State` view with the active SDK and, if that fails, uses the newest installed SDK where it compiles (26.5 today); `scripts/swift.sh test` also adds the Swift Testing plugin folder. With Xcode, nothing changes.
- **Startup items:** the status bar counted every finding ("2 to look at") while the page counted medium and up ("One needs a look"). Both count medium and up now.
- **Apps:** the *Unused for 90 days only* switch in the header had no label on screen.
- **Performance:** the SOCD row's line stopped at the end of its text instead of running across the page.
- **Snappier pages:** switching pages is a short cross-fade instead of a slide (which made SwiftUI re-measure the whole page every frame), only the first dozen rows of a long list ease in, and the Performance tab updates its numbers every 2 s without animating the whole list. Page switches measure 0-75 ms in a debug build. `MACX_APP_SNAPSHOT` also writes each page's time to `timings.txt`.
- **The app could crash on start when it wasn't running from inside Macximesed.app** (e.g. `macx app` from a development build): asking for the notification centre aborts the process there. Notifications are skipped in that case now, and the app no longer waits forever for a notification status it can't get. Crash report from 2026-11-24.

## [0.4.1] - 2026-11-25

### Added
- **Memory on the Performance tab:** the header says whether memory is fine or tight (macOS's own pressure level) and how much is swapped to disk, and the busiest list switches between **CPU** and **Memory** (each program's footprint, as Activity Monitor's Memory column). When memory is tight, the page says quitting the biggest users helps more than Boost.

### Fixed
- **The app used about 40% CPU doing nothing, and its memory kept growing.** The breathing live square and the moving progress hairline were SwiftUI animations that never stopped, and SwiftUI re-ran the whole window's layout every frame for them. They're drawn with Core Animation now, which runs in the system's render server. On Lao's Mac: idle CPU from about 43% to 0%, memory from 194 MB and growing to a steady 112 MB.
- **Updating from 0.3.0 didn't bring the app icon** to apps installed with `scripts/install.sh`: those updates replace only the macx program inside the app. macx now carries the icon itself, and an update adds it (and names it in Info.plist) when the app doesn't have it yet. .pkg and .dmg installs already had it.

## [0.4.0] - 2026-11-25

### Added
- **Beta channel, publishing side** (research/diagnostics-beta/RESEARCH.md step 5): `beta-build.yml` builds every push to `dev` with no secrets (tests, the commit stamped into `BuildInfo.swift`, a check that `macx --version` names it), and `beta-publish.yml`, always main's copy, re-hashes it, publishes only dev's tip, signs `beta-v1.json` with the beta key in the `beta` environment and uploads it to the rolling `dev` prerelease, keeping the last 15 builds. `scripts/release/make-beta-key.sh` makes the separate beta key, sets up the environment (main only, no reviewer) and writes its public half into `UpdateKeys.beta`. `sign-channel.sh --beta` signs with it and refuses a key that isn't the beta one. `dev` has a ruleset: no force-push, no deletion. Beta updates replace the binary, so they reach installs made with `scripts/install.sh`; .pkg and .dmg installs stay on stable releases.
- **An app icon** in the app's own style: a serif M in ink on paper, underlined by a hairline that ends in the small square that marks the live watch. No gradients, glows or shadows. Drawn by `scripts/make-icon.swift` into `Resources/AppIcon.icns`, which every bundle carries (`install.sh`, the .pkg, the .dmg and the app archive).
- **While playing** (research/performance-v2/RESEARCH.md), for games started with Play, set on the Performance tab, all off until switched on and all put back when the game quits:
  - *No mouse acceleration:* your external mice get macOS's linear-scaling switch (`kIOHIDUseLinearScalingMouseAccelerationKey`, live, no logout); the trackpad is left alone. What was there is saved first, so a crash can't leave it off.
  - *Game network:* the background watch (root) turns AWDL, AirDrop's radio, off while the game runs and back on afterwards (and when it stops). It only brings up what it took down. `macx games jitter` and *Measure Wi-Fi lag* show the spikes it's for (measured on Lao's Mac: average 13 ms, worst 91 ms).
  - *Do Not Disturb:* your own Shortcuts run when a game starts and ends (`shortcuts run`; the name is one argument).
  - *SOCD (snap tap)* per game: of A/D or W/S held together, the game sees only the last pressed. A keyboard tap exists only while that game is in front, keeps nothing, posts events in order so the game never sees both, and removes itself within a second if Input Monitoring or Accessibility is withdrawn (a tap left behind can freeze all input). The page warns that CS2 kicks for it on official servers and ESL bans it.
- **A Performance tab in the app**: macOS's heat state (*Running cool*, *Warm*, *Throttling*) with the CPU in use, the busiest processes by real CPU time every 2 s (background-priority ones marked), *Boost an app…* and *Boost off*, the reversible tweaks with On | Off switches, and your games with **Play** (Boost on, game, heat recorded, Boost off when it quits). Everything runs the app's own `macx` and shows in the status bar. Research for the next round (SOCD, game network, raw mouse, Focus) is in research/performance-v2/RESEARCH.md.
- **Independent testing with Atomic Red Team** (research/independent-testing/PLAN.md, results in research/evaluation/art-results.md): `.github/workflows/art.yml` runs 59 public attack tests and an ordinary workload against the live watch and `macx persist` on throwaway GitHub macOS runners (macOS 26 and 15), weekly and when the harness changes. What each test should produce was written before the first run. Latest: 30 of 33 caught, 0 false alarms. The runs found three bugs, fixed below: `sudo macx persist` checking root's home, the root watch locking you out of your own Macximesed folder, and the Rust compiler in `~/.rustup` raising a high alert.
- **A status bar along the bottom of the window** says what the app is doing: scanning startup items, measuring caches, finding apps, checking a file (with its path), each chamber stage (pinning and the malware list, building the VM, starting it, running the script, reading what it did), checking for and installing updates. When nothing is running it shows the watch and the last thing that finished. It replaces the watch line and version at the bottom of the sidebar.
- **The update pop-up.** The app asks the update channel at launch, every 6 hours and after the Mac wakes. A new version brings up a card with *Install now*, *When the screen goes to sleep* (the Mac is about to sleep but the network is still up), *When the Mac wakes up* (30 s after waking, for the network) or *Not now* (asks again the next day, or straight away for a newer version). A chosen time is kept for two days; the app restarts by itself after a scheduled install. With no window open, a notification says it's out. A security update says so in red. The status bar keeps an *Update X* link until it's installed.
- **The chamber from the app.** After checking a script on the Check page, a *Chamber* section offers **Run it in the chamber** (the main button when reading it couldn't settle it, as `macx check` suggests). It shows the chamber's verdict, what it saw and what the script printed, and **Quarantine…** when the verdict is *DON'T OPEN THIS*. The page's headline follows the worse verdict, so a script that reads as fine but steals in the chamber says *Don't open this.* The app and `macx chamber run` share one run (`ChamberSession`). Not offered for files the checks already call dangerous, or for apps and programs, which the chamber can't run.
- **The app moves.** Every change animates, quickly and quietly, in the same paper-and-ink style: pages ease in when you switch, the sidebar's ink bar slides to the page you pick, rows and settings sections ease in one after another, counts tick over, alert rows open and close smoothly, the On | Off switches slide, buttons answer hover and press, the info panels open from their corner, the Check page's drop area answers a file held over it, and the verdict eases in. While the watch is on, a small square breathes next to *Watching* (in the window, the sidebar and the menu bar panel). Loading shows a hairline with a moving ink segment instead of text alone. All of it stops when System Settings > Accessibility > Display > *Reduce motion* is on. For checking the design without Screen Recording, `MACX_APP_SNAPSHOT=DIR` makes the app draw every page, light and dark, into PNGs and quit.
- **Detonation chamber phase 2, skeleton** (research/detonation-chamber/PHASE2.md): the rules for what the coming fake internet and sleep stand-in record (`uploads-stolen-data`, critical, for sending a bait keychain, browser or wallet file or the canary password; `waits-before-acting`, medium, for 60 s or more of sleeps), `--follow`'s limits (3 rounds, 10 URLs, 5 MB each, downloads only), and finding a package's install scripts. `macx chamber run --follow` and `macx chamber run Installer.pkg` say they aren't built yet; before, a `.pkg` would have been fed to zsh as if it were a script.
- **.pkg and .dmg downloads** (research/installers/RESEARCH.md). Each release adds `Macximesed-X.Y.Z.pkg`, which puts the app in your `~/Applications` and `macx` in `~/.local/bin` (like `scripts/install.sh`) and opens first-run setup, and `Macximesed-X.Y.Z.dmg`. The `.tar.gz` stays. The app is signed on CI with a fixed self-signed certificate, *Macximesed Release Signing*, so Full Disk Access survives updates. It isn't notarized: the release notes now end with a big *free, so not signed by Apple* section on **Open Anyway** (added to the 0.2.0 and 0.3.0 pages too).
- **Whole-app updates** for those installs: the signed channel lists the app archive's SHA-256, and `macx update` swaps in the whole app after `codesign --verify --strict --deep` and only when its designated requirement equals the installed app's. Archives with anything but `Macximesed.app`, or with links, are refused. Installs from `scripts/install.sh` keep updating the binary.
- **The live watch sees 12 more kinds of event** (research/watch-events/RESEARCH.md): XProtect finding or removing malware, privacy permissions being granted (Full Disk Access, Accessibility, Screen Recording, Input Monitoring, keyboard and mouse control), configuration profiles being installed, accounts created, deleted, made administrator or given a new password, *Open Anyway* past Gatekeeper (critical for a file in the malware feed), code injected into another program, screen sharing and SSH logins. What you do yourself in Settings starts at medium, and only the program that acted is ever frozen, never XProtect, tccd or opendirectoryd. The watch only asks eslogger for events it lists, so macOS versions without `tcc_modify` still start it.
- **Updates in the Mac app:** Settings > Updates now says whether a new version is out (or that yours has a security problem) and has an *Install* button, then *Restart the app*. It runs the app's own `macx update`, so it has the same signature checks, rollback and Full Disk Access guards as the CLI. The hash feed line moved behind the ⓘ.
- **Empty the undo folder:** `macx undo empty` and Clean > *Empty undo folder (size)…* in the app delete every batch for good, after a confirmation that says how much space comes back. Cleaned files used to stay there until `macx undo purge` (older than 7 days only), and the app had no way to clear them.
- **Verbose logs:** `-v` (or `-vv`) on any command shows what macx is doing and writes it to `~/Library/Logs/Macximesed/cli.log`. The app logs to `app.log`; root runs and the background watch log to `/Library/Logs/Macximesed`, which only root can change. Levels trace/debug/info/warning/error, `MACX_LOG=debug` for the app and scripts, 1 MB per file with two older files kept. `sudo macx daemon log debug|info` (and `daemon install --log-level`) sets the background watch's level in its root-owned plist; the Freeze switch keeps it. Home folders are written as `~`, commands are logged by name only, and warnings and errors are copied to the system log.
- **Bug and crash reports:** `macx report` builds a report on the Mac (versions, watch status, macx's crashes from the last week, the last 20 alerts as time/severity/rule only, and the end of macx's logs), takes out personal details (home folder, account and full name, computer name, file names in your folders, app names, IP and MAC addresses, emails, file hashes), shows all of it, and then saves, copies or sends it. Sending encrypts the exact text on the Mac to the maintainer's key (CryptoKit HPKE, X25519 + ChaCha20-Poly1305) and posts it to a small Cloudflare Worker relay (`scripts/report-relay`, with Node tests) that forwards the unreadable file to a private Discord channel and returns a report ID. It keeps no IPs. Nothing is sent without a yes; sending stays off until the relay and key are set up. Crash reports come from the `.ips` files macOS writes, cut down to the crash; the root daemon leaves redacted summaries in `/Library/Logs/Macximesed/crashes` and never sends. Maintainer tools: hidden `macx report-keygen` and `macx report-open`. In the app, Settings > Problems has *Report a problem…* (describe it, make the report, read all of it, then Copy, Save… or Send) and an *Ask after macx crashes* switch; after a crash the app opens that panel once at launch.
- **Downloads watch switch:** Settings > Background watch has a *Downloads* switch that shows whether finished downloads are checked and turns it on or off, and `sudo macx daemon downloads on|off` does the same from a terminal (`macx daemon downloads` shows it without sudo; `macx daemon status` shows it too). The setting stays in the root-owned launchd plist, as `--no-downloads`: changing it rewrites only that switch and restarts the watch, through the administrator prompt in the app, so a stealer running as you can't turn it off.
- **`macx guard inspect` points at the chamber**, as `macx check` does: a script it rates *Be careful* or *partly unknown* gets `See what it actually does, safely: macx chamber run PATH`, with the path of the copy it inspected (the same bytes, by SHA-256). Both commands quote the path when the shell needs it (the copies sit under Application Support, which has a space).
- **Beta channel, client side:** `macx update --channel stable|beta` and Settings > Updates > *Get beta builds*. A dev build reports `dev-<commit>` (stamped into `BuildInfo.swift` by the build) and knows the release it comes after. The beta file has its own Ed25519 key list (never trusted for stable, and a test checks the lists don't overlap), its own sequence kept apart from the stable one, a 30-day expiry, and is refused if it carries a security floor, the hash feed or a stable release. Beta Macs still read the stable file: a newer release replaces a dev build, and the stable floor can force an update; a beta file never can. Switching to beta is refused until a beta key is built in. `SemVer` now ignores `+build`. Reports list the update channel.

### Fixed
- **`macx persist` missed four places the Atomic Red Team run used:** `/Library/StartupItems` (retired by Apple, so anything there is high `startup-item`), the main `/etc/sudoers` (read with sudo; lines that cache sudo forever, share it between terminals or skip the password are high `sudoers-weakened`, and any change shows in `--diff`), the `/etc/cron.*` folders (scanned like periodic scripts), and shell startup files, which only showed lines matching an attack pattern: each file is now listed whole too, so `--diff` shows any change to `.zshrc`, `.bash_profile` and the rest.
- **The ⓘ panels could be unreadable:** they were drawn inside the page, so rows further down could paint over them and their text showed through. They're real popovers now, in their own window above the page.
- **The background watch could lock you out of your own Macximesed folder.** On a Mac where `~/Library/Application Support/Macximesed` didn't exist yet, the first critical alert or quarantined download made it as root (the watch runs as root) and handed over only the case folder inside it. From then on your own macx couldn't save there: `macx persist --baseline` failed with *You don't have permission*. Every root-owned folder between your home and what the watch creates is now handed to you. Found by the Atomic Red Team run on a fresh runner.
- **Misses from the Atomic Red Team run** (research/independent-testing/PLAN.md), each with the test's real command as a test case:
  - *Decode and run outside the shell:* `exec(base64.b64decode(...))` in Python (also inside AppleScript's `do shell script`), Perl's `eval(decode_base64(...))`, Ruby's `eval(Base64.decode64(...))`, and decoding then calling `subprocess`/`os.system`, are `base64-to-shell` (critical). Decoding and printing stays quiet.
  - *Decoding into a file and running it:* base64 (or `b64decode`) written into a file that the same command then runs, also with the decoder in a variable set inside an `if`, is `base64-to-shell` (critical). The decoded script needn't have a `#!` line, so this is the only way to see it.
  - *Scripts from temporary folders:* a script started by its `#!` line from `/tmp` or a hidden folder is medium `exec-from-hidden-or-temp`. The watch used to see only the interpreter (`/bin/sh`). macOS Installer's own sandbox and `sh /tmp/x.sh` aren't flagged.
  - *VM checks by model name:* `sysctl -n hw.model | grep -v Mac` and `system_profiler SPHardwareDataType … | grep -v Mac` are `vm-check`.
  - *`launchctl submit`:* a background job that leaves no launch file is medium `new-launch-item`.
  - *Keychain and browser theft by command:* `security dump-keychain`, `security find-generic-password … Safe Storage`, and `cat`/`cp`/`ditto`/`zip`/`sqlite3`/`grep`… of `~/Library/Keychains`, Chrome's `Login Data`/`Web Data`, Safari's `Cookies.binarycookies` or Firefox's `logins.json`/`key4.db` are high `keychain-read` and `browser-data-read`. Ordinary password lookups (`security find-generic-password -s github.com -w`) aren't flagged.
  - *A hidden file right in the home folder* (`~/.helper`, where AMOS puts its backdoor) wasn't counted as hidden at all: only hidden *folders* were. It's now high.
- **False alarm from the same run:** a developer tool deep inside a hidden folder at the top of the home folder (the Rust compiler in `~/.rustup/toolchains/.../bin/rustc`) was a high alert. It's now low.
- **`sudo macx persist` checked root's home folder instead of yours.** Under sudo it read `/var/root` and root's crontab, so your own launch agents, shell startup files, hidden folders and crontab were left out of the scan and of `--diff`. It now checks the home and crontab of the user who ran sudo (`SUDO_USER`), as well as root's crontab. Found by the Atomic Red Team run.
- **Self-signed programs were called ad-hoc.** A program signed with a certificate that has no Apple developer team (like Macximesed's own *Macximesed Local Signing* and *Macximesed Release Signing*) showed as "ad-hoc (no identity)" in `macx persist`, `macx check` and the watch. It now shows as *self-signed (certificate name, no developer team)*, with rules of its own (`self-signed-program`, `self-signed`, `self-signed-downloaded`). It still counts like ad-hoc, since anyone can make such a certificate.
- **The network follower forgets what it saw.** The background watch remembered every connection it had ever reported, for as long as it ran. It now forgets an alert's connections once nothing from that alert is followed (5 minutes after the alert, or sooner when the processes are gone).
- **The feed build retries MalwareBazaar.** Its API answers *502 Bad Gateway* under load, and a tag that failed was skipped: the first build with a key got 20 hashes because `AMOS` and `macos` both hit a 502. A query that fails is asked again for fewer samples (1000, 250, 100, 50), since big answers are what time out. Tags that only name macOS malware also keep zipped apps and shell loaders (sh, zsh, bash), and every recent Mach-O and disk image sample is added however it was tagged. The build log shows how many samples each tag had, how many were kept, and which file types were left out as not macOS.
- **`macx persist` missed browser policies in installed configuration profiles.** In a `.mobileconfig` file a custom-settings payload keeps its preference domains in `PayloadContent`; once installed, `profiles show` puts them one level down, under `PayloadContentManagedPreferences`. A profile forcing Chrome (or Brave, Edge, Firefox...) settings was reported as low *installed by hand* instead of high *browser policy*. Found by installing a harmless test profile on macOS 27.0.1; its real `profiles show` output is now a test fixture.
- **The background watch only trusts a signed malware feed, and picks up new ones by itself.** It runs as root but read the feed from your Application Support folder, which anything running as you can write: a stealer could have emptied it to hide from the known-malware check. `macx update` and the daily check now save the signed channel next to the feed, and the watch checks the signature and the feed's SHA-256 again, refusing an older signed pair. It used to read the feed once at startup; it now looks again every minute. A cache saved by an older macx has no signed channel next to it, so the watch uses no feed until the next update check saves one.
- **The background watch no longer grows without limit.** Its loop runs on the main thread and never returns to a run loop, so nothing drained Foundation's autorelease pool: every chunk read from eslogger stayed in memory, and so did every 1 MB piece of each program it hashed. Memory grew by exactly the bytes read: 114 MB after three hours on a normal day, 370 MB under file load in the runtime eval. Reading (`LineReader`) and hashing now drain a pool per chunk. In a test, reading 400 MB of events took 6 MB instead of 409 MB.
- **`brew upgrade` no longer sets off high alerts.** Homebrew's own Ruby isn't signed, so each cask it updated and cleared the quarantine flag on was a high *quarantine removed* alert, and its downloads then showed up as *A flagged program connected out*. The watch now asks Gatekeeper (`spctl --assess`) about the file itself, on a queue of its own because that takes 0.5–2 s on a big app. If Gatekeeper accepts it as notarized or Apple's, removing the flag gains an attacker nothing, so the alert is low and not followed on the network. Anything else stays high and says what Gatekeeper decided. The rule still never trusts a program by its path (`/opt/homebrew` is writable by you). `macx watch --replay` does the same check.
- The app's *Freeze* switch reinstalls the background watch, and the reinstall dropped `--no-downloads`, which would have turned a switched-off Downloads watch back on. It now keeps it.
- The folder of inspected copies (`~/Library/Application Support/Macximesed/Inspected`) was created with default permissions (0755). It's now private (0700), and one made by an older macx is tightened the next time `guard inspect` saves a copy. The copies themselves were already owner-only and not executable.
- The Updates row showed the hash feed line ("1 known samples") instead of whether an update was available.
- The Clean page and `macx clean` said "nothing is deleted", which stopped being true once *Empty undo folder* existed. They now say that cleaning moves things to the undo folder and that only *Empty undo folder*, `macx undo empty` and `macx undo purge` delete for good. After a clean, `macx clean` names `macx undo empty` as well as `purge`. The app's dialogs and notes (Clean, Apps, Startup items) and `macx chamber run` said *undo store* in places; everything you read now says *undo folder*, like the *Empty undo folder* button.
- **Sizes agree between the CLI and the app.** The CLI divided by 1024 and the app by 1000, so the same 5 GiB undo folder was 5.0 GB in `macx undo` and 5.37 GB in the app. Both now use one formatter (`formatBytes`) in decimal units, 1 KB = 1000 bytes, as Finder and About This Mac count storage: it's 5.4 GB in both. Memory keeps binary units (1 KB = 1024 bytes), as Activity Monitor and `top` show it: the busiest processes in `macx scan` use `formatMemory`.

## [0.3.0] - 2026-11-24

### Added
- **Downloads watch:** the background watch checks every finished download in `~/Downloads` (browser temp names are understood, subfolders skipped) with the full file check, offline, on its own queue. *DON'T OPEN THIS* is quarantined automatically into an incident case and the undo store, owned by the user, with a notification. `macx undo restore` adds a restored download to an allow list, so it isn't quarantined again. `--no-downloads` turns it off.
- **First-run setup** in the Mac app (research and design in `research/app-onboarding/RESEARCH.md`, approved 2026-11-24):
  - **Screens:** welcome; then Full Disk Access, the background watch, notifications and extras; then a Ready summary.
  - **Live checks:** every step checks every second, and Continue appears once the check passes. If eslogger is refused, the watch step sends you back to Full Disk Access.
  - **Full Disk Access:** the app itself can be dragged into the list.
  - **Password note:** before the prompt, the setup says that the "couldn't verify this script" line comes from macOS.
  - **Motion:**
    - the menu bar mark draws itself;
    - steps slide in;
    - the live checks breathe while waiting and fill when they pass;
    - a progress line runs along the bottom.

    With Reduce Motion it's plain fades.
  - **Every step can be skipped**, and Settings has *Run setup again*.
- **The app shows alert notifications itself while it's open** (`AppNotifications`, the same 10-second throttle, high and critical only), with its own permission. The background watch skips its `osascript` notification while the app runs. It checks the app's process (its path, `KERN_PROCARGS2` arguments and user id), not a file, so a stealer can't silence the fallback. `macx daemon status` shows which one is showing alerts.
- **Updates can't cost Full Disk Access:** they never install as root, are held back if the signing identity is missing, and roll back if the app's designated requirement changed after re-signing (checked with the real codesign on a copy of the installed app). The background watch restarts itself on the new binary after an update (exit 75; launchd relaunches it), so no sudo restart is needed.
- **`macx top`** (step 7): live throttle view with thermal state and pressure, a heat and load strip, and the busiest processes by real CPU time (libproc `proc_pid_rusage`).
- **`macx boost`** (step 7): on, off, status, measure. Background priority for your busiest other apps (`setpriority PRIO_DARWIN_BG`, the call `taskpolicy -b` makes), App Nap off for the focus app, Reduce Transparency and Reduce Motion, caffeinate. A crash-safe ledger saves each change before it's made. Apple's and other users' processes are never touched. `measure` compares a CPU benchmark with and without Boost; on the first real run it found no difference (−1.8%, within noise), because nothing was competing hard.
- **`macx tune`** (step 7, the Medium tier): reversible settings and switching off third-party launch agents, each with its own ledger.
- **`macx games`** (step 8): game finder (category, Game Mode keys, known games and launchers, Steam manifests, CrossOver bottles, user-added), how best to run each (native, Rosetta with the macOS 27 warning, CrossOver, cloud), and `play` with Boost, the Metal HUD, a heat timeline and a session summary. If macx stops mid-game, the next macx run turns Boost off once the game has quit.
- **The chamber uses the Intel work:** the agent traces `StraceLog.traceSyscalls` (so Intel's `open`/`creat` reads are seen), and setup checks every kernel with `ChamberKernel.prepare` for both chips. An Intel kernel is no longer installed unchecked.
- **`macx chamber`** (setup, run, status, remove): the detonation chamber, end to end. Pinned Alpine downloads with SHA-256 checks; a per-run boot image with Mac stand-ins (canary password), bait files and the sample; Apple's Virtualization framework with no disk or network; strace judged with the live-watch and chamber rules (VM checks across pipes, repeated reads collapsed); quarantine into an incident case. `scripts/install.sh` and the updater now sign with the `com.apple.security.virtualization` entitlement (`scripts/macx.entitlements`). `macx check` points scripts it can't settle at the chamber.
- **Light chamber on Intel Macs (data side):** a pinned x86_64 manifest (`data/chamber/manifest-x86_64.json`, Alpine 3.24.4, 15 files, 52 MB, verified the same way as aarch64), and `ChamberKernel.prepare`, which turns Alpine's kernel into what `VZLinuxBootLoader` boots: it unwraps the EFI-zboot gzip on Apple silicon and checks the arm64 `Image` magic, and checks the bzImage header on Intel. Unknown formats, an ELF `vmlinux` and corrupt gzip are refused. Not booted on an Intel Mac yet.
- **Strace reader on Intel:** `StraceLog` also reads `open` and `creat`, which Intel programs use instead of `openat`, so keychain and browser-data reads aren't missed there. `StraceLog.traceSyscalls` is the one list the guest agent should trace; x86-only names carry strace's `?` so the same list works on arm64.
- **Mac app and menu bar item** (roadmap step 11, research and design in `research/app-ui/RESEARCH.md`).
  - **How it's built:** windows and the status item are AppKit; the screens are our own SwiftUI parts, with no stock lists, forms, toolbars or glass popovers.
    - Type: New York for sentences of state, SF Mono for anything technical.
    - Colour: paper and ink, red only for critical, high and off.
    - Helper text sits behind ⓘ buttons.
  - **Screens:** Protection, Startup items, Check a file, Clean, Apps and Settings.
  - **Alerts are grouped by rule and program**, because one day of development logged 721 alerts, 568 of them one rule. "Expected" hides a non-critical group in the app only.
  - **One executable:** `LSEnvironment MACX_APP=1` in the app's Info.plist starts the app when it's opened from Finder, the Dock, `open` or a login item. Shell runs and the daemon stay the CLI, and `macx app` opens it from a terminal. The bundle id, signature and Full Disk Access are unchanged.
  - **The menu bar reads the real daemon:** `launchctl print`, the daemon's status file, the pause file and the alert log, every 2 seconds. Nothing needs root.
  - **Cost of linking the app into one binary**, measured as a release build on an M3:
    - binary: 4.9 to 6.5 MB per architecture;
    - an idle CLI process: 11.7 to 14.3 MB of memory.
  - **Auto-update adds the app switch (`LSEnvironment`) to bundles installed before the app existed**, so an updated Macximesed.app opens as the app.
  - **Root actions** (pause, resume, install, restart, uninstall) run the app's own `macx daemon …` through the administrator prompt.
- **`sudo macx daemon pause [--for 1h]` and `resume`:**
  - While paused, the background watch still logs alerts but sends no notifications and freezes nothing.
  - The pause ends by itself, after 24 hours at most.
  - The pause file must be root-owned and not writable by anyone else, or it's ignored. A stealer running as you can't pause the watch.
- **Light chamber boot test:** a 52 MB Alpine Linux VM booted with no disk or network, ran a harmless pretend stealer in 1.6 s, and the real strace trace (`Tests/Fixtures/chamber-strace-pretend-stealer.txt`) is judged *DON'T OPEN THIS*. `StraceLog` now splits the console's `\r\n` lines.
- **Light chamber pieces:** `StraceLog` turns the guest's `strace -f` output into chamber events. It covers exec with parent tracking, open and create, rename, connect, exit, unfinished and resumed calls, and C-string escapes, and skips anything unreadable. There's a new `network-attempt` chamber rule. `CPIOArchive` writes the newc initramfs the chamber boots from; macOS's own `cpio` lists it, and it refuses `..` paths.
- **Detonation chamber, host side** (`Sources/MacxCore/Chamber.swift`, not wired to a command yet). It reads a guest VM's eslogger log as untrusted data and judges only the sample's own process tree. It adds chamber rules (`reads-keychain`, `reads-browser-data`, `reads-wallet`, `vm-check-then-quit`), gives a verdict (*DON'T OPEN THIS* / *Be careful* / *Nothing seen*, never "safe"), pins the sample by SHA-256, and quarantines it into an incident case and the undo store. The eslogger parser now reads `open`, `exit` and event times.
- **VM-check rule** (`vm-check`, high) in `guard`, `check`, `persist` and the live watch: a hardware query (`system_profiler`, `ioreg`, `sysctl hw.model`) next to a virtual-machine name (VMware, QEMU, VirtualBox, Parallels, "Apple Virtual Machine", VirtualMac). That's how AMOS dodges analysis. Scripts are checked across lines. None of the 11 real installers in the static evaluation trip it.

### Changed
- README, `macx privacy` and the watch's refusal message say to give full access, not specific folders, on macOS 27.3 and later (eslogger needs full Full Disk Access).

## [0.2.0] - 2026-11-24

The first release: the antivirus side is complete (the checklist in STATUS.md), plus Safe cleanup, app removal and the signed auto-update channel.

### Added
- **Background watch:** `sudo macx daemon install` runs `macx watch` as a launchd daemon from Macximesed.app, with `status`, `restart` and `uninstall`. High and critical alerts show as notifications, grouped to one every 10 seconds. The daemon records its state in `/Library/Logs/Macximesed/status.json` and stops cleanly when eslogger is refused. `macx alerts [--follow]` reads saved alerts. `macx persist` recognises Macximesed's own daemon, but only when it runs the installed macx.
- **Configuration profiles in `macx persist`** (`profiles show -output stdout-xml`; computer-wide ones under `sudo`). Each profile's payloads are sorted by what they can do. Trusted certificates, proxies, forced browser settings or extensions, privacy grants and Gatekeeper changes are high on a Mac without MDM. DNS, VPN, content filters and managed login items are medium. Every hand-installed profile is low, and on an MDM-managed Mac everything is info. Profiles are in the baseline, so `--diff` shows a new one.
- **Network watching.** `macx watch` follows every process behind a high or critical alert, and what it starts, for 5 minutes, and raises a high `network` alert for each new remote address it connects to (`--net-interval`, default 20 ms, 0 turns it off). `macx net PID` does the same for one process by hand. Sockets are read with libproc, so no `lsof` or `nettop`. Measured in `research/evaluation/network-results.md`: connections open 50 ms or more are always seen at 20 ms, while connections that close within a few milliseconds are often missed. Polling costs about 0.3% CPU.
- **Signed malware hash feed** (`feed/v1.json` on GitHub Pages): listed with its SHA-256 in the signed update channel, downloaded by the daily update check, and checked offline by `macx check` and `macx watch` (new critical `known-malware` alert). Built by `scripts/release/make-feed.py` from `data/hashes/curated.tsv` and, with a `MALWAREBAZAAR_KEY` secret, MalwareBazaar's macOS samples.
- Research brief and 12-step plan (`research/macximesed-v1/RESEARCH.md`).
- `STATUS.md` (job list) and `CHANGELOG.md` (history).
- Swift package: `MacxCore` library, `macx` command-line tool, tests.
- `macx scan`: read-only report of protections, top processes, disk use and thermal state.
- GitHub Actions CI:
  - format lint;
  - a test matrix on macOS 15, macOS 26 Apple silicon and macOS 26 Intel, building with warnings as errors and smoke-running every read-only command;
  - Address and Thread Sanitizer runs;
  - a line-coverage summary;
  - a universal (arm64 + x86_64) binary artifact.
- CodeQL security analysis (on push and weekly), Dependabot for actions and Swift packages, and a release workflow that publishes a universal binary with notes from this file when a `v*.*.*` tag is pushed.
- `.swift-format` config. The code is formatted to it.
- Undo store: cleanups move files into `~/Library/Application Support/Macximesed/Undo/<batch>/` with a manifest. `macx undo list`, `macx undo restore <id>` (never overwrites anything new), and `macx undo purge --days 7` (the only real delete, asks first).
- `macx clean` with the **Safe** tier: third-party caches (one item per folder), user logs, Xcode DerivedData and DeviceSupport, Simulator caches and the npm cache, with `--dry-run`, `--only`, `--include-in-use` and `-y`. Caches of running apps are skipped. Apple caches, `~/.cache` and empty items are never included.
- `macx apps`: lists apps with size, architecture (Apple silicon, Intel or Universal, read from the Mach-O header) and last use (Spotlight, or `~` estimated from the app's own files). Filters: `--unused [--days]`, `--intel`, plus `--sort`.
- `macx apps remove`: uninstalls an app and its exact-match leftovers into the undo folder. Refuses running apps, apps on the sealed system volume, and built-in Apple apps, but allows Apple's App Store apps.
- `macx apps leftovers`: finds files of apps that are gone, by vendor of reverse-DNS names, and can move them to the undo folder.
- `macx persist`: finds everything set to start by itself and flags AMOS-style tricks.
  - **Sources:** launch daemons and agents (system and user), login items and background tasks (from `sfltool dumpbtm`), cron, shell startup files, and hidden folders in Application Support.
  - **Rules:**
    - fake `com.apple.*` labels and folders;
    - shell loops;
    - hidden-folder and temp-folder programs;
    - missing, unsigned and ad-hoc programs;
    - download-to-shell, base64-to-shell, quarantine stripping, and password prompts or checks.
  - **Signatures** are read through the Security framework, and root-only files are reported as unreadable, not unsigned.
  - **Baseline:** `--baseline` saves the current state, and `--diff` shows what changed since.
- **No privacy popups.**
  - Without Full Disk Access, macx stays out of every folder macOS guards: Documents, Desktop, Downloads, Pictures, Movies, Music, `~/Library/Containers`, Group Containers, iCloud Drive and `/Volumes`.
  - It reports what it skipped instead. That covers app discovery, leftovers, cleanup and signature checks.
  - Full Disk Access is detected without a prompt, by trying to open the TCC database.
- `macx privacy [--open]` shows Full Disk Access status, who owns macx's permissions, and what's skipped. `--open` opens the Settings pane.
- `scripts/install.sh` installs one stable `macx` (`~/.local/bin` by default).
  - The installed copy relaunches itself as its own responsible process (`responsibility_spawnattrs_setdisclaim`), so Full Disk Access is granted to macx itself, not to the terminal.
  - Development builds in `.build/` keep the terminal's access.
- Community files:
  - `CONTRIBUTING.md`: setup, branches, test-first workflow and the rules the code keeps;
  - `SECURITY.md`: private reporting, scope, and what to do if your Mac is infected;
  - `CODE_OF_CONDUCT.md`;
  - issue forms for bugs, detection reports and feature requests, with security reports sent to private reporting;
  - a pull request template;
  - `.editorconfig`.
- `macx check`: checks downloads before you open them.
  - **What it reports:** signature (Security framework), Gatekeeper's decision (`spctl`), the quarantine flag (who downloaded it and when), SHA-256, and what the file sets up to run (embedded launch daemons and agents, login items, system extensions, privileged helpers, package install scripts).
  - **Content scan:** scripts, package scripts, compiled AppleScript and the files inside disk images are scanned for stealer patterns, and base64 payloads are decoded and shown.
  - **Disk images** are mounted read-only and hidden with `diskutil image attach`, falling back to `hdiutil` on older macOS, then ejected.
  - **Result:** one of three verdicts, with exit code 2 for dangerous. Optional `--online` MalwareBazaar lookup (hash only).
- `macx guard`: the paste-to-shell guard.
  - **History scan:** zsh extended or plain history (with zsh's metafied bytes decoded), Terminal's `~/.zsh_sessions`, bash with optional timestamps, fish, and `$HISTFILE`. Base64 payloads are decoded and checked too.
  - **`clipboard`** checks what's on the clipboard, and **`check -- CMD`** checks one command (exit code 2 for dangerous).
  - **Opt-in zsh hook** (`guard install` / `uninstall` / `status`): it stops a dangerous command once on Enter, and Enter again runs it.
- `macx watch`: live watch through `eslogger` (`exec`, `create`, `rename`, `deleteextattr`, `btm_launch_item_add`).
  - **Rules:**
    - download-to-shell and base64 payloads (decoded);
    - password prompts and `dscl -authonly` checks (the password is masked);
    - quarantine removal;
    - new launch items, critical when they're fake `com.apple.*` ones;
    - hidden `.com.apple.*` folders;
    - new background items running unsigned programs;
    - unsigned programs starting from hidden or temp folders.
  - **Options:** `--suspend` freezes the process behind a critical alert, and alerts are logged to `~/Library/Logs/Macximesed/watch.jsonl` (owned by the user under sudo). `--replay FILE` checks a saved log.
  - **Parser:** follows Apple's `es_message_t` field names and treats every field as optional.
- `macx guard inspect`: downloads what a pasted command would run, the way curl would and without running it, then reads it.
  - **Behaviours it reports:** password prompts, `dscl` checks, keychain, browser or wallet data, uploads, launch items, closing Terminal, hidden code, and more downloads (followed one level).
  - **Facts it reports:** bare IP, plain http, a redirect, a site new to your shell history, or a program instead of a script.
  - **Running it:** it runs the exact copy it inspected, saved owner-only. Dangerous results need you to type `RUN`.
  - **Hook:** the zsh hook now routes download-and-run commands to `inspect`, and `guard check` exits with 3 for them.
- Disguised commands are now caught: split quoting, backslashes, `$'\x..'`, variables set earlier in the paste, `$(printf …)`, `echo … | rev`, and `echo "…" | sh`. Download-and-run is also found in its two-step form (`curl -o f URL && sh f`, `curl -O URL; ./f`).
- **Updates through a signed channel on GitHub Pages** (`macx update [--check] [--notices on|off]`).
  - **Daily check:** macx checks once a day and notifies. Below the signed security floor (`minimumSafe`) it updates itself before running the command.
  - **Signing:** Ed25519 with the public key built into macx. Files carry a sequence number (no rollback) and a 90-day expiry (no replays).
  - **Downloads:** each one must match the signed SHA-256, be Mach-O, be newer, and report the signed version. The swap is atomic, and `macx.previous` is kept.
  - **Publishing:** `channel.yml` signs in the protected `release` environment (maintainer approval) and deploys to Pages. Releases call it automatically, and it can be run by hand to raise or clear the security floor.
- **Incident response** (`macx incident list|show|contain`).
  - **Cases are recorded** by `watch` for every critical alert, after the freeze and while the process still exists, and by `persist --case`.
  - **Each case keeps:**
    - read-only, non-executable copies of the files involved, plus every non-Apple program in the process chain (files over 50 MB are hashed, not copied);
    - SHA-256, mode, owner and modification time for each file;
    - the process ancestry and descendants;
    - the alert timeline;
    - a `summary.md` with next steps.
  - **`contain`** moves launch items, hidden Application Support folders and temp-folder programs into the undo store, never anything under `/System`, `/usr`, `/bin` or `/sbin`. It prints `launchctl bootout` commands and the credential-rotation checklist.
- **Wider persistence coverage in `macx persist`.**
  - **Flagged:** authorization plugins (high), login and logout hooks (high), non-Apple PAM modules (high), `DYLD_*` library injection in launch plists (high), periodic and `.local` scripts (medium, also scanned for patterns), sudoers.d files (medium) and `at` jobs (low).
  - **Listed for the baseline:** app extensions (`pluginkit`, non-Apple only), system extensions, kernel extensions, and Chrome-family and Firefox-family browser extensions.
- **Benign persistence suite:** 10 launch items modelled on common legitimate software, each with its real kind of signature. No high or critical findings allowed. The one known medium is Homebrew's ad-hoc signed services.
- **eslogger benchmark** in `scripts/eval/runtime.sh`: CPU, memory and events per second with macx's events, and with `open` added.
- **Decision log** in the research brief: the final Extreme decision, and network polling marked as not built yet.
- **First runtime evaluation results** (`research/evaluation/runtime-results.md`). All 7 simulated steps alerted in 47–245 ms, each freeze followed within 5–9 ms, children were frozen, and overhead was about 2% CPU. It also measured the cost of `open` events.
- **App bundle:** `scripts/install.sh` installs `~/Applications/Macximesed.app` (background-only, ad-hoc signed, sealed) with `~/.local/bin/macx` linked into it, because macOS 27 ignores Full Disk Access for bare binaries. `macx privacy` names the app to add.
- **Updates inside the app bundle:** the updater re-seals the bundle, sets its version, and keeps the previous binary in Application Support so the seal stays valid.
- **Stable signing:** `scripts/install.sh` and the updater sign Macximesed.app with an "Apple Development" identity, or else a local self-signed "Macximesed Local Signing" identity (no Apple ID needed). They find it in the keychain (a free certificate from Xcode), or `MACX_SIGN_IDENTITY`. That gives macOS a stable identity, so Full Disk Access survives rebuilds and updates. Without one they fall back to ad-hoc, which macOS 27 doesn't honour for Full Disk Access.

### Changed
- **No more guessing from names.**
  - Cache and leftover owners now come from Spotlight's index of every bundle ID on disk (an exact ID, or the ID plus a dot), and tool caches from the tools themselves (`brew`, `npm`, `pip3`, `yarn`, `pnpm`).
  - Unattributed caches are labelled "unknown owner" and need `--include-unknown` or `--only`.
  - "In use" now means a process has a file open inside the item (through libproc), or its app is running (by exact bundle ID).
  - Removed: the hand-made list of Apple cache names, matching on words in app names, and the list of top-level domains.
- Apps are found anywhere through Spotlight, falling back to `/Applications`, `~/Applications` and `Applications` on each mounted volume. `macx apps` shows each app's folder.
- `macx apps remove` only moves exact bundle-ID leftovers. Folders matched by name are listed, and moved only with `--include-name-matches`.
- `macx apps leftovers` skips app-group IDs (`group.*`, `systemgroup.*`) and empty items.
- Xcode DerivedData uses the custom location set in Xcode's settings, if there is one.
- System tools run with `LANG=C` and `LC_ALL=C`, so output is the same on any language setting.
- Architecture labels depend on the Mac's CPU, so Intel Macs see "Intel" and "Apple silicon only (can't run here)".

- **Unknowns.** Inspection reports code it can't resolve as *unknown*, which keeps the verdict above "ok": `eval` or `sh -c` of a variable, downloads from links computed at run time, programs downloaded and run, and scripts written then run. In pastes, a variable set from a download is followed back to that download.
- **Combination scoring.** A single browser, keychain or wallet touch is *high*. Credentials plus an upload, or a password prompt plus `dscl` or credentials, is a critical `stealer-pattern`.
- **Verified running.** `guard inspect` checks the saved copy's SHA-256 again before running it. Pipe-form scripts are fed to the interpreter on stdin, and everything else runs from a fresh private copy that's deleted afterwards.
- **Whole-tree suspend.** `watch --suspend` freezes the flagged process and all its descendants top-down (re-reading the tree for late children), and shows who started it.
- The README has a table of what the live watch observes and what it can't prevent.
- CodeQL runs on `main`, pull requests and weekly, not on every `dev` push, because it was holding the scarce macOS runners.

- **Partly unknown verdict.** When the only findings are things that couldn't be checked, the verdict is *partly unknown* (nothing dangerous in what could be read, parts unchecked), not *Be careful*. `guard inspect` now prints those parts under *Can't tell*.
- **Apple-named items in scripts are high:** `fake-apple-launch-item` and `fake-apple-folder` now apply to scripts too.
- **Evaluation harnesses:**
  - `scripts/eval/static.sh` covers 17 harmless attack simulations and 11 real installers, and records the results in `research/evaluation/static-results.md`;
  - `scripts/eval/runtime.sh` (needs sudo) covers detection, delays, work done before the freeze, child freezing and overhead.
- `macx watch --log FILE`. The watch log now has millisecond timestamps and records each freeze.

### Fixed
- **Full Disk Access showed "Off" on macOS 27** (in the app, `macx privacy` and first-run setup) while it was on. macOS 27 blocks direct TCC.db access, and the user database isn't at the old path. The check now lists a folder only Full Disk Access opens (`~/Library/Safari`, `Mail`, `Messages`, `Cookies`, `Suggestions`), which fails quietly, with no prompt, when access is off.
- **Settings in the app:** the "This app" settings were squeezed onto one line; each now has its own row.
- **The app's Install button failed after the password.** AppleScript's admin shell runs as root with no SUDO_USER, so `daemon install` couldn't tell whose Mac it was. The app now passes `MACX_USER`, and the password dialog says what each action is for.
- **False alarms in the live watch** (from Lao's real alert log, 2026-11-24):
  - **Arguments aren't code:** command patterns only count when a shell or interpreter runs them, or when the tool is the attack itself (`dscl -authonly`, `xattr -d com.apple.quarantine`). `macx guard inspect -- "curl…|zsh"`, commit messages and `sudo` wrappers no longer alert (46 + 2 false criticals from the evaluation).
  - **Heredocs written to a file aren't run:** `cat > f <<EOF … EOF` bodies are skipped, while heredocs fed to a shell still count.
  - **Updaters:** a signed third-party app clearing the quarantine flag (its updater, such as Discord's ShipIt, 564 times) is low, not high. xattr and unsigned programs stay high.
  - **Developer builds:** unsigned programs from developer build folders (`.build`, `DerivedData`) are low.
  - **Don't delete macOS:** alerts naming a macOS program (/bin/zsh, dscl, sudo) now say "macOS's own program: don't delete it", in the terminal, the log (`systemProgram`) and the app, and the app no longer offers "Show in Finder" for them.
- Preference writes to the global domain now use `kCFPreferencesAnyApplication`; "NSGlobalDomain" as a CFPreferences app ID wrote to a stray domain.
- **Runtime evaluation harness measured the wrong processes.** With the re-launching installed macx, it sampled the idle parent and the background daemon's eslogger. It now follows the tree from the watcher it started. The eslogger benchmark goes through a hidden `macx eslogger EVENTS…` (root only, event names only), so Full Disk Access is Macximesed's and not the terminal's. The busy-loop counter is appended instead of rewritten, because a freeze could land while the file was empty.
- **`macx watch` ignored SIGTERM and SIGHUP.** Its handler ran on the main queue, which never got a turn because the main thread is blocked reading eslogger. It now has its own queue.
- **Stopping the installed `macx` stops all of it.** The installed binary re-launches itself to own its permissions. The parent used to ignore SIGTERM and SIGHUP without passing them on, so `kill` on it left the child running. That's how three root `macx watch --suspend` processes from evaluation runs kept going for hours. It now forwards SIGINT, SIGTERM and SIGHUP, and the runtime harness also stops its watchers by their log folder.
- **`macx daemon restart` failed with launchd error 5**, because `bootout` returns before the job is gone. It now waits for the unload and retries the load. `macx daemon status` marks a stale "watching" message when launchd says the job isn't loaded.
- **Full Disk Access for macx itself works** (macOS 27.0.1). tccd's log showed the cause: `Failed to match existing code requirement`. The Full Disk Access entry still held the ad-hoc signature from when it was first added, and switching it off and on never updates that. Removing the entry and adding the signed app again fixed it. `macx privacy` and the watch's refusal message now explain this.
- **`sfltool` stall explained and fixed.** Without root, `sfltool dumpbtm` asks for the `system.privilege.admin` right, which puts up an admin-password dialog and waits for it. That's a few seconds when Touch ID answers, forever on CI where nobody can, and the dialogs queue when several run at once (5 at once: the last waited 13 s). As root it answers at once with no dialog. `macx persist` now reads login items and background tasks only under `sudo` and says so otherwise, which also makes it faster without sudo (2.7 s down to 0.95 s).
- **zsh paste guard:** a flagged command now needs a typed `RUN`. Pressing Enter a second time no longer runs it.
- **`sfltool` hang:** `sfltool dumpbtm` can stop answering. It now gets 8 seconds, and `persist` says that login items and background tasks weren't checked, instead of waiting 30 seconds or longer.
- **`macx apps` speed:** it uses the bundle size Spotlight already recorded, and only walks the files when Spotlight has none. It had run past CI's 2-minute cap on a runner with several 10 GB Xcode installs. Locally it went from 3 s to 0.8 s.
- **CI smoke step:** it now turns off `bash -e`, so a command expected to exit non-zero (like `guard check` on a bad command, exit 3) is counted as a pass, not treated as fatal.
- **Hang:** a system tool that never finishes no longer hangs macx. Every tool macx runs now has a time limit (30 s by default) and an empty stdin, and a tool that runs out of time counts as unavailable. On CI, `macx persist` waited forever on a tool, most likely `sfltool dumpbtm` waiting for an authorization prompt on a headless Mac.
- **CI smoke test:** each command is labelled and capped at 2 minutes, so a hang names itself instead of using up the job's time limit.
- Errors are printed without the usage text underneath.
- Apps in folders whose names contain dots (for example `Cisco Packet Tracer 9.0.1/`) are found.
