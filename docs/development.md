<div class="vs-eyebrow">Internals</div>

# Build, Troubleshooting & Contributing

Testing commands, automated GitHub Actions workflows, common troubleshooting steps, and how to add cross-platform features.

## Testing & Linting

Run the unit test suite (resampler, timestamp-aligned mixer, pause flushing, soft limiter, recording clock, config, and transcript formatter) and strict Clippy checks:

```bash title="Terminal"
cargo test --verbose
cargo clippy --all-targets -- -D warnings
```

## GitHub Actions CI & Release Workflows

| Workflow | Trigger | Actions |
| --- | --- | --- |
| `.github/workflows/ci.yml` | Push / PR to `main` | Runs `cargo test`, `cargo clippy --all-targets -- -D warnings`, and `cargo build --release` on `macos-15` and `windows-latest`. |
| `.github/workflows/release.yml` | Git tags matching `v*` | Packages macOS `.dmg` and Windows portable `.zip` + standalone `.exe`, merges `SHA256SUMS.txt`, and publishes a cross-platform GitHub Release. |
| `.github/workflows/pages.yml` | Push to `main` (`docs/**`, `mkdocs.yml`) | Builds documentation with `mkdocs build --strict` and deploys to GitHub Pages. |

## Troubleshooting

### macOS displays an unverified developer prompt

Right-click **VoxScreen.app -> Open** once, or run:

```bash title="Terminal"
xattr -dr com.apple.quarantine /Applications/VoxScreen.app
```

### macOS capture fails immediately after granting Screen Recording permission

Quit and relaunch VoxScreen once after enabling or updating **Screen & System Audio Recording** in System Settings so macOS applies the updated TCC entry.

### Windows reports "No offline Windows Speech language pack installed"

Open *Windows Settings -> Time & language -> Speech* (also linked under **Windows Settings -> Speech Settings...** in the tray menu) and install an offline speech language pack.

### Bluetooth headset audio and system audio have mismatched sample rates

Hands-free Bluetooth profiles frequently switch to 16 kHz or 44.1 kHz while system audio runs at 48 kHz. VoxScreen's Rust `StereoResampler` normalizes all incoming streams to 48 kHz stereo before mixing.

### Microphone privacy indicator when idle

The idle microphone monitor runs strictly while the Settings window is open and idle. Closing or hiding the Settings window shuts down the microphone input immediately.

## Contributing

To add a new persisted setting or cross-platform feature:

1. Add the field to `AppConfig` in `src/config.rs` with `#[serde(default)]` for backwards compatibility.
2. Mirror it in `VsStartConfig` and/or `VsUiSnapshot` in both `native/voxscreen_bridge.h` and `src/bridge.rs`.
3. Add the controller action in `src/controller.rs` and wire UI controls in both `native/app_ui.m` (macOS) and `native/win/app_ui_win.cpp` (Windows).
4. Add unit tests in `src/` and verify with `cargo test` and `cargo clippy --all-targets -- -D warnings`.

Open issues and contribution guidelines are tracked on [GitHub Issues](https://github.com/WarrenMartin/VoxScreen/issues).
