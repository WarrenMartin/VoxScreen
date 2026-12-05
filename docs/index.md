<div class="vs-eyebrow">Getting Started</div>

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
      <div class="vs-dl-req">macOS 15.0 Sequoia+ &middot; arm64</div>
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

## Documentation

<div class="vs-nav-grid">
  <a class="vs-nav-card" href="installation/">
    <div class="vs-nav-card-title">Installation</div>
    <div class="vs-nav-card-desc">Prebuilt macOS and Windows binaries, SHA-256 verification, Gatekeeper/SmartScreen notes, and building from source.</div>
  </a>
  <a class="vs-nav-card" href="usage/">
    <div class="vs-nav-card-title">Usage &amp; Permissions</div>
    <div class="vs-nav-card-desc">Recording workflow, menu bar and system tray reference, Mixed vs Separate audio tracks, and OS privacy settings.</div>
  </a>
  <a class="vs-nav-card" href="transcription/">
    <div class="vs-nav-card-title">On-Device Transcription</div>
    <div class="vs-nav-card-desc">Automatic and on-demand .txt and .srt generation, subtitle cue grouping rules, Speech.framework, and SAPI 5.</div>
  </a>
  <a class="vs-nav-card" href="configuration/">
    <div class="vs-nav-card-title">Configuration &amp; Portable Mode</div>
    <div class="vs-nav-card-desc">Default storage locations, settings.json schema reference, and external SSD setup with VOXSCREEN_DATA_DIR.</div>
  </a>
  <a class="vs-nav-card" href="architecture/">
    <div class="vs-nav-card-title">Architecture</div>
    <div class="vs-nav-card-desc">Data-flow diagram, repository layout, 48 kHz Rust DSP pipeline, C FFI ABI, native layers, and threading invariants.</div>
  </a>
  <a class="vs-nav-card" href="development/">
    <div class="vs-nav-card-title">Build, Troubleshooting &amp; Contributing</div>
    <div class="vs-nav-card-desc">Unit tests, Clippy checks, GitHub Actions CI/Release workflows, troubleshooting, and adding cross-platform settings.</div>
  </a>
</div>
