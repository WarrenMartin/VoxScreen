#include "voxscreen_win_internal.h"

#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

namespace {

constexpr UINT WM_VS_TRAY = WM_APP + 1;
constexpr UINT WM_VS_REFRESH = WM_APP + 2;
constexpr UINT WM_VS_SOURCES_UPDATED = WM_APP + 3;
constexpr UINT WM_VS_MICS_UPDATED = WM_APP + 4;
constexpr UINT_PTR TIMER_POLL_ID = 1001;
constexpr int HOTKEY_START_ID = 5001;
constexpr int HOTKEY_PAUSE_ID = 5002;

// Control IDs
constexpr int IDC_SOURCE_COMBO = 201;
constexpr int IDC_REFRESH_BTN = 202;
constexpr int IDC_SYS_AUDIO_CHK = 203;
constexpr int IDC_MIC_CHK = 204;
constexpr int IDC_RECORD_BTN = 205;
constexpr int IDC_MORE_BTN = 206;
constexpr int IDC_OPEN_FOLDER_BTN = 207;
constexpr int IDC_MIC_COMBO = 208;
constexpr int IDC_AUDIO_MODE_COMBO = 209;
constexpr int IDC_FPS_COMBO = 210;
constexpr int IDC_AUTO_TRANSCRIBE_CHK = 211;
constexpr int IDC_CHANGE_DIR_BTN = 212;
constexpr int IDC_OUTPUT_DIR_LBL = 213;
constexpr int IDC_STATUS_LBL = 214;

// Tray Menu IDs
constexpr UINT IDM_START = 3001;
constexpr UINT IDM_STOP = 3002;
constexpr UINT IDM_PAUSE = 3003;
constexpr UINT IDM_TOGGLE_SYS = 3004;
constexpr UINT IDM_TOGGLE_MIC = 3005;
constexpr UINT IDM_TOGGLE_TRANSCRIBE = 3006;
constexpr UINT IDM_REFRESH_SOURCES = 3007;
constexpr UINT IDM_OPEN_LAST_REC = 3008;
constexpr UINT IDM_TRANSCRIBE_LAST = 3009;
constexpr UINT IDM_OPEN_LAST_TX = 3010;
constexpr UINT IDM_OPEN_FOLDER = 3011;
constexpr UINT IDM_SHOW_SETTINGS = 3012;
constexpr UINT IDM_PRIVACY_MIC = 3013;
constexpr UINT IDM_PRIVACY_SPEECH = 3014;
constexpr UINT IDM_QUIT = 3015;
constexpr UINT IDM_SOURCE_BASE = 4000;

constexpr COLORREF COL_BG = RGB(28, 30, 36);
constexpr COLORREF COL_PANEL = RGB(38, 41, 50);
constexpr COLORREF COL_TEXT = RGB(240, 242, 248);
constexpr COLORREF COL_SUBTEXT = RGB(158, 166, 182);
constexpr COLORREF COL_CRIMSON = RGB(225, 38, 62);
constexpr COLORREF COL_CRIMSON_PRESSED = RGB(190, 24, 48);

HWND g_hwnd = nullptr;
HFONT g_fontNormal = nullptr;
HFONT g_fontBold = nullptr;
HFONT g_fontSmall = nullptr;
HBRUSH g_bgBrush = nullptr;

HICON g_iconIdle = nullptr;
HICON g_iconRecording = nullptr;
HICON g_iconPaused = nullptr;
NOTIFYICONDATAW g_nid{};
bool g_trayAdded = false;

bool g_advancedExpanded = false;
uint32_t g_lastStatus = 999;
bool g_syncingControls = false;

float g_sysLevel = 0.0f;
float g_sysPeak = 0.0f;
bool g_sysEnabled = true;
float g_micLevel = 0.0f;
float g_micPeak = 0.0f;
bool g_micEnabled = true;

RECT g_sysMeterRect{194, 80, 344, 90};
RECT g_micMeterRect{194, 108, 344, 118};

// Controls
HWND g_sourceCombo = nullptr;
HWND g_refreshBtn = nullptr;
HWND g_sysChk = nullptr;
HWND g_micChk = nullptr;
HWND g_recordBtn = nullptr;
HWND g_moreBtn = nullptr;
HWND g_openFolderBtn = nullptr;
HWND g_micLabel = nullptr;
HWND g_micCombo = nullptr;
HWND g_modeLabel = nullptr;
HWND g_modeCombo = nullptr;
HWND g_fpsLabel = nullptr;
HWND g_fpsCombo = nullptr;
HWND g_transcribeChk = nullptr;
HWND g_outputDirLbl = nullptr;
HWND g_changeDirBtn = nullptr;
HWND g_statusLbl = nullptr;

std::mutex g_dataMu;
std::vector<VsSourceItem> g_sources;
std::vector<VsMicItem> g_mics;

std::wstring format_duration_w(uint64_t elapsedMs) {
    uint64_t totalSec = elapsedMs / 1000;
    uint64_t mins = totalSec / 60;
    uint64_t secs = totalSec % 60;
    wchar_t buf[32];
    swprintf(buf, 32, L"%02llu:%02llu", static_cast<unsigned long long>(mins), static_cast<unsigned long long>(secs));
    return std::wstring(buf);
}

// Procedurally render a crisp 32-bit ARGB VoxScreen tray/window icon.
HICON create_voxscreen_icon(int size, uint8_t ringR, uint8_t ringG, uint8_t ringB, uint8_t dotR, uint8_t dotG, uint8_t dotB) {
    BITMAPV5HEADER bi{};
    bi.bV5Size = sizeof(BITMAPV5HEADER);
    bi.bV5Width = size;
    bi.bV5Height = -size;
    bi.bV5Planes = 1;
    bi.bV5BitCount = 32;
    bi.bV5Compression = BI_BITFIELDS;
    bi.bV5RedMask = 0x00FF0000;
    bi.bV5GreenMask = 0x0000FF00;
    bi.bV5BlueMask = 0x000000FF;
    bi.bV5AlphaMask = 0xFF000000;

    void *bits = nullptr;
    HDC hdc = GetDC(nullptr);
    HBITMAP colorBmp = CreateDIBSection(hdc, reinterpret_cast<BITMAPINFO *>(&bi), DIB_RGB_COLORS, &bits, nullptr, 0);
    ReleaseDC(nullptr, hdc);
    if (!colorBmp || !bits) {
        return LoadIconW(nullptr, IDI_APPLICATION);
    }

    auto *px = static_cast<uint32_t *>(bits);
    const double c = (size - 1) * 0.5;
    const double outerR = size * 0.44;
    const double ringOuter = size * 0.37;
    const double ringInner = size * 0.28;
    const double dotRMax = size * 0.19;

    for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
            double dx = x - c;
            double dy = y - c;
            double dist = std::sqrt(dx * dx + dy * dy);
            uint8_t r = 0, g = 0, b = 0, a = 0;

            if (dist <= outerR) {
                r = 22; g = 25; b = 38; a = 245;
            }
            if (dist >= ringInner && dist <= ringOuter) {
                r = ringR; g = ringG; b = ringB; a = 255;
            }
            if (dist <= dotRMax) {
                r = dotR; g = dotG; b = dotB; a = 255;
            }
            // Premultiplied BGRA
            uint32_t pr = (static_cast<uint32_t>(r) * a) / 255;
            uint32_t pg = (static_cast<uint32_t>(g) * a) / 255;
            uint32_t pb = (static_cast<uint32_t>(b) * a) / 255;
            px[y * size + x] = (static_cast<uint32_t>(a) << 24) | (pr << 16) | (pg << 8) | pb;
        }
    }

    HBITMAP maskBmp = CreateBitmap(size, size, 1, 1, nullptr);
    ICONINFO ii{};
    ii.fIcon = TRUE;
    ii.hbmMask = maskBmp;
    ii.hbmColor = colorBmp;
    HICON icon = CreateIconIndirect(&ii);
    DeleteObject(colorBmp);
    DeleteObject(maskBmp);
    return icon ? icon : LoadIconW(nullptr, IDI_APPLICATION);
}

