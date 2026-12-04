<div align="center">

<a href="https://github.com/WarrenMartin/VoxScreen">
  <img src="assets/banner.svg" alt="VoxScreen — Native macOS Screen, System Audio, Microphone Recorder & On-Device Transcriber" width="100%" />
</a>

<br /><br />

**Record your Mac screen, internal meeting/system audio, and microphone natively — with zero virtual audio drivers and built-in on-device transcription.**

<p>
  <a href="https://github.com/WarrenMartin/VoxScreen/actions/workflows/ci.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/WarrenMartin/VoxScreen/ci.yml?branch=main&style=for-the-badge&logo=githubactions&logoColor=white&label=CI" alt="CI Status" />
  </a>
  <a href="https://github.com/WarrenMartin/VoxScreen/releases/latest">
    <img src="https://img.shields.io/github/v/release/WarrenMartin/VoxScreen?style=for-the-badge&logo=apple&logoColor=white&color=e11d48&label=Release" alt="Latest Release" />
  </a>
  <a href="https://github.com/WarrenMartin/VoxScreen/stargazers">
    <img src="https://img.shields.io/github/stars/WarrenMartin/VoxScreen?style=for-the-badge&logo=github&color=f59e0b" alt="GitHub Stars" />
  </a>
  <a href="https://github.com/WarrenMartin/VoxScreen/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22">
    <img src="https://img.shields.io/github/issues/WarrenMartin/VoxScreen/good%20first%20issue?style=for-the-badge&color=10b981&label=Good%20First%20Issues" alt="Good First Issues" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-3b82f6?style=for-the-badge" alt="MIT License" />
  </a>
  <a href="https://github.com/sponsors/WarrenMartin">
    <img src="https://img.shields.io/badge/Sponsor-%E2%99%A5-db2777?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Sponsor WarrenMartin" />
  </a>
</p>

<p>
  <a href="#-features"><strong>Features</strong></a> ·
  <a href="#-why-voxscreen"><strong>Why VoxScreen</strong></a> ·
  <a href="#-installation"><strong>Installation</strong></a> ·
  <a href="#-on-device-transcription"><strong>Transcription</strong></a> ·
  <a href="#-architecture"><strong>Architecture</strong></a> ·
  <a href="#-roadmap"><strong>Roadmap</strong></a> ·
  <a href="#-sponsors--supporters"><strong>Sponsors</strong></a> ·
  <a href="#-contributing"><strong>Contributing</strong></a>
</p>

<p>
  <a href="https://github.com/WarrenMartin/VoxScreen/releases/latest">
    <img src="https://img.shields.io/badge/Download%20for%20macOS%2015%2B-DMG%20(~2%20MB)-111827?style=for-the-badge&logo=apple&logoColor=white" alt="Download VoxScreen DMG" />
  </a>
  <a href="https://github.com/WarrenMartin/VoxScreen/issues">
    <img src="https://img.shields.io/badge/PRs-Welcome-10b981?style=for-the-badge" alt="PRs Welcome" />
  </a>
</p>

</div>

---

## ✨ Features

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🎙️ Zero Virtual Audio Drivers</h3>
      Built directly on Apple's <code>ScreenCaptureKit</code> and <code>AVAssetWriter</code> (hardware H.264 + AAC). Capture any display or window alongside internal meeting/system audio and your external microphone — no BlackHole, Soundflower, or Loopback needed.
    </td>
    <td width="50%" valign="top">
      <h3>📝 On-Device Transcription (.txt & .srt)</h3>
      Automatically (or on demand from the menu bar) transcribe the full spoken content of any recording locally using Apple's <code>Speech.framework</code>. Exports clean plain text (<code>.txt</code>) and timestamped subtitles (<code>.srt</code>) with zero API keys or cloud uploads.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🎛️ Mixed (.mp4) or Multi-Track (.mov)</h3>
      Choose between a single universally playable <code>.mp4</code> powered by a real-time 48 kHz Rust stereo resampler, timestamp-aligned mixer, and soft limiter (<code>src/audio.rs</code>), or separate labeled <code>System Audio</code> &amp; <code>Microphone</code> QuickTime tracks for Final Cut Pro, DaVinci Resolve, and Premiere Pro.
    </td>
    <td width="50%" valign="top">
      <h3>🫧 Menu-Bar-First & Privacy-Focused</h3>
      Lives quietly in the macOS menu bar with a minimal dark-mode settings window that hides automatically on record and excludes itself from capture (<code>NSWindowSharingNone</code> + <code>SCContentFilter</code>). Zero background microphone indicator when idle.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>📊 Live Dual Audio Level Meters</h3>
      Real-time RMS + peak-hold meters for both Internal/Meeting Audio and External Microphone, with live mic preview while the Settings window is open so you can verify levels before pressing Record.
    </td>
    <td width="50%" valign="top">
      <h3>⏸️ Clean Pause / Resume & 60 fps</h3>
      Seamless pause and resume that flushes buffered audio cleanly and excludes paused intervals from both video and audio timestamps. Switch between crisp 30 fps and silky 60 fps capture.
    </td>
  </tr>
