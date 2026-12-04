use std::collections::VecDeque;
use std::time::Instant;

pub const CANONICAL_SAMPLE_RATE: u32 = 48_000;
pub const CANONICAL_CHANNELS: usize = 2;

/// Maximum sample drift tolerated before re-anchoring a stream timeline (20 ms @ 48 kHz).
const JITTER_TOLERANCE_SAMPLES: i64 = 960;
/// Maximum lead one stream can hold ahead of a silent/stalled peer before emitting (100 ms @ 48 kHz).
const MAX_LEAD_SAMPLES: i64 = 4_800;

/// Smooth RMS + Peak hold meter mapped from [-60 dBFS, 0 dBFS] -> [0.0, 1.0].
#[derive(Debug, Clone)]
pub struct AudioMeter {
    pub level: f32,
    pub peak: f32,
    last_update: Instant,
    peak_hold_until: Instant,
}

impl Default for AudioMeter {
    fn default() -> Self {
        let now = Instant::now();
        Self {
            level: 0.0,
            peak: 0.0,
            last_update: now,
            peak_hold_until: now,
        }
    }
}

impl AudioMeter {
    pub fn push_stereo_f32(&mut self, interleaved: &[f32]) {
        if interleaved.is_empty() {
            return;
        }
        let mut sum_sq = 0.0f64;
        let mut max_abs = 0.0f32;
        for &s in interleaved {
            let a = s.abs();
            if a > max_abs {
                max_abs = a;
            }
            sum_sq += (s as f64) * (s as f64);
        }
        let rms = (sum_sq / interleaved.len() as f64).sqrt() as f32;
        let norm_rms = linear_to_meter(rms);
        let norm_peak = linear_to_meter(max_abs);

        // Fast attack, smooth release
        if norm_rms > self.level {
            self.level = self.level * 0.25 + norm_rms * 0.75;
        } else {
            self.level = self.level * 0.70 + norm_rms * 0.30;
        }

        let now = Instant::now();
        if norm_peak >= self.peak {
            self.peak = norm_peak;
            self.peak_hold_until = now + std::time::Duration::from_millis(650);
        } else if now >= self.peak_hold_until {
            self.peak = (self.peak - 0.04).max(self.level);
        }
        self.last_update = now;
    }

    /// Gracefully decay meters when no audio packets have arrived recently.
    pub fn decay_if_stale(&mut self) {
        let now = Instant::now();
        let elapsed = now.duration_since(self.last_update).as_secs_f32();
        if elapsed > 0.06 {
            self.level *= 0.78;
            if self.level < 0.005 {
                self.level = 0.0;
            }
            if now >= self.peak_hold_until {
                self.peak = (self.peak - 0.035).max(self.level);
                if self.peak < 0.005 {
                    self.peak = 0.0;
                }
            }
        }
    }

    pub fn reset(&mut self) {
        self.level = 0.0;
        self.peak = 0.0;
        self.last_update = Instant::now();
    }
}

#[inline]
pub fn linear_to_meter(amplitude: f32) -> f32 {
    if amplitude <= 1e-6 {
        return 0.0;
    }
    let db = 20.0 * amplitude.log10();
    ((db + 60.0) / 60.0).clamp(0.0, 1.0)
}

/// Transparent soft limiter: linear up to +/-0.85, smooth tanh knee above 0.85.
#[inline]
pub fn soft_limit(sample: f32) -> f32 {
    const THRESHOLD: f32 = 0.85;
    let abs = sample.abs();
    if abs <= THRESHOLD {
        sample
    } else {
        let sign = sample.signum();
        let excess = (abs - THRESHOLD) / (1.0 - THRESHOLD);
        sign * (THRESHOLD + (1.0 - THRESHOLD) * excess.tanh())
    }
}

/// Stateful stereo linear resampler converting arbitrary input sample rates to 48 kHz.
#[derive(Debug, Clone)]
pub struct StereoResampler {
    last_rate: u32,
    prev_l: f32,
    prev_r: f32,
    phase: f64,
    initialized: bool,
}

impl Default for StereoResampler {
    fn default() -> Self {
        Self {
            last_rate: CANONICAL_SAMPLE_RATE,
            prev_l: 0.0,
            prev_r: 0.0,
            phase: 0.0,
            initialized: false,
        }
    }
}

