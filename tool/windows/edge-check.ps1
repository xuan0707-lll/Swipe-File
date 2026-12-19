param([Parameter(Mandatory)] [string] $Zip)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$path = (Resolve-Path -LiteralPath $Zip).Path
$archive = [IO.Compression.ZipFile]::OpenRead($path)
try {
    if ($archive.Entries.FullName -match '\\') { throw 'Backslash in portable ZIP' }
    foreach ($dll in 'vcruntime140','vcruntime140_1','msvcp140') {
        if (!$archive.GetEntry("InspirationNext/$dll.dll").Length) { throw "Missing $dll" }
    }
    if (!$archive.GetEntry('InspirationNext/portable-files.json').Length) { throw 'No portable inventory' }
} finally { $archive.Dispose() }

$work = Join-Path $env:RUNNER_TEMP ("edge " + [char]0x7075 + [guid]::NewGuid())
$old = "$work\app"
$src = "$work\stage"
$lock = "$old\InspirationNext.old\locked.txt"
$exe = 'inspiration_next.exe'
$homeBefore = $env:INSPIRATION_HOME
$env:INSPIRATION_HOME = "$work\home"
New-Item -Type Directory -Path (Split-Path -Parent $lock) -Force | Out-Null
$held = [IO.File]::Create($lock)
try {
    function MockApp([string] $folder) {
        [IO.Compression.ZipFile]::ExtractToDirectory($path, $folder)
        $bundle = Join-Path $folder 'InspirationNext'
        # A real process that returns immediately without sending a receipt.
        Copy-Item -LiteralPath "$env:SystemRoot\System32\where.exe" -Destination "$bundle\$exe" -Force
        $manifest = Join-Path $bundle 'portable-files.json'
        $items = [IO.File]::ReadAllText($manifest) | ConvertFrom-Json
        $items.$exe = (Get-FileHash -LiteralPath "$bundle\$exe").Hash
        [IO.File]::WriteAllText($manifest, ($items | ConvertTo-Json -Compress))
    }
    MockApp $old
    MockApp $src
    $old = Join-Path $old 'InspirationNext'
    $src = Join-Path $src 'InspirationNext'
    $sentinel = Join-Path $old 'private-note.md'
    $marker = Join-Path $src 'new-version'
    Set-Content -LiteralPath $marker -Encoding ascii -Value 'new'
    $inventory = Join-Path $src 'portable-files.json'
    $files = [IO.File]::ReadAllText($inventory) | ConvertFrom-Json
    $files | Add-Member -NotePropertyName 'new-version' -NotePropertyValue (Get-FileHash -LiteralPath $marker).Hash
    [IO.File]::WriteAllText($inventory, ($files | ConvertTo-Json -Compress))

    function RefuseOrRollback([string] $expected) {
        $out = & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PSScriptRoot\updater.ps1" -Handshake -WaitPid 2147483646 -Target $old -Source $src -Exe $exe
        if ($LASTEXITCODE -ne 1 -or @($out)[0] -ne $expected) {
            throw "Expected $expected, got $out, exit $LASTEXITCODE"
        }
        if (!(Test-Path -LiteralPath "$old\$exe") -or !(Test-Path -LiteralPath $marker) -or
            (Test-Path -LiteralPath "$old\new-version") -or !(Test-Path -LiteralPath $lock)) {
            throw 'Lost prior installation or backup'
        }
    }
    Set-Content -LiteralPath $sentinel -Value 'keep'
    RefuseOrRollback 'UNSAFE'
    if ((Get-Content -Raw -LiteralPath $sentinel).Trim() -ne 'keep') { throw 'Lost private note' }
    Remove-Item -LiteralPath $sentinel
    # A modified file still fails when the file name is present and valid.
    $checkedAsset = Join-Path $src 'BrowserExtension\manifest.json'
    $bytes = [IO.File]::ReadAllBytes($checkedAsset)
    [IO.File]::AppendAllText($checkedAsset,' ')
    RefuseOrRollback 'INVALID'
    [IO.File]::WriteAllBytes($checkedAsset, $bytes)
    $env:INSPIRATION_HOME = "$old\library"
    RefuseOrRollback 'UNSAFE'
    $env:INSPIRATION_HOME = "$work\home"
    Move-Item -LiteralPath "$old\portable-files.json" -Destination "$work\legacy"
    RefuseOrRollback 'UNSAFE'
    Move-Item -LiteralPath "$work\legacy" -Destination "$old\portable-files.json"
    Move-Item -LiteralPath "$src\data\app.so" -Destination "$work\aot"
    RefuseOrRollback 'INVALID'
    Move-Item -LiteralPath "$work\aot" -Destination "$src\data\app.so"
    RefuseOrRollback 'READY'
    if (!(Select-String -LiteralPath "$env:TEMP\inspiration-update.log" -SimpleMatch 'New app exited before confirming startup')) {
        throw 'Early exit was not detected'
    }
    $global:LASTEXITCODE = 0
} finally {
    $held.Dispose()
    $env:INSPIRATION_HOME = $homeBefore
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
