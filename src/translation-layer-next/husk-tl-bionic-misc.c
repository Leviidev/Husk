/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * bionic exports that were missing from the tables and whose meaning and ABI are the same on Darwin: no structure, flag or
 * locale constant differs between the two, and no long double (128-bit on Android, 64-bit here) is passed.
 * Tested on a host by tests/translation-layer/run_bionic_misc.sh.
 */
#define _DARWIN_C_SOURCE
#define _GNU_SOURCE
#include "husk-tl-bionic.h"

#include <complex.h>
#include <ctype.h>
#include <errno.h>
#include <inttypes.h>
#include <math.h>
#include <search.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <wchar.h>

static void *b_mempcpy(void *d, const void *s, size_t n) { return (char *)memcpy(d, s, n) + n; }
static char *b_strchrnul(const char *s, int c)
{
    while (*s && *s != (char)c) s++;
    return (char *)s;
}
static int b_finite(double x) { return isfinite(x) != 0; }
static int b_finitef(float x) { return isfinite(x) != 0; }

/* bionic's comparator takes the extra argument last, Darwin's takes it first */
typedef struct { int (*cmp)(const void *, const void *, void *); void *arg; } sorter;
static int sort_thunk(const void *a, const void *b, void *p) { sorter *s = p; return s->cmp(a, b, s->arg); }
static void b_qsort_r(void *base, size_t n, size_t size, int (*cmp)(const void *, const void *, void *), void *arg)
{
    sorter s = { cmp, arg };
#ifdef __APPLE__
    sorter *p = &s;
    qsort_b(base, n, size, ^(const void *a, const void *b) { return sort_thunk(a, b, p); });
#else
    qsort_r(base, n, size, sort_thunk, &s);
#endif
}

static void *b_reallocarray(void *p, size_t n, size_t size)
{
    size_t total;
    if (__builtin_mul_overflow(n, size, &total)) { errno = ENOMEM; return NULL; }
    return realloc(p, total);
}
static wchar_t *b_wmempcpy(wchar_t *d, const wchar_t *s, size_t n) { return wmemcpy(d, s, n) + n; }
static int b_get_nprocs(void) { return (int)sysconf(_SC_NPROCESSORS_ONLN); }
static int b_get_nprocs_conf(void) { return (int)sysconf(_SC_NPROCESSORS_CONF); }

/* pthread_rwlockattr_t is a long; husk's rwlocks take no attribute, so the values are only remembered */
static int b_rwattr_init(long *a) { *a = 0; return 0; }
static int b_rwattr_destroy(long *a) { (void)a; return 0; }
static int b_rwattr_setpshared(long *a, int v) { if (v != 0 && v != 1) return EINVAL; *a = (*a & ~1L) | v; return 0; }
static int b_rwattr_getpshared(const long *a, int *v) { *v = (int)(*a & 1); return 0; }
static int b_rwattr_setkind(long *a, int v) { if (v != 0 && v != 1) return EINVAL; *a = (*a & ~2L) | (v << 1); return 0; }
static int b_rwattr_getkind(const long *a, int *v) { *v = (int)((*a >> 1) & 1); return 0; }

const tl_bionic_entry tl_tab_misc[] = {
    TL_WRAP("qsort_r", b_qsort_r), TL_WRAP("reallocarray", b_reallocarray), TL_WRAP("wmempcpy", b_wmempcpy),
    TL_WRAP("get_nprocs", b_get_nprocs), TL_WRAP("get_nprocs_conf", b_get_nprocs_conf),
    TL_WRAP("pthread_rwlockattr_init", b_rwattr_init), TL_WRAP("pthread_rwlockattr_destroy", b_rwattr_destroy),
    TL_WRAP("pthread_rwlockattr_setpshared", b_rwattr_setpshared), TL_WRAP("pthread_rwlockattr_getpshared", b_rwattr_getpshared),
    TL_WRAP("pthread_rwlockattr_setkind_np", b_rwattr_setkind), TL_WRAP("pthread_rwlockattr_getkind_np", b_rwattr_getkind),
    /* ctype.h, stdlib.h, inttypes.h */
    TL_DIRECT(isascii), TL_DIRECT(isdigit), TL_DIRECT(toascii),
    TL_DIRECT(ffs), TL_DIRECT(ffsl), TL_DIRECT(ffsll), TL_DIRECT(labs), TL_DIRECT(llabs),
    TL_DIRECT(imaxabs), TL_DIRECT(imaxdiv), TL_DIRECT(wcstoimax), TL_DIRECT(wcstoumax),
    TL_DIRECT(drand48), TL_DIRECT(erand48), TL_DIRECT(jrand48), TL_DIRECT(mrand48), TL_DIRECT(nrand48),
    TL_DIRECT(lcong48), TL_DIRECT(seed48),
    /* string.h, wchar.h, search.h */
    TL_DIRECT(memccpy), TL_DIRECT(stpncpy), TL_DIRECT(swab), TL_DIRECT(wcpcpy), TL_DIRECT(wcpncpy),
    TL_WRAP("mempcpy", b_mempcpy), TL_WRAP("strchrnul", b_strchrnul),
    TL_DIRECT(insque), TL_DIRECT(remque), TL_DIRECT(lfind), TL_DIRECT(lsearch),
    /* math.h */
    TL_DIRECT(rint), TL_WRAP("drem", remainder), TL_WRAP("dremf", remainderf),
    TL_WRAP("finite", b_finite), TL_WRAP("finitef", b_finitef),
    /* complex.h: double and float only */
    TL_DIRECT(cabs), TL_DIRECT(cabsf), TL_DIRECT(cacos), TL_DIRECT(cacosf), TL_DIRECT(cacosh), TL_DIRECT(cacoshf),
    TL_DIRECT(carg), TL_DIRECT(cargf), TL_DIRECT(casin), TL_DIRECT(casinf), TL_DIRECT(casinh), TL_DIRECT(casinhf),
    TL_DIRECT(catan), TL_DIRECT(catanf), TL_DIRECT(catanh), TL_DIRECT(catanhf), TL_DIRECT(ccos), TL_DIRECT(ccosf),
    TL_DIRECT(ccosh), TL_DIRECT(ccoshf), TL_DIRECT(cexp), TL_DIRECT(cexpf), TL_DIRECT(cimag), TL_DIRECT(cimagf),
    TL_DIRECT(clog), TL_DIRECT(clogf), TL_DIRECT(conj), TL_DIRECT(conjf), TL_DIRECT(cpow), TL_DIRECT(cpowf),
    TL_DIRECT(cproj), TL_DIRECT(cprojf), TL_DIRECT(creal), TL_DIRECT(crealf), TL_DIRECT(csin), TL_DIRECT(csinf),
    TL_DIRECT(csinh), TL_DIRECT(csinhf), TL_DIRECT(csqrt), TL_DIRECT(csqrtf), TL_DIRECT(ctan), TL_DIRECT(ctanf),
    TL_DIRECT(ctanh), TL_DIRECT(ctanhf),
    TL_END
};