impl StereoResampler {
    pub fn reset(&mut self) {
        self.phase = 0.0;
        self.prev_l = 0.0;
        self.prev_r = 0.0;
        self.initialized = false;
    }

    pub fn resample_to_48k(&mut self, input: &[f32], in_rate: u32, out: &mut Vec<f32>) {
        out.clear();
        let in_frames = input.len() / CANONICAL_CHANNELS;
        if in_frames == 0 {
            return;
        }
        let effective_rate = if in_rate == 0 {
            CANONICAL_SAMPLE_RATE
        } else {
            in_rate
        };

        if effective_rate == CANONICAL_SAMPLE_RATE {
            out.extend_from_slice(&input[..in_frames * CANONICAL_CHANNELS]);
            self.last_rate = effective_rate;
            self.prev_l = input[(in_frames - 1) * 2];
            self.prev_r = input[(in_frames - 1) * 2 + 1];
            self.initialized = true;
            return;
        }

        if self.last_rate != effective_rate || !self.initialized {
            self.last_rate = effective_rate;
            self.phase = 0.0;
            self.prev_l = input[0];
            self.prev_r = input[1];
            self.initialized = true;
        }

        let step = effective_rate as f64 / CANONICAL_SAMPLE_RATE as f64;
        let expected_out = ((in_frames as f64) / step).ceil() as usize + 2;
        out.reserve(expected_out * CANONICAL_CHANNELS);

        // Virtual timeline where index 0 is `prev`, indices 1..=in_frames are `input[0..in_frames]`
        let max_pos = in_frames as f64;
        let mut pos = self.phase;

        while pos < max_pos {
            let idx = pos.floor() as usize;
            let frac = (pos - idx as f64) as f32;

            let (l0, r0) = if idx == 0 {
                (self.prev_l, self.prev_r)
            } else {
                let i = (idx - 1) * 2;
                (input[i], input[i + 1])
            };
            let (l1, r1) = if idx < in_frames {
                let i = idx * 2;
                (input[i], input[i + 1])
            } else {
                (l0, r0)
            };

            out.push(l0 + (l1 - l0) * frac);
            out.push(r0 + (r1 - r0) * frac);
            pos += step;
        }

        self.phase = pos - max_pos;
        self.prev_l = input[(in_frames - 1) * 2];
        self.prev_r = input[(in_frames - 1) * 2 + 1];
    }
}

#[derive(Debug, Default)]
struct StreamTimeline {
    /// Start sample index of the first frame currently stored in `frames`.
    start_sample: Option<i64>,
    /// Interleaved stereo samples (`len() == frame_count * 2`).
    samples: VecDeque<f32>,
}

impl StreamTimeline {
    fn reset(&mut self) {
        self.start_sample = None;
        self.samples.clear();
    }

    fn frame_count(&self) -> i64 {
        (self.samples.len() / CANONICAL_CHANNELS) as i64
    }

    fn end_sample(&self) -> Option<i64> {
        self.start_sample.map(|s| s + self.frame_count())
    }

    fn push(&mut self, pts_sample: i64, stereo_f32: &[f32]) {
        let frames = (stereo_f32.len() / CANONICAL_CHANNELS) as i64;
        if frames == 0 {
            return;
        }

        match self.end_sample() {
            None => {
                self.start_sample = Some(pts_sample);
                self.samples
                    .extend(&stereo_f32[..(frames as usize * CANONICAL_CHANNELS)]);
            }
            Some(expected_end) => {
                let delta = pts_sample - expected_end;
                if delta.abs() <= JITTER_TOLERANCE_SAMPLES {
                    // Contiguous append: absorb minor timestamp jitter smoothly
                    self.samples
                        .extend(&stereo_f32[..(frames as usize * CANONICAL_CHANNELS)]);
                } else if delta > JITTER_TOLERANCE_SAMPLES {
                    // Gap (e.g., stream resumed after silence): insert silence up to pts_sample
                    // Cap single silence fill to 2 seconds to avoid runaway memory on huge jumps
                    let gap_frames = delta.min(CANONICAL_SAMPLE_RATE as i64 * 2) as usize;
                    if delta > CANONICAL_SAMPLE_RATE as i64 * 2 {
                        // Re-anchor cleanly on extreme jumps
                        self.start_sample = Some(pts_sample);
                        self.samples.clear();
                    } else {
                        self.samples
                            .extend(std::iter::repeat(0.0f32).take(gap_frames * CANONICAL_CHANNELS));
                    }
                    self.samples
                        .extend(&stereo_f32[..(frames as usize * CANONICAL_CHANNELS)]);
                } else {
                    // Overlap / late packet: drop overlapping prefix if partial, or ignore if fully behind
                    let overlap = (-delta) as usize;
                    if overlap < frames as usize {
                        let start_idx = overlap * CANONICAL_CHANNELS;
                        self.samples
                            .extend(&stereo_f32[start_idx..(frames as usize * CANONICAL_CHANNELS)]);
                    }
                }
            }
        }
    }

