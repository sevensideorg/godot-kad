#requires -Version 7.3
# Run from an extracted test bundle. Only writes inside a new, private test folder.
param([Parameter(Mandatory)][string]$Work)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/bundle.ps1"
$Work = [IO.Path]::GetFullPath($Work)
Assert-ExternalLocation $Work
if (Test-Path -LiteralPath $Work) { throw 'Choose a new test directory' }
$root = Join-Path $Work 'Installed'
$old = Join-Path $Work 'Previous'
$installer = Join-Path $PSScriptRoot 'install.ps1'
$timer = [Diagnostics.Stopwatch]::StartNew()
$null = & $installer -Action Verify
$null = New-Item -ItemType Directory -Path $Work
# Simulate a second build with the same public version, without altering a binary.
Copy-Item -LiteralPath $PSScriptRoot -Destination $old -Recurse
$manifest = Get-Content -LiteralPath "$old/bundle.json" -Raw | ConvertFrom-Json -AsHashtable
$manifest['testGeneration'] = 1
$manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$old/bundle.json"
$first = & "$old/install.ps1" -Root $root
if ((& "$old/install.ps1" -Root $root) -ne $first) { throw 'Non-idempotent install' }
$board = Join-Path $Work 'Trial board.kicad_pcb'
Copy-Item -LiteralPath "$first/orbit.kicad_pcb" -Destination $board
$hash = (Get-FileHash -LiteralPath $board).Hash
$cli = if ($IsWindows) {'pcb.exe'} else {'pcb'}
$fp = (& "$first/$cli" query --board $board --filter U1 --limit 1 --json | ConvertFrom-Json).data.items[0]
$plan = @{baseRevision=0; operations=@(@{op='move'; id=$fp.id; x='37mm'; y='20mm'})} | ConvertTo-Json
$tx = Join-Path $Work 'plan.json'
$null = $plan | & "$first/$cli" plan --input - --output $tx --board $board --json
$edit = & "$first/$cli" apply --input $tx --board $board --json | ConvertFrom-Json
if ($edit.revision -ne 1) { throw 'Edit was not committed' }

Add-Content -LiteralPath "$old/README.md" -Value 'test damage'
$rejected = $false
try { $null = & "$old/install.ps1" -Root $root } catch { $rejected = $_.Exception.Message -like '*verification failed*' }
if (!$rejected -or (& $installer -Root $root -Action Path) -ne $first) { throw 'Damaged update was not rejected' }
$second = & $installer -Root $root
if ($first -eq $second) { throw 'Update did not switch builds' }
$copy = Join-Path $Work 'Recovered.kicad_pcb'
$recovered = & "$second/$cli" recover --board $board --output $copy --json | ConvertFrom-Json
if ($recovered.revision -ne 1 -or !(Select-String -LiteralPath $copy -SimpleMatch '(at 37 20)' -Quiet)) { throw 'Recovery failed' }
if ((& "$root/PCB Studio.ps1" -Rollback) -ne $first) { throw 'Rollback failed' }
$txId = (Get-Content -Raw -LiteralPath $tx | ConvertFrom-Json).transaction
$null = & "$first/$cli" undo --transaction $txId --revision 1 --board $board --json
$null = & "$first/$cli" save --revision 2 --board $board --json
if ((Get-FileHash -LiteralPath $board).Hash -ne $hash) { throw 'Board changed after rollback' }
if ((& $installer -Root $root) -ne $second) { throw 'Reactivation failed' }
$app = if ($IsWindows) {'PCB Studio.exe'} elseif ($manifest.architecture -eq 'arm64') {'PCB Studio.arm64'} else {'PCB Studio.x86_64'}
$gui = Start-Process -FilePath "$second/$app" -ArgumentList '--headless','--','--smoke' -PassThru -RedirectStandardOutput "$Work/gui.log" -RedirectStandardError "$Work/gui-errors.log"
if (!$gui.WaitForExit(60000)) { $gui.Kill(); throw 'GUI timed out' }
if ($gui.ExitCode -ne 0 -or (Select-String -LiteralPath "$Work/gui-errors.log" -Pattern 'ERROR:' -Quiet)) { throw 'GUI smoke failed' }
$record = [ordered]@{
    platform=$manifest.platform; architecture=$manifest.architecture; version=$manifest.version
    os=[Runtime.InteropServices.RuntimeInformation]::OSDescription; osBuild=[Environment]::OSVersion.Version.Build
    bundleSha256=(Split-Path $second -Leaf); checkedAt=[DateTime]::UtcNow.ToString('o')
    seconds=[math]::Round($timer.Elapsed.TotalSeconds,2); result='PASS'
    checks=@('install','repeat install','reject damage','same-version update','recover','rollback','undo','headless GUI')
}
$record | ConvertTo-Json | Set-Content -LiteralPath "$Work/acceptance.json"
$record | ConvertTo-Json
