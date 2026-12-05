use std::os::raw::c_char;
use std::sync::{Mutex, MutexGuard, OnceLock};

use crate::audio::{AudioEngine, CANONICAL_CHANNELS};
use crate::bridge::{
    self, c_buf_to_string, c_ptr_to_string, copy_str_to_c_buf, VsMicItem, VsSourceItem,
    VsStartConfig, VsTranscriptSegment, VsUiSnapshot, VS_MIC_PERM_AUTHORIZED, VS_STREAM_MICROPHONE,
};
use crate::config::{AppConfig, AudioMode};
use crate::state::{CaptureSource, MicDevice, RecordingClock, RecordingStatus, SourceKind};
use crate::transcript::{self, TranscriptSegment};

struct AppState {
    config: AppConfig,
    status: RecordingStatus,
    clock: RecordingClock,
    sources: Vec<CaptureSource>,
    mics: Vec<MicDevice>,
    selected_source_kind: SourceKind,
    selected_source_id: u32,
    current_output_path: Option<String>,
    last_recording_path: Option<String>,
    last_transcript_path: Option<String>,
    is_transcribing: bool,
    status_message: String,
    preview_window_visible: bool,
}

impl AppState {
    fn new() -> Self {
        let config = AppConfig::load();
        let _ = config.ensure_output_dir();
        Self {
            config,
            status: RecordingStatus::Idle,
            clock: RecordingClock::default(),
            sources: Vec::new(),
            mics: Vec::new(),
            selected_source_kind: SourceKind::Display,
            selected_source_id: 0,
            current_output_path: None,
            last_recording_path: None,
            last_transcript_path: None,
            is_transcribing: false,
            status_message: "Ready to record".to_string(),
            preview_window_visible: false,
        }
    }
}

struct Controller {
    state: Mutex<AppState>,
    audio: Mutex<AudioEngine>,
}

static CONTROLLER: OnceLock<Controller> = OnceLock::new();

fn ctrl() -> &'static Controller {
    CONTROLLER.get_or_init(|| Controller {
        state: Mutex::new(AppState::new()),
        audio: Mutex::new(AudioEngine::default()),
    })
}

fn lock_state() -> MutexGuard<'static, AppState> {
    ctrl().state.lock().unwrap_or_else(|e| e.into_inner())
}

fn lock_audio() -> MutexGuard<'static, AudioEngine> {
    ctrl().audio.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn init() {
    let _ = ctrl();
}

#[no_mangle]
pub extern "C" fn vs_rust_global_hotkeys_enabled() -> bool {
    lock_state().config.global_hotkeys
}

fn sync_idle_mic_monitor() {
    // Only monitor the mic when idle and the settings window is visible,
    // so macOS does not display the orange microphone indicator while idle in the menu bar.
    let (should_monitor, mic_id) = {
        let st = lock_state();
        let idle = matches!(st.status, RecordingStatus::Idle | RecordingStatus::Error);
        (
            st.preview_window_visible && idle && st.config.capture_microphone,
            st.config.selected_mic_id.clone(),
        )
    };
    bridge::set_mic_monitor(should_monitor, &mic_id);
}

#[no_mangle]
pub extern "C" fn vs_rust_init() {
    init();
}

#[no_mangle]
pub extern "C" fn vs_rust_set_preview_monitor(visible: bool) {
    {
        let mut st = lock_state();
        st.preview_window_visible = visible;
    }
    sync_idle_mic_monitor();
}

#[no_mangle]
pub extern "C" fn vs_rust_set_sources(items: *const VsSourceItem, count: u32) {
    let mut list = Vec::with_capacity(count as usize);
    if !items.is_null() && count > 0 {
        let slice = unsafe { std::slice::from_raw_parts(items, count as usize) };
        for item in slice {
            list.push(CaptureSource {
                kind: SourceKind::from_u32(item.kind),
                source_id: item.source_id,
                width: item.width,
                height: item.height,
                title: c_buf_to_string(&item.title),
                subtitle: c_buf_to_string(&item.subtitle),
            });
        }
    }

    let mut st = lock_state();
    let still_exists = list.iter().any(|s| {
        s.kind == st.selected_source_kind && s.source_id == st.selected_source_id
    });
    if !still_exists {
        if let Some(first) = list.first() {
            st.selected_source_kind = first.kind;
            st.selected_source_id = first.source_id;
        }
    }
    st.sources = list;
}

