<#
.SYNOPSIS
    One-command Karto Windows 11 x64 Release installer builder (NSIS .exe + WiX .msi).
.DESCRIPTION
    Builds NSIS and MSI installers without signing by default. Optional local
    signing uses the Tauri v2 bundle.windows.signCommand adapter.

    Examples:
      # 1. Signed with a Windows cert store / USB HSM certificate thumbprint
      powershell -ExecutionPolicy Bypass -File tools\package_windows_release.ps1 `
        -Version 0.8.0 -Thumbprint "0123456789ABCDEF..."

      # 2. Signed with a local .pfx certificate (reads password from KARTO_WIN_SIGN_PFX_PASSWORD or prompts)
      powershell -ExecutionPolicy Bypass -File tools\package_windows_release.ps1 `
        -Version 0.8.0 -PfxPath "C:\certs\karto.pfx"

      # 3. Signed with a custom CLI (e.g. Azure Trusted Signing / cloud HSM)
      powershell -ExecutionPolicy Bypass -File tools\package_windows_release.ps1 `
        -Version 0.8.0 -SignCommand 'trusted-signing-cli ... %1'

      # 4. Unsigned local release smoke test
      powershell -ExecutionPolicy Bypass -File tools\package_windows_release.ps1 `
        -Version 0.8.0 -Unsigned
.LICENSE
    SPDX-License-Identifier: MIT
    Copyright (c) 2026 Karto Contributors
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,

    [string]$PfxPath = "",
    [string]$Thumbprint = "",
    [switch]$MachineStore,
    [string]$SignCommand = "",
    [string]$TimestampUrl = "http://timestamp.digicert.com",
    [switch]$Unsigned,
    [switch]$SkipGates,
    [switch]$SkipVerify,
    [string]$OutDir = ""
)

$ErrorActionPreference = "Stop"

$arch = $env:PROCESSOR_ARCHITECTURE
$archW6432 = $env:PROCESSOR_ARCHITEW6432
if ($arch -eq "ARM64" -or $archW6432 -eq "ARM64") {
    Write-Error "Detected Windows on Arm ($arch / $archW6432). Per Karto Decision D-008, only Windows 11 x64 (AMD64) is supported."
    exit 2
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    if (-not $SkipGates) {
        Write-Host "`n[1/3] Running repository hygiene & token parity gate..." -ForegroundColor Yellow
        python -B tools\ci_check.py
        if ($LASTEXITCODE -ne 0) { throw "tools\ci_check.py failed." }

        Write-Host "`n[2/3] Running Rust cross-platform core tests..." -ForegroundColor Yellow
        cargo test --manifest-path windows\Cargo.toml -p karto-core -p karto-core-cli
        if ($LASTEXITCODE -ne 0) { throw "cargo test failed." }
    }

    Write-Host "`n[3/3] Building & packaging Karto Windows 11 x64 release installers..." -ForegroundColor Yellow
    $pyArgs = @("-B", "tools\package_windows_app.py", "build", "--version", $Version, "--timestamp-url", $TimestampUrl)
    if ($OutDir) { $pyArgs += @("--out-dir", $OutDir) }
    if ($PfxPath) { $pyArgs += @("--pfx", $PfxPath) }
    if ($Thumbprint) { $pyArgs += @("--thumbprint", $Thumbprint) }
    if ($MachineStore) { $pyArgs += "--machine-store" }
    if ($SignCommand) { $pyArgs += @("--sign-command", $SignCommand) }
    if ($Unsigned) { $pyArgs += "--unsigned" }
    if ($SkipVerify) { $pyArgs += "--skip-verify" }

    python @pyArgs
    if ($LASTEXITCODE -ne 0) { throw "package_windows_app.py build failed (exit $LASTEXITCODE)." }

    Write-Host "`n=== KARTO WINDOWS 11 X64 RELEASE BUILD COMPLETE ===" -ForegroundColor Green
} finally {
    Pop-Location
}
