/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * An APK is a ZIP file, and this reads only as much of the format as an APK
 * uses: the central directory (ZIP64 included, which large games need),
 * stored entries, and deflated ones.
 *
 * The file is someone else's, so every offset and length is checked against
 * the file's size before it is used, with the arithmetic arranged so that the
 * check itself cannot overflow.
 *
 * The file is not mapped in one piece. An iOS app without the extended
 * virtual addressing entitlement may have no free range as long as a large
 * game's APK, so headers and deflated data are read, and only the central
 * directory (while it is parsed) and the stored entries in use are mapped.
 */
#include "husk-tl-internal.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define SIG_LOCAL       0x04034b50u
#define SIG_CENTRAL     0x02014b50u
#define SIG_END         0x06054b50u
#define SIG_END64       0x06064b50u
#define SIG_END64_LOC   0x07064b50u

/* An APK with more files than this is not an APK. */
#define MAX_ENTRIES     (1u << 20)

#define END_SIZE        22u
#define MAX_COMMENT     0xFFFFu
#define INFLATE_CHUNK   (256u << 10)

static void fail(char *err, size_t errlen, const char *fmt, ...)
{
    if (!err || errlen == 0) {
        return;
    }
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(err, errlen, fmt, ap);
    va_end(ap);
}

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rd32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16)
         | ((uint32_t)p[3] << 24);
}
static uint64_t rd64(const uint8_t *p) { return rd32(p) | ((uint64_t)rd32(p + 4) << 32); }

/* [off, off+len) lies inside the file. */
static bool in_file(const tl_zip *z, uint64_t off, uint64_t len)
{
    return off <= z->size && len <= z->size - off;
}

static bool read_at(const tl_zip *z, uint64_t off, void *out, size_t len)
{
    uint8_t *p = out;
    while (len > 0) {
        ssize_t n = pread(z->fd, p, len, (off_t)off);
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n <= 0) {
            return false;
        }
        p += n;
        off += (uint64_t)n;
        len -= (size_t)n;
    }
    return true;
}

typedef struct mapping {
    void          *base;
    size_t         len;
    const uint8_t *data;    /* the byte asked for; base is its page */
} mapping;

/* Map [off, off+len), which the caller has checked lies inside the file. */
static bool map_range(const tl_zip *z, uint64_t off, uint64_t len, mapping *m)
{
    size_t lead = (size_t)(off % (uint64_t)getpagesize());
    m->len = (size_t)len + lead;
    m->base = mmap(NULL, m->len, PROT_READ, MAP_PRIVATE, z->fd, (off_t)(off - lead));
    if (m->base == MAP_FAILED) {
        return false;
    }
    m->data = (const uint8_t *)m->base + lead;
    return true;
}

/* The end-of-central-directory record: the last thing in the file, followed
 * only by a comment of up to 64 KiB. Searched for from the end. */
static bool find_end(const tl_zip *z, uint64_t *at, uint8_t record[END_SIZE])
{
    if (z->size < END_SIZE) {
        return false;
    }
    size_t len = z->size > END_SIZE + MAX_COMMENT ? END_SIZE + MAX_COMMENT : (size_t)z->size;
    uint64_t start = z->size - len;
    uint8_t *tail = malloc(len);
    if (!tail || !read_at(z, start, tail, len)) {
        free(tail);
        return false;
    }
    bool found = false;
    for (size_t i = len - END_SIZE + 1; !found && i-- > 0;) {
        const uint8_t *p = tail + i;
        if (rd32(p) == SIG_END && i + END_SIZE + rd16(p + 20) <= len) {
            *at = start + i;
            memcpy(record, p, END_SIZE);
            found = true;
        }
    }
    free(tail);
    return found;
}

/* Sizes and offsets too large for 32 bits are 0xFFFFFFFF in the fixed record
 * and the real value is in the ZIP64 extra field, in a fixed order, present
 * only for the fields that overflowed. */
static bool apply_zip64_extra(const uint8_t *extra, uint16_t len, tl_zip_entry *e,
                              bool need_usize, bool need_csize, bool need_offset)
{
    uint16_t pos = 0;
    while ((uint32_t)pos + 4 <= len) {
        uint16_t id = rd16(extra + pos);
        uint16_t size = rd16(extra + pos + 2);
        if ((uint32_t)pos + 4 + size > len) {
            return false;
        }
        if (id == 0x0001) {
            const uint8_t *f = extra + pos + 4;
            uint16_t used = 0;
            if (need_usize) {
                if (used + 8 > size) return false;
                e->usize = rd64(f + used); used += 8;
            }
            if (need_csize) {
                if (used + 8 > size) return false;
                e->csize = rd64(f + used); used += 8;
            }
            if (need_offset) {
                if (used + 8 > size) return false;
                e->local_offset = rd64(f + used);
            }
            return true;
        }
        pos = (uint16_t)(pos + 4 + size);
    }
    return !(need_usize || need_csize || need_offset);
}

