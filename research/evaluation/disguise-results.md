# Evaluation: disguised files and download origin (macx check)

- Date: 2026-12-02 · macx 0.4.1 · commit c60a137 · macOS 27.2.1
- Samples: `Tests/Evaluation/disguised` (harmless), built by `make-samples.sh`; run with `scripts/eval/disguise.sh`.
- An attack counts as caught when the rule it imitates fires at medium or above. A control is quiet when no
  sharper-checks rule fires on it. Verdicts also include older rules: the sample apps are unsigned, so
  Gatekeeper blocks them whatever their name.

## Summary

| | Count |
|---|---|
| Simulated disguises and downloads | 18 |
| → caught by their rule | 18 |
| Ordinary look-alike files | 14 |
| → quiet | 14 |

## Cases

| Kind | Sample | Rule (attack) / sharper-checks rules hit (control) | Verdict | Severity | Result |
|---|---|---|---|---|---|
| attack | invoice.pdf.app | double-extension | DON'T OPEN THIS | high | caught |
| attack | photo<U+202E>gpj.app | name-direction-trick | DON'T OPEN THIS | high | caught |
| attack | Gооgle Chrome.app | name-look-alike-letters | DON'T OPEN THIS | medium | caught |
| attack | invoice<U+2024>pdf | name-fake-dot | DON'T OPEN THIS | high | caught |
| attack | statement.pdf | program-named-as-document | DON'T OPEN THIS | high | caught |
| attack | photo.png | archive-named-as-document | Be careful | medium | caught |
| attack | notes.txt | script-named-as-document | DON'T OPEN THIS | high | caught |
| attack | cv.docx.scpt | double-extension | DON'T OPEN THIS | high | caught |
| attack | Update.scpt | run-only-applescript-downloaded | Be careful | medium | caught |
| attack | Viewer.scpt | hidden-by-padding | DON'T OPEN THIS | high | caught |
| attack | Raw.applescript | raw-apple-event | DON'T OPEN THIS | high | caught |
| attack | Fix.webloc | opens-script-editor | DON'T OPEN THIS | high | caught |
| attack | Open me.fileloc | link-file-to-local | DON'T OPEN THIS | high | caught |
| attack | Setup.terminal | terminal-file-runs-command | DON'T OPEN THIS | medium | caught |
| attack | setup.sh | from-ip-address | Be careful | medium | caught |
| attack | invoice.command | link-type-mismatch | Be careful | medium | caught |
| attack | install.sh | from-known-bad-site | DON'T OPEN THIS | critical | caught |
| attack | paste.sh | from-file-drop | Be careful | medium | caught |
| control | Docs.webloc | none | Looks OK | - | quiet |
| control | Notes 2.app | none | DON'T OPEN THIS | - | quiet |
| control | Theme.terminal | none | Looks OK | - | quiet |
| control | family 👨<U+200D>👩<U+200D>👧.jpg | none | Looks OK | - | quiet |
| control | hello.applescript | none | Looks OK | - | quiet |
| control | notes.md | none | Looks OK | - | quiet |
| control | ok.sh | none | Looks OK | - | quiet |
| control | photo.jpg | none | Looks OK | - | quiet |
| control | photo.jpg.zip | none | Looks OK | - | quiet |
| control | report.docx | none | Looks OK | - | quiet |
| control | report.pdf | none | Looks OK | - | quiet |
| control | résumé.pdf | none | Looks OK | - | quiet |
| control | vendor.sh | none | Looks OK | - | quiet |
| control | Привет.txt | none | Looks OK | - | quiet |