void draw_level_meter(HDC hdc, const RECT &rc, float level, float peak, bool enabled) {
    HBRUSH trackBrush = CreateSolidBrush(RGB(48, 52, 64));
    FillRect(hdc, &rc, trackBrush);
    DeleteObject(trackBrush);

    if (!enabled) {
        return;
    }

    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    if (w <= 2 || h <= 2) return;

    float clampedLvl = std::clamp(level, 0.0f, 1.0f);
    float clampedPk = std::clamp(peak, 0.0f, 1.0f);

    if (clampedLvl > 0.01f) {
        int fillW = std::max(2, static_cast<int>(w * clampedLvl));
        int greenEnd = static_cast<int>(w * 0.68);
        int yellowEnd = static_cast<int>(w * 0.88);

        int gW = std::min(fillW, greenEnd);
        if (gW > 0) {
            RECT r{rc.left, rc.top, rc.left + gW, rc.bottom};
            HBRUSH b = CreateSolidBrush(RGB(52, 211, 122));
            FillRect(hdc, &r, b);
            DeleteObject(b);
        }
        if (fillW > greenEnd) {
            int yW = std::min(fillW, yellowEnd) - greenEnd;
            if (yW > 0) {
                RECT r{rc.left + greenEnd, rc.top, rc.left + greenEnd + yW, rc.bottom};
                HBRUSH b = CreateSolidBrush(RGB(245, 198, 46));
                FillRect(hdc, &r, b);
                DeleteObject(b);
            }
        }
        if (fillW > yellowEnd) {
            RECT r{rc.left + yellowEnd, rc.top, rc.left + fillW, rc.bottom};
            HBRUSH b = CreateSolidBrush(RGB(248, 72, 72));
            FillRect(hdc, &r, b);
            DeleteObject(b);
        }
    }

    if (clampedPk > 0.02f) {
        int peakX = rc.left + std::min(w - 2, static_cast<int>(w * clampedPk));
        RECT pr{peakX, rc.top, peakX + 2, rc.bottom};
        HBRUSH wb = CreateSolidBrush(RGB(245, 245, 250));
        FillRect(hdc, &pr, wb);
        DeleteObject(wb);
    }
}

void show_settings_window() {
    if (!g_hwnd) return;
    ShowWindow(g_hwnd, SW_SHOW);
    SetForegroundWindow(g_hwnd);
    vs_rust_set_preview_monitor(true);
    vs_ui_refresh_sources_async();
}

void hide_settings_window() {
    if (!g_hwnd) return;
    ShowWindow(g_hwnd, SW_HIDE);
    vs_rust_set_preview_monitor(false);
}

