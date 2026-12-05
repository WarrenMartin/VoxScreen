# Changelog

All notable changes to **VoxScreen** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2026-12-05

### Added
- Native **Windows 10/11** support sharing the same Rust DSP core and C FFI contract (`native/win/`):
  - Display & window capture via DXGI Desktop Duplication (with automatic GDI/PrintWindow fallback) and Media Foundation hardware H.264 + AAC encoding.
  - Native internal system audio via WASAPI Loopback and external microphone capture via WASAPI Capture — zero virtual audio drivers required.
  - Offline Windows Speech Recognition (`SAPI 5`) transcription outputting `.txt` and `.srt` files.
  - Dark-mode Win32 Settings window (capture-excluded via `WDA_EXCLUDEFROMCAPTURE`), live dual audio meters, and Windows System Tray menu.
  - Windows portable `.zip` and standalone `.exe` packaging script (`scripts/package_windows.ps1`) and cross-platform GitHub Actions CI & Release workflows.
- On-device speech-to-text transcription (`.txt` & `.srt`) on macOS via Apple `Speech.framework`.

## [1.0.0] - 2026-12-04

### Added
- Native macOS 15+ screen, internal system/meeting audio, and external microphone capture via `ScreenCaptureKit` and `AVAssetWriter` (hardware H.264 + AAC) without virtual audio drivers.
- Menu-bar-first AppKit UI with a compact settings window that auto-hides during recording and excludes itself from captured output.
- Real-time dual RMS + peak-hold audio meters with live microphone preview in the settings window.
- Mixed stereo `.mp4` mode with Rust 48 kHz resampler, timestamp-aligned mixer, and soft limiter (`src/audio.rs`).
- Separate-tracks `.mov` mode writing independent `System Audio` and `Microphone` QuickTime tracks.
- Pause/resume support with clean presentation-timestamp adjustment.
- 30 fps / 60 fps selection, persistent JSON preferences, and optional `VOXSCREEN_DATA_DIR` override.
- Portable `.app` bundle and `.dmg` packaging script (`scripts/package_dmg.sh`) with procedural `AppIcon.icns` generation.
