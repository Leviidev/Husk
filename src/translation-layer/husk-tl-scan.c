/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * One app, looked at before anything tries to run it: which ABIs it ships,
 * how much Dex it carries, what engine it was made with, and for each arm64
 * library, what the loader will have to do to map it.
 *
 * The answer lands in the UI as a verdict and a sentence, and in the log as
 * the full JSON, so that an app that later fails can be compared with what
 * was predicted for it.
 */
#include "husk-tl.h"
#include "husk-tl-internal.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* No native library is anywhere near this; a bigger entry is not one. */
#define LIB_LIMIT       ((size_t)1 << 31)
#define HUGE_LIB        ((size_t)192 << 20)

static const char *const kAbis[] = {
    "arm64-v8a", "armeabi-v7a", "armeabi", "x86_64", "x86", "riscv64", "mips64", "mips",
};
#define NABIS (sizeof(kAbis) / sizeof(kAbis[0]))
#define ABI_ARM64 0

/* "lib/<abi>/<name>.so" -> abi index and name; anything else -> -1. */
static int lib_abi(const char *path, const char **file)
{
    if (strncmp(path, "lib/", 4) != 0) {
        return -1;
    }
    const char *abi = path + 4;
    const char *slash = strchr(abi, '/');
    if (!slash || strchr(slash + 1, '/')) {
        return -1;
    }
    size_t flen = strlen(slash + 1);
    if (flen < 4 || strcmp(slash + 1 + flen - 3, ".so") != 0) {
        return -1;
    }
    for (size_t i = 0; i < NABIS; i++) {
        if ((size_t)(slash - abi) == strlen(kAbis[i])
            && strncmp(abi, kAbis[i], (size_t)(slash - abi)) == 0) {
            *file = slash + 1;
            return (int)i;
        }
    }
    return -1;
}

static bool is_dex(const char *name)
{
    if (strncmp(name, "classes", 7) != 0) {
        return false;
    }
    const char *p = name + 7;
    while (*p >= '0' && *p <= '9') {
        p++;
    }
    return strcmp(p, ".dex") == 0;
}

/* Recognised by the libraries an engine always ships. */
typedef struct engine_scan {
    bool il2cpp, unity, mono_unity, flutter, react, dotnet, godot, unreal, cocos, gdx, minecraft, sdl, sdl2, mainlib, rockstar_game, openal, mpg123, sdl_symbols, native_activity, cordova, capacitor, gamemaker, python, supercell, unity_library, unity6;
} engine_scan;

static void note_engine(engine_scan *s, const char *f)
{
    if (!strcmp(f, "libil2cpp.so")) s->il2cpp = true;
    else if (!strcmp(f, "libunity.so")) s->unity = true;
    else if (!strcmp(f, "libmonobdwgc-2.0.so") || !strcmp(f, "libmono.so")) s->mono_unity = true;
    else if (!strcmp(f, "libflutter.so")) s->flutter = true;
    else if (!strcmp(f, "libyoyo.so")) s->gamemaker = true;
    else if (!strncmp(f, "libpython", 9)) s->python = true;
    else if (!strcmp(f, "libreactnativejni.so") || !strcmp(f, "libhermes.so")) s->react = true;
    else if (!strcmp(f, "libmonosgen-2.0.so") || !strcmp(f, "libmonodroid.so")) s->dotnet = true;
    else if (!strcmp(f, "libgodot_android.so")) s->godot = true;
    else if (!strcmp(f, "libUE4.so") || !strcmp(f, "libUnreal.so")) s->unreal = true;
    else if (!strncmp(f, "libcocos", 8)) s->cocos = true;
    else if (!strcmp(f, "libgdx.so")) s->gdx = true;
    else if (!strcmp(f, "libminecraftpe.so")) s->minecraft = true;
    else if (!strcmp(f, "libSDL3.so")) s->sdl = true;
    else if (!strcmp(f, "libSDL2.so")) s->sdl2 = true;
    else if (!strcmp(f, "libmain.so")) s->mainlib = true;
    else if (!strcmp(f, "libg.so")) s->supercell = true;
    else if (!strcmp(f, "libGame.so")) s->rockstar_game = true;
    else if (!strcmp(f, "libopenal.so")) s->openal = true;
    else if (!strcmp(f, "libVendor_mpg123.so")) s->mpg123 = true;
}

