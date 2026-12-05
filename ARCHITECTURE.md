# VoxScreen Architecture

This guide explains how **VoxScreen** splits responsibilities between its shared, testable **Rust core** and its thin **platform-native bridges** (Objective-C on macOS and C++17/Win32 on Windows), so new contributors can navigate the codebase quickly.

## High-Level Data Flow

```mermaid
flowchart LR
    UI["Native UI<br/>macOS: AppKit (native/app_ui.m)<br/>Windows: Win32 Tray (native/win/app_ui_win.cpp)"] <-->|"C FFI<br/>(voxscreen_bridge.h)"| CTRL["Rust Controller & State<br/>(src/controller.rs)"]
    CTRL --> CFG["Config & Paths<br/>(src/config.rs)"]
    CTRL --> CLK["Pause-Aware Clock<br/>(src/state.rs)"]
    CTRL --> TX["Transcript Formatter<br/>(src/transcript.rs)"]
    CTRL <-->|"start / pause / stop"| CAP["Native Capture Engine<br/>macOS: ScreenCaptureKit + AVAssetWriter<br/>Windows: DXGI/GDI + WASAPI + Media Foundation"]
    CAP -->|"Raw PCM Audio<br/>(System + Mic)"| DSP["Rust Audio Engine<br/>(src/audio.rs)"]
    DSP -->|"48 kHz Stereo Normalized<br/>or Mixed + Soft-Limited"| CAP
    CAP -->|"Hardware H.264 + AAC"| OUT[".mp4 (Mixed / Win Multi-Track)<br/>or .mov (macOS Separate Tracks)"]
```

## Module Responsibilities

### Shared Rust Core (`src/`)
- **`src/main.rs`** — CLI entrypoint (`--version`), enables `windows_subsystem = "windows"` on Windows release builds, initializes the Rust controller, and hands control to the native UI run loop.
- **`src/controller.rs`** — Owns the singleton `Controller` with two separate poison-safe `Mutex` locks (`AppState` and `AudioEngine`) so real-time audio callbacks never contend with UI state queries. Exposes `vs_rust_*` C FFI symbols.
- **`src/audio.rs`** — Pure-Rust real-time DSP pipeline (unit-tested independently of OS capture APIs):
  - `StereoResampler`: stateful linear resampler normalizing arbitrary device sample rates (e.g., 44.1 kHz, 48 kHz) to canonical 48 kHz stereo `f32`.
  - `StereoAudioMixer`: timestamp-aligned stereo mixer with jitter tolerance (20 ms), solo-stream anti-stall lead window (100 ms), bounded chunked flushing across pause/stop boundaries, and a transparent `tanh` soft limiter (`soft_limit`).
  - `AudioMeter`: RMS + peak-hold dBFS meter (`[-60 dBFS, 0 dBFS] -> [0.0, 1.0]`).
- **`src/transcript.rs`** — Pure-Rust transcript formatter & writer converting timestamped speech segments into clean `.txt` and standard SubRip `.srt` subtitle files alongside saved recordings.
- **`src/config.rs`** — Cross-platform persistent JSON configuration (`~/Library/Application Support/VoxScreen/settings.json` on macOS, `%APPDATA%\VoxScreen\settings.json` on Windows, or `$VOXSCREEN_DATA_DIR/config/settings.json`) and collision-free recording filenames.
- **`src/state.rs`** — Recording lifecycle state machine (`Idle`, `Preparing`, `Recording`, `Paused`, `Finalizing`, `Error`) and pause-excluding `RecordingClock`.
- **`src/bridge.rs`** — `#[repr(C)]` structs mirroring `native/voxscreen_bridge.h` and safe Rust wrappers around platform-native callbacks.

### Shared C FFI Contract (`native/voxscreen_bridge.h`)
- **`native/voxscreen_bridge.h`** — Single source of truth for the C FFI ABI shared by Rust, Objective-C (macOS), and C++17 (Windows). Any struct or function signature change here must be mirrored in `src/bridge.rs` and both platform backends.

### Native macOS Layer (`native/*.m`)
- **`native/capture_engine.m`** — `VsCaptureEngine` (`SCStream` + `AVAssetWriter` hardware H.264/AAC on serial queue `com.voxscreen.writer`) and `VsMicMonitor` (idle `AVCaptureSession` monitor active only while Settings is visible).
- **`native/transcriber.m`** — `VsTranscriber` backed by Apple's `Speech.framework` (`SFSpeechRecognizer` + `SFSpeechURLRecognitionRequest`), preferring on-device recognition (`requiresOnDeviceRecognition`) and automatic punctuation (`addsPunctuation`).
- **`native/app_ui.m`** — Menu-bar-first AppKit UI (`NSStatusItem` + compact dark-mode Settings window + CoreGraphics `VsLevelMeterView`). Excludes itself from capture via `NSWindowSharingNone`.

