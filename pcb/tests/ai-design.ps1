#requires -Version 7.3
param([string]$Pcb = 'pcb', [Parameter(Mandatory)][string]$Directory, [switch]$Render)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$templates = "$PSScriptRoot/../skills/pcb-cli/templates"
$null = New-Item -ItemType Directory $Directory
$board = & "$templates/led-board.ps1" -Pcb $Pcb -Directory $Directory
. "$templates/session.ps1"
$source = (Get-FileHash $board).Hash
$intent = "$templates/led.intent.json"
$parts = (Invoke-BoardCommand schematic).symbols
$led = $parts | Where-Object ref -eq D1
$r = $parts | Where-Object ref -eq R1
function Set-Indicator($Cathode, $Anode, $Position) {
    Submit-BoardEdits @(foreach ($pin in $led.pins) {
        @{op='assignPadNet';id=$pin.pads[0];net=($pin.label -eq 'K' ? $Cathode : $Anode)}
    })
    Submit-BoardEdits @(@{op='moveSymbol';id=$led.id;position=@($Position | ForEach-Object { "${_}nm" })})
}
function Test-Image($View, $Name) {
    $path = Join-Path $Directory "$Name.png"
    $image = Invoke-BoardCommand render --view $View --revision $rev --output $path @args
    if (!$image.dirty -or $image.view -ne $View -or $image.width -le 0 -or !(Test-Path $path)) { throw $Name }
    $image
}
# Passive pins can be reversed without an ERC warning.
Set-Indicator '2' '3' $r.position
$rev = (& $Pcb inspect --board $board --json | ConvertFrom-Json).revision
$wrong = Invoke-BoardCommand verify --input $intent --revision $rev
if ($wrong.matches -or $wrong.ercFindings.Count -or ($wrong.findings.net -join ',') -ne 'GND,LED_A') { throw 'Missed reversed LED' }
if ($Render) {
    $hits = (Test-Image schematic overlap).textOverlaps
    if ($hits.ids -notcontains $led.id -or $hits.ids -notcontains $r.id) { throw 'Missed overlapping text' }
}
Set-Indicator '3' '2' @('142240000', $led.position[1])
$rev = (& $Pcb inspect --board $board --json | ConvertFrom-Json).revision
if ($Render) {
    if ((Test-Image schematic schematic).textOverlaps.Count) { throw 'Unexpected overlap' }
    $focus = Test-Image schematic focus --focus $led.id
    $center = ($focus.targets | Where-Object id -eq $led.id).centerPx
    if ($center[0] -ne $focus.width/2 -or $center[1] -ne $focus.height/2) { throw 'Symbol off center' }
    if ((Test-Image pcb pcb).pixelsPerMm -le 0) { throw 'Missing scale' }
    $view = Test-Image '3d' assembly --focus D1 --angle iso
    if (!$view.simplified -or !$view.camera -or $view.focus -ne $led.id) { throw 'Unexpected 3D focus' }
}
if ((Get-FileHash $board).Hash -ne $source) { throw 'Unexpected source write' }
if (!(Invoke-BoardCommand verify --input $intent --revision $rev).matches -or (Invoke-BoardCommand drc).findings.Count) { throw 'Repair failed' }
$null = Invoke-BoardCommand save --revision $rev
$board = (Copy-Item $board (Join-Path $Directory 'reopen.kicad_pcb') -PassThru).FullName
$check = Invoke-BoardCommand verify --input $intent
if (!$check.matches -or $check.ercFindings.Count) { throw 'Round trip failed' }
Write-Host "LED polarity and round trip passed. Render = $Render"
