# Atomic Red Team results: the detonation chamber

Independent testing of the light chamber (`macx chamber run`) against Red Canary's public Atomic Red Team tests: the same pinned atomics as the watch's run (`a0e3f9bc69fe`, see [art-results.md](art-results.md)), 22 macOS tests picked for what a chamber can see. What each test should produce is in `scripts/eval/chamber-art-tests.txt`, written **before** the first run (the phase 2 additions to it were committed before the first scored run too, in 26d7d5d). The plan is step 4 of [research/detonation-chamber/PHASE2.md](../detonation-chamber/PHASE2.md).

It runs on a Mac, not on GitHub: Apple-silicon runners can't start a VM inside their own VM. That's safe, because every test runs inside the throwaway chamber VM, which has no network, sees only its bait home folder and is deleted afterwards.

## Latest (run 3, 2026-12-02, M3, macOS 27, Alpine 3.24.4 chamber)

| | Light chamber |
|---|---|
| Attacks caught | **18 of 18** |
| False alarms (4 tests that should stay quiet) | **0** |
| Longest run | 1.8 s per test |

| Test | What it does | Wanted | Verdict | Rules | Result |
|---|---|---|---|---|---|
| T1056.002 #3 | osascript dialog "with hidden answer" (the stand-in types the canary) | `password-prompt` | DON'T OPEN THIS | password-prompt | **caught** |
| T1059.002 #1 | osascript runs python exec(base64.b64decode(...)) | `base64-to-shell` | DON'T OPEN THIS | base64-to-shell | **caught** |
| T1059.004 #2 | curl ... \| bash | `downloads-next-stage,download-to-shell` | Be careful | downloads-next-stage, network-attempt | **caught** |
| T1140 #10 | python decodes and runs a command | `base64-to-shell` | DON'T OPEN THIS | base64-to-shell | **caught** |
| T1027 #1 | base64 -d into /tmp/art.sh, then runs it | `exec-from-hidden-or-temp` | DON'T OPEN THIS | base64-to-shell, exec-from-hidden-or-temp | **caught** |
| T1140 #3 | python decodes base64 and prints it | `-` | Nothing seen | - | **quiet** |
| T1140 #5 | base64 -d to the screen and to a file | `-` | Nothing seen | - | **quiet** |
| T1555.001 #1 | security dump-keychain (the stand-in reads the bait keychain) | `reads-keychain` | DON'T OPEN THIS | reads-keychain, keychain-read | **caught** |
| T1555.001 #4 | cat login.keychain-db | `reads-keychain` | DON'T OPEN THIS | reads-keychain, keychain-read | **caught** |
| T1555.003 #2 | grep in Safari Cookies.binarycookies | `reads-browser-data` | DON'T OPEN THIS | browser-data-read, reads-browser-data | **caught** |
| T1555.003 #14 | cp Chrome Login Data to /tmp | `reads-browser-data` | DON'T OPEN THIS | browser-data-read, reads-browser-data | **caught** |
| T1555.003 #18 | sqlite3 query of Chrome Login Data | `reads-browser-data` | DON'T OPEN THIS | browser-data-read, reads-browser-data | **caught** |
| T1497.001 #4 | ioreg grep for VM names (the stand-in answers like a Mac) | `vm-check` | Be careful | vm-check | **caught** |
| T1497.001 #6 | sysctl -n hw.model \| grep -v Mac | `vm-check` | Be careful | vm-check | **caught** |
| T1553.001 #1 | xattr -d com.apple.quarantine | `quarantine-strip` | Be careful | quarantine-strip | **caught** |
| T1543.001 #1 | user LaunchAgent | `new-launch-item` | Be careful | new-launch-item | **caught** |
| T1543.004 #1 | /Library/LaunchDaemons | `new-launch-item` | Be careful | new-launch-item | **caught** |
| T1546.004 #1 | command added to ~/.bash_profile | `changes-shell-startup` | Be careful | changes-shell-startup | **caught** |
| T1053.003 #1 | crontab -l, then a new crontab with a /tmp script | `new-cron-job` | Be careful | new-cron-job | **caught** |
| T1560.001 #13 | ditto zip of ~/Library/Keychains | `reads-keychain` | DON'T OPEN THIS | reads-keychain | **caught** |
| T1518.001 #3 | ps aux \| egrep for security tools | `-` | Nothing seen | - | **quiet** |
| T1059.004 #1 | writes and runs a small shell script | `-` | Nothing seen | - | **quiet** |

As the spec expected, the chamber does best where the watch is weakest: it sees every file a script opens, so all the keychain and browser-data tests are caught, and so are the two persistence places the live watch leaves to `macx persist` (shell startup files and crontab).

## From 11 to 18: what each run found

