/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * The APK reader when address space is short: an archive with a 1.5 GiB stored
 * entry opens, and its small entries read, with every mapping of 64 MiB or
 * more refused. Also who shares a stored entry's mapping and when it goes.
 *
 *   run_zip_map.sh
 */
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <zlib.h>

static size_t g_limit = (size_t)64 << 20, g_mapped;
static int g_maps;

static void *test_mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off)
{
    if (len >= g_limit) {
        errno = ENOMEM;
        return MAP_FAILED;
    }
    void *p = mmap(addr, len, prot, flags, fd, off);
    if (p != MAP_FAILED) {
        g_mapped += len;
        g_maps++;
    }
    return p;
}
static int test_munmap(void *addr, size_t len)
{
    g_mapped -= len;
    g_maps--;
    return munmap(addr, len);
}
#define mmap test_mmap
#define munmap test_munmap
#include "../../src/translation-layer/husk-tl-zip.c"
#undef mmap
#undef munmap

#define BIG ((uint32_t)3 << 29)
#define TEXT_LEN 600000u

static int g_fd;
static uint64_t g_at, g_cd_len;
static uint8_t g_cd[1024];
static int g_count;

static void w16(uint8_t *p, unsigned v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void w32(uint8_t *p, uint32_t v) { w16(p, v & 0xFFFF); w16(p + 2, v >> 16); }

static void put(const void *p, size_t n)
{
    assert(pwrite(g_fd, p, n, (off_t)g_at) == (ssize_t)n);
    g_at += n;
}

/* data NULL leaves a hole. The local header gets an extra field the directory does not have. */
static void add(const char *name, int method, const void *data, uint32_t csize, uint32_t usize)
{
    uint8_t l[30] = { 0 }, *c = g_cd + g_cd_len;
    size_t nl = strlen(name);
    w32(c, SIG_CENTRAL); w16(c + 10, (unsigned)method); w32(c + 20, csize); w32(c + 24, usize);
    w16(c + 28, (unsigned)nl); w32(c + 42, (uint32_t)g_at);
    memcpy(c + 46, name, nl);
    g_cd_len += 46 + nl;
    g_count++;
    w32(l, SIG_LOCAL); w16(l + 8, (unsigned)method); w32(l + 18, csize); w32(l + 22, usize);
    w16(l + 26, (unsigned)nl); w16(l + 28, 5);
    put(l, sizeof(l)); put(name, nl); put("extra", 5);
    if (data) put(data, csize); else g_at += csize;
}

static void write_apk(const char *path, const uint8_t *text)
{
    g_fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    assert(g_fd >= 0);
    uLongf cap = compressBound(TEXT_LEN);
    uint8_t *packed = malloc(cap);
    z_stream zs = { 0 };
    assert(deflateInit2(&zs, 6, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) == Z_OK);
    zs.next_in = (Bytef *)text; zs.avail_in = TEXT_LEN; zs.next_out = packed; zs.avail_out = (uInt)cap;
    assert(deflate(&zs, Z_FINISH) == Z_STREAM_END);
    uint32_t packed_len = (uint32_t)zs.total_out;
    deflateEnd(&zs);
    assert(packed_len > INFLATE_CHUNK);

    add("first", 0, "one", 3, 3);
    add("assets/game.rpa", 0, NULL, BIG, BIG);
    add("stored", 0, text, TEXT_LEN, TEXT_LEN);
    add("deflated", 8, packed, packed_len, TEXT_LEN);
    add("empty", 0, "", 0, 0);
    add("empty-deflated", 8, "\3\0", 2, 0);
    free(packed);

    uint64_t cd_at = g_at;
    uint8_t end[22] = { 0 };
    put(g_cd, g_cd_len);
    w32(end, SIG_END); w16(end + 8, (unsigned)g_count); w16(end + 10, (unsigned)g_count);
    w32(end + 12, (uint32_t)g_cd_len); w32(end + 16, (uint32_t)cd_at); w16(end + 20, 7);
    put(end, sizeof(end)); put("comment", 7);
    close(g_fd);
}

static const uint8_t *get(const tl_zip *z, const char *name, size_t want, bool want_owned)
{
    const uint8_t *data; size_t len; bool owned; char err[160] = "";
    const tl_zip_entry *e = tl_zip_find(z, name);
    assert(e);
    if (!tl_zip_data(z, e, (size_t)2 << 30, &data, &len, &owned, err, sizeof(err))) {
        fprintf(stderr, "%s\n", err);
        return NULL;
    }
    assert(len == want && owned == want_owned);
    return data;
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    uint8_t *text = malloc(TEXT_LEN);
    uint32_t x = 1;
    for (size_t i = 0; i < TEXT_LEN; i++) { x = x * 1103515245u + 12345u; text[i] = (uint8_t)(x >> 24); }
    write_apk(argv[1], text);

    tl_zip z; char err[160] = "";
    if (!tl_zip_open(&z, argv[1], err, sizeof(err))) { fprintf(stderr, "open: %s\n", err); return 1; }
    assert(z.count == 6 && g_maps == 0);
    puts("ok   a 1.5 GiB archive opens and leaves nothing mapped");

    const uint8_t *d = get(&z, "deflated", TEXT_LEN, true);
    assert(d && !memcmp(d, text, TEXT_LEN) && g_maps == 0);
    tl_zip_release(d, true);
    puts("ok   a deflated entry longer than one chunk inflates");
    d = get(&z, "empty-deflated", 0, true);
    assert(d);
    tl_zip_release(d, true);
    puts("ok   an empty deflated entry reads as empty");

    const uint8_t *a = get(&z, "stored", TEXT_LEN, false), *b = get(&z, "stored", TEXT_LEN, false);
    assert(a && a == b && !memcmp(a, text, TEXT_LEN) && g_maps == 1);
    tl_zip_release(a, false);
    assert(g_maps == 1 && !memcmp(b, text, TEXT_LEN));
    tl_zip_release(b, false);
    assert(g_maps == 0 && g_mapped == 0);
    puts("ok   a stored entry is mapped once, until its last release");

    uint64_t off;
    uint8_t three[3];
    assert(tl_zip_data_offset(&z, tl_zip_find(&z, "first"), &off) && off == 30 + 5 + 5);
    assert(read_at(&z, off, three, 3) && !memcmp(three, "one", 3));
    puts("ok   an entry's place in the file counts the local header's own extra field");

    d = get(&z, "empty", 0, false);
    assert(d);
    tl_zip_release(d, false);
    assert(!get(&z, "assets/game.rpa", BIG, false) && g_maps == 0);
    puts("ok   an entry too large to map is refused on its own");
    g_limit = (size_t)2 << 30;
    d = get(&z, "assets/game.rpa", BIG, false);
    assert(d && d[0] == 0 && d[BIG - 1] == 0);

    tl_zip other;
    assert(tl_zip_open(&other, argv[1], err, sizeof(err)));
    const uint8_t *o = get(&other, "first", 3, false);
    assert(o && get(&z, "first", 3, false) && g_maps == 3);
    tl_zip_close(&z);
    assert(g_maps == 1 && !memcmp(o, "one", 3));
    tl_zip_close(&other);
    assert(g_maps == 0 && g_mapped == 0);
    tl_zip_release(o, false);
    puts("ok   closing an archive unmaps its entries and no other's");
    free(text);
    return 0;
}