void apply_window_layout() {
    if (!g_hwnd) return;
    const int clientW = 368;
    const int clientH = g_advancedExpanded ? 396 : 246;

    RECT wr{0, 0, clientW, clientH};
    AdjustWindowRectEx(&wr, static_cast<DWORD>(GetWindowLongPtrW(g_hwnd, GWL_STYLE)), FALSE,
                       static_cast<DWORD>(GetWindowLongPtrW(g_hwnd, GWL_EXSTYLE)));
    SetWindowPos(g_hwnd, nullptr, 0, 0, wr.right - wr.left, wr.bottom - wr.top, SWP_NOMOVE | SWP_NOZORDER);

    const int advShow = g_advancedExpanded ? SW_SHOW : SW_HIDE;
    ShowWindow(g_micLabel, advShow);
    ShowWindow(g_micCombo, advShow);
    ShowWindow(g_modeLabel, advShow);
    ShowWindow(g_modeCombo, advShow);
    ShowWindow(g_fpsLabel, advShow);
    ShowWindow(g_fpsCombo, advShow);
    ShowWindow(g_transcribeChk, advShow);
    ShowWindow(g_outputDirLbl, advShow);
    ShowWindow(g_changeDirBtn, advShow);

    SetWindowTextW(g_moreBtn, g_advancedExpanded ? L"Hide Options" : L"More Options...");
    MoveWindow(g_statusLbl, 16, clientH - 26, clientW - 32, 18, TRUE);
    InvalidateRect(g_hwnd, nullptr, TRUE);
}

void populate_source_combo() {
    if (!g_sourceCombo) return;
    VsUiSnapshot snap{};
    vs_rust_get_snapshot(&snap);

    std::vector<VsSourceItem> list;
    {
        std::lock_guard<std::mutex> lk(g_dataMu);
        list = g_sources;
    }

    g_syncingControls = true;
    SendMessageW(g_sourceCombo, CB_RESETCONTENT, 0, 0);
    int selIdx = 0;
    for (size_t i = 0; i < list.size(); ++i) {
        std::wstring title = vs_utf8_to_wide(list[i].title);
        SendMessageW(g_sourceCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(title.c_str()));
        if (list[i].kind == snap.selected_source_kind && list[i].source_id == snap.selected_source_id) {
            selIdx = static_cast<int>(i);
        }
    }
    if (!list.empty()) {
        SendMessageW(g_sourceCombo, CB_SETCURSEL, static_cast<WPARAM>(selIdx), 0);
    }
    g_syncingControls = false;
}

void populate_mic_combo() {
    if (!g_micCombo) return;
    VsUiSnapshot snap{};
    vs_rust_get_snapshot(&snap);

    std::vector<VsMicItem> list;
    {
        std::lock_guard<std::mutex> lk(g_dataMu);
        list = g_mics;
    }

    g_syncingControls = true;
    SendMessageW(g_micCombo, CB_RESETCONTENT, 0, 0);
    int selIdx = 0;
    for (size_t i = 0; i < list.size(); ++i) {
        std::wstring name = vs_utf8_to_wide(list[i].name);
        SendMessageW(g_micCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(name.c_str()));
        if (strcmp(list[i].device_id, snap.selected_mic_id) == 0) {
            selIdx = static_cast<int>(i);
        }
    }
    if (!list.empty()) {
        SendMessageW(g_micCombo, CB_SETCURSEL, static_cast<WPARAM>(selIdx), 0);
    }
    g_syncingControls = false;
}

void refresh_ui_from_rust() {
    if (!g_hwnd) return;
    VsUiSnapshot snap{};
    vs_rust_get_snapshot(&snap);

    const bool isIdle = (snap.status == VS_STATUS_IDLE || snap.status == VS_STATUS_ERROR);
    const bool isRecording = (snap.status == VS_STATUS_RECORDING);
    const bool isPaused = (snap.status == VS_STATUS_PAUSED);
    const bool isPreparing = (snap.status == VS_STATUS_PREPARING);
    const bool isFinalizing = (snap.status == VS_STATUS_FINALIZING);

    if ((isPreparing || isRecording || isPaused) && IsWindowVisible(g_hwnd)) {
        hide_settings_window();
    }
    if (snap.status == VS_STATUS_ERROR && g_lastStatus != VS_STATUS_ERROR) {
        show_settings_window();
    }

    // Update tray tooltip & icon
    if (g_trayAdded) {
        std::wstring tip = L"VoxScreen — Click to Record";
        HICON targetIcon = g_iconIdle;
        if (isRecording) {
            tip = L"VoxScreen — Recording " + format_duration_w(snap.elapsed_ms);
            targetIcon = g_iconRecording;
        } else if (isPaused) {
            tip = L"VoxScreen — Paused " + format_duration_w(snap.elapsed_ms);
            targetIcon = g_iconPaused;
        } else if (isFinalizing) {
            tip = L"VoxScreen — Saving...";
        } else if (snap.is_transcribing) {
            tip = L"VoxScreen — Transcribing...";
        }

        g_nid.hIcon = targetIcon;
        wcsncpy_s(g_nid.szTip, tip.c_str(), _TRUNCATE);
        Shell_NotifyIconW(NIM_MODIFY, &g_nid);
    }

    if (IsWindowVisible(g_hwnd)) {
        g_syncingControls = true;
        SendMessageW(g_sysChk, BM_SETCHECK, snap.capture_system_audio ? BST_CHECKED : BST_UNCHECKED, 0);
        SendMessageW(g_micChk, BM_SETCHECK, snap.capture_microphone ? BST_CHECKED : BST_UNCHECKED, 0);
        SendMessageW(g_transcribeChk, BM_SETCHECK, snap.auto_transcribe ? BST_CHECKED : BST_UNCHECKED, 0);
        SendMessageW(g_modeCombo, CB_SETCURSEL, (snap.audio_mode == VS_AUDIO_MODE_SEPARATE) ? 1 : 0, 0);
        SendMessageW(g_fpsCombo, CB_SETCURSEL, (snap.fps == 30) ? 0 : 1, 0);
        EnableWindow(g_micCombo, isIdle && snap.capture_microphone ? TRUE : FALSE);
        EnableWindow(g_transcribeChk, isIdle ? TRUE : FALSE);
        g_syncingControls = false;

        std::wstring saveText = L"Save: " + vs_utf8_to_wide(snap.output_dir);
        SetWindowTextW(g_outputDirLbl, saveText.c_str());

        std::wstring statusText = vs_utf8_to_wide(snap.status_message);
        SetWindowTextW(g_statusLbl, statusText.c_str());

        bool meterChanged =
            std::fabs(g_sysLevel - snap.system_level) > 0.005f ||
            std::fabs(g_sysPeak - snap.system_peak) > 0.005f ||
            g_sysEnabled != snap.capture_system_audio ||
            std::fabs(g_micLevel - snap.mic_level) > 0.005f ||
            std::fabs(g_micPeak - snap.mic_peak) > 0.005f ||
            g_micEnabled != snap.capture_microphone;

        if (meterChanged) {
            g_sysLevel = snap.system_level;
            g_sysPeak = snap.system_peak;
            g_sysEnabled = snap.capture_system_audio;
            g_micLevel = snap.mic_level;
            g_micPeak = snap.mic_peak;
            g_micEnabled = snap.capture_microphone;
            InvalidateRect(g_hwnd, &g_sysMeterRect, FALSE);
            InvalidateRect(g_hwnd, &g_micMeterRect, FALSE);
        }
    }

    g_lastStatus = snap.status;
}

