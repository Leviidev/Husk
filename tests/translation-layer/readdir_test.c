/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <assert.h>
#include <dirent.h>
#include <errno.h>
#include <stddef.h>

static int read_error;
static struct dirent *host_readdir(DIR *dir)
{
    if (!read_error) return readdir(dir);
    errno = read_error;
    return NULL;
}

#define readdir host_readdir
#include "husk-tl-bionic-io.c"
#undef readdir

typedef int (*read_fn)(void *, guest_dirent *, guest_dirent **);

static read_fn lookup(const char *name)
{
    for (const tl_bionic_entry *e = tl_tab_io; e->name; e++)
        if (!strcmp(e->name, name)) return (read_fn)e->addr;
    fprintf(stderr, "Missing bionic export %s\n", name);
    exit(1);
}

static void check(void *dir, read_fn read_entry)
{
    assert(dir);
    guest_dirent first, next, *result;
    guest_dirent *entry = &first;
    int files = 0, dirs = 0;
    tl_set_guest_errno(5);
    for (int i = 0; ; i++) {
        result = entry;
        errno = EIO;
        assert(read_entry(dir, entry, &result) == 0);
        assert(*tl_guest_errno_ptr() == 5);
        if (!result) break;
        assert(i < 4 && result == entry && entry->d_reclen == sizeof(*entry));
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        if (!strcmp(entry->d_name, "file")) {
            assert(entry->d_type == DT_REG);
            files++;
        } else {
            assert(!strcmp(entry->d_name, "sub") && entry->d_type == DT_DIR);
            dirs++;
        }
        entry = &next;
    }
    assert(files == 1 && dirs == 1);
    assert(strcmp(first.d_name, next.d_name));
    b_rewinddir(dir);
    assert(b_readdir(dir));
    assert(b_closedir(dir) == 0);
}

int main(int argc, char **argv)
{
    assert(argc == 3);
    read_fn read_entry = lookup("readdir_r"), read64 = lookup("readdir64_r");
    void *dir = b_fdopendir(open(argv[1], O_RDONLY | O_DIRECTORY));
    assert(dir);
    guest_dirent entry, *result = &entry;
    tl_set_guest_errno(5);
    read_error = EOVERFLOW;
    assert(read_entry(dir, &entry, &result) == 75);
    assert(!result && *tl_guest_errno_ptr() == 5);
    assert(!b_readdir(dir) && *tl_guest_errno_ptr() == 75);
    read_error = 0;
    check(dir, read_entry);
    check(b_opendir(argv[2]), read64);
    puts("PASS: readdir_r and readdir64_r on native and APK directories");
    return 0;
}
