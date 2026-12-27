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

const tl_bionic_entry tl_tab_misc[] = {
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
