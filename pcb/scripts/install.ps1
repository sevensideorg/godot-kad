#requires -Version 7.3
param(
    [ValidateSet('Install','Verify','Rollback','Start','Path')] [string]$Action = 'Install',
    [string]$Root = $(if ($IsWindows) {"$env:LOCALAPPDATA/PCB Studio"} else {"$HOME/.local/opt/pcb-studio"})
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/bundle.ps1"
$Root = [IO.Path]::GetFullPath($Root)
$pointer = Join-Path $Root 'active.json'
$versions = Join-Path $Root 'versions'
$platform = if ($IsWindows) {'windows'} else {'linux'}
$cpu = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
function Confirm-HostTarget($Meta) {
    if ($Meta.platform -ne $platform -or $Meta.architecture -ne $cpu) {
        throw "This host needs $platform $cpu"
    }
}

if ($Action -eq 'Verify') {
    $id = (Get-FileHash -LiteralPath "$PSScriptRoot/bundle.json").Hash
    $meta = Test-Bundle $PSScriptRoot $id
    return "Verified $($meta.version) $($meta.platform) $($meta.architecture) $id"
}

$active = if (Test-Path -LiteralPath $pointer) { Get-Content -LiteralPath $pointer -Raw | ConvertFrom-Json }
foreach ($value in $active.current,$active.previous) {
    if ($null -ne $value -and $value -notmatch '^[A-F0-9]{64}$') { throw 'Invalid version pointer' }
}
if ($Action -eq 'Install') {
    Assert-ExternalLocation $Root
    $id = (Get-FileHash -LiteralPath "$PSScriptRoot/bundle.json").Hash
    Confirm-HostTarget (Test-Bundle $PSScriptRoot $id)
    $dest = Join-Path $versions $id
    if (!(Test-Path -LiteralPath $dest)) {
        $null = [IO.Directory]::CreateDirectory($versions)
        $stage = Join-Path $versions ([guid]::NewGuid().ToString('N'))
        try {
            $null = [IO.Directory]::CreateDirectory($stage)
            Get-ChildItem -LiteralPath $PSScriptRoot -Force | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination $stage -Recurse
            }
            $null = Test-Bundle $stage $id
            [IO.Directory]::Move($stage,$dest)
        } finally {
            if ([IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage,$true) }
        }
    }
} else {
    $id = if ($Action -eq 'Rollback') { $active.previous } else { $active.current }
    if (!$id) { throw "No installed version for $Action" }
    $dest = Join-Path $versions $id
}
$meta = Test-Bundle $dest $id
Confirm-HostTarget $meta
if ($Action -eq 'Start') {
    $app = if ($IsWindows) {'PCB Studio.exe'} elseif ($cpu -eq 'arm64') {'PCB Studio.arm64'} else {'PCB Studio.x86_64'}
    Start-Process -FilePath (Join-Path $dest $app)
    return
}
if ($id -ne $active.current) {
    $launcher = Join-Path $Root 'PCB Studio.ps1'
    if (!(Test-Path -LiteralPath $launcher)) {
        @'
#requires -Version 7.3
param([switch]$Rollback)
$ErrorActionPreference = 'Stop'
$id = (Get-Content -LiteralPath "$PSScriptRoot/active.json" -Raw | ConvertFrom-Json).current
if ($id -notmatch '^[A-F0-9]{64}$') { throw 'Invalid version pointer' }
& "$PSScriptRoot/versions/$id/install.ps1" -Root $PSScriptRoot -Action $(if ($Rollback) {'Rollback'} else {'Start'})
'@ | Set-Content -LiteralPath $launcher
    }
    # Publish the new directory only after every file is in place and verified.
    $temp = "$pointer.$([guid]::NewGuid().ToString('N'))"
    @{current=$id; previous=$active.current} | ConvertTo-Json | Set-Content -LiteralPath $temp -Encoding utf8NoBOM
    [IO.File]::Move($temp,$pointer,$true)
}
return $dest