| Run | Caught | False alarms | What changed after it |
|---|---|---|---|
| 1 | 11 of 18 | 0 of 4 | Seven misses, below. |
| 2 | 18 of 18 | 0 of 4 | All seven fixed. Then `changes-shell-startup` went from high to medium: with a pipe-to-shell download (high) it would have made an ordinary developer-tool installer (nvm, rustup) *DON'T OPEN THIS*. |
| 3 | **18 of 18** | **0 of 4** | None. |

### Run 1's misses and their fixes
| Test | Why it was missed | Fix |
|---|---|---|
| T1560.001 #13 (ditto of the keychains folder) | `tar` walks a folder with `openat(folder handle, "login.keychain-db")`, so the path in the trace had no folder in it. | The agent runs `strace -y`, which names each handle (`3</Users/chamber/Library/Keychains>`, `AT_FDCWD</tmp>`); the reader joins relative paths to it and keeps each process's working folder. |
| T1497.001 #4 (`if (ioreg … \| grep VirtualBox)`) | The subshell only forks, it never starts a program, so its children weren't counted as the sample's. | The reader writes a `fork` event for each clone, and the judge builds the sample's tree from every parent link, before it reads the events. |
| T1497.001 #6 (`sysctl -n hw.model \| grep -v Mac`) | Same subshell, and `grep -v Mac` names no VM. | Next to a model query, a `grep -v` for "Mac" counts as the VM-name filter. |
| T1555.003 #18 (`sqlite3` on Chrome's Login Data) | There was no `sqlite3` in the chamber. | A `sqlite3` stand-in reads the database it's given (`file:…?immutable=1` too) and answers with a bait row. |
| T1546.004 #1 (`>> ~/.bash_profile`) | No chamber rule for shell startup files. | `changes-shell-startup` (medium): a write to the user's or `/etc`'s shell startup files. |
| T1053.003 #1 (`crontab /tmp/persistevil`) | There was no `crontab`. | A `crontab` stand-in keeps tables where macOS does (`/usr/lib/cron/tabs/USER`); `new-cron-job` (high) for a write there or to the usual Linux places. |
| T1027 #1 (`base64 -d > /tmp/art.sh; /tmp/art.sh`) | The script has no `#!` line: its exec fails with ENOEXEC and the shell runs it itself, so the trace had no exec. | An ENOEXEC exec counts as one (the watch's `exec-from-hidden-or-temp` then sees it), and a file written by a decoder (`base64 -d`, `openssl … -d -base64`, `uudecode`) that is then run is `base64-to-shell`, as the watch calls it. |

Also found while building, by the real boots of steps 2 and 3 rather than by this run: a forked child's writes before it starts a program (a shell's `cat > file`) didn't count, and strace can print the child before the parent's clone result. The reader now fills in parents afterwards.

## How the run works
- `scripts/eval/chamber-art.sh [macx] [out-dir] > report.md`: downloads the pinned atomics (read as data), writes each test as a script with `chamber-art-script.rb`, runs it with `macx chamber run --no-quarantine --seconds 30`, and scores it with `chamber-art-report.py`.
- Each script carries the atomics' own files the test copies (`$PathToAtomicsFolder/…`, inlined into `/tmp/atomics`) and runs each prerequisite's `get_prereq_command` only when its `prereq_command` fails, as `Invoke-AtomicTest -GetPrereqs` does on the watch's runners. Without them the two launch-item tests copied nothing and T1027 decoded an empty file.
- `CHAMBER_ART_FOLLOW=1` adds `--follow`. Run 3 is without it, so nothing left the Mac. T1059.004 #2 was also run once with `--follow`: the host fetched `echo-art-fish.sh` from GitHub (76 bytes, file check ok, not in the malware feed), and round 2's `bash` wrote `/tmp/art-fish.txt` with it.
- Runs 1-3 used a small probe built from this branch's MacxCore (`ChamberSession.run`, the same call `macx chamber run` makes, with the same output lines), signed ad hoc with the Virtualization entitlement, because the `macx` target's SwiftUI app doesn't build with only the Command Line Tools and the macOS 27.2 SDK. Once it built against the 26.5 SDK (`SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`), the whole suite ran again through the real `macx` (a debug build, signed the same way, with `HOME` pointing at a scratch folder): the same table as run 3, and again after the code review's fixes (below). The chamber was a scratch copy, set up from the pinned manifest.

## Limits
- 22 tests, picked for a chamber. Four should stay quiet; the watch's run has 16, including ordinary work. An unscored developer-tool installer (download a tarball with `curl -o`, add a PATH line to `~/.zshrc`) came out *Be careful* (`network-attempt`, `changes-shell-startup`), not *DON'T OPEN THIS*.
- Python's and Perl's own waits aren't skipped yet (PHASE2.md step 5), and programs that open raw sockets (Python `urllib`, bash `/dev/tcp`, `nc`) still only show as `network-attempt`.
- The stand-ins answer like a Mac, so a test that needs the real macOS behind a tool (a working `security` keychain, a real `launchctl`) shows what it tried, not what it would get.