</table>

---

## ⚡ Why VoxScreen?

| Capability | **VoxScreen** | QuickTime Player | OBS Studio | Loom |
| --- | :---: | :---: | :---: | :---: |
| Native internal/system audio (no virtual driver) | ✅ | ❌ | ⚙️ Manual setup | ✅ |
| Simultaneous system audio + external mic | ✅ | ❌ | ✅ | ✅ |
| Export separate labeled audio tracks (`.mov`) | ✅ | ❌ | ✅ | ❌ |
| Built-in **100% local** `.txt` & `.srt` transcription | ✅ | ❌ | 🔌 Plugin needed | ☁️ Cloud / Paid |
| Tiny native macOS footprint | **~2 MB DMG** | Built-in | ~300+ MB | Electron / Cloud |
| Pause & resume with clean A/V timestamps | ✅ | ❌ | ✅ | ✅ |
| Open-source (MIT), offline-first, zero telemetry | ✅ | ❌ | ✅ (GPL) | ❌ |

---

## 📦 Installation

### Option 1 — Download Packaged `.dmg` (Recommended)

1. Download the latest `VoxScreen-*.dmg` from [**GitHub Releases**](https://github.com/WarrenMartin/VoxScreen/releases/latest).
2. Open the `.dmg` and drag **VoxScreen.app** into your **Applications** folder.
3. *(Optional)* Verify the SHA-256 checksum:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
4. Launch **VoxScreen** from Applications.

> [!NOTE]
> **First-launch Gatekeeper note:** VoxScreen releases are currently ad-hoc signed. If macOS displays an unverified developer warning on first launch, right-click **VoxScreen.app → Open**, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/VoxScreen.app
> ```

### Option 2 — Build & Run from Source

**Requirements:** macOS 15.0 (Sequoia)+ · [Rust (stable)](https://rustup.rs/) · Xcode or Command Line Tools (`xcode-select --install`)

```bash
git clone https://github.com/WarrenMartin/VoxScreen.git
cd VoxScreen
cargo run --release
```

### Option 3 — Package Your Own `.app` & `.dmg`

```bash
./scripts/package_dmg.sh
```

Outputs a freshly signed app bundle and verified disk image:
- `dist/VoxScreen.app`
- `dist/VoxScreen-<version>-<arch>.dmg`

---

## 📝 On-Device Transcription

Turn on **Auto-Transcribe (.txt & .srt)** in the menu bar or **More Options...**, or click **Transcribe Last Recording** anytime after stopping a capture.

VoxScreen writes two clean companion files right next to your video:

```text
~/Movies/VoxScreen/
├── VoxScreen_2026-12-04_09-30-00.mp4   # Hardware H.264 + AAC recording
├── VoxScreen_2026-12-04_09-30-00.txt   # Full punctuated transcript (ready for notes / LLMs)
└── VoxScreen_2026-12-04_09-30-00.srt   # Timestamped SubRip subtitles for video players & editors
```

> [!TIP]
> Transcription uses Apple's native `Speech.framework` with `requiresOnDeviceRecognition` enabled whenever supported by your Mac's locale — keeping your private meetings and voice memos completely on your machine.

---

## 🔐 macOS Permissions & Privacy

VoxScreen is **100% local** with zero analytics, zero accounts, and zero background network calls. macOS will only prompt for the permissions you use:

1. **Screen & System Audio Recording** — *System Settings → Privacy & Security → Screen & System Audio Recording*
2. **Microphone** — *System Settings → Privacy & Security → Microphone*
3. **Speech Recognition** *(optional — only requested if you enable Auto-Transcribe or click Transcribe Last Recording)* — *System Settings → Privacy & Security → Speech Recognition*

> [!IMPORTANT]
> After granting **Screen & System Audio Recording** for the first time (or after replacing `VoxScreen.app` with a newly compiled build), quit and reopen VoxScreen once so macOS applies the updated permission.

---

## ⚙️ Configuration & Portable Storage

| Data | Default Location |
| --- | --- |
| Recordings & Transcripts | `~/Movies/VoxScreen` |
| Persistent Settings | `~/Library/Application Support/VoxScreen/settings.json` |

You can pick any recordings folder inside **Settings & Options... → More Options... → Change...**.

### External SSD / Portable Mode

Set `VOXSCREEN_DATA_DIR` before launching to keep both settings and recordings together on an external drive:

```bash
VOXSCREEN_DATA_DIR="/Volumes/MySSD/VoxScreen" open /Applications/VoxScreen.app
```

---

## 🏗️ Architecture

VoxScreen combines a **safe, unit-tested Rust core** (real-time audio resampling, timestamp-aligned mixing, soft limiting, transcript formatting, state machine) with a **thin Objective-C macOS bridge** (`ScreenCaptureKit`, `AVFoundation`, `Speech`, `AppKit`).

Read **[ARCHITECTURE.md](ARCHITECTURE.md)** for the full Mermaid data-flow diagram, threading guarantees, and step-by-step guide to adding new features.

<details>
<summary><strong>Explore Project Structure</strong></summary>

```text
├── src/
│   ├── main.rs          # Entry point & --version flag
│   ├── controller.rs    # Poison-safe state controller & C FFI exports
│   ├── audio.rs         # 48 kHz stereo resampler, timestamp-aligned mixer, soft limiter & meters
│   ├── transcript.rs    # Plain-text (.txt) & SubRip (.srt) transcript formatter and writer
│   ├── config.rs        # Persistent JSON settings & recording path generation
│   ├── state.rs         # Recording state machine & pause-excluding clock
│   └── bridge.rs        # #[repr(C)] structs & safe Rust wrappers over native ObjC
├── native/
│   ├── voxscreen_bridge.h    # Single-source-of-truth C FFI ABI
│   ├── voxscreen_internal.h  # Internal native declarations
│   ├── capture_engine.m      # ScreenCaptureKit + AVAssetWriter + idle mic monitor
│   ├── transcriber.m         # Apple Speech.framework on-device transcriber
│   └── app_ui.m              # AppKit menu bar item, settings window & audio meters
├── assets/
│   ├── banner.svg       # Project hero banner
│   └── generate_icon.m  # Procedural multi-resolution macOS AppIcon.icns generator
├── scripts/
│   └── package_dmg.sh   # Release build, ad-hoc code signing & DMG packager
└── build.rs             # Compiles native/*.m and links Apple frameworks
```

</details>

Run the full unit test suite anytime:

```bash
cargo test
```

---

## 🗺️ Roadmap

We build VoxScreen openly! Jump into any open issue below — items marked `good first issue` are ideal first PRs:

| Status | Feature | Issue | Difficulty |
| :---: | --- | :---: | :---: |
| ✅ | On-device speech-to-text transcription (`.txt` & `.srt`) | [#9](https://github.com/WarrenMartin/VoxScreen/issues/9) | Shipped |
| 🟢 | System Audio & Microphone volume/gain sliders in Settings | [#1](https://github.com/WarrenMartin/VoxScreen/issues/1) | `good first issue` |
| 🟢 | Show / Hide Mouse Cursor toggle | [#2](https://github.com/WarrenMartin/VoxScreen/issues/2) | `good first issue` |
| 🟢 | HEVC (H.265) hardware video codec option | [#3](https://github.com/WarrenMartin/VoxScreen/issues/3) | `good first issue` |
| 🟢 | Optional 3-2-1 countdown timer before recording starts | [#4](https://github.com/WarrenMartin/VoxScreen/issues/4) | `good first issue` |
| 🔵 | Customizable global keyboard shortcuts (`⌘⇧R`, `⌘⇧P`) | [#5](https://github.com/WarrenMartin/VoxScreen/issues/5) | `help wanted` |
| 🔵 | Per-app audio capture & notification app exclusion filters | [#6](https://github.com/WarrenMartin/VoxScreen/issues/6) | `help wanted` |
| 🔵 | Interactive screen region / area selection recording | [#7](https://github.com/WarrenMartin/VoxScreen/issues/7) | `help wanted` |
| 🔵 | macOS 13 & 14 support via `AVCaptureSession` mic fallback | [#8](https://github.com/WarrenMartin/VoxScreen/issues/8) | `help wanted` |

---

## 💖 Sponsors & Supporters

VoxScreen is free, open-source, and maintained independently by [@WarrenMartin](https://github.com/WarrenMartin). Sponsorships help fund Apple Developer Program notarization (removing Gatekeeper prompts!), multi-Mac testing hardware, and ongoing open-source development.

<div align="center">

<a href="https://github.com/sponsors/WarrenMartin">
  <img src="https://img.shields.io/badge/Become%20a%20Sponsor%20on%20GitHub-%E2%99%A5-db2777?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Sponsor VoxScreen on GitHub" />
</a>

<br /><br />

<table>
  <tr>
    <td align="center" width="33%" valign="top">
      <strong>🏆 Gold Sponsors</strong><br /><br />
      <em>Featured logo &amp; link at the top of the README and release notes.</em><br /><br />
      <a href="https://github.com/sponsors/WarrenMartin"><strong>Claim first Gold spot →</strong></a>
    </td>
    <td align="center" width="33%" valign="top">
      <strong>🥈 Silver Sponsors</strong><br /><br />
      <em>Featured badge &amp; link in the Sponsors showcase.</em><br /><br />
      <a href="https://github.com/sponsors/WarrenMartin"><strong>Become a Silver sponsor →</strong></a>
    </td>
    <td align="center" width="33%" valign="top">
      <strong>🌟 Community Backers</strong><br /><br />
      <em>Listed with gratitude for helping keep VoxScreen free &amp; fast.</em><br /><br />
      <a href="https://github.com/sponsors/WarrenMartin"><strong>Support VoxScreen →</strong></a>
    </td>
  </tr>
</table>

</div>

### Other Ways to Support VoxScreen
- ⭐ **Star this repository** to help more macOS developers and creators discover it.
- 🐛 **Report bugs or audio edge cases** on your specific mics, AirPods, or displays.
- 🛠️ **Pick up a [`good first issue`](https://github.com/WarrenMartin/VoxScreen/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22)** and submit a PR.
- 📣 **Share VoxScreen** with anyone tired of fighting virtual audio drivers on macOS!

---

## 🤝 Contributing

Contributions of all kinds — Rust DSP improvements, Objective-C macOS features, bug fixes, docs, and testing — are warmly welcomed!

1. Browse open [**Good First Issues**](https://github.com/WarrenMartin/VoxScreen/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22) or [**Help Wanted**](https://github.com/WarrenMartin/VoxScreen/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22).
2. Read **[ARCHITECTURE.md](ARCHITECTURE.md)** and **[CONTRIBUTING.md](CONTRIBUTING.md)**.
3. Follow our **[Code of Conduct](CODE_OF_CONDUCT.md)** and **[Security Policy](SECURITY.md)**.

### Contributors

<a href="https://github.com/WarrenMartin/VoxScreen/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=WarrenMartin/VoxScreen" alt="VoxScreen Contributors" />
</a>

---

## 📄 License

VoxScreen is open-source software licensed under the **[MIT License](LICENSE)** — free for personal and commercial use.

---

<div align="center">

Created &amp; maintained with ❤️ by **[Warren Martin (@WarrenMartin)](https://github.com/WarrenMartin)**

If VoxScreen saved you from installing virtual audio drivers, please consider giving it a **⭐ Star** on GitHub!

</div>
