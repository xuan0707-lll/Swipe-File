# Unzip the portable package, start the exe with --startup-check and assert
# every item of the readiness report. Usage: startup-check.ps1 -Zip <zip> [-Require hotkey,receiver]
param(
    [Parameter(Mandatory)] [string] $Zip,
    [string[]] $Require = @('library', 'guide', 'worker', 'hotkey', 'hotkeySetting', 'sound', 'receiver', 'discovery'),
    [int] $TimeoutSeconds = 180
)
$ErrorActionPreference = 'Stop'
$previousTest = $env:SWIPE_TEST_SETTINGS
$previousHome = $env:INSPIRATION_HOME
$env:SWIPE_TEST_SETTINGS = [guid]::NewGuid().ToString('N')
$settings = "HKCU:\Software\InspirationInboxNext\Test-$env:SWIPE_TEST_SETTINGS"
try {
$work = Join-Path ([IO.Path]::GetTempPath()) ("inspiration-check-" + [guid]::NewGuid())
$unpacked = Join-Path $work 'app'
$home_ = Join-Path $work 'library'
$report = Join-Path $work 'report\startup.json'
Expand-Archive -Path $Zip -DestinationPath $unpacked
$exe = Join-Path $unpacked 'InspirationNext\inspiration_next.exe'
if (-not (Test-Path $exe)) { throw "Missing $exe" }

# A shortcut chosen in an earlier session (as setHotkey saves it) must be
# the one registered at launch.
$saved = 'Ctrl+Alt+Shift+F9'
New-Item -Path $settings -Force | Out-Null
Remove-ItemProperty -Path $settings -Name 'captureSound' -ErrorAction SilentlyContinue
New-ItemProperty -Path $settings -Name 'captureHotKey.enabled' -PropertyType DWord -Value 1 -Force | Out-Null
New-ItemProperty -Path $settings -Name 'captureHotKey.keyCode' -PropertyType DWord -Value 0x78 -Force | Out-Null
New-ItemProperty -Path $settings -Name 'captureHotKey.modifiers' -PropertyType String -Value 'ctrl,alt,shift' -Force | Out-Null
New-ItemProperty -Path $settings -Name 'captureHotKey.label' -PropertyType String -Value $saved -Force | Out-Null

$env:INSPIRATION_HOME = $home_
$process = Start-Process -FilePath $exe -ArgumentList "--startup-check=$report" -PassThru
if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
    $process.Kill()
    throw "Startup check did not finish within $TimeoutSeconds s"
}
if (-not (Test-Path $report)) { throw "No report written (exit $($process.ExitCode))" }
$text = Get-Content -Raw -Encoding utf8 $report
Write-Host $text
if ($env:GITHUB_WORKSPACE) { Copy-Item $report (Join-Path $env:GITHUB_WORKSPACE 'startup.json') }
$json = $text | ConvertFrom-Json

$failed = @()
foreach ($item in $Require) {
    if ($json.$item.ok -ne $true) { $failed += $item }
}
# The library must be created inside INSPIRATION_HOME, with Markdown guide files.
if ($json.library.path -ne $home_) { $failed += 'library-in-INSPIRATION_HOME' }
if (-not (Get-ChildItem -Path $home_ -Recurse -Filter '*.md' | Select-Object -First 1)) { $failed += 'guide-files' }
if (-not ($json.worker.python -like '*\python\python.exe')) { $failed += 'embedded-python' }
# Recorder channel: the saved combination was in use at launch, a held one
# was reported as taken, and the default was restored and saved.
if ($json.hotkey.combo.label -ne $saved -or $json.hotkeySetting.initial -ne $saved) { $failed += 'hotkey-saved-choice-after-restart' }
if ($json.hotkeySetting.taken -ne $true) { $failed += 'hotkey-taken-keeps-previous' }
if ($json.hotkeySetting.restored -ne 'Ctrl+Alt+Space') { $failed += 'hotkey-restore-default' }
$stored = Get-ItemProperty -Path $settings
if ($stored.'captureHotKey.label' -ne 'Ctrl+Alt+Space' -or $stored.'captureHotKey.keyCode' -ne 0x20 -or
    $stored.'captureHotKey.enabled' -ne 1) { $failed += 'hotkey-default-saved' }
# Sound switch: on by default, off keeps the shortcut silent, and so does a
# capture that saved nothing; the switch is saved.
if ($json.sound.skipped -eq $true -or $json.sound.initial -ne $true -or
    $json.sound.silentWhenOff -ne $true -or $json.sound.silentWithoutLink -ne $true) { $failed += 'sound-switch' }
if ($stored.captureSound -ne 1) { $failed += 'sound-switch-saved' }
if ($failed.Count -gt 0) { throw "Startup check failed: $($failed -join ', ')" }
Write-Host "Startup check passed: $($Require -join ', ')"

# Single instance: a second launch with the same data directory hands off
# to the running window and exits; only one process remains.
$env:INSPIRATION_HOME = Join-Path $work 'library-single'
$first = Start-Process -FilePath $exe -PassThru
try {
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        $first.Refresh()
        if ($first.MainWindowHandle -ne 0) { break }
        Start-Sleep -Milliseconds 500
    }
    if ($first.MainWindowHandle -eq 0) { throw 'First instance never showed a window' }
    $second = Start-Process -FilePath $exe -PassThru
    if (-not $second.WaitForExit(30000)) { $second.Kill(); throw 'Second instance did not exit' }
    $first.Refresh()
    if ($first.HasExited) { throw 'First instance exited after the second launch' }
    $running = @(Get-Process -Name 'inspiration_next' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $exe })
    if ($running.Count -ne 1) { throw "Expected one instance, found $($running.Count)" }
    Write-Host "Single instance passed: second launch exited with $($second.ExitCode)"
} finally {
    if (-not $first.HasExited) { $first.Kill() }
}

} finally {
    Remove-Item -LiteralPath $settings -Recurse -Force -ErrorAction SilentlyContinue
    $env:SWIPE_TEST_SETTINGS = $previousTest
    $env:INSPIRATION_HOME = $previousHome
}
