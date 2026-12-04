use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// A timestamped word or phrase segment produced by speech recognition.
#[derive(Debug, Clone, PartialEq)]
pub struct TranscriptSegment {
    pub start_sec: f64,
    pub duration_sec: f64,
    pub text: String,
}

/// Formats seconds as a standard SubRip timestamp (`HH:MM:SS,mmm`).
pub fn format_srt_timestamp(seconds: f64) -> String {
    let clamped = if seconds.is_finite() && seconds > 0.0 {
        seconds
    } else {
        0.0
    };
    let total_ms = (clamped * 1000.0).round() as u64;
    let ms = total_ms % 1000;
    let total_secs = total_ms / 1000;
    let secs = total_secs % 60;
    let total_mins = total_secs / 60;
    let mins = total_mins % 60;
    let hours = total_mins / 60;
    format!("{hours:02}:{mins:02}:{secs:02},{ms:03}")
}

/// Builds a clean plain-text transcript. Prefers the recognizer's punctuated `full_text`
/// when available and falls back to pause-separated paragraphs built from `segments`.
pub fn format_plain_text(full_text: &str, segments: &[TranscriptSegment]) -> String {
    let trimmed = full_text.trim();
    if !trimmed.is_empty() {
        return format!("{trimmed}\n");
    }

    let mut out = String::new();
    let mut prev_end: Option<f64> = None;

    for seg in segments {
        let token = seg.text.trim();
        if token.is_empty() {
            continue;
        }
        if let Some(end) = prev_end {
            if seg.start_sec - end >= 2.0 {
                out.push_str("\n\n");
            } else {
                out.push(' ');
            }
        }
        out.push_str(token);
        prev_end = Some(seg.start_sec + seg.duration_sec.max(0.0));
    }

    if !out.is_empty() {
        out.push('\n');
    }
    out
}

/// Groups timestamped segments into readable SubRip (`.srt`) subtitle cues.
pub fn format_srt(segments: &[TranscriptSegment]) -> String {
    const MAX_CUE_WORDS: usize = 10;
    const MAX_CUE_CHARS: usize = 46;
    const MAX_CUE_DURATION_SEC: f64 = 5.5;
    const PAUSE_SPLIT_SEC: f64 = 0.9;
    const MIN_CUE_DURATION_SEC: f64 = 0.25;

    let mut cues: Vec<(f64, f64, String)> = Vec::new();
    let mut cur_start: Option<f64> = None;
    let mut cur_end: f64 = 0.0;
    let mut cur_words: usize = 0;
    let mut cur_text = String::new();

    for seg in segments {
        let token = seg.text.trim();
        if token.is_empty() {
            continue;
        }
        let seg_start = if seg.start_sec.is_finite() && seg.start_sec > 0.0 {
            seg.start_sec
        } else {
            0.0
        };
        let seg_dur = if seg.duration_sec.is_finite() && seg.duration_sec > 0.0 {
            seg.duration_sec
        } else {
            0.0
        };
        let seg_end = seg_start + seg_dur;

        if let Some(start) = cur_start {
            let gap = seg_start - cur_end;
            let next_len = cur_text.len() + 1 + token.len();
            let next_dur = seg_end - start;

            if gap >= PAUSE_SPLIT_SEC
                || cur_words >= MAX_CUE_WORDS
                || next_len > MAX_CUE_CHARS
                || next_dur > MAX_CUE_DURATION_SEC
            {
                let safe_end = cur_end.max(start + MIN_CUE_DURATION_SEC);
                cues.push((start, safe_end, std::mem::take(&mut cur_text)));
                cur_start = None;
                cur_words = 0;
            }
        }

        if cur_start.is_none() {
            cur_start = Some(seg_start);
            cur_end = seg_end;
            cur_text.push_str(token);
            cur_words = 1;
        } else {
            cur_text.push(' ');
            cur_text.push_str(token);
            cur_end = cur_end.max(seg_end);
            cur_words += 1;
        }
    }

    if let Some(start) = cur_start {
        if !cur_text.is_empty() {
            let safe_end = cur_end.max(start + MIN_CUE_DURATION_SEC);
            cues.push((start, safe_end, cur_text));
        }
    }

    let mut out = String::new();
    for (idx, (start, end, text)) in cues.into_iter().enumerate() {
        let num = idx + 1;
        let ts_start = format_srt_timestamp(start);
        let ts_end = format_srt_timestamp(end);
        out.push_str(&format!("{num}\n{ts_start} --> {ts_end}\n{text}\n\n"));
    }
    out
}

