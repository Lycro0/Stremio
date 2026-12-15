#pragma once
#include <stdint.h>
void OLEDLink(void);
void OLEDDisconnect(void);
int OLEDStatus(void);
void OLEDRun(void);
void OLEDUpdate(const char *details, const char *state, int64_t startMS, int64_t endMS);
void OLEDClear(void);
