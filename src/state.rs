use std::time::{Duration, Instant};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecordingStatus {
    Idle = 0,
    Preparing = 1,
    Recording = 2,
    Paused = 3,
    Finalizing = 4,
    Error = 5,
}

impl RecordingStatus {
    pub fn as_u32(self) -> u32 {
        self as u32
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SourceKind {
    Display = 0,
    Window = 1,
}

impl SourceKind {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => SourceKind::Window,
            _ => SourceKind::Display,
        }
    }

    pub fn as_u32(self) -> u32 {
        self as u32
    }
}

#[allow(dead_code)]
#[derive(Debug, Clone)]
pub struct CaptureSource {
    pub kind: SourceKind,
    pub source_id: u32,
    pub width: u32,
    pub height: u32,
    pub title: String,
    pub subtitle: String,
}

#[allow(dead_code)]
#[derive(Debug, Clone)]
pub struct MicDevice {
    pub device_id: String,
    pub name: String,
}

/// Tracks active recording duration while excluding paused intervals.
#[derive(Debug, Default)]
pub struct RecordingClock {
    accumulated: Duration,
    running_since: Option<Instant>,
}

impl RecordingClock {
    pub fn start(&mut self) {
        self.accumulated = Duration::ZERO;
        self.running_since = Some(Instant::now());
    }

    pub fn pause(&mut self) {
        if let Some(since) = self.running_since.take() {
            self.accumulated += since.elapsed();
        }
    }

    pub fn resume(&mut self) {
        if self.running_since.is_none() {
            self.running_since = Some(Instant::now());
        }
    }

    pub fn stop(&mut self) {
        self.pause();
    }

    pub fn reset(&mut self) {
        self.accumulated = Duration::ZERO;
        self.running_since = None;
    }

    pub fn elapsed_ms(&self) -> u64 {
        let current = self
            .running_since
            .map(|since| since.elapsed())
            .unwrap_or(Duration::ZERO);
        (self.accumulated + current).as_millis() as u64
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::thread;

    #[test]
    fn test_recording_clock_excludes_pause() {
        let mut clock = RecordingClock::default();
        assert_eq!(clock.elapsed_ms(), 0);
        clock.start();
        thread::sleep(Duration::from_millis(30));
        clock.pause();
        let paused_at = clock.elapsed_ms();
        assert!(paused_at >= 20);
        thread::sleep(Duration::from_millis(40));
        // Should not advance while paused
        assert_eq!(clock.elapsed_ms(), paused_at);
        clock.resume();
        thread::sleep(Duration::from_millis(30));
        assert!(clock.elapsed_ms() >= paused_at + 20);
        clock.reset();
        assert_eq!(clock.elapsed_ms(), 0);
    }
}