    /// Consume one stereo frame at `target_sample`, returning `(0.0, 0.0)` if absent.
    fn pop_at(&mut self, target_sample: i64) -> (f32, f32) {
        let Some(start) = self.start_sample else {
            return (0.0, 0.0);
        };
        if target_sample < start {
            return (0.0, 0.0);
        }
        // Discard any samples strictly older than target_sample
        if target_sample > start {
            let skip_frames = (target_sample - start) as usize;
            let skip_elems = (skip_frames * CANONICAL_CHANNELS).min(self.samples.len());
            self.samples.drain(..skip_elems);
            if self.samples.is_empty() {
                self.start_sample = None;
                return (0.0, 0.0);
            }
            self.start_sample = Some(target_sample);
        }

        if self.samples.len() >= CANONICAL_CHANNELS {
            let l = self.samples.pop_front().unwrap_or(0.0);
            let r = self.samples.pop_front().unwrap_or(0.0);
            if self.samples.is_empty() {
                self.start_sample = None;
            } else {
                self.start_sample = Some(target_sample + 1);
            }
            (l, r)
        } else {
            self.samples.clear();
            self.start_sample = None;
            (0.0, 0.0)
        }
    }
}

/// Timestamp-aligned stereo mixer for System Audio + External Microphone @ 48 kHz.
#[derive(Debug)]
pub struct StereoAudioMixer {
    sys: StreamTimeline,
    mic: StreamTimeline,
    next_out_sample: Option<i64>,
    pub sys_enabled: bool,
    pub mic_enabled: bool,
    pub sys_gain: f32,
    pub mic_gain: f32,
}

impl Default for StereoAudioMixer {
    fn default() -> Self {
        Self {
            sys: StreamTimeline::default(),
            mic: StreamTimeline::default(),
            next_out_sample: None,
            sys_enabled: true,
            mic_enabled: true,
            sys_gain: 0.95,
            mic_gain: 1.0,
        }
    }
}

impl StereoAudioMixer {
    pub fn reset(&mut self, sys_enabled: bool, mic_enabled: bool) {
        self.sys.reset();
        self.mic.reset();
        self.next_out_sample = None;
        self.sys_enabled = sys_enabled;
        self.mic_enabled = mic_enabled;
    }

    #[inline]
    pub fn us_to_sample(pts_us: i64) -> i64 {
        (pts_us.saturating_mul(CANONICAL_SAMPLE_RATE as i64)) / 1_000_000
    }

    #[inline]
    pub fn sample_to_us(sample: i64) -> i64 {
        (sample.saturating_mul(1_000_000)) / (CANONICAL_SAMPLE_RATE as i64)
    }

