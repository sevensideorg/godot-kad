# Check the actual executable headers, including the exported Godot template.
function Assert-BinaryTarget([string]$File, [string]$Target, [string]$Architecture) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($File))
    try {
        if ($Target -eq 'windows') {
            if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Missing MZ header in $File" }
            $reader.BaseStream.Position = 0x3c
            $reader.BaseStream.Position = $reader.ReadUInt32()
            if ($reader.ReadUInt32() -ne 0x4550) { throw "Missing PE header in $File" }
            $expected = if ($Architecture -eq 'arm64') {0xaa64} else {0x8664}
        } else {
            if ($reader.ReadUInt32() -ne 0x464c457f -or $reader.ReadUInt16() -ne 0x0102) { throw "Expected little-endian ELF64 in $File" }
            $reader.BaseStream.Position = 18
            $expected = if ($Architecture -eq 'arm64') {183} else {62}
        }
        if ($reader.ReadUInt16() -ne $expected) { throw "Expected $Target $Architecture in $File" }
    } finally {
        $reader.Dispose()
    }
}

function Assert-ExternalLocation([string]$Path) {
    $relative = [IO.Path]::GetRelativePath($PSScriptRoot,$Path)
    if (![IO.Path]::IsPathRooted($relative) -and $relative -notmatch '^\.\.([\\/]|$)') {
        throw 'Use a separate directory outside the extracted bundle'
    }
}

function Get-BundleFiles([string]$Directory, [string]$Target, [string]$Architecture) {
    $binaries = if ($Target -eq 'windows') { 'PCB Studio.exe','pcb.exe','pcb-core.exe' }
        else { $(if ($Architecture -eq 'arm64') {'PCB Studio.arm64'} else {'PCB Studio.x86_64'}),'pcb','pcb-core' }
    foreach ($name in $binaries) {
        Assert-BinaryTarget (Join-Path $Directory $name) $Target $Architecture
    }
    $files = [ordered]@{}
    foreach ($file in (Get-ChildItem -LiteralPath $Directory -Force -Recurse | Sort-Object FullName)) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked file in bundle: $file" }
        $name = [IO.Path]::GetRelativePath($Directory,$file.FullName).Replace('\','/')
        if ($file.PSIsContainer -or $name -eq 'bundle.json') { continue }
        $files[$name] = (Get-FileHash -LiteralPath $file.FullName).Hash
    }
    foreach ($name in 'PCB Studio.pck','orbit.kicad_pcb','install.ps1','bundle.ps1','acceptance.ps1') {
        if (!$files.Contains($name)) { throw "Missing $name" }
    }
    return $files
}

function Test-Bundle([string]$Directory, [string]$Id) {
    $manifest = Join-Path $Directory 'bundle.json'
    if ((Get-FileHash -LiteralPath $manifest).Hash -ne $Id) { throw 'Bundle manifest changed' }
    $meta = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -AsHashtable
    if ($meta.platform -notin 'windows','linux' -or $meta.architecture -notin 'arm64','x64') { throw 'Invalid platform' }
    $actual = Get-BundleFiles $Directory $meta.platform $meta.architecture
    if ($meta.files.Count -ne $actual.Count) { throw 'Incomplete or unexpected bundle files' }
    foreach ($file in $actual.Keys) {
        if ($actual[$file] -ne $meta.files[$file]) { throw "File verification failed: $file" }
    }
    return $meta
}
