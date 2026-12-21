#requires -Version 7.3
param(
    [string]$Godot = 'godot',
    [ValidatePattern('^$|^-[a-z0-9][a-z0-9.-]*$')] [string]$Suffix = '',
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
    Copy-Item tests/fixtures/orbit.kicad_pcb,review-requirements.txt,scripts/install.ps1,scripts/bundle.ps1,scripts/acceptance.ps1 $stage
    Copy-Item docs/package-readme.md "$stage/README.md"
    Copy-Item README.md "$stage/User-Guide.ja.md"
    Copy-Item licenses,skills,contracts,docs,benchmarks -Recurse $stage
    Copy-Item ../LICENSE.txt,../COPYRIGHT.txt,../AUTHORS.md "$stage/licenses/"
    & "$PSScriptRoot/notices.ps1" -Cli (Join-Path $stage $tools[0]) -Notices "$stage/licenses"
    Get-ChildItem $stage -Directory -Recurse -Filter __pycache__ | Remove-Item -Recurse -Force
    $files = Get-BundleFiles $stage $Target $Architecture
    [ordered]@{ version=$version; release="$version$Suffix"; platform=$Target; architecture=$Architecture
        sourceCommit=(& git rev-parse HEAD).Trim(); sourceDirty=[bool](& git status --porcelain); files=$files } |
        ConvertTo-Json -Depth 3 | Set-Content -LiteralPath "$stage/bundle.json" -Encoding utf8NoBOM
    $base = Join-Path $root "out/PCB-Studio-$version$Suffix-$Target-$Architecture"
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
