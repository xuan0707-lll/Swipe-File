# Run from the per-download temporary directory, outside the portable app.
param(
    [Parameter(Mandatory)] [int] $WaitPid,
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [string] $Target,
    [Parameter(Mandatory)] [string] $Exe,
    [string] $Download = '',
    [string] $ArgumentBase64 = '',
    [switch] $Handshake
)
$ErrorActionPreference = 'Stop'
$log = Join-Path ([IO.Path]::GetTempPath()) 'inspiration-update.log'
function Log([string] $text) {
    Add-Content -ErrorAction SilentlyContinue -Encoding utf8 -LiteralPath $log -Value "$(Get-Date -Format o) $text"
}

$Arguments = if ($ArgumentBase64) {
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ArgumentBase64))
} else { '' }

function Launch([string] $folder, [string] $flag) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $folder $Exe
    $info.WorkingDirectory = $folder
    $info.UseShellExecute = $false
    $info.Arguments = $flag
    if ($Arguments) { $info.Arguments += ' "' + $Arguments + '"' }
    return [Diagnostics.Process]::Start($info)
}

# An app started from pwsh can pass its module path to Windows PowerShell
# 5.1. Use the framework directly so the optional hash cmdlet is not needed.
function Get-PortableDigest([string] $path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::OpenRead($path)
        try {
            return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')
        } finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

function CheckBundle([string] $folder, [switch] $Retire) {
    $inventory = 'portable-files.json'
    $file = Join-Path $folder $inventory
    $link = [IO.FileAttributes]::ReparsePoint
    if (([IO.File]::GetAttributes($folder) -band $link) -or
        ([IO.File]::GetAttributes($file) -band $link)) { throw 'Linked installation or inventory' }
    $items = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    $expected = @{}
    $dirs = @{}
    foreach ($entry in $items.PSObject.Properties) {
        $relative = $entry.Name
        if ($entry.Value -notmatch '^[0-9a-f]{64}$') { throw 'Invalid inventory' }
        $expected[$relative] = $entry.Value
        while ($relative.Contains('/')) {
            $relative = $relative.Substring(0, $relative.LastIndexOf('/'))
            $dirs[$relative] = $true
        }
    }
    foreach ($name in $Exe,'flutter_windows.dll','sqlite3.dll','msvcp140.dll','vcruntime140.dll',
            'vcruntime140_1.dll','data/app.so','data/icudtl.dat','data/flutter_assets/assets/capture.wav',
            'python/python.exe','python/python313.dll','python/python313.zip','python/python313._pth',
            'data/worker/process.py','data/worker/models.py','data/worker/windows_models.json',
            'BrowserExtension/manifest.json','updater.ps1') {
        if (!$expected.ContainsKey($name) -or !(Get-Item -LiteralPath (Join-Path $folder $name)).Length) {
            throw "Required file missing: $name"
        }
    }
    # Never follow junctions, even in an otherwise valid app. Check every
    # entry, including hidden files and empty folders created by the user.
    $rootPrefix = $folder.TrimEnd('\') + '\'
    $queue = New-Object System.Collections.Queue
    $owned = New-Object System.Collections.Queue
    $folders = New-Object System.Collections.Stack
    $queue.Enqueue($folder)
    $ignoredMeta = @('desktop.ini', 'thumbs.db')
    while ($queue.Count) {
        $dir = $queue.Dequeue()
        $folders.Push($dir)
        foreach ($item in @(Get-ChildItem -LiteralPath $dir -Force)) {
            if ($item.Attributes -band $link) { throw 'Linked content' }
            $name = $item.FullName.Substring($rootPrefix.Length).Replace('\','/')
            if ($item.PSIsContainer) {
                if (!$dirs.ContainsKey($name)) { throw 'Unexpected directory' }
                $queue.Enqueue($item.FullName)
            } elseif ($name -ne $inventory) {
                if ($ignoredMeta -contains $item.Name.ToLowerInvariant() -and !$expected.ContainsKey($name)) {
                    continue
                }
                if (!$expected.ContainsKey($name) -or
                    (Get-PortableDigest $item.FullName) -ne $expected[$name]) {
                    throw 'Unexpected or modified file'
                }
                $owned.Enqueue($item.FullName)
                $expected.Remove($name)
            }
        }
    }
    if ($expected.Count) { throw 'Incomplete portable installation' }
    if ($Retire) {
        # Never recursively delete a portable folder. A newly added file
        # will cause the non-recursive directory removal to stop safely.
        foreach ($path in $owned) { [IO.File]::Delete($path) }
        [IO.File]::Delete($file)
        foreach ($dir in $folders) {
            try { [IO.Directory]::Delete($dir) } catch {}
        }
    }
}

function CheckTarget {
    $prefix = [IO.Path]::GetFullPath($Target).TrimEnd('\') + '\'
    $defaults = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'InspirationInboxNext' } else { $null }
    foreach ($path in $defaults,$env:INSPIRATION_HOME,$env:INSPIRATION_RUNTIME) {
        if (!$path) { continue }
        if (![IO.Path]::IsPathRooted($path) -or
            ([IO.Path]::GetFullPath($path).TrimEnd('\') + '\').StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Library or models inside program directory'
        }
    }
    CheckBundle $Target
}

function StopChildren([string] $folder) {
    $py = Join-Path $folder 'python\python.exe'
    $signer = Join-Path $folder 'SwipeFileSigner.exe'
    Get-Process -Name python,SwipeFileSigner -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $py -or $_.Path -eq $signer } |
        Stop-Process -Force -ErrorAction SilentlyContinue
}

function RenameFolder([string] $from, [string] $to) {
    for ($attempt = 0; $attempt -lt 100; $attempt++) {
        try { [IO.Directory]::Move($from, $to); return }
        catch {
            if ([IO.Directory]::Exists($to) -or ![IO.Directory]::Exists($from) -or $attempt -eq 99) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

Log "update $Target <- $Source (waiting for $WaitPid)"
if ($Handshake) {
    try { CheckTarget }
    catch { Log "unsafe target at $($_.InvocationInfo.ScriptLineNumber): $_"; [Console]::Out.WriteLine('UNSAFE'); exit 1 }
    try { CheckBundle $Source }
    catch { Log "bad replacement: $_"; [Console]::Out.WriteLine('INVALID'); exit 1 }
    [Console]::Out.WriteLine('READY')
    [Console]::Out.Flush()
}
try { Wait-Process -Id $WaitPid -Timeout 120 -ErrorAction SilentlyContinue } catch {}
if (Get-Process -Id $WaitPid -ErrorAction SilentlyContinue) {
    Log 'application still running; cancelled'
    exit 1
}

$backup = "$Target.old.$([guid]::NewGuid())"
$ticket = [guid]::NewGuid().ToString('N')
$receipt = Join-Path ([IO.Path]::GetTempPath()) "inspiration-ready-$ticket"
$saved = $false
$installed = $false
$code = 1
$newProcess = $null
try {
    # Repeat after exit. An older calling app has no handshake, and files
    # could have appeared since the first check.
    CheckTarget
    CheckBundle $Source
    StopChildren $Target
    RenameFolder $Target $backup
    $saved = $true
    RenameFolder $Source $Target
    $installed = $true
    $newProcess = Launch $Target "--update-ready=$ticket"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        # A --startup-check process writes the receipt just before exiting.
        $exited = $newProcess.HasExited
        if ([IO.File]::Exists($receipt) -and [IO.File]::ReadAllText($receipt) -eq "$($newProcess.Id)") { break }
        if ($exited) { throw 'New app exited before confirming startup' }
        if ($timer.Elapsed.TotalSeconds -gt 120) { throw 'New app did not confirm startup' }
        Start-Sleep -Milliseconds 200
    }
    $code = 0
    Log 'updated'
    # A file added to the old directory during startup must be preserved.
    try {
        CheckBundle $backup -Retire
    } catch { Log "preserved prior installation at $backup : $_" }
} catch {
    Log "update failed: $_; restoring"
    if ($saved) {
        try {
            if ($newProcess -and !$newProcess.HasExited) {
                $newProcess.Kill()
                if (!$newProcess.WaitForExit(10000)) { throw 'New app still running' }
            }
            StopChildren $Target
            if ($installed) { RenameFolder $Target $Source }
            RenameFolder $backup $Target
            $saved = $false
        } catch { Log "could not restore; preserved prior installation at $backup" }
    }
    if ($saved) { $null = Launch $backup '--update-rolled-back' }
    else { $null = Launch $Target '--update-rolled-back' }
} finally {
    Remove-Item -LiteralPath $receipt -Force -ErrorAction SilentlyContinue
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
