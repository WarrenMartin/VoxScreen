# Contributing to VoxScreen

Thank you for your interest in contributing to **VoxScreen**! We welcome bug reports, feature suggestions, documentation improvements, and pull requests.

Repository: [https://github.com/WarrenMartin/VoxScreen](https://github.com/WarrenMartin/VoxScreen)

## Getting Started

1. Fork the repository at [WarrenMartin/VoxScreen](https://github.com/WarrenMartin/VoxScreen).
2. Clone your fork locally:
   ```bash
   git clone https://github.com/<your-username>/VoxScreen.git
   cd VoxScreen
   ```
3. Ensure you are running **macOS 15.0+** with Rust (stable) and Xcode / Command Line Tools installed.
4. Build and run the test suite:
   ```bash
   cargo test
   cargo build
   ```

## Development Guidelines

- **Rust code (`src/`)**:
  - Format your code with `cargo fmt`.
  - Check for warnings with `cargo clippy --all-targets`.
  - Keep pure logic (DSP, mixing, state transitions, configuration) in Rust with unit tests.
- **Native Objective-C code (`native/`)**:
  - Keep Objective-C changes focused on Apple framework integration (`ScreenCaptureKit`, `AVFoundation`, `AppKit`).
  - Maintain clean compilation under `-Wall -Wextra` (configured in `build.rs`).
  - Update `native/voxscreen_bridge.h` and `src/bridge.rs` together whenever changing the FFI surface.
- **No personal paths or binaries**:
  - Never commit recordings (`*.mp4`, `*.mov`), packaged artifacts (`dist/`), or machine-specific paths.

## Submitting a Pull Request

1. Create a descriptive branch from `main`:
   ```bash
   git checkout -b feat/your-feature-name
   ```
2. Make focused, atomic commits with clear commit messages.
3. Verify tests and build pass:
   ```bash
   cargo fmt --check
   cargo clippy --all-targets
   cargo test
   ```
4. Open a Pull Request against `WarrenMartin/VoxScreen:main` and fill out the PR template.

## Reporting Issues

Please open an issue at [https://github.com/WarrenMartin/VoxScreen/issues](https://github.com/WarrenMartin/VoxScreen/issues) with your macOS version, architecture (Apple Silicon / Intel), audio setup, and reproduction steps.
