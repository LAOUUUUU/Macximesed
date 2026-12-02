#!/bin/sh
# Runs `swift ARGS...` with what a Mac that has only the Command Line Tools needs:
# - an SDK that can build the app: from the macOS 27.2 SDK on, SwiftUI's @State is a macro whose plugin the
#   Command Line Tools don't ship, so if a tiny @State view doesn't compile with the active SDK, the newest
#   installed SDK where it does is used (SDKROOT). A SDKROOT you set yourself is left alone.
# - for `swift test`, the Swift Testing macro plugin folder, which SwiftPM doesn't add on the Command Line Tools.
# With Xcode selected, nothing changes.
# Usage: scripts/swift.sh build|test|run ... (same arguments as swift)
set -eu

DEV="$(xcode-select -p 2>/dev/null || true)"
EXTRA=""
case "$DEV" in
*CommandLineTools*)
    if [ -z "${SDKROOT:-}" ]; then
        PROBE="$(mktemp -d)"
        printf 'import SwiftUI\nstruct V: View { @State var n = 0\n var body: some View { Text("\\(n)") } }\n' >"$PROBE/v.swift"
        if ! xcrun swiftc -typecheck "$PROBE/v.swift" >/dev/null 2>&1; then
            # Newest version first (sort -V on the whole path); the unversioned names are links to one of these.
            for sdk in $(ls -d "$DEV"/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -V -r); do
                [ -L "$sdk" ] && continue
                if SDKROOT="$sdk" xcrun swiftc -typecheck "$PROBE/v.swift" >/dev/null 2>&1; then
                    export SDKROOT="$sdk"
                    echo "swift.sh: the active SDK can't build SwiftUI's @State with the Command Line Tools; using $(basename "$sdk")" >&2
                    break
                fi
            done
        fi
        # Removed here: exec below replaces this shell, so a trap on EXIT would never run.
        rm -rf "$PROBE"
    fi
    if [ "${1:-}" = "test" ] && [ -d "$DEV/usr/lib/swift/host/plugins/testing" ]; then
        EXTRA="-Xswiftc -plugin-path -Xswiftc $DEV/usr/lib/swift/host/plugins/testing"
    fi
    ;;
esac

if [ -n "$EXTRA" ]; then
    cmd="${1:-}"
    shift
    # shellcheck disable=SC2086 # EXTRA is four words on purpose.
    exec swift "$cmd" $EXTRA "$@"
fi
exec swift "$@"
