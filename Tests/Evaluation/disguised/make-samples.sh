#!/bin/bash
# Builds the disguised-file samples into OUT (attacks/ and controls/), including what git can't hold: names with hidden
# characters, programs, compiled AppleScript, zip files and the download tags browsers write. Every sample is harmless:
# programs are copies of /usr/bin/true, scripts only print a line. Also writes a test bad-site list into OUT/home.
# Usage: Tests/Evaluation/disguised/make-samples.sh OUT
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:?usage: make-samples.sh OUT}"
mkdir -p "$OUT"
cp -R "$HERE/attacks" "$HERE/controls" "$OUT/"
chmod +x "$OUT/attacks/notes.txt"

# AppleScript, compiled with macOS's own osacompile as an attacker would.
SRC="$(mktemp -d)"
trap 'rm -rf "$SRC"' EXIT
printf 'display notification "macximesed test sample"\n' > "$SRC/plain.applescript"
osacompile -o "$OUT/attacks/cv.docx.scpt" "$SRC/plain.applescript"
osacompile -x -o "$OUT/attacks/Update.scpt" "$SRC/plain.applescript"
{
  printf -- '-- Document viewer\nreturn 1\n'
  for _ in $(seq 1 60); do printf '\n'; done
  printf 'do shell script "echo macximesed test sample"\n'
} > "$SRC/padded.applescript"
osacompile -o "$OUT/attacks/Viewer.scpt" "$SRC/padded.applescript"

/usr/bin/python3 -I - "$OUT" <<'PY'
import ctypes, os, plistlib, shutil, sys, zipfile
out = sys.argv[1]
libc = ctypes.CDLL(None)

def setxattr(path, name, value):
    if libc.setxattr(path.encode(), name.encode(), value, len(value), 0, 0) != 0:
        raise OSError(f"setxattr {name} failed on {path}")
A, C = os.path.join(out, "attacks"), os.path.join(out, "controls")

def app(folder, name):
    """A minimal app bundle whose program only prints a line."""
    root = os.path.join(folder, name, "Contents")
    os.makedirs(os.path.join(root, "MacOS"), exist_ok=True)
    plistlib.dump({"CFBundleIdentifier": "dev.macximesed.sample", "CFBundleExecutable": "Main"}, open(os.path.join(root, "Info.plist"), "wb"))
    exe = os.path.join(root, "MacOS", "Main")
    open(exe, "w").write("#!/bin/sh\necho macximesed test sample\n")
    os.chmod(exe, 0o755)

def program(path):
    shutil.copyfile("/usr/bin/true", path)
    os.chmod(path, 0o755)

def zipped(path):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("readme.txt", "macximesed test sample\n")

def jpeg(path):
    open(path, "wb").write(bytes([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10]) + b"JFIF\0" + bytes(32) + bytes([0xFF, 0xD9]))

def downloaded(path, links):
    """The tags a browser writes: quarantine and WhereFroms (download link, then page)."""
    setxattr(path, "com.apple.quarantine", b"0083;6afdebf1;Safari;00000000-0000-0000-0000-000000000000")
    setxattr(path, "com.apple.metadata:kMDItemWhereFroms", plistlib.dumps(links, fmt=plistlib.FMT_BINARY))

def script(path, text="#!/bin/sh\necho macximesed test sample\n"):
    open(path, "w").write(text)

# Attacks.
app(A, "invoice.pdf.app")
app(A, "photo‮gpj.app")                     # shows as "photoppa.jpg"
app(A, "Gооgle Chrome.app")            # Cyrillic o
program(os.path.join(A, "invoice․pdf"))      # look-alike dot
program(os.path.join(A, "statement.pdf"))
zipped(os.path.join(A, "photo.png"))
script(os.path.join(A, "setup.sh"))
downloaded(os.path.join(A, "setup.sh"), ["http://203.0.113.7/setup.sh"])
script(os.path.join(A, "invoice.command"))
downloaded(os.path.join(A, "invoice.command"), ["https://cdn.example/files/invoice.pdf"])
script(os.path.join(A, "install.sh"))
downloaded(os.path.join(A, "install.sh"), ["https://dl.bad.example/install.sh", "https://bad.example/get"])
script(os.path.join(A, "paste.sh"))
downloaded(os.path.join(A, "paste.sh"), ["https://pastebin.com/raw/AbCdEf12"])
setxattr(os.path.join(A, "Update.scpt"), "com.apple.quarantine", b"0083;6afdebf1;Safari;00000000-0000-0000-0000-000000000000")

# Controls.
app(C, "Notes 2.app")
jpeg(os.path.join(C, "photo.jpg"))
jpeg(os.path.join(C, "family \U0001F468‍\U0001F469‍\U0001F467.jpg"))
zipped(os.path.join(C, "photo.jpg.zip"))
zipped(os.path.join(C, "report.docx"))
script(os.path.join(C, "vendor.sh"))
downloaded(os.path.join(C, "vendor.sh"), ["https://dl.vendor.example/vendor.sh", "https://vendor.example/download"])

# A test bad-site list for the home folder the eval runs macx with (reserved names only).
support = os.path.join(out, "home", "Library", "Application Support", "Macximesed")
os.makedirs(support, exist_ok=True)
import json
json.dump({"schema": 1, "generated": "2026-12-01T00:00:00Z",
           "labels": [{"family": "test sample", "source": "make-samples.sh", "confidence": "curated"}],
           "domains": {"bad.example": 0}, "urls": {}, "ips": {}}, open(os.path.join(support, "indicators.json"), "w"))
PY
echo "Samples in $OUT"
