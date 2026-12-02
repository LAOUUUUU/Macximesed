#!/bin/bash
# False-alarm check of the sharper checks on YOUR real files. Run it yourself in Terminal.app (which has Full Disk
# Access): it reads ~/Downloads, which a tool without that access must never touch.
#
# For every item directly in ~/Downloads, every app in /Applications and ~/Applications, and every file the Downloads
# watch logged that still exists, it runs `macx check` twice, with your installed macx and with this branch's build, and
# counts what changed: verdicts that moved, and each new rule that fired. Nothing is opened, moved or sent anywhere.
# The results file has counts only, no file names; files whose verdict went UP are named on the screen only, so you
# can look at them.
#
# Usage: scripts/eval/real-files.sh [new-macx] [old-macx] [results.md]
#   MACX_EVAL_LIST=file  also use this bad-site list (e.g. one built with scripts/release/make-indicators.py)
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NEW="${1:-$ROOT/.build/debug/macx}"
OLD="${2:-$HOME/.local/bin/macx}"
OUT="${3:-$ROOT/research/evaluation/real-files-results.md}"
[ -x "$NEW" ] || { echo "No build at $NEW (swift build first)."; exit 1; }
[ -x "$OLD" ] || { echo "No installed macx at $OLD."; exit 1; }
LIST="${MACX_EVAL_LIST:-}"

/usr/bin/python3 -I - "$NEW" "$OLD" "$OUT" "$ROOT" "$LIST" <<'PY'
import collections, datetime, json, os, re, shutil, subprocess, sys, tempfile
new, old, out, root, eval_list = sys.argv[1:6]
home = os.path.expanduser("~")
LEVELS = ["info", "low", "medium", "high", "critical"]
ORDER = ["Looks OK", "Looks OK so far (parts couldn't be checked)", "Be careful", "DON'T OPEN THIS"]
NEW_RULES = {
    "name-direction-trick", "name-fake-dot", "name-fake-slash", "name-hidden-characters", "name-look-alike-letters",
    "double-extension", "program-named-as-document", "script-named-as-document", "archive-named-as-document",
    "link-file-to-local", "opens-script-editor", "terminal-file-runs-command", "run-only-applescript",
    "run-only-applescript-downloaded", "hidden-by-padding", "raw-apple-event", "from-known-bad-site", "from-ip-address",
    "from-file-drop", "from-page-script", "link-type-mismatch", "from-plain-http", "links-to-known-bad-site",
}

# What to check.
targets = []
def add(p):
    if os.path.exists(p) and p not in targets:
        targets.append(p)
downloads = os.path.join(home, "Downloads")
for name in sorted(os.listdir(downloads)) if os.path.isdir(downloads) else []:
    if not name.startswith("."):
        add(os.path.join(downloads, name))
for folder in ["/Applications", os.path.join(home, "Applications")]:
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if name.endswith(".app"):
            add(os.path.join(folder, name))
log = os.path.join(home, "Library/Logs/Macximesed/watch.jsonl")
logged = 0
if os.path.exists(log):
    for line in open(log, errors="replace"):
        try:
            a = json.loads(line)
        except ValueError:
            continue
        if str(a.get("rule", "")).startswith("download-"):
            first = (a.get("detail") or "").split("\n")[0].strip()
            if first.startswith("/") and os.path.exists(first):
                before = len(targets)
                add(first)
                logged += len(targets) - before

env = dict(os.environ, MACX_NO_UPDATE_CHECK="1")
new_env = dict(env)
scratch = None
if eval_list:
    # The new build reads the list from a scratch home folder; your real one is left alone.
    scratch = tempfile.mkdtemp()
    support = os.path.join(scratch, "Library/Application Support/Macximesed")
    os.makedirs(support)
    shutil.copy(eval_list, os.path.join(support, "indicators.json"))
    real_feed = os.path.join(home, "Library/Application Support/Macximesed/hashfeed.json")
    if os.path.exists(real_feed):
        shutil.copy(real_feed, os.path.join(support, "hashfeed.json"))
    new_env.update(HOME=scratch, CFFIXED_USER_HOME=scratch)

def check(binary, path, e):
    try:
        r = subprocess.run([binary, "check", path], capture_output=True, text=True, env=e, timeout=300)
    except subprocess.TimeoutExpired:
        return "(timed out)", {}
    text = r.stdout + r.stderr
    first = text.splitlines()[0] if text else ""
    verdict = first.split("→")[-1].strip() if "→" in first else "(error)"
    rules = {}
    for line in text.splitlines():
        m = re.search(r"\[([a-z0-9-]+)\]\s*$", line)
        if m and line.split():
            rules.setdefault(m.group(1), line.split()[0].lower())
    return verdict, rules

moves = collections.Counter()
rule_hits = collections.Counter()
worse, dangerous_new = [], 0
for i, path in enumerate(targets, 1):
    print(f"\r{i}/{len(targets)} checked", end="", flush=True)
    v_old, _ = check(old, path, env)
    v_new, rules = check(new, path, new_env)
    moves[(v_old, v_new)] += 1
    for rule, sev in rules.items():
        if rule in NEW_RULES:
            rule_hits[(rule, sev)] += 1
    if v_old in ORDER and v_new in ORDER and ORDER.index(v_new) > ORDER.index(v_old):
        why = ", ".join(sorted(r for r in rules if r in NEW_RULES)) or "older rules"
        worse.append((path, v_old, v_new, why))
        dangerous_new += v_new == "DON'T OPEN THIS"
print()
if scratch:
    shutil.rmtree(scratch, ignore_errors=True)

print(f"\n{len(worse)} of {len(targets)} items got a stricter verdict ({dangerous_new} now DON'T OPEN THIS):")
for path, a, b, why in worse:
    print(f"  {path.replace(home, '~')}\n    {a} -> {b}  ({why})")

version = subprocess.run([new, "--version"], capture_output=True, text=True).stdout.strip()
commit = subprocess.run(["git", "-C", root, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
osv = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.strip()
moved = len(worse)
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as f:
    f.write("# Evaluation: sharper checks on real files (counts only)\n\n")
    f.write(f"- Date: {datetime.date.today()} · new: macx {version} (commit {commit}) · old: installed macx · macOS {osv}\n")
    f.write(f"- Items: {len(targets)} (Downloads, /Applications, ~/Applications, {logged} more from the Downloads-watch log)\n")
    f.write(f"- Bad-site list used: {'yes' if eval_list else 'no (none published yet)'}\n")
    f.write("- Budget (research/sharper-checks/RESEARCH.md): no new DON'T OPEN THIS, at most 2% moving to Be careful.\n\n")
    f.write("## Result\n\n| | Count |\n|---|---|\n")
    f.write(f"| Items checked | {len(targets)} |\n| Stricter verdict | {moved} ({moved / max(len(targets), 1):.1%}) |\n")
    f.write(f"| → newly DON'T OPEN THIS | {dangerous_new} |\n\n")
    f.write("## Verdicts, old → new\n\n| Old | New | Items |\n|---|---|---|\n")
    for (a, b), n in sorted(moves.items(), key=lambda kv: -kv[1]):
        f.write(f"| {a} | {b} | {n} |\n")
    f.write("\n## Sharper-checks rules that fired\n\n| Rule | Severity | Items |\n|---|---|---|\n")
    for (rule, sev), n in sorted(rule_hits.items(), key=lambda kv: (-kv[1], kv[0])):
        f.write(f"| {rule} | {sev} | {n} |\n")
print(f"\nCounts written to {out} (no file names). Read it before sharing it.")
PY
