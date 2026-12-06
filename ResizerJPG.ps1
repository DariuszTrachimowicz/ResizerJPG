# Copyright (c) 2026 Dariusz Trachimowicz / Digital Xperts
# SPDX-License-Identifier: GPL-3.0-only
# See LICENSE for terms. Distributed WITHOUT ANY WARRANTY.
param(
    [string]$InputFolder = "",
    [string]$OutputFolder = "",
    [ValidateSet("16:9", "9:16", "Auto", "Fixed")]
    [string]$AspectRatio = "Auto",
    [ValidateSet("Crop", "Pad")]
    [string]$Mode = "Pad",
    [int]$Width = 0,
    [int]$Height = 0,
    [ValidateRange(1, 100)]
    [int]$Quality = 85,
    [ValidateRange(1, 600)]
    [int]$Dpi = 72,
    [switch]$Recursive,
    [Alias('MakaluSklep')]
    [switch]$OnlineStore,
    [string[]]$DroppedFolders = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

function Get-DefaultTargetSize {
    param([string]$Ratio)

    if ($Ratio -eq "Auto") {
        return [pscustomobject]@{ Width = 2880; Height = 1920 }
    }

    if ($Ratio -eq "9:16") {
        return [pscustomobject]@{ Width = 1080; Height = 1920 }
    }

    return [pscustomobject]@{ Width = 1920; Height = 1080 }
}

function Add-ResizedSuffixToPath {
    param([string]$RelativePath)

    $folder = Split-Path -Parent $RelativePath
    $name = [System.IO.Path]::GetFileNameWithoutExtension($RelativePath)
    $extension = [System.IO.Path]::GetExtension($RelativePath)
    $resizedName = "{0}_R{1}" -f $name, $extension

    if ([string]::IsNullOrWhiteSpace($folder)) {
        return $resizedName
    }

    return Join-Path $folder $resizedName
}

function Apply-OnlineStoreProfile {
    return [pscustomobject]@{
        AspectRatio = "Auto"
        Mode = "Pad"
        Width = 2880
        Height = 1920
        Quality = 85
        Dpi = 72
    }
}

function Get-NormalizedFolderPath {
    param([string]$Path)

    $trimChars = [char[]]@(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )

    return [System.IO.Path]::GetFullPath($Path).TrimEnd($trimChars)
}

function Get-RelativePathCompat {
    param(
        [string]$BasePath,
        [string]$FullPath
    )

    $baseFull = [System.IO.Path]::GetFullPath($BasePath)
    if (-not $baseFull.EndsWith([System.IO.Path]::DirectorySeparatorChar.ToString())) {
        $baseFull += [System.IO.Path]::DirectorySeparatorChar
    }

    $baseUri = New-Object System.Uri($baseFull)
    $fullUri = New-Object System.Uri([System.IO.Path]::GetFullPath($FullPath))
    $relativeUri = $baseUri.MakeRelativeUri($fullUri).ToString()

    return [System.Uri]::UnescapeDataString($relativeUri).Replace(
        [System.IO.Path]::AltDirectorySeparatorChar,
        [System.IO.Path]::DirectorySeparatorChar
    )
}

function Get-UniquePath {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $Path
    }

    $folder = Split-Path -Parent $Path
    $name = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $extension = [System.IO.Path]::GetExtension($Path)
    $index = 1

    do {
        $candidate = Join-Path $folder ("{0}_{1}{2}" -f $name, $index, $extension)
        $index += 1
    } while (Test-Path -LiteralPath $candidate)

    return $candidate
}

function Assert-TargetAspectRatio {
    param(
        [string]$Ratio,
        [int]$TargetWidth,
        [int]$TargetHeight
    )

    if ($TargetWidth -le 0 -or $TargetHeight -le 0) {
        throw "Szerokosc i wysokosc musza byc wieksze od zera."
    }

    # Fixed: the field has exactly the given size for every photo, whatever its orientation or proportions.
    if ($Ratio -in @("Auto", "Fixed")) {
        return
    }

    $expected = if ($Ratio -eq "9:16") { 9.0 / 16.0 } else { 16.0 / 9.0 }
    $actual = [double]$TargetWidth / [double]$TargetHeight

    if ([Math]::Abs($actual - $expected) -gt 0.001) {
        throw "Rozmiar $TargetWidth x $TargetHeight nie pasuje do proporcji $Ratio."
    }
}

