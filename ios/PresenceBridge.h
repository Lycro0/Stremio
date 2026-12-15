#pragma once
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
