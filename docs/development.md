<div class="vs-eyebrow">Internals</div>

# Build, Troubleshooting & Contributing

Test suite execution, GitHub Actions CI and release pipelines, common platform troubleshooting, and guidelines for adding cross-platform features.

## Release & CI Pipeline

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'background': '#000000', 'primaryColor': '#0a0a0a', 'primaryTextColor': '#ededed', 'primaryBorderColor': '#333333', 'lineColor': '#737373', 'secondaryColor': '#111111', 'tertiaryColor': '#0a0a0a', 'edgeLabelBackground': '#000000'}}}%%
flowchart LR
    PUSH["Push / Tag v*"] --> MAC["macos-15 Runner<br/>cargo test · clippy · package_dmg.sh"]
    PUSH --> WIN["windows-latest Runner<br/>cargo test · clippy · package_windows.ps1"]
    MAC -->|"arm64 .dmg + SHA256"| REL["GitHub Release<br/>(Merged SHA256SUMS.txt)"]
    WIN -->|"x64 .zip + .exe + SHA256"| REL
```

## Testing & Linting

Run the unit test suite (resampler, timestamp-aligned mixer, pause flushing, soft limiter, recording clock, config, and transcript formatter) and strict Clippy checks:

```bash title="Terminal"
cargo test --verbose
cargo clippy --all-targets -- -D warnings
```

## GitHub Actions Workflows

| Workflow | Trigger | Actions |
| --- | --- | --- |
| `.github/workflows/ci.yml` | Push / PR to `main` | Runs `cargo test`, `cargo clippy --all-targets -- -D warnings`, and `cargo build --release` on `macos-15` and `windows-latest`. |
| `.github/workflows/release.yml` | Tags matching `v*` | Packages macOS `.dmg` and Windows portable `.zip` + standalone `.exe`, merges `SHA256SUMS.txt`, and publishes a GitHub Release. |
| `.github/workflows/pages.yml` | Push to `main` (`docs/**`, `mkdocs.yml`) | Builds documentation with `mkdocs build --strict` and deploys to GitHub Pages. |

## Troubleshooting

| Symptom | Cause & Resolution |
| --- | --- |
| **macOS unverified developer warning** | Builds are ad-hoc signed. Right-click `VoxScreen.app -> Open` once, or run `xattr -dr com.apple.quarantine /Applications/VoxScreen.app`. |
| **macOS capture fails after granting permission** | Quit and relaunch VoxScreen once so macOS applies the updated Screen & System Audio Recording TCC entry. |
| **Windows reports no offline speech language pack** | Install a local speech language pack in *Windows Settings -> Time & language -> Speech* (linked from the tray menu). |
| **Bluetooth headset sample rate mismatch** | Hands-free Bluetooth profiles often run at 16 kHz / 44.1 kHz while system audio runs at 48 kHz; `StereoResampler` normalizes all inputs to 48 kHz automatically. |
| **Idle microphone indicator** | Idle mic preview runs strictly while the Settings window is visible. Closing or hiding Settings shuts down the mic input immediately. |

## Contributing

To add a persisted setting or cross-platform feature:

1. **Config:** Add the field to `AppConfig` in `src/config.rs` with `#[serde(default)]` for backwards compatibility.
2. **FFI Contract:** Mirror the field in `VsStartConfig` and/or `VsUiSnapshot` in both `native/voxscreen_bridge.h` and `src/bridge.rs`.
3. **Controller & UI:** Add the FFI action in `src/controller.rs` and wire native controls in both `native/app_ui.m` (macOS) and `native/win/app_ui_win.cpp` (Windows).
4. **Verification:** Add unit tests in `src/` and confirm `cargo test` and `cargo clippy --all-targets -- -D warnings` pass cleanly.

Open issues and pull requests are tracked on [GitHub](https://github.com/WarrenMartin/VoxScreen/issues).
