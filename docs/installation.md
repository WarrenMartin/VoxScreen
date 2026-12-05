<div class="vs-eyebrow">Getting Started</div>

# Installation

Install VoxScreen from prebuilt GitHub Releases or compile directly from source on macOS or Windows.

=== "macOS"

    ### Prebuilt Disk Image (.dmg)

    1. Download `VoxScreen-1.1.0-arm64.dmg` from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).
    2. Verify the SHA-256 checksum (optional):

        ```bash title="Terminal"
        shasum -a 256 -c SHA256SUMS.txt
        ```

    3. Open the `.dmg`, drag **VoxScreen.app** into **Applications**, and launch it.

    !!! note "Gatekeeper First-Launch Note"
        Release builds are ad-hoc signed. If macOS blocks the first launch, right-click **VoxScreen.app** and select **Open**, or remove the quarantine attribute once:

        ```bash title="Terminal"
        xattr -dr com.apple.quarantine /Applications/VoxScreen.app
        ```

    ### Build from Source

    **Requirements:** macOS 15.0 (Sequoia) or newer, [Rust (stable)](https://rustup.rs/), and Xcode Command Line Tools (`xcode-select --install`).

    ```bash title="Terminal"
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

    ### Package `.app` and `.dmg`

    ```bash title="Terminal"
    ./scripts/package_dmg.sh
    ```

    Outputs `dist/VoxScreen.app` and `dist/VoxScreen-<version>-<arch>.dmg`.

=== "Windows"

    ### Prebuilt Portable ZIP or Standalone EXE

    1. Download `VoxScreen-1.1.0-windows-x64.zip` or `VoxScreen-1.1.0-windows-x64.exe` from [GitHub Releases](https://github.com/WarrenMartin/VoxScreen/releases/latest).
    2. Verify the SHA-256 hash (optional):

        ```powershell title="PowerShell"
        Get-FileHash .\VoxScreen-1.1.0-windows-x64.exe -Algorithm SHA256
        ```

    3. Run `VoxScreen.exe`. No installer, administrator privileges, or virtual audio drivers are required.

    !!! note "Windows SmartScreen Note"
        Unsigned open-source binaries may display a Windows Defender SmartScreen prompt on first launch. Verify the SHA-256 checksum and select **More info -> Run anyway**, or compile locally from source below.

    ### Build from Source

    **Requirements:** Windows 10/11 (x64 or ARM64), [Rust (stable MSVC toolchain)](https://rustup.rs/), and [Visual Studio Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/) with the **Desktop development with C++** workload and Windows 10/11 SDK.

    ```powershell title="PowerShell"
    git clone https://github.com/WarrenMartin/VoxScreen.git
    cd VoxScreen
    cargo run --release
    ```

    ### Package Portable `.zip` and `.exe`

    ```powershell title="PowerShell"
    .\scripts\package_windows.ps1
    ```

    Outputs `dist\VoxScreen-<version>-windows-<arch>.zip`, `dist\VoxScreen-<version>-windows-<arch>.exe`, and `dist\SHA256SUMS-windows.txt`.
