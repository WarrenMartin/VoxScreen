# VoxScreen Documentation

Native screen, internal system audio, and microphone recorder with offline `.txt` and `.srt` transcription for macOS 15+ and Windows 10/11. Zero virtual audio drivers and zero telemetry.

## Latest Downloads

<div class="vs-dl-header">
  <span class="vs-release-meta" id="vs-latest-version">v1.1.0 &middot; MIT License</span>
  <a class="vs-dl-all" href="https://github.com/WarrenMartin/VoxScreen/releases" target="_blank" rel="noopener">All releases &amp; SHA-256 checksums</a>
</div>

<div class="vs-dl-grid">
  <div class="vs-dl-card">
    <div class="vs-dl-card-top">
      <div class="vs-dl-title">macOS</div>
      <div class="vs-dl-req">macOS 15.0 Sequoia or newer &middot; Apple Silicon</div>
      <p class="vs-dl-desc">Packaged disk image with ScreenCaptureKit capture, hardware H.264/AAC encoding, and on-device Speech.framework transcription.</p>
    </div>
    <div class="vs-dl-card-bottom">
      <div class="vs-dl-file" id="vs-mac-meta">VoxScreen-1.1.0-arm64.dmg &middot; 1.9 MB</div>
      <div class="vs-dl-actions">
        <a id="dl-macos" class="vs-btn vs-btn-primary" href="https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/VoxScreen-1.1.0-arm64.dmg">Download .dmg</a>
        <a class="vs-btn vs-btn-secondary" href="installation/">Install Guide</a>
      </div>
    </div>
  </div>

  <div class="vs-dl-card">
    <div class="vs-dl-card-top">
      <div class="vs-dl-title">Windows</div>
      <div class="vs-dl-req">Windows 10 / 11 &middot; x64</div>
      <p class="vs-dl-desc">Portable archive and standalone binary with DXGI/GDI capture, WASAPI loopback audio, Media Foundation encoding, and offline SAPI 5 transcription.</p>
    </div>
    <div class="vs-dl-card-bottom">
      <div class="vs-dl-file" id="vs-win-meta">VoxScreen-1.1.0-windows-x64.zip &middot; 245 KB</div>
      <div class="vs-dl-actions">
        <a id="dl-win-zip" class="vs-btn vs-btn-primary" href="https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/VoxScreen-1.1.0-windows-x64.zip">Download .zip</a>
        <a id="dl-win-exe" class="vs-btn vs-btn-secondary" href="https://github.com/WarrenMartin/VoxScreen/releases/download/v1.1.0/VoxScreen-1.1.0-windows-x64.exe">Standalone .exe</a>
      </div>
    </div>
  </div>
</div>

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

## Documentation Map

| Section | Contents |
| --- | --- |
| **[Installation](installation.md)** | Prebuilt releases, SHA-256 verification, Gatekeeper / SmartScreen notes, source builds |
| **[Usage & Permissions](usage.md)** | Recording workflow, menu bar & tray reference, audio modes, OS privacy settings |
| **[On-Device Transcription](transcription.md)** | Automatic & on-demand `.txt` / `.srt` generation, subtitle cue rules, speech engines |
| **[Configuration & Portable Mode](configuration.md)** | Default paths, `settings.json` schema, `VOXSCREEN_DATA_DIR` external SSD setup |
| **[Architecture](architecture.md)** | Data-flow diagram, Rust DSP pipeline, C FFI ABI, native layers, threading model |
| **[Build, Troubleshooting & Contributing](development.md)** | Unit tests, Clippy, CI/CD workflows, troubleshooting, contributing |
