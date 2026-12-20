#requires -Version 7.3
param(
    [string]$Godot = 'godot',
    [ValidateSet('windows','linux')] [string]$Target = 'windows',
    [ValidateSet('x64','arm64')] [string]$Architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
$Target = $Target.ToLowerInvariant()
$Architecture = $Architecture.ToLowerInvariant()

# Check the actual executable headers, including the exported Godot template.
function Assert-BinaryTarget([string]$File) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($File))
    try {
        if ($Target -eq 'windows') {
            if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Missing MZ header in $File" }
            $reader.BaseStream.Position = 0x3c
            $reader.BaseStream.Position = $reader.ReadUInt32()
            if ($reader.ReadUInt32() -ne 0x4550) { throw "Missing PE header in $File" }
            $expected = if ($Architecture -eq 'arm64') {0xaa64} else {0x8664}
        } else {
            if ($reader.ReadUInt32() -ne 0x464c457f -or $reader.ReadUInt16() -ne 0x0102) { throw "Expected little-endian ELF64 in $File" }
            $reader.BaseStream.Position = 18
            $expected = if ($Architecture -eq 'arm64') {183} else {62}
        }
        if ($reader.ReadUInt16() -ne $expected) { throw "Expected $Target $Architecture in $File" }
    } finally {
        $reader.Dispose()
    }
}

Push-Location $root
try {
    $version = (Select-String -Path desktop/project.godot -Pattern '^config/version="([0-9.]+)"$').Matches.Groups[1].Value
    $bin = Join-Path $root "out/$Target-$Architecture"
    $stage = Join-Path $root ("out/bundle-" + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory $stage
    if ($Target -eq 'windows') {
        $preset = if ($Architecture -eq 'arm64') {'Windows ARM64'} else {'Windows Desktop'}
        $app = 'PCB Studio.exe'
        $tools = 'pcb.exe','pcb-core.exe'
    } else {
        $preset = if ($Architecture -eq 'arm64') {'Linux ARM64'} else {'Linux'}
        $app = if ($Architecture -eq 'arm64') {'PCB Studio.arm64'} else {'PCB Studio.x86_64'}
        $tools = 'pcb','pcb-core'
    }
    foreach ($tool in $tools) {
        Assert-BinaryTarget (Join-Path $bin $tool)
        Copy-Item (Join-Path $bin $tool) $stage
    }
    & $Godot --headless --path desktop --export-release $preset (Join-Path $stage $app)
    Assert-BinaryTarget (Join-Path $stage $app)
    if (!(Test-Path "$stage/PCB Studio.pck")) { throw 'Missing exported project' }
    Copy-Item tests/fixtures/orbit.kicad_pcb,README.md,review-requirements.txt $stage
    Copy-Item licenses,skills,contracts -Recurse $stage
    $null = New-Item -ItemType Directory "$stage/docs"
    Copy-Item docs/step-review.png,docs/gerber-review.png,docs/stackup.png,docs/sync.png,docs/symbol-library.png,docs/sheets.png,docs/circuit.png,docs/beacon-export.png,docs/integrated-cad.ja.md,docs/silk.png,docs/silk-3d.png,docs/projects.png,docs/nets.png,docs/library.png,docs/outline.png,docs/outline-3d.png,docs/zone-guides.png,docs/zones.png,docs/routing-guides.png,docs/verification-preview.ja.md,docs/editor-v0.8.png,docs/verification-v0.8.ja.md "$stage/docs/"
    Copy-Item ../LICENSE.txt,../COPYRIGHT.txt,../AUTHORS.md "$stage/licenses/"
    $base = Join-Path $root "out/PCB-Studio-$version-$Target-$Architecture"
    if ($Target -eq 'windows') {
        Compress-Archive -Path "$stage/*" -DestinationPath "$base.zip" -Force
    } else {
        tar -czf "$base.tar.gz" -C $stage .
    }
    Write-Output $stage
} finally {
    Pop-Location
}
