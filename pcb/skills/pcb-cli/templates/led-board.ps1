#requires -Version 7.3
# Build a new, disposable 5 V indicator example. Never edit an existing board.
param([string]$Pcb = 'pcb', [Parameter(Mandatory)][string]$Directory, [string]$Name = 'Beacon', [switch]$Fabrication, [switch]$Hierarchy, [ValidateSet(2,4)][int]$Layers = 2)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$design = (& $Pcb new --directory $Directory --name $Name --layers $Layers --width 30mm --height 20mm --json | ConvertFrom-Json).data
$board = $design.board
function Invoke-BoardCommand {
    (& $Pcb @args --board $board --non-interactive --json | ConvertFrom-Json).data
}
function Submit-BoardEdits([array]$Operations) {
    $revision = (& $Pcb inspect --board $board --json | ConvertFrom-Json).revision
    $request = @{baseRevision=$revision; operations=$Operations} | ConvertTo-Json -Depth 12 -Compress
    $plan = ($request | & $Pcb plan --input - --board $board --json | ConvertFrom-Json).data.plan | ConvertTo-Json -Depth 16 -Compress
    $null = $plan | & $Pcb apply --input - --board $board --json
}
$parts = @(
    @{op='addFootprint';model='Connector 2';package='Starter:J_PinHeader_1x02';ref='J1';value='5V IN';position=@('6mm','10mm');symbol=@('38.1mm','50.8mm')}
    @{op='addFootprint';model='Resistor';package='Starter:R_0805';ref='R1';value='1k';position=@('15mm','10mm');symbol=@('88.9mm','50.8mm')}
    @{op='addFootprint';model='LED';package='Starter:D_LED_0805';ref='D1';value='Red LED';position=@('24mm','10mm');symbol=@('139.7mm','50.8mm')}
)
if ($Hierarchy) {
    $power = [guid]::NewGuid().ToString()
    $output = [guid]::NewGuid().ToString()
    $parts[1].sheet = $power
    $parts[2].sheet = $output
    $parts = @(
        @{op='setSheet';id=$power;parent='';name='Power'}
        @{op='setSheet';id=$output;parent=$power;name='Output'}
    ) + $parts
}
Submit-BoardEdits $parts
$pins = @{}
foreach ($part in (Invoke-BoardCommand schematic).symbols) {
    foreach ($pin in $part.pins) { $pins["$($part.ref).$($pin.number)"] = $pin.pads[0] }
    if ($part.ref -eq 'D1') { $led = $part.id }
}
# Cathode is pad 1. The connector supplies +5 V on pad 2 and GND on pad 1.
$ops = @()
foreach ($net in @(@('1','+5V','J1.2','R1.1'),@('2','LED_A','R1.2','D1.2'),@('3','GND','D1.1','J1.1'))) {
    $ops += @{op='addNet';id=$net[0];name=$net[1]}
    foreach ($pin in $net[2..3]) { $ops += @{op='assignPadNet';id=$pins[$pin];net=$net[0]} }
}
Submit-BoardEdits $ops
if ((Invoke-BoardCommand erc).findings.Count) { throw 'Check the LED circuit' }
Submit-BoardEdits @(@{op='setNetClass';id='Power';nets=@('+5V','GND');width='0.4mm';clearance='0.25mm';size='0.8mm';drill='0.4mm'})
Submit-BoardEdits @(@{op='rotate';id=$led;degrees='180'})
$ops = @()
$legs = @(
    @('1','7.27mm','10mm','14.05mm','10mm'),
    @('2','15.95mm','10mm','23.05mm','10mm'),
    @('3','4.73mm','10mm','4.73mm','15mm'),
    @('3','24.95mm','15mm','24.95mm','10mm')
)
if ($Layers -eq 4) {
    foreach ($x in '4.73mm','15mm','24.95mm') {
        $ops += @{op='addVia';net='3';position=@($x,'15mm');size='0.8mm';drill='0.4mm'}
    }
    $legs += ,@('3','4.73mm','15mm','15mm','15mm','In1.Cu')
    $legs += ,@('3','15mm','15mm','24.95mm','15mm','In2.Cu')
} else {
    $legs += ,@('3','4.73mm','15mm','24.95mm','15mm')
}
foreach ($leg in $legs) {
    $ops += @{op='addTrack';net=$leg[0];layer=($leg[5] ?? 'F.Cu');start=$leg[1..2];end=$leg[3..4];width=($leg[0] -eq '2' ? '0.25mm' : '0.4mm')}
}
$ops += @{op='addSilk';kind='text';layer='F.SilkS';position=@('15mm','4mm');text='BEACON   /   5V';height='1.4mm';width='0.2mm'}
Submit-BoardEdits $ops
if ((Invoke-BoardCommand drc).findings.Count) { throw 'Check LED routing' }
$revision = (& $Pcb inspect --board $board --json | ConvertFrom-Json).revision
$null = Invoke-BoardCommand save --revision $revision
if ($Fabrication) {
    $out = Join-Path $design.directory 'fabrication'
    $result = Invoke-BoardCommand export --format 'gerber,drill,bom,pos,schematic' --revision $revision --output $out --drc
    if ($result.stale -or $result.warnings.Count) { throw 'Review KiCad DRC before fabrication' }
}
$board
