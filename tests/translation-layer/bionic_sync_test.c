/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "husk-tl-bionic.h"
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

static void *find(const char *n)
{
    for (const tl_bionic_entry *e = tl_tab_sync; e->name; e++) if (!strcmp(e->name, n)) return e->addr;
    return NULL;
}
static int (*b_init)(void *, const void *, unsigned), (*b_wait)(void *), (*b_destroy)(void *);
static int (*s_init)(void *, int), (*s_lock)(void *), (*s_unlock)(void *), (*s_try)(void *);
static uint64_t bar[4], spin;
static long counter, serial, early;
static _Atomic long arrived;
enum { THREADS = 4, ROUNDS = 2000 };

static void *worker(void *arg)
{
    (void)arg;
    for (int r = 0; r < ROUNDS; r++) {
        s_lock(&spin); counter++; s_unlock(&spin);
        arrived++;
        int w = b_wait(bar);
        if (arrived < (long)(r + 1) * THREADS) early++;
        if (w == -1) { s_lock(&spin); serial++; s_unlock(&spin); }
    }
    return NULL;
}

int main(void)
{
    int failures = 0;
#define CHECK(c) do { int ok_ = (c); printf("%s %s\n", ok_ ? "ok  " : "FAIL", #c); failures += !ok_; } while (0)
    *(void **)&b_init = find("pthread_barrier_init"); *(void **)&b_wait = find("pthread_barrier_wait");
    *(void **)&b_destroy = find("pthread_barrier_destroy"); *(void **)&s_init = find("pthread_spin_init");
    *(void **)&s_lock = find("pthread_spin_lock"); *(void **)&s_unlock = find("pthread_spin_unlock");
    *(void **)&s_try = find("pthread_spin_trylock");
    CHECK(b_init(bar, NULL, 0) == EINVAL);
    CHECK(b_init(bar, NULL, THREADS) == 0);
    CHECK(s_init(&spin, 0) == 0);
    CHECK(s_try(&spin) == 0 && s_try(&spin) == EBUSY && s_unlock(&spin) == 0);
    pthread_t t[THREADS];
    for (int i = 0; i < THREADS; i++) pthread_create(&t[i], NULL, worker, NULL);
    for (int i = 0; i < THREADS; i++) pthread_join(t[i], NULL);
    CHECK(counter == (long)THREADS * ROUNDS);
    CHECK(serial == ROUNDS);
    CHECK(early == 0);
    CHECK(b_destroy(bar) == 0);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures != 0;
}
