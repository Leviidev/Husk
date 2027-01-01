/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * pthread barriers and spin locks, which Darwin does not have.
 * bionic's LP64 pthread_barrier_t is 32 bytes and pthread_spinlock_t 8: the barrier keeps a pointer to its state in the first
 * eight, the spin lock is an atomic in place. Error numbers used here (EINVAL, ENOMEM, EBUSY) are the same on both systems.
 * Tested on a host by tests/translation-layer/run_bionic_misc.sh.
 */
#include "husk-tl-bionic.h"

#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdlib.h>

#define BARRIER_SERIAL_THREAD (-1)   /* bionic's PTHREAD_BARRIER_SERIAL_THREAD */

typedef struct {
    pthread_mutex_t lock;
    pthread_cond_t cond;
    unsigned need, arrived, inside;
    uint64_t round;
} barrier;

static int b_barrier_init(barrier **g, const void *attr, unsigned count)
{
    (void)attr;   /* only process-shared, and there is one process */
    if (!count) return EINVAL;
    barrier *b = calloc(1, sizeof(*b));
    if (!b) return ENOMEM;
    pthread_mutex_init(&b->lock, NULL);
    pthread_cond_init(&b->cond, NULL);
    b->need = count;
    *g = b;
    return 0;
}

static int b_barrier_wait(barrier **g)
{
    barrier *b = *g;
    if (!b) return EINVAL;
    int result = 0;
    pthread_mutex_lock(&b->lock);
    b->inside++;
    uint64_t round = b->round;
    if (++b->arrived == b->need) {
        b->arrived = 0;
        b->round++;
        result = BARRIER_SERIAL_THREAD;
        pthread_cond_broadcast(&b->cond);
    } else {
        while (round == b->round) pthread_cond_wait(&b->cond, &b->lock);
    }
    if (--b->inside == 0) pthread_cond_broadcast(&b->cond);   /* a destroy may be waiting */
    pthread_mutex_unlock(&b->lock);
    return result;
}

static int b_barrier_destroy(barrier **g)
{
    barrier *b = *g;
    if (!b) return EINVAL;
    pthread_mutex_lock(&b->lock);
    if (b->arrived) { pthread_mutex_unlock(&b->lock); return EBUSY; }
    while (b->inside) pthread_cond_wait(&b->cond, &b->lock);   /* released threads still leaving */
    pthread_mutex_unlock(&b->lock);
    pthread_cond_destroy(&b->cond);
    pthread_mutex_destroy(&b->lock);
    free(b);
    *g = NULL;
    return 0;
}

static int b_barrierattr_init(int *a) { *a = 0; return 0; }
static int b_barrierattr_destroy(int *a) { (void)a; return 0; }
static int b_barrierattr_setpshared(int *a, int v) { if (v != 0 && v != 1) return EINVAL; *a = v; return 0; }
static int b_barrierattr_getpshared(const int *a, int *v) { *v = *a; return 0; }

static int b_spin_init(_Atomic int *s, int pshared) { (void)pshared; atomic_store(s, 0); return 0; }
static int b_spin_destroy(_Atomic int *s) { return atomic_load(s) ? EBUSY : 0; }
static int b_spin_trylock(_Atomic int *s) { return atomic_exchange_explicit(s, 1, memory_order_acquire) ? EBUSY : 0; }
static int b_spin_lock(_Atomic int *s)
{
    for (unsigned n = 1; b_spin_trylock(s); n++) if (!(n & 63)) sched_yield();
    return 0;
}
static int b_spin_unlock(_Atomic int *s) { atomic_store_explicit(s, 0, memory_order_release); return 0; }

const tl_bionic_entry tl_tab_sync[] = {
    TL_WRAP("pthread_barrier_init", b_barrier_init), TL_WRAP("pthread_barrier_wait", b_barrier_wait),
    TL_WRAP("pthread_barrier_destroy", b_barrier_destroy),
    TL_WRAP("pthread_barrierattr_init", b_barrierattr_init), TL_WRAP("pthread_barrierattr_destroy", b_barrierattr_destroy),
    TL_WRAP("pthread_barrierattr_setpshared", b_barrierattr_setpshared),
    TL_WRAP("pthread_barrierattr_getpshared", b_barrierattr_getpshared),
    TL_WRAP("pthread_spin_init", b_spin_init), TL_WRAP("pthread_spin_destroy", b_spin_destroy),
    TL_WRAP("pthread_spin_lock", b_spin_lock), TL_WRAP("pthread_spin_trylock", b_spin_trylock),
    TL_WRAP("pthread_spin_unlock", b_spin_unlock),
    TL_END
};