/* Whether the app really starts through a NativeActivity: its manifest names android.app.NativeActivity, or a class in its dex
 * extends it. A library exporting ANativeActivity_onCreate is not enough on its own: Go's libgojni carries the glue for Go's
 * own mobile package even in an Ebitengine game (AAAAXY), which starts from an ordinary Java activity. */
static bool starts_native_activity(const char *const *paths, int count, bool *by_manifest)
{
    static const char name8[] = "android.app.NativeActivity", desc[] = "Landroid/app/NativeActivity;";
    char name16[2 * (sizeof(name8) - 1)];
    for (size_t i = 0; i < sizeof(name8) - 1; i++) { name16[2 * i] = name8[i]; name16[2 * i + 1] = 0; }
    bool found = false;
    for (int p = 0; p < count && !found; p++) {
        tl_zip z;
        char zerr[160] = "";
        if (!tl_zip_open(&z, paths[p], zerr, sizeof(zerr))) continue;
        for (size_t i = 0; i < z.count && !found; i++) {
            const tl_zip_entry *e = &z.entries[i];
            bool man = !strcmp(e->name, "AndroidManifest.xml");
            if (!man && !is_dex(e->name)) continue;
            const uint8_t *data; size_t len; bool owned; char derr[160] = "";
            if (!tl_zip_data(&z, e, (size_t)256 << 20, &data, &len, &owned, derr, sizeof(derr))) continue;
            found = man ? (memmem(data, len, name16, sizeof(name16)) || memmem(data, len, name8, sizeof(name8) - 1))
                        : memmem(data, len, desc, sizeof(desc) - 1) != NULL;
            if (found && man && by_manifest) *by_manifest = true;
            tl_zip_release(data, owned);
        }
        tl_zip_close(&z);
    }
    return found;
}

static const char *engine_name(const engine_scan *s)
{
    /* Rockstar's GTA port: libGame with its own OpenAL and mpg123 (a Flutter shell around it would otherwise make it look like a Flutter app). */
    if (s->rockstar_game && s->openal && s->mpg123) return "Rockstar";
    if ((s->il2cpp || s->unity) && s->unity_library) return NULL;
    /* Unity 6 starts through UnityPlayerForActivityOrService: its own Java activity runs it, on the Java runtime */
    if ((s->il2cpp || s->unity) && s->unity6) return "Unity 6";
    if (s->il2cpp) return "Unity (IL2CPP)";
    if (s->unity) return s->mono_unity ? "Unity (Mono)" : "Unity";
    /* Supercell's games (libg.so) carry a Flutter module for some screens; the game itself is their engine behind a Java activity */
    if (s->flutter && !s->supercell) return "Flutter";
    if (s->gamemaker) return "GameMaker";
    /* Web apps: the app is HTML and JavaScript in a WebView (Ionic is one or the other underneath). */
    if (s->capacitor) return "Capacitor";
    if (s->cordova) return "Cordova";
    if (s->react) return "React Native";
    if (s->dotnet) return ".NET / Xamarin";
    if (s->godot) return "Godot";
    if (s->unreal) return "Unreal Engine";
    if (s->cocos) return "Cocos";
    if (s->minecraft) return "Minecraft";
    /* SDL 2 is told by the pair its Java shell always loads: libSDL2 and the game's own libmain (SDL 3 games ship libSDL3 alone, as it is the only SDL there). */
    /* python-for-android (Kivy, pygame): SDL 2 with CPython in libmain. The SDL driver runs it. */
    if (s->python && s->sdl2 && s->mainlib) return "Python";
    if (s->sdl || (s->sdl2 && s->mainlib) || s->sdl_symbols) return "SDL";
    if (s->gdx) return "libGDX";
    /* A game that is only a NativeActivity library of its own (sokol, android_native_app_glue): the runtime drives the activity itself. */
    if (s->native_activity) return "NativeActivity";
    return NULL;
}