    /// Push a chunk of 48kHz stereo f32 frames for `is_mic` (false = system, true = mic).
    /// Writes any ready mixed frames into `out_mixed` and returns `Some(start_pts_us)`.
    pub fn push_and_mix(
        &mut self,
        is_mic: bool,
        pts_us: i64,
        stereo_48k: &[f32],
        out_mixed: &mut Vec<f32>,
    ) -> Option<i64> {
        out_mixed.clear();
        let pts_sample = Self::us_to_sample(pts_us);

        if is_mic {
            if self.mic_enabled {
                self.mic.push(pts_sample, stereo_48k);
            }
        } else if self.sys_enabled {
            self.sys.push(pts_sample, stereo_48k);
        }

        if self.next_out_sample.is_none() {
            let earliest = match (self.sys.start_sample, self.mic.start_sample) {
                (Some(a), Some(b)) => Some(a.min(b)),
                (Some(a), None) => Some(a),
                (None, Some(b)) => Some(b),
                (None, None) => None,
            };
            self.next_out_sample = earliest;
        }

        let start_out = self.next_out_sample?;
        let emit_until = self.compute_emit_target(start_out)?;
        if emit_until <= start_out {
            return None;
        }

        let frames_to_emit = (emit_until - start_out) as usize;
        out_mixed.reserve(frames_to_emit * CANONICAL_CHANNELS);

        for i in 0..frames_to_emit {
            let sample_idx = start_out + i as i64;
            let (sl, sr) = self.sys.pop_at(sample_idx);
            let (ml, mr) = self.mic.pop_at(sample_idx);
            let l = soft_limit(sl * self.sys_gain + ml * self.mic_gain);
            let r = soft_limit(sr * self.sys_gain + mr * self.mic_gain);
            out_mixed.push(l);
            out_mixed.push(r);
        }

        self.next_out_sample = Some(emit_until);
        Some(Self::sample_to_us(start_out))
    }

    fn compute_emit_target(&self, start_out: i64) -> Option<i64> {
        match (self.sys_enabled, self.mic_enabled) {
            (true, true) => {
                match (self.sys.end_sample(), self.mic.end_sample()) {
                    (Some(s_end), Some(m_end)) => {
                        let both_ready = s_end.min(m_end);
                        let lead_cutoff = s_end.max(m_end) - MAX_LEAD_SAMPLES;
                        let target = both_ready.max(lead_cutoff);
                        if target > start_out {
                            Some(target)
                        } else {
                            None
                        }
                    }
                    (Some(only_end), None) | (None, Some(only_end)) => {
                        // Peer hasn't produced audio yet (e.g., silent system audio).
                        // Allow up to MAX_LEAD_SAMPLES latency before streaming solo.
                        let target = only_end - MAX_LEAD_SAMPLES;
                        if target > start_out {
                            Some(target)
                        } else {
                            None
                        }
                    }
                    (None, None) => None,
                }
            }
            (true, false) => self.sys.end_sample(),
            (false, true) => self.mic.end_sample(),
            (false, false) => None,
        }
    }

    /// Flush remaining buffered samples (up to `max_frames` per call) and reset timeline anchors
    /// once completely drained so pause/resume re-anchors cleanly.
    pub fn flush_chunk(&mut self, max_frames: usize, out_mixed: &mut Vec<f32>) -> Option<i64> {
        out_mixed.clear();
        if max_frames == 0 {
            return None;
        }
        let start_out = self.next_out_sample?;
        let end_out = match (self.sys.end_sample(), self.mic.end_sample()) {
            (Some(a), Some(b)) => a.max(b),
            (Some(a), None) => a,
            (None, Some(b)) => b,
            (None, None) => {
                self.next_out_sample = None;
                return None;
            }
        };
        if end_out <= start_out {
            self.sys.reset();
            self.mic.reset();
            self.next_out_sample = None;
            return None;
        }
        let total_remaining = (end_out - start_out) as usize;
        let frames_to_emit = total_remaining.min(max_frames);
        out_mixed.reserve(frames_to_emit * CANONICAL_CHANNELS);
        for i in 0..frames_to_emit {
            let sample_idx = start_out + i as i64;
            let (sl, sr) = self.sys.pop_at(sample_idx);
            let (ml, mr) = self.mic.pop_at(sample_idx);
            out_mixed.push(soft_limit(sl * self.sys_gain + ml * self.mic_gain));
            out_mixed.push(soft_limit(sr * self.sys_gain + mr * self.mic_gain));
        }
        let new_pos = start_out + frames_to_emit as i64;
        if new_pos >= end_out {
            self.sys.reset();
            self.mic.reset();
            self.next_out_sample = None;
        } else {
            self.next_out_sample = Some(new_pos);
        }
        Some(Self::sample_to_us(start_out))
    }

    /// Flush all remaining buffered samples in a single call.
    #[cfg(test)]
    pub fn flush(&mut self, out_mixed: &mut Vec<f32>) -> Option<i64> {
        self.flush_chunk(usize::MAX, out_mixed)
    }
}

