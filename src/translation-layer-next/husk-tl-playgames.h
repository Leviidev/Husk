/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * Google Play Games for the translation layer's games, signed in with the person's own Google account.
 *
 * On a phone, Play services signs a game in: it asks Google for a token in the game's name (its package and signing
 * certificate) with the account on the phone, and reads the player that account is in that game from the Play Games API. Husk's
 * app does the same with the account signed in to its Store (Play/PlayGamesSignIn.swift), and the runtime answers the game's Play
 * Games calls from that (husk-tl-jni-gms.c), on Husk's Java runtime (Unity 6, Java apps) and for the engines whose Java Husk
 * answers itself. A game that saves online under its player id (Idling to Rule the Gods) then finds the same saves it has on
 * Android.
 */
#ifndef HUSK_TL_PLAYGAMES_H
#define HUSK_TL_PLAYGAMES_H

#include <stdbool.h>

/*
 * The app's side. `op` is what is asked:
 *   "signin"     -- the player. Answer: "<playerId>\n<displayName>\n<iconUrl>\n<hiResUrl>\n<title>", or "!<why not>".
 *                   `flag` is 1 when the game asked to sign in (its signIn()), 0 for every quiet check. Only 1 may make the
 *                   account's first Play Games profile.
 *   "servercode" -- a server auth code for the game's own server: `arg` is the server's OAuth client id, `arg2` the scopes
 *                   (space separated, empty for Play Games' own). Answer: the code, or "!<why>". `flag` is 1 when the game
 *                   asked for a new refresh token (forceRefreshToken); the app does not pass that on to Google.
 * `package` and `apk` are the game's package name and its (base) APK, whose signing certificate tells Google which game it is;
 * either may be NULL when the runtime does not know them (the app then uses the game it opened). The answer is malloc'd (the
 * caller frees it); NULL means no answer.
 *
 * The call waits for Google, on the thread the game called from -- for Unity's C# the one that draws, so the picture can stand
 * still meanwhile. The waits are bounded. "signin": about 3 s when Husk knows this account's player in the game from an earlier
 * sign-in, and then answers with that one; about 20 s when it does not, and then NULL: signed out for this call. NULL also comes
 * when Google cannot be reached. For half a minute after either, quiet checks get NULL at once; the next one after that asks
 * again. The second wait is longer because a game told "signed out" too early may start a new game over the online save.
 * "servercode": about 20 s, then "!<why>".
 */
typedef char *(*husk_pgs_host_fn)(const char *op, const char *package, const char *apk, const char *arg, const char *arg2, int flag);
void husk_pgs_set_host(husk_pgs_host_fn fn);

/* The runtime's side. The game being started (husk-tl-unity-app.c), then what the host answers for it (malloc'd, or NULL). */
void tl_pgs_set_game(const char *package, const char *apk);
char *tl_pgs_ask(const char *op, const char *arg, const char *arg2, int flag);

/* The player, from a "signin" answer. False (and a reason in `why`, if given) when there is none. */
typedef struct tl_pgs_player {
    char id[128], name[128], icon[512], hires[512], title[128];
} tl_pgs_player;
bool tl_pgs_parse_player(const char *answer, tl_pgs_player *out, char *why, unsigned why_size);

#endif
