# VoxScreen

[![CI](https://github.com/WarrenMartin/VoxScreen/actions/workflows/ci.yml/badge.svg)](https://github.com/WarrenMartin/VoxScreen/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/WarrenMartin/VoxScreen?label=Release)](https://github.com/WarrenMartin/VoxScreen/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS 15+](https://img.shields.io/badge/Platform-macOS%2015%2B-lightgrey.svg)](https://github.com/WarrenMartin/VoxScreen)
[![Built with Rust](https://img.shields.io/badge/Built%20with-Rust-orange.svg)](https://www.rust-lang.org/)

**VoxScreen** is a lightweight, open-source native macOS screen, internal system/meeting audio, and external microphone recorder written in Rust and Objective-C — with **zero virtual audio drivers** required.

Created and maintained by [Warren Martin](https://github.com/WarrenMartin).

## Why VoxScreen?

| Capability | VoxScreen | QuickTime Player | OBS Studio |
| --- | :---: | :---: | :---: |
| Capture internal/system audio natively (no BlackHole/Loopback) | Yes | No | Requires setup |
| Record internal audio + microphone simultaneously | Yes | No | Yes |
| Export separate labeled audio tracks (`.mov`) for editing | Yes | No | Multi-track MKV/MOV |
| Native macOS menu-bar footprint (~2 MB DMG) | Yes | Yes | Heavy (~300+ MB) |
| Pause & resume with clean A/V timestamps | Yes | No | Yes |
| Built-in on-device transcription (`.txt` & `.srt`) | Yes | No | Plugin required |
| Open-source (MIT) & zero telemetry | Yes | Proprietary | Open-source (GPL) |

---

## Features

- **Zero Virtual Audio Drivers**: Built directly on Apple's `ScreenCaptureKit` and `AVAssetWriter` (hardware-accelerated H.264 video + AAC audio) to capture any display or window along with internal system/meeting audio and your microphone natively.
- **Menu-Bar-First Interface**: Lives quietly in the macOS menu bar with a minimal settings window that automatically hides as soon as recording starts (and excludes itself from captured video via `NSWindowSharingNone` and `SCContentFilter`).
- **Live Dual Audio Level Meters**: Real-time RMS + peak-hold meters for both Internal/Meeting Audio and External Microphone, including live microphone monitoring in the settings window before you hit record.
- **Flexible Audio Track Modes**:
  - **Mixed (`.mp4`)**: Real-time Rust stereo resampler (48 kHz) and timestamp-aligned mixer with a transparent soft limiter (`src/audio.rs`) producing a single universally playable `.mp4`.
  - **Separate Tracks (`.mov`)**: Independent labeled QuickTime tracks (`System Audio` and `Microphone`) for effortless post-production editing in Final Cut Pro, DaVinci Resolve, or Premiere Pro.
- **On-Device Speech-to-Text Transcription (`.txt` & `.srt`)**: Automatically (or on demand from the menu bar) transcribe the entire spoken content of your recording locally using Apple's native `Speech.framework` — saving both clean plain text (`.txt`) and timestamped subtitles (`.srt`) right next to the video with zero API keys or cloud uploads.
- **Seamless Pause & Resume**: Cleanly excludes paused intervals from both video and audio presentation timestamps.
- **Configurable Frame Rate & Storage**: Switch between **30 fps** and **60 fps** and choose any output folder; preferences persist automatically.

---

## Requirements

- **macOS 15.0 (Sequoia) or later** (Apple Silicon or Intel)
- **Rust toolchain** (stable, edition 2021) — install via [rustup.rs](https://rustup.rs/)
- **Xcode** or **Xcode Command Line Tools** (`xcode-select --install`)

---

## Installation

### Download Packaged Release (Recommended)

1. Download the latest `VoxScreen-*.dmg` from [**GitHub Releases**](https://github.com/WarrenMartin/VoxScreen/releases/latest).
2. Open the `.dmg` and drag **VoxScreen.app** into **Applications**.
3. Verify the checksum (optional):
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
4. Since VoxScreen is currently ad-hoc signed, if macOS Gatekeeper blocks the first launch, right-click **VoxScreen.app → Open** (or run `xattr -dr com.apple.quarantine /Applications/VoxScreen.app`).

### Clone & Run from Source

```bash
git clone https://github.com/WarrenMartin/VoxScreen.git
cd VoxScreen
cargo run --release
```

### Build Standalone `.app` Bundle & `.dmg` Installer

```bash
./scripts/package_dmg.sh
```

This builds the release binary, generates the native macOS `AppIcon.icns`, signs `VoxScreen.app` (ad-hoc with a stable bundle identifier), and creates a compressed disk image:

- `dist/VoxScreen.app`
- `dist/VoxScreen-1.0.0-<arch>.dmg`

Drag **VoxScreen.app** into your **Applications** folder and launch it.

---

## macOS Permissions

On first launch, macOS will prompt for two permissions:

1. **Screen & System Audio Recording** — *System Settings → Privacy & Security → Screen & System Audio Recording*
2. **Microphone** — *System Settings → Privacy & Security → Microphone*
3. **Speech Recognition** *(optional — only requested when Auto-Transcribe or Transcribe Last Recording is used)* — *System Settings → Privacy & Security → Speech Recognition*

After enabling Screen Recording for the first time, quit and reopen VoxScreen once so macOS applies the permission.

> **Note on ad-hoc signed builds**: If you rebuild and replace `VoxScreen.app`, macOS may require toggling or removing (`-`) and re-adding VoxScreen in *Screen & System Audio Recording* settings.

---

## Configuration & Storage

By default, VoxScreen follows standard macOS locations:

| Data | Default Path |
| --- | --- |
| Recordings | `~/Movies/VoxScreen` |
| Settings | `~/Library/Application Support/VoxScreen/settings.json` |

You can change the recordings folder anytime from the **Settings & Options...** window.

### Custom Data Root (Portable / External Drive)

To store both settings and default recordings under a custom directory (such as an external SSD), set the `VOXSCREEN_DATA_DIR` environment variable before launching:

```bash
VOXSCREEN_DATA_DIR="/Volumes/MySSD/VoxScreen" open /Applications/VoxScreen.app
```

---

## Architecture

VoxScreen pairs a safe, testable Rust core with thin native macOS Objective-C bridges. See **[ARCHITECTURE.md](ARCHITECTURE.md)** for the full data-flow diagram, threading model, and contributor guide.

```text
├── src/
│   ├── main.rs          # Entry point & CLI version flag
│   ├── controller.rs    # Thread-safe state controller & C FFI exports
│   ├── audio.rs         # 48 kHz stereo resampler, timestamp-aligned mixer, soft limiter & meters
│   ├── transcript.rs    # Plain-text & SubRip (.srt) transcript formatter and file writer
│   ├── config.rs        # Persistent JSON settings & recording file naming
│   ├── state.rs         # Recording state machine & pause-aware clock
│   └── bridge.rs        # Safe Rust wrappers over native Objective-C functions
├── native/
│   ├── voxscreen_bridge.h    # Shared C FFI contract between Rust and Objective-C
│   ├── voxscreen_internal.h  # Internal native declarations
│   ├── capture_engine.m      # ScreenCaptureKit + AVAssetWriter + idle mic monitor
│   ├── transcriber.m         # Native macOS Speech.framework on-device transcriber
│   └── app_ui.m              # AppKit menu bar item, settings window & custom level meters
├── assets/
│   └── generate_icon.m  # Procedural macOS AppIcon.icns generator
├── scripts/
│   └── package_dmg.sh   # Release build, .app bundle assembly & DMG packager
└── build.rs             # Compiles Objective-C sources and links macOS frameworks
```

---

## Testing

Run the Rust unit test suite (covers audio resampling, drift-tolerant mixing, soft limiting, pause-excluding clock, and recording path generation):

```bash
cargo test
```

---

## Contributing

Contributions, bug reports, and feature requests are welcome!

- Browse open [**Good First Issues**](https://github.com/WarrenMartin/VoxScreen/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22) to jump right in.
- Read [ARCHITECTURE.md](ARCHITECTURE.md) and [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.
- Report bugs or suggest improvements on the [Issues page](https://github.com/WarrenMartin/VoxScreen/issues).
- Please follow the [Code of Conduct](CODE_OF_CONDUCT.md).

---

## License

VoxScreen is open-source software licensed under the [MIT License](LICENSE).

---

## Author

**Warren Martin** — [@WarrenMartin](https://github.com/WarrenMartin)
