#requires -Version 7.3
param(
    [Parameter(Mandatory)] [string]$Board,
    [Parameter(Mandatory)] [string]$OutputDirectory,
    [ValidateSet('gerber','drill','step','bom','pos','schematic')] [string[]]$Format = @('gerber','drill','step'),
    [switch]$IncludeDrc,
    [string]$Pcb = 'pcb'
)
$ErrorActionPreference = 'Stop'
function Invoke-PcbRequest {
    $response = & $Pcb @args --json --non-interactive
    if ($LASTEXITCODE -ne 0) { throw ($response -join [Environment]::NewLine) }
    return ($response | ConvertFrom-Json)
}
$state = Invoke-PcbRequest inspect --board $Board
$doctor = Invoke-PcbRequest doctor
if ($doctor.data.core -ne '0.0.1.0') { throw 'Incompatible core' }
foreach ($kind in $Format) {
    if (!$doctor.data.kicadCli.exports.$kind) { throw "Missing KiCad 9 exporter for $kind" }
}
$options = @('export','--board',$Board,'--revision',$state.revision,'--output',$OutputDirectory,'--format',($Format -join ',').ToLowerInvariant())
if ($IncludeDrc) { $options += '--drc' }
$result = Invoke-PcbRequest @options
$manifest = Get-Content -LiteralPath (Join-Path $result.data.output 'manifest.json') -Raw | ConvertFrom-Json
if ($manifest.boardId -ne $state.data.boardId -or $manifest.revision -ne $state.revision) { throw 'Wrong board or revision' }
foreach ($item in $manifest.files) {
    $file = Join-Path $result.data.output $item.name
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $item.sha256) { throw "Invalid checksum for $file" }
}
if ($manifest.stale) { throw "Board changed during export. Earlier revision written to $OutputDirectory" }
$manifest | ConvertTo-Json -Depth 10
