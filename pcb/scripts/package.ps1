#requires -Version 7.3
param([string]$Godot = 'godot', [ValidateSet('windows','linux')] [string]$Target = 'windows')
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
Push-Location $root
try {
    $stage = Join-Path $root ("out/bundle-" + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory $stage
    if ($Target -eq 'windows') {
        Copy-Item out/pcb.exe,out/pcb-core.exe $stage
        & $Godot --headless --path desktop --export-release 'Windows Desktop' (Join-Path $stage 'PCB Studio.exe')
    } else {
        Copy-Item out/pcb,out/pcb-core $stage
        & $Godot --headless --path desktop --export-release Linux (Join-Path $stage 'PCB Studio.x86_64')
    }
    if (!(Test-Path "$stage/PCB Studio.pck")) { throw 'Missing exported project' }
    Copy-Item tests/fixtures/orbit.kicad_pcb,README.md $stage
    Copy-Item licenses,skills,contracts -Recurse $stage
    $null = New-Item -ItemType Directory "$stage/docs"
    Copy-Item docs/editor-v0.1.png,docs/verification-v0.1.ja.md "$stage/docs/"
    Copy-Item ../LICENSE.txt,../COPYRIGHT.txt,../AUTHORS.md "$stage/licenses/"
    $base = Join-Path $root "out/PCB-Studio-0.1.0-$Target-x64"
    if ($Target -eq 'windows') {
        Compress-Archive -Path "$stage/*" -DestinationPath "$base.zip" -Force
    } else {
        tar -czf "$base.tar.gz" -C $stage .
    }
    Write-Output $stage
} finally {
    Pop-Location
}
