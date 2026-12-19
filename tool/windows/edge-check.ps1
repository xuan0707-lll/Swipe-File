param([Parameter(Mandatory)] [string] $Zip)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead((Resolve-Path $Zip).Path)
try {
    if ($archive.Entries.FullName -match '\\') { throw 'Backslash in portable ZIP' }
    foreach ($dll in 'vcruntime140','vcruntime140_1','msvcp140') {
        if (!$archive.GetEntry("InspirationNext/$dll.dll").Length) { throw "Missing $dll" }
    }
} finally { $archive.Dispose() }

$work = Join-Path $env:RUNNER_TEMP ("edge " + [char]0x7075 + [guid]::NewGuid())
$old = "$work\app"
$src = "$work\stage"
$lock = "$old.old\locked.txt"
$exe = 'where.exe'
New-Item -Type Directory -Path $old,"$old.old",$src | Out-Null
$held = [IO.File]::Create($lock)
try {
    Copy-Item "$env:SystemRoot\System32\$exe" $old
    Copy-Item "$env:SystemRoot\System32\$exe" $src
    Set-Content "$src\v2" 'new'
    function CheckSwap {
        & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PSScriptRoot\updater.ps1" -WaitPid 2147483646 -Target $old -Source $src -Exe $exe
        if (!(Test-Path -LiteralPath "$old\v2") -or !(Test-Path $lock)) { throw 'Lost version or backup' }
    }
    CheckSwap
    if ($LASTEXITCODE -ne 0) { throw 'Locked old backup broke update' }
    New-Item -Type Directory -Path $src | Out-Null
    CheckSwap
    if ($LASTEXITCODE -ne 1) { throw 'Missing executable did not roll back' }
    $global:LASTEXITCODE = 0
} finally {
    $held.Dispose()
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
