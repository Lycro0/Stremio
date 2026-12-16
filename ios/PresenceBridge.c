// Main-thread adapter to the Discord Social SDK 1.11 iOS C ABI.
// The licensed framework is embedded in the signed app, never fetched at runtime.
#include "PresenceBridge.h"
#include <dlfcn.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const uint64_t appID = 1582453668991602903ULL;
typedef struct { void *opaque; } Handle;
typedef struct { uint8_t *ptr; size_t length; } Text;
typedef void (*Release)(void *);
typedef void (*Result)(Handle *, void *);
typedef void (*Auth)(Handle *, Text, Text, void *);
typedef void (*Token)(Handle *, Text, Text, int, int32_t, Text, void *);

#define API(X) \
 X(void, RunCallbacks, (void)) \
 X(void, Free, (void *)) \
 X(void, Client_Init, (Handle *)) \
 X(void, Client_SetApplicationId, (Handle *, uint64_t)) \
 X(void, Client_GetDefaultPresenceScopes, (Text *)) \
 X(void, Client_CreateAuthorizationCodeVerifier, (Handle *, Handle *)) \
 X(void, AuthorizationCodeVerifier_Challenge, (Handle *, Handle *)) \
 X(void, AuthorizationCodeVerifier_Verifier, (Handle *, Text *)) \
 X(void, AuthorizationCodeVerifier_Drop, (Handle *)) \
 X(void, AuthorizationCodeChallenge_Challenge, (Handle *, Text *)) \
 X(void, AuthorizationCodeChallenge_Drop, (Handle *)) \
 X(void, AuthorizationArgs_Init, (Handle *)) \
 X(void, AuthorizationArgs_SetClientId, (Handle *, uint64_t)) \
 X(void, AuthorizationArgs_SetScopes, (Handle *, Text)) \
 X(void, AuthorizationArgs_SetCodeChallenge, (Handle *, Handle *)) \
 X(void, AuthorizationArgs_Drop, (Handle *)) \
 X(void, Client_Authorize, (Handle *, Handle *, Auth, Release, void *)) \
 X(void, Client_GetToken, (Handle *, uint64_t, Text, Text, Text, Token, Release, void *)) \
 X(void, Client_UpdateToken, (Handle *, int, Text, Result, Release, void *)) \
 X(bool, ClientResult_Successful, (Handle *)) \
 X(void, ClientResult_Drop, (Handle *)) \
 X(void, Client_Connect, (Handle *)) \
 X(void, Client_Disconnect, (Handle *)) \
 X(int, Client_GetStatus, (Handle *)) \
 X(void, Activity_Init, (Handle *)) \
 X(void, Activity_Drop, (Handle *)) \
 X(void, Activity_SetName, (Handle *, Text)) \
 X(void, Activity_SetType, (Handle *, int)) \
 X(void, Activity_SetDetails, (Handle *, Text *)) \
 X(void, Activity_SetState, (Handle *, Text *)) \
 X(void, ActivityTimestamps_Init, (Handle *)) \
 X(void, ActivityTimestamps_SetStart, (Handle *, uint64_t)) \
 X(void, ActivityTimestamps_SetEnd, (Handle *, uint64_t)) \
 X(void, Activity_SetTimestamps, (Handle *, Handle *)) \
 X(void, ActivityTimestamps_Drop, (Handle *)) \
 X(void, Client_UpdateRichPresence, (Handle *, Handle *, Result, Release, void *)) \
 X(void, Client_ClearRichPresence, (Handle *))
// Optional: missing symbols disable the feature instead of the whole SDK.
#define OPTIONAL_API(X) \
 X(void, Client_RefreshToken, (Handle *, uint64_t, Text, Token, Release, void *)) \
 X(void, ActivityAssets_Init, (Handle *)) \
 X(void, ActivityAssets_Drop, (Handle *)) \
 X(void, ActivityAssets_SetLargeImage, (Handle *, Text *)) \
 X(void, ActivityAssets_SetLargeText, (Handle *, Text *)) \
 X(void, ActivityAssets_SetSmallImage, (Handle *, Text *)) \
 X(void, ActivityAssets_SetSmallText, (Handle *, Text *)) \
 X(void, Activity_SetAssets, (Handle *, Handle *))
#define DECLARE(ret, name, args) static ret (*name) args;
API(DECLARE)
OPTIONAL_API(DECLARE)

