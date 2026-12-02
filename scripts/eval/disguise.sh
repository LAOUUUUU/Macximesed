#!/bin/bash
# Evaluation of the sharper checks in `macx check`: simulated disguised files and downloads (each must be caught by the
# rule it imitates, at medium or above) and ordinary files that look close (none may get a sharper-checks finding).
# Nothing is opened or run: macx only reads the files. No network, no root, nothing outside a scratch folder.
#
# Usage: scripts/eval/disguise.sh [macx-binary] [results.md]
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MACX="${1:-$ROOT/.build/debug/macx}"
OUT="${2:-$ROOT/research/evaluation/disguise-results.md}"
[ -x "$MACX" ] || { echo "Build macx first: swift build"; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
"$ROOT/Tests/Evaluation/disguised/make-samples.sh" "$WORK/samples" >/dev/null || exit 1

# macx runs with the samples' home folder, so it reads the test bad-site list there and never the real one.
HOME="$WORK/samples/home" CFFIXED_USER_HOME="$WORK/samples/home" MACX_NO_UPDATE_CHECK=1 \
  /usr/bin/python3 -I - "$MACX" "$WORK/samples" "$OUT" "$ROOT" <<'PY'
import datetime, os, re, subprocess, sys
macx, samples, out, root = sys.argv[1:5]
A, C = os.path.join(samples, "attacks"), os.path.join(samples, "controls")
LEVELS = ["info", "low", "medium", "high", "critical"]
# sample -> the rule it imitates
ATTACKS = {
    "invoice.pdf.app": "double-extension",
    "photo‮gpj.app": "name-direction-trick",
    "Gооgle Chrome.app": "name-look-alike-letters",
    "invoice․pdf": "name-fake-dot",
    "statement.pdf": "program-named-as-document",
    "photo.png": "archive-named-as-document",
    "notes.txt": "script-named-as-document",
    "cv.docx.scpt": "double-extension",
    "Update.scpt": "run-only-applescript-downloaded",
    "Viewer.scpt": "hidden-by-padding",
    "Raw.applescript": "raw-apple-event",
    "Fix.webloc": "opens-script-editor",
    "Open me.fileloc": "link-file-to-local",
    "Setup.terminal": "terminal-file-runs-command",
    "setup.sh": "from-ip-address",
    "invoice.command": "link-type-mismatch",
    "install.sh": "from-known-bad-site",
    "paste.sh": "from-file-drop",
}
NEW_RULES = {
    "name-direction-trick", "name-fake-dot", "name-fake-slash", "name-hidden-characters", "name-look-alike-letters",
    "double-extension", "program-named-as-document", "script-named-as-document", "archive-named-as-document",
    "link-file-to-local", "opens-script-editor", "terminal-file-runs-command", "run-only-applescript",
    "run-only-applescript-downloaded", "hidden-by-padding", "raw-apple-event", "from-known-bad-site", "from-ip-address",
    "from-file-drop", "from-page-script", "link-type-mismatch", "from-plain-http", "links-to-known-bad-site",
}

def check(path):
    r = subprocess.run([macx, "check", path], capture_output=True, text=True)
    text = r.stdout + r.stderr
    first = text.splitlines()[0] if text else ""
    verdict = first.split("→")[-1].strip() if "→" in first else "(error: %s)" % first[:60]
    rules = {}
    for line in text.splitlines():
        m = re.search(r"\[([a-z0-9-]+)\]\s*$", line)
        if m:
            word = line.split()[0].lower() if line.split() else ""
            rules.setdefault(m.group(1), word if word in LEVELS else "?")
    return verdict, rules

def shown(name):
    return "".join("<U+%04X>" % ord(c) if ord(c) in (0x202E, 0x2024, 0x200D) else c for c in name)

rows, caught, controls_quiet = [], 0, 0
for name, rule in ATTACKS.items():
    verdict, rules = check(os.path.join(A, name))
    sev = rules.get(rule)
    ok = sev in ("medium", "high", "critical")
    caught += ok
    rows.append(("attack", shown(name), rule, verdict, sev or "-", "caught" if ok else "**missed**"))
    print(f"attack   {shown(name):34} {rule:34} {sev or '-':9} {'caught' if ok else 'MISSED'}")
control_names = sorted(os.listdir(C))
for name in control_names:
    verdict, rules = check(os.path.join(C, name))
    hits = sorted(set(rules) & NEW_RULES)
    quiet = not hits
    controls_quiet += quiet
    rows.append(("control", shown(name), ", ".join(hits) or "none", verdict, "-", "quiet" if quiet else "**false alarm**"))
    print(f"control  {shown(name):34} {', '.join(hits) or 'none':34} {'quiet' if quiet else 'FALSE ALARM'}")

version = subprocess.run([macx, "--version"], capture_output=True, text=True).stdout.strip()
commit = subprocess.run(["git", "-C", root, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
osv = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.strip()
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as f:
    f.write("# Evaluation: disguised files and download origin (macx check)\n\n")
    f.write(f"- Date: {datetime.date.today()} · macx {version} · commit {commit} · macOS {osv}\n")
    f.write("- Samples: `Tests/Evaluation/disguised` (harmless), built by `make-samples.sh`; run with `scripts/eval/disguise.sh`.\n")
    f.write("- An attack counts as caught when the rule it imitates fires at medium or above. A control is quiet when no\n")
    f.write("  sharper-checks rule fires on it. Verdicts also include older rules: the sample apps are unsigned, so\n")
    f.write("  Gatekeeper blocks them whatever their name.\n\n")
    f.write("## Summary\n\n| | Count |\n|---|---|\n")
    f.write(f"| Simulated disguises and downloads | {len(ATTACKS)} |\n| → caught by their rule | {caught} |\n")
    f.write(f"| Ordinary look-alike files | {len(control_names)} |\n| → quiet | {controls_quiet} |\n\n")
    f.write("## Cases\n\n| Kind | Sample | Rule (attack) / sharper-checks rules hit (control) | Verdict | Severity | Result |\n")
    f.write("|---|---|---|---|---|---|\n")
    for r in rows:
        f.write("| " + " | ".join(r) + " |\n")
print(f"\nCaught {caught} of {len(ATTACKS)} disguises; {controls_quiet} of {len(control_names)} controls quiet. Written to {out}")
sys.exit(0 if caught == len(ATTACKS) and controls_quiet == len(control_names) else 1)
PY
