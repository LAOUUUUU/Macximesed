# Research: Performance round 4 (storage, startup weight, memory, heat history, energy) and app polish
**Date:** 2026-12-02
**Status:** Approved by Lao 2026-12-02 ("Yes, build it"); all 12 items built the same night. Results at the end.
**Researcher:** Claude Code

## Question
What else makes a fanless MacBook Air M3 (16 GB, macOS 27) faster or cooler, when clocks can't be raised and the real enemy is thermal throttling? Every item must be reversible, measured where it can be, and say what it costs. And where is the app rough?

## Context
Asked by the coordinator on Lao's behalf (2026-12-01): "make Macximesed faster and better overall". Round 1 ([boost-games](../boost-games/RESEARCH.md)), round 2 ([performance-v2](../performance-v2/RESEARCH.md)), round 3 ([performance-v3](../performance-v3/RESEARCH.md)) and the [Risky tier](../risky-tier/RESEARCH.md) are built. The rules stay: nothing of Apple's is stopped or reniced, SIP/Gatekeeper/XProtect/FileVault/firewall are never touched, the Safe tier deletes nothing (everything goes to the undo folder), Risky means three confirmations and an undo script, and no gain is promised without a measurement.

**Built in this round already** (round 3 item 8, Lao's "a boost is a boost", commit on this branch): moving-wallpaper, widgets, brightness and charging notes, and *Starts at login* (launch agents by what they use now). See CHANGELOG `[Unreleased]`.

## Findings

### Internal (measured on the test Mac, 2026-12-02, dev build)
- **Widgets are the biggest standing cost found:** 24 widget programs running, holding 315 MB, with desktop widgets shown. On a 16 GB Mac at *Memory is tight* (it was, during the measurement) that's real.
- **Clean's Safe tier** selects 459–518 MB. Five caches it leaves unselected (owner unknown, or the app is running) hold 8.7 GB together. npm, Homebrew, pip, SwiftPM, Xcode DerivedData, iOS DeviceSupport and Simulator caches are already in the catalog.
- **The Performance page is the slowest to lay out:** 148–216 ms on the first draw, 44–76 ms on later ones (debug build). Every other page: 0–88 ms.
- **The background watch isn't installed on the test Mac right now** (no `macx watch` process, no Macximesed launch daemon). So the daemon's own CPU and memory couldn't be measured this round.
- **Local builds are broken on a Command Line Tools-only Mac with the macOS 27.2 SDK:** SwiftUI's `@State` became a macro whose plugin the CLT don't ship. `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift build` works with no code change. `scripts/install.sh` will fail on Lao's Mac until it does the same (or Xcode is installed). CI (Xcode) is unaffected.

### External (checked 2026-12-01/02; confidence in brackets)
- **Storage.** Xcode DerivedData and DocumentationCache can be deleted at any time and rebuild; simulators and runtimes should go through Xcode or `simctl`, not by hand (Apple DTS) [medium]. `brew cleanup` removes old versions and downloads, deleting for good; `HOMEBREW_CLEANUP_MAX_AGE_DAYS` defaults to 120 [high]. npm says `cache clean --force` is "typically unnecessary" [high]. pip: `pip cache purge` [high]. Cargo 1.88+ cleans its own download cache (3 months unused) [high]. Go's module cache is read-only: `go clean -modcache` [high]. iOS backups live in `~/Library/Application Support/MobileSync/Backup`; Apple: deleting one can't be undone; whether listing it needs Full Disk Access is unconfirmed [medium]. Protected folders without Full Disk Access: Desktop, Documents, Downloads, iCloud Drive, network and removable volumes, and (Sonoma+) other apps' containers [medium].
- **Scheduling.** launchd `StartCalendarInterval` runs a job missed during sleep on the next wake (coalesced); `StartInterval` skips it. `ProcessType Background` and `LowPriorityIO` exist for exactly this [high]. `SMAppService.agent(plistName:)` registers an app's own agent, subject to user approval [medium].
- **Memory.** Per-process compressed memory needs a task port (`TASK_VM_INFO`), which other processes don't give out; `proc_pid_rusage` only has the footprint, which already includes compressed pages [high]. System-wide: `vm_statistics64.compressor_page_count`, lifetime `swapins`/`swapouts` [high]. Apple gives no swap threshold [high].
- **Heat.** `ProcessInfo.thermalState` and its change notification are the supported signal (read it before subscribing) [high]. `powermetrics` needs root. macOS 27 removed `IOPMPowerSource`'s `Temperature` (developer report, no Apple answer); temperatures otherwise need private IOHID calls [medium].
- **Energy.** `proc_pid_rusage` v4 has `ri_billed_energy`/`ri_serviced_energy`, v6 `ri_energy_nj`; units undocumented, cross-user access unverified [low]. Activity Monitor's Energy Impact is CPU time plus a wake-up penalty (Mozilla, 2015) [low].
- **Battery.** Low Power Mode exists on MacBook Air (2024 or later) and lowers CPU/GPU speed and brightness; Apple doesn't say it lowers heat [high]. Charge Limit (80–100%) needs macOS 26.4+, set in Battery > Charging [high]. Battery health management watches temperature history and may lower the maximum charge [high].
- **Wallpaper and widgets.** Aerials move when the Mac locks and unlocks and as the screen saver, then freeze on the desktop [medium]. `com.apple.WindowManager` `StandardHideWidgets` = 1 hides desktop widgets [medium]. No source measured either one's cost [low]: hence the measured notes built above.
- **Startup.** `sfltool dumpbtm` (login items) needs root; `launchctl print gui/<uid>` and process start times (`proc_bsdinfo.pbi_start_tvsec`) don't. No existing tool ranks login items by cost [medium].

## Sources
| Source | URL | Key takeaway |
|---|---|---|
| Apple DTS (forum) | https://developer.apple.com/forums/thread/812408 | DerivedData safe to delete; simulators via Xcode/simctl |
| Homebrew manpage | https://docs.brew.sh/Manpage | `cleanup --prune`, `-s`, 120-day default |
| npm cache | https://docs.npmjs.com/cli/v10/commands/npm-cache | clean is "typically unnecessary"; verify GCs |
| pip caching | https://pip.pypa.io/en/stable/topics/caching/ | `pip cache purge` |
| Rust 1.88 | https://blog.rust-lang.org/2025/06/26/Rust-1.88.0 | Cargo's automatic cache cleaning |
| Go modules | https://go.dev/ref/mod | read-only module cache, `go clean -modcache` |
| Apple: iOS backups | https://support.apple.com/108809 | where backups live; deleting is final |
| Apple: protected folders | https://support.apple.com/guide/security/secddd1d86a6 | what needs a privacy grant |
| Eclectic Light (2025-02-24) | https://eclecticlight.co/2025/02/24/gaining-access-to-privacy-protected-folders/ | protected folders in practice |
| launchd.plist(5) | https://keith.github.io/xcode-man-pages/launchd.plist.5.html | calendar jobs run on wake, coalesced |
| SMAppService | https://developer.apple.com/documentation/servicemanagement/smappservice | app-registered agents, user approval |
| XNU resource.h | https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/resource.h | rusage v4/v6 energy fields |
| XNU task_info.h | https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/osfmk/mach/task_info.h | compressed memory needs a task port |
| XNU vm_statistics.h | https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/osfmk/mach/vm_statistics.h | system compressor and swap counters |
| Eclectic Light (2022-12-02) | https://eclecticlight.co/2022/12/02/tracking-swap-space-is-it-wearing-out-your-ssd/ | swap counters; no RAM threshold |
| Apple: thermalState | https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property | the supported heat signal |
| Apple forum (2026-09) | https://developer.apple.com/forums/thread/844418 | macOS 27 dropped IOPMPowerSource Temperature |
| Apple: Energy Mode | https://support.apple.com/101613 | Low Power Mode on MacBook Air (2024+) |
| Apple: battery charging | https://support.apple.com/102338 | Optimized Battery Charging, Charge Limit (26.4+) |
| Apple: battery health | https://support.apple.com/102589 | temperature history lowers max charge |
| Apple: wallpapers | https://support.apple.com/guide/mac-help/mchlp3013/mac | Aerials animate on lock/unlock |
| MacRumors (2025-08-13) | https://www.macrumors.com/how-to/watch-every-new-macos-tahoe-screensaver/ | Aerials freeze on the desktop |
| davep.org (2024-04-17) | https://blog.davep.org/2024/04/17/macos-desktop-widget-switching.html | `StandardHideWidgets` |
| Mozilla (2015-08-26) | https://blog.mozilla.org/nnethercote/?p=3107 | what Energy Impact counts |

## Recommendation: the plan, numbered (each: what, cost, undo, how it's measured)

1. **Fix local builds** (tiny, first): `scripts/install.sh` and the docs use the newest SDK that builds (`MacOSX26.5.sdk` on a CLT-only Mac with SDK 27.2), or say Xcode is needed. *Cost:* none. *Undo:* n/a. *Measured:* `install.sh` builds on Lao's Mac. **Needs Lao's OK:** `install.sh` is Lao's install path.

2. **Developer storage, report first** (Clean gets a *Developer* group): Cargo's registry cache and git checkouts, Go's module cache, simulator devices and runtimes, Xcode Archives, old iOS backups, each with its size and last use. Caches that are pure downloads (Cargo, and the ones already in the catalog) go through the undo folder like the rest. Go's read-only cache needs its permissions fixed to move, so it's tested on a scratch copy first. Simulators, runtimes, Archives and backups are **report only**, with the tool's own way out (`xcrun simctl delete unavailable`, Finder's *Manage Backups*), because the only clean way to remove them deletes for good. iOS backups are listed only with Full Disk Access (no privacy prompt). *Cost:* a re-download or rebuild the next time the tool needs it. *Measured:* sizes in the page; time to scan.

