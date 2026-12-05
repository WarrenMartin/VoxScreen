<div class="vs-eyebrow">Internals</div>

# Architecture

VoxScreen separates platform-independent logic in a shared, unit-tested Rust core (`src/`) from thin OS-native bridges (`native/*.m` on macOS, `native/win/*.cpp` on Windows) via a static C FFI ABI (`native/voxscreen_bridge.h`).

## High-Level Data Flow

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'background': '#000000', 'primaryColor': '#0a0a0a', 'primaryTextColor': '#ededed', 'primaryBorderColor': '#333333', 'lineColor': '#737373', 'secondaryColor': '#111111', 'tertiaryColor': '#0a0a0a', 'edgeLabelBackground': '#000000'}}}%%
flowchart LR
    UI["Native UI<br/>macOS: AppKit (native/app_ui.m)<br/>Windows: Win32 Tray (native/win/app_ui_win.cpp)"] <-->|"C FFI<br/>(voxscreen_bridge.h)"| CTRL["Rust Controller & State<br/>(src/controller.rs)"]
    CTRL --> CFG["Config & Paths<br/>(src/config.rs)"]
    CTRL --> CLK["Pause-Aware Clock<br/>(src/state.rs)"]
    CTRL --> TX["Transcript Formatter<br/>(src/transcript.rs)"]
    CTRL <-->|"start / pause / stop"| CAP["Native Capture Engine<br/>macOS: ScreenCaptureKit + AVAssetWriter<br/>Windows: DXGI/GDI + WASAPI + Media Foundation"]
    CAP -->|"Raw PCM Audio<br/>(System + Mic)"| DSP["Rust Audio DSP<br/>(src/audio.rs)"]
    DSP -->|"48 kHz Stereo Normalized<br/>or Mixed + Soft-Limited"| CAP
    CAP -->|"Hardware H.264 + AAC"| OUT[".mp4 (Mixed / Win Multi-Track)<br/>or .mov (macOS Separate Tracks)"]
```

## Project Layout

```text title="Repository Tree"
├── src/
│   ├── main.rs                    # Entrypoint, --version flag, Windows GUI subsystem
│   ├── controller.rs              # Singleton state controller & vs_rust_* FFI exports
│   ├── audio.rs                   # 48 kHz resampler, aligned mixer, soft limiter, meters
│   ├── transcript.rs              # Plain-text (.txt) & SubRip (.srt) formatter/writer
│   ├── config.rs                  # Cross-platform JSON settings & collision-free filenames
│   ├── state.rs                   # Lifecycle state machine & pause-excluding clock
│   └── bridge.rs                  # #[repr(C)] FFI structs & safe Rust wrappers
├── native/
│   ├── voxscreen_bridge.h         # Single-source-of-truth C FFI ABI
│   ├── voxscreen_internal.h       # macOS internal declarations
│   ├── capture_engine.m           # macOS: ScreenCaptureKit + AVAssetWriter + mic monitor
│   ├── transcriber.m              # macOS: Speech.framework on-device transcriber
│   ├── app_ui.m                   # macOS: AppKit menu bar item, settings window, meters
│   └── win/
│       ├── voxscreen_win_internal.h # Windows helpers & UTF-8/UTF-16 utilities
│       ├── capture_engine_win.cpp   # Windows: DXGI/GDI + WASAPI + Media Foundation
│       ├── transcriber_win.cpp      # Windows: Media Foundation decode + SAPI 5
│       └── app_ui_win.cpp           # Windows: Win32 dark UI, meters & tray menu
├── scripts/
│   ├── package_dmg.sh             # macOS .app bundle, ad-hoc signing & .dmg builder
│   └── package_windows.ps1        # Windows portable .zip, standalone .exe & SHA-256
├── docs/                          # Documentation source
└── build.rs                       # Target-aware compiler (macOS ObjC / Windows C++17)
```

## Shared Rust Core & DSP Pipeline

### Real-Time Audio Engine (`src/audio.rs`)

- **`StereoResampler`:** Stateful linear resampler preserving fractional phase and previous-sample history across packet boundaries, normalizing arbitrary device sample rates (16 kHz, 44.1 kHz, 48 kHz, 96 kHz) to canonical `48,000 Hz` interleaved stereo `f32`.
- **`StereoAudioMixer`:** Aligns System Audio and Microphone timelines by microsecond presentation timestamp:
    - `JITTER_TOLERANCE_SAMPLES = 960` (20 ms @ 48 kHz) absorbs minor OS callback jitter.
    - `MAX_LEAD_SAMPLES = 4,800` (100 ms @ 48 kHz) prevents stalls when one stream is silent or inactive.
    - Bounded chunked flushing via `vs_rust_flush_mixer` drains buffered audio cleanly across pause and stop boundaries.
- **`soft_limit(sample)`:** Linear passthrough up to `|x| <= 0.85` with a smooth hyperbolic tangent knee `0.85 + 0.15 * tanh((|x| - 0.85) / 0.15)` above `0.85` to prevent digital clipping.
- **`AudioMeter`:** Computes RMS and peak dBFS mapped from `[-60 dBFS, 0 dBFS]` to `[0.0, 1.0]` with 650 ms peak hold.

### State Machine (`src/state.rs`)

`RecordingStatus` transitions across `Idle`, `Preparing`, `Recording`, `Paused`, `Finalizing`, and `Error`. `RecordingClock` tracks active elapsed duration in milliseconds while excluding paused intervals.

## C FFI Contract (`native/voxscreen_bridge.h`)

`native/voxscreen_bridge.h` is mirrored by `#[repr(C)]` definitions in `src/bridge.rs`.