/// Complete real-time audio engine owned by Rust (isolated under its own mutex).
#[derive(Debug, Default)]
pub struct AudioEngine {
    pub sys_meter: AudioMeter,
    pub mic_meter: AudioMeter,
    pub sys_resampler: StereoResampler,
    pub mic_resampler: StereoResampler,
    pub mixer: StereoAudioMixer,
    scratch_norm: Vec<f32>,
    scratch_mixed: Vec<f32>,
}

impl AudioEngine {
    pub fn prepare_for_recording(&mut self, sys_enabled: bool, mic_enabled: bool) {
        self.sys_resampler.reset();
        self.mic_resampler.reset();
        self.mixer.reset(sys_enabled, mic_enabled);
    }

    pub fn decay_meters(&mut self) {
        self.sys_meter.decay_if_stale();
        self.mic_meter.decay_if_stale();
    }

    #[allow(clippy::too_many_arguments)]
    pub fn process_chunk(
        &mut self,
        is_mic: bool,
        in_stereo_f32: &[f32],
        in_sample_rate: u32,
        pts_us: i64,
        is_recording_active: bool,
        is_mixed_mode: bool,
    ) -> (&[f32], &[f32], i64) {
        // 1. Resample to canonical 48 kHz stereo
        if is_mic {
            self.mic_resampler
                .resample_to_48k(in_stereo_f32, in_sample_rate, &mut self.scratch_norm);
            self.mic_meter.push_stereo_f32(&self.scratch_norm);
        } else {
            self.sys_resampler
                .resample_to_48k(in_stereo_f32, in_sample_rate, &mut self.scratch_norm);
            self.sys_meter.push_stereo_f32(&self.scratch_norm);
        }

        // 2. Mix if recording & mixed mode
        self.scratch_mixed.clear();
        let mut mixed_pts_us = 0i64;
        if is_recording_active && is_mixed_mode {
            if let Some(pts) =
                self.mixer
                    .push_and_mix(is_mic, pts_us, &self.scratch_norm, &mut self.scratch_mixed)
            {
                mixed_pts_us = pts;
            }
        }

        (&self.scratch_norm, &self.scratch_mixed, mixed_pts_us)
    }

