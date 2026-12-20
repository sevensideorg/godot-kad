#requires -Version 7.3
# Read-only review of one test run, two extracted packages and a fabrication set.
param(
    [Parameter(Mandatory)][string]$Board,
    [Parameter(Mandatory)][string]$Fabrication,
    [Parameter(Mandatory)][string]$Bundles,
    [Parameter(Mandatory)][string]$Evidence,
    [string]$Pcb = "$PSScriptRoot/../out/pcb$(if ($IsWindows) {'.exe'})"
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. "$PSScriptRoot/bundle.ps1"
function Read-Record([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) { Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json }
}
$issues = @()
$version = (& $Pcb version --json | ConvertFrom-Json).data.cli
$tests = Read-Record "$Evidence/tests.json"
$core = Join-Path (Split-Path (Resolve-Path $Pcb)) "pcb-core$(if ($IsWindows) {'.exe'})"
if ($tests.result -ne 'PASS' -or $tests.cli -ne (Get-FileHash $Pcb).Hash -or $tests.core -ne (Get-FileHash $core).Hash) {
    $issues += 'Full regression evidence missing or mismatched'
}
$ids = [ordered]@{}
foreach ($cpu in 'x64','arm64') {
    $path = Join-Path $Bundles $cpu
    $id = (Get-FileHash -LiteralPath "$path/bundle.json").Hash
    $ids[$cpu] = $id
    $meta = Test-Bundle $path $id
    if ($meta.platform -ne 'windows' -or $meta.architecture -ne $cpu -or $meta.version -ne $version) {
        throw "Unexpected package for Windows $cpu"
    }
    $run = Read-Record "$Evidence/$cpu/acceptance.json"
    $device = Read-Record "$Evidence/$cpu/device.json"
    if ($run.result -ne 'PASS' -or $run.platform -ne 'windows' -or $run.architecture -ne $cpu -or
        $run.bundleSha256 -ne $id -or $run.osBuild -lt 22000) {
        $issues += "Windows $cpu installation test missing or mismatched"
    }
    if (!$device.tester -or !$device.machine -or !$device.checkedAt -or $device.bundleSha256 -ne $id -or
        $device.interactive -isnot [bool] -or !$device.interactive -or $device.crashRecovery -isnot [bool] -or !$device.crashRecovery) {
        $issues += "Windows $cpu physical device evidence missing or incomplete"
    }
}
$plots = (& $Pcb plots --board $Board --directory $Fabrication --json | ConvertFrom-Json).data
$issues += $plots.issues
$manifest = Read-Record "$Fabrication/manifest.json"
if (!$manifest) { throw 'Missing fabrication manifest' }
$hash = (Get-FileHash -LiteralPath "$Fabrication/manifest.json").Hash
$erc = Read-Record "$Fabrication/erc.json"
if ($manifest.dirty -or !$erc.sheets.Count -or $erc.sheets.violations.Count -or
    'erc' -notin $manifest.files.kind -or 'pos' -notin $manifest.files.kind -or 'bom' -notin $manifest.files.kind) {
    $issues += 'Review saved state, ERC, parts list and placement output'
}
$sample = Read-Record "$Evidence/prototype.json"
if ($sample.manifestSha256 -ne $hash -or !$sample.tester -or !$sample.checkedAt -or !$sample.serial -or
    !$sample.fabricatorReview -or !$sample.orderApproval -or !$sample.inspection -or
    [Type]::GetTypeCode($sample.volts?.GetType()) -notin 'Int64','Double' -or $sample.volts -le 0 -or
    [Type]::GetTypeCode($sample.milliamps?.GetType()) -notin 'Int64','Double' -or $sample.milliamps -le 0 -or
    $sample.result -ne 'PASS') {
    $issues += 'Prototype evidence missing, incomplete or for another fabrication set'
}
[ordered]@{
    decision=if ($issues.Count) {'HOLD'} else {'READY_FOR_REVIEW'}
    version=$version; bundles=$ids; manifestSha256=$hash; issues=$issues
} | ConvertTo-Json -Depth 4
if ($issues.Count) { exit 1 }
