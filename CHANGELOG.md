# Changelog

All notable changes to **VoxScreen** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
