#!/bin/sh
# Builds the command line download for macOS 11 and 12 (no app: it needs 13) and packs it as a .tar.gz with a .sha256.
# Needs Xcode 26: Xcode 27 can't target anything older than 12.
# Usage: scripts/release/make-cli-only.sh NAME.tar.gz [SIGN [KEYCHAIN]]
#   SIGN is a certificate hash for codesign (with the chamber's Virtualization entitlement); without it the build's
#   own ad-hoc signature stays. MACX_EXPECT_MINOS (default 11.0) is for trying this on a newer toolchain.
set -eu

OUT="$1"; SIGN="${2:-}"; KEYCHAIN="${3:-}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export COPYFILE_DISABLE=1

# The newest Xcode 26 installed, if there is one and no other was chosen.
if [ -z "${DEVELOPER_DIR:-}" ]; then
    XCODE=$(ls -d /Applications/Xcode_26*.app 2>/dev/null | sort -V | tail -1)
    if [ -n "$XCODE" ]; then export DEVELOPER_DIR="$XCODE/Contents/Developer"; fi
fi
xcrun swift --version

# No -warnings-as-errors: a universal build would apply it to the dependencies too, and Xcode 26 warns inside them.
# CI's test jobs hold Macximesed's own code to it. Using something newer than macOS 11 is an error either way.
build() {
    MACX_CLI_ONLY=1 xcrun swift build --package-path "$ROOT" --scratch-path "$ROOT/.build-cli" -c release \
        --arch arm64 --arch x86_64 -Xlinker -rpath -Xlinker @executable_path "$@"
}
build
cp "$(build --show-bin-path)/macx" "$WORK/macx"
lipo -archs "$WORK/macx"

WANT="${MACX_EXPECT_MINOS:-11.0}"
for arch in x86_64 arm64; do
    MIN=$(vtool -arch "$arch" -show-build "$WORK/macx" | awk '/minos|^ *version/ { print $2; exit }')
    # Apple silicon itself starts at 11.0.
    [ "$MIN" = "$WANT" ] || { echo "The $arch slice needs macOS $MIN, not $WANT."; exit 1; }
done

# macOS 11 has no Swift concurrency library of its own; ship Apple's back-deployed one if the program asks for it.
FILES="macx"
if otool -L "$WORK/macx" | grep -q '@rpath/libswift_Concurrency.dylib'; then
    LIB="$(dirname "$(xcrun -f swiftc)")/../lib/swift-5.5/macosx/libswift_Concurrency.dylib"
    cp "$LIB" "$WORK/libswift_Concurrency.dylib"
    FILES="macx libswift_Concurrency.dylib"
fi

if [ -n "$SIGN" ]; then
    codesign --force --sign "$SIGN" ${KEYCHAIN:+--keychain "$KEYCHAIN"} --identifier dev.macximesed.macx \
        --entitlements "$ROOT/scripts/macx.entitlements" "$WORK/macx"
    codesign --verify --strict "$WORK/macx"
fi

"$WORK/macx" --version
# shellcheck disable=SC2086 # FILES is one or two plain names.
tar -C "$WORK" -czf "$OUT" $FILES
(cd "$(dirname "$OUT")" && shasum -a 256 "$(basename "$OUT")" > "$(basename "$OUT").sha256")
echo "Made $OUT ($FILES)"
