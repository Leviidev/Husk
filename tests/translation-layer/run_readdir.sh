#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
clang -O1 -ffunction-sections -fdata-sections -I"$ROOT/src/translation-layer-next" -I"$ROOT/src/translation-layer" \
  "$ROOT/tests/translation-layer/readdir_test.c" "$ROOT/src/translation-layer-next/husk-tl-bionic.c" \
  "$ROOT/src/translation-layer/husk-tl-zip.c" -lz -Wl,-dead_strip -Wl,-undefined,dynamic_lookup -o "$OUT/readdir_test"
mkdir -p "$OUT/assets/sub"
touch "$OUT/assets/file" "$OUT/assets/sub/item"
(cd "$OUT" && zip -q base.apk assets/file assets/sub/item)
"$OUT/readdir_test" "$OUT/assets" "jar:file://$OUT/base.apk!/assets"
