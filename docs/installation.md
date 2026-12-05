<div class="vs-eyebrow">Getting Started</div>

# Installation

Download official prebuilt binaries from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest) or compile directly from source on macOS and Windows.

## System Requirements

| Platform | Minimum OS | Runtime Dependencies | Build Toolchain (Source Only) |
| --- | --- | --- | --- |
| **macOS** | macOS 15.0 Sequoia (`arm64`) | None (native `ScreenCaptureKit`, `AVFoundation`, `Speech`) | Rust stable + Xcode Command Line Tools |
| **Windows** | Windows 10 / 11 (`x64`) | None (native `DXGI`, `WASAPI`, `Media Foundation`, `SAPI 5`) | Rust stable (MSVC) + Visual Studio C++ Build Tools & Windows SDK |

## Prebuilt Installation & Verification

=== "macOS"

    - **Download:** Fetch `VoxScreen-1.1.0-arm64.dmg` and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).
    - **Install:** Open the `.dmg`, drag `VoxScreen.app` into `/Applications`, and launch.
    - **Verify checksum:**

    ```bash title="Terminal"
    shasum -a 256 -c SHA256SUMS.txt
    ```

    !!! note "Gatekeeper First-Launch Note"
        Release builds are ad-hoc signed. On first launch, right-click `VoxScreen.app` and select **Open**, or clear quarantine once:

        ```bash title="Terminal"
        xattr -dr com.apple.quarantine /Applications/VoxScreen.app
        ```

=== "Windows"

    - **Download:** Fetch `VoxScreen-1.1.0-windows-x64.zip` (portable bundle) or `VoxScreen-1.1.0-windows-x64.exe` (standalone executable) from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).
    - **Install:** Run `VoxScreen.exe` directly — no installer, admin elevation, or virtual audio drivers required.
    - **Verify checksum:**

    ```powershell title="PowerShell"
    Get-FileHash .\VoxScreen-1.1.0-windows-x64.exe -Algorithm SHA256
    ```

    !!! note "Windows SmartScreen Note"
        Unsigned standalone binaries may trigger Windows Defender SmartScreen on first launch. Compare the SHA-256 hash against `SHA256SUMS.txt` and choose **More info -> Run anyway**, or compile from source below.

## Build & Package from Source

=== "macOS"

    ### Compile & Run

    ```bash title="Terminal"
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

    ### Package `.app` and `.dmg`

    ```bash title="Terminal"
    ./scripts/package_dmg.sh
    ```

    - `dist/VoxScreen.app` — ad-hoc signed application bundle with procedural `AppIcon.icns`.
    - `dist/VoxScreen-<version>-<arch>.dmg` — compressed, `hdiutil`-verified disk image.

=== "Windows"

    ### Compile & Run

    ```powershell title="PowerShell"
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

    ### Package Portable `.zip` and Standalone `.exe`

    ```powershell title="PowerShell"
    .\scripts\package_windows.ps1
    ```

    - `dist\VoxScreen-<version>-windows-<arch>.zip` — portable archive with binary, `README.md`, and `LICENSE`.
    - `dist\VoxScreen-<version>-windows-<arch>.exe` — standalone GUI binary.
    - `dist\SHA256SUMS-windows.txt` — SHA-256 hashes for both artifacts.
