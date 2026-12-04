# VoxScreen Architecture

This guide explains how **VoxScreen** splits responsibilities between its safe, testable **Rust core** and its thin **native Objective-C macOS layer**, so new contributors can navigate the codebase quickly.

## High-Level Data Flow

```mermaid
flowchart LR
    UI["AppKit UI<br/>(native/app_ui.m)"] <-->|"C FFI<br/>(voxscreen_bridge.h)"| CTRL["Rust Controller & State<br/>(src/controller.rs)"]
    CTRL --> CFG["Config & Paths<br/>(src/config.rs)"]
    CTRL --> CLK["Pause-Aware Clock<br/>(src/state.rs)"]
    CTRL <-->|"start / pause / stop"| CAP["ScreenCaptureKit + AVAssetWriter<br/>(native/capture_engine.m)"]
    CAP -->|"Raw PCM Audio<br/>(System + Mic)"| DSP["Rust Audio Engine<br/>(src/audio.rs)"]
    DSP -->|"48 kHz Stereo Normalized<br/>or Mixed + Soft-Limited"| CAP
    CAP -->|"Hardware H.264 + AAC"| OUT[".mp4 (Mixed)<br/>or .mov (Separate Tracks)"]
```

## Module Responsibilities

### Rust Core (`src/`)
- **`src/main.rs`** — CLI entrypoint (`--version`), initializes the Rust controller, and hands control to the native macOS `NSApplication` run loop.
- **`src/controller.rs`** — Owns the singleton `Controller` with two separate poison-safe `Mutex` locks (`AppState` and `AudioEngine`) so real-time audio callbacks never contend with UI state queries. Exposes `vs_rust_*` C FFI symbols.
- **`src/audio.rs`** — Pure-Rust real-time DSP pipeline (unit-tested independently of macOS capture APIs):
  - `StereoResampler`: stateful linear resampler normalizing arbitrary device sample rates (e.g., 44.1 kHz, 48 kHz) to canonical 48 kHz stereo `f32`.
  - `StereoAudioMixer`: timestamp-aligned stereo mixer with jitter tolerance (20 ms), solo-stream anti-stall lead window (100 ms), bounded chunked flushing across pause/stop boundaries, and a transparent `tanh` soft limiter (`soft_limit`).
  - `AudioMeter`: RMS + peak-hold dBFS meter (`[-60 dBFS, 0 dBFS] -> [0.0, 1.0]`).
- **`src/transcript.rs`** — Pure-Rust transcript formatter & writer converting timestamped speech segments into clean `.txt` and standard SubRip `.srt` subtitle files alongside saved recordings.
- **`src/config.rs`** — Persistent JSON configuration (`~/Library/Application Support/VoxScreen/settings.json` or `$VOXSCREEN_DATA_DIR/config/settings.json`) and collision-free recording filenames.
- **`src/state.rs`** — Recording lifecycle state machine (`Idle`, `Preparing`, `Recording`, `Paused`, `Finalizing`, `Error`) and pause-excluding `RecordingClock`.
- **`src/bridge.rs`** — `#[repr(C)]` structs mirroring `native/voxscreen_bridge.h` and safe Rust wrappers around Objective-C callbacks.

### Native macOS Layer (`native/`)
- **`native/voxscreen_bridge.h`** — Single source of truth for the C FFI ABI between Rust and Objective-C. Any struct or function signature change here must be mirrored in `src/bridge.rs`.
- **`native/capture_engine.m`** — All capture and encoding:
  - `VsCaptureEngine`: manages `SCStream` (display/window video, internal system audio, and macOS 15+ native microphone capture) and `AVAssetWriter` (hardware H.264 video + AAC audio). All writer mutations run serially on `com.voxscreen.writer`.
  - `VsMicMonitor`: lightweight `AVCaptureSession` monitor active *only* while the Settings window is open and idle, driving the live mic level meter without triggering the macOS orange mic indicator in the background.
  - Zero-heap-allocation stack path in `vs_extract_stereo_f32` for converting CoreAudio PCM formats (`f32`, `i16`, `i32`, interleaved or planar) into interleaved stereo `f32`.
- **`native/transcriber.m`** — `VsTranscriber` backed by Apple's `Speech.framework` (`SFSpeechRecognizer` + `SFSpeechURLRecognitionRequest`), preferring on-device recognition (`requiresOnDeviceRecognition`) and automatic punctuation (`addsPunctuation`) on a serial GCD queue (`com.voxscreen.transcriber`).
- **`native/app_ui.m`** — Menu-bar-first AppKit UI (`NSStatusItem` + compact Settings window + custom CoreGraphics `VsLevelMeterView`). Polls a flat `VsUiSnapshot` struct at 20 Hz and auto-hides the window on recording start.

### Build & Packaging
- **`build.rs`** — Compiles `native/*.m` with `-fobjc-arc -Wall -Wextra` via the `cc` crate, auto-detects the macOS SDK (`xcrun --show-sdk-path`), and links required Apple frameworks.
- **`assets/generate_icon.m`** — Procedurally renders the multi-resolution macOS `AppIcon.icns` using CoreGraphics.
- **`scripts/package_dmg.sh`** — Builds the release binary, generates `AppIcon.icns`, assembles and ad-hoc signs `VoxScreen.app`, and packages/verifies the compressed `.dmg`.

## Threading Model

| Thread / Queue | Responsibilities | Rules |
| --- | --- | --- |
| **Main Thread (AppKit)** | `NSStatusItem`, `NSWindow`, `NSScreen`, `NSOpenPanel`, UI actions | Never block on `SCStream` or file I/O. |
| **`com.voxscreen.writer`** (serial GCD queue) | `SCStream` video/audio callbacks, `AVAssetWriter` appends, pause/stop finalization | Never call AppKit (`NSScreen`, `NSWindow`) here; never `dispatch_sync` to main queue. |
| **`com.voxscreen.micmonitor`** (serial GCD queue) | Idle mic preview capture via `AVCaptureSession` | Only touches `AudioEngine` lock via `vs_rust_process_audio`. |

## Adding a New Setting or Feature

1. Add the field to `AppConfig` in `src/config.rs` (with `#[serde(default)]` for backwards compatibility with existing `settings.json` files).
2. Expose it in `VsStartConfig` and/or `VsUiSnapshot` in **both** `native/voxscreen_bridge.h` and `src/bridge.rs`.
3. Add the action entrypoint in `src/controller.rs` and wire the UI control in `native/app_ui.m`.
4. Add unit tests for any new Rust logic in `src/` and verify with `cargo test`.
