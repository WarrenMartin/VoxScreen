#ifndef VOXSCREEN_BRIDGE_H
#define VOXSCREEN_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Recording status codes
#define VS_STATUS_IDLE 0
#define VS_STATUS_PREPARING 1
#define VS_STATUS_RECORDING 2
#define VS_STATUS_PAUSED 3
#define VS_STATUS_FINALIZING 4
#define VS_STATUS_ERROR 5

// Capture source kind
#define VS_SOURCE_DISPLAY 0
#define VS_SOURCE_WINDOW 1

// Audio track mode
#define VS_AUDIO_MODE_MIXED 0
#define VS_AUDIO_MODE_SEPARATE 1

// Audio stream kind
#define VS_STREAM_SYSTEM_AUDIO 0
#define VS_STREAM_MICROPHONE 1

// Microphone permission states
#define VS_MIC_PERM_NOT_DETERMINED 0
#define VS_MIC_PERM_DENIED 1
#define VS_MIC_PERM_AUTHORIZED 2

// Speech recognition permission states
#define VS_SPEECH_PERM_NOT_DETERMINED 0
#define VS_SPEECH_PERM_DENIED 1
#define VS_SPEECH_PERM_AUTHORIZED 2

// Canonical audio format shared between Rust and ObjC
#define VS_CANONICAL_SAMPLE_RATE 48000
#define VS_CANONICAL_CHANNELS 2

typedef struct {
    uint32_t kind;
    uint32_t source_id;
    uint32_t width;
    uint32_t height;
    char title[256];
    char subtitle[128];
} VsSourceItem;

typedef struct {
    char device_id[128];
    char name[128];
} VsMicItem;

typedef struct {
    uint32_t source_kind;
    uint32_t source_id;
    bool capture_system_audio;
    bool capture_microphone;
    uint32_t audio_mode;
    uint32_t fps;
    char mic_device_id[128];
    char output_path[1024];
} VsStartConfig;

typedef struct {
    double start_sec;
    double duration_sec;
    char text[128];
} VsTranscriptSegment;

typedef struct {
    uint32_t status;
    uint64_t elapsed_ms;
    float system_level;
    float system_peak;
    float mic_level;
    float mic_peak;
    bool capture_system_audio;
    bool capture_microphone;
    uint32_t audio_mode;
    uint32_t fps;
    uint32_t selected_source_kind;
    uint32_t selected_source_id;
    char selected_mic_id[128];
    char output_dir[1024];
    char last_recording_path[1024];
    char status_message[256];
    bool auto_transcribe;
    bool is_transcribing;
    char last_transcript_path[1024];
} VsUiSnapshot;

// =========================================================================
// Functions implemented in Objective-C (called by Rust)
// =========================================================================

void vs_ui_run(void);
void vs_ui_notify_state_changed(void);
void vs_ui_refresh_sources_async(void);

bool vs_capture_start(const VsStartConfig *cfg, char *err_buf, size_t err_buf_len);
void vs_capture_set_paused(bool paused);
void vs_capture_stop(void);

// Audio monitor preview (lets live mic & system meters work even before recording)
void vs_mic_monitor_set_enabled(bool enabled, const char *device_id);

void vs_open_path_in_finder(const char *path);
void vs_open_folder_in_finder(const char *dir_path);
void vs_open_privacy_settings(int kind); // 0 = Screen Recording, 1 = Microphone, 2 = Speech Recognition
bool vs_check_screen_permission(bool prompt);
int vs_check_mic_permission(bool prompt);
int vs_check_speech_permission(bool prompt);
void vs_choose_output_folder(const char *initial_dir);
void vs_transcribe_recording(const char *media_path);

// =========================================================================
// Functions implemented in Rust (called by Objective-C)
// =========================================================================

void vs_rust_init(void);
bool vs_rust_global_hotkeys_enabled(void);
void vs_rust_set_preview_monitor(bool visible);

void vs_rust_set_sources(const VsSourceItem *items, uint32_t count);
void vs_rust_set_mics(const VsMicItem *items, uint32_t count);

void vs_rust_action_toggle_record(void);
void vs_rust_action_toggle_pause(void);
void vs_rust_action_stop(void);
void vs_rust_action_select_source(uint32_t kind, uint32_t source_id);
void vs_rust_action_select_mic(const char *device_id);
void vs_rust_action_set_capture_system_audio(bool enabled);
void vs_rust_action_set_capture_mic(bool enabled);
void vs_rust_action_set_audio_mode(uint32_t mode);
void vs_rust_action_set_fps(uint32_t fps);
void vs_rust_action_set_output_dir(const char *dir);
void vs_rust_action_set_auto_transcribe(bool enabled);
void vs_rust_action_transcribe_last_recording(void);
void vs_rust_action_open_last_recording(void);
void vs_rust_action_open_last_transcript(void);
void vs_rust_action_open_recordings_folder(void);

void vs_rust_get_snapshot(VsUiSnapshot *out_snap);

// Audio processing callback:
// Receives interleaved Float32 stereo samples at `in_sample_rate` Hz (already converted to
// stereo float32 from device native format). Rust resamples to 48kHz stereo, updates
// live RMS/peak meters, and:
//  - In Separate mode: writes normalized 48kHz stereo frames to `out_norm_buf`.
//  - In Mixed mode: feeds the timestamp-aligned Rust mixer and writes any ready mixed
//    48kHz stereo frames to `out_mixed_buf` with `out_mixed_pts_us`.
void vs_rust_process_audio(
    uint32_t stream_kind,
    const float *in_stereo_f32,
    uint32_t in_frames,
    uint32_t in_sample_rate,
    int64_t pts_us,
    bool is_recording_active,
    float *out_norm_buf,
    uint32_t out_norm_cap_frames,
    uint32_t *out_norm_frames,
    float *out_mixed_buf,
    uint32_t out_mixed_cap_frames,
    uint32_t *out_mixed_frames,
    int64_t *out_mixed_pts_us
);

// Flush any remaining mixed audio samples at end of recording.
void vs_rust_flush_mixer(
    float *out_mixed_buf,
    uint32_t out_mixed_cap_frames,
    uint32_t *out_mixed_frames,
    int64_t *out_mixed_pts_us
);

void vs_rust_on_capture_started(void);
void vs_rust_on_capture_stopped(bool success, const char *output_path, const char *error_msg);
void vs_rust_on_capture_error(const char *error_msg);
void vs_rust_on_transcription_finished(
    bool success,
    const char *media_path,
    const char *full_text,
    const VsTranscriptSegment *segments,
    uint32_t segment_count,
    const char *error_msg
);

#ifdef __cplusplus
}
#endif

#endif // VOXSCREEN_BRIDGE_H