    pub fn flush_mixer_chunk(&mut self, max_frames: usize) -> (&[f32], i64) {
        let pts = self
            .mixer
            .flush_chunk(max_frames, &mut self.scratch_mixed)
            .unwrap_or(0);
        (&self.scratch_mixed, pts)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_soft_limit_preserves_headroom_and_prevents_clipping() {
        assert!((soft_limit(0.5) - 0.5).abs() < 1e-6);
        assert!((soft_limit(-0.8) - (-0.8)).abs() < 1e-6);
        let limited = soft_limit(2.0);
        assert!(limited > 0.85 && limited < 1.0);
        let limited_neg = soft_limit(-2.0);
        assert!(limited_neg < -0.85 && limited_neg > -1.0);
    }

    #[test]
    fn test_meter_range_and_monotonicity() {
        let mut meter = AudioMeter::default();
        meter.push_stereo_f32(&[0.0; 256]);
        assert_eq!(meter.level, 0.0);

        let quiet: Vec<f32> = vec![0.05; 256];
        meter.push_stereo_f32(&quiet);
        let l1 = meter.level;
        assert!(l1 > 0.2 && l1 < 0.8);

        let loud: Vec<f32> = vec![0.8; 256];
        meter.push_stereo_f32(&loud);
        assert!(meter.level > l1);
        assert!(meter.peak > 0.9);
    }

    #[test]
    fn test_resampler_44100_to_48000_frame_ratio() {
        let mut resampler = StereoResampler::default();
        // 1 second of 44.1 kHz stereo DC/ramp
        let in_frames = 44_100usize;
        let mut input = Vec::with_capacity(in_frames * 2);
        for i in 0..in_frames {
            let v = (i as f32 / in_frames as f32) * 0.5;
            input.push(v);
            input.push(-v);
        }
        let mut out = Vec::new();
        resampler.resample_to_48k(&input, 44_100, &mut out);
        let out_frames = out.len() / 2;
        // Should be very close to 48,000 frames
        assert!((out_frames as i64 - 48_000).abs() <= 2);
    }

    #[test]
    fn test_mixer_both_streams_aligned_and_flushed() {
        let mut mixer = StereoAudioMixer::default();
        mixer.reset(true, true);
        mixer.sys_gain = 1.0;
        mixer.mic_gain = 1.0;

        let sys_chunk = vec![0.25f32; 960 * 2]; // 20ms @ 48kHz
        let mic_chunk = vec![0.35f32; 960 * 2]; // 20ms @ 48kHz
        let mut out = Vec::new();

        // Push system first -> waits for mic (within 100ms lead window)
        assert!(mixer.push_and_mix(false, 0, &sys_chunk, &mut out).is_none());
        assert!(out.is_empty());

        // Push mic at same PTS -> emits all 960 mixed frames!
        let pts = mixer.push_and_mix(true, 0, &mic_chunk, &mut out).unwrap();
        assert_eq!(pts, 0);
        assert_eq!(out.len(), 960 * 2);
        assert!((out[0] - 0.60).abs() < 1e-4);
    }

    #[test]
    fn test_mixer_does_not_stall_when_system_audio_silent() {
        let mut mixer = StereoAudioMixer::default();
        mixer.reset(true, true);
        let mic_chunk = vec![0.3f32; 2400 * 2]; // 50ms chunks
        let mut out = Vec::new();
        let mut total_emitted = 0usize;

        // Feed 250ms of mic only (system audio produces no callbacks)
        for i in 0..5 {
            let pts_us = i * 50_000;
            if mixer.push_and_mix(true, pts_us, &mic_chunk, &mut out).is_some() {
                total_emitted += out.len() / 2;
            }
        }
        // Should have started emitting after MAX_LEAD_SAMPLES (100ms)
        assert!(total_emitted >= 4800);

        // Flush remaining 100ms on stop
        assert!(mixer.flush(&mut out).is_some());
        total_emitted += out.len() / 2;
        assert_eq!(total_emitted, 12_000);
    }

    #[test]
    fn test_audio_engine_separate_mode_normalizes_without_mixing() {
        let mut engine = AudioEngine::default();
        engine.prepare_for_recording(true, true);

        let mic_44k = vec![0.4f32; 441 * 2]; // 10ms @ 44.1 kHz
        let (norm, mixed, _) = engine.process_chunk(true, &mic_44k, 44_100, 0, true, false);
        let norm_frames = norm.len() / 2;
        assert!((norm_frames as i64 - 480).abs() <= 2);
        assert!(mixed.is_empty());
        assert!(engine.mic_meter.level > 0.5);
    }

    #[test]
    fn test_mixer_chunked_flush_and_reanchor_after_pause() {
        let mut mixer = StereoAudioMixer::default();
        mixer.reset(true, true);
        mixer.sys_gain = 1.0;
        mixer.mic_gain = 1.0;

        let sys_chunk = vec![0.2f32; 1000 * 2];
        let mut out = Vec::new();
        assert!(mixer.push_and_mix(false, 0, &sys_chunk, &mut out).is_none());

        // Flush in two bounded chunks of 600 frames
        let pts1 = mixer.flush_chunk(600, &mut out).unwrap();
        assert_eq!(pts1, 0);
        assert_eq!(out.len(), 600 * 2);

        let pts2 = mixer.flush_chunk(600, &mut out).unwrap();
        assert_eq!(pts2, StereoAudioMixer::sample_to_us(600));
        assert_eq!(out.len(), 400 * 2);

        // Fully drained -> next flush returns None and timeline is reset
        assert!(mixer.flush_chunk(600, &mut out).is_none());

        // Post-resume audio at adjusted PTS re-anchors cleanly without huge silence fill
        let resumed_sys = vec![0.3f32; 480 * 2];
        let resumed_mic = vec![0.2f32; 480 * 2];
        assert!(mixer
            .push_and_mix(false, 5_000_000, &resumed_sys, &mut out)
            .is_none());
        let resumed_pts = mixer
            .push_and_mix(true, 5_000_000, &resumed_mic, &mut out)
            .unwrap();
        assert_eq!(resumed_pts, 5_000_000);
        assert_eq!(out.len(), 480 * 2);
        assert!((out[0] - 0.5).abs() < 1e-4);
    }
}
