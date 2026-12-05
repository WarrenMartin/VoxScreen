<div class="vs-eyebrow">User Guide</div>

# Usage & Permissions

Step-by-step recording workflow, audio track modes, menu bar and system tray controls, and OS privacy permissions.

## Recording Workflow

1. **Select capture source:** Open VoxScreen from the macOS menu bar or Windows system tray. Pick any connected **Display** or open **Window** under *Screen / Window*, and use the refresh button to re-enumerate newly opened windows or displays.
2. **Toggle audio inputs:** Enable **Internal / Meeting Audio** and/or **External Microphone**. While the Settings window is visible and idle, a live microphone preview feeds the input meter so you can check levels before recording.
3. **Configure options:** Expand **More Options...** to select a microphone device, switch between **Mixed** and **Separate Tracks**, choose **30 fps** or **60 fps**, enable **Auto-Transcribe (.txt & .srt)**, or change the output folder.
4. **Start recording:** Click **Start Recording**. The Settings window hides automatically and excludes itself from capture (`NSWindowSharingNone` on macOS, `WDA_EXCLUDEFROMCAPTURE` on Windows).
5. **Pause, resume, or stop:** Control active captures from the menu bar or system tray. Paused intervals are excluded cleanly from both video and audio presentation timestamps.

## Menu Bar & System Tray Reference

| Menu Action | Behavior |
| --- | --- |
| **Start Recording / Stop Recording (MM:SS)** | Starts capture with saved preferences, or stops and finalizes the output file asynchronously. |
| **Pause Recording / Resume Recording** | Flushes buffered mixer audio, pauses recording, and re-anchors timestamps on resume. |
| **Capture Source** | Submenu listing all displays and windows, plus **Refresh List**. |
| **Internal / Meeting Audio** | Toggles system loopback audio capture while idle. |
| **External Microphone** | Toggles microphone capture while idle. |
| **Auto-Transcribe (.txt & .srt)** | Automatically transcribes each completed recording locally. |
| **Transcribe Last Recording** | Triggers offline speech-to-text on demand for the most recent recording. |
| **Reveal Last Recording / Transcript** | Selects the saved video or `.txt` file in Finder (macOS) or Explorer (Windows). |
| **Open Recordings Folder** | Opens the configured output directory. |

## Audio Modes & Level Metering

Every incoming audio packet is converted to stereo `f32` and resampled to canonical **48,000 Hz stereo** in `src/audio.rs`.

| Audio Mode | Output Container | Audio Track Layout | Best For |
| --- | --- | --- | --- |
| **Mixed** *(default)* | `.mp4` | 1 stereo AAC track (192 kbps) mixed in Rust with timestamp alignment and `tanh` soft limiting | Sharing, web uploads, messaging apps, and meeting archives |
| **Separate Tracks** | `.mov` (macOS) / `.mp4` (Windows) | 2 independent AAC tracks: System Audio (192 kbps) and Microphone (128 kbps) | Editing in Final Cut Pro, DaVinci Resolve, or Premiere Pro |

### Level Metering

`AudioMeter` maps RMS and peak amplitude from `[-60 dBFS, 0 dBFS]` to `[0.0, 1.0]` with fast attack (75% weight), smooth release (30% weight), a **650 ms peak-hold** indicator, and automatic decay after 60 ms of silence.

## Permissions & Privacy

VoxScreen runs **100% locally** with zero telemetry, zero accounts, and zero background network traffic. When the Settings window is closed and idle, the microphone stream shuts down completely.

=== "macOS"

    macOS prompts only for the permissions you use:

    1. **Screen & System Audio Recording** — *System Settings -> Privacy & Security -> Screen & System Audio Recording*
    2. **Microphone** — *System Settings -> Privacy & Security -> Microphone* (only when microphone capture is enabled)
    3. **Speech Recognition** — *System Settings -> Privacy & Security -> Speech Recognition* (only when transcription is used)

    !!! warning "Restart Once After Granting Screen Recording"
        After enabling **Screen & System Audio Recording** for the first time (or after replacing `VoxScreen.app` with a newly compiled build), quit and relaunch VoxScreen once so macOS applies the updated permission.

=== "Windows"

    - **Screen & System Audio:** Captured natively via DXGI Desktop Duplication (or GDI fallback) and WASAPI Loopback under standard user privileges.
    - **Microphone:** Ensure desktop apps have access in *Windows Settings -> Privacy & security -> Microphone* (linked under **Windows Settings** in the tray menu).
    - **Offline Speech Recognition:** Install an offline speech language pack under *Windows Settings -> Time & language -> Speech* if you use local SAPI 5 transcription.
