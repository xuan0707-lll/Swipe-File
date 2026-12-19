# Windows in-app updater, shipped in the portable zip and started (from a
# temporary copy) by the app after the new package passed its SHA-256 check.
# Waits for the app to exit, swaps the program folder, starts the new exe.
# User data lives in %LOCALAPPDATA% (or INSPIRATION_HOME) and is not touched.
param(
    [Parameter(Mandatory)] [int] $WaitPid,
    [Parameter(Mandatory)] [string] $Source,   # unpacked new program folder
    [Parameter(Mandatory)] [string] $Target,   # current program folder
    [Parameter(Mandatory)] [string] $Exe,      # exe file name inside the folder
    # One extra argument for the restarted app, base64 (UTF-8): a value that
    # starts with "-" would otherwise be parsed as a PowerShell parameter.
    [string] $ArgumentBase64 = ''
)
$ErrorActionPreference = 'Stop'
$log = Join-Path ([IO.Path]::GetTempPath()) 'inspiration-update.log'
function Log([string] $text) { Add-Content -Encoding utf8 -Path $log -Value "$(Get-Date -Format o) $text" }

$Arguments = if ($ArgumentBase64) {
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ArgumentBase64))
} else { '' }

function Launch([string] $folder) {
    $start = @{ FilePath = (Join-Path $folder $Exe); WorkingDirectory = $folder }
    if ($Arguments) { $start.ArgumentList = @("`"$Arguments`"") }
    Start-Process @start
}

Log "update $Target <- $Source (waiting for $WaitPid)"
try { Wait-Process -Id $WaitPid -Timeout 120 -ErrorAction SilentlyContinue } catch {}
# Background workers started from the old folder (embedded Python) would
# keep files open; queued work is retried after restart.
Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -and $_.Path.StartsWith("$Target\", [StringComparison]::OrdinalIgnoreCase) } |
    Stop-Process -Force -ErrorAction SilentlyContinue

$backup = "$Target.old"
if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
$moved = $false
for ($i = 0; $i -lt 100 -and -not $moved; $i++) {
    try { Move-Item -LiteralPath $Target -Destination $backup; $moved = $true }
    catch { Start-Sleep -Milliseconds 200 }
}
if (-not $moved) {
    Log 'program folder is still in use; keeping the current version'
    Launch $Target
    exit 1
}
try {
    Move-Item -LiteralPath $Source -Destination $Target
} catch {
    Log "replace failed: $_; restoring"
    Move-Item -LiteralPath $backup -Destination $Target
    Launch $Target
    exit 1
}
Launch $Target
Log 'updated'
Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
$staging = Split-Path -Parent $Source
if ((Test-Path -LiteralPath $staging) -and -not (Get-ChildItem -LiteralPath $staging -Force)) {
    Remove-Item -LiteralPath $staging -Force -ErrorAction SilentlyContinue
}
