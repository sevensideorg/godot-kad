#requires -Version 7.3
param(
    [Parameter(Mandatory)] [string]$Board,
    [Parameter(Mandatory)] [string[]]$Reference,
    [Parameter(Mandatory)] [ValidateSet('rotate','flip','lock','unlock','align','distribute')] [string]$Operation,
    [Parameter(Mandatory)] [string]$Plan,
    [ValidateSet(90,-90,180)] [int]$Degrees = 90,
    [switch]$Individual,
    [ValidateSet('x','y')] [string]$Axis = 'x',
    [ValidateSet('min','origin','max')] [string]$Edge = 'origin',
    [string]$Pitch,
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
if ($schema.data.core -ne '0.0.1.0' -or $Operation -notin $schema.data.operations) { throw 'Incompatible core' }
$state = Invoke-PcbRequest inspect --board $Board
$parts = foreach ($ref in $Reference) {
    $found = @($state.data.footprints | Where-Object { $_.ref -ceq $ref })
    if ($found.Count -ne 1) { throw "Ambiguous or missing reference $ref" }
    $found[0]
}
if ($Operation -in @('align','distribute')) {
    if ($Reference.Count -lt 2 -or $Individual) { throw 'Select a group and omit -Individual' }
    $op = @{op=$Operation; ids=@($parts.id); axis=$Axis.ToLowerInvariant()}
    if ($Operation -eq 'align') {
        if ($Pitch) { throw 'Pitch is only for distribution' }
        $op.edge = $Edge.ToLowerInvariant()
        $op.pivotId = $parts[-1].id
    } elseif ($Pitch) {
        $op.pitch = $Pitch
        $op.pivotId = $parts[-1].id
    }
    $ops = @($op)
} else {
    $ops = foreach ($part in $parts) {
        $op = @{op=$Operation; id=$part.id}
        if ($Operation -eq 'rotate') { $op.degrees = $Degrees.ToString() }
        if (!$Individual -and $Reference.Count -gt 1 -and $Operation -in @('rotate','flip')) {
            $op.pivotId = $parts[-1].id
        }
        $op
    }
}
$payload = @{baseRevision=$state.revision; boardId=$state.data.boardId; operations=@($ops)} | ConvertTo-Json -Depth 5 -Compress
$payload | & $Pcb plan --board $Board --input - --output $Plan --json --non-interactive | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Planning failed. Check targets, locks, revision and output path.' }
(Invoke-PcbRequest diff --board $Board --input $Plan) | ConvertTo-Json -Depth 12