void show_tray_context_menu(HWND hwnd) {
    VsUiSnapshot snap{};
    vs_rust_get_snapshot(&snap);

    const bool isIdle = (snap.status == VS_STATUS_IDLE || snap.status == VS_STATUS_ERROR);
    const bool isRecording = (snap.status == VS_STATUS_RECORDING);
    const bool isPaused = (snap.status == VS_STATUS_PAUSED);
    const bool hasLastRec = (snap.last_recording_path[0] != '\0');
    const bool hasLastTx = (snap.last_transcript_path[0] != '\0');

    HMENU menu = CreatePopupMenu();
    if (!menu) return;

    if (isRecording || isPaused) {
        std::wstring stopTitle = L"Stop Recording (" + format_duration_w(snap.elapsed_ms) + L")";
        AppendMenuW(menu, MF_STRING, IDM_STOP, (stopTitle + L"\tCtrl+Shift+R").c_str());
        AppendMenuW(menu, MF_STRING, IDM_PAUSE, isPaused ? L"Resume Recording\tCtrl+Shift+P" : L"Pause Recording\tCtrl+Shift+P");
    } else if (isIdle) {
        AppendMenuW(menu, MF_STRING, IDM_START, L"Start/Stop Recording\tCtrl+Shift+R");
    } else {
        AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, L"Working...");
    }

    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

    UINT idleFlag = isIdle ? MF_ENABLED : MF_GRAYED;
    AppendMenuW(menu, MF_STRING | idleFlag | (snap.capture_system_audio ? MF_CHECKED : 0),
                IDM_TOGGLE_SYS, L"Internal / Meeting Audio");
    AppendMenuW(menu, MF_STRING | idleFlag | (snap.capture_microphone ? MF_CHECKED : 0),
                IDM_TOGGLE_MIC, L"External Microphone");
    AppendMenuW(menu, MF_STRING | idleFlag | (snap.auto_transcribe ? MF_CHECKED : 0),
                IDM_TOGGLE_TRANSCRIBE, L"Auto-Transcribe (.txt && .srt)");

    // Capture Source submenu
    HMENU srcSub = CreatePopupMenu();
    if (srcSub) {
        std::vector<VsSourceItem> list;
        {
            std::lock_guard<std::mutex> lk(g_dataMu);
            list = g_sources;
        }
        for (size_t i = 0; i < list.size() && i < 64; ++i) {
            bool selected = (list[i].kind == snap.selected_source_kind && list[i].source_id == snap.selected_source_id);
            std::wstring title = vs_utf8_to_wide(list[i].title);
            AppendMenuW(srcSub, MF_STRING | (selected ? MF_CHECKED : 0), IDM_SOURCE_BASE + static_cast<UINT>(i), title.c_str());
        }
        AppendMenuW(srcSub, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(srcSub, MF_STRING, IDM_REFRESH_SOURCES, L"Refresh List");
        AppendMenuW(menu, MF_POPUP | idleFlag, reinterpret_cast<UINT_PTR>(srcSub), L"Capture Source");
    }

    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING | (hasLastRec ? MF_ENABLED : MF_GRAYED), IDM_OPEN_LAST_REC, L"Reveal Last Recording in Explorer");
    AppendMenuW(menu, MF_STRING | ((hasLastRec && isIdle && !snap.is_transcribing) ? MF_ENABLED : MF_GRAYED),
                IDM_TRANSCRIBE_LAST, snap.is_transcribing ? L"Transcribing Last Recording..." : L"Transcribe Last Recording");
    AppendMenuW(menu, MF_STRING | (hasLastTx ? MF_ENABLED : MF_GRAYED), IDM_OPEN_LAST_TX, L"Reveal Last Transcript in Explorer");
    AppendMenuW(menu, MF_STRING, IDM_OPEN_FOLDER, L"Open Recordings Folder");
    AppendMenuW(menu, MF_STRING | idleFlag, IDM_SHOW_SETTINGS, L"Settings && Options...");

    HMENU privSub = CreatePopupMenu();
    if (privSub) {
        AppendMenuW(privSub, MF_STRING, IDM_PRIVACY_MIC, L"Microphone Privacy Settings...");
        AppendMenuW(privSub, MF_STRING, IDM_PRIVACY_SPEECH, L"Speech Settings...");
        AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(privSub), L"Windows Settings");
    }

    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, IDM_QUIT, L"Quit VoxScreen");

    POINT pt{};
    GetCursorPos(&pt);
    SetForegroundWindow(hwnd);
    TrackPopupMenu(menu, TPM_RIGHTALIGN | TPM_BOTTOMALIGN | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd, nullptr);
    PostMessageW(hwnd, WM_NULL, 0, 0);
    DestroyMenu(menu);
}

