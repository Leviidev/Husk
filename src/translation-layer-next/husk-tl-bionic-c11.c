/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * C11 <threads.h> (in libc.so from API 30) and the timed mutex and rwlock calls Darwin does not have.
 * Everything goes through the guest-facing pthread entries, so the objects stay bionic's: mtx_t is pthread_mutex_t, cnd_t is
 * pthread_cond_t, thrd_t is pthread_t. Constants are bionic's (libc/include/threads.h). The timed locks poll: they wake up to
 * a millisecond late, never early.
 * Tested on a host by tests/translation-layer/run_bionic_misc.sh.
 */
#include "husk-tl-bionic.h"

#include <errno.h>
#include <sched.h>
#include <stdlib.h>
#include <time.h>

enum { G_EBUSY = 16, G_ENOMEM = 12, G_EINVAL = 22, G_ETIMEDOUT = 110 };
enum { thrd_success, thrd_busy, thrd_error, thrd_nomem, thrd_timedout };
enum { mtx_recursive = 0x2 };

#define GUEST(type, name) static __typeof__(type) f; if (!f) *(void **)&f = tl_bionic_find(name)

static int thrd_code(int e)
{
    return !e ? thrd_success : e == G_EBUSY ? thrd_busy : e == G_ENOMEM ? thrd_nomem : e == G_ETIMEDOUT ? thrd_timedout : thrd_error;
}

/* -------------------------------------------------------------- timed locks */

static int lock_until(int (*try_lock)(void *), void *obj, int clock, const struct timespec *abs)
{
    int r = try_lock(obj);
    if (r != G_EBUSY) return r;
    if (!abs || abs->tv_nsec < 0 || abs->tv_nsec >= 1000000000L) return G_EINVAL;
    clockid_t id = clock == 1 ? CLOCK_MONOTONIC : CLOCK_REALTIME;
    for (long wait = 1000;; wait = wait < 500000 ? wait * 2 : 1000000) {
        struct timespec now;
        clock_gettime(id, &now);
        if (now.tv_sec > abs->tv_sec || (now.tv_sec == abs->tv_sec && now.tv_nsec >= abs->tv_nsec)) return G_ETIMEDOUT;
        nanosleep(&(struct timespec){ 0, wait }, NULL);
        if ((r = try_lock(obj)) != G_EBUSY) return r;
    }
}

#define TIMED(fn, trylock, clock) \
    static int fn(void *o, const struct timespec *abs) { GUEST(int (*)(void *), trylock); return lock_until(f, o, clock, abs); }
TIMED(b_mutex_timedlock, "pthread_mutex_trylock", 0)
TIMED(b_mutex_timedlock_mono, "pthread_mutex_trylock", 1)
TIMED(b_rdlock_timed, "pthread_rwlock_tryrdlock", 0)
TIMED(b_rdlock_timed_mono, "pthread_rwlock_tryrdlock", 1)
TIMED(b_wrlock_timed, "pthread_rwlock_trywrlock", 0)
TIMED(b_wrlock_timed_mono, "pthread_rwlock_trywrlock", 1)

#define CLOCKED(fn, trylock) \
    static int fn(void *o, int clock, const struct timespec *abs) \
    { GUEST(int (*)(void *), trylock); return clock == 0 || clock == 1 ? lock_until(f, o, clock, abs) : G_EINVAL; }
CLOCKED(b_mutex_clocklock, "pthread_mutex_trylock")
CLOCKED(b_rdlock_clock, "pthread_rwlock_tryrdlock")
CLOCKED(b_wrlock_clock, "pthread_rwlock_trywrlock")

/* bionic keeps the condattr's clock in bit 1 (husk-tl-bionic-pthread.c, b_condattr_setclock) */
static int b_condattr_getclock(const long *a, int *clock) { *clock = (*a & 2L) ? 1 : 0; return 0; }

/* -------------------------------------------------------------- C11 threads */

static int c_mtx_init(void *m, int type)
{
    GUEST(int (*)(void *, const long *), "pthread_mutex_init");
    long attr = (type & mtx_recursive) ? 1 : 0;   /* PTHREAD_MUTEX_RECURSIVE */
    return thrd_code(f(m, &attr));
}
#define MTX(fn, name) static int fn(void *m) { GUEST(int (*)(void *), name); return thrd_code(f(m)); }
MTX(c_mtx_lock, "pthread_mutex_lock")
MTX(c_mtx_trylock, "pthread_mutex_trylock")
MTX(c_mtx_unlock, "pthread_mutex_unlock")
static void c_mtx_destroy(void *m) { GUEST(int (*)(void *), "pthread_mutex_destroy"); f(m); }
static int c_mtx_timedlock(void *m, const struct timespec *abs) { return thrd_code(b_mutex_timedlock(m, abs)); }

static int c_cnd_init(void *c) { GUEST(int (*)(void *, const long *), "pthread_cond_init"); return thrd_code(f(c, NULL)); }
MTX(c_cnd_signal, "pthread_cond_signal")
MTX(c_cnd_broadcast, "pthread_cond_broadcast")
static void c_cnd_destroy(void *c) { GUEST(int (*)(void *), "pthread_cond_destroy"); f(c); }
static int c_cnd_wait(void *c, void *m) { GUEST(int (*)(void *, void *), "pthread_cond_wait"); return thrd_code(f(c, m)); }
static int c_cnd_timedwait(void *c, void *m, const struct timespec *abs)
{
    GUEST(int (*)(void *, void *, const struct timespec *), "pthread_cond_timedwait");
    return thrd_code(f(c, m, abs));
}

