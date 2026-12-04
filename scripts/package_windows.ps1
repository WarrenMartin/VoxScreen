$ErrorActionPreference = "Stop"

$ProjectDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$CargoToml = Get-Content (Join-Path $ProjectDir "Cargo.toml") -Raw
$Version = "1.0.0"
if ($CargoToml -match 'version\s*=\s*"([^"]+)"') {
    $Version = $Matches[1]
}

$Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
$DistDir = Join-Path $ProjectDir "dist"
$StageName = "VoxScreen-$Version-windows-$Arch"
$StageDir = Join-Path $DistDir $StageName
$ZipPath = Join-Path $DistDir "$StageName.zip"
$ExeOutPath = Join-Path $DistDir "$StageName.exe"

Push-Location $ProjectDir
try {
    Write-Host "==> Building VoxScreen v$Version (Windows $Arch) release binary..."
    cargo build --release

    $BinPath = Join-Path $ProjectDir "target\release\VoxScreen.exe"
    if (-not (Test-Path $BinPath)) {
        throw "Release binary not found at $BinPath"
    }

    if (Test-Path $StageDir) { Remove-Item -Recurse -Force $StageDir }
    if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
    if (Test-Path $ExeOutPath) { Remove-Item -Force $ExeOutPath }
    New-Item -ItemType Directory -Force -Path $StageDir | Out-Null

    Copy-Item $BinPath (Join-Path $StageDir "VoxScreen.exe")
    Copy-Item $BinPath $ExeOutPath
    Copy-Item (Join-Path $ProjectDir "README.md") (Join-Path $StageDir "README.md")
    Copy-Item (Join-Path $ProjectDir "LICENSE") (Join-Path $StageDir "LICENSE")

    Write-Host "==> Creating portable archive $ZipPath..."
    Compress-Archive -Path "$StageDir\*" -DestinationPath $ZipPath -CompressionLevel Optimal
    Remove-Item -Recurse -Force $StageDir

    $ShaFile = Join-Path $DistDir "SHA256SUMS-windows.txt"
    $ZipHash = (Get-FileHash -Algorithm SHA256 $ZipPath).Hash.ToLower()
    $ExeHash = (Get-FileHash -Algorithm SHA256 $ExeOutPath).Hash.ToLower()
    @(
        "$ZipHash  $(Split-Path -Leaf $ZipPath)"
        "$ExeHash  $(Split-Path -Leaf $ExeOutPath)"
    ) | Set-Content -Encoding UTF8 $ShaFile

    Write-Host ""
    Write-Host "Windows build & packaging complete!"
    Write-Host "  Portable ZIP : $ZipPath"
    Write-Host "  Standalone   : $ExeOutPath"
    Write-Host "  Checksums    : $ShaFile"
}
finally {
    Pop-Location
}
