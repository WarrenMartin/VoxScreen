#ifndef VOXSCREEN_INTERNAL_H
#define VOXSCREEN_INTERNAL_H

#import <Foundation/Foundation.h>
#include "voxscreen_bridge.h"

// Internal hooks between capture_engine.m and app_ui.m (always invoked on main queue).
void vs_internal_ui_set_sources(const VsSourceItem *items, uint32_t count);
void vs_internal_ui_set_mics(const VsMicItem *items, uint32_t count);

#endif // VOXSCREEN_INTERNAL_H
