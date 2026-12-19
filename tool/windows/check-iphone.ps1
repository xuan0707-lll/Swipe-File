# Run on the test runner only. Never open a user's account or connect a phone.
param(
    [Parameter(Mandatory)] [string] $Zip,
    [Parameter(Mandatory)] [string] $SignerSha256
)
$ErrorActionPreference = 'Stop'
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("swipe-preview-" + [guid]::NewGuid())
$previous = $env:APPDATA
$p = $null
try {
    Expand-Archive -LiteralPath $Zip -DestinationPath $scratch
    $root = Join-Path $scratch 'InspirationNext'
    $exe = Join-Path $root 'SwipeFileSigner.exe'
    if ((Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant() -cne $SignerSha256) {
        throw 'Packaged signer changed'
    }
    $env:APPDATA = Join-Path $scratch 'temporary account'
    New-Item -ItemType Directory -Path $env:APPDATA | Out-Null
    $probe = Start-Process -FilePath $exe -ArgumentList '--swipe-self-test' -PassThru -Wait
    if ($probe.ExitCode) { throw 'Could not exercise DPAPI' }
    $p = Start-Process -FilePath $exe -ArgumentList '--swipe-login' -PassThru
    for ($i=0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 1
        $p.Refresh()
        if ($p.MainWindowTitle -like 'Sidelight*') { break }
    }
    if ($p.MainWindowTitle -notlike 'Sidelight*') { throw 'No GUI' }
    if (!$p.CloseMainWindow() -or !$p.WaitForExit(12000)) { throw 'GUI did not close' }
    if (Get-ChildItem -LiteralPath $env:APPDATA -Recurse -File -Include '*.vault','accounts.json','key.pem') {
        throw 'Account created without consent'
    }
    Write-Host "Packaged signer: hash, DPAPI, login window and cancellation passed."
} finally {
    if ($p -and !$p.HasExited) { $p.Kill(); $p.WaitForExit() }
    $env:APPDATA = $previous
    if (Test-Path -LiteralPath $scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
