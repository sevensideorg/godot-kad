#requires -Version 7.3
param(
    [Parameter(Mandatory)][string]$Cli,
    [Parameter(Mandatory)][string]$Notices
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$modules = Get-Content -Raw -LiteralPath "$Notices/modules.json" | ConvertFrom-Json -AsHashtable
$required = @('LICENSE.txt','COPYRIGHT.txt','AUTHORS.md','README.md','go.txt',
    'nlohmann-json.txt','Clipper2-LICENSE.txt','llvm-mingw.txt','mingw-w64.txt','gcc-runtime.txt',
    'nsis.txt','kicad-library.txt','CC0-1.0.txt','font-Inter.txt','font-DroidSans.txt') + @($modules.Values | ForEach-Object { $_ })
foreach ($name in $required | Select-Object -Unique) {
    $path = Join-Path $Notices $name
    if (!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -eq 0) {
        throw "Missing license notice: $name"
    }
}
$metadata = & go version -m $Cli
$count = 0
foreach ($line in $metadata) {
    if ($line -match '^\s*=>\s') { throw 'Review replacement module licensing before packaging' }
    if ($line -match '^\s*dep\s+(\S+)\s+(\S+)') {
        $key = "$($Matches[1])@$($Matches[2])"
        if (!$modules.ContainsKey($key)) { throw "Unreviewed dependency: $key" }
        $count++
    }
}
if (!$count) { throw 'No Go dependency metadata found in CLI' }
Write-Host "License notices verified for $count linked Go modules; native and asset inventory: licenses/README.md"