static bool read_directory(tl_zip *z, const uint8_t *cd, uint64_t cd_size, uint64_t count,
                           char *err, size_t errlen)
{
    uint64_t pos = 0;
    for (uint64_t i = 0; i < count; i++) {
        if (pos > cd_size || cd_size - pos < 46 || rd32(cd + pos) != SIG_CENTRAL) {
            fail(err, errlen, "damaged central directory at entry %llu",
                 (unsigned long long)i);
            return false;
        }
        const uint8_t *c = cd + pos;
        uint16_t name_len = rd16(c + 28);
        uint16_t extra_len = rd16(c + 30);
        uint16_t comment_len = rd16(c + 32);
        uint64_t record = 46ull + name_len + extra_len + comment_len;
        if (cd_size - pos < record) {
            fail(err, errlen, "central directory entry runs past its end");
            return false;
        }

        tl_zip_entry *en = &z->entries[z->count];
        en->flags = rd16(c + 8);
        en->method = rd16(c + 10);
        en->csize = rd32(c + 20);
        en->usize = rd32(c + 24);
        en->local_offset = rd32(c + 42);
        if (!apply_zip64_extra(c + 46 + name_len, extra_len, en,
                               en->usize == 0xFFFFFFFFu, en->csize == 0xFFFFFFFFu,
                               en->local_offset == 0xFFFFFFFFu)) {
            fail(err, errlen, "damaged ZIP64 field in entry %llu",
                 (unsigned long long)i);
            return false;
        }
        en->name = malloc((size_t)name_len + 1);
        if (!en->name) {
            fail(err, errlen, "out of memory");
            return false;
        }
        memcpy(en->name, c + 46, name_len);
        en->name[name_len] = '\0';
        /* A NUL inside a name would make it match something it is not. */
        if (strlen(en->name) != name_len) {
            free(en->name);
            en->name = NULL;
        } else {
            z->count++;
        }
        pos += record;
    }
    return true;
}

bool tl_zip_open(tl_zip *z, const char *path, char *err, size_t errlen)
{
    memset(z, 0, sizeof(*z));
    z->fd = -1;

    z->fd = open(path, O_RDONLY);
    if (z->fd < 0) {
        fail(err, errlen, "cannot open: %s", strerror(errno));
        return false;
    }
    struct stat st;
    if (fstat(z->fd, &st) != 0 || st.st_size <= 0) {
        fail(err, errlen, "empty or unreadable file");
        tl_zip_close(z);
        return false;
    }
    z->size = (uint64_t)st.st_size;

    uint64_t end;
    uint8_t e[END_SIZE];
    if (!find_end(z, &end, e)) {
        fail(err, errlen, "not a ZIP file (no end-of-directory record)");
        tl_zip_close(z);
        return false;
    }
    uint64_t count = rd16(e + 10);
    uint64_t cd_size = rd32(e + 12);
    uint64_t cd_off = rd32(e + 16);

    if (count == 0xFFFF || cd_size == 0xFFFFFFFFu || cd_off == 0xFFFFFFFFu) {
        uint8_t loc[20], rec[56];
        if (end < sizeof(loc) || !read_at(z, end - sizeof(loc), loc, sizeof(loc))
            || rd32(loc) != SIG_END64_LOC) {
            fail(err, errlen, "ZIP64 archive without a ZIP64 locator");
            tl_zip_close(z);
            return false;
        }
        uint64_t at = rd64(loc + 8);
        if (!in_file(z, at, sizeof(rec)) || !read_at(z, at, rec, sizeof(rec))
            || rd32(rec) != SIG_END64) {
            fail(err, errlen, "damaged ZIP64 end-of-directory record");
            tl_zip_close(z);
            return false;
        }
        count = rd64(rec + 32);
        cd_size = rd64(rec + 40);
        cd_off = rd64(rec + 48);
    }

    if (!in_file(z, cd_off, cd_size)) {
        fail(err, errlen, "central directory lies outside the file");
        tl_zip_close(z);
        return false;
    }
    if (count > MAX_ENTRIES || count > cd_size / 46) {
        fail(err, errlen, "implausible entry count (%llu)", (unsigned long long)count);
        tl_zip_close(z);
        return false;
    }

    z->entries = calloc(count ? count : 1, sizeof(*z->entries));
    if (!z->entries) {
        fail(err, errlen, "out of memory");
        tl_zip_close(z);
        return false;
    }
    if (count == 0) {
        return true;
    }

    mapping cd;
    if (!map_range(z, cd_off, cd_size, &cd)) {
        fail(err, errlen, "cannot map the central directory: %s", strerror(errno));
        tl_zip_close(z);
        return false;
    }
    bool ok = read_directory(z, cd.data, cd_size, count, err, errlen);
    munmap(cd.base, cd.len);
    if (!ok) {
        tl_zip_close(z);
    }
    return ok;
}