static Handle client;
static int phase;
static bool connecting;
static uintptr_t generation, publication;
static time_t deadline;
static void dropVerifier(void);
static bool loadSDK(void) {
    if (client.opaque) return true;
    void *lib = dlopen("@executable_path/Frameworks/discord_partner_sdk.framework/discord_partner_sdk", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return false;
#define BIND(ret, name, args) name = dlsym(lib, "Discord_" #name); if (!name) return false;
    API(BIND)
#define BIND_OPTIONAL(ret, name, args) name = dlsym(lib, "Discord_" #name);
    OPTIONAL_API(BIND_OPTIONAL)
    Client_Init(&client);
    if (!client.opaque) return false;
    Client_SetApplicationId(&client, appID);
    return true;
}
static Text textValue(const char *value) {
    return (Text){(uint8_t *)value, strlen(value)};
}
static bool success(Handle *result) {
    bool ok = ClientResult_Successful(result);
    ClientResult_Drop(result);
    return ok;
}
static void activated(Handle *result, void *user) {
    bool ok = success(result);
    if ((uintptr_t)user != generation) return;
    if (!ok) { phase = 3; return; }
    connecting = true;
    Client_Connect(&client);
}
// Latest credentials for Swift to persist (Keychain); handed over by OLEDTakeTokens.
static char tokenAccess[4096], tokenRefresh[4096];
static int tokenKind;
static int64_t tokenExpiresAt;
static bool tokenFresh;
static char resumeRefresh[4096];
static bool resumingWithAccess;
static void stash(Text access, Text refresh, int kind, int32_t expires) {
    if (!access.ptr || !refresh.ptr || access.length >= sizeof tokenAccess
        || refresh.length >= sizeof tokenRefresh) return;
    memcpy(tokenAccess, access.ptr, access.length); tokenAccess[access.length] = 0;
    memcpy(tokenRefresh, refresh.ptr, refresh.length); tokenRefresh[refresh.length] = 0;
    tokenKind = kind;
    tokenExpiresAt = (int64_t)time(NULL) + (expires > 0 ? expires : 0);
    tokenFresh = true;
}
static void exchanged(Handle *result, Text access, Text refresh, int kind,
                      int32_t expires, Text scopes, void *user) {
    bool ok = success(result);
    if ((uintptr_t)user == generation) {
        dropVerifier();
        resumingWithAccess = false;
        if (ok) {
            stash(access, refresh, kind, expires);
            Client_UpdateToken(&client, kind, access, activated, NULL, user);
        } else phase = 3;
    }
    Free(access.ptr); Free(refresh.ptr); Free(scopes.ptr);
}
// External-browser OAuth2 (PKCE). The SDK's in-app Client_Authorize used an
// embedded session that could pick up the wrong signed-in Discord account, so
// Swift opens the authorize URL in Safari / the Discord app and hands the code
// back through OLEDFinishLink. Only the verifier stays here.
static Text pendingVerifier;
static bool exchanging;
static void dropVerifier(void) {
    exchanging = false;
    if (pendingVerifier.ptr) Free(pendingVerifier.ptr);
    pendingVerifier = (Text){0};
}
static bool copyText(Text value, char *out, size_t capacity) {
    if (!value.ptr || value.length + 1 > capacity) return false;
    memcpy(out, value.ptr, value.length);
    out[value.length] = 0;
    return true;
}
int OLEDBeginLink(char *challengeOut, char *scopesOut, size_t capacity) {
    if (phase == 2 || phase == 4) return 0;
    if (!loadSDK()) { phase = 5; return 0; }
    ++generation;
    dropVerifier();
    connecting = false;
    Handle verifier = {0}, challenge = {0};
    Text scopes = {0}, code = {0};
    Client_GetDefaultPresenceScopes(&scopes);
    Client_CreateAuthorizationCodeVerifier(&client, &verifier);
    AuthorizationCodeVerifier_Verifier(&verifier, &pendingVerifier);
    AuthorizationCodeVerifier_Challenge(&verifier, &challenge);
    AuthorizationCodeChallenge_Challenge(&challenge, &code);
    bool ok = pendingVerifier.ptr && copyText(code, challengeOut, capacity)
           && copyText(scopes, scopesOut, capacity);
    AuthorizationCodeChallenge_Drop(&challenge);
    AuthorizationCodeVerifier_Drop(&verifier);
    Free(code.ptr); Free(scopes.ptr);
    if (!ok) { dropVerifier(); phase = 3; return 0; }
    phase = 1;
    deadline = time(NULL) + 300;
    return 1;
}
void OLEDFinishLink(const char *code, const char *redirect) {
    if (phase != 1 || exchanging || !pendingVerifier.ptr || !client.opaque) return;
    deadline = time(NULL) + 120;
    Client_GetToken(&client, appID, textValue(code), pendingVerifier, textValue(redirect),
                    exchanged, NULL, (void *)generation);
    exchanging = true;
}
void OLEDFailLink(void) {
    ++generation;
    dropVerifier();
    if (phase == 1) phase = 3;
}
static bool startRefresh(void) {
    resumingWithAccess = false;
    if (!Client_RefreshToken || !resumeRefresh[0]) return false;
    deadline = time(NULL) + 60;
    Client_RefreshToken(&client, appID, textValue(resumeRefresh), exchanged, NULL, (void *)generation);
    return true;
}
static void resumed(Handle *result, void *user) {
    bool ok = success(result);
    if ((uintptr_t)user != generation) return;
    if (ok) { connecting = true; Client_Connect(&client); }
    else if (!startRefresh()) phase = 3;
}
int OLEDResume(const char *access, const char *refresh, int kind, int64_t expiresAt) {
    if (phase == 1 || phase == 2 || phase == 4) return 0;
    if (!loadSDK()) { phase = 5; return 0; }
    size_t refreshLength = refresh ? strlen(refresh) : 0;
    if (refreshLength >= sizeof resumeRefresh) refreshLength = 0;
    memcpy(resumeRefresh, refresh ? refresh : "", refreshLength);
    resumeRefresh[refreshLength] = 0;
    ++generation;
    dropVerifier();
    connecting = false;
    phase = 1;
    deadline = time(NULL) + 30;
    if (access && access[0] && expiresAt > (int64_t)time(NULL) + 300) {
        resumingWithAccess = true;
        Client_UpdateToken(&client, kind, textValue(access), resumed, NULL, (void *)generation);
        return 1;
    }
    if (startRefresh()) return 1;
    phase = 3;
    return 0;
}
int OLEDTakeTokens(char *accessOut, char *refreshOut, size_t capacity, int *kindOut, int64_t *expiresAtOut) {
    if (!tokenFresh) return 0;
    size_t a = strlen(tokenAccess), r = strlen(tokenRefresh);
    if (a + 1 > capacity || r + 1 > capacity) return 0;
    memcpy(accessOut, tokenAccess, a + 1);
    memcpy(refreshOut, tokenRefresh, r + 1);
    *kindOut = tokenKind;
    *expiresAtOut = tokenExpiresAt;
    tokenFresh = false;
    return 1;
}
int OLEDStatus(void) { return phase; }
void OLEDRun(void) {
    if (!client.opaque) return;
    RunCallbacks();
    if (connecting && Client_GetStatus(&client) == 3) {
        if (phase != 4) phase = 2;
    } else if (phase == 2 || phase == 4) {
        phase = 1;
        deadline = time(NULL) + 60;
    } else if (phase == 1 && time(NULL) > deadline) {
        // Stored access token didn't connect: try the refresh token once.
        if (resumingWithAccess) {
            connecting = false;
            Client_Disconnect(&client);
            ++generation;
            if (startRefresh()) return;
        }
        OLEDDisconnect();
        phase = 3;
    }
}
void OLEDClear(void) {
    ++publication;
    if (phase == 2 || phase == 4) Client_ClearRichPresence(&client);
}
void OLEDDisconnect(void) {
    ++generation;
    dropVerifier();
    OLEDClear();
    if (client.opaque) Client_Disconnect(&client);
    phase = 0;
    connecting = false;
    resumingWithAccess = false;
}
static void published(Handle *result, void *user) {
    bool ok = success(result);
    if ((uintptr_t)user == publication && (phase == 2 || phase == 4))
        phase = ok ? 2 : 4;
}
static void setOptionalText(void (*setter)(Handle *, Text *), Handle *target, const char *value) {
    if (!setter || !value || !value[0]) return;
    Text text = textValue(value);
    setter(target, &text);
}
void OLEDUpdateRich(const char *name, const char *details, const char *state,
                    const char *largeImage, const char *largeText, const char *smallImage,
                    const char *smallText, int64_t startMS, int64_t endMS) {
    if (phase != 2 && phase != 4) return;
    Handle activity = {0};
    Activity_Init(&activity);
    Activity_SetName(&activity, textValue(name && name[0] ? name : "Stremio"));
    Activity_SetType(&activity, 3); // Watching
    Text title = textValue(details ? details : ""), status = textValue(state ? state : "");
    Activity_SetDetails(&activity, &title);
    Activity_SetState(&activity, &status);
    if (ActivityAssets_Init && ActivityAssets_Drop && Activity_SetAssets) {
        Handle assets = {0};
        ActivityAssets_Init(&assets);
        setOptionalText(ActivityAssets_SetLargeImage, &assets, largeImage);
        setOptionalText(ActivityAssets_SetLargeText, &assets, largeText);
        setOptionalText(ActivityAssets_SetSmallImage, &assets, smallImage);
        setOptionalText(ActivityAssets_SetSmallText, &assets, smallText);
        Activity_SetAssets(&activity, &assets);
        ActivityAssets_Drop(&assets);
    }
    if (startMS > 0 || endMS > 0) {
        Handle times = {0};
        ActivityTimestamps_Init(&times);
        if (startMS > 0) ActivityTimestamps_SetStart(&times, (uint64_t)startMS);
        if (endMS > startMS) ActivityTimestamps_SetEnd(&times, (uint64_t)endMS);
        Activity_SetTimestamps(&activity, &times);
        ActivityTimestamps_Drop(&times);
    }
    Client_UpdateRichPresence(&client, &activity, published, NULL, (void *)++publication);
    Activity_Drop(&activity);
}
void OLEDUpdate(const char *details, const char *state, int64_t startMS, int64_t endMS) {
    OLEDUpdateRich("Stremio", details, state, "", "", "", "", startMS, endMS);
}