typedef struct { int (*fn)(void *); void *arg; } start;
static void *run_thread(void *p)
{
    start s = *(start *)p;
    free(p);
    return (void *)(intptr_t)s.fn(s.arg);
}
static int c_thrd_create(void *thrd, int (*fn)(void *), void *arg)
{
    GUEST(int (*)(void *, const void *, void *(*)(void *), void *), "pthread_create");
    start *s = malloc(sizeof(*s));
    if (!s) return thrd_nomem;
    s->fn = fn;
    s->arg = arg;
    int r = f(thrd, NULL, run_thread, s);
    if (r) free(s);
    return thrd_code(r);
}
static int c_thrd_join(void *t, int *result)
{
    GUEST(int (*)(void *, void **), "pthread_join");
    void *v = NULL;
    int r = f(t, &v);
    if (!r && result) *result = (int)(intptr_t)v;
    return thrd_code(r);
}
static int c_thrd_detach(void *t) { GUEST(int (*)(void *), "pthread_detach"); return thrd_code(f(t)); }
static void c_thrd_exit(int result) { GUEST(void (*)(void *), "pthread_exit"); f((void *)(intptr_t)result); abort(); }
static void *c_thrd_current(void) { GUEST(void *(*)(void), "pthread_self"); return f(); }
static int c_thrd_equal(void *a, void *b) { return a == b; }
static void c_thrd_yield(void) { sched_yield(); }
static int c_thrd_sleep(const struct timespec *d, struct timespec *left) { return !nanosleep(d, left) ? 0 : errno == EINTR ? -1 : -2; }

static int c_tss_create(void *key, void (*dtor)(void *))
{
    GUEST(int (*)(void *, void (*)(void *)), "pthread_key_create");
    return thrd_code(f(key, dtor));
}
static void c_tss_delete(int key) { GUEST(int (*)(int), "pthread_key_delete"); f(key); }
static void *c_tss_get(int key) { GUEST(void *(*)(int), "pthread_getspecific"); return f(key); }
static int c_tss_set(int key, void *v) { GUEST(int (*)(int, const void *), "pthread_setspecific"); return thrd_code(f(key, v)); }
static void c_call_once(void *flag, void (*fn)(void)) { GUEST(int (*)(void *, void (*)(void)), "pthread_once"); f(flag, fn); }

const tl_bionic_entry tl_tab_c11[] = {
    TL_WRAP("pthread_mutex_timedlock", b_mutex_timedlock),
    TL_WRAP("pthread_mutex_timedlock_monotonic_np", b_mutex_timedlock_mono), TL_WRAP("pthread_mutex_clocklock", b_mutex_clocklock),
    TL_WRAP("pthread_rwlock_timedrdlock", b_rdlock_timed), TL_WRAP("pthread_rwlock_timedwrlock", b_wrlock_timed),
    TL_WRAP("pthread_rwlock_timedrdlock_monotonic_np", b_rdlock_timed_mono),
    TL_WRAP("pthread_rwlock_timedwrlock_monotonic_np", b_wrlock_timed_mono),
    TL_WRAP("pthread_rwlock_clockrdlock", b_rdlock_clock), TL_WRAP("pthread_rwlock_clockwrlock", b_wrlock_clock),
    TL_WRAP("pthread_condattr_getclock", b_condattr_getclock),
    TL_WRAP("mtx_init", c_mtx_init), TL_WRAP("mtx_lock", c_mtx_lock), TL_WRAP("mtx_trylock", c_mtx_trylock),
    TL_WRAP("mtx_unlock", c_mtx_unlock), TL_WRAP("mtx_destroy", c_mtx_destroy), TL_WRAP("mtx_timedlock", c_mtx_timedlock),
    TL_WRAP("cnd_init", c_cnd_init), TL_WRAP("cnd_signal", c_cnd_signal), TL_WRAP("cnd_broadcast", c_cnd_broadcast),
    TL_WRAP("cnd_destroy", c_cnd_destroy), TL_WRAP("cnd_wait", c_cnd_wait), TL_WRAP("cnd_timedwait", c_cnd_timedwait),
    TL_WRAP("thrd_create", c_thrd_create), TL_WRAP("thrd_join", c_thrd_join), TL_WRAP("thrd_detach", c_thrd_detach),
    TL_WRAP("thrd_exit", c_thrd_exit), TL_WRAP("thrd_current", c_thrd_current), TL_WRAP("thrd_equal", c_thrd_equal),
    TL_WRAP("thrd_yield", c_thrd_yield), TL_WRAP("thrd_sleep", c_thrd_sleep),
    TL_WRAP("tss_create", c_tss_create), TL_WRAP("tss_delete", c_tss_delete), TL_WRAP("tss_get", c_tss_get),
    TL_WRAP("tss_set", c_tss_set), TL_WRAP("call_once", c_call_once),
    TL_END
};