function Get-ImageOrientation {
    param([string]$SourcePath)

    $image = $null

    try {
        $image = [System.Drawing.Image]::FromFile($SourcePath)
        Apply-ExifOrientation -Image $image

        if ($image.Height -gt $image.Width) {
            return "Portrait"
        }

        return "Landscape"
    } finally {
        if ($null -ne $image) {
            $image.Dispose()
        }
    }
}

function Get-TargetSizeForRatio {
    param(
        [string]$Ratio,
        [int]$BaseWidth,
        [int]$BaseHeight,
        [string]$Orientation
    )

    if ($Ratio -eq "Auto") {
        $longSide = [Math]::Max($BaseWidth, $BaseHeight)
        $shortSide = [Math]::Min($BaseWidth, $BaseHeight)

        if ($Orientation -eq "Portrait") {
            return [pscustomobject]@{
                Ratio = "pionowy"
                Width = $shortSide
                Height = $longSide
            }
        }

        return [pscustomobject]@{
            Ratio = "poziomy"
            Width = $longSide
            Height = $shortSide
        }
    }

    return [pscustomobject]@{
        Ratio = $Ratio
        Width = $BaseWidth
        Height = $BaseHeight
    }
}

function Apply-ExifOrientation {
    param([System.Drawing.Image]$Image)

    $orientationId = 0x0112
    if (-not ($Image.PropertyIdList -contains $orientationId)) {
        return
    }

    try {
        $orientation = [BitConverter]::ToUInt16($Image.GetPropertyItem($orientationId).Value, 0)

        switch ($orientation) {
            2 { $Image.RotateFlip([System.Drawing.RotateFlipType]::RotateNoneFlipX) }
            3 { $Image.RotateFlip([System.Drawing.RotateFlipType]::Rotate180FlipNone) }
            4 { $Image.RotateFlip([System.Drawing.RotateFlipType]::Rotate180FlipX) }
            5 { $Image.RotateFlip([System.Drawing.RotateFlipType]::Rotate90FlipX) }
            6 { $Image.RotateFlip([System.Drawing.RotateFlipType]::Rotate90FlipNone) }
            7 { $Image.RotateFlip([System.Drawing.RotateFlipType]::Rotate270FlipX) }
            8 { $Image.RotateFlip([System.Drawing.RotateFlipType]::Rotate270FlipNone) }
        }

        try {
            $Image.RemovePropertyItem($orientationId)
        } catch {
            # Some images expose orientation metadata as read-only.
        }
    } catch {
        # Bad EXIF data should not stop the batch.
    }
}

function Get-JpegCodec {
    $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() |
        Where-Object { $_.MimeType -eq "image/jpeg" } |
        Select-Object -First 1

    if ($null -eq $codec) {
        throw "Nie znaleziono kodeka JPG w systemie."
    }

    return $codec
}

function Get-ResizerCjpegPath {
    # MozJPEG is fetched once per computer: the deployed updater only accepts a fixed 15-file ZIP.
    $sha = '8D7786A47212A807F71275AAA69D59DFF0E38EC07816BACCAB974E40DCE0574A'
    $url = 'https://raw.githubusercontent.com/DariuszTrachimowicz/ResizerJPG/358a6c3fd70a0a3dab90cc00cfed1548629466ce/vendor/cjpeg.exe'

    if ($env:RESIZER_NO_MOZJPEG) {
        return $null
    }

    # AppDomain data is shared by the background runspaces: one download attempt per session.
    $cached = [AppDomain]::CurrentDomain.GetData('ResizerCjpegPath')
    if ($null -ne $cached) {
        if ($cached) { return [string]$cached }
        return $null
    }

    $path = ''
    try {
        $folder = Join-Path $env:LOCALAPPDATA 'DigitalXperts\ResizerJPG\tools'
        $candidate = Join-Path $folder ('cjpeg-' + $sha.Substring(0, 12) + '.exe')
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf) -or
            (Get-FileHash -LiteralPath $candidate -Algorithm SHA256).Hash -ne $sha) {
            [void](New-Item -ItemType Directory -Path $folder -Force)
            $temp = $candidate + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $temp -TimeoutSec 20 -Headers @{ 'User-Agent' = 'DigitalXperts-Resizer' }
                if ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $sha) {
                    throw 'Niepoprawna suma kontrolna kodera MozJPEG.'
                }
                Move-Item -LiteralPath $temp -Destination $candidate -Force
            } finally {
                if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
            }
        }
        $path = $candidate
    } catch {
        $path = ''
    }

    [AppDomain]::CurrentDomain.SetData('ResizerCjpegPath', $path)
    if ($path) { return $path }
    return $null
}

