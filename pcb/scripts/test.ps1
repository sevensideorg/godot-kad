#requires -Version 7.3
param([string]$Godot = 'godot', [switch]$NativeOnly, [string]$Evidence)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot
function Invoke-GodotTest {
    $log = @(& $Godot @args 2>&1)
    $log | Write-Output
    if ($log -match 'SCRIPT ERROR:') { throw 'Godot reported a runtime script error' }
}
$oldCli = $env:PCB_CLI
$features = 'PCB_TEST_REFILL','PCB_TEST_LARGE','PCB_TEST_REVIEW'
$original = @{}
if ($Evidence) {
    if ($NativeOnly) { throw 'Release verification requires GUI tests' }
    $Evidence = [IO.Path]::GetFullPath($Evidence)
    $null = [IO.Directory]::CreateDirectory($Evidence)
    @{result='INCOMPLETE'} | ConvertTo-Json | Set-Content -LiteralPath "$Evidence/tests.json"
}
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
    if ($Evidence) {
        foreach ($key in $features) {
            $original[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key,'1')
        }
        $caps = (& $env:PCB_CLI doctor --json | ConvertFrom-Json).data.kicadCli
        if (!$caps.drc -or !$caps.exports.gerber -or !$caps.exports.drill -or !$caps.exports.pos -or !$caps.exports.step) {
            throw 'Release verification requires KiCad 9 DRC and fabrication tools'
        }
    }
    go -C cli vet ./...
    go -C cli test -count=1 -v ./...
    $id = [guid]::NewGuid().ToString('N')
    & ./tests/ai-design.ps1 -Pcb $env:PCB_CLI -Directory (Join-Path $root "out/$id-ai") -Render:($env:PCB_TEST_RENDER -eq '1')
    if ($env:PCB_TEST_REVIEW -eq "1") { & ./tests/assets.ps1 -Pcb $env:PCB_CLI -Directory (Join-Path $root "out/$id-parts") -Render:($env:PCB_TEST_RENDER -eq "1") }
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
    if ($doctor.data.kicadCli.exports.pos -and $doctor.data.kicadCli.drc -and $doctor.data.kicadCli.exports.gerber) {
        $demo = & ./skills/pcb-cli/templates/led-board.ps1 -Pcb $env:PCB_CLI -Directory (Join-Path $root 'out') -Name "Beacon-$id" -Fabrication -Hierarchy -Layers 4
        $bundle = Join-Path (Split-Path $demo) 'fabrication'
        $erc = Get-Content -Raw (Join-Path $bundle 'erc.json') | ConvertFrom-Json
        $manifest = Get-Content -Raw (Join-Path $bundle 'manifest.json') | ConvertFrom-Json
        if ($manifest.gerberLayers -notcontains 'In2.Cu') { throw 'Expected four-layer LED example' }
        if ($erc.sheets.Count -ne 3 -or $erc.sheets.violations.Count -or $manifest.warnings.Count) { throw 'Unexpected findings on LED board' }
        foreach ($kind in 'bom','pos') {
            $items = Import-Csv (Join-Path $bundle "Beacon-$id-$kind.csv")
            if ($items.Count -ne 3) { throw "Expected three $kind rows" }
        }
        $target = (& $env:PCB_CLI new --directory out --name "Import-$id" --json | ConvertFrom-Json).data.board
        $sheet = Join-Path $bundle "Beacon-$id.kicad_sch"
        $plan = "out/$id-import.json"
        $preview = & $env:PCB_CLI sync --input $sheet --board $target --output $plan --json | ConvertFrom-Json
        if ($preview.data.changes.Count -ne 14 -or $preview.revision -ne 0) { throw 'Expected 2 child sheets, 3 parts, 3 nets and 6 pads' }
        $null = & $env:PCB_CLI apply --input $plan --board $target --json
        $imported = & $env:PCB_CLI schematic --board $target --json | ConvertFrom-Json
        if ($imported.data.sheets.PSObject.Properties.Name.Count -ne 2) { throw 'Expected two child sheets' }
        $repeat = & $env:PCB_CLI sync --input $sheet --board $target --json | ConvertFrom-Json
        if (!$repeat.data.unchanged -or $repeat.revision -ne 1) { throw 'Import changed connections' }
        $null = & $env:PCB_CLI undo --board $target --revision 1 --transaction $preview.data.plan.transaction --json
        $empty = & $env:PCB_CLI inspect --board $target --json | ConvertFrom-Json
        if ($empty.data.dirty -or $empty.data.footprints.Count) { throw 'Incomplete schematic undo' }
        Write-Host 'LED schematic to assembly files: PASS'
        if (!$NativeOnly) {
            Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/sync.gd') '--' (Join-Path $root "out/$id-sync-test.kicad_pcb") $demo $sheet
            if ($env:PCB_TEST_RENDER -eq '1') {
                $image = Join-Path $root "out/$id-handoff.png"
                & $env:PCB_CLI render --board $demo --revision $manifest.revision --view pcb --output $image --json | Set-Content -LiteralPath "$image.json"
                Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/ai_handoff.gd') '--' (Join-Path $root "out/$id-handoff-test.kicad_pcb") $demo "$image.json"
            }
        }
    }
    if (!$NativeOnly) {
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/display.gd')
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/shared.gd') '--' (Join-Path $root "out/$id-shared-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/workspace.gd') '--' (Join-Path $root "out/$id-workspace-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/geometry.gd') '--' (Join-Path $root "out/$id-geometry-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/connectivity.gd') '--' (Join-Path $root "out/$id-connectivity-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/hierarchy.gd') '--' (Join-Path $root "out/$id-hierarchy-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/authoring.gd') '--' (Join-Path $root "out/$id-authoring-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/batch.gd') '--' (Join-Path $root "out/$id-batch-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/stackup.gd') '--' (Join-Path $root "out/$id-stackup-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/routing.gd') '--' (Join-Path $root "out/$id-routing-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/zones.gd') '--' (Join-Path $root "out/$id-zones-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/edges.gd') '--' (Join-Path $root "out/$id-edges-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/silk.gd') '--' (Join-Path $root "out/$id-silk-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/circuit.gd') '--' (Join-Path $root "out/$id-circuit-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/parts.gd') '--' (Join-Path $root "out/$id-parts-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/nets.gd') '--' (Join-Path $root "out/$id-nets-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/projects.gd') '--' --projects-test (Join-Path $root "out/$id-projects-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/guides.gd') '--' (Join-Path $root "out/$id-guides-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/drc.gd') '--' (Join-Path $root "out/$id-drc-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/preview.gd') '--' (Join-Path $root "out/$id-preview-test.kicad_pcb")
        Invoke-GodotTest --headless --path desktop --script (Join-Path $root 'tests/export.gd') '--' (Join-Path $root "out/$id-export-test.kicad_pcb")
    }
    if ($Evidence) {
        $core = if ($IsWindows) {'out/pcb-core.exe'} else {'out/pcb-core'}
        @{result='PASS'; version=$expected; checkedAt=[DateTime]::UtcNow.ToString('o')
          cli=(Get-FileHash $env:PCB_CLI).Hash; core=(Get-FileHash $core).Hash} |
            ConvertTo-Json | Set-Content -LiteralPath "$Evidence/tests.json"
    }
} finally {
    foreach ($key in $original.Keys) { [Environment]::SetEnvironmentVariable($key,$original[$key]) }
    $env:PCB_CLI = $oldCli
    Pop-Location
}
