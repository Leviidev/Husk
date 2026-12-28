/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * bionic names that are another entry under a second name. On LP64 the *64 file calls are the plain ones; the *_l calls add a
 * trailing locale_t, which the plain function can safely be handed and ignore, as bionic has only the C and UTF-8 locales.
 * Not for wcstold_l-style callers that would need 128-bit long double: those are only here if the plain entry converts it.
 * Tested on a host by tests/translation-layer/run_bionic_misc.sh.
 */
#include "husk-tl-bionic.h"
#include <string.h>

static const struct { const char *name, *target; } aliases[] = {
    { "alphasort64", "alphasort" },
    { "creat64", "creat" },
    { "fstatvfs64", "fstatvfs" },
    { "getrlimit64", "getrlimit" },
    { "mkostemp64", "mkostemp" },
    { "mkostemps64", "mkostemps" },
    { "mkstemps64", "mkstemps" },
    { "open64", "open" },
    { "openat64", "openat" },
    { "posix_fadvise64", "posix_fadvise" },
    { "scandir64", "scandir" },
    { "setrlimit64", "setrlimit" },
    { "tmpfile64", "tmpfile" },
    { "truncate64", "truncate" },
    { "strtol_l", "strtol" },
    { "strtoul_l", "strtoul" },
    { "strcasecmp_l", "strcasecmp" },
    { "strncasecmp_l", "strncasecmp" },
    { "strerror_l", "strerror" },
    { "isalnum_l", "isalnum" },
    { "isalpha_l", "isalpha" },
    { "isblank_l", "isblank" },
    { "iscntrl_l", "iscntrl" },
    { "isgraph_l", "isgraph" },
    { "isprint_l", "isprint" },
    { "ispunct_l", "ispunct" },
    { "isspace_l", "isspace" },
    { "iswalnum_l", "iswalnum" },
    { "iswctype_l", "iswctype" },
    { "wctype_l", "wctype" },
    { "wcscasecmp_l", "wcscasecmp" },
    { "wcsncasecmp_l", "wcsncasecmp" },
    { "wcsftime_l", "wcsftime" },
    { "wcstod_l", "wcstod" },
    { "wcstof_l", "wcstof" },
    { "wcstol_l", "wcstol" },
    { "wcstold_l", "wcstold" },
    { "wcstoll_l", "wcstoll" },
    { "wcstoul_l", "wcstoul" },
    { "wcstoull_l", "wcstoull" },
};

const char *tl_bionic_alias(const char *name)
{
    for (size_t i = 0; i < sizeof(aliases) / sizeof(aliases[0]); i++)
        if (!strcmp(aliases[i].name, name)) return aliases[i].target;
    return NULL;
}
