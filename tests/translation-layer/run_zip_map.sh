#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# The APK reader never needs one mapping as large as the APK. Runs on macOS and Linux; the 1.5 GiB archive it writes is sparse.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$(mktemp -d)}
mkdir -p "$OUT"
trap 'rm -f "$OUT/zip_map.apk"' EXIT
cc -std=gnu11 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
    -I"$HERE/../../src/translation-layer" -o "$OUT/zip_map_test" "$HERE/zip_map_test.c" -lz -lpthread
"$OUT/zip_map_test" "$OUT/zip_map.apk"
