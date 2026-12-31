<#
.SYNOPSIS
    Tauri v2 bundle.windows.signCommand adapter for Karto Windows 11 x64 releases.
.DESCRIPTION
    Invoked automatically by `tauri build` / `tauri bundle` for every binary and installer
    produced during packaging (`karto-win.exe`, NSIS `uninstall.exe`, NSIS setup `.exe`,
    and WiX `.msi`).

    Signing credentials are read from the environment and kept out of Tauri JSON.
    PFX mode passes /p to SignTool. Prefer the certificate store on shared machines.
      - PFX mode:        KARTO_WIN_SIGN_PFX_PATH + KARTO_WIN_SIGN_PFX_PASSWORD
      - Cert store/HSM:  KARTO_WIN_SIGN_THUMBPRINT (optional KARTO_WIN_SIGN_STORE_MACHINE=1)
      - Optional tuning: KARTO_WIN_SIGN_TIMESTAMP_URL (default: http://timestamp.digicert.com;
                         set to "none" for offline self-signed testing)
                         KARTO_WIN_SIGNTOOL_PATH (override signtool.exe discovery)
                         KARTO_WIN_SIGN_SKIP_NSIS_PLUGINS (default: 1)
                         KARTO_WIN_SIGN_SKIP_ALREADY_SIGNED (default: 0)
                         KARTO_WIN_SIGN_SKIP_VERIFY (default: 0; set to 1 only for untrusted
                         local self-signed test certificates)
.LICENSE
    SPDX-License-Identifier: MIT
    Copyright (c) 2026 Karto Contributors
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$TargetPath
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
    throw "Signing target does not exist: $TargetPath"
}

$resolvedTarget = (Resolve-Path -LiteralPath $TargetPath).Path
$leafName = Split-Path -Leaf $resolvedTarget

# Skip third-party NSIS helper plugin DLLs bundled internally by makensis; only sign
# first-party Karto binaries, the NSIS uninstaller, and final installers.
$skipPlugins = ($env:KARTO_WIN_SIGN_SKIP_NSIS_PLUGINS -ne "0")
$nsisPluginDlls = @(
    "NSISdl.dll",
    "StartMenu.dll",
    "System.dll",
    "nsDialogs.dll",
    "nsis_tauri_utils.dll",
    "InstallOptions.dll",
    "UserInfo.dll",
    "LangDLL.dll",
    "Math.dll",
    "Banner.dll",
    "BgImage.dll",
    "Dialer.dll",
    "Splash.dll",
    "AdvSplash.dll",
    "VPatch.dll"
)
if ($skipPlugins -and ($nsisPluginDlls -contains $leafName)) {
    Write-Host "[karto-sign] Skipping third-party NSIS plugin DLL: $leafName"
    exit 0
}

function Resolve-SignTool {
    if ($env:KARTO_WIN_SIGNTOOL_PATH -and (Test-Path -LiteralPath $env:KARTO_WIN_SIGNTOOL_PATH -PathType Leaf)) {
        return $env:KARTO_WIN_SIGNTOOL_PATH
    }
    $onPath = Get-Command "signtool.exe" -ErrorAction SilentlyContinue
    if ($onPath) {
        return $onPath.Source
    }
    $candidates = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending
    if ($candidates) {
        return $candidates[0].FullName
    }
    throw "signtool.exe not found. Install the Windows 10/11 SDK via Visual Studio Build Tools or set KARTO_WIN_SIGNTOOL_PATH."
}

$signtool = Resolve-SignTool

function Invoke-SignTool {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,
        [switch]$Quiet
    )
    $prevErrorAction = $ErrorActionPreference
    try {
        # Prevent Windows PowerShell 5.1 from turning native stderr lines into terminating errors.
        $ErrorActionPreference = "Continue"
        if ($Quiet) {
            & $signtool @Arguments *> $null
        } else {
            & $signtool @Arguments
        }
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevErrorAction
    }
}

if ($env:KARTO_WIN_SIGN_SKIP_ALREADY_SIGNED -eq "1") {
    if ((Invoke-SignTool -Arguments @("verify", "/pa", $resolvedTarget) -Quiet) -eq 0) {
        Write-Host "[karto-sign] Preserving valid existing signature on $leafName"
        exit 0
    }
}

$pfxPath = $env:KARTO_WIN_SIGN_PFX_PATH
$pfxPass = $env:KARTO_WIN_SIGN_PFX_PASSWORD
$thumbprint = $env:KARTO_WIN_SIGN_THUMBPRINT
$timestampUrl = if ($env:KARTO_WIN_SIGN_TIMESTAMP_URL) {
    $env:KARTO_WIN_SIGN_TIMESTAMP_URL
} else {
    "http://timestamp.digicert.com"
}

$baseArgs = @("sign", "/fd", "SHA256", "/d", "Karto", "/du", "https://github.com/wufulin/Karto")

if ($pfxPath) {
    if (-not (Test-Path -LiteralPath $pfxPath -PathType Leaf)) {
        throw "PFX certificate file not found: $pfxPath"
    }
    $baseArgs += @("/f", (Resolve-Path -LiteralPath $pfxPath).Path)
    if ($pfxPass) {
        $baseArgs += @("/p", $pfxPass)
    } elseif ($env:KARTO_WIN_SIGN_ALLOW_EMPTY_PASSWORD -ne "1") {
        throw "KARTO_WIN_SIGN_PFX_PASSWORD is empty. Set the PFX password or KARTO_WIN_SIGN_ALLOW_EMPTY_PASSWORD=1."
    }
} elseif ($thumbprint) {
    $cleanThumbprint = ($thumbprint -replace "\s+", "")
    $baseArgs += @("/sha1", $cleanThumbprint)
    if ($env:KARTO_WIN_SIGN_STORE_MACHINE -eq "1") {
        $baseArgs += "/sm"
    }
} else {
    throw "No Windows signing credentials configured. Set KARTO_WIN_SIGN_PFX_PATH + KARTO_WIN_SIGN_PFX_PASSWORD, or KARTO_WIN_SIGN_THUMBPRINT."
}

if ($timestampUrl.ToLowerInvariant() -ne "none") {
    $baseArgs += @("/tr", $timestampUrl, "/td", "SHA256")
}

$signArgs = $baseArgs + @($resolvedTarget)

$maxAttempts = 3
$signed = $false
for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
    Write-Host "[karto-sign] Signing $leafName (attempt $attempt/$maxAttempts)..."
    $signExit = Invoke-SignTool -Arguments $signArgs
    if ($signExit -eq 0) {
        $signed = $true
        break
    }
    if ($attempt -lt $maxAttempts) {
        $delaySeconds = $attempt * 5
        Write-Warning "[karto-sign] signtool exited with $signExit; retrying in ${delaySeconds}s..."
        Start-Sleep -Seconds $delaySeconds
    }
}

if (-not $signed) {
    throw "signtool sign failed for $resolvedTarget after $maxAttempts attempts."
}

if ($env:KARTO_WIN_SIGN_SKIP_VERIFY -eq "1") {
    Write-Warning "[karto-sign] Skipping Authenticode trust verification because KARTO_WIN_SIGN_SKIP_VERIFY=1."
} else {
    $verifyExit = Invoke-SignTool -Arguments @("verify", "/pa", $resolvedTarget)
    if ($verifyExit -ne 0) {
        throw "signtool verify /pa failed for $resolvedTarget (exit $verifyExit)."
    }
}

Write-Host "[karto-sign] Signed: $leafName"
