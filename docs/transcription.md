# On-Device Transcription

Enable **Auto-Transcribe (.txt & .srt)** in the menu bar / system tray or **More Options...** to transcribe every recording automatically after saving, or click **Transcribe Last Recording** on demand.

---

## Companion Output Files

VoxScreen writes two files next to your recorded video:

```text
VoxScreen_2026-12-04_09-30-00.mp4   # Hardware H.264 + AAC recording
VoxScreen_2026-12-04_09-30-00.txt   # Plain-text transcript
VoxScreen_2026-12-04_09-30-00.srt   # SubRip timestamped subtitles
```

### Example `.srt` Output

```srt
1
00:00:00,100 --> 00:00:03,450
Welcome everyone to the architecture review.

2
00:00:04,600 --> 00:00:08,120
Let us walk through the audio pipeline first.
```

---

## Formatting Rules (`src/transcript.rs`)

- **Plain text (`.txt`):** Prefers the platform recognizer's punctuated full text when available. Otherwise joins segments and inserts paragraph breaks on pauses `>= 2.0 s`.
- **SubRip (`.srt`):** Groups word/phrase segments into cues split on:
  - Speech pauses `>= 0.9 s`
  - Maximum `10` words per cue
  - Maximum `46` characters per cue
  - Maximum `5.5 s` cue duration (with a minimum cue duration of `0.25 s`)

---

## Platform Speech Backends

=== "macOS 15+"

    Implemented in `native/transcriber.m` using Apple's `Speech.framework`:

    - Uses `SFSpeechRecognizer` and `SFSpeechURLRecognitionRequest` on serial GCD queue `com.voxscreen.transcriber`.
    - Sets `requiresOnDeviceRecognition = YES` whenever supported by the Mac's locale.
    - Enables automatic punctuation (`addsPunctuation = YES`).

=== "Windows 10 / 11"

    Implemented in `native/win/transcriber_win.cpp` using Media Foundation and `SAPI 5`:

    - Decodes the recording's first audio stream via `IMFSourceReader` to a temporary 16 kHz, 16-bit mono WAV file.
    - Runs offline dictation via `CLSID_SpInprocRecognizer` (`ISpRecoContext` + `ISpRecoGrammar`).
    - Extracts word-level timestamps (`100 ns` ticks converted to seconds), delivers segments to Rust, and deletes the temporary WAV file automatically.

    !!! note "Offline Speech Language Pack"
        Windows SAPI 5 requires an installed offline speech language pack. Install one in *Windows Settings -> Time & language -> Speech*.
