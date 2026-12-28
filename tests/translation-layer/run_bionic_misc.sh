#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../../src/translation-layer-next
OUT=${OUT:-$(mktemp -d)}
cc -std=gnu11 -O2 -Wall -Wextra -Werror -fno-builtin -I"$SRC" -o "$OUT/bionic_misc_test" \
    "$HERE/bionic_misc_test.c" "$SRC/husk-tl-bionic-misc.c" "$SRC/husk-tl-bionic-alias.c" -lm
"$OUT/bionic_misc_test"
cc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$SRC" -o "$OUT/bionic_sync_test" \
    "$HERE/bionic_sync_test.c" "$SRC/husk-tl-bionic-sync.c" -lpthread
"$OUT/bionic_sync_test"
cc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$SRC" -o "$OUT/bionic_c11_test" \
    "$HERE/bionic_c11_test.c" "$SRC/husk-tl-bionic-c11.c" -lpthread
"$OUT/bionic_c11_test"
cc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$SRC" -o "$OUT/bionic_more_test" \
    "$HERE/bionic_more_test.c" "$SRC/husk-tl-bionic-more.c" -lm
"$OUT/bionic_more_test"
