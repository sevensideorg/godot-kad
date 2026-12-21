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

. "$PSScriptRoot/bundle.ps1"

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
        Copy-Item (Join-Path $bin $tool) $stage
    }
    & $Godot --headless --path desktop --export-release $preset (Join-Path $stage $app)
    Copy-Item tests/fixtures/orbit.kicad_pcb,README.md,review-requirements.txt,scripts/install.ps1,scripts/bundle.ps1,scripts/acceptance.ps1 $stage
    Copy-Item licenses,skills,contracts -Recurse $stage
    $null = New-Item -ItemType Directory "$stage/docs"
    Copy-Item docs/jlcpcb-integration.ja.md,docs/supplier-workflow.ja.md,docs/ai-design.ja.md,docs/release-gates.ja.md,docs/step-review.png,docs/gerber-review.png,docs/stackup.png,docs/sync.png,docs/symbol-library.png,docs/sheets.png,docs/circuit.png,docs/beacon-export.png,docs/integrated-cad.ja.md,docs/silk.png,docs/silk-3d.png,docs/projects.png,docs/nets.png,docs/library.png,docs/outline.png,docs/outline-3d.png,docs/zone-guides.png,docs/zones.png,docs/routing-guides.png,docs/verification-preview.ja.md,docs/editor-v0.8.png,docs/verification-v0.8.ja.md "$stage/docs/"
    Copy-Item ../LICENSE.txt,../COPYRIGHT.txt,../AUTHORS.md "$stage/licenses/"
    $files = Get-BundleFiles $stage $Target $Architecture
    [ordered]@{ version=$version; platform=$Target; architecture=$Architecture; files=$files } |
        ConvertTo-Json -Depth 3 | Set-Content -LiteralPath "$stage/bundle.json" -Encoding utf8NoBOM
    $base = Join-Path $root "out/PCB-Studio-$version-$Target-$Architecture"
    if ($Target -eq 'windows') {
        $archive = "$base.zip"
        Compress-Archive -Path "$stage/*" -DestinationPath $archive -Force
    } else {
        $archive = "$base.tar.gz"
        tar -czf $archive -C $stage .
    }
    (Get-FileHash -LiteralPath $archive).Hash | Set-Content -LiteralPath "$archive.sha256"
    Write-Output $stage
} finally {
    Pop-Location
}
