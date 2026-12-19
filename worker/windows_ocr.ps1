# Recognize text in images with the Windows system OCR (Windows.Media.Ocr, WinRT).
# Windows PowerShell 5.1. Arguments: absolute image paths. Prints one JSON document:
#   {"language": true, "pages": [{"ok": true, "lines": [{"text": "...", "height": 0.05}]}, {"ok": false}]}
# "height" is the tallest word in the line relative to the image height.
# "language": false means the Chinese (Simplified) OCR language is not installed.
# Output is pure ASCII (non-ASCII escaped as \uXXXX) so the console code page never matters.
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Foundation.IAsyncOperation`1, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Globalization.Language, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.RandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType = WindowsRuntime]

$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Await($operation, [Type]$type) {
    $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation))
    $null = $task.Wait(60000)
    if (-not $task.IsCompleted) { throw 'timeout' }
    $task.Result
}

function Quote([string]$value) {
    $builder = New-Object System.Text.StringBuilder
    $null = $builder.Append('"')
    foreach ($ch in $value.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '"') { $null = $builder.Append('\"') }
        elseif ($ch -eq '\') { $null = $builder.Append('\\') }
        elseif ($code -lt 32 -or $code -gt 126) { $null = $builder.Append(('\u{0:x4}' -f $code)) }
        else { $null = $builder.Append($ch) }
    }
    $null = $builder.Append('"')
    $builder.ToString()
}

$language = New-Object Windows.Globalization.Language 'zh-Hans-CN'
if (-not [Windows.Media.Ocr.OcrEngine]::IsLanguageSupported($language)) {
    [Console]::Out.Write('{"language": false, "pages": []}')
    exit 0
}
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($language)
$limit = [Windows.Media.Ocr.OcrEngine]::MaxImageDimension

$pages = @()
foreach ($path in $args) {
    try {
        $file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($path)) ([Windows.Storage.StorageFile])
        $stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
        try {
            $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
            $width = $decoder.PixelWidth
            $height = $decoder.PixelHeight
            if ($width -gt $limit -or $height -gt $limit) {
                # Scale oversized pictures down to the engine limit, keeping the aspect ratio.
                $scale = [Math]::Min($limit / $width, $limit / $height)
                $transform = New-Object Windows.Graphics.Imaging.BitmapTransform
                $transform.ScaledWidth = [uint32][Math]::Floor($width * $scale)
                $transform.ScaledHeight = [uint32][Math]::Floor($height * $scale)
                $bitmap = Await ($decoder.GetSoftwareBitmapAsync(
                    [Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8,
                    [Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied, $transform,
                    [Windows.Graphics.Imaging.ExifOrientationMode]::RespectExifOrientation,
                    [Windows.Graphics.Imaging.ColorManagementMode]::DoNotColorManage)) ([Windows.Graphics.Imaging.SoftwareBitmap])
                $height = $transform.ScaledHeight
            } else {
                $bitmap = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
            }
            $result = Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
        } finally {
            $stream.Dispose()
        }
        $lines = @()
        foreach ($line in $result.Lines) {
            $tallest = 0
            foreach ($word in $line.Words) {
                if ($word.BoundingRect.Height -gt $tallest) { $tallest = $word.BoundingRect.Height }
            }
            $ratio = [Math]::Round($tallest / [Math]::Max(1, $height), 4).ToString([Globalization.CultureInfo]::InvariantCulture)
            $lines += '{"text": ' + (Quote $line.Text) + ', "height": ' + $ratio + '}'
        }
        $pages += '{"ok": true, "lines": [' + ($lines -join ', ') + ']}'
    } catch {
        $pages += '{"ok": false}'
    }
}
[Console]::Out.Write('{"language": true, "pages": [' + ($pages -join ', ') + ']}')
