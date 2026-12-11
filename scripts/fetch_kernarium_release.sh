#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Downloads one accepted Kernarium Android release and keeps the files a guest bundle needs.
#
# A `.kern` directory is exactly these four paths -- the kernel is carried by the runtime
# framework, not the bundle -- so the release's other 3 GiB (kernel symbols, the source of the
# kernel's config, Magisk) is dropped as it streams past. The archive itself is never written
# to disk: the tarball and the system disk together would be 2.2 GiB.
#
# guests/ is ignored by git: nothing here is redistributed by Husk's repository.
#
# Usage: scripts/fetch_kernarium_release.sh [--tag andarium-1.2] [--dest DIR]
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TAG=andarium-1.2
NAME=lineage24-mainline6.18-4k-20261201-los24-r33
DEST="$ROOT/guests/kernarium"

while [ "$#" -gt 0 ]; do
	case "$1" in
	--tag) TAG=$2; shift 2 ;;
	--release) NAME=$2; shift 2 ;;
	--dest) DEST=$2; shift 2 ;;
	*) echo "usage: $0 [--tag TAG] [--release NAME] [--dest DIR]" >&2; exit 2 ;;
	esac
done

ASSET=$(curl -sL "https://api.github.com/repos/imxieyi/Kernarium/releases/tags/$TAG" |
	python3 -c 'import json,sys
release=json.load(sys.stdin)
for asset in release.get("assets", []):
    if asset["name"].startswith("lineage24") and asset["name"].endswith(".tar.gz") and not asset["name"].endswith("-aot.tar.gz"):
        print(asset["browser_download_url"]); break')
[ -n "$ASSET" ] || { echo "release $TAG lists no system image" >&2; exit 1; }

mkdir -p "$DEST"
echo "fetching $NAME from $ASSET"
curl -sL "$ASSET" | tar -xzf - -C "$DEST" --strip-components=1 \
	"$NAME/release-manifest.json" \
	"$NAME/boot/kernel-command-line.txt" \
	"$NAME/guest/system.img" \
	"$NAME/guest/partition-layout.json"
du -sh "$DEST"
