#ifndef VOXSCREEN_WIN_INTERNAL_H
#define VOXSCREEN_WIN_INTERNAL_H

#include <windows.h>
#include <stdint.h>
#include <string>

#include "voxscreen_bridge.h"

// Internal hooks between capture_engine_win.cpp and app_ui_win.cpp.
void vs_win_ui_set_sources(const VsSourceItem *items, uint32_t count);
void vs_win_ui_set_mics(const VsMicItem *items, uint32_t count);
HWND vs_win_get_main_hwnd(void);

// Shared UTF-8 <-> UTF-16 helpers for Windows native files.
std::wstring vs_utf8_to_wide(const char *utf8);
std::string vs_wide_to_utf8(const wchar_t *wide);
void vs_copy_utf8(const std::string &src, char *dst, size_t dstLen);

#endif // VOXSCREEN_WIN_INTERNAL_H
