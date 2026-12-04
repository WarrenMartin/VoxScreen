use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};

pub const VS_STREAM_MICROPHONE: u32 = 1;

pub const VS_MIC_PERM_AUTHORIZED: i32 = 2;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct VsSourceItem {
    pub kind: u32,
    pub source_id: u32,
    pub width: u32,
    pub height: u32,
    pub title: [c_char; 256],
    pub subtitle: [c_char; 128],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct VsMicItem {
    pub device_id: [c_char; 128],
    pub name: [c_char; 128],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct VsStartConfig {
    pub source_kind: u32,
    pub source_id: u32,
    pub capture_system_audio: bool,
    pub capture_microphone: bool,
    pub audio_mode: u32,
    pub fps: u32,
    pub mic_device_id: [c_char; 128],
    pub output_path: [c_char; 1024],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct VsTranscriptSegment {
    pub start_sec: f64,
    pub duration_sec: f64,
    pub text: [c_char; 128],
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct VsUiSnapshot {
    pub status: u32,
    pub elapsed_ms: u64,
    pub system_level: f32,
    pub system_peak: f32,
    pub mic_level: f32,
    pub mic_peak: f32,
    pub capture_system_audio: bool,
    pub capture_microphone: bool,
    pub audio_mode: u32,
    pub fps: u32,
    pub selected_source_kind: u32,
    pub selected_source_id: u32,
    pub selected_mic_id: [c_char; 128],
    pub output_dir: [c_char; 1024],
    pub last_recording_path: [c_char; 1024],
    pub status_message: [c_char; 256],
    pub auto_transcribe: bool,
    pub is_transcribing: bool,
    pub last_transcript_path: [c_char; 1024],
}

impl Default for VsUiSnapshot {
    fn default() -> Self {
        Self {
            status: 0,
            elapsed_ms: 0,
            system_level: 0.0,
            system_peak: 0.0,
            mic_level: 0.0,
            mic_peak: 0.0,
            capture_system_audio: true,
            capture_microphone: true,
            audio_mode: 0,
            fps: 60,
            selected_source_kind: 0,
            selected_source_id: 0,
            selected_mic_id: [0; 128],
            output_dir: [0; 1024],
            last_recording_path: [0; 1024],
            status_message: [0; 256],
            auto_transcribe: false,
            is_transcribing: false,
            last_transcript_path: [0; 1024],
        }
    }
}

pub fn copy_str_to_c_buf<const N: usize>(src: &str, dst: &mut [c_char; N]) {
    dst.fill(0);
    if N == 0 {
        return;
    }
    let bytes = src.as_bytes();
    let max_len = (N - 1).min(bytes.len());
    for (d, &b) in dst.iter_mut().take(max_len).zip(bytes.iter()) {
        *d = if b == 0 { b' ' as c_char } else { b as c_char };
    }
    dst[max_len] = 0;
}

pub fn c_buf_to_string(buf: &[c_char]) -> String {
    let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
    let bytes: Vec<u8> = buf[..len].iter().map(|&c| c as u8).collect();
    String::from_utf8_lossy(&bytes).into_owned()
}

pub unsafe fn c_ptr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    CStr::from_ptr(ptr).to_string_lossy().into_owned()
}

extern "C" {
    pub fn vs_ui_run();
    pub fn vs_ui_notify_state_changed();

    pub fn vs_capture_start(cfg: *const VsStartConfig, err_buf: *mut c_char, err_buf_len: usize)
        -> bool;
    pub fn vs_capture_set_paused(paused: bool);
    pub fn vs_capture_stop();

    pub fn vs_mic_monitor_set_enabled(enabled: bool, device_id: *const c_char);

    pub fn vs_open_path_in_finder(path: *const c_char);
    pub fn vs_open_folder_in_finder(dir_path: *const c_char);
    pub fn vs_check_mic_permission(prompt: bool) -> c_int;
    pub fn vs_transcribe_recording(media_path: *const c_char);
}

pub fn run_ui() {
    unsafe { vs_ui_run() };
}

pub fn notify_ui() {
    unsafe { vs_ui_notify_state_changed() };
}

pub fn start_capture(cfg: &VsStartConfig) -> Result<(), String> {
    let mut err_buf = [0 as c_char; 512];
    let ok = unsafe { vs_capture_start(cfg as *const VsStartConfig, err_buf.as_mut_ptr(), err_buf.len()) };
    if ok {
        Ok(())
    } else {
        let msg = c_buf_to_string(&err_buf);
        Err(if msg.is_empty() {
            "Failed to start ScreenCaptureKit session".to_string()
        } else {
            msg
        })
    }
}

pub fn set_capture_paused(paused: bool) {
    unsafe { vs_capture_set_paused(paused) };
}

pub fn stop_capture() {
    unsafe { vs_capture_stop() };
}

pub fn set_mic_monitor(enabled: bool, device_id: &str) {
    let c_id = CString::new(device_id).unwrap_or_default();
    unsafe { vs_mic_monitor_set_enabled(enabled, c_id.as_ptr()) };
}

pub fn open_path_in_finder(path: &str) {
    if let Ok(c_path) = CString::new(path) {
        unsafe { vs_open_path_in_finder(c_path.as_ptr()) };
    }
}

pub fn open_folder_in_finder(path: &str) {
    if let Ok(c_path) = CString::new(path) {
        unsafe { vs_open_folder_in_finder(c_path.as_ptr()) };
    }
}

pub fn check_mic_permission(prompt: bool) -> i32 {
    unsafe { vs_check_mic_permission(prompt) }
}

pub fn transcribe_recording(media_path: &str) {
    if let Ok(c_path) = CString::new(media_path) {
        unsafe { vs_transcribe_recording(c_path.as_ptr()) };
    }
}