#[no_mangle]
pub extern "C" fn vs_rust_set_mics(items: *const VsMicItem, count: u32) {
    let mut list = Vec::with_capacity(count as usize);
    if !items.is_null() && count > 0 {
        let slice = unsafe { std::slice::from_raw_parts(items, count as usize) };
        for item in slice {
            list.push(MicDevice {
                device_id: c_buf_to_string(&item.device_id),
                name: c_buf_to_string(&item.name),
            });
        }
    }

    let mut st = lock_state();
    if !st.config.selected_mic_id.is_empty()
        && !list.iter().any(|m| m.device_id == st.config.selected_mic_id)
    {
        st.config.selected_mic_id.clear();
        let _ = st.config.save();
    }
    st.mics = list;
}

#[no_mangle]
pub extern "C" fn vs_rust_action_toggle_record() {
    let current_status = { lock_state().status };
    match current_status {
        RecordingStatus::Idle | RecordingStatus::Error => start_recording_flow(),
        RecordingStatus::Recording | RecordingStatus::Paused => vs_rust_action_stop(),
        RecordingStatus::Preparing | RecordingStatus::Finalizing => {}
    }
}

fn start_recording_flow() {
    let (start_cfg, capture_sys, capture_mic) = {
        let mut st = lock_state();

        if st.config.capture_microphone {
            let mic_perm = bridge::check_mic_permission(true);
            if mic_perm != VS_MIC_PERM_AUTHORIZED {
                st.status = RecordingStatus::Error;
                st.status_message =
                    "Allow Microphone access (or turn off Mic) to record.".to_string();
                drop(st);
                bridge::notify_ui();
                return;
            }
        }

        let output_path = match st.config.generate_recording_path() {
            Ok(p) => p,
            Err(e) => {
                st.status = RecordingStatus::Error;
                st.status_message = format!("Output folder error: {e}");
                drop(st);
                bridge::notify_ui();
                return;
            }
        };

        let output_str = output_path.to_string_lossy().to_string();
        let mut cfg = VsStartConfig {
            source_kind: st.selected_source_kind.as_u32(),
            source_id: st.selected_source_id,
            capture_system_audio: st.config.capture_system_audio,
            capture_microphone: st.config.capture_microphone,
            audio_mode: st.config.audio_mode.as_u32(),
            fps: st.config.fps,
            mic_device_id: [0; 128],
            output_path: [0; 1024],
        };
        copy_str_to_c_buf(&st.config.selected_mic_id, &mut cfg.mic_device_id);
        copy_str_to_c_buf(&output_str, &mut cfg.output_path);

        st.status = RecordingStatus::Preparing;
        st.current_output_path = Some(output_str);
        st.status_message = "Starting capture...".to_string();
        st.clock.reset();
        (cfg, st.config.capture_system_audio, st.config.capture_microphone)
    };

    // Stop idle mic preview monitor so SCStream owns the microphone cleanly
    bridge::set_mic_monitor(false, "");

    {
        let mut audio = lock_audio();
        audio.prepare_for_recording(capture_sys, capture_mic);
    }

    bridge::notify_ui();

    if let Err(err) = bridge::start_capture(&start_cfg) {
        let mut st = lock_state();
        st.status = RecordingStatus::Error;
        st.status_message = err;
        drop(st);
        sync_idle_mic_monitor();
        bridge::notify_ui();
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_toggle_pause() {
    let target_pause = {
        let mut st = lock_state();
        match st.status {
            RecordingStatus::Recording => {
                st.status = RecordingStatus::Paused;
                st.clock.pause();
                st.status_message = "Paused".to_string();
                Some(true)
            }
            RecordingStatus::Paused => {
                st.status = RecordingStatus::Recording;
                st.clock.resume();
                st.status_message = "Recording".to_string();
                Some(false)
            }
            _ => None,
        }
    };

    if let Some(paused) = target_pause {
        bridge::set_capture_paused(paused);
        bridge::notify_ui();
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_stop() {
    let should_stop = {
        let mut st = lock_state();
        match st.status {
            RecordingStatus::Recording | RecordingStatus::Paused | RecordingStatus::Preparing => {
                st.status = RecordingStatus::Finalizing;
                st.clock.stop();
                st.status_message = "Saving recording...".to_string();
                true
            }
            _ => false,
        }
    };

    if should_stop {
        bridge::notify_ui();
        bridge::stop_capture();
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_select_source(kind: u32, source_id: u32) {
    let mut st = lock_state();
    if matches!(st.status, RecordingStatus::Idle | RecordingStatus::Error) {
        st.selected_source_kind = SourceKind::from_u32(kind);
        st.selected_source_id = source_id;
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_select_mic(device_id: *const c_char) {
    let id = unsafe { c_ptr_to_string(device_id) };
    {
        let mut st = lock_state();
        st.config.selected_mic_id = id;
        let _ = st.config.save();
    }
    sync_idle_mic_monitor();
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_capture_system_audio(enabled: bool) {
    {
        let mut st = lock_state();
        st.config.capture_system_audio = enabled;
        let _ = st.config.save();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_capture_mic(enabled: bool) {
    {
        let mut st = lock_state();
        st.config.capture_microphone = enabled;
        let _ = st.config.save();
    }
    sync_idle_mic_monitor();
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_audio_mode(mode: u32) {
    {
        let mut st = lock_state();
        st.config.audio_mode = AudioMode::from_u32(mode);
        let _ = st.config.save();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_fps(fps: u32) {
    {
        let mut st = lock_state();
        st.config.fps = if fps == 30 { 30 } else { 60 };
        let _ = st.config.save();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_output_dir(dir: *const c_char) {
    let path = unsafe { c_ptr_to_string(dir) };
    if path.trim().is_empty() {
        return;
    }
    {
        let mut st = lock_state();
        st.config.output_dir = path;
        let _ = st.config.ensure_output_dir();
        let _ = st.config.save();
        st.status_message = "Updated output folder".to_string();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_auto_transcribe(enabled: bool) {
    {
        let mut st = lock_state();
        st.config.auto_transcribe = enabled;
        let _ = st.config.save();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_transcribe_last_recording() {
    let media_path = {
        let mut st = lock_state();
        if st.is_transcribing {
            return;
        }
        let Some(path) = st.last_recording_path.clone() else {
            st.status_message = "No recording available to transcribe".to_string();
            drop(st);
            bridge::notify_ui();
            return;
        };
        st.is_transcribing = true;
        st.status_message = "Transcribing recording...".to_string();
        path
    };
    bridge::notify_ui();
    bridge::transcribe_recording(&media_path);
}

#[no_mangle]
pub extern "C" fn vs_rust_action_open_last_recording() {
    let path = { lock_state().last_recording_path.clone() };
    if let Some(p) = path {
        bridge::open_path_in_finder(&p);
    } else {
        vs_rust_action_open_recordings_folder();
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_open_last_transcript() {
    let path = { lock_state().last_transcript_path.clone() };
    if let Some(p) = path {
        bridge::open_path_in_finder(&p);
    } else {
        vs_rust_action_open_recordings_folder();
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_open_recordings_folder() {
    let dir = {
        let st = lock_state();
        let _ = st.config.ensure_output_dir();
        st.config.output_dir.clone()
    };
    bridge::open_folder_in_finder(&dir);
}

#[no_mangle]
pub extern "C" fn vs_rust_get_snapshot(out_snap: *mut VsUiSnapshot) {
    if out_snap.is_null() {
        return;
    }
    let (sys_lvl, sys_pk, mic_lvl, mic_pk) = {
        let mut audio = lock_audio();
        audio.decay_meters();
        (
            audio.sys_meter.level,
            audio.sys_meter.peak,
            audio.mic_meter.level,
            audio.mic_meter.peak,
        )
    };

    let st = lock_state();
    let mut snap = VsUiSnapshot {
        status: st.status.as_u32(),
        elapsed_ms: st.clock.elapsed_ms(),
        system_level: sys_lvl,
        system_peak: sys_pk,
        mic_level: mic_lvl,
        mic_peak: mic_pk,
        capture_system_audio: st.config.capture_system_audio,
        capture_microphone: st.config.capture_microphone,
        audio_mode: st.config.audio_mode.as_u32(),
        fps: st.config.fps,
        selected_source_kind: st.selected_source_kind.as_u32(),
        selected_source_id: st.selected_source_id,
        auto_transcribe: st.config.auto_transcribe,
        is_transcribing: st.is_transcribing,
        ..Default::default()
    };
    copy_str_to_c_buf(&st.config.selected_mic_id, &mut snap.selected_mic_id);
    copy_str_to_c_buf(&st.config.output_dir, &mut snap.output_dir);
    if let Some(last) = &st.last_recording_path {
        copy_str_to_c_buf(last, &mut snap.last_recording_path);
    }
    if let Some(last_tx) = &st.last_transcript_path {
        copy_str_to_c_buf(last_tx, &mut snap.last_transcript_path);
    }
    copy_str_to_c_buf(&st.status_message, &mut snap.status_message);

    unsafe {
        *out_snap = snap;
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_process_audio(
    stream_kind: u32,
    in_stereo_f32: *const f32,
    in_frames: u32,
    in_sample_rate: u32,
    pts_us: i64,
    is_recording_active: bool,
    out_norm_buf: *mut f32,
    out_norm_cap_frames: u32,
    out_norm_frames: *mut u32,
    out_mixed_buf: *mut f32,
    out_mixed_cap_frames: u32,
    out_mixed_frames: *mut u32,
    out_mixed_pts_us: *mut i64,
) {
    unsafe {
        if !out_norm_frames.is_null() {
            *out_norm_frames = 0;
        }
        if !out_mixed_frames.is_null() {
            *out_mixed_frames = 0;
        }
        if !out_mixed_pts_us.is_null() {
            *out_mixed_pts_us = 0;
        }
    }
    if in_stereo_f32.is_null() || in_frames == 0 {
        return;
    }

    let is_mixed_mode = {
        lock_state().config.audio_mode == AudioMode::Mixed
    };

    let input =
        unsafe { std::slice::from_raw_parts(in_stereo_f32, in_frames as usize * CANONICAL_CHANNELS) };
    let is_mic = stream_kind == VS_STREAM_MICROPHONE;

    let mut audio = lock_audio();
    let (norm, mixed, mixed_pts) = audio.process_chunk(
        is_mic,
        input,
        in_sample_rate,
        pts_us,
        is_recording_active,
        is_mixed_mode,
    );

    if !out_norm_buf.is_null() && !out_norm_frames.is_null() {
        let frames = (norm.len() / CANONICAL_CHANNELS).min(out_norm_cap_frames as usize);
        let elems = frames * CANONICAL_CHANNELS;
        unsafe {
            std::ptr::copy_nonoverlapping(norm.as_ptr(), out_norm_buf, elems);
            *out_norm_frames = frames as u32;
        }
    }

    if !out_mixed_buf.is_null() && !out_mixed_frames.is_null() && !mixed.is_empty() {
        let frames = (mixed.len() / CANONICAL_CHANNELS).min(out_mixed_cap_frames as usize);
        let elems = frames * CANONICAL_CHANNELS;
        unsafe {
            std::ptr::copy_nonoverlapping(mixed.as_ptr(), out_mixed_buf, elems);
            *out_mixed_frames = frames as u32;
            if !out_mixed_pts_us.is_null() {
                *out_mixed_pts_us = mixed_pts;
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_flush_mixer(
    out_mixed_buf: *mut f32,
    out_mixed_cap_frames: u32,
    out_mixed_frames: *mut u32,
    out_mixed_pts_us: *mut i64,
) {
    unsafe {
        if !out_mixed_frames.is_null() {
            *out_mixed_frames = 0;
        }
        if !out_mixed_pts_us.is_null() {
            *out_mixed_pts_us = 0;
        }
    }
    if out_mixed_buf.is_null() || out_mixed_frames.is_null() {
        return;
    }

    let mut audio = lock_audio();
    let (mixed, mixed_pts) = audio.flush_mixer_chunk(out_mixed_cap_frames as usize);
    if !mixed.is_empty() {
        let frames = (mixed.len() / CANONICAL_CHANNELS).min(out_mixed_cap_frames as usize);
        let elems = frames * CANONICAL_CHANNELS;
        unsafe {
            std::ptr::copy_nonoverlapping(mixed.as_ptr(), out_mixed_buf, elems);
            *out_mixed_frames = frames as u32;
            if !out_mixed_pts_us.is_null() {
                *out_mixed_pts_us = mixed_pts;
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_on_capture_started() {
    {
        let mut st = lock_state();
        st.status = RecordingStatus::Recording;
        st.clock.start();
        st.status_message = "Recording".to_string();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_on_capture_stopped(
    success: bool,
    output_path: *const c_char,
    error_msg: *const c_char,
) {
    let out_str = unsafe { c_ptr_to_string(output_path) };
    let err_str = unsafe { c_ptr_to_string(error_msg) };

    let auto_transcribe_target = {
        let mut st = lock_state();
        st.clock.stop();
        if success && !out_str.is_empty() {
            st.status = RecordingStatus::Idle;
            st.last_recording_path = Some(out_str.clone());
            st.last_transcript_path = None;
            let file_name = std::path::Path::new(&out_str)
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("recording");
            if st.config.auto_transcribe && !st.is_transcribing {
                st.is_transcribing = true;
                st.status_message = format!("Saved {file_name} — transcribing...");
                Some(out_str)
            } else {
                st.status_message = format!("Saved {file_name}");
                None
            }
        } else {
            st.status = RecordingStatus::Error;
            st.status_message = if err_str.is_empty() {
                "Recording stopped unexpectedly".to_string()
            } else {
                err_str
            };
            None
        }
    };

    {
        let mut st = lock_state();
        st.current_output_path = None;
    }

    {
        let mut audio = lock_audio();
        audio.sys_meter.reset();
    }

    sync_idle_mic_monitor();
    bridge::notify_ui();

    if let Some(media_path) = auto_transcribe_target {
        bridge::transcribe_recording(&media_path);
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_on_transcription_finished(
    success: bool,
    media_path: *const c_char,
    full_text: *const c_char,
    segments: *const VsTranscriptSegment,
    segment_count: u32,
    error_msg: *const c_char,
) {
    let media_str = unsafe { c_ptr_to_string(media_path) };
    let text_str = unsafe { c_ptr_to_string(full_text) };
    let err_str = unsafe { c_ptr_to_string(error_msg) };

    let mut rust_segments = Vec::with_capacity(segment_count as usize);
    if !segments.is_null() && segment_count > 0 {
        let slice = unsafe { std::slice::from_raw_parts(segments, segment_count as usize) };
        for s in slice {
            rust_segments.push(TranscriptSegment {
                start_sec: s.start_sec,
                duration_sec: s.duration_sec,
                text: c_buf_to_string(&s.text),
            });
        }
    }

    {
        let mut st = lock_state();
        st.is_transcribing = false;
        if success && !media_str.is_empty() {
            match transcript::write_transcript_files(
                std::path::Path::new(&media_str),
                &text_str,
                &rust_segments,
            ) {
                Ok((txt_path, srt_path)) => {
                    let txt_name = txt_path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .unwrap_or("transcript.txt");
                    st.last_transcript_path = Some(txt_path.to_string_lossy().to_string());
                    st.status_message = if srt_path.is_some() {
                        format!("Saved transcript {txt_name} (+ .srt)")
                    } else {
                        format!("Saved transcript {txt_name}")
                    };
                }
                Err(e) => {
                    st.status_message = format!("Transcript note: {e}");
                }
            }
        } else {
            st.status_message = if err_str.is_empty() {
                "Transcription failed".to_string()
            } else {
                err_str
            };
        }
    }

    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_on_capture_error(error_msg: *const c_char) {
    let err_str = unsafe { c_ptr_to_string(error_msg) };
    {
        let mut st = lock_state();
        st.clock.stop();
        st.status = RecordingStatus::Error;
        st.status_message = if err_str.is_empty() {
            "Capture stream interrupted".to_string()
        } else {
            err_str
        };
    }
    sync_idle_mic_monitor();
    bridge::notify_ui();
}
