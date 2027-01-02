# Only mock registrations and temporary files. Never run the installer.
. (Join-Path $PSScriptRoot '../../windows/src-tauri/installer/migration.ps1') -Mode Test
function Assert-Blocked([scriptblock]$action) {
    try { & $action } catch { return }
    throw 'Expected refusal'
}
$dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($dir) | Out-Null
try {
    $package = Join-Path $dir 'test.exe'
    [IO.File]::WriteAllText($package, 'synthetic')
    $canary = Join-Path $dir 'saves'
    [IO.File]::WriteAllText($canary, 'retained')
    $id = 'a' * 32
    $file = Join-Path $dir 'pending-install.json'
    $record = @{transaction=$id; target='1.1.0'; installer='nsis'; started=1000;
                sha256=(Get-FileHash $package).Hash.ToLowerInvariant(); phase='launching'}
    $record | ConvertTo-Json | Set-Content $file
    Assert-Blocked { Claim-Update $file $id '1.1.0' $package 1121 }
    Assert-Blocked { Claim-Update $file $id '1.2.0' $package 1001 }
    Assert-Blocked { Claim-Update $file ('b' * 32) '1.1.0' $package 1001 }
    Assert-Blocked { Claim-Update $file $id '1.1.0' $canary 1001 }
    $held = [IO.File]::Open($package, 'Open', 'ReadWrite', 'None')
    try { Assert-Blocked { Claim-Update $file $id '1.1.0' $package 1001 } }
    finally { $held.Dispose() }
    Claim-Update $file $id '1.1.0' $package 1001
    Assert-Blocked { Claim-Update $file $id '1.1.0' $package 1002 }
    Finish-Update $file $id 'cancelled'
    if ((Get-Content $file -Raw | ConvertFrom-Json).phase -ne 'cancelled') { throw 'Cancellation lost' }
    foreach ($phase in 'installed','failed') {
        $record | ConvertTo-Json | Set-Content $file
        Claim-Update $file $id '1.1.0' $package 1002
        Assert-Blocked { Finish-Update $file ('b' * 32) $phase }
        Finish-Update $file $id $phase
        Assert-Blocked { Finish-Update $file $id 'cancelled' }
        if ((Get-Content $file -Raw | ConvertFrom-Json).phase -ne $phase) { throw 'Outcome lost' }
    }
    if ([IO.File]::ReadAllText($canary) -ne 'retained') { throw 'Data changed' }
    'Handoff tests passed'
} finally {
    [IO.Directory]::Delete($dir, $true)
}

# A backslash immediately before a Handlebars expression escapes it. A literal
# placeholder in the default root also breaks detection of the default path.
$template = Get-Content -Raw (Join-Path $PSScriptRoot '../../windows/src-tauri/installer/karto.nsi')
if ($template.Contains('\{{product_name}}')) { throw 'Escaped product in NSIS destination' }
