#requires -Version 7.3
param(
    [Parameter(Mandatory)] [string]$Board,
    [Parameter(Mandatory)] [string]$NetName,
    [Parameter(Mandatory)] [ValidateCount(2,2)] [string[]]$Start,
    [Parameter(Mandatory)] [ValidateCount(2,2)] [string[]]$Via,
    [Parameter(Mandatory)] [ValidateCount(2,2)] [string[]]$End,
    [Parameter(Mandatory)] [string]$Plan,
    [string]$Width = '0.25mm',
    [string]$Size = '0.7mm',
    [string]$Drill = '0.3mm',
    [string]$Pcb = 'pcb'
)
$ErrorActionPreference = 'Stop'
function Invoke-PcbRequest {
    $response = & $Pcb @args --json --non-interactive
    if ($LASTEXITCODE -ne 0) { throw ($response -join [Environment]::NewLine) }
    return ($response | ConvertFrom-Json)
}
$schema = Invoke-PcbRequest schema
if ($schema.data.core -ne '0.0.1.0' -or 'addVia' -notin $schema.data.operations) { throw 'Incompatible core' }
$state = Invoke-PcbRequest inspect --board $Board
if (!$state.data.routingEnabled) { throw 'This board does not support routing' }
$matchesByName = @($state.data.nets | Where-Object { $_.name -ceq $NetName -and $_.id -ne '0' })
if ($matchesByName.Count -ne 1) { throw "Missing or ambiguous net $NetName" }
$net = $matchesByName[0].id
$ops = @(
    @{op='addTrack'; layer='F.Cu'; net=$net; start=$Start; end=$Via; width=$Width}
    @{op='addVia'; net=$net; position=$Via; size=$Size; drill=$Drill}
    @{op='addTrack'; layer='B.Cu'; net=$net; start=$Via; end=$End; width=$Width}
)
$payload = @{baseRevision=$state.revision; boardId=$state.data.boardId; operations=$ops} | ConvertTo-Json -Depth 6 -Compress
$result = $payload | & $Pcb plan --board $Board --input - --output $Plan --json --non-interactive
if ($LASTEXITCODE -ne 0) { throw ($result -join [Environment]::NewLine) }
(Invoke-PcbRequest diff --board $Board --input $Plan) | ConvertTo-Json -Depth 12
