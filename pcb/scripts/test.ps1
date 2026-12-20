#requires -Version 7.3
param([string]$Godot = 'godot', [switch]$NativeOnly)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
$oldCli = $env:PCB_CLI
Push-Location $root
try {
    $env:PCB_CLI = Join-Path $root $(if ($IsWindows) {'out/pcb.exe'} else {'out/pcb'})
    # Keep the public preview version fixed until release. The broker protocol
    # and the JSON API have independent compatibility numbers.
    $expected = '0.0.1.0'
    $version = & $env:PCB_CLI version --json | ConvertFrom-Json
    $schema = & $env:PCB_CLI schema --json | ConvertFrom-Json
    if ($version.data.cli -ne $expected -or $schema.data.core -ne $expected -or !$schema.data.routingGuides) {
        throw 'Unexpected CLI or core build'
    }
    if (!(Select-String -Quiet -SimpleMatch -Path desktop/project.godot -Pattern "config/version=`"$expected`"")) {
        throw 'Unexpected desktop version'
    }
    foreach ($key in 'file_version','product_version') {
        $matchesFound = Select-String -SimpleMatch -Path desktop/export_presets.cfg -Pattern "application/$key=`"$expected`""
        if ($matchesFound.Count -ne 2) { throw "Check Windows $key for both architectures" }
    }
    go -C cli vet ./...
    go -C cli test -count=1 -v ./...
    $id = [guid]::NewGuid().ToString('N')
    $board = Join-Path $root "out/$id.kicad_pcb"
    Copy-Item tests/fixtures/orbit.kicad_pcb $board
    & ./skills/pcb-cli/templates/move-one.ps1 -Pcb $env:PCB_CLI -Board $board -Reference U2 -Plan "out/$id.json" -Apply
    $state = & $env:PCB_CLI query --filter U2 --board $board --json | ConvertFrom-Json
    if ($state.data.items[0].position[0] -ne '19000000') { throw 'Unexpected skill result' }
    $baseline = & ./skills/pcb-cli/templates/check-drc.ps1 -Pcb $env:PCB_CLI -Board $board -Report "out/$id-before.json" | ConvertFrom-Json
    $repeat = & ./skills/pcb-cli/templates/check-drc.ps1 -Pcb $env:PCB_CLI -Board $board -Report "out/$id-after.json" -Baseline "out/$id-before.json" | ConvertFrom-Json
    if ($baseline.counts.unconnected -eq 0 -or $repeat.new.Count -ne 0 -or $repeat.existing.Count -eq 0 -or $repeat.resolved.Count -ne 0) { throw 'Unexpected DRC comparison' }
    $review = & ./skills/pcb-cli/templates/plan-placement.ps1 -Pcb $env:PCB_CLI -Board $board -Reference U2,U3 -Operation rotate -Plan "out/$id-placement.json" | ConvertFrom-Json
    if ($review.data.changes.Count -ne 2 -or $review.data.changes[0].afterPose.angle -ne '90') { throw 'Unexpected placement diff' }
    $arrange = & ./skills/pcb-cli/templates/plan-placement.ps1 -Pcb $env:PCB_CLI -Board $board -Reference U2,U3,U1 -Operation align -Axis y -Plan "out/$id-align.json" | ConvertFrom-Json
    if ($arrange.data.changes.Count -ne 2 -or $arrange.data.changes[0].after[1] -ne '20000000') { throw 'Unexpected alignment' }
    $pitch = & ./skills/pcb-cli/templates/plan-placement.ps1 -Pcb $env:PCB_CLI -Board $board -Reference U2,U3,U1 -Operation distribute -Axis x -Pitch 15mm -Plan "out/$id-pitch.json" | ConvertFrom-Json
    if ($pitch.data.changes[0].after[0] -ne '21000000') { throw 'Unexpected pitch' }
    $route = & ./skills/pcb-cli/templates/plan-route.ps1 -Pcb $env:PCB_CLI -Board $board -NetName '+3V3' -Start 6mm,7mm -Via 12mm,7mm -End 15mm,10mm -Plan "out/$id-route.json" | ConvertFrom-Json
    if ($route.data.changes.Count -ne 3 -or $route.data.changes[1].afterCopper.drill -ne '300000' -or $route.data.changes[2].afterCopper.layer -ne 'B.Cu') { throw 'Unexpected routing diff' }
    $doctor = & $env:PCB_CLI doctor --json | ConvertFrom-Json
    if ($doctor.data.kicadCli.exports.drill) {
        $manifest = & ./skills/pcb-cli/templates/export-board.ps1 -Pcb $env:PCB_CLI -Board $board -OutputDirectory "out/$id-fab" -Format drill | ConvertFrom-Json
        if ($manifest.files.Count -ne 2 -or !$manifest.dirty) { throw 'Unexpected drill export' }
    }
    if (!$NativeOnly) {
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/shared.gd') -- (Join-Path $root "out/$id-shared-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/batch.gd') -- (Join-Path $root "out/$id-batch-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/routing.gd') -- (Join-Path $root "out/$id-routing-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/zones.gd') -- (Join-Path $root "out/$id-zones-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/edges.gd') -- (Join-Path $root "out/$id-edges-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/silk.gd') -- (Join-Path $root "out/$id-silk-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/parts.gd') -- (Join-Path $root "out/$id-parts-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/nets.gd') -- (Join-Path $root "out/$id-nets-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/projects.gd') -- --projects-test (Join-Path $root "out/$id-projects-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/guides.gd') -- (Join-Path $root "out/$id-guides-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/drc.gd') -- (Join-Path $root "out/$id-drc-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/preview.gd') -- (Join-Path $root "out/$id-preview-test.kicad_pcb")
        & $Godot --headless --path desktop --script (Join-Path $root 'tests/export.gd') -- (Join-Path $root "out/$id-export-test.kicad_pcb")
    }
} finally {
    $env:PCB_CLI = $oldCli
    Pop-Location
}