3. **Why unselected caches stay unselected** (Clean): the 8.7 GB the Safe tier skipped on the test Mac. Each row says *in use by X* or *owner unknown* on the row, not only behind ⓘ, and an owner-unknown cache can still be picked by hand (already possible). *Cost:* none. Part of the polish (item 12).

4. **Startup weight, login items too:** the root watch runs as root, so it can run `sfltool dumpbtm`; it writes a small root-owned snapshot of the login items (name, bundle, program) once an hour, which the app reads. *Starts at login* then ranks login items and launch agents together, by what each costs: CPU time used since login and memory now (process start time within 2 minutes of the session start counts as "started at login"). Login items can't be switched off by another app, so their rows open *Login Items* settings. *Cost:* one `sfltool` run an hour in the daemon (measure it). *Undo:* agents through `macx tune` as now.

5. **Swap growth warning:** sample `vm.swapusage` with the existing 2 s loop while the page is open, and once a minute in the daemon. Warn when swap grew by more than 1 GB in 10 minutes or memory pressure is *warning* or worse, naming the three apps whose footprint grew most in that window. Per-process compressed memory is **not** planned (it needs task ports macOS doesn't hand out; the footprint already counts compressed pages). *Cost:* one sysctl. *Measured:* swap before/after quitting the named app.

6. **What heated the Mac in the last hour** (heat history): the root watch reads the thermal state each minute (nothing else while it's *nominal*); while it's *fair* or hotter it records, every 30 s, the 5 apps with the most CPU time in that interval (root can read every process, WindowServer included). A ring of 60 minutes in one small file. The Performance tab shows *Warm for 18 of the last 60 minutes; most of it: X, Y*. *Cost:* must be measured before it ships: target under 0.1% CPU averaged, and nothing while cool. *Undo:* a switch.

7. **Scheduled Safe clean** (off by default): a per-user launch agent with `StartCalendarInterval` (weekly; runs on the next wake if the Mac slept), `ProcessType Background`, `LowPriorityIO`, running `macx clean --safe`. **Honest catch:** the Safe clean moves files into the undo folder on the same disk, so on its own it frees **nothing** until the undo folder is emptied. A scheduled clean only helps if old undo batches are also purged on a schedule (for example older than 14 days), which is a real delete. **Lao decides:** (a) scheduled clean + scheduled purge of old batches, (b) scheduled clean only, with a reminder to empty, or (c) not at all.

8. **Energy per app over a day** (experimental): the root watch samples `ri_billed_energy` per process every 5 minutes into hourly buckets (24 h kept). Shown as each app's *share* of energy, never watts, since the units are undocumented. Ships only if, on Lao's Mac, the ranking matches Activity Monitor's *12 hr Power* column for the top 5 apps. *Cost:* one `proc_pid_rusage` per process every 5 minutes (measure).

9. **Battery-aware notes** (report only): on battery and warm, say Low Power Mode trades speed for battery and calmer clocks (Apple doesn't promise less heat, so neither does macx); show the battery's health (full-charge capacity against design capacity), with a note when it's low; the threshold gets checked against Apple's own *Service Recommended* rule before this is built. Read from IOKit without root. *Cost:* none.

10. **Macximesed's own footprint:** `macx doctor` (or a line in `daemon status`) prints the watch's CPU time per hour, its memory now and its peak, and the app's idle CPU. Measure the daemon over a day after Lao reinstalls; app launch time with an `os_signpost` from launch to first window. Target: app idle 0% (true since 0.4.1), daemon under 1% averaged and under 40 MB.

11. **Performance page cost:** split the page's live part (updates every 2 s) from the static sections so a sample only re-lays out the rows that changed. Target: first draw under 80 ms in a debug build (now up to 216 ms). *Measured:* `MACX_APP_SNAPSHOT` timings.

12. **App polish** (all visual or wording: waiting for Lao's OK; snapshots of every page in light and dark were checked):
    - *Clean:* rows titled with raw bundle IDs and folder names ("com.example.client cache"). Use the app's Finder name when the owner is known, and say on the row why a cache isn't selected.
    - *Apps:* the column headers sit outside the scroll view, so they're offset from the values by the scrollbar's width.
    - *Startup items:* a launch agent that only runs `/usr/bin/open -a SomeApp` shows **Apple** as its signer (that's `open`'s signature). This is also a **security gap**: an agent opening an unsigned app from a hidden folder would read as Apple-signed and *Known*. The rules should judge the app it opens. That's the persistence rules, so it's for the sharper-checks side, not this branch.
    - *Every ⓘ* has the VoiceOver label "More information"; it should name its section ("About Small boosts").
    - *Keyboard:* ⌘1–⌘7 switch pages; add ⌘R for *Scan again* (Startup items, Clean, Apps) and ⌘F for a filter on Apps and Startup items.
    - *Errors:* a failed action on the Performance tab shows its last output line as grey text at the top of the page, easy to miss; show it next to the control that failed, in ink.
    - *Games empty state:* "Add one in Terminal: macx games add PATH" becomes an *Add a game…* button with a file picker.
    - *Performance order:* Why it's slow, Busiest, Small boosts, Lighter macOS, Starts at login, While playing, Games, Game tips, Risky. Proposal: fold *While playing* and *Game tips* under *Games*, so the top of the page is about the Mac now.
    - Fixed already as clear bugs: Startup items' status bar counted every finding while the page counted medium and up; Apps' header switch had no visible label; the SOCD row's line stopped short.

**Not doing:** per-process compressed memory (no API without task ports), temperatures through private IOHID calls (breaks between releases, and Apple dropped the public one in 27), anything that edits other apps' login items, anything that needs SIP off (Extreme).

## Test plan sketch
- [ ] Developer storage: a fake `~/.cargo` and Go module cache in a temp home; Cargo's cache is offered and moves into the undo store; Go's read-only cache moves and restores with its permissions; Archives and simulators are listed with sizes and never moved.
- [ ] Startup weight: a BTM snapshot file plus process start times; items started within 2 minutes of login rank by CPU time since then; ones started later don't count as "at login".
- [ ] Swap warning: a series of `vm.swapusage` readings; +1.2 GB in 10 minutes warns, +0.4 GB doesn't; the three biggest footprint risers are named.
- [ ] Heat history: a ring of 60 minutes; nominal minutes record nothing but the state; the summary sentence from a fixed ring.
- [ ] Scheduled clean: the agent plist has `StartCalendarInterval`, `ProcessType Background`, `LowPriorityIO`; turning it off removes it; the purge (if Lao picks it) only touches batches older than the limit.
- [ ] Energy: shares from fixed counter deltas; a process that disappears between samples is dropped, not counted negative.

## Risks & unknowns
- Daemon cost for items 4, 6 and 8 is unmeasured; each ships only under its target.
- `ri_billed_energy` units and whether they track real drain on Apple silicon.
- Whether MobileSync backups can be listed without Full Disk Access (assume not; never prompt).
- `sfltool dumpbtm` is undocumented; the parser already tolerates unknown fields.
- Aerial and widget costs have no outside measurement; the notes show what the Mac measures, nothing more.
- The watch isn't installed on the test Mac, so nothing that depends on it could be tried this round.

## Next steps
- [ ] Lao: OK the plan (or pick items), answer item 7 (a/b/c) and item 1 (install.sh).
- [ ] Coordinator: route the `open -a` signer gap (item 12) to the sharper-checks session.
- [ ] Lao: reinstall when ready, so the daemon's footprint (item 10) can be measured.

## Results (built 2026-12-02, branch claude/perf-round4-9daff8)
Lao approved the plan as written and picked **clean + purge** for item 7.

| # | Item | Built | Measured / checked | Not checked |
|---|---|---|---|---|
| 1 | Command Line Tools build | `scripts/swift.sh` (typechecks a tiny `@State` view, falls back to the newest SDK that builds; Swift Testing plugin path for `test`); `install.sh` uses it | Release build and an install into a throwaway folder, ad-hoc signed | Lao's own install |
| 2 | Developer storage | Cargo's registry and Go's module cache in the Safe tier; simulators, Xcode archives, iOS backups (Full Disk Access only) reported with the tool's way out; the undo store can delete read-only trees | Cargo: 2.3 GB on the test Mac; simulators 238 MB; `macx clean --dry-run` takes 4.7 s | Go (not installed there) |
| 3 | Why a cache isn't picked | On the row; caches titled by their app | Snapshots, light and dark | |
| 4 | Login items | The watch saves the user's own from `sfltool dumpbtm` hourly (0600, chowned); the page ranks them | Parser tested on a fixture shaped like a real dump | The live daemon run |
| 5 | Swap growth | 1 GB+ in 10 minutes names the three apps that grew most | Tests | A real swap storm |
| 6 | Heat history | The watch, every minute; Why it's slow and `daemon status` | ~7 ms per warm minute's CPU snapshot + 1.5 ms write (debug build), so ~0.015% CPU while warm | The live daemon run |
| 7 | Weekly clean | `macx clean --schedule`, Clean > Clean every week, 14-day purge of its own batches only | Tests; a dev build refuses to schedule itself | Switching it on for real (installs a launch agent: Lao's call) |
| 8 | Energy (experimental) | Watch ledger every 5 min, `macx top --energy` | Live 10 s run works | Ranking against Activity Monitor (needed before it goes in the app) |
| 9 | Battery notes | Low Power Mode on while plugged in; worn battery (raw max ÷ design) | Tests | |
| 10 | Own cost | Watch writes `footprint.json`; `daemon status` and Settings show it | Dev app: shown in Settings | The daemon's figure |
| 11 | Performance page | `MACX_APP_OPEN=performance`; Boost state written only when it changes | Page open: 0.10 s CPU per 60 s (0.17%), 87 MB, debug build, display asleep; warm first draws 52–79 ms | Drawing cost with the screen on. Splitting the sampled state out of the page was tried and reverted, since nothing could be measured |
| 12 | Polish | Filters (⌘F), ⌘R, Add a game…, row errors, pinned Apps headers, header buttons keep their size, VoiceOver names for ⓘ | Snapshots | |

Still open: the `open -a` signer gap in `macx persist` (for the sharper-checks session); per-process compressed memory and IOHID temperatures stay out (see *Not doing*).

### Tried on the real install (2026-12-02, after Lao's OK: this branch's build installed with `scripts/install.sh`, watch installed by Lao)
- **The watch's records all work:** after 8 minutes `heat-history.json` had 8 minutes (*Warm for 6 of the last 8 minutes. Most of the work: a test binary from another session, WindowServer, WebKit*), `energy.json` 136 apps (root sees every process), `login-items-501.json` 3 items, mode 0600, owned by the user, and `footprint.json`, which `macx daemon status` shows.
- **The watch's own cost: 2.51% CPU on average over its first 5 minutes, 9.6 MB (peak 10.3 MB).** That's over the 1% target. Other sessions were building and running tests the whole time (every program start is an event the watch checks), and the new recorders measured about 0.015% earlier, so the event load is the likely cause, but this needs measuring again on a quiet Mac before it's called fine.
- **Energy per app does not match Activity Monitor yet, so it stays CLI-only.** Same moment, 10 seconds: Activity Monitor's Energy Impact had Claude 218, Terminal 99, Activity Monitor 85, Spotify 8.6, Spotlight 6.6, Discord 4.2; `macx top --energy` (your own apps) had Claude 87%, Activity Monitor 12%, then less than 1% each, with Terminal at 0 and no Spotify. Activity Monitor adds helpers and child processes up under the app *responsible* for them, and a user-level sample can't see other users' processes (Spotlight). Next step if it's worth it: group by the responsible process (as Activity Monitor does) and compare the watch's 24-hour ledger with the 12 hr Power column after a day.