/* The stored entries mapped at the moment, in every open archive. */
typedef struct view {
    struct view        *next;
    const tl_zip_entry *entry;
    mapping             map;
    unsigned            refs;
} view;

static view *g_views;
static pthread_mutex_t g_views_lock = PTHREAD_MUTEX_INITIALIZER;

static const uint8_t *view_acquire(const tl_zip *z, const tl_zip_entry *e, uint64_t off)
{
    const uint8_t *data = NULL;
    pthread_mutex_lock(&g_views_lock);
    view *v = g_views;
    while (v && v->entry != e) {
        v = v->next;
    }
    if (v) {
        v->refs++;
        data = v->map.data;
    } else if ((v = calloc(1, sizeof(*v))) != NULL) {
        if (map_range(z, off, e->usize, &v->map)) {
            v->entry = e;
            v->refs = 1;
            v->next = g_views;
            g_views = v;
            data = v->map.data;
        } else {
            int saved = errno;
            free(v);
            errno = saved;
        }
    }
    pthread_mutex_unlock(&g_views_lock);
    return data;
}

static void view_drop(view **at)
{
    view *v = *at;
    *at = v->next;
    munmap(v->map.base, v->map.len);
    free(v);
}

void tl_zip_release(const uint8_t *data, bool owned)
{
    if (owned) {
        free((void *)data);
        return;
    }
    pthread_mutex_lock(&g_views_lock);
    for (view **at = &g_views; *at; at = &(*at)->next) {
        if ((*at)->map.data == data) {
            if (--(*at)->refs == 0) {
                view_drop(at);
            }
            break;
        }
    }
    pthread_mutex_unlock(&g_views_lock);
}

void tl_zip_close(tl_zip *z)
{
    if (z->entries) {
        pthread_mutex_lock(&g_views_lock);
        for (view **at = &g_views; *at;) {
            if ((*at)->entry >= z->entries && (*at)->entry < z->entries + z->count) {
                view_drop(at);
            } else {
                at = &(*at)->next;
            }
        }
        pthread_mutex_unlock(&g_views_lock);
        for (size_t i = 0; i < z->count; i++) {
            free(z->entries[i].name);
        }
        free(z->entries);
    }
    if (z->fd >= 0) {
        close(z->fd);
    }
    memset(z, 0, sizeof(*z));
    z->fd = -1;
}

const tl_zip_entry *tl_zip_find(const tl_zip *z, const char *name)
{
    for (size_t i = 0; i < z->count; i++) {
        if (strcmp(z->entries[i].name, name) == 0) {
            return &z->entries[i];
        }
    }
    return NULL;
}

/* The local header repeats the name and carries its own extra field, whose
 * length need not match the central directory's. */
bool tl_zip_data_offset(const tl_zip *z, const tl_zip_entry *e, uint64_t *off)
{
    uint8_t l[30];
    if (!in_file(z, e->local_offset, sizeof(l)) || !read_at(z, e->local_offset, l, sizeof(l))
        || rd32(l) != SIG_LOCAL) {
        return false;
    }
    *off = e->local_offset + sizeof(l) + rd16(l + 26) + rd16(l + 28);
    return true;
}

