use chrono::Local;
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;

/// Optional environment variable to store VoxScreen config and recordings in a custom root folder
/// (for example, on an external SSD).
pub const DATA_DIR_ENV: &str = "VOXSCREEN_DATA_DIR";

fn custom_data_root() -> Option<PathBuf> {
    std::env::var(DATA_DIR_ENV)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum AudioMode {
    Mixed = 0,
    SeparateTracks = 1,
}

impl AudioMode {
    pub fn from_u32(val: u32) -> Self {
        match val {
            1 => AudioMode::SeparateTracks,
            _ => AudioMode::Mixed,
        }
    }

    pub fn as_u32(self) -> u32 {
        self as u32
    }

    pub fn file_extension(self) -> &'static str {
        match self {
            AudioMode::Mixed => "mp4",
            #[cfg(target_os = "macos")]
            AudioMode::SeparateTracks => "mov",
            #[cfg(not(target_os = "macos"))]
            AudioMode::SeparateTracks => "mp4",
        }
    }
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AppConfig {
    pub capture_system_audio: bool,
    pub capture_microphone: bool,
    pub audio_mode: AudioMode,
    pub fps: u32,
    pub selected_mic_id: String,
    pub output_dir: String,
    #[serde(default)]
    pub auto_transcribe: bool,
    #[serde(default = "default_true")]
    pub global_hotkeys: bool,
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            capture_system_audio: true,
            capture_microphone: true,
            audio_mode: AudioMode::Mixed,
            fps: 60,
            selected_mic_id: String::new(),
            output_dir: default_output_dir().to_string_lossy().to_string(),
            auto_transcribe: false,
            global_hotkeys: true,
        }
    }
}

pub fn default_output_dir() -> PathBuf {
    if let Some(root) = custom_data_root() {
        return root.join("Recordings");
    }

    #[cfg(target_os = "windows")]
    {
        if let Ok(profile) = std::env::var("USERPROFILE") {
            return PathBuf::from(profile).join("Videos").join("VoxScreen");
        }
        std::env::temp_dir().join("VoxScreen")
    }

    #[cfg(not(target_os = "windows"))]
    {
        if let Ok(home) = std::env::var("HOME") {
            PathBuf::from(home).join("Movies").join("VoxScreen")
        } else {
            PathBuf::from("/tmp/VoxScreen")
        }
    }
}

pub fn config_file_path() -> PathBuf {
    if let Some(root) = custom_data_root() {
        return root.join("config").join("settings.json");
    }

    #[cfg(target_os = "windows")]
    {
        if let Ok(appdata) = std::env::var("APPDATA") {
            return PathBuf::from(appdata).join("VoxScreen").join("settings.json");
        }
        std::env::temp_dir()
            .join("VoxScreen")
            .join("settings.json")
    }

    #[cfg(not(target_os = "windows"))]
    {
        if let Ok(home) = std::env::var("HOME") {
            PathBuf::from(home)
                .join("Library")
                .join("Application Support")
                .join("VoxScreen")
                .join("settings.json")
        } else {
            PathBuf::from("/tmp/VoxScreen/settings.json")
        }
    }
}

impl AppConfig {
    pub fn load() -> Self {
        let path = config_file_path();
        if let Ok(content) = fs::read_to_string(&path) {
            if let Ok(mut cfg) = serde_json::from_str::<AppConfig>(&content) {
                if cfg.fps != 30 && cfg.fps != 60 {
                    cfg.fps = 60;
                }
                if cfg.output_dir.trim().is_empty() {
                    cfg.output_dir = default_output_dir().to_string_lossy().to_string();
                }
                return cfg;
            }
        }
        let cfg = Self::default();
        let _ = cfg.save();
        cfg
    }

    pub fn save(&self) -> std::io::Result<()> {
        let path = config_file_path();
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        let json = serde_json::to_string_pretty(self).map_err(std::io::Error::other)?;
        fs::write(path, json)
    }

    pub fn ensure_output_dir(&self) -> std::io::Result<PathBuf> {
        let dir = PathBuf::from(&self.output_dir);
        fs::create_dir_all(&dir)?;
        Ok(dir)
    }

    pub fn generate_recording_path(&self) -> std::io::Result<PathBuf> {
        let dir = self.ensure_output_dir()?;
        let timestamp = Local::now().format("%Y-%m-%d_%H-%M-%S");
        let ext = self.audio_mode.file_extension();
        let mut candidate = dir.join(format!("VoxScreen_{timestamp}.{ext}"));
        let mut suffix = 1u32;
        while candidate.exists() {
            candidate = dir.join(format!("VoxScreen_{timestamp}_{suffix}.{ext}"));
            suffix += 1;
        }
        Ok(candidate)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_audio_mode_extensions() {
        assert_eq!(AudioMode::Mixed.file_extension(), "mp4");
        #[cfg(target_os = "macos")]
        assert_eq!(AudioMode::SeparateTracks.file_extension(), "mov");
        #[cfg(not(target_os = "macos"))]
        assert_eq!(AudioMode::SeparateTracks.file_extension(), "mp4");
        assert_eq!(AudioMode::from_u32(0), AudioMode::Mixed);
        assert_eq!(AudioMode::from_u32(1), AudioMode::SeparateTracks);
    }

    #[test]
    fn test_global_hotkeys_default_on_and_explicit_opt_out() {
        let mut old_settings = serde_json::to_value(AppConfig::default()).unwrap();
        old_settings
            .as_object_mut()
            .unwrap()
            .remove("global_hotkeys");
        let decoded: AppConfig = serde_json::from_value(old_settings).unwrap();
        assert!(decoded.global_hotkeys);

        let mut disabled = serde_json::to_value(AppConfig::default()).unwrap();
        disabled["global_hotkeys"] = serde_json::json!(false);
        let decoded: AppConfig = serde_json::from_value(disabled).unwrap();
        assert!(!decoded.global_hotkeys);
    }

    #[test]
    fn test_generate_recording_path_creates_unique_names() {
        let tmp = std::env::temp_dir().join("voxscreen_test_config");
        let _ = fs::remove_dir_all(&tmp);
        let cfg = AppConfig {
            output_dir: tmp.to_string_lossy().to_string(),
            audio_mode: AudioMode::SeparateTracks,
            ..Default::default()
        };
        let p1 = cfg.generate_recording_path().unwrap();
        let expected_ext = AudioMode::SeparateTracks.file_extension();
        assert_eq!(p1.extension().and_then(|s| s.to_str()), Some(expected_ext));
        fs::write(&p1, b"test").unwrap();
        let p2 = cfg.generate_recording_path().unwrap();
        assert_ne!(p1, p2);
        let _ = fs::remove_dir_all(&tmp);
    }
}
