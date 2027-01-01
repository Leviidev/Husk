/* SPDX-License-Identifier: GPL-2.0-or-later */
/* The C11 and timed-lock entries over the host's pthread (Linux's errno numbers are Android's). */
#define _GNU_SOURCE
#include "husk-tl-bionic.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static int mutex_init(void *m, const long *attr)
{
    pthread_mutexattr_t a;
    pthread_mutexattr_init(&a);
    if (attr && *attr == 1) pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
    return pthread_mutex_init(m, &a);
}
void *tl_bionic_find(const char *n)
{
#define H(f) if (!strcmp(n, #f)) return (void *)f
    if (!strcmp(n, "pthread_mutex_init")) return (void *)mutex_init;
    H(pthread_mutex_lock); H(pthread_mutex_trylock); H(pthread_mutex_unlock); H(pthread_create); H(pthread_join); H(pthread_self);
    return NULL;
}
static void *find(const char *n)
{
    for (const tl_bionic_entry *e = tl_tab_c11; e->name; e++) if (!strcmp(e->name, n)) return e->addr;
    return NULL;
}
static int answer(void *p) { return *(int *)p + 1; }

int main(void)
{
    int failures = 0;
#define CHECK(c) do { int ok_ = (c); printf("%s %s\n", ok_ ? "ok  " : "FAIL", #c); failures += !ok_; } while (0)
    int (*init)(void *, int) = (int (*)(void *, int))find("mtx_init");
    int (*lock)(void *) = (int (*)(void *))find("mtx_lock");
    int (*trylock)(void *) = (int (*)(void *))find("mtx_trylock");
    int (*unlock)(void *) = (int (*)(void *))find("mtx_unlock");
    int (*timed)(void *, const struct timespec *) = (int (*)(void *, const struct timespec *))find("mtx_timedlock");
    int (*create)(void *, int (*)(void *), void *) = (int (*)(void *, int (*)(void *), void *))find("thrd_create");
    int (*join)(void *, int *) = (int (*)(void *, int *))find("thrd_join");
    pthread_mutex_t m;
    CHECK(init(&m, 0x1) == 0);
    CHECK(lock(&m) == 0);
    CHECK(trylock(&m) == 1);
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    t.tv_nsec += 20000000;
    if (t.tv_nsec >= 1000000000L) { t.tv_sec++; t.tv_nsec -= 1000000000L; }
    CHECK(timed(&m, &t) == 4);
    CHECK(unlock(&m) == 0);
    CHECK(timed(&m, &t) == 0 && unlock(&m) == 0);
    pthread_mutex_t r;
    CHECK(init(&r, 0x2) == 0 && lock(&r) == 0 && lock(&r) == 0);
    pthread_t th;
    int in = 41, out = 0;
    CHECK(create(&th, answer, &in) == 0);
    CHECK(join((void *)th, &out) == 0 && out == 42);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures != 0;
}
