/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * iconv, named semaphores, reads from stdin, getopt and the float forms of a few math functions.
 * iconv follows bionic's (libc/bionic/iconv.cpp): UTF-8/16/32, ASCII and wchar_t only, //IGNORE and //TRANSLIT.
 * bionic has no named semaphores, and an app's standard input is empty, so both answer as an Android device does.
 * Tested on a host by tests/translation-layer/run_bionic_misc.sh.
 */
#define _DARWIN_C_SOURCE
#define _GNU_SOURCE
#include "husk-tl-bionic.h"

#include <ctype.h>
#include <getopt.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Darwin's <math.h> hides these behind feature macros; libm exports them on both hosts. */
extern double lgamma_r(double, int *);
extern float lgammaf_r(float, int *);

enum { G_EINVAL = 22, G_E2BIG = 7, G_EBADF = 9, G_EILSEQ = 84, G_ENOSYS = 38 };

/* ------------------------------------------------------------------ iconv */

enum enc { ASCII, UTF8, U16LE, U16BE, U32LE, U32BE, BAD };
enum mode { STRICT, IGNORE, TRANSLIT };
typedef struct { enum enc from, to; enum mode mode; } conv;

/* "UTF-8", "utf_8" and "Utf8" are one name; "//..." ends it */
static enum enc encoding(const char *s)
{
    char n[12];
    size_t k = 0;
    for (; *s && !(s[0] == '/' && s[1] == '/'); s++) {
        if (!isalnum((unsigned char)*s)) continue;
        if (k + 1 >= sizeof(n)) return BAD;
        n[k++] = (char)tolower((unsigned char)*s);
    }
    n[k] = 0;
    static const struct { const char *n; enum enc e; } all[] = {
        { "utf8", UTF8 }, { "ascii", ASCII }, { "usascii", ASCII }, { "utf16le", U16LE }, { "utf16be", U16BE },
        { "utf32le", U32LE }, { "utf32be", U32BE }, { "wchart", U32LE },
    };
    for (size_t i = 0; i < sizeof(all) / sizeof(all[0]); i++) if (!strcmp(n, all[i].n)) return all[i].e;
    return BAD;
}

/* Bytes read; 0 for a bad sequence, with *len bytes to skip; -1 for one cut off at the end. */
static int decode(enum enc e, const uint8_t *p, size_t n, uint32_t *c, int *len)
{
    *len = 1;
    if (e == ASCII) { *c = p[0]; return p[0] < 0x80 ? 1 : 0; }
    if (e == UTF8) {
        int need = p[0] < 0x80 ? 1 : (p[0] >> 5) == 6 ? 2 : (p[0] >> 4) == 14 ? 3 : (p[0] >> 3) == 30 ? 4 : 0;
        if (!need) return 0;
        uint32_t v = need == 1 ? p[0] : p[0] & (0x7f >> need);
        for (int i = 1; i < need; i++) {
            if ((size_t)i >= n) return -1;
            if ((p[i] & 0xc0) != 0x80) return 0;
            v = (v << 6) | (p[i] & 0x3f);
        }
        static const uint32_t least[] = { 0, 0, 0x80, 0x800, 0x10000 };
        if (v < least[need] || v > 0x10ffff || (v >= 0xd800 && v < 0xe000)) return 0;
        *c = v;
        return *len = need;
    }
    if (e == U16LE || e == U16BE) {
        int hi = e == U16BE ? 0 : 1;
        if (n < 2) return -1;
        uint32_t a = (uint32_t)p[hi] << 8 | p[1 - hi];
        *len = 2;
        if (a < 0xd800 || a > 0xdfff) { *c = a; return 2; }
        if (a >= 0xdc00) return 0;
        if (n < 4) return -1;
        uint32_t b = (uint32_t)p[2 + hi] << 8 | p[3 - hi];
        if (b < 0xdc00 || b > 0xdfff) return 0;
        *c = 0x10000 + ((a - 0xd800) << 10) + (b - 0xdc00);
        return *len = 4;
    }
    if (n < 4) return -1;
    *len = 4;
    *c = e == U32BE ? (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]
                    : (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0];
    return *c <= 0x10ffff ? 4 : 0;
}

/* Bytes written to out, or 0 if the character does not exist in the encoding. */
static int encode(enum enc e, uint32_t c, uint8_t out[4])
{
    if (e == ASCII) { out[0] = (uint8_t)c; return c < 0x80 ? 1 : 0; }
    if (e == UTF8) {
        if (c < 0x80) { out[0] = (uint8_t)c; return 1; }
        int n = c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
        for (int i = n - 1; i > 0; i--, c >>= 6) out[i] = 0x80 | (c & 0x3f);
        out[0] = (uint8_t)((0xf00 >> n) | c);
        return n;
    }
    if (e == U16LE || e == U16BE) {
        uint32_t u[2] = { c, 0 };
        int units = 1;
        if (c >= 0x10000) { u[0] = 0xd800 | ((c - 0x10000) >> 10); u[1] = 0xdc00 | ((c - 0x10000) & 0x3ff); units = 2; }
        for (int i = 0; i < units; i++) {
            out[2 * i + (e == U16BE ? 0 : 1)] = (uint8_t)(u[i] >> 8);
            out[2 * i + (e == U16BE ? 1 : 0)] = (uint8_t)u[i];
        }
        return 2 * units;
    }
    for (int i = 0; i < 4; i++) out[e == U32LE ? i : 3 - i] = (uint8_t)(c >> (8 * i));
    return 4;
}

