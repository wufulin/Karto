# Isolated synthetic registry, files and interruption. Never writes system registry or shortcuts.
. (Join-Path $PSScriptRoot '../../windows/src-tauri/installer/migration.ps1') -Mode Test
class MemoryRegistry {
    [hashtable] $values = @{}
    [int] $writes
    [int] $interrupt = -1
    [string] $snapshot
    [object] GetValue([string]$name) { return $this.values[$name] }
    [void] SetValue([string]$name, [object]$value) {
        $this.values[$name] = $value
        if (++$this.writes -eq $this.interrupt) {
            $this.snapshot = $this.values | ConvertTo-Json -Depth 8
            throw 'interrupted'
        }
    }
    [void] DeleteValue([string]$name,[bool]$unused) { $this.values.Remove($name) }
    [void] DeleteValue([string]$name) { $this.values.Remove($name) }
    [void] Flush() {}
}
function Assert-Equal($actual,$expected) {
    if ($actual -ne $expected) { throw "Expected $expected, got $actual" }
}
$standard = 'C:\Local\Programs\Karto'
$data = 'C:\Local\Karto'
$custom = 'D:\Apps\Karto'
Assert-Equal (Choose-Root $standard $standard $null @($data)) $standard
Assert-Equal (Choose-Root $standard $standard $data @($data)) $standard
Assert-Equal (Choose-Root $standard $standard "$env:LOCALAPPDATA\Programs{{product_name}}" @($data)) $standard
Assert-Equal (Choose-Root $standard $standard $custom @($data)) $custom
Assert-Equal (Choose-Root $custom $standard $data @($data)) $custom
foreach ($bad in @($data,'C:\Local','c:\local\KARTO\saves','D:\custom\data')) {
    $blocked = $false
    try { Choose-Root $bad $standard $null @($data,'D:\custom') } catch { $blocked = $true }
    Assert-Equal $blocked $true
}
$root = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$shortcuts = @()
$Version='1.0.0'
$Publisher='karto'
try {
    $original = @{}
    foreach ($entry in @('library','saves','keys','keystore','unknown')) {
        $d = Join-Path $root $entry
        [IO.Directory]::CreateDirectory($d) | Out-Null
        $file = Join-Path $d 'canary'
        [IO.File]::WriteAllText($file,[guid]::NewGuid().ToString())
        $original[$file] = (Get-FileHash $file).Hash
    }
    foreach ($step in 2..10) {
        $reg = [MemoryRegistry]::new()
        $reg.values=@{InstallLocation=$root; DisplayVersion='0.8.0'}
        $reg.interrupt=$step
        try { Switch-Entry $standard "$standard\app-new" $null @{file='new'} }
        catch { if ($_.Exception.Message -notmatch 'interrupted') { throw } }
        Assert-Equal $reg.values.InstallLocation $root
        Assert-Equal $reg.values.DisplayVersion '0.8.0'
        # Simulate a fresh setup process observing the durable intermediate state.
        $snapshot = $reg.snapshot | ConvertFrom-Json
        $reg = [MemoryRegistry]::new()
        foreach ($item in $snapshot.PSObject.Properties) { $reg.values[$item.Name]=$item.Value }
        Restore-Entry ($reg.GetValue('KartoMigration') | ConvertFrom-Json)
        Assert-Equal $reg.values.InstallLocation $root
        Assert-Equal $reg.values.Count 2
        Switch-Entry $standard "$standard\app-new" $null @{file='new'}
        Assert-Equal $reg.values.InstallLocation "$standard\app-new"
        Assert-Equal $reg.values.ContainsKey('KartoMigration') $false
    }
    # Exercise a registered upgrade with a real on-disk manifest. On non-Windows
    # hosts the synthetic tree uses native temp paths, not Windows drive letters.
    if ($env:OS -ne 'Windows_NT') {
        function Safe-Path([string]$Path) {
            if (![IO.Path]::GetFullPath($Path).StartsWith("$root/")) { throw 'Outside test root' }
            return $Path
        }
    }
    $dataRoots = @((Join-Path $root 'library'))
    $oldDir = Join-Path $root ('app-' + [guid]::NewGuid().ToString('N'))
    $newDir = Join-Path $root ('app-' + [guid]::NewGuid().ToString('N'))
    $old = @{dir=$oldDir; root=$root}
    $hashes = @{}
    foreach ($dir in @($oldDir,$newDir)) {
        [IO.Directory]::CreateDirectory($dir) | Out-Null
        foreach ($name in $files) {
            $path = Join-Path $dir $name
            [IO.File]::WriteAllText($path, $name)
            $hashes[$name] = (Get-FileHash -LiteralPath $path).Hash
        }
    }
    $reg = [MemoryRegistry]::new()
    $reg.values = @{InstallLocation=$oldDir; KartoFiles=($hashes | ConvertTo-Json -Compress)}
    $reg.interrupt = 11
    try { Switch-Entry $root $newDir $old $hashes }
    catch { if ($_.Exception.Message -notmatch 'interrupted') { throw } }
    Assert-Equal $reg.values.InstallLocation $oldDir
    Assert-Equal $reg.values.ContainsKey('KartoRetired') $false
    Assert-Equal (Get-ChildItem $oldDir).Count 5

    Assert-Equal (Test-Retirable $old $oldDir) $false
    Assert-Equal (Test-Retirable @{dir=$oldDir;root=$newDir} $newDir) $false
    Assert-Equal (Test-Retirable @{dir=$dataRoots[0];root=$root} $newDir) $false
    $dataRoots += $oldDir
    Assert-Equal (Test-Retirable $old $newDir) $false
    $dataRoots = @($dataRoots[0])
    Switch-Entry $root $newDir $old $hashes
    Assert-Equal $reg.values.InstallLocation $newDir
    Assert-Equal $reg.values.ContainsKey('KartoRetired') $true
    # Only the post-commit cleanup may defer a locked file. A subsequent
    # setup must never overwrite the pending record while the lock remains.
    & {
        function Remove-ListedFiles($dir, $hashes) { throw [IO.IOException]::new('file locked') }
        Remove-RetiredInstall -AfterSwitch
        Assert-Equal $reg.values.InstallLocation $newDir
        Assert-Equal $reg.values.ContainsKey('KartoRetired') $true
        $blocked = $false
        try { Remove-RetiredInstall } catch [IO.IOException] { $blocked = $true }
        Assert-Equal $blocked $true
        Assert-Equal $reg.values.ContainsKey('KartoRetired') $true
    }
    # A crash during cleanup leaves the record, not a reason to roll back to A.
    [IO.File]::Delete((Join-Path $oldDir 'NOTICE'))
    [IO.File]::WriteAllText((Join-Path $oldDir 'LICENSE'),'changed')
    [IO.File]::WriteAllText((Join-Path $oldDir 'unknown.dat'),'mine')
    Remove-RetiredInstall
    Remove-RetiredInstall
    Assert-Equal $reg.values.ContainsKey('KartoRetired') $false
    Assert-Equal (Get-ChildItem $oldDir).Count 2
    Assert-Equal ([IO.File]::ReadAllText((Join-Path $oldDir 'LICENSE'))) 'changed'
    Assert-Equal ([IO.File]::ReadAllText((Join-Path $oldDir 'unknown.dat'))) 'mine'
    Assert-Equal (Get-ChildItem $newDir).Count 5
    foreach ($file in $original.Keys) { Assert-Equal (Get-FileHash $file).Hash $original[$file] }
    'Migration plan, rollback and recovery passed.'
} finally {
    if (Test-Path $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}

# Exercise both sides of the same installer handoff in the Windows update suite.
& (Join-Path $PSScriptRoot 'test_update_handoff.ps1')
node --test (Join-Path $PSScriptRoot 'update-card.mjs')
if ($LASTEXITCODE -ne 0) { throw 'Update card tests failed' }
cargo test --locked --manifest-path (Join-Path $PSScriptRoot '../../windows/Cargo.toml') -p karto-win
if ($LASTEXITCODE -ne 0) { throw 'Native update tests failed' }
