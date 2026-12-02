#!/usr/bin/env python3
"""Scores a chamber Atomic Red Team run (scripts/eval/chamber-art.sh) against chamber-art-tests.txt.

Usage: chamber-art-report.py OUT-DIR > report.md
Each test's result is what `macx chamber run` printed: the verdict line and one `[rule]` per alert. A test is
*caught* when one of its wanted rules shows up, *caught, other rule* when the verdict isn't "Nothing seen" but
none of the wanted rules came, and *missed* otherwise. A `-` test is *quiet* when the verdict is "Nothing seen"
and a *false alarm* otherwise. `?` tests are informational.
"""
import os, re, sys

out = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
ALERT = re.compile(r"^\s+(CRITICAL|HIGH|MEDIUM|LOW|INFO)\s.*\[([a-z0-9-]+)\]\s*$")
VERDICT = re.compile(r"^Verdict: (.+?)\s+\(")

tests = []
for line in open(os.path.join(here, "chamber-art-tests.txt")):
    parts = line.split(None, 3)
    if len(parts) >= 3 and not line.startswith("#"):
        tests.append((parts[0], parts[1], parts[2], parts[3].strip() if len(parts) > 3 else ""))

rows, counts = [], {"caught": 0, "caught, other rule": 0, "missed": 0, "quiet": 0, "false alarm": 0, "info": 0, "error": 0}
for tech, num, want, note in tests:
    path = os.path.join(out, "results", f"{tech}-{num}.txt")
    text = open(path, errors="replace").read() if os.path.exists(path) else ""
    verdict = next((m.group(1) for m in map(VERDICT.match, text.splitlines()) if m), None)
    rules = []
    for l in text.splitlines():
        m = ALERT.match(l)
        if m and m.group(2) not in rules:
            rules.append(m.group(2))
    if verdict is None:
        result = "error"
    elif want == "?":
        result = "info"
    elif want == "-":
        result = "quiet" if verdict == "Nothing seen" else "false alarm"
    elif set(want.split(",")) & set(rules):
        result = "caught"
    elif verdict != "Nothing seen":
        result = "caught, other rule"
    else:
        result = "missed"
    counts[result] += 1
    detail = verdict or (text.strip().splitlines() or ["no output"])[-1][:120]
    cell = lambda s: s.replace("|", "\\|")
    rows.append(f"| {tech} #{num} | {cell(note)} | `{want}` | {cell(detail)} | {', '.join(rules) or '-'} | **{result}** |")

attacks = sum(1 for t in tests if t[2] not in ("-", "?"))
quiet = sum(1 for t in tests if t[2] == "-")
print(f"Attacks caught: **{counts['caught']} of {attacks}** (plus {counts['caught, other rule']} caught by another rule); "
      f"false alarms: **{counts['false alarm']} of {quiet}**; informational: {counts['info']}; errors: {counts['error']}.\n")
print("| Test | What it does | Wanted | Verdict | Rules | Result |")
print("|---|---|---|---|---|---|")
print("\n".join(rows))
