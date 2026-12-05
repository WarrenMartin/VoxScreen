<div class="vs-eyebrow">User Guide</div>

# On-Device Transcription

Offline speech-to-text pipeline converting saved recordings into plain-text transcripts (`.txt`) and SubRip subtitles (`.srt`) with zero cloud APIs.

## Transcription Pipeline

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'background': '#000000', 'primaryColor': '#0a0a0a', 'primaryTextColor': '#ededed', 'primaryBorderColor': '#333333', 'lineColor': '#737373', 'secondaryColor': '#111111', 'tertiaryColor': '#0a0a0a', 'edgeLabelBackground': '#000000'}}}%%
flowchart LR
    MEDIA["Saved Recording<br/>(.mp4 / .mov)"] -->|"macOS: native/transcriber.m<br/>Windows: native/win/transcriber_win.cpp"| ENGINE["Local Speech Recognizer<br/>macOS: Speech.framework<br/>Windows: MF Decode + SAPI 5"]
    ENGINE -->|"VsTranscriptSegment[]<br/>(start_sec, duration_sec, text)"| RUST["Rust Formatter<br/>(src/transcript.rs)"]
    RUST --> TXT["Sibling .txt<br/>(Punctuated Plain Text)"]
    RUST --> SRT["Sibling .srt<br/>(SubRip Timestamped Cues)"]
```

## Output Files & Format

Enable **Auto-Transcribe (.txt & .srt)** in the menu bar / tray or **More Options...**, or invoke **Transcribe Last Recording** on demand. Sibling files are written next to the recording:

```text title="Output Directory"
VoxScreen_2026-12-04_09-30-00.mp4   # Hardware H.264 + AAC recording
VoxScreen_2026-12-04_09-30-00.txt   # Plain-text transcript
VoxScreen_2026-12-04_09-30-00.srt   # SubRip timestamped subtitles
```

```srt title="VoxScreen_2026-12-04_09-30-00.srt"
1
00:00:00,100 --> 00:00:03,450
Welcome everyone to the architecture review.

2
00:00:04,600 --> 00:00:08,120
Let us walk through the audio pipeline first.
```

## Cue Grouping Specification (`src/transcript.rs`)

| Parameter | Value | Rule |
| --- | --- | --- |
| **Plain-text paragraph split** | `>= 2.0 s` | Used when falling back to segment assembly (prefers punctuated `full_text` when provided). |
| **SRT pause split** | `>= 0.9 s` | Closes current cue and starts a new cue after natural speech pauses. |
| **SRT max words per cue** | `10` words | Keeps subtitle lines readable across players and NLEs. |
| **SRT max characters per cue** | `46` chars | Prevents horizontal line overflow. |
| **SRT cue duration bounds** | `0.25 s` – `5.5 s` | Enforces minimum legibility and prevents overly long cues. |

## Platform Speech Backends

=== "macOS"

    - **Module:** `native/transcriber.m` (`VsTranscriber`) on serial queue `com.voxscreen.transcriber`.
    - **Engine:** Apple `Speech.framework` (`SFSpeechRecognizer` + `SFSpeechURLRecognitionRequest`).
    - **Behavior:** Enables `requiresOnDeviceRecognition = YES` (when supported by locale) and `addsPunctuation = YES`, returning both `full_text` and word-level `VsTranscriptSegment` timings.

=== "Windows"

    - **Module:** `native/win/transcriber_win.cpp` on a detached background worker thread with per-thread COM initialization.
    - **Decode:** Decodes the first audio track via Media Foundation `IMFSourceReader` to a temporary `16 kHz`, 16-bit mono PCM WAV file.
    - **Recognition:** Runs local dictation via `SAPI 5` (`CLSID_SpInprocRecognizer`, `ISpRecoContext`, `ISpRecoGrammar`), maps `100 ns` ticks to seconds, and deletes the temporary WAV on exit.

    !!! note "Offline Speech Language Pack"
        Windows SAPI 5 requires an installed offline speech language pack under *Windows Settings -> Time & language -> Speech*.
