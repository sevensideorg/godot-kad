#requires -Version 7.3
param(
    [string]$Godot = 'godot',
    [switch]$NativeOnly,
    [string]$ToolchainFile,
    [ValidateSet('windows','linux')] [string]$Target = $(if ($IsWindows) {'windows'} else {'linux'}),
    [ValidateSet('x64','arm64')] [string]$Architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
$oldOS, $oldArch, $oldCGO = $env:GOOS, $env:GOARCH, $env:CGO_ENABLED
if ($ToolchainFile) { $ToolchainFile = (Resolve-Path $ToolchainFile).Path }
Push-Location $root
try {
    $Target = $Target.ToLowerInvariant()
    $Architecture = $Architecture.ToLowerInvariant()
    $native = ($IsWindows -eq ($Target -eq 'windows')) -and ($Architecture -eq [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString())
    $build = "out/build-$Target-$Architecture"
    $out = Join-Path $root "out/$Target-$Architecture"
    $options = @()
    if ($ToolchainFile) {
        $options = @("-DCMAKE_TOOLCHAIN_FILE=$ToolchainFile")
    } elseif ($Target -eq 'windows') {
        if ($IsWindows) {
            $options = @('-G','Visual Studio 17 2022','-A',$(if ($Architecture -eq 'arm64') {'ARM64'} else {'x64'}))
        } else {
            $triple = if ($Architecture -eq 'arm64') {'aarch64-w64-mingw32'} else {'x86_64-w64-mingw32'}
            $options = @('-DCMAKE_SYSTEM_NAME=Windows',"-DCMAKE_CXX_COMPILER=$triple-clang++","-DCMAKE_RC_COMPILER=$triple-windres")
        }
    } elseif (!$native) {
        throw 'Use -ToolchainFile or build Linux packages on a matching Linux host.'
    }
    cmake -S native -B $build -DCMAKE_BUILD_TYPE=Release @options
    cmake --build $build --config Release
    cmake --install $build --config Release --prefix $out
    $env:GOOS = $Target
    $env:GOARCH = if ($Architecture -eq 'x64') {'amd64'} else {'arm64'}
    $env:CGO_ENABLED = '0'
    $suffix = if ($Target -eq 'windows') {'.exe'} else {''}
    go -C cli build -trimpath -o (Join-Path $out "pcb$suffix") .
    # Only the local architecture may replace the editor and test executables.
    if ($native) {
        foreach ($file in "pcb$suffix","pcb-core$suffix") {
            $temp = Join-Path $root ("out/" + [guid]::NewGuid().ToString('N'))
            Copy-Item "$out/$file" $temp
            [IO.File]::Move($temp, (Join-Path $root "out/$file"), $true)
        }
    }
    if (!$NativeOnly) {
        & $Godot --headless --path desktop --import
    }
} finally {
    $env:GOOS, $env:GOARCH, $env:CGO_ENABLED = $oldOS, $oldArch, $oldCGO
    Pop-Location
}
