#requires -Version 7.3
param(
    [Parameter(Mandatory)] [string]$Board,
    [Parameter(Mandatory)] [string]$Report,
    [ValidateSet('internal','kicad')] [string]$Engine = 'internal',
    [string]$Clearance,
    [string]$Baseline,
    [string]$Pcb = 'pcb'
)
$ErrorActionPreference = 'Stop'
function Invoke-PcbRequest {
    $response = & $Pcb @args --json --non-interactive
    if ($LASTEXITCODE -ne 0) { throw ($response -join [Environment]::NewLine) }
    return ($response | ConvertFrom-Json)
}
$schema = Invoke-PcbRequest schema
if ($schema.data.core -ne '0.0.1.0' -or $Engine -notin $schema.data.drcEngines) { throw 'Incompatible DRC engine' }
$state = Invoke-PcbRequest inspect --board $Board
$options = @('drc', '--board', $Board, '--engine', $Engine.ToLowerInvariant(), '--revision', $state.revision)
if ($Clearance) { $options += @('--clearance', $Clearance) }
$check = Invoke-PcbRequest @options
if ($check.data.stale) { throw 'Board changed during DRC. Repeat the check.' }
$summary = [ordered]@{ engine=$check.data.engine; revision=$check.revision; counts=$check.data.counts; report=$Report }
if ($Baseline) {
    $old = Get-Content -Raw -LiteralPath $Baseline | ConvertFrom-Json
    if (!$old.ok -or $old.data.stale -or $old.apiVersion -ne '1') { throw 'Invalid baseline' }
    foreach ($field in 'boardId','engine','clearance','ruleDigest','version') {
        if ($old.data.$field -cne $check.data.$field) { throw "Different baseline field $field" }
    }
    $before = @{}
    $after = @{}
    foreach ($row in $old.data.findings) { $before[$row.key] = $true }
    foreach ($row in $check.data.findings) { $after[$row.key] = $true }
    $summary.new = @($after.Keys | Where-Object { !$before.ContainsKey($_) })
    $summary.existing = @($after.Keys | Where-Object { $before.ContainsKey($_) })
    $summary.resolved = @($before.Keys | Where-Object { !$after.ContainsKey($_) })
}
$check | ConvertTo-Json -Depth 15 | Out-File -LiteralPath $Report -NoClobber -Encoding utf8
$summary | ConvertTo-Json -Depth 8