bool tl_zip_data(const tl_zip *z, const tl_zip_entry *e, size_t limit,
                 const uint8_t **out, size_t *out_len, bool *owned,
                 char *err, size_t errlen)
{
    *out = NULL;
    *out_len = 0;
    *owned = false;

    if (e->flags & 1) {
        fail(err, errlen, "%s is encrypted", e->name);
        return false;
    }
    if (e->usize > limit) {
        fail(err, errlen, "%s is too large (%llu bytes)", e->name,
             (unsigned long long)e->usize);
        return false;
    }
    uint64_t data_off;
    if (!tl_zip_data_offset(z, e, &data_off)) {
        fail(err, errlen, "%s: damaged local header", e->name);
        return false;
    }
    if (!in_file(z, data_off, e->csize)) {
        fail(err, errlen, "%s runs past the end of the file", e->name);
        return false;
    }

    if (e->method == 0) {
        if (e->csize != e->usize) {
            fail(err, errlen, "%s: stored entry with mismatched sizes", e->name);
            return false;
        }
        static const uint8_t empty[1];
        *out = e->usize ? view_acquire(z, e, data_off) : empty;
        if (!*out) {
            fail(err, errlen, "cannot map %s (%llu bytes): %s", e->name,
                 (unsigned long long)e->usize, strerror(errno));
            return false;
        }
        *out_len = (size_t)e->usize;
        return true;
    }
    if (e->method != 8) {
        fail(err, errlen, "%s uses compression method %u", e->name, e->method);
        return false;
    }

    size_t chunk = e->csize < INFLATE_CHUNK ? (size_t)e->csize : INFLATE_CHUNK;
    uint8_t *buf = malloc(e->usize ? (size_t)e->usize : 1);
    uint8_t *in = malloc(chunk ? chunk : 1);
    if (!buf || !in) {
        free(buf);
        free(in);
        fail(err, errlen, "out of memory inflating %s", e->name);
        return false;
    }
    z_stream zs;
    memset(&zs, 0, sizeof(zs));
    if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
        free(buf);
        free(in);
        fail(err, errlen, "inflate failed to start");
        return false;
    }
    /* zlib counts in uInt; drain in chunks so entries over 4 GiB would work
     * too, not that an APK should have one. */
    zs.next_out = buf;      /* an empty file deflates to two bytes, and zlib wants somewhere to put nothing */
    uint64_t in_left = e->csize, out_left = e->usize;
    uint8_t *dst = buf;
    int rc = Z_OK;
    while (rc == Z_OK) {
        if (zs.avail_in == 0 && in_left > 0) {
            uInt n = in_left > chunk ? (uInt)chunk : (uInt)in_left;
            if (!read_at(z, data_off + (e->csize - in_left), in, n)) {
                break;
            }
            zs.next_in = in;
            zs.avail_in = n;
            in_left -= n;
        }
        if (zs.avail_out == 0 && out_left > 0) {
            uInt n = out_left > 0x40000000u ? 0x40000000u : (uInt)out_left;
            zs.next_out = dst;
            zs.avail_out = n;
            dst += n;
            out_left -= n;
        }
        if (zs.avail_in == 0 && zs.avail_out == 0) {
            break;
        }
        /* Z_BUF_ERROR ends the loop too: out of input before the end marker,
         * or more output than the directory promised. Both are damage. */
        rc = inflate(&zs, Z_NO_FLUSH);
    }
    uint64_t produced = zs.total_out;
    inflateEnd(&zs);
    free(in);
    if (rc != Z_STREAM_END || produced != e->usize) {
        free(buf);
        fail(err, errlen, "%s did not inflate cleanly", e->name);
        return false;
    }
    *out = buf;
    *out_len = (size_t)e->usize;
    *owned = true;
    return true;
}

/* ------------------------------------------------------------------ extraction (web apps) */

static void mkdirs_for(char *path)
{
    for (char *p = path + 1; *p; p++) {
        if (*p == '/') { *p = 0; mkdir(path, 0755); *p = '/'; }
    }
}

int husk_tl_extract(const char *apk, const char *prefix, const char *out_dir)
{
    tl_zip z;
    char err[160];
    if (!tl_zip_open(&z, apk, err, sizeof(err))) return -1;
    size_t plen = strlen(prefix);
    int written = 0;
    for (size_t i = 0; i < z.count; i++) {
        const tl_zip_entry *e = &z.entries[i];
        if (strncmp(e->name, prefix, plen) || !e->name[plen]) continue;
        const char *rel = e->name + plen;
        if (strstr(rel, "..") || rel[strlen(rel) - 1] == '/') continue;
        char path[4096];
        snprintf(path, sizeof(path), "%s/%s", out_dir, rel);
        mkdirs_for(path);
        const uint8_t *data; size_t len; bool owned;
        if (!tl_zip_data(&z, e, (size_t)512 << 20, &data, &len, &owned, err, sizeof(err))) continue;
        FILE *f = fopen(path, "wb");
        if (f) { fwrite(data, 1, len, f); fclose(f); written++; }
        tl_zip_release(data, owned);
    }
    tl_zip_close(&z);
    return written;
}

int husk_tl_has_entry(const char *apk, const char *name)
{
    tl_zip z;
    char err[160];
    if (!tl_zip_open(&z, apk, err, sizeof(err))) return 0;
    int found = tl_zip_find(&z, name) != NULL;
    tl_zip_close(&z);
    return found;
}
