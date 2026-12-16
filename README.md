# Macximesed

[![CI](https://github.com/LAOUUUUU/Macximesed/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/LAOUUUUU/Macximesed/actions/workflows/ci.yml)
[![CodeQL](https://github.com/LAOUUUUU/Macximesed/actions/workflows/codeql.yml/badge.svg?branch=dev)](https://github.com/LAOUUUUU/Macximesed/actions/workflows/codeql.yml)
[![Latest release](https://img.shields.io/github/v/release/LAOUUUUU/Macximesed)](https://github.com/LAOUUUUU/Macximesed/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/LAOUUUUU/Macximesed/total)](https://github.com/LAOUUUUU/Macximesed/releases)
[![Views](https://hits.sh/github.com/LAOUUUUU/Macximesed.svg?label=views)](https://hits.sh/github.com/LAOUUUUU/Macximesed/)
[![License: MIT](https://img.shields.io/github/license/LAOUUUUU/Macximesed)](LICENSE)
![macOS 11+](https://img.shields.io/badge/macOS-11%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![Discord](https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white)](https://discord.gg/gKthUMyZgH)

Squeeze more speed out of macOS and catch stealer-style malware (like AMOS, the Atomic macOS Stealer) that XProtect misses.

> **Early work in progress.** `macx scan`, `macx clean` (Safe tier), `macx apps`, the antivirus side (`macx check`, `macx persist`, `macx guard`, `macx watch`) is done. Cleanup so far is `macx scan`, `macx clean` (Safe tier) and `macx apps`, plus `macx privacy` and `macx undo`. See [ROADMAP.md](ROADMAP.md) for how it fits together and where it's going, [STATUS.md](STATUS.md) for what's being built and [CHANGELOG.md](CHANGELOG.md) for what's done.

## What it will do
- **Speed:** clean caches and leftovers, remove apps you don't use, a Boost mode that pushes background work aside for the app you're using, a heat/throttle view, and game profiles.
- **Safety:** alert on new LaunchDaemons, LaunchAgents and login items (especially fake `com.apple.*` ones), flag pasted `curl | zsh` and `base64 -D | zsh` commands, check downloads before you open them, and watch what programs do live through Apple's `eslogger`.
- **Risk levels:** every change is tagged **Safe**, **Medium**, **Risky** or **Extreme**. Risky and Extreme ask three times and come with an undo. Nothing below Extreme touches SIP, Gatekeeper, XProtect, FileVault or the firewall.

It does not replace XProtect: keep that on. Without Apple's restricted Endpoint Security entitlement it can't block a program *before* it starts, only catch it as it happens. The full reasoning is in [research/macximesed-v1/RESEARCH.md](research/macximesed-v1/RESEARCH.md).

## Requirements
- macOS 13 or later for everything. macOS 11 and 12 get the command line only (see below). Developed on macOS 27; releases are tested on macOS 15 and 26, so **11 to 14 are built for but not yet tested on a real Mac**.
- Xcode 16 or later (Swift 6), or just the Command Line Tools: `scripts/install.sh` builds through `scripts/swift.sh`, which picks an installed SDK that can build the app (the macOS 27.2 SDK's SwiftUI needs a macro the Command Line Tools don't ship).

## Install
**From a release:** download `Macximesed-X.Y.Z.pkg` from the [releases page](https://github.com/LAOUUUUU/Macximesed/releases) and open it. It puts the app in your `~/Applications` and `macx` in `~/.local/bin`, then opens the first-run setup (Full Disk Access and the background watch). There's also a `.dmg` to drag the app into Applications yourself. Macximesed isn't notarized by Apple, so macOS blocks the first open: click **Done**, then **Open Anyway** in System Settings > Privacy & Security (see *Install a release*).

### Which macOS gets what
| macOS | What you get | What's missing |
|---|---|---|
| 15 and later | Everything | |
| 14 | Everything | |
| 13 | Everything | Sending a bug report (copy or save it instead) |
| 12 | Command line: `scan`, `check`, `guard`, `clean`, `apps`, `persist`, the chamber | The app, the live watch and background watch, login items in `persist` |
| 11 | Command line, as on 12 | Also the chamber |

The live watch reads Apple's `eslogger`, which first shipped in macOS 13.

**macOS 11 and 12:** download `macx-vX.Y.Z-macos11-cli.tar.gz` and its `.sha256` from the [releases page](https://github.com/LAOUUUUU/Macximesed/releases) (from 0.6.0). Check it, unpack it and keep the files together:
```bash
shasum -a 256 -c macx-*-macos11-cli.tar.gz.sha256 && mkdir -p ~/.local/bin && tar -xzf macx-*-macos11-cli.tar.gz -C ~/.local/bin && xattr -dr com.apple.quarantine ~/.local/bin/macx ~/.local/bin/libswift_Concurrency.dylib 2>/dev/null; ~/.local/bin/macx scan
```
`macx update` on these versions only ever takes the command line download.

**From source** (macOS 13 or later, with a current Xcode or Command Line Tools):
```bash
scripts/install.sh
```

This builds **`~/Applications/Macximesed.app`**, a background app with no Dock icon and macx inside it, and points `~/.local/bin/macx` at it, so the command is still just `macx`. To use other folders, pass them: `scripts/install.sh <bin-dir> <app-dir>`.

### The app and the menu bar
Open **Macximesed** from your Applications folder (or run `macx app`). It's the same program as the command: opened from Finder, the Dock, `open` or a login item it starts the app; run from a shell it's the CLI, exactly as before. So the app has the same bundle id, signature and Full Disk Access as `macx` and the background watch, and nothing in Settings needs redoing. A Performance tab shows whether the Mac is throttling and what's using it, with Boost, the reversible tweaks and your games. Its *Why it's slow* section says in plain words what's busy (Photos analysing, a heavy web page, video, an app working in the background, tight memory, battery, a full disk) and what helps, with an ordinary Quit… for a busy background app and a button to the Wallpaper settings when a moving (Aerial) wallpaper is working. *Small boosts* names things that cost a little all the time (the widget programs running and the memory they hold, a bright screen while the Mac is warm, charging while it's warm), reads only, and opens the Settings pane where you can change them. *Starts at login* lists other apps' launch agents, biggest first by what each one is using now, with an On | Off switch (Off stops it from your next login, through `macx tune`) and a link to Startup items. Closing the window frees it; the app keeps running in the menu bar. While playing, it can turn mouse acceleration off, turn off AirDrop's radio (AWDL, which causes Wi-Fi lag spikes), run your Do Not Disturb shortcuts, and do SOCD for the games you pick (off by default; CS2 kicks for it). A status bar at the bottom says what it's doing (which file it's checking, which chamber stage it's at, updates), and a new version brings up a pop-up to install it now, when the screen goes to sleep, or when the Mac wakes up. Everything in it animates gently (pages, rows, counts, switches, a breathing square while the watch is on) and stays still when *Reduce motion* is on.

- **Menu bar:** a small square mark. It's filled while the watch runs, an outline while it's paused, and struck through when nothing is watching. A red dot means a critical alert you haven't looked at. Click it for the state and the latest alerts. Right-click it for Pause, Resume, Open and Quit.
- **The window** has these screens:
  - **Protection:** the watch's state and the last 7 days of alerts, grouped by rule and program, with counts.
  - **Startup items:** the `persist` scan, with a baseline and a filter (⌘F; ⌘R scans again). Your own items can be removed, and they go to the undo folder.
  - **Check a file:** drop a file on it or choose one.
  - **Clean:** the Safe tier, with undo. Each row says why it isn't picked when it isn't (its app is running, a program has it open, or its owner is unknown). *Clean every week* runs it by itself (see below), and *Developer storage* lists simulator devices, Xcode archives and, with Full Disk Access, iPhone backups, with the owning tool's way to remove them.
  - **Apps:** remove an app and its leftovers, with undo; a filter (⌘F) and *Scan again* (⌘R).
  - **Performance:** heat and what's busy, *Why it's slow* (including swap growing fast and what heated the Mac in the last hour), *Small boosts*, the reversible tweaks, *Starts at login*, games and Risky.
  - **Settings:** Full Disk Access, install or uninstall the watch, freeze on critical, updates, open at login, and what Macximesed itself costs (the app's and the watch's own CPU and memory).
- **First-run setup:** the first time you open the app, a short setup walks through four things, each checked live:
  1. Full Disk Access;
  2. installing the background watch;
  3. notifications;
  4. extras: open at login, the detonation chamber download (about 70 MB, off unless you choose it) and an update check.

  Every step can be skipped. Settings > *Run setup again* brings it back.
- **Notifications:** while the app is open, it shows alert notifications itself, under its own permission in System Settings > Notifications. When the app isn't open, the background watch shows them through `osascript` as before. It decides by looking for the app's process, not a file. `macx daemon status` says which one is showing them.
- **Explanations sit behind the ⓘ buttons.**
- **Pause, install, restart and uninstall ask for your administrator password**, because they run `sudo macx daemon …` underneath. So do the *Freeze* and *Downloads* switches in Settings > Background watch.
- **"Expected"** hides a program's non-critical alerts in the app only. The watch still logs them and still notifies you. Critical alerts can't be hidden.

### Permissions (no popups)
macOS guards some folders with privacy popups: Documents, Desktop, Downloads, Pictures, Movies, Music, other apps' containers, iCloud Drive and external disks. **Without Full Disk Access, macx never reads them, so it never sets off a popup.** It tells you what it skipped instead.

To include those folders, give the installed binary Full Disk Access once:

```bash
macx privacy --open
```

Then click **+**, choose **Macximesed** from the Applications folder in your home folder, and switch it on. On macOS 27 Full Disk Access only counts for the app, not the bare binary. **On macOS 27.3 and later**, if macOS offers to give it only specific folders, choose full access instead: the live watch runs Apple's `eslogger`, which needs full Full Disk Access (a folders-only grant is untested and very likely refused). Grants made before updating to 27.3 stay in effect.

The installed macx counts as **its own app** for privacy permissions. Normally macOS credits a command-line tool's access to the terminal that started it. macx relaunches itself with `responsibility_spawnattrs_setdisclaim`, the call LLDB uses for the programs it debugs, so the permission belongs to macx, not to Terminal or your editor. Development builds in `.build/` don't do this. To force it either way, set `MACX_OWN_RESPONSIBILITY=0` or `=1`.

**Full Disk Access needs the app and a stable signature.** macOS 27 ignores Full Disk Access for a bare binary, so `scripts/install.sh` builds `~/Applications/Macximesed.app` and signs it with a stable identity: a free Apple Development certificate if you have one (Xcode → Settings → Accounts → Manage Certificates → **+**), otherwise a self-signed certificate called "Macximesed Local Signing" in your login keychain (no Apple ID needed). Without either it falls back to ad-hoc signing, and each rebuild looks like a new program to macOS.

**If Macximesed is listed and switched on but macx still says no:** macOS keeps the signature the app had when it was *first added* to the list, and switching it off and on doesn't update that. An entry added while the app was ad-hoc signed never matches the signed app. Remove it and add it again:

```bash
sudo tccutil reset SystemPolicyAllFiles dev.macximesed.macx
```

Then `macx privacy --open`, **+**, and choose Macximesed again. To see why access was refused, look for "Failed to match existing code requirement" in `/usr/bin/log show --last 5m --predicate 'process == "tccd"'`.

### Background watch
`sudo macx daemon install` runs the live watch from startup on, without a terminal. It's a launchd daemon that runs Macximesed.app's own `macx watch`, so Full Disk Access is checked against the app, not against Terminal or sudo. High and critical alerts show as notifications (at most one every 10 seconds; the rest are counted), and every alert goes to `~/Library/Logs/Macximesed/watch.jsonl`. `macx alerts [--follow]` shows them, and `macx daemon status` says whether it's running and, if not, why, what it costs itself, and what heated the Mac in the last hour. Every minute it notes the heat level and swap, and while the Mac is warm or hotter the five apps with the most CPU (`heat-history.json`, an hour kept); every 5 minutes its own CPU and memory (`footprint.json`) and each app's energy (`energy.json`); every hour the signed-in user's login items (`login-items-<uid>.json`, readable by that user only), all in `/Library/Logs/Macximesed`. Add `--suspend` to the install to freeze whatever is behind a critical alert. `sudo macx daemon restart` restarts it (after giving Full Disk Access, say), and `sudo macx daemon uninstall` removes it. `sudo macx daemon pause --for 1h` (from 1 minute to 24 hours) turns notifications and freezing off for a while; alerts are still logged, and the watch turns itself back on when the time is up. `sudo macx daemon resume` ends a pause early. Only root can pause it: the pause file is root-owned in `/Library/Logs/Macximesed`, and the watch ignores one that anyone else could have written. Measured on an M3: about 1% CPU and 16 MB.


**Downloads.** The background watch checks every finished download in `~/Downloads` the moment it's complete. It knows Safari's `.download`, Chrome's `.crdownload` and Firefox's `.part` temp names, so half-finished files are never judged. Each download gets the full `macx check`, offline. *DON'T OPEN THIS* is **quarantined automatically**: the file moves into an incident case and the undo folder, and you get a notification. Put it back with `macx undo restore BATCH`; after that the watch leaves that exact file (by SHA-256) alone. *Be careful* shows up in the app and the log without a notification, and *Looks OK* is recorded quietly. Turn it off with `sudo macx daemon downloads off` (and back on with `on`), with the *Downloads* switch in Settings > Background watch, with `sudo macx daemon install --no-downloads`, or for a terminal watch with `macx watch --no-downloads`. `macx daemon downloads` shows the setting without sudo. The setting is kept in the root-owned launchd plist (`/Library/LaunchDaemons/dev.macximesed.watch.plist`), so only an administrator can change it, and a stealer running as you can't switch it off. Changing it restarts the watch.
### Detonation chamber
`macx chamber setup` downloads about 70 MB from Alpine Linux once (130 MB unpacked): the base system, a kernel, bash, zsh, strace, Python 3 and Perl. Every file is checked against a SHA-256 pinned in macx (`data/chamber/manifest-aarch64.json` and `-x86_64.json`, made and verified by `scripts/chamber/make-manifest.py`). A chamber set up from an older list says it's out of date, and setup brings it up to date. Then `macx chamber run FILE`, for a shell, Python or Perl script:
1. builds a fresh boot image with the script, stand-ins for Mac commands (`osascript`, `security`, `dscl`, `system_profiler`, `sw_vers`, `uname`, `sudo`, `ditto`, `zip`, `sqlite3`, `crontab` and more, answering like a Mac on macOS 27.0.1), and bait files (a keychain, Chrome and Firefox passwords, Safari cookies, an Exodus wallet);
2. boots it with Apple's Virtualization framework: one CPU, no disk, no network device, no shared folder;
3. runs the script once under `strace` (60 seconds at most; a run usually takes under 2 s) and powers off. Nothing survives the run;
4. judges the trace here with the live-watch rules plus chamber rules: keychain, browser and wallet reads, network attempts, sending stolen data, running a download, VM checks (including across a pipe), "checked for a VM, then quit", waiting before acting, shell startup files and cron jobs. In the app, check a script on the Check page and press **Run it in the chamber**.

**Waits are skipped:** `sleep` (busybox's, `/bin/sleep`, and bash's and zsh's calls to it) writes down how long it was asked to wait and returns at once; 60 s or more in all is *waits-before-acting*. Python's and Perl's own waits aren't skipped yet.

**The fake internet:** there's still no network device. `curl`, `wget` and `nscurl` write down each request, where the answer would be saved and the files they would send (`-d @file`, `-F x=@file`, `--data-binary @file`, `-T file`, stdin), and answer with an empty page. Sending a bait file, an uncompressed copy of one (`ditto` and `zip` pack into a tar, so the copy is still recognised) or the canary password is *uploads-stolen-data* (critical): "tried to upload `~/Library/Keychains/login.keychain-db` to 203.0.113.9". A download piped into a shell, an empty or downloaded `sh -c`, or a saved download that runs is *downloads-next-stage*. `--follow` goes one step further: macx fetches what the script asked for, here on your Mac, the way `guard inspect` reads a link (read only, no cookies, redirects recorded), but never from this Mac or a private network (checked by name, address and DNS answer, again at every redirect), cut off at 5 MB as it arrives and after 60 s. It checks each file with `macx check` (by its content, so a fetched disk image is never attached) and the malware feed, and runs the script again with those answers inside. At most 3 rounds and 10 web addresses. The report lists what was fetched, because those servers saw a request from your IP; without `--follow`, nothing leaves the Mac.

**Installer packages:** `macx chamber run Setup.pkg` expands the package here with `pkgutil --expand` (read only) and runs every preinstall, then every postinstall (also in each component package) the way Installer does: as root, from their own folder, with `$1` the package, `$2` where it installs, `$3` and `$4` the volume, and `INSTALLER_TEMP` and `PACKAGE_PATH` set. The payload's file list is in place as empty files. The apps and programs inside can't run in Linux; the report says which scripts ran and shows `macx check`'s verdict for the package next to the chamber's.

Tested with Atomic Red Team on a Mac: 18 of 18 attacks caught and 0 of 4 false alarms ([results](research/evaluation/chamber-art-results.md), `scripts/eval/chamber-art.sh`).

A clean result means *nothing was seen*, not *safe*: malware can wait in ways the chamber doesn't skip, ask for a click, or notice it's in a VM. The password boxes answer with a canary password, so a stealer carries on and shows what it does with it. The chamber needs the Virtualization entitlement, which `scripts/install.sh` and the updater sign the app with (no paid Apple account needed). Development builds in `.build/` don't have it. `MACX_CHAMBER_MIRROR=DIR` reads the setup files from a local folder instead of downloading them.

### Updates
macx checks [the update channel](https://laouuuuu.github.io/Macximesed/) once a day and tells you when a new version is out. **Updating is up to you** (`macx update`, or Settings > Updates > *Install* in the app), with one exception: if the signed channel says your version has a security problem (`minimumSafe`), macx updates itself before running your next command, and then carries on. If it can't (offline, say), it keeps working and keeps warning you. `macx update --notices off` turns off the "new version" message. The security check can't be turned off. `MACX_NO_UPDATE_CHECK=1` skips it entirely, for CI and tests.

How it stays safe:
- **One signed file.** The channel is a single file, signed with Ed25519. macx only accepts the public key built into it.
- **The key is guarded.** The private key exists only as a secret of the repo's protected `release` environment, which needs the maintainer's approval for every signing.
- **Replays don't work.** Each file has a sequence number, so macx rejects one older than any it has already seen. Each file also expires after 90 days, and an expired file can't force anything.
- **Downloads are checked.** A download must match the signed SHA-256, be a Mach-O called `macx`, and report the signed version. It must also be newer than what's installed.
- **Swaps are safe.** The new binary is swapped in atomically, and the old one is kept as `macx.previous`.

Updates keep the app's signature, so Full Disk Access carries over. The updater re-signs with the same identity and the Virtualization entitlement, and three guards make sure an update can never cost the app its permissions:
- **It never installs as root.** Under `sudo` your signing identity (in your login keychain) isn't reachable; a security update waits for your next `macx` run without sudo.
- **The identity has to be there first.** If the app is signed with a stable identity and that identity can't be found, the update is held back and macx says why.
- **It checks afterwards.** macOS ties Full Disk Access to the app's code requirement. If that changed after re-signing, the previous version goes back automatically.

The background watch notices when its binary was updated and restarts on the new version by itself (within 30 s, no sudo).

#### Beta builds (not open yet)
`macx update --channel beta` (or Settings > Updates > *Get beta builds*) switches to a build of every change to `dev`, named by its commit: `macx --version` says `dev-1a2b3c4`. It stays switched off until the beta signing key exists.
- **Its own key and file.** The beta file (`beta-v1.json` on the rolling `dev` prerelease) is signed with a separate key that macx never accepts for the stable channel, and the stable key's files are never read as beta. A beta file can't carry the security floor or the malware feed. It has its own sequence and expires after 30 days.
- **Signed automatically.** Every change that passes the tests is published without a person checking it, so pick beta only if you want the newest changes first.
- **Security updates still apply.** Beta Macs read the stable channel too: a newer release replaces a dev build, and the security floor can force one. A beta file can only ever offer an update, never force it.
- **Leaving beta** (`--channel stable`) keeps the dev build until the next release replaces it.

### Logs
Add `-v` (or `-vv` for even more) to any command to see what it's doing, for example `macx -v update --check`. macx writes its own plain-text logs, one per part, each capped at 1 MB with two older files kept:

| Part | Log | Who can change it |
|---|---|---|
| Commands you run | `~/Library/Logs/Macximesed/cli.log` | you |
| The app | `~/Library/Logs/Macximesed/app.log` | you |
| Commands run with sudo | `/Library/Logs/Macximesed/cli-root.log` | only root |
| The background watch | `/Library/Logs/Macximesed/watch.log` | only root |

- **Levels:** trace, debug, info (the default), warning, error. `MACX_LOG=debug` turns detail up without printing it, for the app and scripts.
- **The background watch** can't take `-v`. `sudo macx daemon log debug` turns its log up and `sudo macx daemon log info` puts it back; `macx daemon log` shows the level without sudo. The level is kept in the root-owned launchd plist, and changing it restarts the watch.
- **What's written:** your home folder is written as `~`, and the log names the command (`guard inspect`), never what you gave it: no file contents, pasted commands, links or secrets.
- **Safe for root:** root only writes logs into `/Library/Logs/Macximesed` when that folder is root-owned and closed to everyone else, and never follows a symlink there.
- **Copies:** warnings and errors also go to the system log (subsystem `dev.macximesed.macx`), so `log show` and a sysdiagnose include them.
- `/Library/Logs/Macximesed/daemon.log` still holds the background watch's printed output, the place to look if it ever crashes on start.

### Bug and crash reports
`macx report` (or *Report a problem…* in the app's Settings) builds a bug report on your Mac, shows you all of it, and only sends it if you say yes. `-m "what happened"` adds your own words, `--save FILE` and `--copy` work without the internet.

What's in it:
- **This Mac:** macx and macOS versions, the chip, how macx is installed, whether the watch and Full Disk Access are on.
- **macx's crashes** from the last week, cut down to the crash itself: the exception, macx's part of the crashed thread, the macOS build. The per-Mac crash ID, process IDs and paths are left out. The background watch runs as root and has no screen to ask on, so it never sends anything: it leaves its crash summaries in `/Library/Logs/Macximesed/crashes` for the app and `macx report` to offer.
- **The last 20 alerts:** time, severity and rule only. No paths, commands or details.
- **The end of macx's own logs** (see *Logs*).

What's taken out first, and counted at the top of the report:
- your home folder (written as `~`), account name, full name and computer name;
- file names in your folders (`~/Documents/….pdf`; `--file-names` keeps them);
- app names (`/Applications/<app>.app`; `--program-names` keeps them);
- IP and MAC addresses, emails and file hashes.

Sending:
- **Encrypted on your Mac** to the maintainer's key (HPKE: X25519, ChaCha20-Poly1305). A small relay ([scripts/report-relay](scripts/report-relay)) passes the unreadable file to a private channel and answers with a random report ID, which macx shows you. Mention it in a GitHub issue if you'd like a reply or want the report deleted.
- **Anonymous as far as possible:** no name, email, install ID or Mac ID goes with a report. The relay keeps no IP addresses, but like any website it sees yours while the report arrives. What you write in the description is yours to keep anonymous.
- **Reports are kept 90 days.**
- **After a crash** the app asks once, showing the report. `macx report --ask-after-crash off` (or the switch in Settings) stops that; `macx report` still works any time.
- **Sending is off until the relay is set up**: until then `macx report` and the app offer Save and Copy, and a link to open a GitHub issue yourself (public).

## Build from source
With only the Command Line Tools (no Xcode), build and test through `scripts/swift.sh` (`scripts/swift.sh build`, `scripts/swift.sh test`): from the macOS 27.2 SDK on, SwiftUI's `@State` is a macro the Command Line Tools can't expand, so it picks the newest installed SDK that can, and adds the Swift Testing plugin folder for tests. `scripts/install.sh` already uses it.

```bash
swift build -c release
```

```bash
.build/release/macx scan
```

## Commands
| Command | What it does | Needs root |
|---|---|---|
| `macx scan [--top N]` | Read-only report: SIP, Gatekeeper, FileVault and firewall state; heat/throttling; disk use; the N busiest processes (default 10); and whether this macOS is missing Apple's security updates. Changes nothing. | No |
| `macx clean --dry-run` | Lists the Safe cleanup items with their IDs and sizes. Changes nothing. | No |
| `macx clean [--only ID ...] [--include-unknown] [--include-in-use] [-y]` | Moves the chosen items into the undo folder: by default every item with a known owner that isn't in use. Asks first unless `-y`. Also lists developer storage it doesn't move (simulators, Xcode archives, iPhone backups with Full Disk Access). | No |
| `macx clean --schedule on\|off\|status` | **Weekly clean:** a per-user launch agent runs the Safe clean every Sunday at 03:30 and deletes for good what a weekly clean moved more than 14 days ago (never your own cleans). Only the installed app can schedule itself. | No |
| `macx apps [--unused [--days 90]] [--intel] [--sort size\|name\|used]` | Lists every app on the Mac, wherever it is, with its size, architecture, when it was last opened, and its folder. | No |
| `macx apps remove NAME\|BUNDLE-ID [--include-name-matches] [-y]` | Moves the app and its Library leftovers, matched by exact bundle ID (support files, caches, preferences, saved state, containers, launch agents), into the undo folder. Folders that only match the app's name are listed, and moved only with `--include-name-matches`. Refuses apps that are running, built into macOS, or built-in Apple apps. Apple's App Store apps (GarageBand, iMovie, Pages…) are allowed. Root-owned apps need `sudo`. | Sometimes |
| `macx apps leftovers [--remove ID ...] [-y]` | Lists files named after a bundle ID that no app or helper on this Mac has, skipping app-group IDs and empty items. Can move chosen groups to the undo folder. | No |
| `macx check FILE ... [--online]` | Checks a download before you open it: app, `.pkg`, `.dmg`, script, compiled AppleScript or any file. Shows the signature, Gatekeeper's decision, who downloaded it and when, **where from** (the page and link the browser recorded), the SHA-256, and what it would set up to run by itself. It flags disguises (see *Disguised files*) and links to sites on the bad-site list. It reads scripts, package install scripts and the files inside disk images (mounted read-only and hidden, then ejected) for download-and-run, base64-hidden code (decoded and shown), quarantine stripping and password prompts. Verdict: *Looks OK*, *Be careful* or *DON'T OPEN THIS* (exit code 2). The SHA-256 is always checked offline against the signed malware hash feed (see below). `--online` also looks the SHA-256 up on abuse.ch MalwareBazaar, sending only the hash and using your key in `MACX_MALWAREBAZAAR_KEY`. | No |
| `macx persist [--all] [--min-severity low]` | Finds everything set to start by itself and flags what looks like malware. It reads launch daemons and agents (system and yours), login items and background tasks (from `sfltool dumpbtm`, only with `sudo`: without root it asks for an admin password), cron, shell startup files, hidden folders in Application Support, and configuration profiles (yours without sudo, computer-wide ones with it). A profile you installed by hand that trusts a certificate, sets a proxy, forces browser settings or extensions, grants privacy permissions or changes Gatekeeper is flagged high; on a Mac an organisation manages (MDM), profiles are only listed. Read-only. | For login items and computer-wide profiles |
| `macx persist --case` | Also records an incident case from the high and critical findings. | No |
| `macx persist --baseline` / `--diff` | Saves what's there now, then later shows what was added, removed or changed since, with findings for the new items. | No |
| `macx guard [history]` | Scans your shell histories for commands that download and run code, run hidden base64 code (decoded and shown), strip the quarantine flag, or ask for or check your password. Covers zsh (including Terminal's per-tab `~/.zsh_sessions`), bash, fish and `$HISTFILE`. Shows when each one ran. | No |
| `macx guard clipboard` | Checks the clipboard before you paste it into Terminal. Exit code 2 if it's dangerous. | No |
| `macx guard check -- COMMAND` | Checks one command. Exit code 2 if it's dangerous, 3 if it downloads code to run (inspect it). A link to a site a report lists (see *Bad-site list*) counts as dangerous; one only a community list names is shown as a note. | No |
| `macx guard inspect -- COMMAND [--no-run] [-y]` | **Reads a script before it runs.** Code it can't resolve (`eval "$var"`, a link worked out at run time, a script it writes and then runs, a program it downloads) is reported as **unknown**, never as safe. For `curl URL \| sh`, `bash <(curl URL)`, `sh -c "$(curl URL)"` or `curl -o f URL && sh f`, including disguised or base64-hidden versions, macx downloads the script the way curl would, without running it. A link on the bad-site list isn't downloaded at all, and every redirect on the way is checked against it. It reports what the script does (password prompts, `dscl` checks, keychain or browser data, uploads, launch items, closing Terminal, hidden code, more downloads followed one level) and where it came from (bare IP, plain http, a redirect, a site you've never used in your shell, a program instead of a script). If you go ahead, it runs **the copy it inspected**: the SHA-256 is checked again just before running, and `curl | sh` style scripts are fed to the shell from memory, so nothing can swap them. Dangerous results need you to type `RUN`. The inspected copy stays in `~/Library/Application Support/Macximesed/Inspected`, a private folder (owner only), and is never executable. When reading can't settle a script (*Be careful* or *partly unknown*), it prints `macx chamber run` with that copy's path, as `macx check` does. | No |
| `macx guard install` / `uninstall` / `status` | Adds a zsh hook. When you press Enter on a command that downloads code to run, it's turned into `macx guard inspect`, so you see the script before anything runs. Any other dangerous command is stopped with an explanation, and it only runs if you type `RUN`. Pressing Enter again doesn't run it. It's one marked block in `.zshrc` (or `$ZDOTDIR/.zshrc`) that sources `~/.config/macximesed/guard.zsh`, and uninstalling removes exactly that. | No |
| `sudo macx watch [--suspend] [--min-severity medium]` | **Live watch** through Apple's `eslogger`. It checks every program start, launch-item write, quarantine removal and new background item as it happens: pasted download-and-run or base64 commands (decoded), fake password prompts, `dscl -authonly` password checks (the password is masked), fake `com.apple.*` launch items and folders, and unsigned programs starting from hidden or temp folders. `--suspend` freezes (SIGSTOP) the process behind a critical alert. Every process behind a high or critical alert, and what it starts, is followed for 5 minutes, and each new remote address it connects to is a high `network` alert (`--net-interval`, default 20 ms; 0 turns it off). Alerts are saved to `~/Library/Logs/Macximesed/watch.jsonl`. Needs Full Disk Access for macx (see *Permissions*). | **Yes** |
| `macx watch --replay FILE` | Runs the same rules over a saved eslogger JSON Lines file. | No |
| `macx top --energy` | **Experimental:** each app's share of the energy macOS bills to processes, never watts (Apple doesn't document the unit). The last 24 hours from the background watch, or 10 seconds of your own apps without it. Not in the app until its ranking has been checked against Activity Monitor. | No |
| `macx top [--once] [-c 12]` | **Throttle view**, live: thermal state (Nominal → Critical; Serious and Critical mean throttling) and the finer thermal pressure, Low Power Mode, Boost, a heat and load strip, and the busiest processes by real CPU time (not Activity Monitor's residency %), with background-priority ones marked. | No |
| `macx boost on [--app NAME]` / `off` / `status` / `measure` | **Boost** gives one app more of the Mac: your busiest other apps go on background priority (efficiency cores), App Nap goes off for that app, Reduce Transparency and Reduce Motion go on, and the Mac stays awake. Apple's and other users' processes are never touched. Each change is saved before it's made, so `off` puts back exactly what was there, even after a crash. Clocks can't be raised on Apple silicon. `measure` benchmarks with and without Boost, so you can see whether it helps on your Mac. | No |
| `macx tune [list]` / `apply ID…` / `undo [ID…]` / `agents` | **Medium tier:** reversible settings (Reduce Transparency, Reduce Motion, no window animations, instant window resizing, no Dock launch bounce) and switching off third-party launch agents (`agent:LABEL`). Each one remembers what it replaced. | No |
| `macx games [list]` / `play NAME [--hud] [--no-boost]` / `add PATH` / `forget NAME` | **Games:** finds your games (App Store category, Game Mode support, known games and launchers such as Roblox, Steam and the Minecraft launchers, Steam's library, CrossOver bottles, ones you add) and says how best to run each. Intel-only games are flagged, since macOS 27 is the last version that runs Intel apps for most software. `play` turns Boost on, starts the game (`--hud` shows Apple's Metal Performance HUD), records heat and load, turns Boost off when it quits, and saves a summary to `~/Library/Logs/Macximesed/games/`. Game Mode itself can't be switched by another program; macOS turns it on for supported games in full screen. | No |
| `macx games minecraft` | **Minecraft check:** reads your Prism Launcher and Modrinth App instances (never changes them) and says whether Java is Apple-silicon native, whether memory suits the pack, and which speed mods are missing for its loader (Sodium, Lithium, FerriteCore; Embeddium and Canary on Forge). | No |
| `macx risky` / `apply ITEM` / `undo [ITEM]` | **Risky tier:** Spotlight indexing off, hibernation off (frees the sleep image), Power Nap off, purge Time Machine local snapshots (never macOS update snapshots). Each asks three times (what breaks, type the item's name, a last yes after 5 s), stores what it replaced in `/Library/Application Support/Macximesed/risky.json`, and writes `undo-risky.sh` next to it; the snapshot purge can't be undone. Also on the Performance tab, folded away. | apply/undo |
| `macx chamber setup` / `run FILE [--seconds 60] [--follow] [-y] [--no-quarantine]` / `status` / `remove` | **Detonation chamber.** Runs a suspicious shell, Python or Perl script, or an installer package's install scripts, in a throwaway Linux VM (about 130 MB) with no network, no disk and nothing shared with this Mac. Mac-only commands are stand-ins, waits are skipped, a fake internet writes down every request, and bait files sit where stealers look. Everything it does is recorded and judged here. `--follow` fetches what it downloads (read only, on this Mac) and runs it again with that inside. *DON'T OPEN THIS* offers to quarantine the file into a restorable incident case (exit code 2). Mac apps and programs keep `macx check`. See *Detonation chamber*. | No |
| `macx net PID [--interval MS] [--seconds N] [--every] [--loopback]` | Shows where a process, and anything it starts, connects to, as it happens: each new remote address once. Reads the process's sockets from the kernel every 20 ms. Connections open for under about 20 ms can be missed ([measured](research/evaluation/network-results.md)). Your own processes work without sudo. | For other users' processes |
| `macx incident [list]` / `show ID` / `contain ID [-y]` | **Incident response.** Each case is a private folder with read-only copies and SHA-256 hashes of the files involved, the process tree (who started it, what it started), the alert timeline, and a summary with what to do next. `contain` moves the case's launch items, hidden folders and temp-folder programs into the undo folder (nothing is deleted), prints the `launchctl bootout` commands for anything still running, and gives the password- and key-rotation checklist. | Sometimes |
| `sudo macx daemon install [--suspend] [--no-downloads] [--log-level debug]` / `status` / `restart` / `pause [--for 1h]` / `resume` / `downloads [on\|off]` / `log [LEVEL]` / `uninstall` | **Background watch**: `macx watch` as a launchd daemon from startup, with notifications for high and critical alerts. `downloads on\|off` turns the Downloads watch on or off and restarts the watch. `log debug` turns the watch's own log up (see *Logs*). `status`, and `downloads` or `log` without a value, need no sudo. See *Background watch*. | **Yes** (not `status` or showing `downloads`) |
| `macx alerts [-n 20] [--min-severity low] [--follow]` | Shows saved alerts from the live and background watch. | No |
| `macx privacy [--open]` | Shows whether macx has Full Disk Access, who owns its permissions, and which folders it skips without access. `--open` opens the Settings pane. | No |
| `macx update [--check] [--notices on\|off] [--channel stable\|beta]` | Updates from the signed channel, or just checks; `--channel` picks releases or beta builds. | No |
| `macx report [-m TEXT] [--save FILE] [--copy] [--file-names] [--program-names]` | **Bug report:** builds a report from macx's logs, crashes and alerts with personal details taken out, shows all of it, then saves, copies or (when set up) sends it encrypted, only after you say yes. `--ask-after-crash on\|off`. See *Bug and crash reports*. | No |
| `macx undo [list]` | Lists undo batches. | No |
| `macx undo restore ID` | Puts a batch back. Anything that already exists again at the original place is kept in the undo folder instead of being overwritten. Putting back a quarantined download also trusts it (a folder or app by what's inside it). | No |
| `macx allow PATH` | **Trust a download** (a file, folder or app): the Downloads watch won't quarantine it. Remembered by what's inside it, so the same thing unpacked again is left alone and a changed copy is checked again. Opening an app without an Apple developer ID is still macOS's call (Open Anyway). | No |
| `macx undo purge [--days 7] [-y]` | **Permanently** deletes batches older than N days. It asks first. | No |
| `macx undo empty [-y]` | **Permanently** deletes everything in the undo folder to get the space back, and says how much it freed. It asks first. In the app: Clean > *Empty undo folder*. Purge and empty are the only things that really delete. | No |

### No guessing
Macximesed decides from facts the system reports, so it works the same whatever your folder layout, language or CPU:

- **Who owns a cache or leftover:** its name has to be a bundle ID that some app or helper on this Mac really has, from Spotlight's index of every bundle. It can also be that bundle ID plus a dot, like `com.vendor.app.ShipIt` or `com.vendor.app.plist`. A tool's cache is whatever the tool itself reports: `brew --cache`, `npm config get cache`, `pip3 cache dir`, `yarn cache dir` and `pnpm store path`. Anything else is shown as **unknown owner** and is never picked by default.
- **In use:** a process has a file open inside it (read from the kernel through libproc), or its app is running (by exact bundle ID).
- **Where apps are:** Spotlight finds every app on any disk or folder. If Spotlight is off, Macximesed scans `/Applications`, `~/Applications` and `Applications` on each mounted volume.
- **Xcode DerivedData:** uses the custom location set in Xcode's settings, if there is one.
- **Command output** is read in the C locale, so a Mac set to another language gives the same results.
- **Intel Macs** get correct labels: "Intel", and "Apple silicon only (can't run here)".

### What the Safe tier cleans
- Each folder in `~/Library/Caches`, listed separately with its owner, so `--only` can pick it. Caches with an unknown owner need `--include-unknown` or `--only`.
- `~/Library/Logs`, Xcode DerivedData and iOS DeviceSupport, Simulator caches, and tool caches kept elsewhere (npm, pnpm, Cargo's downloaded crates, Go's module cache…).

**Weekly clean** (off until you switch it on, in Clean or with `macx clean --schedule on`): every Sunday at 03:30, or at the next wake if the Mac was asleep, a launch agent runs this clean at background priority with what it picks by itself. What a weekly clean moved to the undo folder more than 14 days ago is then deleted for good, so the space really comes back. Cleans you start yourself are never deleted by it.

It never cleans:
- Apple's caches: `com.apple.*`, or caches owned by an Apple bundle.
- `~/.cache`, which often holds virtual environments and runtimes.
- Macximesed's own data.
- Empty items.

### Why a bad-site list isn't the defence
Stealer sites and IP addresses change all the time, so a list is always out of date, and a dangerous command can be dressed up to look harmless. macx keeps one (see *Bad-site list*) as one more signal, but defends in layers:
1. **Undo the disguise.** `c""url`, `c\url`, `$'\x63url'`, variables set earlier in the paste, `$(printf '\x..')`, `echo … | rev` and base64 are all unpacked before checking.
2. **Read what the link serves** (`macx guard inspect`) and judge the script by what it does, not by its URL. Then run the exact copy that was read.
3. **Catch it in the act** (`sudo macx watch --suspend`). A disguised script still has to show a password prompt, check the password, read the keychain or add a launch daemon.
4. **Leave little to steal.** Use a standard (non-admin) account day to day, keep passwords in a password manager rather than the browser, give SSH keys passphrases, use passkeys or 2FA, and run an outbound firewall such as LuLu.

### What the live watch can and can't do
**It observes. It can't prevent.** eslogger only gives Endpoint Security's *notify* events: it says what happened just after it happened. Blocking something before it runs needs *auth* events, which need Apple's restricted Endpoint Security entitlement. macx doesn't have that entitlement.

| | What | How macx uses it |
|---|---|---|
| **Observed, used** | `exec` (program starts, with arguments) | download-to-shell and base64 payloads (including Python, Perl and Ruby `exec`/`eval` of decoded code), password prompts, `dscl -authonly`, VM checks, keychain dumps and copies (`security dump-keychain`, a browser's *Safe Storage* key, `cat`/`cp` of `~/Library/Keychains`), copies and queries of browser passwords and cookies (`Login Data`, `Cookies.binarycookies`), `launchctl submit` jobs, and unsigned programs or `#!` scripts from hidden or temp folders. A program deep inside a hidden folder at the top of your home (`~/.rustup/.../rustc`) is low, a hidden file right in your home (`~/.helper`, where AMOS puts its backdoor) is high |
| | `create`, `rename` (new files) | new launch items, fake `com.apple.*` launch items, hidden `.com.apple.*` folders |
| | `deleteextattr` | quarantine flag removed. High, unless a signed updater did it, or Gatekeeper (`spctl`, run off the event loop) accepts the file as notarized or Apple's, as with `brew upgrade` |
| | `btm_launch_item_add` | new login or background items, checked for unsigned programs |
| | `xp_malware_detected`, `xp_malware_remediated` | Apple's XProtect found malware (critical, with a case) or removed it (high; critical if it couldn't). XProtect itself is never frozen |
| | `tcc_modify` | Full Disk Access, Accessibility, Screen Recording, Input Monitoring or keyboard-and-mouse control given to something: medium when you clicked it, high when a program did it or the app sits in a hidden folder |
| | `profile_add` | a configuration profile installed (medium; low from MDM) |
| | `od_create_user`, `od_delete_user`, `od_group_add`, `od_modify_password` | accounts created or deleted (high), made administrator (high; critical and frozen when a non-Apple program did it), password changed (medium from macOS's own tools, high otherwise) |
| | `gatekeeper_user_override` | *Open Anyway* on something Gatekeeper blocked (medium; critical when its SHA-256 is in the malware feed) |
| | `remote_thread_create` | code injected into another program (critical and frozen for an unsigned program, high for a signed one) |
| | `screensharing_attach`, `openssh_login` | someone connected to your screen (high) or logged in over SSH (medium) |
| **Observed, not used** | `open` | Too noisy to watch live (88% CPU), so keychain and browser files are only seen being read when a command line names them. A stealer that opens them from its own code isn't seen until it does something else. |
| | `setextattr`, `authentication`, `get_task`, `mmap`, others | Too frequent to watch live, or not yet in the rules. The newer events above are only asked for when this Mac's `eslogger --list-events` lists them, so an older macOS still starts the watch. |
| **Prevented** | nothing | No auth events without Apple's entitlement. |
| **Evidence** | every critical alert | A case is recorded right after the freeze, while the process still exists (see `macx incident`). Under sudo it's owned by you, not root. |
| **After the fact** | `--suspend` | Stops (SIGSTOP) the flagged process and everything it started, top-down, so a stopped parent can't start new children. It re-reads the process tree until no new child appears, and shows who started the process. |

eslogger ignores processes in its own process group, so anything started from the same shell job as `macx watch` is invisible to it. Run the watcher in its own terminal tab. How long a flagged process runs before it's stopped is measured by `scripts/eval/runtime.sh`. On the first real run that was 0.15–0.25 s from action to freeze; see *Evaluation*. That's the runtime simulation step in [STATUS.md](STATUS.md). Until there are numbers, treat `--suspend` as damage limitation, not prevention. AMOS's steps all come before the theft finishes: the pasted command, the fake password prompt, the password check, the launch daemon and the hidden folder. eslogger's output format isn't a stable API, so the parser reads every field as optional and works out the event type from the event's name.

### What `macx persist` flags
Each rule comes from how AMOS and similar stealers stay on a Mac:

| Rule | Severity | Meaning |
|---|---|---|
| `fake-apple-folder` | critical | A hidden `.com.apple.*` folder in your Application Support |
| `fake-apple-label` | critical | A `com.apple.*` launch item outside the system volume that runs a script or a non-Apple program |
| `shell-loop` | high | Runs a `while … sleep` shell loop that keeps restarting something |
| `hidden-folder` | high in a Library folder, else medium | Runs something from a hidden (`.name`) folder |
| `temp-location` | high | Runs from `/tmp`, `/Users/Shared` or Downloads |
| `missing-program` | high for root autostart, else medium | Its program is gone: a leftover, or a payload that was removed |
| `startup-item` | high | Anything in `/Library/StartupItems`, which Apple retired long ago |
| `sudoers-weakened` | high | `/etc/sudoers` (read with sudo) caches sudo forever, shares it between terminals or skips the password |
| `unsigned-program` / `adhoc-program` / `self-signed-program` | high for root, else medium | No signature, an ad-hoc one with no developer identity, or a self-signed certificate with no Apple developer team (anyone can make one) |
| `download-to-shell`, `base64-to-shell`, `quarantine-strip`, `password-prompt`, `password-check`, `vm-check`, `keychain-read`, `browser-data-read`, `new-launch-item` | high | Lines in shell startup files or cron that download and run code, decode hidden code, strip the quarantine flag, ask for or check your password, check for a VM, read the keychain or a browser's passwords, or start a `launchctl submit` job |
| `inline-script`, `hidden-support-folder`, `unreadable-plist` | medium | Worth a look |
| `apple-label-outside-system` | low | An Apple-named item outside `/System` that runs an Apple binary directly |
| `unreadable-program` | info | Root-only program whose signature can't be checked without `sudo` |

Signatures are read with the Security framework (`anchor apple`, team ID, ad-hoc flag, the leaf certificate's name). Nothing depends on parsing `codesign` output.

### Disguised files
`macx check`, the Check page and the Downloads watch read what a file **is** from its first bytes, not its name, and flag names that lie:

| Rule | Severity | Meaning |
|---|---|---|
| `program-named-as-document` | high | A program with a document or image extension (`statement.pdf`) |
| `script-named-as-document` | medium, high if set to run | A `#!` script with a document or text extension |
| `archive-named-as-document` | medium | A zip, installer package, disk image or compiled AppleScript under a document's extension (Word and Pages files are zips inside, so they don't count) |
| `double-extension` | high (medium for a disk image) | An app, installer, script or AppleScript named like a document: `invoice.pdf.app`, `cv.docx.scpt`, or the document type followed by spaces |
| `name-direction-trick` | high | A right-to-left (or left-to-right) override in the name, so Finder shows its end backwards. The direction marks Arabic and Hebrew names and phone numbers normally carry don't count |
| `name-fake-dot` / `name-fake-slash` | high / medium | A look-alike dot before a file type (`invoice․pdf`), or a look-alike slash |
| `name-hidden-characters` / `name-look-alike-letters` | medium | Invisible characters between plain letters (Thai, Persian and emoji need some, so those don't count), or Cyrillic or Greek letters inside a Latin word (`Gооgle Chrome.app`) |
| `link-file-to-local` | high, low for a document | A `.webloc`, `.inetloc` or `.fileloc` that opens an app, script or program on the Mac, or anything on another disk; one to a local page or document is only noted |
| `opens-script-editor` | high | An `applescript://` link with a script in it, which opens Script Editor with the script typed in (in bookmark files, pastes, scripts and `open` commands) |
| `terminal-file-runs-command` | medium | A `.terminal` settings file with a command in it (read from `CommandString`, or the older `ExecutionString`), which is also scanned |
| `hidden-by-padding` / `raw-apple-event` | high | Code below 40+ blank lines (any line endings; comment lines don't count, so a long licence header is fine) or past 200 spaces; AppleScript written as raw codes (`«event sysoexec»`) or hex data |
| `run-only-applescript` | unknown; medium if downloaded | A compiled AppleScript saved so it can't be read. The script inside an AppleScript app is read like a `.scpt` |
| `from-…`, `link-type-mismatch` | low to critical | Where it was downloaded from (shown as **From**): a listed site, a bare IP, a paste site or throwaway file host, a link the page made itself, a document link saved as something that runs, plain http |

**Last used:** this comes from Spotlight. When Spotlight has no date, it's estimated from the newest change to the app's own bundle-ID files, and shown with `~`. Apps with no date at all are never counted as unused.

Cleaned items go to `~/Library/Application Support/Macximesed/Undo/<batch>/`, with a `manifest.json` per batch. Disk space only comes back once they're deleted for good, by `macx undo empty`, `macx undo purge` or Clean > *Empty undo folder* in the app.

## Tests and checks
```bash
swift test
```

```bash
swift format lint --strict --recursive Sources Tests Package.swift
```

Formatting follows `.swift-format` (4-space indents, 140 columns). To format in place, run `swift format --in-place --recursive Sources Tests Package.swift`.

### Evaluation
These measure what macx catches and what it gets wrong. They don't test individual functions.

- **Atomic Red Team** (independent, `.github/workflows/art.yml` on throwaway GitHub macOS runners): 33 scored public attack tests and 16 that should stay quiet, expectations written before the first run. Latest: **30 of 33 caught on macOS 26 and 15, 0 false alarms**, including during ordinary work (brew, git, pip, swift build). Details and the three that are still missed: [research/evaluation/art-results.md](research/evaluation/art-results.md).
- **Static** (`scripts/eval/static.sh`, no root needed): runs `macx guard inspect --no-run` against 17 harmless imitations of stealer techniques (served locally from `Tests/Evaluation/served`) and 11 real, widely used installers (Homebrew, rustup, nvm, Oh My Zsh, bun, deno, uv, pnpm, starship, fnm, Spicetify). Persistence false positives are covered by a benign-software test suite (`BenignPersistenceTests`: 10 common legitimate launch items, none high or critical; the only medium is Homebrew's ad-hoc signed services). Latest static result: [research/evaluation/static-results.md](research/evaluation/static-results.md). No attacks were missed and no installer was marked dangerous. 4 installers download a program that can't be read as text, so they're reported as "parts couldn't be checked".
- **Disguised files** (`scripts/eval/disguise.sh`, no root or network): 18 harmless simulated disguises and downloads (`Tests/Evaluation/disguised`) must each be caught by the rule they imitate, and 14 ordinary files that look close (a real PDF, a JPEG named with an emoji, a Russian file name, a Terminal theme, a bookmark…) must stay quiet. Latest: [research/evaluation/disguise-results.md](research/evaluation/disguise-results.md), 18 of 18 caught, 14 of 14 quiet. `scripts/eval/real-files.sh` runs the same comparison on your own Downloads and apps against the installed macx (in Terminal.app, counts only); on the maintainer's Mac (52 items) nothing got a stricter verdict ([counts](research/evaluation/real-files-results.md)).
- **Runtime** (`sudo scripts/eval/runtime.sh`): starts `macx watch --suspend`, fires harmless versions of each stealer step and measures:
  - whether each one raised an alert;
  - the delay from action to alert, and from alert to freeze;
  - how much a busy process got done before it was frozen;
  - whether a child it started was frozen too;
  - macx and eslogger CPU and memory, idle and busy;
  - a benchmark of eslogger's CPU, memory and events per second with macx's event set, and with `open` added, under the same file load.

  It writes [research/evaluation/runtime-results.md](research/evaluation/runtime-results.md). It needs root and Full Disk Access, so it has to be run on a real Mac by hand.

  **First run (macOS 27.0.1, M3 MacBook Air):**
  - **Detection:** all 7 simulated steps alerted, 47–245 ms after the action.
  - **Freezing:** each freeze followed its alert within 5–9 ms. A busy loop got through about 5,400 steps (roughly 0.2 s of work) before it stopped, and a child started before the alert was frozen too.
  - **Overhead:** macx and eslogger together used about 0.6% CPU idle and 2% during the run, with 41 MB and 7 MB of memory.
  - **The `open` cost:** adding `open` events took eslogger from 5.5% CPU and 8 MB to 94% CPU and 706 MB under the same file load (300 → 10,500 events/s), which is why `macx watch` leaves them out.
  - **False positives:** none from normal background activity during the run.
  - **What this means:** `--suspend` limits damage, it doesn't prevent it. A fast stealer still gets about 0.2 s.

### CI
Every push and pull request runs these on GitHub-hosted Macs (free for public repos):

| Workflow | What it checks |
|---|---|
| `ci.yml`, lint | `swift format lint --strict` |
| `ci.yml`, test matrix | **macOS 15** (the oldest GitHub still runs), **macOS 26 Apple silicon**, **macOS 26 Intel**: build with warnings as errors, tests, release build, and a smoke run of every read-only command |
| `ci.yml`, older macOS | The command line build for macOS 11 and 12 (`scripts/release/make-cli-only.sh`, Xcode 26): the binary must really start at 11.0, and it runs from the unpacked archive. It runs on macOS 26, so this is a build check, not a test on 11 |
| `ci.yml`, sanitizers | Tests under AddressSanitizer and ThreadSanitizer |
| `ci.yml`, coverage | Line coverage, shown in the run summary |
| `ci.yml`, universal | A universal (arm64 + x86_64) `macx`, uploaded as a build artifact with its SHA-256 |
| `codeql.yml` | GitHub CodeQL security analysis of the Swift code, also weekly |
| `release.yml` | On a `v*.*.*` tag: checks the tag matches `macx --version`, tests, builds the universal binary and publishes a GitHub release with notes from this CHANGELOG |

Dependabot keeps the pinned action SHAs and the Swift package up to date, through pull requests to `dev`.

## Missing security updates
Macximesed can't fix Apple's security bugs; only Apple's updates do. `macx scan` and the app's Protection page say when your Mac doesn't have them: behind the newest release for your macOS version, or on a version that Apple's latest round of updates left out (14 and older, as of 14 December 2026). The list is built in ([data/security-releases.json](data/security-releases.json)) and a newer one in the signed update channel replaces it, so nothing extra is downloaded and nothing about your Mac is sent.

## Malware hash feed
A list of SHA-256 hashes of known macOS malware, published on GitHub Pages at `feed/v1.json`. The MalwareBazaar hashes in it are [abuse.ch](https://abuse.ch) data, for non-commercial use only and not under the MIT licence; the list is there for macx, not as a general-purpose feed ([DATA-LICENSE.md](DATA-LICENSE.md)). The signed update channel lists the feed's hash, so macx only accepts the exact feed that was signed. The daily update check (and `macx update`) downloads it into `~/Library/Application Support/Macximesed/hashfeed.json`, and from then on it's checked offline:
- `macx check` flags a file whose hash is on the list as *known malware*;
- `macx watch` raises a critical alert (and freezes it with `--suspend`) when a listed program starts.

The signed channel file it came with is saved next to it (`hashfeed-channel.json` and `.sig`). The background watch runs as root but reads this folder, which is yours, so it checks the signature and the feed's hash again before using it, and refuses an older signed feed in place of a newer one. Something running as you can't empty or swap the feed to blind it. The watch looks for a newer feed every minute, with no restart.

The feed is built at release time from [`data/hashes/curated.tsv`](data/hashes/curated.tsv) plus, when the `MALWAREBAZAAR_KEY` secret is set, abuse.ch MalwareBazaar's recent macOS samples (one query run per release, with your own key, as abuse.ch's consent asks; a channel run that isn't a release reuses the published hashes). Only hashes are stored; no samples. To set the key, get a free Auth-Key at [auth.abuse.ch](https://auth.abuse.ch) and run `scripts/release/set-malwarebazaar-key.sh`: it asks for the key without showing it, checks it with one lookup, and saves it in the `release` environment through `gh`.

## Bad-site list
Known bad sites: domains (with their subdomains), exact links and IP addresses, published on GitHub Pages at `feed/indicators-v1.json` and trusted exactly like the hash feed: the signed channel names its SHA-256, the daily check and `macx update` save it as `~/Library/Application Support/Macximesed/indicators.json` with the signed channel next to it, and the background watch re-checks both before using it. Every lookup is on your Mac: your links, downloads and connections are never sent anywhere.

Where it comes from, rebuilt at each release by `scripts/release/make-indicators.py`:

| Source | Licence | Counts as |
|---|---|---|
| [`data/indicators/curated.tsv`](data/indicators/curated.tsv): sites from published reports on macOS stealers, each with its link | facts from the linked reports | critical |
| [TweetFeed](https://github.com/0xDanielLopez/TweetFeed), the last 6 months, only malware, C2, stealer and ClickFix tags | CC0-1.0 | medium: shown, but never stops or quarantines anything by itself |
| [abuse.ch Feodo Tracker](https://feodotracker.abuse.ch/) botnet servers | CC0 | high |
| abuse.ch [URLhaus](https://urlhaus.abuse.ch/) (last 30 days) and [ThreatFox](https://threatfox.abuse.ch/) (last 6 months, confidence 75+), **macOS entries only** | abuse.ch [Terms of Use](https://abuse.ch/terms-of-use/): non-commercial, not MIT ([DATA-LICENSE.md](DATA-LICENSE.md)) | high |

Left out when it's built, so it can't flag ordinary sites: anything that is, or is under, a popular or well-known site ([MISP warninglists](https://github.com/MISP/misp-warninglists), CC0: Tranco's top 10,000, Google, Microsoft, Apple, GitHub, URL shorteners), the big file and code hosts in [`data/indicators/never.txt`](data/indicators/never.txt), and whole shared platforms (`pages.dev`, dynamic DNS…: only someone's own subdomain can be listed, [`shared-hosts.txt`](data/indicators/shared-hosts.txt)). abuse.ch consented (2026-12-04) to the URLhaus and ThreatFox entries. They're downloaded once per release with an abuse.ch Auth-Key (the same `MALWAREBAZAAR_KEY` secret as the hash feed).

Where it's looked up: `macx check` and the Downloads watch (where a file came from; links inside scripts, bookmark and Terminal files; a document or web page that only mentions a listed site counts as medium at most), `macx guard` (checks, clipboard, history and the zsh hook; the list is only read when the text has a link in it), `macx guard inspect` (a redirect to a listed site is refused before the request goes out), and the network follower, which can only compare **addresses**: the kernel's socket table has no site names, so a process talking to a listed domain is caught by what it ran, not by the connection.

## Install a release
Each [release](https://github.com/LAOUUUUU/Macximesed/releases) has, all universal (Apple silicon and Intel) and each with a SHA-256 file:

| File | What it is |
|---|---|
| `Macximesed-X.Y.Z.pkg` | The installer. Puts `Macximesed.app` in **your** `~/Applications` and links `~/.local/bin/macx`, both owned by you, so updates install without an administrator password. Then it opens first-run setup. It asks for your password because Installer always does; it installs nothing outside your home folder (the payload passes through `/Library/Application Support/Macximesed/staging` and is moved out). It doesn't install the background watch: that only works once Full Disk Access is on, so setup does it. |
| `Macximesed-X.Y.Z.dmg` | The app, to drag into Applications. Add the command yourself if you want it: `ln -s /Applications/Macximesed.app/Contents/MacOS/macx ~/.local/bin/macx`. |
| `macx-vX.Y.Z-macos-universal.tar.gz` | The bare command-line tool. |
| `macx-vX.Y.Z-macos11-cli.tar.gz` | The command line for macOS 11 and 12 (see *Which macOS gets what*). |
| `Macximesed-X.Y.Z-app.tar.gz` | The signed app on its own. The updater uses it; you don't need it. |

**Signing.** The app in the .pkg and .dmg is signed on GitHub with Macximesed's own certificate, *Macximesed Release Signing*. It isn't Apple's ($99 a year), so macOS blocks the first open with *"Apple could not verify..."*. Click **Done**, open System Settings > Privacy & Security, click **Open Anyway** next to the message, and open it again. Right-click > Open no longer gets past this on current macOS. Because the certificate never changes, macOS keeps the app's Full Disk Access across updates.

**Updates for .pkg and .dmg installs** download the whole signed app instead of just the binary (your Mac doesn't have the release certificate, so it can't re-sign). The app archive's SHA-256 is in the signed update channel, and before swapping it in, macx checks the signature (`codesign --verify --strict --deep`) and requires exactly the same designated requirement as the installed app, so an app signed by anyone else is refused. It takes only `Macximesed.app` with plain files and folders, swaps it in one step and keeps the old one as `Macximesed.app.previous` in Application Support. An app built with `scripts/install.sh` keeps updating the binary and re-signing with your own certificate.

The bare tool isn't signed. After checking the hash:

```bash
tar -xzf macx-*-macos-universal.tar.gz && xattr -d com.apple.quarantine macx && ./macx --help
```

**Releasing** (maintainers): the certificate is made once with `scripts/release/make-release-cert.sh` and lives only in the `release` environment (plus a copy in the maintainer's password manager). The release job signs with it in a temporary keychain, deleted at the end, and `scripts/release/make-installers.sh` makes the .pkg, .dmg and app archive. `MACX_RELEASE_SIGNING_INTEGRATION=1 swift test --filter RealWholeAppUpdate` checks the whole-app update with real signatures and throwaway certificates.

## Contributing
Pull requests go to `dev`. Read [CONTRIBUTING.md](CONTRIBUTING.md) first: it covers setup, the test-first workflow, and the rules the code keeps (no guessing, nothing deleted without an undo, no privacy popups). Report security problems privately as described in [SECURITY.md](SECURITY.md). Everyone is expected to follow the [code of conduct](CODE_OF_CONDUCT.md).

If `macx persist` flags something harmless or misses something, open a **Detection report** issue.

Questions, ideas or just want to follow along? Join the [Discord](https://discord.gg/gKthUMyZgH).

## License
[MIT](LICENSE) for the code. The published data files are not MIT: see [DATA-LICENSE.md](DATA-LICENSE.md).
