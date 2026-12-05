# Copyright (c) 2026 Dariusz Trachimowicz / Digital Xperts
# SPDX-License-Identifier: GPL-3.0-only
# See LICENSE for terms. Distributed WITHOUT ANY WARRANTY.
param([switch]$Ui, [string]$ProgramFolder = '', [switch]$SkipMozJpeg)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = if ($ProgramFolder) { [IO.Path]::GetFullPath($ProgramFolder) } else { Split-Path -Parent $PSScriptRoot }
$errorsFound = $null
$tokensFound = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ResizerJPG.ps1'), [ref]$tokensFound, [ref]$errorsFound)
if ($errorsFound.Count) { throw ($errorsFound | Out-String) }
Add-Type -AssemblyName System.Drawing
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) {
        . ([scriptblock]::Create($statement.Extent.Text))
    }
}
function Assert($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}
# The base tests use the built-in codec; the MozJPEG section below enables the real encoder.
$env:RESIZER_NO_MOZJPEG = '1'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('resizer-test-' + [guid]::NewGuid())
[void](New-Item -ItemType Directory -Path $fixture)
try {
    foreach ($size in @(@(120,180,'portrait.jpg'), @(180,120,'landscape.jpeg'))) {
        $bitmap = New-Object Drawing.Bitmap($size[0], $size[1])
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $graphics.Clear([Drawing.Color]::White)
        $graphics.FillRectangle([Drawing.Brushes]::SeaGreen, 20, 20, 70, 90)
        $graphics.FillEllipse([Drawing.Brushes]::Crimson, 35, 35, 45, 45)
        $bitmap.Save((Join-Path $fixture $size[2]), [Drawing.Imaging.ImageFormat]::Jpeg)
        $graphics.Dispose()
        $bitmap.Dispose()
    }
    $source = Join-Path $fixture 'portrait.jpg'
    $originalHash = (Get-FileHash $source).Hash
    $result = Invoke-BatchResize -SourceFolder $source -Ratio Auto -ResizeMode Pad -TargetWidth 288 -TargetHeight 192 -JpegQuality 85 -OutputDpi 72 -OnMessage {}
    Assert ($result.Done -eq 1) 'Single JPG must be accepted.'
    $output = Join-Path $fixture 'resize\portrait_R.jpg'
    $image = [Drawing.Image]::FromFile($output)
    Assert ($image.Width -eq 192 -and $image.Height -eq 288) 'Portrait dimensions must be swapped automatically.'
    Assert ([Math]::Abs($image.HorizontalResolution - 72) -lt 1 -and [Math]::Abs($image.VerticalResolution - 72) -lt 1) 'Both DPI values must be 72.'
    $image.Dispose()
    Assert ((Get-FileHash $source).Hash -eq $originalHash) 'Original must remain unchanged.'
    $result = Invoke-BatchResize -SourceFolder $fixture -Ratio Auto -ResizeMode Pad -TargetWidth 288 -TargetHeight 192 -JpegQuality 85 -OutputDpi 72 -IncludeSubfolders -OnMessage {}
    Assert ($result.Total -eq 2 -and $result.Done -eq 2) 'Recursive batch must exclude generated resize files.'
    Assert (Test-Path (Join-Path $fixture 'resize\portrait_R_1.jpg')) 'Existing results must not be overwritten.'
    $image = [Drawing.Image]::FromFile((Join-Path $fixture 'resize\landscape_R.jpeg'))
    Assert ($image.Width -eq 288 -and $image.Height -eq 192) 'Landscape dimensions must be retained.'
    $image.Dispose()
    $result = Invoke-BatchResize -SourceFolder $fixture -Ratio Auto -ResizeMode Crop -TargetWidth 288 -TargetHeight 192 -JpegQuality 85 -OutputDpi 72 -ShouldCancel { $true } -OnMessage {}
    Assert ($result.Cancelled -and $result.Done -eq 0) 'Cancelled batch must not process another photo.'
    # Fixture: solid sRGB (228,128,16) stored as Adobe RGB numbers (204,127,35) with the profile embedded.
    $colorOutput = Join-Path $fixture 'adobe_R.jpg'
    Resize-Jpeg -SourcePath (Join-Path $PSScriptRoot 'fixtures\adobe-rgb.jpg') -TargetPath $colorOutput -TargetWidth 64 -TargetHeight 64 -ResizeMode Pad -JpegQuality 95 -OutputDpi 72
    $bitmap = New-Object Drawing.Bitmap($colorOutput)
    $pixel = $bitmap.GetPixel(32, 32)
    $hasProfile = $bitmap.PropertyIdList -contains 0x8773
    $bitmap.Dispose()
    Assert ([Math]::Abs($pixel.R - 228) -le 6 -and [Math]::Abs($pixel.G - 128) -le 6 -and [Math]::Abs($pixel.B - 16) -le 8) "Adobe RGB source must be converted to sRGB, got $($pixel.R),$($pixel.G),$($pixel.B)."
    Assert (-not $hasProfile) 'Output must stay untagged (sRGB by default).'
    Write-Host 'PASS: file/folder, orientation, DPI, suffix, collision, recursion, cancellation, unchanged original, sRGB conversion.'
    if (-not $SkipMozJpeg) {
        function Get-Marker([byte[]]$Bytes, [byte]$Marker) {
            for ($i = 2; $i -lt $Bytes.Length - 1; $i++) { if ($Bytes[$i] -eq 0xFF -and $Bytes[$i + 1] -eq $Marker) { return $true } }
            return $false
        }
        $photo = Join-Path $fixture 'photo.jpg'
        $bitmap = New-Object Drawing.Bitmap(1200, 800)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $brush = New-Object Drawing.Drawing2D.LinearGradientBrush((New-Object Drawing.Rectangle(0, 0, 1200, 800)), [Drawing.Color]::SteelBlue, [Drawing.Color]::Bisque, 35.0)
        $graphics.FillRectangle($brush, 0, 0, 1200, 800)
        $random = New-Object Random(7)
        for ($i = 0; $i -lt 400; $i++) {
            $shade = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(140, $random.Next(256), $random.Next(256), $random.Next(256)))
            $graphics.FillEllipse($shade, $random.Next(1200), $random.Next(800), $random.Next(8, 90), $random.Next(8, 90))
            $shade.Dispose()
        }
        $bitmap.Save($photo, [Drawing.Imaging.ImageFormat]::Jpeg)
        $brush.Dispose(); $graphics.Dispose(); $bitmap.Dispose()

        $savedLocalAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $fixture 'localappdata'
        try {
            Remove-Item Env:RESIZER_NO_MOZJPEG
            [AppDomain]::CurrentDomain.SetData('ResizerCjpegPath', $null)
            $vendorHash = (Get-FileHash (Join-Path $root 'vendor\cjpeg.exe') -Algorithm SHA256).Hash
            $cjpeg = Get-ResizerCjpegPath
            Assert ($cjpeg -and (Get-FileHash $cjpeg -Algorithm SHA256).Hash -eq $vendorHash) 'MozJPEG must be downloaded and match the vendored binary.'
            Assert ((Get-ResizerEncoderName) -eq 'MozJPEG') 'Encoder name must report MozJPEG.'

            # Direct call: an encoder error must surface here instead of hiding behind the fallback.
            [Console]::InputEncoding = New-Object Text.UTF8Encoding($true)
            $direct = New-Object Drawing.Bitmap($photo)
            try { Save-MozJpeg -Bitmap $direct -TargetPath (Join-Path $fixture 'direct.jpg') -JpegQuality 85 -CjpegPath $cjpeg } finally { $direct.Dispose() }

            $mozOutput = Join-Path $fixture 'photo-moz.jpg'
            Resize-Jpeg -SourcePath $photo -TargetPath $mozOutput -TargetWidth 1200 -TargetHeight 800 -ResizeMode Pad -JpegQuality 85 -OutputDpi 72
            $mozBytes = [IO.File]::ReadAllBytes($mozOutput)
            Assert (Get-Marker $mozBytes 0xC2) 'MozJPEG output must be progressive.'
            Assert ($mozBytes[13] -eq 1 -and $mozBytes[14] -eq 0 -and $mozBytes[15] -eq 72 -and $mozBytes[16] -eq 0 -and $mozBytes[17] -eq 72) 'MozJPEG output must store exactly 72 DPI.'
            Assert (-not (Get-Marker $mozBytes 0xE1) -and -not (Get-Marker $mozBytes 0xE2)) 'MozJPEG output must not carry EXIF or ICC segments.'

            # A damaged cached encoder must be replaced, never started.
            [IO.File]::WriteAllText($cjpeg, 'damaged')
            [AppDomain]::CurrentDomain.SetData('ResizerCjpegPath', $null)
            Assert ((Get-FileHash (Get-ResizerCjpegPath) -Algorithm SHA256).Hash -eq $vendorHash) 'Damaged encoder must be downloaded again.'

            # An encoder that cannot start must fall back to the built-in codec.
            $broken = Join-Path $fixture 'broken.exe'
            [IO.File]::WriteAllText($broken, 'not an executable')
            [AppDomain]::CurrentDomain.SetData('ResizerCjpegPath', $broken)
            $gdiOutput = Join-Path $fixture 'photo-gdi.jpg'
            Resize-Jpeg -SourcePath $photo -TargetPath $gdiOutput -TargetWidth 1200 -TargetHeight 800 -ResizeMode Pad -JpegQuality 85 -OutputDpi 72
            $gdiBytes = [IO.File]::ReadAllBytes($gdiOutput)
            Assert ((Get-Marker $gdiBytes 0xC0) -and -not (Get-Marker $gdiBytes 0xC2)) 'Fallback must write a baseline JPG with the built-in codec.'
            Assert ($mozBytes.Length -lt $gdiBytes.Length) "MozJPEG must be smaller than the built-in codec ($($mozBytes.Length) vs $($gdiBytes.Length))."

            $mozImage = New-Object Drawing.Bitmap($mozOutput)
            $gdiImage = New-Object Drawing.Bitmap($gdiOutput)
            Assert ($mozImage.Width -eq 1200 -and $mozImage.Height -eq 800 -and $mozImage.HorizontalResolution -eq 72 -and $mozImage.VerticalResolution -eq 72) 'MozJPEG output must keep size and 72 DPI.'
            $difference = 0
            for ($i = 0; $i -lt 300; $i++) {
                $x = $random.Next(1200); $y = $random.Next(800)
                $a = $mozImage.GetPixel($x, $y); $b = $gdiImage.GetPixel($x, $y)
                $difference += [Math]::Abs($a.R - $b.R) + [Math]::Abs($a.G - $b.G) + [Math]::Abs($a.B - $b.B)
            }
            $mozImage.Dispose(); $gdiImage.Dispose()
            $meanDifference = $difference / 900.0
            Assert ($meanDifference -lt 6) "MozJPEG picture must match the built-in codec picture (mean difference $meanDifference)."
            Write-Host ("PASS: MozJPEG download, hash, progressive output, exact DPI, no metadata, repair, fallback. Size {0} vs {1} bytes ({2:N1} % smaller), mean pixel difference {3:N2}." -f $mozBytes.Length, $gdiBytes.Length, (100 * (1 - $mozBytes.Length / $gdiBytes.Length)), $meanDifference)
        } finally {
            $env:LOCALAPPDATA = $savedLocalAppData
            $env:RESIZER_NO_MOZJPEG = '1'
            [AppDomain]::CurrentDomain.SetData('ResizerCjpegPath', $null)
        }
    }
    if ($Ui) { & (Join-Path $PSScriptRoot 'Test-WpfUI.ps1') -ProgramFolder $root }
} finally {
    $resolvedFixture = [IO.Path]::GetFullPath($fixture)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\resizer-test-'
    if ($resolvedFixture.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolvedFixture -Recurse -Force
    }
}
