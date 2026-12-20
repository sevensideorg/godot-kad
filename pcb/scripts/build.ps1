#requires -Version 7.3
param([string]$Godot = 'godot', [switch]$NativeOnly)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
$out = Join-Path $root 'out'
Push-Location $root
try {
    $exe = if ($IsWindows) { 'pcb.exe' } else { 'pcb' }
    cmake -S native -B out/build -DCMAKE_BUILD_TYPE=Release
    cmake --build out/build --config Release
    cmake --install out/build --config Release --prefix $out
    go -C cli build -trimpath -o (Join-Path $out $exe) .
    if (!$NativeOnly) {
        & $Godot --headless --path desktop --import
    }
} finally {
    Pop-Location
}
