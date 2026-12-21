#requires -Version 7.3
param([string]$Pcb='pcb', [Parameter(Mandatory)][string]$Directory, [switch]$Render)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
$templates="$PSScriptRoot/../skills/pcb-cli/templates"
$example="$PSScriptRoot/../skills/pcb-part-model/references/keyed.json"
$null=New-Item -ItemType Directory $Directory
$board=& "$templates/led-board.ps1" -Pcb $Pcb -Directory $Directory
. "$templates/session.ps1"
$root=Split-Path $board
$copy=Join-Path $root 'Reuse.kicad_pcb'
Copy-Item $board $copy
$before=Invoke-BoardCommand schematic
$part=$before.symbols | Where-Object ref -eq J1
$hash=(Get-FileHash $board).Hash
function Add-Asset($Spec) {
    ($Spec | ConvertTo-Json -Depth 20 | & $Pcb asset --input - --directory $root --json | ConvertFrom-Json).data
}
function Get-Connector {
    (Invoke-BoardCommand resolve).items | Where-Object ref -eq J1
}
$spec=Get-Content -Raw $example | ConvertFrom-Json
$measured=Add-Asset $spec
if (!$measured.solid) { throw 'Missing STEP' }
'{"J1":{"manufacturer":"Demo","mpn":"K2"}}' | Set-Content "$root/Beacon.parts.json"
$match=Get-Connector
if ($match.status -ne 'exact') { throw 'Exact match missed' }
if ($Render) {
    # Known-size synthetic top photograph. Pin centers are 2.54 mm apart.
    $top=Join-Path $root 'top.png'
    $null=& $Pcb render --view part --angle top --asset $measured.path --output $top --json
    $spec.version='1'
    $spec.source=@{kind='photo';reference='Synthetic scale test';file=$top;originPx=@(512,418);referencePx=@(@(334,418),@(691,418));lengthMm=2.54}
    $spec.estimated=@('height','housing')
    $spec.confirmed=@('pads')
    $spec.shapes=@(@{boundsPx=@(62,109,962,727);height=1.3},$spec.shapes[3])
    $draft=Add-Asset $spec
    if ($draft.solid -or [math]::Abs($draft.boundsMm[3]-3.2) -gt 0.01 -or (Test-Path "$root/assets/parts/keyed-2/1/model.step")) { throw 'Photo qualification or scale' }
    $null=& $Pcb render --view part --asset $draft.path --output "$root/draft.png" --json
    '{"J1":{"asset":"keyed-2/1"}}' | Set-Content "$root/Beacon.parts.json"
    if ((Get-Connector).status -ne 'provisional' -or (Invoke-BoardCommand models).meshes.PSObject.Properties.Name) { throw 'Preview contributed to interference check' }
    '{"J1":{"asset":"keyed-2/2"}}' | Set-Content "$root/Beacon.parts.json"
    foreach ($angle in 'iso','front','top') {
        $pic=Invoke-BoardCommand render --view part --focus J1 --angle $angle --output "$root/key-$angle.png"
        if ($pic.model.asset -ne 'keyed-2/2' -or $pic.padOverlay -ne ($angle -eq 'top')) { throw 'Wrong part rendering' }
    }
}
if ((Get-FileHash $board).Hash -ne $hash) { throw 'Lookup changed the board' }
Submit-BoardEdits @(@{op='setModel';id=$part.id;path=$match.step})
$after=Invoke-BoardCommand schematic
if (($before | ConvertTo-Json -Depth 20) -ne ($after | ConvertTo-Json -Depth 20)) { throw 'Model changed connectivity' }
if (!(Invoke-BoardCommand models).meshes.($part.id)) { throw 'Missing assigned geometry' }
if ($Render) {
    $scene=Invoke-BoardCommand render --view '3d' --output "$root/board.png"
    if ($scene.counts.assigned -ne 1) { throw '3D view missed the assigned model' }
}
$board=$copy
'{"J1":{"asset":"keyed-2/2"}}' | Set-Content "$root/Reuse.parts.json"
if ((Get-Connector).status -ne 'assigned') { throw 'Cross-board reuse failed' }
$spec=Get-Content -Raw $example | ConvertFrom-Json
$spec.id='step-import'
$spec.PSObject.Properties.Remove('shapes')
$spec.source=@{kind='step';file=(Join-Path $root $match.step);reference='Round trip'}
$imported=Add-Asset $spec
if ($imported.stepHash -ne $measured.stepHash) { throw 'STEP bytes changed' }
Write-Host "Part creation, resolution, STEP and reuse passed. Render = $Render"
