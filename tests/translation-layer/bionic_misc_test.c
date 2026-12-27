/* SPDX-License-Identifier: GPL-2.0-or-later */
/* The added bionic entries: no name twice, and the ones Husk implements itself behave as bionic's do. */
#include "husk-tl-bionic.h"
#include <stdio.h>
#include <string.h>

static void *find(const char *n)
{
    for (const tl_bionic_entry *e = tl_tab_misc; e->name; e++) if (!strcmp(e->name, n)) return e->addr;
    return NULL;
}

static int failures;
#define CHECK(c) do { int ok_ = (c); printf("%s %s\n", ok_ ? "ok  " : "FAIL", #c); failures += !ok_; } while (0)

int main(void)
{
    for (const tl_bionic_entry *a = tl_tab_misc; a->name; a++) {
        if (!a->addr || find(a->name) != a->addr) { printf("FAIL bad entry %s\n", a->name); failures++; }
    }
    char buf[8] = { 0 };
    void *(*mp)(void *, const void *, size_t) = (void *(*)(void *, const void *, size_t))find("mempcpy");
    CHECK(mp(buf, "abc", 3) == buf + 3 && !strcmp(buf, "abc"));
    char *(*sn)(const char *, int) = (char *(*)(const char *, int))find("strchrnul");
    const char *s = "hello";
    CHECK(sn(s, 'l') == s + 2);
    CHECK(sn(s, 'z') == s + 5);
    CHECK(sn(s, 0) == s + 5);
    int (*fin)(double) = (int (*)(double))find("finite");
    CHECK(fin(1.0) == 1 && fin(1.0 / 0.0) == 0 && fin(0.0 / 0.0) == 0);
    double (*ri)(double) = (double (*)(double))find("rint");
    CHECK(ri(2.5) == 2.0);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures != 0;
}