static void *b_iconv_open(const char *to, const char *from)
{
    const char *suffix = strstr(to, "//");
    conv c = { encoding(from), encoding(to), STRICT };
    if (suffix) c.mode = !strcmp(suffix, "//IGNORE") ? IGNORE : TRANSLIT;
    conv *h = NULL;
    if (c.from != BAD && c.to != BAD && !strstr(from, "//") &&
        (!suffix || !strcmp(suffix, "//IGNORE") || !strcmp(suffix, "//TRANSLIT")))
        h = malloc(sizeof(*h));
    if (!h) { tl_set_guest_errno(G_EINVAL); return (void *)-1; }
    *h = c;
    return h;
}

static size_t b_iconv(void *h, char **in, size_t *in_left, char **out, size_t *out_left)
{
    conv *c = h;
    if (h == (void *)-1) { tl_set_guest_errno(G_EBADF); return (size_t)-1; }
    if (!in || !*in) return 0;   /* no encoding here has a shift state */
    size_t replaced = 0;
    int skipped = 0;
    while (*in_left) {
        uint32_t ch = 0;
        int len, got = decode(c->from, (const uint8_t *)*in, *in_left, &ch, &len);
        if (got < 0) { tl_set_guest_errno(G_EINVAL); return (size_t)-1; }
        uint8_t b[4];
        int n = got ? encode(c->to, ch, b) : 0;
        if (!n) {
            if (c->mode == STRICT) { tl_set_guest_errno(G_EILSEQ); return (size_t)-1; }
            if (c->mode == TRANSLIT) { n = encode(c->to, '?', b); replaced++; }
            else skipped = 1;
        }
        if ((size_t)n > *out_left) { tl_set_guest_errno(G_E2BIG); return (size_t)-1; }
        memcpy(*out, b, (size_t)n);
        *out += n;
        *out_left -= (size_t)n;
        *in += len;
        *in_left -= (size_t)len;
    }
    if (skipped) { tl_set_guest_errno(G_EILSEQ); return (size_t)-1; }
    return replaced;
}

static int b_iconv_close(void *h)
{
    if (h == (void *)-1) { tl_set_guest_errno(G_EBADF); return -1; }
    free(h);
    return 0;
}

/* ------------------------------------------------- named semaphores, stdin */

static void *b_sem_open(void) { tl_set_guest_errno(G_ENOSYS); return NULL; /* SEM_FAILED */ }
static int b_sem_named(void) { tl_set_guest_errno(G_ENOSYS); return -1; }
static int b_eof(void) { return -1; }       /* EOF, and WEOF */
static char *b_gets(char *s) { (void)s; return NULL; }

/* ------------------------------------------------------------------- math */

static float b_j0f(float x) { return (float)j0(x); }
static float b_j1f(float x) { return (float)j1(x); }
static float b_jnf(int n, float x) { return (float)jn(n, x); }
static float b_y0f(float x) { return (float)y0(x); }
static float b_y1f(float x) { return (float)y1(x); }
static float b_ynf(int n, float x) { return (float)yn(n, x); }
static double b_significand(double x) { return scalbn(x, -ilogb(x)); }
static float b_significandf(float x) { return scalbnf(x, -ilogbf(x)); }
static double b_scalb(double x, double e) { return x * exp2(e); }
static float b_scalbf(float x, float e) { return x * exp2f(e); }

const tl_bionic_entry tl_tab_more[] = {
    TL_WRAP("iconv_open", b_iconv_open), TL_WRAP("iconv", b_iconv), TL_WRAP("iconv_close", b_iconv_close),
    TL_WRAP("sem_open", b_sem_open), TL_WRAP("sem_close", b_sem_named), TL_WRAP("sem_unlink", b_sem_named),
    TL_WRAP("getchar", b_eof), TL_WRAP("getchar_unlocked", b_eof), TL_WRAP("getwchar", b_eof),
    TL_WRAP("scanf", b_eof), TL_WRAP("vscanf", b_eof), TL_WRAP("gets", b_gets),
    TL_DIRECT(getopt), TL_DIRECT(getopt_long_only), TL_DATA("opterr", &opterr), TL_DATA("optopt", &optopt),
    TL_WRAP("j0f", b_j0f), TL_WRAP("j1f", b_j1f), TL_WRAP("jnf", b_jnf), TL_WRAP("y0f", b_y0f), TL_WRAP("y1f", b_y1f),
    TL_WRAP("ynf", b_ynf), TL_WRAP("gamma", lgamma), TL_WRAP("gammaf", lgammaf), TL_WRAP("gamma_r", lgamma_r),
    TL_WRAP("gammaf_r", lgammaf_r), TL_DATA("signgam", &signgam),
    TL_WRAP("significand", b_significand), TL_WRAP("significandf", b_significandf),
    TL_WRAP("scalb", b_scalb), TL_WRAP("scalbf", b_scalbf),
    TL_END
};
