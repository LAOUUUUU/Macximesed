#!/usr/bin/env python3
"""Builds feed/indicators-v1.json, the bad-site list macx checks offline (domains, exact links, IP addresses).

Sources, all allowed in a public repo and a free app (research/sharper-checks/RESEARCH.md has the licence checks):
  1. data/indicators/curated.tsv, by hand: value <TAB> type (domain|url|ip) <TAB> family <TAB> link to the public report.
     Confidence "curated" (macx: critical).
  2. TweetFeed (CC0-1.0, github.com/0xDanielLopez/TweetFeed): the last 6 months, only domain/url/ip rows tagged as
     malware, C2, stealer, ClickFix or a macOS family. Confidence "community" (macx: medium, never decides alone).
  3. abuse.ch Feodo Tracker (CC0): botnet C2 addresses. Confidence "tracker" (macx: high). (abuse.ch's SSL Blacklist IP
     list, also CC0, was retired on 2025-01-03.)
  4. abuse.ch URLhaus (links added in the last 30 days) and ThreatFox (the last 6 months, confidence 75 or more):
     macOS entries only. Confidence "tracker". Needs an abuse.ch Auth-Key in ABUSECH_KEY; without one they're left out.

abuse.ch consented (2026-12-04) to 4 on these conditions: the file says their data is theirs, non-commercial and not MIT
(NOTICE, DATA-LICENSE.md); one export download per release (channel.yml only runs this for a release); and lookups
inside Macximesed only, not a general-purpose feed. Don't widen any of that without asking them.

Left out so the list can't cause false alarms:
  - any domain that is, or is under, a popular or well-known site (MISP warninglists, CC0: Tranco top 10k, Google,
    Microsoft, Apple, GitHub, common false positives, URL shorteners; plus data/indicators/never.txt), unless it's
    someone's own subdomain on a shared platform (data/indicators/shared-hosts.txt), which is never listed whole;
  - the bare root of a popular site as a link; private, reserved and documentation-only addresses, and public DNS servers.
Names, links and addresses are written in the same normal form macx looks them up in (IndicatorFeed.swift).
The workflow puts this file's SHA-256 into the signed channel, so the list can't be changed on its own.
"""
import argparse, csv, datetime, io, ipaddress, json, os, re, sys, urllib.parse, urllib.request, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TWEETFEED = "https://raw.githubusercontent.com/0xDanielLopez/TweetFeed/master/year.csv"
FEODO = "https://feodotracker.abuse.ch/downloads/ipblocklist_recommended.json"
MISP = "https://raw.githubusercontent.com/MISP/misp-warninglists/main/lists/{}/list.json"
MISP_LISTS = ["tranco10k", "google", "microsoft", "apple-domains", "github", "common-ioc-false-positive", "url-shortener",
              "public-dns-hostname", "public-dns-v4", "public-dns-v6"]
# TweetFeed tags this list takes (lower-case, without #). macOS families also count when they're part of a tag.
TAGS = {"malware", "c2", "infostealer", "stealer", "clickfix"}
MAC_FAMILIES = ["amos", "atomic", "macsync", "odyssey", "shub", "banshee", "poseidon", "pamstealer", "cuckoo", "macstealer", "macos"]
# Dynamic-DNS providers: every subdomain is someone else's, like the platforms in shared-hosts.txt.
MISP_SHARED = ["dynamic-dns"]
MAX_ENTRIES = 50000
# The Auth-Key is part of the address, so an address is never printed.
URLHAUS = "https://urlhaus-api.abuse.ch/v2/files/exports/{}/recent.csv"
THREATFOX = "https://threatfox-api.abuse.ch/v2/files/exports/{}/full.csv.zip"
KEY = os.environ.get("ABUSECH_KEY", "")
NOTICE = ("Entries whose source is abuse.ch URLhaus or abuse.ch ThreatFox are abuse.ch data (https://abuse.ch), for "
          "non-commercial use only, subject to the abuse.ch Terms of Use (https://abuse.ch/terms-of-use/). They are not "
          "covered by Macximesed's MIT licence. Published for lookups inside Macximesed, not as a general-purpose feed.")
# What marks an abuse.ch entry as macOS malware, compared without spaces, hyphens or underscores.
MAC_WORDS = {"amos", "atomic", "atomicstealer", "macsync", "macsyncstealer", "odyssey", "odysseystealer", "shub",
             "shubstealer", "banshee", "poseidon", "poseidonstealer", "pamstealer", "cuckoo", "cuckoostealer",
             "macstealer", "macos", "osx", "macho", "applescript", "osascript"}
THREATFOX_CONFIDENCE = 75

