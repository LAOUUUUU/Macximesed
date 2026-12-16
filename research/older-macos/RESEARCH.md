# Older macOS support (11 to 14) and a "your macOS is behind" check

2026-12-15. Status: approved by Lao the same day and built (proposed items 1 to 5). The command line build for 11 also needed the updater to unpack Swift's concurrency library next to it.

## Why
Apple released security updates on 2026-12-14: macOS 27.3, Tahoe 26.7.4 and Sequoia 15.8.4 (plus iOS 27.3 and 26.7.4). Several fix Gatekeeper or quarantine bypasses (for example CVE-2026-132289, a crafted ZIP) and privilege escalation to root. None are marked as actively exploited. Sonoma and older got nothing this round (Sonoma's last was 14.8.9 on 2026-08-06, Ventura's 13.7.8 on 2025-08-20).

Macximesed cannot patch Apple's bugs. It can tell someone their macOS is behind, and run its own checks on Macs that no longer get fixes.

Sources: [Apple security releases](https://support.apple.com/en-us/100100), [Sequoia 15.8.4 contents](https://support.apple.com/en-us/150145), [SANS ISC](https://isc.sans.edu/diary/rss/33626).

## What builds today
Trial builds of scratch copies of 0.5.1 with a lower minimum version:

| Minimum | Result |
|---|---|
| 14 | Whole program, app included, builds with only the version changed. |
| 13 | Report encryption (HPKE) needs 14. The app's `@Observable` models need 14 (9 files under `Sources/macx/App`). |
| 12 | As 13 for the command line, which builds once HPKE is set aside. The app also uses macOS 13 API (`openWindow`, `Grid`, `SMAppService`, ...). |
| 11 | Core: only HPKE and four chamber VM calls (macOS 12) fail the type check. The app uses a lot of macOS 12 SwiftUI (`foregroundStyle` 110 times). |

Toolchain: Xcode 27 and its Command Line Tools cannot target below macOS 12 ([Xcode 27 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)); a local build asked for 11 is silently raised to 12. A macOS 11 build has to come from Xcode 26 (CI's `macos-26` runner), and needs Swift's back-deployed concurrency library shipped beside it.

## What works at run time
- Live watch and background daemon: need `eslogger`, which arrived in macOS 13 ([WWDC22](https://developer.apple.com/videos/play/wwdc2022/110345/)). On 11 and 12 there is no live watch.
- Open at login (`SMAppService`): 13.
- Report sending (HPKE): 14. Older: Copy and Save only.
- Detonation chamber: 12.
- Do Not Disturb shortcuts (`/usr/bin/shortcuts`): 12.
- Still to check per version: `profiles`, `csrutil`, `systemextensionsctl` output formats, and `python3` (not present without the Command Line Tools).

## Testing limits
- GitHub has macOS 15 and 26 runners only; macOS 14 was [retired on 2026-11-02](https://github.blog/changelog/2026-10-01-github-actions-macos-14-runner-image-retirement/).
- A VM on Apple silicon can run macOS 12 or later, not 11, and each needs tens of GB.
- So 11 to 14 are compile-checked only until someone runs them on that system. The README and release notes say so.

## Proposed (release 0.6.0)
1. **Behind-on-updates check** in `macx scan` and the app: behind the newest security release for your major version, or on a version that no longer gets them. The list is built in, and can be refreshed through the signed update channel.
2. **macOS 14:** lower the minimum (`Package.swift`, `scripts/make-app.sh`, README).
3. **macOS 13:** move the app's models to `ObservableObject`; hide report sending below 14. Everything else works, live watch included.
4. **macOS 11 and 12:** command line only (scan, check, guard, clean, apps, persist), no app and no live watch. A separate asset in the release.
5. CI: build the older targets with availability errors on, so they can't silently break.

## The other option
The app on 11 and 12 too: rewrite a large part of the SwiftUI for two systems that cannot be tested on the current hardware for 11, and that have no live watch. Not recommended.
