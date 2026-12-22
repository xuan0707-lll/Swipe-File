# Pack the Windows release build into a portable win-x64 zip:
# exe + Flutter data + embedded Python 3.13 + worker scripts + browser extension.
# Usage: package.ps1 -Release <build\windows\x64\runner\Release> -Python <embed-amd64.zip> -Output <zip>
param(
    [Parameter(Mandatory)] [string] $Release,
    [Parameter(Mandatory)] [string] $Python,
    [Parameter(Mandatory)] [string] $Output,
    [switch] $AttachIpaLocally
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
# Pinned python.org download; refuse anything else.
$pythonSha256 = '9e35319bffedab8b36ad44d8f377cb4f1733bcec257a0b6d04d94f01486ddb38'
$actual = (Get-FileHash -Algorithm SHA256 $Python).Hash.ToLowerInvariant()
if ($actual -ne $pythonSha256) { throw "Embedded Python SHA-256 mismatch: $actual" }

$stage = Join-Path ([IO.Path]::GetTempPath()) ("inspiration-win-" + [guid]::NewGuid())
# ASCII folder name: older unzip tools mangle non-ASCII names in zip entries.
$root = Join-Path $stage 'InspirationNext'
New-Item -ItemType Directory -Path $root | Out-Null
try {
    Copy-Item -Recurse -Path (Join-Path $Release '*') -Destination $root
    if (-not (Test-Path (Join-Path $root 'inspiration_next.exe'))) { throw 'Missing inspiration_next.exe' }
    # Use the redistributable x64 CRT matching the installed MSVC toolchain.
    # System32 is neither a reliable source nor a deployment package.
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$vs) { throw 'Visual Studio x64 C++ tools not found' }
    $crt = Get-ChildItem -Directory -LiteralPath (Join-Path $vs 'VC\Redist\MSVC') |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+(\.\d+)?$' } |
        Sort-Object { [version]$_.Name } -Descending |
        ForEach-Object { Get-ChildItem -Directory -Path (Join-Path $_.FullName 'x64\Microsoft.VC*.CRT') -ErrorAction SilentlyContinue } |
        Select-Object -First 1
    if (!$crt) { throw 'Install the MSVC x64 redistributable files before packaging' }
    Copy-Item -Path (Join-Path $crt.FullName '*.dll') -Destination $root -Force
    foreach ($name in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') {
        if (!(Get-Item -LiteralPath (Join-Path $root $name)).Length) { throw "Missing $name" }
    }
    # A Windows runner can stage the app without receiving the Mac-built IPA.
    # Only the final verified archive is a usable iPhone preview.
    if ($AttachIpaLocally -and (!$env:IPHONE_SIGNER -or $env:IPHONE_IPA)) {
        throw 'Staging requires the helper and no local IPA'
    }
    if ($env:IPHONE_SIGNER) {
        if (!$AttachIpaLocally -and !$env:IPHONE_IPA) { throw 'Missing iPhone companion' }
        if ($env:IPHONE_IPA_SHA256 -notmatch '^[0-9a-f]{64}$') { throw 'Missing iPhone digest' }
        $digest = (Get-FileHash -Algorithm SHA256 -LiteralPath $env:IPHONE_SIGNER).Hash.ToLowerInvariant()
        if ($digest -ne $env:IPHONE_SIGNER_SHA256) { throw 'Unexpected signer hash' }
        $app = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $root 'data\app.so')))
        if (!$app.Contains($digest) -or !$app.Contains($env:IPHONE_IPA_SHA256)) {
            throw 'Flutter was not compiled with these iPhone components'
        }
        Copy-Item -LiteralPath $env:IPHONE_SIGNER -Destination (Join-Path $root 'SwipeFileSigner.exe')
        Copy-Item -LiteralPath (Join-Path $repo 'tool\signing\LICENSE') -Destination (Join-Path $root 'Sidelight-LICENSE')
    }
    if ($env:IPHONE_IPA) {
        if (-not $env:IPHONE_SIGNER) { throw 'Protected signing helper required' }
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $env:IPHONE_IPA).Hash.ToLowerInvariant()
        if ($hash -ne $env:IPHONE_IPA_SHA256) { throw 'Unexpected iPhone preview hash' }
        Copy-Item -LiteralPath $env:IPHONE_IPA -Destination (Join-Path $root 'Inspiration-iPhone.ipa')
    }

    $py = Join-Path $root 'python'
    Expand-Archive -Path $Python -DestinationPath $py
    # The embedded interpreter only searches what ._pth lists (not the script
    # directory), so add the worker folder relative to python.exe.
    Set-Content -Encoding ascii -Path (Join-Path $py 'python313._pth') -Value @(
        'python313.zip', '.', '..\data\worker'
    )

    # Same worker file list as tool/mac/build.sh, minus the Swift-only helper.
    # CMake already installs a subset into data\worker; complete it here.
    $worker = Join-Path $root 'data\worker'
    New-Item -ItemType Directory -Force -Path $worker | Out-Null
    foreach ($file in 'engine.py', 'material.py', 'note_format.py', 'note_format.json', 'models.py',
                      'windows_audio.py', 'windows_llama.py', 'windows_ocr.py', 'windows_ocr.ps1',
                      'windows_models.json', 'sources.py', 'wechat.py', 'process.py', 'summarize.py', 'transcribe_mlx.py',
                      'describe_frames.py', 'LICENSE', 'media-requirements.txt') {
        Copy-Item -Force (Join-Path $repo "worker\$file") $worker
    }
    Copy-Item -Recurse -Force (Join-Path $repo 'worker\fixtures') $worker
    # In-app updater (run from a temporary copy so it can replace this folder).
    Copy-Item (Join-Path $PSScriptRoot 'updater.ps1') $root

    # Use the verified embedded interpreter. No host Python or extension ZIP needed.
    & (Join-Path $py 'python.exe') -IB (Join-Path $repo 'browser\package.py') --bundle-in $root
    if ($LASTEXITCODE -ne 0) { throw 'Could not bundle the browser extension' }

    # Keep ZIP entry names readable by the updater in older releases.
    Move-Item -LiteralPath (Join-Path $root '灵感库网页扩展') -Destination (Join-Path $root 'BrowserExtension')
    & (Join-Path $py 'python.exe') -IB -c "import windows_llama,windows_ocr,models; assert len(models.windows_inventory()['models']) == 3"
    if ($LASTEXITCODE) { throw 'Incomplete Windows model components' }
    # Windows PowerShell 5.1 otherwise prepends a BOM when Actions pipes text.
    $OutputEncoding = [Text.UTF8Encoding]::new($false)
    # Smoke-test the packed interpreter before zipping.
    $probe = '{"url":"https://www.bilibili.com/video/BV1xx411c7mD"}' |
        & (Join-Path $py 'python.exe') -B (Join-Path $worker 'process.py') --fixture
    if ($LASTEXITCODE -ne 0 -or ($probe | ConvertFrom-Json).status -ne 'ready') {
        throw "Embedded Python could not run process.py --fixture: $probe"
    }
    Get-ChildItem -Recurse -Directory -Filter '__pycache__' $root | Remove-Item -Recurse -Force

    # The manifest infers the directory tree from the file paths.
    Get-ChildItem -LiteralPath $root -Recurse -Directory -Force |
        Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
            if (!(Get-ChildItem -LiteralPath $_.FullName -Force)) {
                [IO.Directory]::Delete($_.FullName)
            }
        }

    # A portable folder can also contain the owner's files. Only a matching
    # inventory authorizes the updater to retire an installation.
    $files = @{}
    Get-ChildItem -LiteralPath $root -Recurse -Force -File | ForEach-Object {
        $relative = $_.FullName.Substring($root.Length + 1).Replace('\', '/')
        $files[$relative] = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash
    }
    if ($AttachIpaLocally) { $files['Inspiration-iPhone.ipa'] = $env:IPHONE_IPA_SHA256 }
    [IO.File]::WriteAllText((Join-Path $root 'portable-files.json'), ($files | ConvertTo-Json -Compress))

    if (Test-Path $Output) { Remove-Item $Output }
    # PowerShell 5.1 Compress-Archive emits Windows separators.
    & (Join-Path $py 'python.exe') -IB -m zipfile -c $Output $root
    if ($LASTEXITCODE) { throw 'Could not create portable ZIP' }
    Write-Host "Packed $Output"
} finally {
    Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
}