p = argparse.ArgumentParser()
p.add_argument("out")
p.add_argument("--curated", default=os.path.join(ROOT, "data/indicators/curated.tsv"))
p.add_argument("--shared-hosts", default=os.path.join(ROOT, "data/indicators/shared-hosts.txt"))
p.add_argument("--never", default=os.path.join(ROOT, "data/indicators/never.txt"))
p.add_argument("--tweetfeed", default=TWEETFEED, help="file or https URL")
p.add_argument("--feodo", default=FEODO, help="file or https URL")
p.add_argument("--urlhaus", help="file or https URL of URLhaus recent.csv")
p.add_argument("--threatfox", help="file or https URL of ThreatFox full.csv or full.csv.zip")
p.add_argument("--misp-dir", help="folder with <list>/list.json (instead of downloading them)")
p.add_argument("--offline", action="store_true", help="read only local files; a source given as a URL is skipped")
p.add_argument("--today", help="YYYY-MM-DD, for tests")
p.add_argument("--allow-documentation-addresses", action="store_true", help="for tests: keep RFC 5737 addresses")
a = p.parse_args()
if KEY and not a.offline:
    a.urlhaus, a.threatfox = a.urlhaus or URLHAUS.format(KEY), a.threatfox or THREATFOX.format(KEY)
elif not a.offline and not (a.urlhaus or a.threatfox):
    print("ABUSECH_KEY isn't set: URLhaus and ThreatFox left out", file=sys.stderr)
today = datetime.datetime.strptime(a.today, "%Y-%m-%d") if a.today else datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)

def fetch(src, label, required=False):
    """Bytes of a local file or an https download; None when it can't be had (one source failing doesn't stop the list)."""
    if src.startswith("https://"):
        if a.offline:
            return None
        try:
            req = urllib.request.Request(src, headers={"User-Agent": "macximesed-feed"})
            return urllib.request.urlopen(req, timeout=90).read()
        except Exception as e:
            e = str(e).replace(KEY, "<key>") if KEY else e
            if required:
                sys.exit(f"{label}: couldn't download ({e}). Not building a list without it: it keeps popular sites out.")
            print(f"{label}: couldn't download ({e}), left out", file=sys.stderr)
            return None
    try:
        return open(src, "rb").read()
    except OSError as e:
        print(f"{label}: couldn't read ({e}), left out", file=sys.stderr)
        return None

# --- Normal forms (the same as IndicatorFeed.swift) ---

def refang(v):
    v = v.strip().replace("[.]", ".").replace("(.)", ".").replace("[:]", ":")
    return re.sub(r"^hxxp", "http", v, flags=re.IGNORECASE)

# Spaces, control and non-ASCII characters %-encoded (upper-case hex), as IndicatorFeed.encoded does.
KEEP = "".join(chr(c) for c in range(0x21, 0x7F))

def encoded(s):
    return urllib.parse.quote(s, safe=KEEP)

def norm_host(h):
    h = h.strip().lower().rstrip(".")
    return h if h and "/" not in h and " " not in h else None

def norm_ip(s):
    try:
        ip = ipaddress.ip_address(s.strip().strip("[]"))
    except ValueError:
        return None
    if ip.version == 6 and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    return str(ip)

def norm_url(s):
    try:
        u = urllib.parse.urlsplit(encoded(s.strip()))
        host = u.hostname
        port = u.port
    except ValueError:
        return None
    if not u.scheme or not host:
        return None
    scheme = u.scheme.lower()
    host = norm_host(host)
    if host is None:
        return None
    if ":" in host:
        host = f"[{host}]"
    if (scheme == "http" and port == 80) or (scheme == "https" and port == 443):
        port = None
    return f"{scheme}://{host}{f':{port}' if port else ''}{u.path or '/'}{'?' + u.query if u.query else ''}"

# --- What must never be listed ---

def names(path, label):
    out = set()
    for line in (fetch(path, label) or b"").decode().splitlines():
        line = line.split("#", 1)[0].strip()
        if line and (h := norm_host(line)):
            out.add(h)
    return out

shared = names(a.shared_hosts, "shared hosts")
protected, protected_ips = names(a.never, "never list"), set()
for name in MISP_SHARED:
    src = os.path.join(a.misp_dir, name, "list.json") if a.misp_dir else MISP.format(name)
    raw = None if a.misp_dir and not os.path.exists(src) else fetch(src, f"MISP {name}", required=True)
    for v in json.loads(raw).get("list", []) if raw else []:
        if (h := norm_host(v.lstrip("*."))) is not None:
            shared.add(h)
for name in MISP_LISTS:
    src = os.path.join(a.misp_dir, name, "list.json") if a.misp_dir else MISP.format(name)
    if a.misp_dir and not os.path.exists(src):
        continue
    raw = fetch(src, f"MISP {name}", required=True)
    if raw is None:
        continue
    for v in json.loads(raw).get("list", []):
        if (ip := norm_ip(v)) is not None:
            protected_ips.add(ip)
        elif (h := norm_host(v.lstrip("*."))) is not None and "/" not in v:
            protected.add(h)