- **Core Structs:** `VsSourceItem`, `VsMicItem`, `VsStartConfig`, `VsTranscriptSegment`, `VsUiSnapshot`.
- **Rust -> Native:** `vs_ui_run`, `vs_ui_notify_state_changed`, `vs_capture_start`, `vs_capture_set_paused`, `vs_capture_stop`, `vs_mic_monitor_set_enabled`, `vs_transcribe_recording`, `vs_open_path_in_finder`, `vs_open_folder_in_finder`, `vs_choose_output_folder`.
- **Native -> Rust:** `vs_rust_init`, `vs_rust_get_snapshot`, `vs_rust_process_audio`, `vs_rust_flush_mixer`, `vs_rust_action_*`, `vs_rust_on_capture_started`, `vs_rust_on_capture_stopped`, `vs_rust_on_capture_error`, `vs_rust_on_transcription_finished`.

## Native Platform Layers

=== "macOS"

    - **`native/capture_engine.m`:** Manages `SCStream` and `AVAssetWriter` (hardware H.264 + AAC) serially on `com.voxscreen.writer`, with zero-heap-allocation CoreAudio PCM extraction and an idle `AVCaptureSession` mic preview active only while Settings is visible.
    - **`native/transcriber.m`:** `SFSpeechRecognizer` pipeline on `com.voxscreen.transcriber`.
    - **`native/app_ui.m`:** AppKit `NSStatusItem` menu bar UI, capture-excluded Settings window (`NSWindowSharingNone`), and CoreGraphics level meters polling `VsUiSnapshot` at 20 Hz.

=== "Windows"

    - **`native/win/capture_engine_win.cpp`:** Display capture via `IDXGIOutputDuplication` with seamless GDI `BitBlt` / `PrintWindow` fallback, WASAPI Loopback + Capture threads, idle mic preview thread, Media Foundation `IMFSinkWriter`, and `IFileOpenDialog` folder picker.
    - **`native/win/transcriber_win.cpp`:** Media Foundation `IMFSourceReader` audio decode + in-proc `SAPI 5` offline recognizer.
    - **`native/win/app_ui_win.cpp`:** Per-monitor DPI-aware dark-mode Win32 window (`DWMWA_USE_IMMERSIVE_DARK_MODE`, `WDA_EXCLUDEFROMCAPTURE`), procedural 32-bit ARGB icons, GDI meters, and `Shell_NotifyIconW` system tray menu.

## Threading & Locking Model

`Controller` isolates state and DSP under two separate poison-safe mutexes (`Mutex<AppState>` and `Mutex<AudioEngine>`) so real-time audio callbacks never contend with UI queries or file I/O.

| Platform | Thread / Queue | Responsibilities | Invariants |
| --- | --- | --- | --- |
| **macOS** | Main Thread (AppKit) | Menu bar, Settings window, `NSOpenPanel`, 20 Hz poll | Never block on `SCStream` or file finalization. |
| **macOS** | `com.voxscreen.writer` | `SCStream` callbacks, `AVAssetWriter` appends, pause/stop | Never invoke AppKit or `dispatch_sync` to main queue. |
| **macOS** | `com.voxscreen.micmonitor` | Idle mic preview via `AVCaptureSession` | Touches `AudioEngine` only via `vs_rust_process_audio`. |
| **Windows** | Main Thread (Win32) | Settings `HWND`, system tray menu, GDI paint, 20 Hz timer | Release `g_dataMu` before Rust FFI calls; never block on `Finalize()`. |
| **Windows** | Session + WASAPI Threads | DXGI/GDI frame loop, WASAPI Loopback & Mic, `IMFSinkWriter` | Writer access serialized via `writerMu_`; audio threads joined before `Finalize()`. |
| **Windows** | Worker Threads | Device enumeration, `IFileOpenDialog`, SAPI 5 transcription | Per-thread COM init (`ScopedComInit`); UI updates via `PostMessageW`. |
