/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "husk-tl-bionic.h"
#include <stdio.h>
#include <string.h>

static int err;
void tl_set_guest_errno(int e) { err = e; }
static void *find(const char *n)
{
    for (const tl_bionic_entry *e = tl_tab_more; e->name; e++) if (!strcmp(e->name, n)) return e->addr;
    return NULL;
}
static void *(*op)(const char *, const char *);
static size_t (*cv)(void *, char **, size_t *, char **, size_t *);

static size_t run(const char *to, const char *from, const char *in, size_t n, char *out, size_t cap, size_t *made)
{
    void *h = op(to, from);
    char *i = (char *)in, *o = out;
    size_t left = n, room = cap, r = cv(h, &i, &left, &o, &room);
    *made = cap - room;
    return r;
}

int main(void)
{
    int failures = 0;
#define CHECK(c) do { int ok_ = (c); printf("%s %s\n", ok_ ? "ok  " : "FAIL", #c); failures += !ok_; } while (0)
    *(void **)&op = find("iconv_open");
    *(void **)&cv = find("iconv");
    char a[32], b[32];
    size_t n, m;
    const char *text = "a\xc3\xbc\xe2\x82\xac\xf0\x9f\x8e\xae";   /* one of each UTF-8 length */
    CHECK(run("UTF-16LE", "utf8", text, 10, a, sizeof(a), &n) == 0 && n == 10);
    CHECK(run("UTF_8", "UTF-16LE", a, n, b, sizeof(b), &m) == 0 && m == 10 && !memcmp(b, text, 10));
    CHECK(run("UTF-32BE", "UTF-8", text, 10, a, sizeof(a), &n) == 0 && n == 16);
    CHECK(run("UTF-8", "UTF-32BE", a, n, b, sizeof(b), &m) == 0 && m == 10 && !memcmp(b, text, 10));
    CHECK(run("ASCII", "UTF-8", text, 10, a, sizeof(a), &n) == (size_t)-1 && err == 84 && n == 1);
    CHECK(run("ASCII//TRANSLIT", "UTF-8", text, 10, a, sizeof(a), &n) == 3 && n == 4 && !memcmp(a, "a???", 4));
    CHECK(run("ASCII//IGNORE", "UTF-8", text, 10, a, sizeof(a), &n) == (size_t)-1 && n == 1);
    CHECK(run("UTF-8", "UTF-8", "\xc3", 1, a, sizeof(a), &n) == (size_t)-1 && err == 22);
    CHECK(run("UTF-8", "UTF-8", "\xc0\xaf", 2, a, sizeof(a), &n) == (size_t)-1 && err == 84);
    CHECK(run("UTF-32LE", "UTF-8", "ab", 2, a, 4, &n) == (size_t)-1 && err == 7 && n == 4);
    CHECK(op("EBCDIC", "UTF-8") == (void *)-1);
    float (*sig)(float) = (float (*)(float))find("significandf");
    CHECK(sig(8.0f) == 1.0f && sig(12.0f) == 1.5f);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures != 0;
}