/// Derives sibling `.txt` and `.srt` paths for a recorded `.mp4`/`.mov` file.
pub fn transcript_paths_for_recording(recording_path: &Path) -> (PathBuf, PathBuf) {
    let txt_path = recording_path.with_extension("txt");
    let srt_path = recording_path.with_extension("srt");
    (txt_path, srt_path)
}

/// Writes `.txt` (and `.srt` when timestamped segments are present) next to `recording_path`.
pub fn write_transcript_files(
    recording_path: &Path,
    full_text: &str,
    segments: &[TranscriptSegment],
) -> io::Result<(PathBuf, Option<PathBuf>)> {
    let plain = format_plain_text(full_text, segments);
    if plain.trim().is_empty() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "No speech detected in recording.",
        ));
    }

    let (txt_path, srt_path) = transcript_paths_for_recording(recording_path);
    if let Some(parent) = txt_path.parent() {
        fs::create_dir_all(parent)?;
    }
    fs::write(&txt_path, plain)?;

    let srt = format_srt(segments);
    let written_srt = if !srt.is_empty() {
        fs::write(&srt_path, srt)?;
        Some(srt_path)
    } else {
        None
    };

    Ok((txt_path, written_srt))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seg(start: f64, dur: f64, text: &str) -> TranscriptSegment {
        TranscriptSegment {
            start_sec: start,
            duration_sec: dur,
            text: text.to_string(),
        }
    }

    #[test]
    fn test_format_srt_timestamp() {
        assert_eq!(format_srt_timestamp(0.0), "00:00:00,000");
        assert_eq!(format_srt_timestamp(-3.5), "00:00:00,000");
        assert_eq!(format_srt_timestamp(65.432), "00:01:05,432");
        assert_eq!(format_srt_timestamp(3723.005), "01:02:03,005");
    }

    #[test]
    fn test_format_plain_text_prefers_punctuated_full_text() {
        let segs = vec![seg(0.0, 0.4, "hello"), seg(0.5, 0.4, "world")];
        assert_eq!(format_plain_text("Hello, world!", &segs), "Hello, world!\n");
    }

    #[test]
    fn test_format_plain_text_paragraphs_on_long_pause() {
        let segs = vec![
            seg(0.0, 0.4, "First"),
            seg(0.5, 0.4, "sentence"),
            seg(3.5, 0.5, "Next"),
            seg(4.1, 0.4, "paragraph"),
        ];
        assert_eq!(
            format_plain_text("", &segs),
            "First sentence\n\nNext paragraph\n"
        );
    }

    #[test]
    fn test_format_srt_splits_on_pauses() {
        let segs = vec![
            seg(0.0, 0.4, "Hello"),
            seg(0.5, 0.4, "everyone"),
            seg(2.5, 0.5, "Welcome"),
            seg(3.1, 0.4, "back"),
        ];
        let srt = format_srt(&segs);
        let expected = "\
1
00:00:00,000 --> 00:00:00,900
Hello everyone

2
00:00:02,500 --> 00:00:03,500
Welcome back

";
        assert_eq!(srt, expected);
    }

    #[test]
    fn test_write_transcript_files_creates_txt_and_srt() {
        let tmp = std::env::temp_dir().join("voxscreen_test_transcript");
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).unwrap();

        let rec = tmp.join("VoxScreen_test.mp4");
        let segs = vec![seg(0.1, 0.3, "Testing"), seg(0.5, 0.4, "VoxScreen")];
        let (txt_path, srt_path) =
            write_transcript_files(&rec, "Testing VoxScreen.", &segs).unwrap();

        assert_eq!(txt_path, tmp.join("VoxScreen_test.txt"));
        assert_eq!(srt_path, Some(tmp.join("VoxScreen_test.srt")));
        assert_eq!(fs::read_to_string(&txt_path).unwrap(), "Testing VoxScreen.\n");
        assert!(fs::read_to_string(srt_path.unwrap())
            .unwrap()
            .contains("00:00:00,100 --> 00:00:00,900"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn test_write_transcript_files_rejects_empty_speech() {
        let tmp = std::env::temp_dir().join("voxscreen_test_transcript_empty");
        let rec = tmp.join("empty.mp4");
        let err = write_transcript_files(&rec, "   ", &[]).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::InvalidData);
    }
}
