<div class="vs-eyebrow">User Guide</div>

# Usage & Permissions

Recording lifecycle state machine, menu bar and system tray controls, audio track modes, real-time level metering, and OS privacy permissions.

## Recording Lifecycle

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'background': '#000000', 'primaryColor': '#0a0a0a', 'primaryTextColor': '#ededed', 'primaryBorderColor': '#333333', 'lineColor': '#737373', 'secondaryColor': '#111111', 'tertiaryColor': '#0a0a0a', 'edgeLabelBackground': '#000000'}}}%%
flowchart LR
    IDLE["Idle<br/>(Settings Open: Mic Preview)"] -->|"Start Recording"| PREP["Preparing<br/>(Auto-Hide Window)"]
    PREP -->|"Stream Ready"| REC["Recording<br/>(Clock Running)"]
    REC -->|"Pause"| PAUSED["Paused<br/>(Flush Mixer · Freeze Clock)"]
    PAUSED -->|"Resume"| REC
    REC -->|"Stop"| FIN["Finalizing<br/>(Flush Mixer · Close Container)"]
    PAUSED -->|"Stop"| FIN
    FIN -->|"Saved (.mp4 / .mov)"| TX["Optional Auto-Transcribe<br/>(.txt & .srt)"]
    TX --> IDLE
```

## Capture Workflow

- **Source selection:** Open VoxScreen from the macOS menu bar or Windows system tray, choose any display or window in *Screen / Window*, and click refresh whenever monitors or windows change.
- **Audio verification:** Toggle **Internal / Meeting Audio** and **External Microphone**. While the Settings window is visible and idle, live microphone preview drives the input meter.
- **Advanced options:** Expand **More Options...** to select a microphone device, switch between **Mixed** and **Separate Tracks**, set frame rate (`30 fps` or `60 fps`), toggle **Auto-Transcribe (.txt & .srt)**, or change the output folder.
- **Capture exclusion:** Starting a recording hides the Settings window automatically and marks it capture-excluded (`NSWindowSharingNone` on macOS, `WDA_EXCLUDEFROMCAPTURE` on Windows).

## Menu Bar & System Tray Reference

| Menu Item | State Availability | Behavior |
| --- | --- | --- |
| **Start Recording** | Idle / Error | Starts capture with persisted settings and hides the Settings window. |
| **Stop Recording (`MM:SS`)** | Recording / Paused | Flushes remaining audio and finalizes output asynchronously. |
| **Pause / Resume Recording** | Recording / Paused | Flushes buffered mixer audio and excludes paused intervals from A/V PTS. |
| **Capture Source** | Idle / Error | Lists all active displays and windows, plus **Refresh List**. |
| **Internal / Meeting Audio** | Idle / Error | Enables or disables system loopback capture. |
| **External Microphone** | Idle / Error | Enables or disables microphone capture. |
| **Auto-Transcribe (`.txt` & `.srt`)** | Idle / Error | Triggers offline transcription automatically after each recording completes. |
| **Transcribe Last Recording** | Idle (with recording) | Runs offline speech-to-text on demand for the most recent file. |
| **Reveal Last Recording / Transcript** | When file exists | Highlights the video or `.txt` file in Finder (macOS) or Explorer (Windows). |
| **Open Recordings Folder** | Always | Opens the configured output directory. |

## Audio Modes & Metering

All audio inputs are converted to stereo `f32` and resampled to canonical `48,000 Hz` stereo inside `src/audio.rs`.

| Audio Mode | Container | Track Layout | Intended Use |
| --- | --- | --- | --- |
| **Mixed** *(default)* | `.mp4` | 1 stereo AAC track (`192 kbps`), timestamp-aligned and `tanh` soft-limited | Instant sharing, web upload, and meeting archives |
| **Separate Tracks** | `.mov` (macOS) / `.mp4` (Windows) | 2 independent AAC tracks: System Audio (`192 kbps`) + Microphone (`128 kbps`) | Editing in Final Cut Pro, DaVinci Resolve, or Premiere Pro |

- **`AudioMeter` scaling:** Maps RMS and peak amplitude from `[-60 dBFS, 0 dBFS]` to `[0.0, 1.0]` using fast attack (`0.75` weight), smooth release (`0.30` weight), `650 ms` peak-hold, and stale decay after `60 ms`.

## Permissions & Privacy

VoxScreen performs zero network calls, zero telemetry, and shuts down microphone preview immediately when the Settings window closes.

=== "macOS"

    - **Screen & System Audio Recording:** *System Settings -> Privacy & Security -> Screen & System Audio Recording*
    - **Microphone:** *System Settings -> Privacy & Security -> Microphone* (requested only when microphone capture is enabled)
    - **Speech Recognition:** *System Settings -> Privacy & Security -> Speech Recognition* (requested only when transcription is used)

    !!! warning "Restart Once After Granting Screen Recording"
        After enabling **Screen & System Audio Recording** for the first time (or after replacing `VoxScreen.app` with a newly compiled build), quit and reopen VoxScreen once so macOS applies the updated TCC entry.

=== "Windows"

    - **Screen & System Audio:** Uses DXGI Desktop Duplication (or GDI fallback) and WASAPI Loopback under standard user privileges.
    - **Microphone:** Enable desktop app access in *Windows Settings -> Privacy & security -> Microphone* (linked under **Windows Settings** in the tray menu).
    - **Offline Speech Recognition:** Install an offline speech language pack under *Windows Settings -> Time & language -> Speech* for local SAPI 5 transcription.
