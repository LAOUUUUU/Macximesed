# Simulated disguised files (harmless)

Samples for `scripts/eval/disguise.sh`: files that lie about what they are, the way stealer droppers do
(research/sharper-checks/RESEARCH.md), plus ordinary files that look close and must stay quiet. They are **only
read** by `macx check`, never opened. Even if opened they do nothing harmful: every command only prints a line,
and the one quarantine command points at a path that doesn't exist.

- `attacks/`: kept in git as they are.
- `controls/`: ordinary files (a real PDF, a JPEG, a bookmark, a Terminal theme, a script).
- `make-samples.sh` builds the rest into a scratch folder, because git can't hold them well: names with hidden
  characters, programs, compiled AppleScript, zip files, and the download tags (`com.apple.quarantine`,
  `kMDItemWhereFroms`) browsers write.

Every site and address is reserved for documentation (`.example`, 192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24).
