#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../../src/translation-layer-next
OUT=${OUT:-$(mktemp -d)}
cc -std=gnu11 -O2 -Wall -Wextra -Werror -fno-builtin -I"$SRC" -o "$OUT/bionic_misc_test" \
    "$HERE/bionic_misc_test.c" "$SRC/husk-tl-bionic-misc.c" -lm
"$OUT/bionic_misc_test"