void create_window_controls(HWND hwnd) {
    auto setFont = [](HWND ctl, HFONT f) {
        SendMessageW(ctl, WM_SETFONT, reinterpret_cast<WPARAM>(f), TRUE);
    };

    HWND srcLbl = CreateWindowExW(0, L"STATIC", L"Screen / Window", WS_CHILD | WS_VISIBLE,
                                  16, 12, 336, 16, hwnd, nullptr, nullptr, nullptr);
    setFont(srcLbl, g_fontSmall);

    g_sourceCombo = CreateWindowExW(0, L"COMBOBOX", nullptr,
                                    WS_CHILD | WS_VISIBLE | CBS_DROPDOWNLIST | WS_VSCROLL,
                                    16, 30, 298, 220, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_SOURCE_COMBO)), nullptr, nullptr);
    setFont(g_sourceCombo, g_fontNormal);

    g_refreshBtn = CreateWindowExW(0, L"BUTTON", L"↻", WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
                                   320, 30, 32, 24, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_REFRESH_BTN)), nullptr, nullptr);
    setFont(g_refreshBtn, g_fontNormal);

    g_sysChk = CreateWindowExW(0, L"BUTTON", L"Internal / Meeting Audio", WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX,
                               16, 74, 172, 20, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_SYS_AUDIO_CHK)), nullptr, nullptr);
    setFont(g_sysChk, g_fontNormal);

    g_micChk = CreateWindowExW(0, L"BUTTON", L"External Microphone", WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX,
                               16, 102, 172, 20, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_MIC_CHK)), nullptr, nullptr);
    setFont(g_micChk, g_fontNormal);

    g_recordBtn = CreateWindowExW(0, L"BUTTON", L"Start Recording", WS_CHILD | WS_VISIBLE | BS_OWNERDRAW,
                                  16, 136, 336, 36, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_RECORD_BTN)), nullptr, nullptr);
    setFont(g_recordBtn, g_fontBold);

    HWND hint = CreateWindowExW(0, L"STATIC", L"Hides automatically — stop or pause from the system tray",
                                WS_CHILD | WS_VISIBLE, 16, 178, 336, 16, hwnd, nullptr, nullptr, nullptr);
    setFont(hint, g_fontSmall);

    g_moreBtn = CreateWindowExW(0, L"BUTTON", L"More Options...", WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
                                16, 198, 120, 24, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_MORE_BTN)), nullptr, nullptr);
    setFont(g_moreBtn, g_fontSmall);

    g_openFolderBtn = CreateWindowExW(0, L"BUTTON", L"Recordings Folder", WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
                                      226, 198, 126, 24, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_OPEN_FOLDER_BTN)), nullptr, nullptr);
    setFont(g_openFolderBtn, g_fontSmall);

    // Collapsible Advanced Controls
    g_micLabel = CreateWindowExW(0, L"STATIC", L"Mic:", WS_CHILD, 16, 238, 36, 18, hwnd, nullptr, nullptr, nullptr);
    setFont(g_micLabel, g_fontSmall);

    g_micCombo = CreateWindowExW(0, L"COMBOBOX", nullptr, WS_CHILD | CBS_DROPDOWNLIST | WS_VSCROLL,
                                 54, 234, 298, 180, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_MIC_COMBO)), nullptr, nullptr);
    setFont(g_micCombo, g_fontSmall);

    g_modeLabel = CreateWindowExW(0, L"STATIC", L"Audio:", WS_CHILD, 16, 272, 42, 18, hwnd, nullptr, nullptr, nullptr);
    setFont(g_modeLabel, g_fontSmall);

    g_modeCombo = CreateWindowExW(0, L"COMBOBOX", nullptr, WS_CHILD | CBS_DROPDOWNLIST,
                                  60, 268, 168, 120, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_AUDIO_MODE_COMBO)), nullptr, nullptr);
    setFont(g_modeCombo, g_fontSmall);
    SendMessageW(g_modeCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"Mixed (.mp4)"));
    SendMessageW(g_modeCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"Separate Tracks (.mp4)"));
    SendMessageW(g_modeCombo, CB_SETCURSEL, 0, 0);

    g_fpsLabel = CreateWindowExW(0, L"STATIC", L"FPS:", WS_CHILD, 238, 272, 30, 18, hwnd, nullptr, nullptr, nullptr);
    setFont(g_fpsLabel, g_fontSmall);

    g_fpsCombo = CreateWindowExW(0, L"COMBOBOX", nullptr, WS_CHILD | CBS_DROPDOWNLIST,
                                 270, 268, 82, 120, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_FPS_COMBO)), nullptr, nullptr);
    setFont(g_fpsCombo, g_fontSmall);
    SendMessageW(g_fpsCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"30 fps"));
    SendMessageW(g_fpsCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"60 fps"));
    SendMessageW(g_fpsCombo, CB_SETCURSEL, 1, 0);

    g_transcribeChk = CreateWindowExW(0, L"BUTTON", L"Auto-Transcribe recordings (.txt && .srt)",
                                      WS_CHILD | BS_AUTOCHECKBOX, 16, 304, 336, 20, hwnd,
                                      reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_AUTO_TRANSCRIBE_CHK)), nullptr, nullptr);
    setFont(g_transcribeChk, g_fontSmall);

    g_outputDirLbl = CreateWindowExW(0, L"STATIC", L"Save: ...", WS_CHILD | SS_PATHELLIPSIS,
                                     16, 336, 254, 18, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_OUTPUT_DIR_LBL)), nullptr, nullptr);
    setFont(g_outputDirLbl, g_fontSmall);

    g_changeDirBtn = CreateWindowExW(0, L"BUTTON", L"Change...", WS_CHILD | BS_PUSHBUTTON,
                                     276, 332, 76, 24, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_CHANGE_DIR_BTN)), nullptr, nullptr);
    setFont(g_changeDirBtn, g_fontSmall);

    g_statusLbl = CreateWindowExW(0, L"STATIC", L"Ready to record", WS_CHILD | WS_VISIBLE | SS_ENDELLIPSIS,
                                  16, 220, 336, 18, hwnd, reinterpret_cast<HMENU>(static_cast<intptr_t>(IDC_STATUS_LBL)), nullptr, nullptr);
    setFont(g_statusLbl, g_fontSmall);
}

