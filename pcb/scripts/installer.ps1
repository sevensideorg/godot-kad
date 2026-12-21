#requires -Version 7.3
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Output,
    [string]$Makensis = 'makensis'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/bundle.ps1"
$Bundle = (Resolve-Path -LiteralPath $Bundle).Path
$Output = [IO.Path]::GetFullPath($Output)
if (Test-Path -LiteralPath $Output) { throw 'Choose a new installer output path' }
$meta = Test-Bundle $Bundle (Get-FileHash -LiteralPath "$Bundle/bundle.json").Hash
& "$PSScriptRoot/notices.ps1" -Cli "$Bundle/pcb.exe" -Notices "$Bundle/licenses"
if ($meta.platform -ne 'windows' -or $meta.release -notmatch '^0\.0\.1\.0-alpha([.][0-9]+)?$') {
    throw 'Expected a Windows alpha bundle'
}
if ($meta.sourceDirty) { throw 'Commit the source before creating a release installer' }
$temp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($temp)
# NSIS text quoting, not shell quoting. All source files come from Test-Bundle.
function Quote-Nsis([string]$Value) { '"' + $Value.Replace('$','$$').Replace('"','$\"') + '"' }
try {
    $install = [Collections.Generic.List[string]]::new()
    $remove = [Collections.Generic.List[string]]::new()
    $dirs = @{}
    foreach ($name in @($meta.files.Keys) + 'bundle.json' | Sort-Object) {
        $relative = $name.Replace('/','\')
        $parent = [IO.Path]::GetDirectoryName($name).Replace('/','\')
        $install.Add('SetOutPath ' + (Quote-Nsis ('$INSTDIR\app' + $(if ($parent) {'\'+$parent}))).Replace('$$INSTDIR','$INSTDIR'))
        $install.Add('File ' + (Quote-Nsis (Join-Path $Bundle $name)))
        $remove.Add('Delete /REBOOTOK ' + (Quote-Nsis ('$INSTDIR\app\'+$relative)).Replace('$$INSTDIR','$INSTDIR'))
        while ($parent) {
            $dirs[$parent] = $true
            $at = $parent.LastIndexOf('\')
            $parent = if ($at -ge 0) { $parent.Substring(0,$at) } else { '' }
        }
    }
    foreach ($dir in $dirs.Keys | Sort-Object Length -Descending) {
        $remove.Add('RMDir ' + (Quote-Nsis ('$INSTDIR\app\'+$dir)).Replace('$$INSTDIR','$INSTDIR'))
    }
    $remove.Add('RMDir "$INSTDIR\app"')
    $install | Set-Content -LiteralPath "$temp/files.nsh" -Encoding utf8NoBOM
    $remove | Set-Content -LiteralPath "$temp/remove.nsh" -Encoding utf8NoBOM
    $prefix = if ($IsWindows) {'/'} else {'-'}
    & $Makensis "${prefix}V2" "${prefix}DRELEASE=$($meta.release)" "${prefix}DARCH=$($meta.architecture)" "${prefix}DOUTPUT=$Output" "${prefix}DFILES=$temp/files.nsh" "${prefix}DREMOVE=$temp/remove.nsh" "${prefix}DLICENSE=$Bundle/licenses/LICENSE.txt" "$PSScriptRoot/installer.nsi"
    (Get-FileHash -LiteralPath $Output).Hash | Set-Content -LiteralPath "$Output.sha256"
    Write-Output $Output
} finally {
    [IO.Directory]::Delete($temp,$true)
}
