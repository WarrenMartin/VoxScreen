<div class="vs-eyebrow">Getting Started</div>

# Overview & Downloads

VoxScreen is a native screen, internal system audio, and microphone recorder with offline `.txt` and `.srt` transcription for **macOS 15+** and **Windows 10/11**, built on a shared Rust DSP core with zero virtual audio drivers and zero telemetry.

## Latest Releases (`v1.1.0`)

Prebuilt binaries and merged SHA-256 checksums are published on [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).

| Platform | Target | Artifact | Size | Direct Download |
| --- | --- | --- | --- | --- |
| **macOS** | macOS 15.0+ (`arm64`) | `VoxScreen-1.1.0-arm64.dmg` | `1.9 MB` | [Download `.dmg`](https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/VoxScreen-1.1.0-arm64.dmg){ #dl-macos } |
| **Windows** | Windows 10 / 11 (`x64`) | `VoxScreen-1.1.0-windows-x64.zip` | `245 KB` | [Download `.zip`](https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/VoxScreen-1.1.0-windows-x64.zip){ #dl-win-zip } |
| **Windows** | Windows 10 / 11 (`x64`) | `VoxScreen-1.1.0-windows-x64.exe` | `483 KB` | [Download `.exe`](https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/VoxScreen-1.1.0-windows-x64.exe){ #dl-win-exe } |
| **Checksums** | All Platforms | `SHA256SUMS.txt` | `290 B` | [Download `.txt`](https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/SHA256SUMS.txt){ #dl-sums } |

## Quick Start

=== "macOS"

    - Download `VoxScreen-1.1.0-arm64.dmg` from the table above and drag **VoxScreen.app** into **Applications**.
    - Or compile and launch directly from source:

    ```bash title="Terminal"
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

=== "Windows"

    - Download `VoxScreen-1.1.0-windows-x64.zip` or `VoxScreen-1.1.0-windows-x64.exe` from the table above and run `VoxScreen.exe`.
    - Or compile and launch directly from source:

    ```powershell title="PowerShell"
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

## Platform Capabilities

| Capability | macOS | Windows |
| --- | --- | --- |
| **Video Capture** | `ScreenCaptureKit` (displays & windows, up to 4K, 30/60 fps) | `DXGI Desktop Duplication` with GDI / `PrintWindow` fallback (up to 4K, 30/60 fps) |
| **System Audio** | `ScreenCaptureKit` native loopback (no virtual driver) | `WASAPI Loopback` on default output device (no virtual driver) |
| **Microphone** | `SCStream` native mic + idle `AVCaptureSession` preview | `WASAPI Capture` + idle preview thread |
| **Encoding** | `AVAssetWriter` (Hardware H.264 + AAC) | Media Foundation `IMFSinkWriter` (Hardware H.264 + AAC) |
| **Audio DSP** | Shared Rust core (`src/audio.rs`): 48 kHz resampler, aligned mixer, soft limiter, RMS/peak meters | Shared Rust core (`src/audio.rs`): 48 kHz resampler, aligned mixer, soft limiter, RMS/peak meters |
| **Output Formats** | Mixed `.mp4` or Separate Tracks `.mov` | Mixed `.mp4` or Separate Tracks `.mp4` |
| **Transcription** | Apple `Speech.framework` (`.txt` & `.srt`) | Media Foundation decode + Windows `SAPI 5` (`.txt` & `.srt`) |
| **Window Exclusion** | AppKit Menu Bar + `NSWindowSharingNone` | Win32 System Tray + `WDA_EXCLUDEFROMCAPTURE` |

## Documentation Index

| Page | Scope |
| --- | --- |
| **[Installation](installation.md)** | Prebuilt releases, SHA-256 verification, Gatekeeper / SmartScreen notes, source builds, packaging scripts |
| **[Usage & Permissions](usage.md)** | Recording lifecycle, menu bar & tray controls, Mixed vs Separate audio modes, OS privacy settings |
| **[On-Device Transcription](transcription.md)** | Automatic & on-demand `.txt` / `.srt` pipeline, cue grouping rules, `Speech.framework` & `SAPI 5` |
| **[Configuration & Portable Mode](configuration.md)** | Default paths, `settings.json` schema reference, external SSD setup via `VOXSCREEN_DATA_DIR` |
| **[Architecture](architecture.md)** | Data-flow diagram, repository layout, 48 kHz Rust DSP pipeline, C FFI ABI, native layers, threading model |
| **[Build, Troubleshooting & Contributing](development.md)** | Unit tests, Clippy checks, GitHub Actions CI/Release workflows, troubleshooting, contributing |