function Get-ResizerEncoderName {
    if (Get-ResizerCjpegPath) { return 'MozJPEG' }
    return 'wbudowany Windows (MozJPEG niedostepny)'
}

function Save-MozJpeg {
    param(
        [System.Drawing.Bitmap]$Bitmap,
        [string]$TargetPath,
        [int]$JpegQuality,
        [string]$CjpegPath
    )

    $bmp = New-Object System.IO.MemoryStream
    $jpeg = New-Object System.IO.MemoryStream
    $process = New-Object System.Diagnostics.Process

    try {
        $Bitmap.Save($bmp, [System.Drawing.Imaging.ImageFormat]::Bmp)

        $process.StartInfo.FileName = $CjpegPath
        # 2x2 keeps the chroma subsampling of the built-in Windows codec.
        $process.StartInfo.Arguments = '-quality {0} -sample 2x2' -f [Math]::Max(1, [Math]::Min(100, $JpegQuality))
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.CreateNoWindow = $true
        $process.StartInfo.RedirectStandardInput = $true
        $process.StartInfo.RedirectStandardOutput = $true
        $process.StartInfo.RedirectStandardError = $true
        # .NET Framework sends the console encoding preamble (UTF-8 BOM) to redirected input, which corrupts the bitmap.
        if ([Console]::InputEncoding.GetPreamble().Length -gt 0) {
            [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
        }
        [void]$process.Start()

        # Output and errors are read while the bitmap is written, so full pipes cannot block.
        $copy = $process.StandardOutput.BaseStream.CopyToAsync($jpeg)
        $errors = $process.StandardError.ReadToEndAsync()
        try {
            $bmp.WriteTo($process.StandardInput.BaseStream)
            $process.StandardInput.Close()
        } catch {
            # The encoder closed its input early; its exit code and message are reported below.
        }

        if (-not $process.WaitForExit(120000)) {
            $process.Kill()
            throw 'Koder MozJPEG nie odpowiada.'
        }
        $copy.Wait()
        if ($process.ExitCode -ne 0) {
            throw ('Koder MozJPEG zwrocil blad {0}: {1}' -f $process.ExitCode, $errors.Result)
        }

        $bytes = $jpeg.ToArray()
        if ($bytes.Length -lt 20 -or $bytes[0] -ne 0xFF -or $bytes[1] -ne 0xD8 -or $bytes[2] -ne 0xFF -or
            $bytes[3] -ne 0xE0 -or [System.Text.Encoding]::ASCII.GetString($bytes, 6, 4) -ne 'JFIF') {
            throw 'Koder MozJPEG zwrocil niepoprawny plik.'
        }

        # cjpeg rounds the BMP density to whole dots per cm (72 DPI becomes 71.12); store exact DPI.
        $dpiX = [int][Math]::Round($Bitmap.HorizontalResolution)
        $dpiY = [int][Math]::Round($Bitmap.VerticalResolution)
        $bytes[13] = 1
        $bytes[14] = [byte]($dpiX -shr 8)
        $bytes[15] = [byte]($dpiX -band 0xFF)
        $bytes[16] = [byte]($dpiY -shr 8)
        $bytes[17] = [byte]($dpiY -band 0xFF)

        [System.IO.File]::WriteAllBytes($TargetPath, $bytes)
    } finally {
        $process.Dispose()
        $jpeg.Dispose()
        $bmp.Dispose()
    }
}

function Save-Jpeg {
    param(
        [System.Drawing.Bitmap]$Bitmap,
        [string]$TargetPath,
        [int]$JpegQuality
    )

    $cjpeg = Get-ResizerCjpegPath
    if ($cjpeg) {
        try {
            Save-MozJpeg -Bitmap $Bitmap -TargetPath $TargetPath -JpegQuality $JpegQuality -CjpegPath $cjpeg
            return
        } catch {
            # Any encoder failure falls back to the built-in Windows codec below.
        }
    }

    $codec = Get-JpegCodec
    $encoderParams = New-Object System.Drawing.Imaging.EncoderParameters(1)
    $encoderParam = $null

    try {
        $safeQuality = [Math]::Max(1, [Math]::Min(100, $JpegQuality))
        $encoderParam = New-Object System.Drawing.Imaging.EncoderParameter(
            [System.Drawing.Imaging.Encoder]::Quality,
            [int64]$safeQuality
        )
        $encoderParams.Param[0] = $encoderParam
        $Bitmap.Save($TargetPath, $codec, $encoderParams)
    } finally {
        if ($null -ne $encoderParam) {
            $encoderParam.Dispose()
        }
        $encoderParams.Dispose()
    }
}

function Get-CropSourceRect {
    # CropX/CropY: position of the frame within its free travel (0 = left/top, 0.5 = centre, 1 = right/bottom).
    # CropZoom: 1 = the largest frame that fits the photo; 2 = half of that size.
    # Below 1 the frame is larger than the photo (negative X/Y): the result gets a white margin.
    param(
        [double]$ImageWidth,
        [double]$ImageHeight,
        [double]$TargetWidth,
        [double]$TargetHeight,
        [double]$CropX = 0.5,
        [double]$CropY = 0.5,
        [double]$CropZoom = 1.0
    )

    $targetRatio = $TargetWidth / $TargetHeight
    if (($ImageWidth / $ImageHeight) -gt $targetRatio) {
        $height = $ImageHeight
        $width = $height * $targetRatio
    } else {
        $width = $ImageWidth
        $height = $width / $targetRatio
    }

    # 0.1 lets a whole 3:1 panorama fit a 9:16 field (it needs 0.19).
    $zoom = [Math]::Max(0.1, [Math]::Min(4.0, $CropZoom))
    $width = $width / $zoom
    $height = $height / $zoom

    return [pscustomobject]@{
        X = ($ImageWidth - $width) * [Math]::Max(0.0, [Math]::Min(1.0, $CropX))
        Y = ($ImageHeight - $height) * [Math]::Max(0.0, [Math]::Min(1.0, $CropY))
        Width = $width
        Height = $height
    }
}

function Resize-Jpeg {
    param(
        [string]$SourcePath,
        [string]$TargetPath,
        [int]$TargetWidth,
        [int]$TargetHeight,
        [string]$ResizeMode,
        [int]$JpegQuality,
        [int]$OutputDpi,
        [double]$CropX = 0.5,
        [double]$CropY = 0.5,
        [double]$CropZoom = 1.0
    )

    $image = $null
    $canvas = $null
    $graphics = $null

    try {
        # true = GDI+ converts an embedded RGB profile (Adobe RGB, ProPhoto, P3) to sRGB.
        $image = [System.Drawing.Image]::FromFile($SourcePath, $true)
        Apply-ExifOrientation -Image $image

        $canvas = New-Object System.Drawing.Bitmap(
            $TargetWidth,
            $TargetHeight,
            [System.Drawing.Imaging.PixelFormat]::Format24bppRgb
        )

        $canvas.SetResolution($OutputDpi, $OutputDpi)

        $graphics = [System.Drawing.Graphics]::FromImage($canvas)
        $graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $graphics.Clear([System.Drawing.Color]::White)

        $sourceX = 0.0
        $sourceY = 0.0
        $sourceWidth = [double]$image.Width
        $sourceHeight = [double]$image.Height
        $targetX = 0.0
        $targetY = 0.0
        $drawWidth = [double]$TargetWidth
        $drawHeight = [double]$TargetHeight

        if ($ResizeMode -eq "Crop") {
            $crop = Get-CropSourceRect -ImageWidth $image.Width -ImageHeight $image.Height `
                -TargetWidth $TargetWidth -TargetHeight $TargetHeight -CropX $CropX -CropY $CropY -CropZoom $CropZoom
            $sourceX = $crop.X
            $sourceY = $crop.Y
            $sourceWidth = $crop.Width
            $sourceHeight = $crop.Height
            if ($CropZoom -lt 1) {
                # The frame reaches past the photo: draw the part that exists, the rest stays white.
                $scaleX = [double]$TargetWidth / $crop.Width
                $scaleY = [double]$TargetHeight / $crop.Height
                $sourceX = [Math]::Max(0.0, $crop.X)
                $sourceY = [Math]::Max(0.0, $crop.Y)
                $sourceWidth = [Math]::Min([double]$image.Width, $crop.X + $crop.Width) - $sourceX
                $sourceHeight = [Math]::Min([double]$image.Height, $crop.Y + $crop.Height) - $sourceY
                $targetX = ($sourceX - $crop.X) * $scaleX
                $targetY = ($sourceY - $crop.Y) * $scaleY
                $drawWidth = $sourceWidth * $scaleX
                $drawHeight = $sourceHeight * $scaleY
            }
        } else {
            $scale = [Math]::Min(
                [double]$TargetWidth / [double]$image.Width,
                [double]$TargetHeight / [double]$image.Height
            )
            $drawWidth = [double]$image.Width * $scale
            $drawHeight = [double]$image.Height * $scale
            $targetX = ([double]$TargetWidth - $drawWidth) / 2.0
            $targetY = ([double]$TargetHeight - $drawHeight) / 2.0
        }

        $sourceRect = New-Object System.Drawing.RectangleF(
            [float]$sourceX,
            [float]$sourceY,
            [float]$sourceWidth,
            [float]$sourceHeight
        )
        $targetRect = New-Object System.Drawing.RectangleF(
            [float]$targetX,
            [float]$targetY,
            [float]$drawWidth,
            [float]$drawHeight
        )

        $graphics.DrawImage($image, $targetRect, $sourceRect, [System.Drawing.GraphicsUnit]::Pixel)
        Save-Jpeg -Bitmap $canvas -TargetPath $TargetPath -JpegQuality $JpegQuality
    } finally {
        if ($null -ne $graphics) {
            $graphics.Dispose()
        }
        if ($null -ne $canvas) {
            $canvas.Dispose()
        }
        if ($null -ne $image) {
            $image.Dispose()
        }
    }
}

function Invoke-BatchResize {
    param(
        [string]$SourceFolder,
        [string]$DestinationFolder,
        [string]$Ratio,
        [string]$ResizeMode,
        [int]$TargetWidth,
        [int]$TargetHeight,
        [int]$JpegQuality,
        [int]$OutputDpi,
        [switch]$IncludeSubfolders,
        [scriptblock]$ShouldCancel = { $false },
        [scriptblock]$OnMessage = { param($Message) Write-Host $Message },
        [scriptblock]$OnProgress = { param($Done, $Total, $Name) }
    )

    if ([string]::IsNullOrWhiteSpace($SourceFolder)) {
        throw "Wybierz folder ze zdjeciami JPG."
    }

    if (-not (Test-Path -LiteralPath $SourceFolder)) {
        throw "Plik lub folder ze zdjeciami nie istnieje: $SourceFolder"
    }

    $sourceItem = Get-Item -LiteralPath $SourceFolder -ErrorAction Stop
    $sourceRoot = if ($sourceItem.PSIsContainer) { $sourceItem.FullName } else { $sourceItem.DirectoryName }
    if ([string]::IsNullOrWhiteSpace($DestinationFolder)) {
        $DestinationFolder = Join-Path $sourceRoot "resize"
    }

    $sourceFull = Get-NormalizedFolderPath -Path $sourceRoot
    $destinationFull = Get-NormalizedFolderPath -Path $DestinationFolder

    if ($sourceFull -eq $destinationFull) {
        throw "Folder wynikowy musi byc inny niz folder ze zdjeciami."
    }

    Assert-TargetAspectRatio -Ratio $Ratio -TargetWidth $TargetWidth -TargetHeight $TargetHeight

    if ($OutputDpi -le 0) {
        throw "DPI musi byc wieksze od zera."
    }

    New-Item -ItemType Directory -Path $DestinationFolder -Force | Out-Null

    if (-not $sourceItem.PSIsContainer) {
        $items = @($sourceItem)
    } elseif ($IncludeSubfolders) {
        $items = Get-ChildItem -LiteralPath $SourceFolder -Recurse -Force -ErrorAction Stop
    } else {
        $items = Get-ChildItem -LiteralPath $SourceFolder -Force -ErrorAction Stop
    }

    $destinationPrefix = $destinationFull + [System.IO.Path]::DirectorySeparatorChar
    $files = @(
        $items |
            Where-Object {
                -not $_.PSIsContainer -and
                ($_.Extension -match '^\.(jpg|jpeg)$') -and
                -not ($sourceItem.PSIsContainer -and (Get-RelativePathCompat -BasePath $sourceRoot -FullPath $_.FullName) -match '(^|[\\/])resize[\\/]') -and
                -not ([System.IO.Path]::GetFullPath($_.FullName).StartsWith(
                    $destinationPrefix,
                    [System.StringComparison]::OrdinalIgnoreCase
                ))
            }
    )

    if ($files.Count -eq 0) {
        throw "Nie znaleziono plikow JPG w wybranym folderze."
    }

    & $OnMessage ("Znaleziono plikow JPG: {0}" -f $files.Count)
    if ($Ratio -eq "Auto") {
        $longSide = [Math]::Max($TargetWidth, $TargetHeight)
        $shortSide = [Math]::Min($TargetWidth, $TargetHeight)
        & $OnMessage ("Format wyniku: Auto - poziome {0} x {1}, pionowe {1} x {0}" -f $longSide, $shortSide)
    } else {
        & $OnMessage ("Format wyniku: {0} ({1} x {2})" -f $Ratio, $TargetWidth, $TargetHeight)
    }
    & $OnMessage ("Tryb: {0}" -f $(if ($ResizeMode -eq "Crop") { "przyciecie do kadru" } else { "dopasowanie z marginesami" }))
    & $OnMessage ("Jakosc JPG: {0}, DPI: {1}, koder: {2}" -f $JpegQuality, $OutputDpi, (Get-ResizerEncoderName))
    & $OnMessage ("Folder wynikowy: {0}" -f $DestinationFolder)

    $done = 0
    $failed = 0
    $cancelled = $false
    & $OnProgress 0 $files.Count ""

    foreach ($file in $files) {
        if (& $ShouldCancel) {
            $cancelled = $true
            break
        }
        $done += 1

        try {
            if ($IncludeSubfolders -and $sourceItem.PSIsContainer) {
                $relativePath = Get-RelativePathCompat -BasePath $sourceRoot -FullPath $file.FullName
            } else {
                $relativePath = $file.Name
            }

            $targetRelativePath = Add-ResizedSuffixToPath -RelativePath $relativePath
            $targetPath = Join-Path $DestinationFolder $targetRelativePath
            $targetFolder = Split-Path -Parent $targetPath
            New-Item -ItemType Directory -Path $targetFolder -Force | Out-Null
            $targetPath = Get-UniquePath -Path $targetPath
            $orientation = if ($Ratio -eq "Auto") { Get-ImageOrientation -SourcePath $file.FullName } else { "" }
            $targetSize = Get-TargetSizeForRatio `
                -Ratio $Ratio `
                -BaseWidth $TargetWidth `
                -BaseHeight $TargetHeight `
                -Orientation $orientation

            Resize-Jpeg `
                -SourcePath $file.FullName `
                -TargetPath $targetPath `
                -TargetWidth $targetSize.Width `
                -TargetHeight $targetSize.Height `
                -ResizeMode $ResizeMode `
                -JpegQuality $JpegQuality `
                -OutputDpi $OutputDpi

            if ($Ratio -eq "Auto") {
                & $OnMessage ("OK: {0} -> {1} ({2} x {3})" -f $file.Name, $targetSize.Ratio, $targetSize.Width, $targetSize.Height)
            } else {
                & $OnMessage ("OK: {0}" -f $file.Name)
            }
        } catch {
            $failed += 1
            & $OnMessage ("BLAD: {0} - {1}" -f $file.Name, $_.Exception.Message)
        }

        & $OnProgress $done $files.Count $file.Name
    }

    return [pscustomobject]@{
        Total = $files.Count
        Done = $done - $failed
        Failed = $failed
        Cancelled = $cancelled
        OutputFolder = $DestinationFolder
    }
}

. (Join-Path $PSScriptRoot 'ResizerUI.ps1')

if ([string]::IsNullOrWhiteSpace($InputFolder) -and $DroppedFolders.Count -eq 0) {
    Show-ResizerWindow
} elseif ($DroppedFolders.Count -gt 0) {
    Show-ResizerWindow -InitialFolders $DroppedFolders
} else {
    if ($OnlineStore) {
        $profile = Apply-OnlineStoreProfile
        $AspectRatio = $profile.AspectRatio
        $Mode = $profile.Mode
        $Width = $profile.Width
        $Height = $profile.Height
        $Quality = $profile.Quality
        $Dpi = $profile.Dpi
    }

    $size = Get-DefaultTargetSize -Ratio $AspectRatio
    if ($Width -le 0) {
        $Width = $size.Width
    }
    if ($Height -le 0) {
        $Height = $size.Height
    }

    $result = Invoke-BatchResize `
        -SourceFolder $InputFolder `
        -DestinationFolder $OutputFolder `
        -Ratio $AspectRatio `
        -ResizeMode $Mode `
        -TargetWidth $Width `
        -TargetHeight $Height `
        -JpegQuality $Quality `
        -OutputDpi $Dpi `
        -IncludeSubfolders:$Recursive

    Write-Host ("Gotowe. Udane: {0}, bledy: {1}, folder: {2}" -f $result.Done, $result.Failed, $result.OutputFolder)
}
