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
    foreach ($file in $original.Keys) { Assert-Equal (Get-FileHash $file).Hash $original[$file] }
    'Migration plan, rollback and recovery passed.'
} finally {
    if (Test-Path $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
