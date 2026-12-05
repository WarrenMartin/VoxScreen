<div class="vs-eyebrow">User Guide</div>

# Configuration & Portable Mode

Default storage locations, persistent `settings.json` schema, and portable drive configuration via `VOXSCREEN_DATA_DIR`.

## Default Storage Locations

| Data | macOS Default | Windows Default |
| --- | --- | --- |
| **Recordings & Transcripts** | `~/Movies/VoxScreen` | `%USERPROFILE%\Videos\VoxScreen` |
| **Settings File** | `~/Library/Application Support/VoxScreen/settings.json` | `%APPDATA%\VoxScreen\settings.json` |

You can change the recordings directory anytime from **Settings & Options... -> More Options... -> Change...**.

## `settings.json` Schema

```json title="settings.json"
{
  "capture_system_audio": true,
  "capture_microphone": true,
  "audio_mode": "Mixed",
  "fps": 60,
  "selected_mic_id": "",
  "output_dir": "/Users/username/Movies/VoxScreen",
  "auto_transcribe": false
}
```

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `capture_system_audio` | `bool` | `true` | Capture internal system / meeting audio. |
| `capture_microphone` | `bool` | `true` | Capture external microphone input. |
| `audio_mode` | `string` | `"Mixed"` | `"Mixed"` (single track) or `"SeparateTracks"` (dual independent tracks). |
| `fps` | `u32` | `60` | Video frame rate (`30` or `60`). |
| `selected_mic_id` | `string` | `""` | OS microphone device ID; empty uses the system default microphone. |
| `output_dir` | `string` | OS default | Destination folder for recordings and sibling `.txt` / `.srt` files. |
| `auto_transcribe` | `bool` | `false` | Automatically run offline transcription after stopping a recording. |

## External SSD / Portable Mode

Set `VOXSCREEN_DATA_DIR` before launching VoxScreen to keep settings (`<root>/config/settings.json`) and recordings (`<root>/Recordings`) together on an external SSD or portable drive:

=== "macOS"

    ```bash title="Terminal"
    VOXSCREEN_DATA_DIR="/Volumes/ExternalSSD/VoxScreen" open /Applications/VoxScreen.app
    ```

=== "Windows"

    ```powershell title="PowerShell"
    $env:VOXSCREEN_DATA_DIR = "D:\VoxScreen"
    .\VoxScreen.exe
    ```
