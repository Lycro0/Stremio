#ifndef LYCRO_PRESENCE_BRIDGE_H
#define LYCRO_PRESENCE_BRIDGE_H
#include <stdint.h>
#include <stddef.h>
int OLEDBeginLink(char *challengeOut, char *scopesOut, size_t capacity);
void OLEDFinishLink(const char *code, const char *redirect);
void OLEDFailLink(void);
void OLEDDisconnect(void);
int OLEDStatus(void);
void OLEDRun(void);
void OLEDUpdate(const char *details, const char *state, int64_t startMS, int64_t endMS);
void OLEDClear(void);
// Silent relink from stored credentials. Uses the access token while it is valid,
// otherwise (or if that fails) exchanges the refresh token. Returns 1 if started.
int OLEDResume(const char *access, const char *refresh, int kind, int64_t expiresAt);
// Copies the newest token pair once after every successful exchange/refresh. Returns 1 when new.
int OLEDTakeTokens(char *accessOut, char *refreshOut, size_t capacity, int *kindOut, int64_t *expiresAtOut);
// Rich presence with assets. largeImage may be an https URL or an asset key; empty strings are skipped.
void OLEDUpdateRich(const char *name, const char *details, const char *state,
                    const char *largeImage, const char *largeText, const char *smallImage,
                    const char *smallText, int64_t startMS, int64_t endMS);

#endif
