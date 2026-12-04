use std::os::raw::c_char;
use std::sync::{Mutex, OnceLock};

use crate::audio::{AudioEngine, CANONICAL_CHANNELS};
use crate::bridge::{
    self, c_buf_to_string, c_ptr_to_string, copy_str_to_c_buf, VsMicItem, VsSourceItem,
    VsStartConfig, VsUiSnapshot, VS_MIC_PERM_AUTHORIZED, VS_STREAM_MICROPHONE,
};
use crate::config::{AppConfig, AudioMode};
use crate::state::{CaptureSource, MicDevice, RecordingClock, RecordingStatus, SourceKind};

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
    status_message: String,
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
            status_message: "Ready to record".to_string(),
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

pub fn init() {
    let _ = ctrl();
}

fn sync_idle_mic_monitor() {
    // Only monitor the mic when the setup/settings window is visible (controlled by UI),
    // so macOS does not display the orange microphone indicator while idle in the menu bar.
    bridge::set_mic_monitor(false, "");
}

#[no_mangle]
pub extern "C" fn vs_rust_init() {
    init();
}

#[no_mangle]
pub extern "C" fn vs_rust_set_preview_monitor(visible: bool) {
    let (should_monitor, mic_id) = {
        let st = ctrl().state.lock().unwrap();
        let idle = matches!(st.status, RecordingStatus::Idle | RecordingStatus::Error);
        (
            visible && idle && st.config.capture_microphone,
            st.config.selected_mic_id.clone(),
        )
    };
    bridge::set_mic_monitor(should_monitor, &mic_id);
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

    let mut st = ctrl().state.lock().unwrap();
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

    let mut st = ctrl().state.lock().unwrap();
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
    let current_status = { ctrl().state.lock().unwrap().status };
    match current_status {
        RecordingStatus::Idle | RecordingStatus::Error => start_recording_flow(),
        RecordingStatus::Recording | RecordingStatus::Paused => vs_rust_action_stop(),
        RecordingStatus::Preparing | RecordingStatus::Finalizing => {}
    }
}

fn start_recording_flow() {
    let (start_cfg, capture_sys, capture_mic) = {
        let mut st = ctrl().state.lock().unwrap();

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
        let mut audio = ctrl().audio.lock().unwrap();
        audio.prepare_for_recording(capture_sys, capture_mic);
    }

    bridge::notify_ui();

    if let Err(err) = bridge::start_capture(&start_cfg) {
        let mut st = ctrl().state.lock().unwrap();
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
        let mut st = ctrl().state.lock().unwrap();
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
        let mut st = ctrl().state.lock().unwrap();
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
    let mut st = ctrl().state.lock().unwrap();
    if matches!(st.status, RecordingStatus::Idle | RecordingStatus::Error) {
        st.selected_source_kind = SourceKind::from_u32(kind);
        st.selected_source_id = source_id;
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_select_mic(device_id: *const c_char) {
    let id = unsafe { c_ptr_to_string(device_id) };
    {
        let mut st = ctrl().state.lock().unwrap();
        st.config.selected_mic_id = id;
        let _ = st.config.save();
    }
    sync_idle_mic_monitor();
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_capture_system_audio(enabled: bool) {
    {
        let mut st = ctrl().state.lock().unwrap();
        st.config.capture_system_audio = enabled;
        let _ = st.config.save();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_capture_mic(enabled: bool) {
    {
        let mut st = ctrl().state.lock().unwrap();
        st.config.capture_microphone = enabled;
        let _ = st.config.save();
    }
    sync_idle_mic_monitor();
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_audio_mode(mode: u32) {
    {
        let mut st = ctrl().state.lock().unwrap();
        st.config.audio_mode = AudioMode::from_u32(mode);
        let _ = st.config.save();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_set_fps(fps: u32) {
    {
        let mut st = ctrl().state.lock().unwrap();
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
        let mut st = ctrl().state.lock().unwrap();
        st.config.output_dir = path;
        let _ = st.config.ensure_output_dir();
        let _ = st.config.save();
        st.status_message = "Updated output folder".to_string();
    }
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_action_open_last_recording() {
    let path = { ctrl().state.lock().unwrap().last_recording_path.clone() };
    if let Some(p) = path {
        bridge::open_path_in_finder(&p);
    } else {
        vs_rust_action_open_recordings_folder();
    }
}

#[no_mangle]
pub extern "C" fn vs_rust_action_open_recordings_folder() {
    let dir = {
        let st = ctrl().state.lock().unwrap();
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
        let mut audio = ctrl().audio.lock().unwrap();
        audio.decay_meters();
        (
            audio.sys_meter.level,
            audio.sys_meter.peak,
            audio.mic_meter.level,
            audio.mic_meter.peak,
        )
    };

    let st = ctrl().state.lock().unwrap();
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
        ..Default::default()
    };
    copy_str_to_c_buf(&st.config.selected_mic_id, &mut snap.selected_mic_id);
    copy_str_to_c_buf(&st.config.output_dir, &mut snap.output_dir);
    if let Some(last) = &st.last_recording_path {
        copy_str_to_c_buf(last, &mut snap.last_recording_path);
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
        ctrl().state.lock().unwrap().config.audio_mode == AudioMode::Mixed
    };

    let input =
        unsafe { std::slice::from_raw_parts(in_stereo_f32, in_frames as usize * CANONICAL_CHANNELS) };
    let is_mic = stream_kind == VS_STREAM_MICROPHONE;

    let mut audio = ctrl().audio.lock().unwrap();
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

    let mut audio = ctrl().audio.lock().unwrap();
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
        let mut st = ctrl().state.lock().unwrap();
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

    {
        let mut st = ctrl().state.lock().unwrap();
        st.clock.stop();
        if success && !out_str.is_empty() {
            st.status = RecordingStatus::Idle;
            st.last_recording_path = Some(out_str.clone());
            let file_name = std::path::Path::new(&out_str)
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("recording");
            st.status_message = format!("Saved {file_name}");
        } else {
            st.status = RecordingStatus::Error;
            st.status_message = if err_str.is_empty() {
                "Recording stopped unexpectedly".to_string()
            } else {
                err_str
            };
        }
        st.current_output_path = None;
    }

    {
        let mut audio = ctrl().audio.lock().unwrap();
        audio.sys_meter.reset();
    }

    sync_idle_mic_monitor();
    bridge::notify_ui();
}

#[no_mangle]
pub extern "C" fn vs_rust_on_capture_error(error_msg: *const c_char) {
    let err_str = unsafe { c_ptr_to_string(error_msg) };
    {
        let mut st = ctrl().state.lock().unwrap();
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
