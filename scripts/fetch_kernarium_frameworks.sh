#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fetches the Kernarium Android runtime's frameworks out of the released Andarium IPA.
#
# The runtime builds only with its own dependency prefixes (Mesa, virglrenderer, GLib and
# libslirp prepared from source by dependencies/prepare.sh), and the release publishes no
# framework archive of its own -- only the IPA and the guest images. So the released device
# slice is what we take: the four frameworks the runtime links, read out of the IPA's zip
# central directory with HTTP range requests, which fetches ~190 MiB instead of the 1.2 GiB
# IPA.
#
# Device-only, as the release is: there is no Simulator slice in it, so a Simulator build of
# Husk cannot load this runtime. Nothing here is committed -- src/app/Frameworks/Kernarium is
# ignored by git and copied into the app by the project's "Copy Kernarium Runtime" phase,
# which does nothing when the directory is absent.
#
# Usage: scripts/fetch_kernarium_frameworks.sh [--tag andarium-1.2] [--dest DIR]
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TAG=andarium-1.2
DEST="$ROOT/src/app/Frameworks/Kernarium"
LISTING=

# What the runtime's executables of andarium-1.2 hash to. Range reads cannot be held to the IPA's own
# checksum, so each file is held to these; another tag has to bring its own.
SUMS="$ROOT/scripts/kernarium-frameworks.sha256"

while [ "$#" -gt 0 ]; do
	case "$1" in
	--tag) TAG=$2; shift 2 ;;
	--dest) DEST=$2; shift 2 ;;
	--print-entries) LISTING=1; shift ;;
	*) echo "usage: $0 [--tag TAG] [--dest DIR] [--print-entries]" >&2; exit 2 ;;
	esac
done

if [ -z "$LISTING" ] && (cd "$DEST" 2>/dev/null && shasum -a 256 -c "$SUMS" >/dev/null 2>&1); then
	echo "Kernarium frameworks already in $DEST"
	exit 0
fi

# The IPA's asset names carry a build number the tag does not, so take the one asset link the
# release lists rather than guessing it.
IPA_URL=$(curl -sL "https://api.github.com/repos/imxieyi/Kernarium/releases/tags/$TAG" |
	python3 -c 'import json,sys
release=json.load(sys.stdin)
for asset in release.get("assets", []):
    if asset["name"].endswith(".ipa"):
        print(asset["browser_download_url"]); break')
[ -n "$IPA_URL" ] || { echo "release $TAG lists no IPA" >&2; exit 1; }

mkdir -p "$DEST"
echo "fetching frameworks from $IPA_URL into $DEST"
IPA_URL=$IPA_URL DEST=$DEST LISTING=$LISTING python3 - <<'PY'
import io, os, struct, sys, urllib.request, zlib

url = os.environ["IPA_URL"]
dest = os.environ["DEST"]
wanted = ("KRuntime_Android_6_18_4K", "UmlArm64Aot", "MesaGallium", "MesaEGL", "KosmicKrisp")

def fetch(start, end):
    request = urllib.request.Request(url)
    request.add_header("Range", "bytes=%d-%d" % (start, end))
    with urllib.request.urlopen(request) as response:
        return response.read()

head = urllib.request.Request(url, method="HEAD")
with urllib.request.urlopen(head) as response:
    size = int(response.headers["Content-Length"])
tail = fetch(size - 131072, size - 1)
eocd = tail.rfind(b"PK\x05\x06")
cd_size, cd_offset = struct.unpack("<II", tail[eocd + 12:eocd + 20])
directory = fetch(cd_offset, cd_offset + cd_size - 1)

entries, offset = {}, 0
while directory[offset:offset + 4] == b"PK\x01\x02":
    fields = struct.unpack("<IHHHHHHIIIHHHHHII", directory[offset:offset + 46])
    name = directory[offset + 46:offset + 46 + fields[10]].decode()
    entries[name] = dict(method=fields[4], compressed=fields[8], size=fields[9], offset=fields[16],
                         mode=fields[15] >> 16)
    offset += 46 + fields[10] + fields[11] + fields[12]

if os.environ.get("LISTING"):
    for name in entries:
        print(name)
    sys.exit(0)

written = 0
for name, entry in entries.items():
    relative = name.split("Payload/Andarium.app/", 1)[-1]
    if not relative.startswith("Frameworks/") or name.endswith("/"):
        continue
    framework = relative.split("/")[1].removesuffix(".framework")
    if framework not in wanted:
        continue
    header = fetch(entry["offset"], entry["offset"] + 29)
    name_length, extra_length = struct.unpack("<HH", header[26:30])
    start = entry["offset"] + 30 + name_length + extra_length
    payload = fetch(start, start + entry["compressed"] - 1)
    raw = zlib.decompress(payload, -15) if entry["method"] == 8 else payload
    if len(raw) != entry["size"]:
        sys.exit("%s: %d bytes, expected %d" % (relative, len(raw), entry["size"]))
    path = os.path.join(dest, relative.removeprefix("Frameworks/"))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(raw)
    os.chmod(path, (entry["mode"] & 0o777) or 0o644)
    written += len(raw)
    print("  %-52s %9d bytes" % (relative, len(raw)))
print("fetched %d bytes" % written)
PY

[ -n "$LISTING" ] || (cd "$DEST" && shasum -a 256 -c "$SUMS") || {
	rm -rf "$DEST"
	echo "the fetched frameworks are not the ones Husk was made with" >&2
	exit 1
}