static const char *lib_status(const tl_elf_report *r)
{
    if (!r->ok || r->relocs_unsupported) return "blocked";
    if (r->pages_conflict || r->svc || r->textrel || r->tpidr_writes) return "work";
    return "ok";
}

static void note(tl_json *j, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void note(tl_json *j, const char *fmt, ...)
{
    char buf[320];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    tl_json_string(j, buf);
}

static void write_notes(tl_json *j, const tl_elf_report *r)
{
    tl_json_key(j, "notes");
    tl_json_begin_array(j);
    if (!r->ok) {
        tl_json_string(j, r->error);
    } else {
        if (r->pages_conflict) {
            note(j, "%u page%s would have to be executable and writable at once: it was "
                    "built for 4 KiB pages, so code and data share 16 KiB ones. Needs write "
                    "emulation in the loader, or a build with 16 KiB alignment.",
                 r->pages_conflict, r->pages_conflict == 1 ? "" : "s");
        } else if (r->max_align < 16384) {
            tl_json_string(j, "Built for 4 KiB pages, but no 16 KiB page mixes code with "
                              "writable data, so it still maps.");
        }
        if (r->svc) {
            note(j, "Makes %u direct Linux system call%s, which iOS would not understand; "
                    "each needs patching at load time.", r->svc, r->svc == 1 ? "" : "s");
        }
        if (r->tpidr_writes) {
            note(j, "Sets the thread register itself in %u place%s.", r->tpidr_writes,
                 r->tpidr_writes == 1 ? "" : "s");
        }
        if (r->textrel) {
            tl_json_string(j, "Patches its own code as it loads (text relocations).");
        }
        if (r->relocs_unsupported) {
            note(j, "%u relocation%s of a type the loader will not handle (first: %u).",
                 r->relocs_unsupported, r->relocs_unsupported == 1 ? "" : "s",
                 r->first_unsupported);
        }
    }
    tl_json_end_array(j);
}

/* skipped: why the library was not analysed, or NULL when r describes it. A library nobody looked at is not "ok". */
static void write_library(tl_json *j, const char *apk, int abi, const char *file,
                          const tl_zip_entry *e, const tl_elf_report *r, const char *skipped)
{
    tl_json_begin_object(j);
    tl_json_key(j, "name");         tl_json_string(j, file);
    tl_json_key(j, "abi");          tl_json_string(j, kAbis[abi]);
    tl_json_key(j, "apk");          tl_json_string(j, apk);
    tl_json_key(j, "bytes");        tl_json_int(j, (long long)e->usize);
    tl_json_key(j, "compressed");   tl_json_bool(j, e->method != 0);
    tl_json_key(j, "status");       tl_json_string(j, skipped ? "notAnalyzed" : lib_status(r));
    if (skipped) {
        tl_json_key(j, "notes");
        tl_json_begin_array(j);
        tl_json_string(j, skipped);
        tl_json_end_array(j);
    } else {
        write_notes(j, r);
    }
    if (!skipped && r->ok) {
        tl_json_key(j, "maxAlign");         tl_json_int(j, (long long)r->max_align);
        tl_json_key(j, "pages");            tl_json_int(j, r->pages);
        tl_json_key(j, "execPages");        tl_json_int(j, r->pages_exec);
        tl_json_key(j, "writePages");       tl_json_int(j, r->pages_write);
        tl_json_key(j, "conflictPages");    tl_json_int(j, r->pages_conflict);
        tl_json_key(j, "layout");           tl_json_string(j, r->layout);
        tl_json_key(j, "svc");              tl_json_int(j, r->svc);
        tl_json_key(j, "tpidrReads");       tl_json_int(j, r->tpidr_reads);
        tl_json_key(j, "tpidrWrites");      tl_json_int(j, r->tpidr_writes);
        tl_json_key(j, "tls");              tl_json_bool(j, r->has_tls);
        tl_json_key(j, "textrel");          tl_json_bool(j, r->textrel);
        tl_json_key(j, "relocations");      tl_json_int(j, r->relocs);
        tl_json_key(j, "tlsRelocations");   tl_json_int(j, r->relocs_tls);
        tl_json_key(j, "unsupportedRelocations"); tl_json_int(j, r->relocs_unsupported);
        tl_json_key(j, "packing");          tl_json_string(j, r->packing);
        tl_json_key(j, "imports");          tl_json_int(j, r->imports);
        tl_json_key(j, "soname");           tl_json_string(j, r->soname[0] ? r->soname : NULL);
        tl_json_key(j, "needed");
        tl_json_begin_array(j);
        for (int i = 0; i < r->needed_count; i++) {
            tl_json_string(j, r->needed[i]);
        }
        tl_json_end_array(j);
    }
    tl_json_end_object(j);
}

/* A library another one needs that the app does not carry itself: Husk has
 * to provide it. Kept as a small set of names. */
typedef struct nameset {
    char names[96][64];
    int  count;
} nameset;

static void nameset_add(nameset *s, const char *name)
{
    for (int i = 0; i < s->count; i++) {
        if (!strcmp(s->names[i], name)) return;
    }
    if (s->count < (int)(sizeof(s->names) / sizeof(s->names[0]))) {
        snprintf(s->names[s->count++], sizeof(s->names[0]), "%s", name);
    }
}

static bool nameset_has(const nameset *s, const char *name)
{
    for (int i = 0; i < s->count; i++) {
        if (!strcmp(s->names[i], name)) return true;
    }
    return false;
}

static const char *base_name(const char *path)
{
    const char *slash = strrchr(path, '/');
    return slash ? slash + 1 : path;
}

char *husk_tl_scan(const char *const *paths, int count)
{
    tl_json j;
    tl_json_init(&j);
    tl_json_begin_object(&j);

    bool abis[NABIS] = { false };
    long long dex_count = 0, dex_bytes = 0;
    bool manifest = false;
    int arm64_libs = 0, arm64_trouble = 0, arm64_unchecked = 0;
    engine_scan eng;
    memset(&eng, 0, sizeof(eng));
    nameset *own = calloc(1, sizeof(*own)), *needed = calloc(1, sizeof(*needed));
    tl_elf_report *rep = malloc(sizeof(*rep));
    char error[256] = "";

    if (!own || !needed || !rep) {
        snprintf(error, sizeof(error), "out of memory");
    }

    /* The libraries first, while the facts about the whole app accumulate;
     * the summary is written after them. */
    tl_json_key(&j, "libraries");
    tl_json_begin_array(&j);
    for (int p = 0; p < count && !error[0]; p++) {
        tl_zip z;
        char zerr[160] = "";
        if (!tl_zip_open(&z, paths[p], zerr, sizeof(zerr))) {
            snprintf(error, sizeof(error), "%s: %s", base_name(paths[p]), zerr);
            break;
        }
        for (size_t i = 0; i < z.count; i++) {
            const tl_zip_entry *e = &z.entries[i];
            const char *file = NULL;
            int abi = lib_abi(e->name, &file);
            /* the frameworks' own files: an index.html under www/ or public/ alone is any app's (X keeps one for a web view) */
            if (!strcmp(e->name, "assets/capacitor.config.json")) eng.capacitor = true;
            if (!strcmp(e->name, "assets/www/cordova.js") || !strcmp(e->name, "assets/www/cordova_plugins.js")) eng.cordova = true;
            if (!strcmp(e->name, "AndroidManifest.xml")) {
                manifest = true;
            } else if (is_dex(e->name)) {
                dex_count++;
                dex_bytes += (long long)e->usize;
            }
            if (abi < 0) {
                continue;
            }
            abis[abi] = true;
            note_engine(&eng, file);
            if (abi != ABI_ARM64) {
                if (abi == 1 || abi == 2) {
                    write_library(&j, base_name(paths[p]), abi, file, e, NULL,
                                  "32-bit ARM: the scanner only analyses arm64 libraries.");
                }
                continue;
            }
            nameset_add(own, file);

            const uint8_t *data;
            size_t len;
            bool owned;
            char derr[160] = "";
            const char *skipped = NULL;
            if (e->usize > HUGE_LIB) {
                /* Minecraft's library is 350 MB: unpacking it only to count its instructions would cost more memory than the
                 * game itself needs while the app is on screen. The runtime meets it when it loads it. */
                memset(rep, 0, sizeof(*rep));
                rep->packing = "none";
                skipped = "Larger than 192 MiB: not unpacked, so not analysed.";
            } else if (tl_zip_data(&z, e, LIB_LIMIT, &data, &len, &owned, derr, sizeof(derr))) {
                tl_elf_analyze(data, len, rep);
                static const char u6[] = "UnityPlayerForActivityOrService";
                if (!strcmp(file, "libunity.so") && memmem(data, len, u6, sizeof(u6) - 1)) eng.unity6 = true;
                tl_zip_release(data, owned);
            } else {
                memset(rep, 0, sizeof(*rep));
                rep->packing = "none";
                snprintf(rep->error, sizeof(rep->error), "%s", derr);
            }
            for (int n = 0; n < rep->needed_count; n++) {
                nameset_add(needed, rep->needed[n]);
            }
            if (rep->exports_sdl_main) eng.sdl_symbols = true;
            if (rep->exports_native_activity) eng.native_activity = true;
            /* Unity's libmain starts the game from Java through JNI_OnLoad; an app that only embeds Unity ("Unity as a Library",
             * Duolingo) ships a libmain without it, and is an ordinary app around it */
            if (!strcmp(file, "libmain.so") && !rep->exports_jni_onload) eng.unity_library = true;
            arm64_libs++;
            if (skipped) {
                arm64_unchecked++;
            } else if (strcmp(lib_status(rep), "ok") != 0) {
                arm64_trouble++;
            }
            write_library(&j, base_name(paths[p]), abi, file, e, rep, skipped);
        }
        tl_zip_close(&z);
    }
    tl_json_end_array(&j);
    bool na_manifest = false;
    if (eng.native_activity && !starts_native_activity(paths, count, &na_manifest)) eng.native_activity = false;
    /* An activity of the app's own that extends NativeActivity, with real Java behind it, runs on the Java runtime: its Java does
       part of the work (Inner Breeze downloads and checks its content bundles there), which the NativeActivity driver never runs.
       A tiny loader class (Alex vs Bus) or the platform's own activity (Open Golf, whose dex is unused) stays with the driver. */
    if (eng.native_activity && !na_manifest && dex_bytes > (64 << 10)) eng.native_activity = false;

    bool any_native = false;
    for (size_t i = 0; i < NABIS; i++) {
        any_native = any_native || abis[i];
    }

    const char *verdict;
    char summary[320];
    if (error[0]) {
        verdict = "unreadable";
        snprintf(summary, sizeof(summary), "Could not be read: %s", error);
    } else if (!manifest && dex_count == 0) {
        verdict = "unreadable";
        snprintf(summary, sizeof(summary), "This is not an app: it has no manifest and no code.");
    } else if (eng.capacitor || eng.cordova) {
        verdict = "web";
        snprintf(summary, sizeof(summary), "A %s web app: its pages and scripts run in Safari's engine, with Husk answering "
                 "the plugins it calls.", eng.capacitor ? "Capacitor" : "Cordova");
    } else if (!any_native) {
        verdict = "java";
        snprintf(summary, sizeof(summary), "No native code. Only the Java side of the "
                 "translation layer is needed to run it.");
    } else if (abis[ABI_ARM64] && arm64_trouble > 0 && engine_name(&eng) && !strncmp(engine_name(&eng), "Unity", 5)) {
        /* The native runtime (src/translation-layer-next) handles what the per-library check flags. */
        verdict = "native";
        snprintf(summary, sizeof(summary), "A Unity game: Husk's native runtime loads its %d arm64 libraries itself, "
                 "including the %d that use tricks the older loader could not handle.", arm64_libs, arm64_trouble);
    } else if (abis[ABI_ARM64] && arm64_trouble == 0 && arm64_unchecked > 0) {
        verdict = "native";
        snprintf(summary, sizeof(summary), "arm64 native code. %d of %d librar%s too large to be checked; "
                 "no problem was found in the rest.", arm64_unchecked, arm64_libs,
                 arm64_libs == 1 ? "y was" : "ies were");
    } else if (abis[ABI_ARM64] && arm64_trouble == 0) {
        verdict = "native";
        snprintf(summary, sizeof(summary), "arm64 native code, and every library maps "
                 "cleanly onto 16 KiB pages.");
    } else if (abis[ABI_ARM64]) {
        verdict = "nativeWithWork";
        snprintf(summary, sizeof(summary), "arm64 native code, but %d of %d librar%s "
                 "need%s extra work from the loader.", arm64_trouble, arm64_libs,
                 arm64_libs == 1 ? "y" : "ies", arm64_trouble == 1 ? "s" : "");
    } else if (abis[1] || abis[2]) {
        verdict = "native";
        snprintf(summary, sizeof(summary), "32-bit ARM native code. Husk translates it "
                 "to arm64 the same way it loads arm64 libraries.");
    } else {
        verdict = "noArm64";
        bool x86 = abis[3] || abis[4];
        if (x86) {
            snprintf(summary, sizeof(summary), "Native code for x86 only, which would "
                     "need an x86 translator such as FEXCore.");
        } else {
            snprintf(summary, sizeof(summary), "Native code, but none of it for ARM.");
        }
    }

    tl_json_key(&j, "ok");          tl_json_bool(&j, !error[0]);
    tl_json_key(&j, "error");       tl_json_string(&j, error[0] ? error : NULL);
    tl_json_key(&j, "verdict");     tl_json_string(&j, verdict);
    tl_json_key(&j, "summary");     tl_json_string(&j, summary);
    /* An app with code and no engine Husk knows by its libraries is an Android app: Husk's own Java runtime runs it */
    tl_json_key(&j, "engine");      tl_json_string(&j, engine_name(&eng) ? engine_name(&eng) : dex_count > 0 ? "Java" : NULL);
    tl_json_key(&j, "hasManifest"); tl_json_bool(&j, manifest);
    tl_json_key(&j, "dexCount");    tl_json_int(&j, dex_count);
    tl_json_key(&j, "dexBytes");    tl_json_int(&j, dex_bytes);
    tl_json_key(&j, "abis");
    tl_json_begin_array(&j);
    for (size_t i = 0; i < NABIS; i++) {
        if (abis[i]) tl_json_string(&j, kAbis[i]);
    }
    tl_json_end_array(&j);
    /* What the app's own libraries link against that it does not ship. */
    tl_json_key(&j, "systemLibraries");
    tl_json_begin_array(&j);
    if (needed && own) {
        for (int i = 0; i < needed->count; i++) {
            if (!nameset_has(own, needed->names[i])) tl_json_string(&j, needed->names[i]);
        }
    }
    tl_json_end_array(&j);
    tl_json_end_object(&j);

    free(own);
    free(needed);
    free(rep);
    return tl_json_finish(&j);
}

void *husk_tl_read_entry(const char *apk, const char *name, size_t limit,
                         size_t *out_len)
{
    *out_len = 0;
    tl_zip z;
    if (!tl_zip_open(&z, apk, NULL, 0)) {
        return NULL;
    }
    void *copy = NULL;
    const tl_zip_entry *e = tl_zip_find(&z, name);
    const uint8_t *data;
    size_t len;
    bool owned;
    if (e && tl_zip_data(&z, e, limit, &data, &len, &owned, NULL, 0)) {
        if (owned) {
            copy = (void *)data;
        } else if ((copy = malloc(len ? len : 1)) != NULL) {
            memcpy(copy, data, len);
        }
        if (copy) {
            *out_len = len;
        }
    }
    tl_zip_close(&z);
    return copy;
}

void husk_tl_free(void *p)
{
    free(p);
}
