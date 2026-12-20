#requires -Version 7.3
param(
    [Parameter(Mandatory)] [string]$Board,
    [Parameter(Mandatory)] [string[]]$Reference,
    [Parameter(Mandatory)] [ValidateSet('rotate','flip','lock','unlock')] [string]$Operation,
    [Parameter(Mandatory)] [string]$Plan,
    [ValidateSet(90,-90,180)] [int]$Degrees = 90,
    [switch]$Individual,
    [string]$Pcb = 'pcb'
)
$ErrorActionPreference = 'Stop'
function Invoke-PcbRequest {
    $response = & $Pcb @args --json --non-interactive
    if ($LASTEXITCODE -ne 0) { throw ($response -join [Environment]::NewLine) }
    return ($response | ConvertFrom-Json)
}
$schema = Invoke-PcbRequest schema
$Operation = $Operation.ToLowerInvariant()
if ($schema.data.core -ne '0.3.0' -or $Operation -notin $schema.data.operations) { throw 'Incompatible core' }
$state = Invoke-PcbRequest inspect --board $Board
$parts = foreach ($ref in $Reference) {
    $found = @($state.data.footprints | Where-Object { $_.ref -ceq $ref })
    if ($found.Count -ne 1) { throw "Ambiguous or missing reference $ref" }
    $found[0]
}
$ops = foreach ($part in $parts) {
    $op = @{op=$Operation; id=$part.id}
    if ($Operation -eq 'rotate') { $op.degrees = $Degrees.ToString() }
    if (!$Individual -and $Reference.Count -gt 1 -and $Operation -in @('rotate','flip')) {
        $op.pivotId = $parts[-1].id
    }
    $op
}
$payload = @{baseRevision=$state.revision; boardId=$state.data.boardId; operations=@($ops)} | ConvertTo-Json -Depth 5 -Compress
$payload | & $Pcb plan --board $Board --input - --output $Plan --json --non-interactive | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Planning failed. Check targets, locks, revision and output path.' }
(Invoke-PcbRequest diff --board $Board --input $Plan) | ConvertTo-Json -Depth 12
