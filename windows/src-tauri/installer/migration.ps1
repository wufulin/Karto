# MIT. Runs as current user in 64-bit Windows PowerShell. No old uninstaller is executed.
param([ValidateSet('Plan','Install','Remove','Identify','Test')]$Mode,
      [string]$Destination, [string]$Version, [string]$Publisher)
$ErrorActionPreference = 'Stop'

function Safe-Path([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path -match '(^|\\)[^\\]*[. ](\\|$)|~|:.*:') {
        throw 'Choose a local, absolute folder without aliases.'
    }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -le 2) { throw 'Choose a separate folder.' }
    for ($p = $full; $p; $p = Split-Path $p -Parent) {
        try { $item = Get-Item -LiteralPath $p -Force }
        catch [System.Management.Automation.ItemNotFoundException] { continue }
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Choose a folder without junctions or symbolic links.'
        }
    }
    return $full
}

function Overlaps($a, $b) {
    return ($a + '\').StartsWith(($b + '\'), [StringComparison]::OrdinalIgnoreCase) -or
           ($b + '\').StartsWith(($a + '\'), [StringComparison]::OrdinalIgnoreCase)
}

function Choose-Root($requested, $standard, $old, $protected) {
    if ($requested -eq $standard -and $old) {
        $requested = $old
        foreach ($data in $protected) {
            if (Overlaps $old $data) { $requested = $standard }
        }
    }
    foreach ($data in $protected) {
        if (Overlaps $requested $data) { throw 'Choose a folder separate from your Karto data.' }
    }
    return $requested
}

function Registered-App {
    $apps = @(foreach ($base in @('HKCU:\Software','HKLM:\Software','HKLM:\Software\WOW6432Node')) {
        $key = "$base\Microsoft\Windows\CurrentVersion\Uninstall"
        if (Test-Path $key) {
            Get-ChildItem $key | Where-Object { $_.GetValue('DisplayName') -eq 'Karto' -or $_.PSChildName -eq 'Karto' }
        }
    })
    if ($apps.Count -gt 1) { throw 'Multiple installations found. Repair the matching installation first.' }
    if (!$apps.Count) { return }
    $app = $apps[0]
    $dir = Safe-Path (([string]$app.GetValue('InstallLocation')).Trim('"'))
    $exe = "$dir\karto-win.exe"
    if (!(Test-Path -LiteralPath $exe -PathType Leaf) -or $app.GetValue('DisplayName') -ne 'Karto') {
        throw 'Repair the current installation first.'
    }
    Safe-Path $exe | Out-Null
    if ($app.GetValue('WindowsInstaller') -eq 1 -and $app.PSChildName -match '^\{[0-9a-f-]{36}\}$') {
        $msi = New-Object -ComObject WindowsInstaller.Installer
        if ($msi.ProductState($app.PSChildName) -ne 5 -or $msi.ProductInfo($app.PSChildName,'ProductName') -ne 'Karto') {
            throw 'Repair the MSI registration.'
        }
        return @{ kind = 'msi'; dir = $dir }
    }
    if ($app.Name -ne $reg.Name -or $app.GetValue('MainBinaryName') -ne 'karto-win.exe' -or
        $app.GetValue('Publisher') -ne $Publisher -or
        ([string]$app.GetValue('UninstallString')).Trim('"') -ne "$dir\uninstall.exe" -or
        !(Test-Path -LiteralPath "$dir\uninstall.exe" -PathType Leaf)) {
        throw 'Unknown installation. Repair the matching installer first.'
    }
    $root = $app.GetValue('KartoRoot', $dir)
    return @{ kind = 'nsis'; dir = $dir; root = (Safe-Path $root) }
}

function Restore-Entry($journal) {
    foreach ($field in $journal.values.PSObject.Properties) {
        if ($null -eq $field.Value) { $reg.DeleteValue($field.Name, $false) }
        else { $reg.SetValue($field.Name, $field.Value) }
    }
    foreach ($link in $journal.links) {
        if ($link.before) { [IO.File]::WriteAllBytes($link.path,[Convert]::FromBase64String($link.before)) }
        elseif (Test-Path -LiteralPath $link.path) { Remove-Item -LiteralPath $link.path }
    }
    $reg.DeleteValue('KartoMigration')
    $reg.Flush()
}

function Install-Entry($root, $old) {
    # Never overwrite an existing file. Old installs remain runnable until the switch commits.
    $dir = Join-Path $root ('app-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    Safe-Path $dir | Out-Null
    $hashes = @{}
    foreach ($name in $files) {
        $hashes[$name] = (Get-FileHash -LiteralPath "$PSScriptRoot\$name").Hash
        [IO.File]::Copy("$PSScriptRoot\$name","$dir\$name")
        if ((Get-FileHash -LiteralPath "$dir\$name").Hash -ne $hashes[$name]) { throw 'Copy failed. Retry setup.' }
    }
    $exe = "$dir\karto-win.exe"
    $probe = Start-Process -FilePath $exe -ArgumentList '--karto-install-check' -PassThru
    if (!$probe.WaitForExit(15000) -or $probe.ExitCode -ne 0) { throw 'Check WebView2 and retry setup.' }
    Switch-Entry $root $dir $old $hashes
}

function Switch-Entry($root, $dir, $old, $hashes) {
    $exe = "$dir\karto-win.exe"
    $new = @{DisplayName='Karto'; MainBinaryName='karto-win.exe'; DisplayIcon=$exe;
             DisplayVersion=$Version; Publisher=$Publisher; InstallLocation=$dir; KartoRoot=$root;
             UninstallString=('"'+$dir+'\uninstall.exe"'); KartoFiles=($hashes | ConvertTo-Json -Compress)}
    $prior = @{}
    foreach ($key in $new.Keys) { $prior[$key] = if ($reg) { $reg.GetValue($key) } else { $null } }
    $links = @(foreach ($path in $shortcuts) {
        $before = $null
        if (Test-Path -LiteralPath $path) {
            if (!$old -or $shell.CreateShortcut($path).TargetPath -ne "$($old.dir)\karto-win.exe") { continue }
            $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        }
        @{path=$path; before=$before}
    })
    $record = @{phase='switching'; values=$prior; links=$links} | ConvertTo-Json -Depth 5 -Compress
    if (!$reg) { $reg = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($subkey) }
    $reg.SetValue('KartoMigration',$record)
    $reg.Flush()
    try {
        foreach ($key in $new.Keys) { $reg.SetValue($key,$new[$key]) }
        foreach ($link in $links) {
            $shortcut = $shell.CreateShortcut($link.path)
            $shortcut.TargetPath = $exe
            $shortcut.WorkingDirectory = $dir
            $shortcut.Arguments = ''
            $shortcut.IconLocation = "$exe,0"
            $shortcut.Save()
        }
        $reg.Flush()
    } catch {
        Restore-Entry ($record | ConvertFrom-Json)
        throw
    }
    $reg.DeleteValue('KartoMigration')
    $reg.Flush()
}

if ($Mode -eq 'Test') { return }
$guard = New-Object Threading.Mutex($false, 'Local\app.karto.win.setup')
try {
    try { $held = $guard.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (!$held) { throw 'Setup already running.' }
    $build = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber
    if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or [int]$build -lt 22000) {
        throw 'Requires Windows 11 x64.'
    }
    $files = @('karto-win.exe','uninstall.exe','LICENSE','NOTICE','THIRD_PARTY_LICENSES.md')
    $default = Safe-Path "$env:LOCALAPPDATA\Programs\Karto"
    $dataRoots = @((Safe-Path "$env:LOCALAPPDATA\Karto"))
    if ($env:KARTO_DATA_DIR) { $dataRoots += Safe-Path $env:KARTO_DATA_DIR }
    $target = Safe-Path $Destination
    $subkey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\Karto'
    $reg = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subkey, ($Mode -ne 'Identify'))
    $shortcuts = @((Safe-Path "$([Environment]::GetFolderPath('Programs'))\Karto.lnk"),
                   (Safe-Path "$([Environment]::GetFolderPath('DesktopDirectory'))\Karto.lnk"))
    if ($reg -and $reg.GetValue('KartoMigration')) {
        if ($Mode -ne 'Plan') { throw 'Restart setup to recover.' }
        $journal = $reg.GetValue('KartoMigration') | ConvertFrom-Json
        if ($journal.phase -ne 'switching' -or @($journal.links | Where-Object { $_.path -notin $shortcuts }).Count) {
            throw 'Repair the setup journal.'
        }
        Restore-Entry $journal
        if (!$reg.ValueCount) { $reg.Close(); [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($subkey); $reg = $null }
    }
    if ($reg -and !$reg.ValueCount -and $Mode -eq 'Plan') {
        $reg.Close()
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($subkey)
        $reg = $null
    }
    $old = Registered-App
    if ($Mode -eq 'Identify') {
        if (!$old -or $old.dir -ne $target) { throw 'Unknown installation.' }
        Choose-Root $target $default $null $dataRoots | Out-Null
        [Console]::Write($old.kind)
        exit 0
    }
    if ($old.kind -eq 'msi') { throw 'Use the MSI installer for this installation.' }
    if (Get-Process -Name karto-win -ErrorAction SilentlyContinue) { throw 'Finish exports and quit Karto before setup.' }
    if ($Mode -eq 'Plan') {
        $choice = Choose-Root $target $default $old.root $dataRoots
        [IO.File]::WriteAllText("$PSScriptRoot\plan.ini","[Setup]`r`nRoot=$choice",[Text.Encoding]::Unicode)
        exit 0
    }
    Choose-Root $target $default $null $dataRoots | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    if ($Mode -eq 'Remove') {
        if (!$old -or $old.dir -ne $target -or !$reg.GetValue('KartoFiles')) { throw 'Use the registered uninstaller.' }
        $hashes = $reg.GetValue('KartoFiles') | ConvertFrom-Json
        foreach ($path in $shortcuts) {
            if ((Test-Path -LiteralPath $path) -and $shell.CreateShortcut($path).TargetPath -eq "$target\karto-win.exe") {
                Remove-Item -LiteralPath $path
            }
        }
        foreach ($name in $files) {
            $file = Safe-Path "$target\$name"
            if ((Test-Path -LiteralPath $file) -and (Get-FileHash -LiteralPath $file).Hash -eq $hashes.$name) {
                Remove-Item -LiteralPath $file
            }
        }
        $reg.Close()
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($subkey)
    } else {
        Install-Entry $target $old
    }
} catch {
    [Console]::Write($_.Exception.Message)
    exit 1
} finally {
    if ($held) { $guard.ReleaseMutex() }
    $guard.Dispose()
}
