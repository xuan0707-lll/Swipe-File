# In-app update, end to end with two portable packages: the installed copy
# downloads the newer zip over HTTP, checks SHA-256, its updater swaps the
# program folder and restarts it. The restarted copy writes a second report.
# Usage: update-check.ps1 -Zip <zip>
param(
    [Parameter(Mandatory)] [string] $Zip,
    [int] $TimeoutSeconds = 240
)
$ErrorActionPreference = 'Stop'
$previousTest = $env:SWIPE_TEST_SETTINGS
$previousHome = $env:INSPIRATION_HOME
$env:SWIPE_TEST_SETTINGS = [guid]::NewGuid().ToString('N')
$settings = "HKCU:\Software\InspirationInboxNext\Test-$env:SWIPE_TEST_SETTINGS"
try {
$work = Join-Path ([IO.Path]::GetTempPath()) ("inspiration-update-" + [guid]::NewGuid())
$install = Join-Path $work '安装 目录'
$program = Join-Path $install 'InspirationNext'
$exe = Join-Path $program 'inspiration_next.exe'
Expand-Archive -Path $Zip -DestinationPath $install

# "Version 2": the same build plus a marker only the new package contains.
$v2 = Join-Path $work 'v2'
$serve = Join-Path $work 'serve'
Expand-Archive -Path $Zip -DestinationPath $v2
$marker = Join-Path $v2 'InspirationNext\update-marker.txt'
Set-Content -Encoding ascii -LiteralPath $marker -Value 'v2'
$inventory = Join-Path $v2 'InspirationNext\portable-files.json'
$files = [IO.File]::ReadAllText($inventory) | ConvertFrom-Json
$files | Add-Member -NotePropertyName 'update-marker.txt' -NotePropertyValue (Get-FileHash -LiteralPath $marker).Hash
[IO.File]::WriteAllText($inventory, ($files | ConvertTo-Json -Compress))
New-Item -ItemType Directory -Path $serve | Out-Null
$package = Join-Path $serve 'InspirationNext-win-x64.zip'
Compress-Archive -Path (Join-Path $v2 'InspirationNext') -DestinationPath $package
$browser = Join-Path $v2 'InspirationNext\BrowserExtension\manifest.json'
if (-not (Test-Path -LiteralPath $browser)) { throw 'Browser extension missing' }
$sha = (Get-FileHash -Algorithm SHA256 $package).Hash.ToLowerInvariant()

# A shortcut picked in 0.3 (one preset label) must survive the upgrade.
New-Item -Path $settings -Force | Out-Null
foreach ($name in 'captureHotKey.enabled', 'captureHotKey.keyCode', 'captureHotKey.modifiers', 'captureHotKey.label') {
    Remove-ItemProperty -Path $settings -Name $name -ErrorAction SilentlyContinue
}
New-ItemProperty -Path $settings -Name 'captureHotKey' -PropertyType String -Value 'Ctrl+Alt+I' -Force | Out-Null

# User data must survive the update: create the library with the old
# version first, then add a note of the user's own.
$env:INSPIRATION_HOME = Join-Path $work 'home'
$setup = Join-Path $work 'report\setup.json'
$created = Start-Process -FilePath $exe -PassThru -ArgumentList @("`"--startup-check=$setup`"")
if (-not $created.WaitForExit($TimeoutSeconds * 1000)) { $created.Kill(); throw 'Old version did not finish its first start' }
$setupReport = Get-Content -Raw -Encoding utf8 $setup | ConvertFrom-Json
$documents = $setupReport.library.documents
if (-not $documents) { throw "Old version did not create the library: $(Get-Content -Raw $setup)" }
if ($setupReport.hotkeySetting.initial -ne 'Ctrl+Alt+I') {
    throw "0.3 shortcut not kept: $($setupReport.hotkeySetting | ConvertTo-Json -Compress)"
}
$note = Join-Path $documents 'keep-me.md'
Set-Content -Encoding utf8 -Path $note -Value '# 我的笔记'

$port = 18000 + (Get-Random -Maximum 2000)
$server = Start-Process -FilePath python -ArgumentList @('-m', 'http.server', $port, '--bind', '127.0.0.1', '--directory', "`"$serve`"") -PassThru -WindowStyle Hidden
try {
    Start-Sleep -Seconds 2
    $report = Join-Path $work 'report\before.json'
    $after = "$report.after.json"
    $first = Start-Process -FilePath $exe -PassThru -ArgumentList @(
        "`"--startup-check=$report`"",
        "--update-from=http://127.0.0.1:$port/InspirationNext-win-x64.zip",
        "--update-sha256=$sha")
    if (-not $first.WaitForExit($TimeoutSeconds * 1000)) { $first.Kill(); throw 'Old version did not exit for the update' }
    Write-Host "Old version exited with $($first.ExitCode)"
    if (Test-Path $report) { Write-Host "Report before update:"; Write-Host (Get-Content -Raw -Encoding utf8 $report) }
    if (Test-Path "$report.update-error.txt") {
        $trace = Join-Path ([IO.Path]::GetTempPath()) 'inspiration-update.log'
        if (Test-Path -LiteralPath $trace) { Get-Content -LiteralPath $trace -Encoding utf8 -Tail 6 }
        throw "Update did not start: $(Get-Content -Raw "$report.update-error.txt")"
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while (-not (Test-Path $after) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
    $log = Join-Path ([IO.Path]::GetTempPath()) 'inspiration-update.log'
    if (Test-Path $log) { Write-Host (Get-Content -Raw $log) }
    if (-not (Test-Path $after)) {
        Get-ChildItem -Path $work -Depth 1 | ForEach-Object { Write-Host $_.FullName }
        throw 'Restarted version never wrote its report'
    }
    Start-Sleep -Seconds 2
    $json = Get-Content -Raw -Encoding utf8 $after | ConvertFrom-Json
    $failed = @()
    if (-not (Test-Path (Join-Path $program 'update-marker.txt'))) { $failed += 'program-folder-replaced' }
    if ($json.library.ok -ne $true -or $json.library.path -ne $env:INSPIRATION_HOME) { $failed += 'same-library' }
    if ($json.library.executable -ne $exe) { $failed += "restarted-from-program-folder ($($json.library.executable))" }
    if (-not (Test-Path -LiteralPath (Join-Path $program 'BrowserExtension\manifest.json'))) { $failed += 'extension-after-update' }
    if ($json.worker.ok -ne $true) { $failed += 'worker-after-update' }
    if (-not (Test-Path $note) -or (Get-Content -Raw -Encoding utf8 $note).Trim() -ne '# 我的笔记') { $failed += 'user-data-kept' }
    $deadline = (Get-Date).AddSeconds(45)
    do {
        $remaining = @(Get-ChildItem -LiteralPath $install -Force |
            Where-Object { $_.Name -match '^InspirationNext\.(old\.|new-)' })
        if (!$remaining.Count) { break }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    if ($remaining.Count) { $failed += 'backup-or-staging-not-removed' }
    if ($failed.Count -gt 0) { throw "Update check failed: $($failed -join ', ')" }
    Write-Host 'Update check passed: downloaded, verified, replaced, restarted; user data kept'
} finally {
    Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
    Get-Process -Name 'inspiration_next' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -like "$work*" } | Stop-Process -Force -ErrorAction SilentlyContinue
}

} finally {
    Remove-Item -LiteralPath $settings -Recurse -Force -ErrorAction SilentlyContinue
    $env:SWIPE_TEST_SETTINGS = $previousTest
    $env:INSPIRATION_HOME = $previousHome
}