LRESULT CALLBACK wnd_proc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CREATE: {
            BOOL useDark = TRUE;
            DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &useDark, sizeof(useDark));
            SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
            create_window_controls(hwnd);
            apply_window_layout();
            SetTimer(hwnd, TIMER_POLL_ID, 50, nullptr); // 20 Hz UI refresh
            return 0;
        }
        case WM_ERASEBKGND: {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            RECT rc{};
            GetClientRect(hwnd, &rc);
            FillRect(hdc, &rc, g_bgBrush);
            return 1;
        }
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            HDC hdc = BeginPaint(hwnd, &ps);
            draw_level_meter(hdc, g_sysMeterRect, g_sysLevel, g_sysPeak, g_sysEnabled);
            draw_level_meter(hdc, g_micMeterRect, g_micLevel, g_micPeak, g_micEnabled);
            EndPaint(hwnd, &ps);
            return 0;
        }
        case WM_CTLCOLORSTATIC:
        case WM_CTLCOLORBTN: {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            HWND ctl = reinterpret_cast<HWND>(lParam);
            SetBkColor(hdc, COL_BG);
            SetTextColor(hdc, (ctl == g_statusLbl || ctl == g_outputDirLbl) ? COL_SUBTEXT : COL_TEXT);
            return reinterpret_cast<LRESULT>(g_bgBrush);
        }
        case WM_DRAWITEM: {
            const auto *dis = reinterpret_cast<const DRAWITEMSTRUCT *>(lParam);
            if (dis && dis->CtlID == IDC_RECORD_BTN) {
                bool pressed = (dis->itemState & ODS_SELECTED) != 0;
                HBRUSH br = CreateSolidBrush(pressed ? COL_CRIMSON_PRESSED : COL_CRIMSON);
                HPEN pen = CreatePen(PS_SOLID, 1, RGB(250, 90, 110));
                HGDIOBJ oldBr = SelectObject(dis->hDC, br);
                HGDIOBJ oldPen = SelectObject(dis->hDC, pen);
                RoundRect(dis->hDC, dis->rcItem.left, dis->rcItem.top, dis->rcItem.right, dis->rcItem.bottom, 8, 8);
                SelectObject(dis->hDC, oldBr);
                SelectObject(dis->hDC, oldPen);
                DeleteObject(br);
                DeleteObject(pen);

                SetBkMode(dis->hDC, TRANSPARENT);
                SetTextColor(dis->hDC, RGB(255, 255, 255));
                RECT tr = dis->rcItem;
                DrawTextW(dis->hDC, L"Start Recording", -1, &tr, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
                return TRUE;
            }
            break;
        }
        case WM_TIMER:
            if (wParam == TIMER_POLL_ID) {
                refresh_ui_from_rust();
                return 0;
            }
            break;
        case WM_VS_REFRESH:
            refresh_ui_from_rust();
            return 0;
        case WM_VS_SOURCES_UPDATED:
            populate_source_combo();
            return 0;
        case WM_VS_MICS_UPDATED:
            populate_mic_combo();
            return 0;
        case WM_VS_TRAY:
            if (lParam == WM_RBUTTONUP || lParam == WM_CONTEXTMENU || lParam == WM_LBUTTONUP) {
                show_tray_context_menu(hwnd);
            } else if (lParam == WM_LBUTTONDBLCLK) {
                if (IsWindowVisible(hwnd)) {
                    hide_settings_window();
                } else {
                    show_settings_window();
                }
            }
            return 0;
        case WM_HOTKEY:
            if (wParam == HOTKEY_START_ID) {
                PostMessageW(hwnd, WM_COMMAND, IDM_START, 0);
                return 0;
            }
            if (wParam == HOTKEY_PAUSE_ID) {
                PostMessageW(hwnd, WM_COMMAND, IDM_PAUSE, 0);
                return 0;
            }
            break;
        case WM_COMMAND: {
            if (g_syncingControls) return 0;
            const WORD id = LOWORD(wParam);
            const WORD code = HIWORD(wParam);

            if (id >= IDM_SOURCE_BASE && id < IDM_SOURCE_BASE + 128) {
                size_t idx = static_cast<size_t>(id - IDM_SOURCE_BASE);
                bool found = false;
                uint32_t kind = 0;
                uint32_t sourceId = 0;
                {
                    std::lock_guard<std::mutex> lk(g_dataMu);
                    if (idx < g_sources.size()) {
                        kind = g_sources[idx].kind;
                        sourceId = g_sources[idx].source_id;
                        found = true;
                    }
                }
                if (found) {
                    vs_rust_action_select_source(kind, sourceId);
                    populate_source_combo();
                }
                return 0;
            }

            switch (id) {
                case IDC_RECORD_BTN:
                case IDM_START:
                    hide_settings_window();
                    vs_rust_action_toggle_record();
                    return 0;
                case IDM_STOP:
                    vs_rust_action_stop();
                    return 0;
                case IDM_PAUSE:
                    vs_rust_action_toggle_pause();
                    return 0;
                case IDC_REFRESH_BTN:
                case IDM_REFRESH_SOURCES:
                    vs_ui_refresh_sources_async();
                    return 0;
                case IDC_SYS_AUDIO_CHK: {
                    bool on = (SendMessageW(g_sysChk, BM_GETCHECK, 0, 0) == BST_CHECKED);
                    vs_rust_action_set_capture_system_audio(on);
                    return 0;
                }
                case IDC_MIC_CHK: {
                    bool on = (SendMessageW(g_micChk, BM_GETCHECK, 0, 0) == BST_CHECKED);
                    vs_rust_action_set_capture_mic(on);
                    return 0;
                }
                case IDC_AUTO_TRANSCRIBE_CHK: {
                    bool on = (SendMessageW(g_transcribeChk, BM_GETCHECK, 0, 0) == BST_CHECKED);
                    vs_rust_action_set_auto_transcribe(on);
                    return 0;
                }
                case IDM_TOGGLE_SYS: {
                    VsUiSnapshot snap{};
                    vs_rust_get_snapshot(&snap);
                    vs_rust_action_set_capture_system_audio(!snap.capture_system_audio);
                    return 0;
                }
                case IDM_TOGGLE_MIC: {
                    VsUiSnapshot snap{};
                    vs_rust_get_snapshot(&snap);
                    vs_rust_action_set_capture_mic(!snap.capture_microphone);
                    return 0;
                }
                case IDM_TOGGLE_TRANSCRIBE: {
                    VsUiSnapshot snap{};
                    vs_rust_get_snapshot(&snap);
                    vs_rust_action_set_auto_transcribe(!snap.auto_transcribe);
                    return 0;
                }
                case IDC_MORE_BTN:
                    g_advancedExpanded = !g_advancedExpanded;
                    apply_window_layout();
                    return 0;
                case IDC_OPEN_FOLDER_BTN:
                case IDM_OPEN_FOLDER:
                    vs_rust_action_open_recordings_folder();
                    return 0;
                case IDC_CHANGE_DIR_BTN: {
                    VsUiSnapshot snap{};
                    vs_rust_get_snapshot(&snap);
                    vs_choose_output_folder(snap.output_dir);
                    return 0;
                }
                case IDM_OPEN_LAST_REC:
                    vs_rust_action_open_last_recording();
                    return 0;
                case IDM_TRANSCRIBE_LAST:
                    vs_rust_action_transcribe_last_recording();
                    return 0;
                case IDM_OPEN_LAST_TX:
                    vs_rust_action_open_last_transcript();
                    return 0;
                case IDM_SHOW_SETTINGS:
                    show_settings_window();
                    return 0;
                case IDM_PRIVACY_MIC:
                    vs_open_privacy_settings(1);
                    return 0;
                case IDM_PRIVACY_SPEECH:
                    vs_open_privacy_settings(2);
                    return 0;
                case IDM_QUIT:
                    vs_rust_set_preview_monitor(false);
                    vs_capture_stop();
                    DestroyWindow(hwnd);
                    return 0;
                case IDC_SOURCE_COMBO:
                    if (code == CBN_SELCHANGE) {
                        int idx = static_cast<int>(SendMessageW(g_sourceCombo, CB_GETCURSEL, 0, 0));
                        bool found = false;
                        uint32_t kind = 0;
                        uint32_t sourceId = 0;
                        {
                            std::lock_guard<std::mutex> lk(g_dataMu);
                            if (idx >= 0 && static_cast<size_t>(idx) < g_sources.size()) {
                                kind = g_sources[idx].kind;
                                sourceId = g_sources[idx].source_id;
                                found = true;
                            }
                        }
                        if (found) {
                            vs_rust_action_select_source(kind, sourceId);
                        }
                    }
                    return 0;
                case IDC_MIC_COMBO:
                    if (code == CBN_SELCHANGE) {
                        int idx = static_cast<int>(SendMessageW(g_micCombo, CB_GETCURSEL, 0, 0));
                        std::string deviceId;
                        bool found = false;
                        {
                            std::lock_guard<std::mutex> lk(g_dataMu);
                            if (idx >= 0 && static_cast<size_t>(idx) < g_mics.size()) {
                                deviceId = g_mics[idx].device_id;
                                found = true;
                            }
                        }
                        if (found) {
                            vs_rust_action_select_mic(deviceId.c_str());
                        }
                    }
                    return 0;
                case IDC_AUDIO_MODE_COMBO:
                    if (code == CBN_SELCHANGE) {
                        int idx = static_cast<int>(SendMessageW(g_modeCombo, CB_GETCURSEL, 0, 0));
                        vs_rust_action_set_audio_mode(idx == 1 ? VS_AUDIO_MODE_SEPARATE : VS_AUDIO_MODE_MIXED);
                    }
                    return 0;
                case IDC_FPS_COMBO:
                    if (code == CBN_SELCHANGE) {
                        int idx = static_cast<int>(SendMessageW(g_fpsCombo, CB_GETCURSEL, 0, 0));
                        vs_rust_action_set_fps(idx == 0 ? 30 : 60);
                    }
                    return 0;
                default:
                    break;
            }
            break;
        }
        case WM_CLOSE:
            hide_settings_window();
            return 0;
        case WM_DESTROY:
            KillTimer(hwnd, TIMER_POLL_ID);
            if (g_trayAdded) {
                Shell_NotifyIconW(NIM_DELETE, &g_nid);
                g_trayAdded = false;
            }
            PostQuitMessage(0);
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

} // namespace

