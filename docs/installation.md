# Installation

Choose your platform below to download the latest release or build directly from source.

=== "macOS 15+"

    ## Option 1 — Download Prebuilt `.dmg` (Recommended)

    1. Download the latest `VoxScreen-*.dmg` from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).
    2. Optionally verify the SHA-256 checksum:

        ```bash
        shasum -a 256 -c SHA256SUMS.txt
        ```

    3. Open the `.dmg`, drag **VoxScreen.app** into **Applications**, and launch it.

    !!! note "First-Launch Gatekeeper Note"
        Release builds are ad-hoc signed. If macOS displays an unverified developer prompt on first launch, right-click **VoxScreen.app** and select **Open**, or remove the quarantine attribute once:

        ```bash
        xattr -dr com.apple.quarantine /Applications/VoxScreen.app
        ```

    ## Option 2 — Build & Run from Source

    **Requirements:** macOS 15.0 (Sequoia) or newer, [Rust (stable)](https://rustup.rs/), and Xcode Command Line Tools (`xcode-select --install`).

    ```bash
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

    ## Option 3 — Package `.app` & `.dmg`

    ```bash
    ./scripts/package_dmg.sh
    ```

    Outputs:

    - `dist/VoxScreen.app`
    - `dist/VoxScreen-<version>-<arch>.dmg`

=== "Windows 10 / 11"

    ## Option 1 — Download Portable `.zip` or Standalone `.exe` (Recommended)

    1. Download `VoxScreen-<version>-windows-x64.zip` or standalone `VoxScreen-<version>-windows-x64.exe` from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).
    2. Optionally verify the SHA-256 hash in PowerShell:

        ```powershell
        Get-FileHash .\VoxScreen-*-windows-x64.exe -Algorithm SHA256
        ```

    3. Run `VoxScreen.exe`. No installer, administrator privileges, or virtual audio drivers are required.

    !!! note "Windows SmartScreen Note"
        Unsigned open-source executables may trigger a Windows Defender SmartScreen prompt on first launch. After verifying the SHA-256 checksum, click **More info -> Run anyway**, or build locally from source below.

    ## Option 2 — Build & Run from Source

    **Requirements:** Windows 10/11 (x64 or ARM64), [Rust (stable MSVC toolchain)](https://rustup.rs/), and [Visual Studio Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/) with the **Desktop development with C++** workload and Windows 10/11 SDK.

    ```powershell
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

    ## Option 3 — Package Portable `.zip` & `.exe`

    ```powershell
    .\scripts\package_windows.ps1
    ```

    Outputs:

    - `dist\VoxScreen-<version>-windows-<arch>.zip`
    - `dist\VoxScreen-<version>-windows-<arch>.exe`
    - `dist\SHA256SUMS-windows.txt`
