#ifndef MAC_APP_BRIDGING_HEADER_H
#define MAC_APP_BRIDGING_HEADER_H

#include <SDL.h>
#include "xsystem4_main.h"
#include "modifier_api.h"
#include "EnginePlatformMac.h"

void savedata_flush_on_background(void);
void savedata_set_skip_global_flush_on_exit(bool skip);

#endif /* MAC_APP_BRIDGING_HEADER_H */