dropped = {}
def drop(why):
    dropped[why] = dropped.get(why, 0) + 1

def domain_ok(d):
    """False for a shared platform itself, or a name that is (or is under) a protected site, unless the nearest such
    parent is a shared platform where every subdomain belongs to someone else."""
    if d in shared:
        return False
    parts = d.split(".")
    if parts[0] in ("www", "api", "cdn", "static", "status", "support", "help", "docs") and ".".join(parts[1:]) in shared:
        return False  # the platform's own hosts, not a customer's site
    for i in range(len(parts) - 1):
        name = ".".join(parts[i:])
        if i > 0 and name in shared:
            return True
        if name in protected:
            return False
    return True

def ip_ok(ip):
    addr = ipaddress.ip_address(ip)
    if ip in protected_ips:
        return False
    documentation = str(addr).startswith(("192.0.2.", "198.51.100.", "203.0.113."))
    return addr.is_global or (a.allow_documentation_addresses and documentation)

# --- Collect ---

labels, label_index = [], {}
RANK = {"community": 1, "tracker": 2, "curated": 3}
domains, urls, ips = {}, {}, {}
counts = {}

def label(family, source, confidence):
    key = (family, source, confidence)
    if key not in label_index:
        label_index[key] = len(labels)
        labels.append({"family": family, "source": source, "confidence": confidence})
    return label_index[key]

def keep(table, key, lab):
    """The stronger listing wins when two sources name the same entry."""
    if key not in table or RANK[labels[lab]["confidence"]] > RANK[labels[table[key]]["confidence"]]:
        table[key] = lab

def add(kind, value, lab, origin):
    value = refang(value)
    if kind == "domain":
        d = norm_host(value)
        if d is None or not domain_ok(d):
            return drop("popular or shared site")
        keep(domains, d, lab)
    elif kind == "url":
        u = norm_url(value)
        if u is None:
            return drop("unreadable link")
        host = urllib.parse.urlsplit(u).hostname
        root = urllib.parse.urlsplit(u).path in ("", "/") and not urllib.parse.urlsplit(u).query
        if root and not domain_ok(host):
            return drop("popular or shared site")
        keep(urls, u, lab)
    elif kind == "ip":
        ip = norm_ip(value)
        if ip is None or not ip_ok(ip):
            return drop("private or well-known address")
        keep(ips, ip, lab)
    else:
        return drop("unknown type")
    counts[origin] = counts.get(origin, 0) + 1

# 1. Curated by hand.
for n, line in enumerate((fetch(a.curated, "curated") or b"").decode().splitlines(), 1):
    if not line.strip() or line.startswith("#"):
        continue
    parts = line.split("\t")
    if len(parts) != 4 or parts[1] not in ("domain", "url", "ip") or not parts[3].startswith("https://"):
        sys.exit(f"{a.curated}:{n}: expected value<TAB>domain|url|ip<TAB>family<TAB>https link to the report")
    add(parts[1], parts[0], label(parts[2], parts[3], "curated"), "curated")

# 2. TweetFeed (CC0), last 6 months.
since = today - datetime.timedelta(days=183)
raw = fetch(a.tweetfeed, "TweetFeed")
for row in csv.reader(io.StringIO((raw or b"").decode("utf-8", "replace"))):
    if len(row) < 5 or row[2] not in ("domain", "url", "ip"):
        continue
    try:
        when = datetime.datetime.strptime(row[0][:19], "%Y-%m-%d %H:%M:%S")
    except ValueError:
        continue
    if when < since:
        continue
    tags = [t.lstrip("#").lower() for t in row[4].split()]
    mac = next((t for t in tags if any(f in t for f in MAC_FAMILIES)), None)
    hit = mac or next((t for t in tags if t in TAGS), None)
    if hit is None:
        continue
    add(row[2], row[3], label(hit, "TweetFeed", "community"), "TweetFeed")

# 3. Feodo Tracker (CC0).
raw = fetch(a.feodo, "Feodo Tracker")
if raw:
    for e in json.loads(raw):
        if isinstance(e, dict) and e.get("ip_address"):
            add("ip", e["ip_address"], label(e.get("malware") or "botnet C2", "abuse.ch Feodo Tracker", "tracker"), "Feodo Tracker")

# 4. abuse.ch URLhaus and ThreatFox, macOS entries only.
def mac_word(values):
    """The first of these values that names macOS malware, as written; None when none does."""
    return next((v.strip() for v in values if re.sub(r"[ _-]", "", v.strip().lower()) in MAC_WORDS), None)