void vs_win_ui_set_sources(const VsSourceItem *items, uint32_t count) {
    {
        std::lock_guard<std::mutex> lk(g_dataMu);
        g_sources.clear();
        if (items && count > 0) {
            g_sources.assign(items, items + count);
        }
    }
    if (g_hwnd) {
        PostMessageW(g_hwnd, WM_VS_SOURCES_UPDATED, 0, 0);
    }
}

void vs_win_ui_set_mics(const VsMicItem *items, uint32_t count) {
    {
        std::lock_guard<std::mutex> lk(g_dataMu);
        g_mics.clear();
        if (items && count > 0) {
            g_mics.assign(items, items + count);
        }
    }
    if (g_hwnd) {
        PostMessageW(g_hwnd, WM_VS_MICS_UPDATED, 0, 0);
    }
}

HWND vs_win_get_main_hwnd(void) {
    return g_hwnd;
}

extern "C" {

void vs_ui_run(void) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

    INITCOMMONCONTROLSEX icc{sizeof(icc), ICC_STANDARD_CLASSES};
    InitCommonControlsEx(&icc);

    HINSTANCE hInst = GetModuleHandleW(nullptr);
    g_bgBrush = CreateSolidBrush(COL_BG);
    g_fontNormal = CreateFontW(-13, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                               OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    g_fontBold = CreateFontW(-14, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    g_fontSmall = CreateFontW(-12, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                              OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");

    g_iconIdle = create_voxscreen_icon(32, 240, 244, 250, 235, 56, 72);
    g_iconRecording = create_voxscreen_icon(32, 255, 92, 92, 255, 34, 52);
    g_iconPaused = create_voxscreen_icon(32, 255, 196, 64, 245, 158, 11);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = wnd_proc;
    wc.hInstance = hInst;
    wc.hIcon = g_iconIdle;
    wc.hIconSm = g_iconIdle;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = g_bgBrush;
    wc.lpszClassName = L"VoxScreenMainWindowClass";
    RegisterClassExW(&wc);

    int screenW = GetSystemMetrics(SM_CXSCREEN);
    int screenH = GetSystemMetrics(SM_CYSCREEN);
    int winW = 384;
    int winH = 290;

    g_hwnd = CreateWindowExW(
        WS_EX_APPWINDOW,
        wc.lpszClassName,
        L"VoxScreen",
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        (screenW - winW) / 2,
        (screenH - winH) / 2,
        winW,
        winH,
        nullptr,
        nullptr,
        hInst,
        nullptr
    );

    if (g_hwnd) {
        g_nid.cbSize = sizeof(g_nid);
        g_nid.hWnd = g_hwnd;
        g_nid.uID = 1;
        g_nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
        g_nid.uCallbackMessage = WM_VS_TRAY;
        g_nid.hIcon = g_iconIdle;
        wcsncpy_s(g_nid.szTip, L"VoxScreen — Click to Record", _TRUNCATE);
        g_trayAdded = (Shell_NotifyIconW(NIM_ADD, &g_nid) == TRUE);

        show_settings_window();

        if (vs_rust_global_hotkeys_enabled()) {
            RegisterHotKey(g_hwnd, HOTKEY_START_ID, MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT, 'R');
            RegisterHotKey(g_hwnd, HOTKEY_PAUSE_ID, MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT, 'P');
        }

        MSG msg{};
        while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }

    if (g_fontNormal) DeleteObject(g_fontNormal);
    if (g_fontBold) DeleteObject(g_fontBold);
    if (g_fontSmall) DeleteObject(g_fontSmall);
    if (g_bgBrush) DeleteObject(g_bgBrush);
    if (g_iconIdle) DestroyIcon(g_iconIdle);
    if (g_iconRecording) DestroyIcon(g_iconRecording);
    if (g_iconPaused) DestroyIcon(g_iconPaused);
    CoUninitialize();
}

void vs_ui_notify_state_changed(void) {
    if (g_hwnd) {
        PostMessageW(g_hwnd, WM_VS_REFRESH, 0, 0);
    }
}

} // extern "C"
