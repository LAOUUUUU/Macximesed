#!/bin/bash
# Atomic Red Team for the detonation chamber (research/detonation-chamber/PHASE2.md, step 4). Each test's command,
# with its default inputs filled in, its prerequisites and the atomics' own files it uses
# (scripts/eval/chamber-art-script.rb), becomes a script that runs with `macx chamber run --no-quarantine`, inside the
# throwaway VM. Nothing runs on this Mac itself: the VM has no network and sees only its bait home folder.
# Usage: scripts/eval/chamber-art.sh [macx] [out-dir] > report.md   (needs `macx chamber setup` done, ruby, python3)
# CHAMBER_ART_FOLLOW=1 adds --follow: what the tests download is fetched on this Mac (read only, like guard inspect).
# The report (scored against chamber-art-tests.txt) goes to stdout; each test's output is in OUT/results.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
MACX="${1:-$HOME/.local/bin/macx}"
OUT="${2:-$(mktemp -d)}"
COMMIT=a0e3f9bc69fed2fd711bd1f1aa87a40c33482fe6
mkdir -p "$OUT/scripts" "$OUT/results"
export MACX_NO_UPDATE_CHECK=1
FOLLOW=""
[ "${CHAMBER_ART_FOLLOW:-}" = 1 ] && FOLLOW=--follow

# The pinned atomics: read as data, never run here.
if [ ! -d "$OUT/atomics" ]; then
    curl -fsSL "https://github.com/redcanaryco/atomic-red-team/archive/$COMMIT.tar.gz" -o "$OUT/atomics.tar.gz" || exit 1
    mkdir -p "$OUT/atomics" && tar -xzf "$OUT/atomics.tar.gz" -C "$OUT/atomics" --strip-components 2 \
        "atomic-red-team-$COMMIT/atomics" || exit 1
fi

while read -r tech test want _ <&3; do
    case "$tech" in "" | \#*) continue ;; esac
    id="$tech-$test"
    ruby "$HERE/chamber-art-script.rb" "$OUT/atomics" "$tech" "$test" > "$OUT/scripts/$id.sh" 3<&- || {
        echo "Couldn't make the script for $id" > "$OUT/results/$id.txt"
        continue
    }
    echo "$id (want $want)" >&2
    # shellcheck disable=SC2086 # FOLLOW is empty or one word (macOS's bash 3.2 has no empty arrays under set -u)
    "$MACX" chamber run --no-quarantine --seconds 30 $FOLLOW "$OUT/scripts/$id.sh" > "$OUT/results/$id.txt" 2>&1 3<&- < /dev/null
done 3< "$HERE/chamber-art-tests.txt"

python3 -I "$HERE/chamber-art-report.py" "$OUT"
