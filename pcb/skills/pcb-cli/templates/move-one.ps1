param(
    [Parameter(Mandatory)] [string]$Board,
    [Parameter(Mandatory)] [string]$Reference,
    [Parameter(Mandatory)] [string]$Plan,
    [string]$Pcb = 'pcb',
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
function Invoke-PcbRequest {
    $response = & $Pcb @args --json --non-interactive
    if ($LASTEXITCODE -ne 0) { throw ($response -join [Environment]::NewLine) }
    return ($response | ConvertFrom-Json)
}
$version = Invoke-PcbRequest version
$schema = Invoke-PcbRequest schema
if ($version.data.cli -ne '0.0.1.0' -or 'move' -notin $schema.data.operations) { throw 'Incompatible CLI' }
$null = Invoke-PcbRequest doctor
$state = Invoke-PcbRequest inspect --board $Board
$matchesByRef = @($state.data.footprints | Where-Object { $_.ref -ceq $Reference })
if ($matchesByRef.Count -ne 1 -or !$matchesByRef[0].movable) { throw 'Ambiguous, locked or unsupported target' }
$part = $matchesByRef[0]
$op = @{op='move'; id=$part.id; x=([long]$part.position[0]+1000000).ToString()+'nm'; y=$part.position[1]+'nm'}
$payload = @{baseRevision=$state.revision; boardId=$state.data.boardId; operations=@($op)} | ConvertTo-Json -Depth 5 -Compress
$payload | & $Pcb plan --board $Board --input - --output $Plan --json --non-interactive
if ($LASTEXITCODE -ne 0) { throw 'Planning failed' }
$diff = Invoke-PcbRequest diff --board $Board --input $Plan
$diff | ConvertTo-Json -Depth 10
if ($Apply) {
    # Use the reviewed in-memory plan, even if an external program replaces the file.
    $diff.data.plan | ConvertTo-Json -Depth 8 -Compress | & $Pcb apply --input - --board $Board --json --non-interactive
    if ($LASTEXITCODE -ne 0) { throw 'Inspect history before attempting another change' }
    (Invoke-PcbRequest history --board $Board) | ConvertTo-Json -Depth 10
}