### Native Windows Layer (`native/win/*.cpp`)
- **`native/win/voxscreen_win_internal.h`** — Internal Windows bridge hooks and UTF-8 / UTF-16 string conversion helpers.
- **`native/win/capture_engine_win.cpp`** — `VsWinCaptureEngine` combining DXGI Desktop Duplication (display mode, with automatic GDI `BitBlt`/`PrintWindow` fallback), WASAPI Loopback (internal system audio) + WASAPI Capture (external microphone), and Media Foundation `IMFSinkWriter` (hardware H.264 + AAC). Includes `VsWinMicMonitor` for idle mic level preview and `IFileOpenDialog` for folder picking.
- **`native/win/transcriber_win.cpp`** — Decodes recorded audio via Media Foundation `IMFSourceReader` to a temporary 16 kHz mono WAV and runs offline dictation via Windows Speech Recognition (`SAPI 5` `CLSID_SpInprocRecognizer`), emitting word-level timestamps back to Rust.
- **`native/win/app_ui_win.cpp`** — Dark-mode Win32 Settings window (`DWMWA_USE_IMMERSIVE_DARK_MODE`, `WDA_EXCLUDEFROMCAPTURE`), custom-drawn dual audio meters, procedural 32-bit ARGB tray/window icons, and Windows System Tray (`Shell_NotifyIconW`) context menu polling `VsUiSnapshot` at 20 Hz.

### Build & Packaging
- **`build.rs`** — Target-aware build script selecting macOS (`native/*.m` + Apple frameworks) or Windows (`native/win/*.cpp` C++17 + Win32/DXGI/WASAPI/Media Foundation/SAPI libraries) via `CARGO_CFG_TARGET_OS`.
- **`assets/generate_icon.m`** — Procedurally renders the multi-resolution macOS `AppIcon.icns` using CoreGraphics.
- **`scripts/package_dmg.sh`** — Builds the macOS release binary, generates `AppIcon.icns`, assembles/signs `VoxScreen.app`, and packages/verifies the `.dmg`.
- **`scripts/package_windows.ps1`** — Builds the Windows release binary (`VoxScreen.exe`), packages the portable `.zip` and standalone `.exe`, and writes `SHA256SUMS-windows.txt`.

## Threading Model

| Platform | Thread / Queue | Responsibilities | Rules |
| --- | --- | --- | --- |
| **macOS** | Main Thread (AppKit) | `NSStatusItem`, `NSWindow`, `NSScreen`, `NSOpenPanel`, UI actions | Never block on `SCStream` or file I/O. |
| **macOS** | `com.voxscreen.writer` (serial GCD) | `SCStream` callbacks, `AVAssetWriter` appends, pause/stop finalization | Never call AppKit here; never `dispatch_sync` to main queue. |
| **macOS** | `com.voxscreen.micmonitor` (serial GCD) | Idle mic preview via `AVCaptureSession` | Only touches `AudioEngine` lock via `vs_rust_process_audio`. |
| **Windows** | Main Thread (Win32 message loop) | Settings `HWND`, `Shell_NotifyIconW` tray menu, GDI painting, 20 Hz poll timer | Never block on `IMFSinkWriter::Finalize()` or audio capture. |
| **Windows** | Capture Session + WASAPI Audio Threads | DXGI/GDI frame pacing, WASAPI Loopback & Mic capture, `IMFSinkWriter` writes serialized via `writerMu_` | Release `g_dataMu` before invoking Rust callbacks; never block UI thread. |
| **Windows** | Background Worker Threads | Source/mic enumeration, `IFileOpenDialog`, SAPI 5 offline transcription | Initialize COM per thread (`ScopedComInit`) and post updates via `PostMessageW` / Rust callbacks. |

## Adding a New Setting or Feature

1. Add the field to `AppConfig` in `src/config.rs` (with `#[serde(default)]` for backwards compatibility with existing `settings.json` files).
2. Expose it in `VsStartConfig` and/or `VsUiSnapshot` in **both** `native/voxscreen_bridge.h` and `src/bridge.rs`.
3. Add the action entrypoint in `src/controller.rs` and wire the UI control in **both** `native/app_ui.m` (macOS) and `native/win/app_ui_win.cpp` (Windows).
4. Add unit tests for any new Rust logic in `src/` and verify with `cargo test`.
