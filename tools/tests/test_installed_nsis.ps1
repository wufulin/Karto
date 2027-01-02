# Exercise the actual Tauri-rendered installer only on a disposable GitHub Windows VM.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:KARTO_RUNNER -ne 'github-hosted' -or !$IsWindows) {
    throw 'Requires a disposable GitHub-hosted Windows runner.'
}
$programs = "$env:LOCALAPPDATA\Programs\Karto"
$registration = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Karto'
$setup = @(Get-ChildItem "$PSScriptRoot/../../windows/target/debug/bundle/nsis" -Filter '*.exe')
if ($setup.Count -ne 1 -or (Test-Path $registration) -or (Test-Path $programs)) {
    throw 'Expected a single new installer and a clean profile.'
}
$env:KARTO_DATA_DIR = Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($env:KARTO_DATA_DIR) | Out-Null
$sample = Join-Path $env:KARTO_DATA_DIR 'save.dat'
[IO.File]::WriteAllText($sample, 'sample')

function Run-Installer($exe) {
    # Deliberately pass pwsh's module path to the NSIS Windows PowerShell child.
    $process = Start-Process -FilePath $exe -ArgumentList '/S' -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Installer returned $($process.ExitCode)" }
    if ([IO.File]::ReadAllText($sample) -ne 'sample') { throw 'User data changed' }
}
function Install-Default {
    Run-Installer $setup[0].FullName
    $dir = Get-ItemPropertyValue $registration -Name InstallLocation
    if ((Split-Path $dir -Parent) -ne $programs -or !(Test-Path "$dir\karto-win.exe")) {
        throw "Unexpected default install path: $dir"
    }
    return $dir
}

$first = Install-Default
$second = Install-Default
if ($first -eq $second -or (Test-Path $first)) { throw 'Superseded installation remains' }
[IO.File]::WriteAllText("$second\unknown.dat", 'unknown')
[IO.File]::WriteAllText("$second\NOTICE", 'modified')
$third = Install-Default
if ((Test-Path "$second\karto-win.exe") -or [IO.File]::ReadAllText("$second\unknown.dat") -ne 'unknown' -or
    [IO.File]::ReadAllText("$second\NOTICE") -ne 'modified') {
    throw 'Selective cleanup failed'
}
# A locked old file cannot turn a committed upgrade into an installation failure.
$lock = [IO.File]::Open("$third\NOTICE", 'Open', 'Read', 'None')
try {
    $fourth = Install-Default
    if ($fourth -eq $third -or !(Get-ItemPropertyValue $registration -Name KartoRetired)) {
        throw 'Expected new registration and pending cleanup'
    }
} finally { $lock.Dispose() }
Run-Installer "$fourth\uninstall.exe"
if ((Test-Path $registration) -or (Test-Path $third) -or (Test-Path $fourth)) { throw 'Uninstall failed' }
