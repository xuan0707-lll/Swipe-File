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
    [string] $Download = '',
    [string] $ArgumentBase64 = ''
)
$ErrorActionPreference = 'Stop'
$log = Join-Path ([IO.Path]::GetTempPath()) 'inspiration-update.log'
function Log([string] $text) { Add-Content -ErrorAction SilentlyContinue -Encoding utf8 -Path $log -Value "$(Get-Date -Format o) $text" }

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
if (Get-Process -Id $WaitPid -ErrorAction SilentlyContinue) {
    Log 'application still running; cancelled'
    exit 1
}
# Only workers bundled by this installation should be stopped.
Get-Process -Name python -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -eq (Join-Path $Target 'python\python.exe') } |
    Stop-Process -Force -ErrorAction SilentlyContinue

function RenameFolder([string] $from, [string] $to) {
    for ($attempt = 0; $attempt -lt 100; $attempt++) {
        try { [IO.Directory]::Move($from, $to); return }
        catch {
            if ([IO.Directory]::Exists($to) -or ![IO.Directory]::Exists($from) -or $attempt -eq 99) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

# Never remove, reuse or nest into a leftover backup, even if it is locked.
$backup = "$Target.old.$([guid]::NewGuid())"
$saved = $false
$installed = $false
$code = 1
try {
    RenameFolder $Target $backup
    $saved = $true
    RenameFolder $Source $Target
    $installed = $true
    Launch $Target
    $code = 0
    Log 'updated'
    Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
} catch {
    Log "update failed: $_; restoring"
    if ($saved) {
        try {
            if ($installed) { RenameFolder $Target $Source }
            RenameFolder $backup $Target
            $saved = $false
        } catch { Log "could not restore; preserved prior installation at $backup" }
    }
    if ($saved) { Launch $backup } else { Launch $Target }
} finally {
    # Only remove the two known files in the per-download directory.
    $temp = [IO.Path]::GetTempPath().TrimEnd('\')
    if ($Download -and (Split-Path -Parent $Download) -eq $PSScriptRoot -and
        (Split-Path -Parent $PSScriptRoot) -eq $temp -and
        (Split-Path -Leaf $PSScriptRoot) -match '^inspiration-update-[a-zA-Z0-9_-]+$' -and
        [IO.Path]::GetExtension($Download) -eq '.zip') {
        Remove-Item -LiteralPath $Download,$PSCommandPath -Force -ErrorAction SilentlyContinue
        try { [IO.Directory]::Delete($PSScriptRoot) } catch {}
    }
    $staging = Split-Path -Parent $Source
    if ((Split-Path -Leaf $Source) -eq 'InspirationNext' -and
        ($staging -eq "$Target.new" -or ($staging.StartsWith("$Target.new-", [StringComparison]::OrdinalIgnoreCase) -and
         (Split-Path -Parent $staging) -eq (Split-Path -Parent $Target)))) {
        if (!(Get-ChildItem -LiteralPath $staging -Force -ErrorAction SilentlyContinue)) {
            try { [IO.Directory]::Delete($staging) } catch {}
        }
    }
}
exit $code