def export_rows(src, name, needed):
    """The rows of an abuse.ch CSV export as dicts. Its column names are in a comment line; if they aren't there any
    more, say so loudly rather than list nothing without a word."""
    if not src:
        return []
    raw = fetch(src, f"abuse.ch {name}")
    if raw is None:
        if not a.offline:
            print(f"::warning::abuse.ch {name} wasn't downloaded, so nothing from it is listed")
        return []
    try:
        if raw.startswith(b"PK"):
            z = zipfile.ZipFile(io.BytesIO(raw))
            member = next(i for i in z.infolist() if i.filename.endswith(".csv") and i.file_size < 200_000_000)
            raw = z.read(member)
    except (zipfile.BadZipFile, StopIteration):
        raw = b""
    columns, data = None, []
    for line in raw.decode("utf-8", "replace").splitlines():
        if line.startswith("#"):
            fields = next(csv.reader([line.lstrip("# ")], skipinitialspace=True), [])
            if needed <= set(fields):
                columns = fields
        elif line.strip():
            data.append(line)
    rows = [dict(zip(columns, r)) for r in csv.reader(data, skipinitialspace=True) if len(r) == len(columns)] if columns else []
    if not rows:
        print(f"::warning::abuse.ch {name}: the export doesn't look as expected, so nothing from it is listed")
    return rows

for row in export_rows(a.threatfox, "ThreatFox", {"ioc_value", "ioc_type", "fk_malware", "confidence_level", "tags"}):
    family, malware = row.get("malware_printable", ""), row["fk_malware"]
    mac = mac_word(row["tags"].split(",") + row.get("malware_alias", "").split(",") + [family])
    if not (malware.startswith("osx.") or mac):
        continue
    if not row["confidence_level"].isdigit() or int(row["confidence_level"]) < THREATFOX_CONFIDENCE:
        continue
    kind, value = row["ioc_type"], row["ioc_value"]
    if kind == "ip:port":
        kind, value = "ip", value.rsplit(":", 1)[0]
    if kind not in ("domain", "url", "ip"):
        continue
    if family in ("", "None", "Unknown malware"):
        family = mac or malware
    add(kind, value, label(family, "abuse.ch ThreatFox", "tracker"), "ThreatFox")

for row in export_rows(a.urlhaus, "URLhaus", {"url", "tags"}):
    mac = mac_word(row["tags"].split(","))
    installer = urllib.parse.urlsplit(row["url"]).path.lower().endswith((".dmg", ".pkg")) if "://" in row["url"] else False
    if mac or installer:
        add("url", row["url"], label(mac or "macOS malware", "abuse.ch URLhaus", "tracker"), "URLhaus")

total = len(domains) + len(urls) + len(ips)
if total > MAX_ENTRIES:
    sys.exit(f"{total} entries is over the {MAX_ENTRIES} cap: the root watch keeps the list in memory. Tighten the filters.")

out = {
    "schema": 1,
    "generated": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "sources": [
        {"name": "curated", "licence": "facts from the linked public reports", "url": "https://github.com/LAOUUUUU/Macximesed/blob/main/data/indicators/curated.tsv"},
        {"name": "TweetFeed", "licence": "CC0-1.0", "url": "https://github.com/0xDanielLopez/TweetFeed"},
        {"name": "abuse.ch Feodo Tracker", "licence": "CC0", "url": "https://feodotracker.abuse.ch/"},
        {"name": "MISP warninglists (used to leave entries out)", "licence": "CC0-1.0", "url": "https://github.com/MISP/misp-warninglists"},
    ],
    "labels": labels,
    "domains": dict(sorted(domains.items())),
    "urls": dict(sorted(urls.items())),
    "ips": dict(sorted(ips.items())),
}
used = {labels[i]["source"] for table in (domains, urls, ips) for i in table.values()}
for name, home in (("abuse.ch URLhaus", "https://urlhaus.abuse.ch/"), ("abuse.ch ThreatFox", "https://threatfox.abuse.ch/")):
    if name in used:
        out["sources"].append({"name": name, "licence": "abuse.ch Terms of Use: non-commercial, not MIT", "url": home})
        out["notice"] = NOTICE
os.makedirs(os.path.dirname(a.out) or ".", exist_ok=True)
with open(a.out, "w") as f:
    json.dump(out, f, sort_keys=True, separators=(",", ":"))
kept = ", ".join(f"{k} {v}" for k, v in counts.items()) or "nothing"
left = ", ".join(f"{k} {v}" for k, v in sorted(dropped.items())) or "nothing"
print(f"{total} entries ({len(domains)} domains, {len(urls)} links, {len(ips)} addresses) -> {a.out}")
print(f"kept: {kept}; left out: {left}")
