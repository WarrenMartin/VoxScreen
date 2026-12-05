# VoxScreen Documentation

**VoxScreen** is an open-source, native screen, internal system audio, and microphone recorder with built-in offline transcription (`.txt` and `.srt`) for **macOS 15+** and **Windows 10/11**.

It pairs OS-native capture frameworks with a shared Rust DSP core — requiring **zero virtual audio drivers**, **zero accounts**, and **zero telemetry**.

---

## Latest Downloads

<span class="vs-release-meta" id="vs-latest-version">Latest Release: v1.1.0 &middot; MIT License</span>

<div class="grid cards" markdown>

-   **macOS (15.0 Sequoia or newer)**

    ---

    Packaged `.dmg` disk image containing `VoxScreen.app`. Built on `ScreenCaptureKit`, `AVAssetWriter`, and Apple `Speech.framework`.

    [Download for macOS (.dmg)](https://github.com/WarrenMartin/VoxScreen/releases/latest){ #dl-macos .md-button .md-button--primary }
    [Install Guide](installation.md){ .md-button }

-   **Windows (10 / 11, x64)**

    ---

    Portable `.zip` archive and standalone `.exe` executable. Built on `DXGI Desktop Duplication`, `WASAPI Loopback`, `Media Foundation`, and `SAPI 5`.

    [Download for Windows (.zip)](https://github.com/WarrenMartin/VoxScreen/releases/latest){ #dl-win-zip .md-button .md-button--primary }
    [Standalone .exe](https://github.com/WarrenMartin/VoxScreen/releases/latest){ #dl-win-exe .md-button }

</div>

All official builds are published with `SHA256SUMS.txt` on [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases).

---

## Platform Capabilities

| Capability | macOS 15+ | Windows 10 / 11 |
| --- | --- | --- |
| **Video Capture** | `ScreenCaptureKit` (displays and windows, up to 4K, 30/60 fps) | `DXGI Desktop Duplication` with automatic GDI / `PrintWindow` fallback (up to 4K, 30/60 fps) |
| **Internal System Audio** | `ScreenCaptureKit` native loopback (no virtual driver) | `WASAPI Loopback` on default render endpoint (no virtual driver) |
| **External Microphone** | `SCStream` native mic + idle `AVCaptureSession` preview | `WASAPI Capture` + idle mic preview thread |
| **Hardware Encoding** | `AVAssetWriter` (H.264 video + AAC audio) | Media Foundation `IMFSinkWriter` (H.264 video + AAC audio) |
| **Audio DSP & Mixing** | Shared Rust core (`src/audio.rs`): 48 kHz resampler, aligned mixer, `tanh` soft limiter, RMS + peak meters | Shared Rust core (`src/audio.rs`): 48 kHz resampler, aligned mixer, `tanh` soft limiter, RMS + peak meters |
| **Output Formats** | Mixed `.mp4` or Separate Tracks `.mov` | Mixed `.mp4` or Separate Tracks `.mp4` |
| **Offline Transcription** | Apple `Speech.framework` (`.txt` and `.srt`) | Media Foundation decode + Windows `SAPI 5` (`.txt` and `.srt`) |
| **Capture-Excluded UI** | AppKit Menu Bar + `NSWindowSharingNone` | Win32 System Tray + `WDA_EXCLUDEFROMCAPTURE` |

---

## Quick Navigation

- **[Installation](installation.md)** — Download prebuilt releases, verify checksums, or compile from source.
- **[Usage & Permissions](usage.md)** — Recording workflow, menu bar / tray controls, audio modes, and OS permissions.
- **[On-Device Transcription](transcription.md)** — Automatic and on-demand `.txt` and `.srt` subtitle generation.
- **[Configuration & Portable Mode](configuration.md)** — Default paths, `settings.json` schema, and `VOXSCREEN_DATA_DIR`.
- **[Architecture](architecture.md)** — Data-flow diagram, Rust DSP pipeline, C FFI ABI, native layers, and threading model.
- **[Build, Troubleshooting & Contributing](development.md)** — Running tests, packaging scripts, CI/CD, and FAQ.
