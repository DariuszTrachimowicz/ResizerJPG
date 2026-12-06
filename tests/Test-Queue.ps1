# Copyright (c) 2026 Dariusz Trachimowicz / Digital Xperts
# SPDX-License-Identifier: GPL-3.0-only
# See LICENSE for terms. Distributed WITHOUT ANY WARRANTY.
param([string]$ProgramFolder = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = if ($ProgramFolder) { [IO.Path]::GetFullPath($ProgramFolder) } else { Split-Path -Parent $PSScriptRoot }
Add-Type -AssemblyName System.Drawing
$parseErrors = $null; $tokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ResizerJPG.ps1'), [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) {
        . ([scriptblock]::Create($statement.Extent.Text))
    }
}
$module = Join-Path $root 'ResizerQueue.ps1'
if (Test-Path -LiteralPath $module) { . $module }
function Assert($Condition, $Message) { if (-not $Condition) { throw $Message } }
function Assert-Throws([scriptblock]$Action, [string]$Message) {
    $threw = $false
    try { & $Action | Out-Null } catch { $threw = $true }
    Assert $threw $Message
}
function New-TestJpeg([string]$Path, [int]$Width = 240, [int]$Height = 120, [int]$Exif = 0) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    $bitmap = New-Object Drawing.Bitmap($Width, $Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.Clear([Drawing.Color]::Crimson)
        $graphics.FillRectangle([Drawing.Brushes]::SeaGreen, 0, 0, ([int]($Width / 2)), $Height)
        $bitmap.Save($Path, [Drawing.Imaging.ImageFormat]::Jpeg)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
    if ($Exif) {
        # Minimal little-endian TIFF APP1: orientation SHORT, or malformed ASCII.
        [byte[]]$app1 = @(255,225,0,34,69,120,105,102,0,0,73,73,42,0,8,0,0,0,1,0,18,1,3,0,1,0,0,0,6,0,0,0,0,0,0,0)
        if ($Exif -eq -1) { $app1[22] = 2; $app1[28] = 120; $app1[29] = 121 }
        [byte[]]$jpeg = [IO.File]::ReadAllBytes($Path)
        [IO.File]::WriteAllBytes($Path, [byte[]]($jpeg[0..1] + $app1 + $jpeg[2..($jpeg.Length - 1)]))
    }
}
function Read-TestImage([byte[]]$Bytes, [scriptblock]$Check) {
    $stream = New-Object IO.MemoryStream(,$Bytes)
    $image = $null
    try { $image = [Drawing.Bitmap]::FromStream($stream); & $Check $image } finally {
        if ($null -ne $image) { $image.Dispose() }; $stream.Dispose()
    }
}
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('resizer-queue-test-' + [guid]::NewGuid())
$source = Join-Path $fixture 'input'
$child = Join-Path $source 'child'
$custom = Join-Path $source 'destination'
$landscape = Join-Path $source 'same.JPG'
$portrait = Join-Path $child 'same.jpg'
$exif = Join-Path $child 'rotated.jpeg'
$badExif = Join-Path $child 'bad-exif.jpg'
$corrupt = Join-Path $source 'corrupt.jpg'
$script:failures = 0; $script:passes = 0
function Test([string]$Name, [scriptblock]$Body) {
    try { & $Body; $script:passes++; Write-Host "PASS: $Name" } catch {
        $script:failures++; Write-Host "FAIL: $Name - $($_.Exception.Message)"
    }
}
try {
    New-TestJpeg $landscape
    New-TestJpeg $portrait 120 240
    New-TestJpeg $exif 240 120 6
    New-TestJpeg $badExif 240 120 -1
    New-TestJpeg (Join-Path $source 'resize\generated.jpg')
    New-TestJpeg (Join-Path $child 'RESIZE\generated.jpg')
    New-TestJpeg (Join-Path $custom 'excluded.jpg')
    New-TestJpeg (Join-Path $source 'destination-other\included.jpg')
    [IO.File]::WriteAllText($corrupt, 'not a JPEG')
    $originals = @(Get-ChildItem -LiteralPath $source -File -Recurse | ForEach-Object {
        [pscustomobject]@{ Path = $_.FullName; Hash = (Get-FileHash -LiteralPath $_.FullName).Hash }
    })
    Test 'Required queue APIs are available without loading WPF' {
        foreach ($name in @('Get-ResizerQueueItems','Get-ResizerQueueTargetPath','Invoke-ResizerQueueExport','Get-ResizerPreviewData')) {
            Assert ($null -ne (Get-Command $name -ErrorAction SilentlyContinue)) "Missing queue API: $name"
        }
    }
    Test 'Background runspaces can load only AST core definitions and the queue module' {
        $definitions = @($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] } | ForEach-Object { $_.Extent.Text }) -join "`n"
        $worker = [PowerShell]::Create()
        try {
            $body = 'param($Module,$Path) Add-Type -AssemblyName System.Drawing' + "`n" + $definitions + "`n" + '. $Module; Get-ResizerQueueItems -Paths @($Path)'
            [void]$worker.AddScript($body).AddArgument($module).AddArgument($exif)
            $result = @($worker.Invoke())
            Assert (-not $worker.HadErrors) ($worker.Streams.Error | Out-String)
            Assert ($result.Count -eq 1 -and $result[0].Orientation -eq 'Portrait' -and $result[0].ThumbnailBytes -is [byte[]]) 'Runspace queue data must be portable, EXIF-normalized byte data.'
        } finally { $worker.Dispose() }
    }
    Test 'Overlap deduplicates files and always preserves the outer relative root' {
        foreach ($paths in @(@($child,$source,$landscape), @($landscape,$source,$child))) {
            $items = @(Get-ResizerQueueItems -Paths $paths -IncludeSubfolders -ExcludedFolder $custom)
            Assert ($items.Count -eq 6) 'Expected six unique source JPGs, excluding resize and custom destination.'
            Assert (@($items | Where-Object { $_.Name -ieq 'same.jpg' }).Count -eq 2) 'Same names in different folders must survive.'
            $rotated = @($items | Where-Object FullPath -eq $exif)[0]
            Assert ($rotated.SourceRoot -eq $source -and $rotated.RelativePath -eq 'child\rotated.jpeg') 'Outer root must win regardless of path order.'
            Assert ($rotated.SourcePath -eq $source -and $rotated.SourceName -eq 'input') 'Source group identity must match its canonical root.'
        }
    }
    Test 'EXIF dimensions, malformed EXIF, corrupt items and thumbnail byte contract' {
        $items = @(Get-ResizerQueueItems -Paths @($source) -IncludeSubfolders -ExcludedFolder $custom)
        $rotated = @($items | Where-Object FullPath -eq $exif)[0]
        Assert ($rotated.Width -eq 120 -and $rotated.Height -eq 240 -and $rotated.Orientation -eq 'Portrait') 'EXIF 6 must normalize dimensions.'
        $malformed = @($items | Where-Object FullPath -eq $badExif)[0]
        Assert ($malformed.Width -eq 240 -and $malformed.Orientation -eq 'Landscape' -and -not $malformed.Error) 'Nonnumeric EXIF must not break ingestion.'
        $broken = @($items | Where-Object FullPath -eq $corrupt)[0]
        Assert ([bool]$broken.Error -and $broken.ThumbnailBytes.Length -eq 0) 'Corrupt JPG must remain a visible error item.'
        foreach ($item in @($items | Where-Object { -not $_.Error })) {
            Assert ($item.ThumbnailBytes -is [byte[]]) 'Thumbnail must be a byte array, not WPF.'
            Read-TestImage $item.ThumbnailBytes { param($image)
                Assert ([Math]::Max($image.Width,$image.Height) -le 160) 'Thumbnail exceeds 160 pixels.'
            }
        }
    }
    Test 'Explicit JPG in resize is accepted, custom destination is always excluded' {
        $items = @(Get-ResizerQueueItems -Paths @((Join-Path $source 'resize\generated.jpg'), (Join-Path $custom 'excluded.jpg')) -ExcludedFolder $custom)
        Assert ($items.Count -eq 1 -and $items[0].Name -eq 'generated.jpg') 'Explicit dropped JPG must obey core destination rules.'
        $items = @(Get-ResizerQueueItems -Paths @($source) -ExcludedFolder $custom)
        Assert ($items.Count -eq 2) 'Nonrecursive collection must exclude child files.'
    }
    Test 'Ingestion callbacks, cancellation and missing-path errors' {
        $state = @{ Count = 0; Progress = 0 }
        $items = @(Get-ResizerQueueItems -Paths @($source) -IncludeSubfolders -ShouldCancel { $state.Count -ge 1 } -OnItem { param($item) $state.Count++; 'ignored callback output' } -OnProgress { param($count,$name) $state.Progress = $count })
        Assert ($items.Count -eq 1 -and $state.Progress -eq 1) 'Cancellation must stop scanning between items and suppress callback output.'
        Assert-Throws { Get-ResizerQueueItems -Paths @((Join-Path $fixture 'missing')) } 'Missing paths must report an error.'
    }
    Test 'Target paths preserve hierarchy and reject traversal or source destination' {
        $item = @(Get-ResizerQueueItems -Paths @($source) -IncludeSubfolders -ExcludedFolder $custom | Where-Object FullPath -eq $portrait)[0]
        Assert ((Get-ResizerQueueTargetPath -Item $item) -eq (Join-Path $source 'resize\child\same_R.jpg')) 'Default target lost relative hierarchy.'
        Assert ((Get-ResizerQueueTargetPath -Item $item -DestinationFolder $custom) -eq (Join-Path $custom 'child\same_R.jpg')) 'Custom target lost hierarchy.'
        Assert-Throws { Get-ResizerQueueTargetPath -Item $item -DestinationFolder $source } 'Exact source root destination must be rejected.'
        foreach ($relative in @('..\escape.jpg','child\..\escape.jpg','C:\escape.jpg','\\server\escape.jpg','child\file.jpg:stream')) {
            $unsafe = [pscustomobject]@{ SourceRoot = $source; FullPath = $portrait; RelativePath = $relative }
            Assert-Throws { Get-ResizerQueueTargetPath -Item $unsafe -DestinationFolder $custom } "Unsafe relative path accepted: $relative"
        }
    }
    Test 'Drive-root source and destination paths remain absolute' {
        $driveRoot = [IO.Path]::GetPathRoot($source)
        $item = [pscustomobject]@{ SourceRoot=$driveRoot; FullPath=($driveRoot + 'photo.jpg'); RelativePath='photo.jpg' }
        Assert ((Get-ResizerQueueTargetPath -Item $item) -eq ($driveRoot + 'resize\photo_R.jpg')) 'Drive root must not become a drive-relative working-directory path.'
        Assert-Throws { Get-ResizerQueueTargetPath -Item $item -DestinationFolder $driveRoot } 'Exact drive-root source destination must be rejected.'
        $nested = [pscustomobject]@{ SourceRoot=$source; FullPath=$landscape; RelativePath='photo.jpg' }
        Assert ((Get-ResizerQueueTargetPath -Item $nested -DestinationFolder $driveRoot) -eq ($driveRoot + 'photo_R.jpg')) 'Custom drive-root destination must remain absolute.'
    }
    Test 'Subset export continues after corrupt JPG and never overwrites collisions' {
        $items = @(Get-ResizerQueueItems -Paths @($source) -IncludeSubfolders -ExcludedFolder $custom)
        $selected = @($items | Where-Object { $_.FullPath -in @($portrait,$corrupt,$exif) })
        $destination = Join-Path $fixture 'export'
        $collision = Join-Path $destination 'child\same_R.jpg'
        New-TestJpeg $collision
        $oldHash = (Get-FileHash -LiteralPath $collision).Hash
        $events = New-Object 'Collections.Generic.List[object]'
        $result = Invoke-ResizerQueueExport -Items $selected -DestinationFolder $destination -Ratio Auto -ResizeMode Pad -TargetWidth 2880 -TargetHeight 1920 -JpegQuality 85 -OutputDpi 72 -OnProgress {
            param($done,$total,$item,$success,$output,$errorMessage)
            $events.Add([pscustomobject]@{ Done=$done; Success=$success; Error=$errorMessage; Path=$output }); 'ignored'
        } -OnMessage {}
        Assert ($result.Total -eq 3 -and $result.Done -eq 2 -and $result.Failed -eq 1 -and -not $result.Cancelled) 'Subset export counts are wrong.'
        Assert (@($result.OutputFolders).Count -eq 1 -and $result.OutputFolders[0] -eq $destination) 'OutputFolders must report destination roots.'
        Assert ($events.Count -eq 3 -and $events[2].Done -eq 3 -and @($events | Where-Object { -not $_.Success -and $_.Error }).Count -eq 1) 'Progress must report every attempted file including errors.'
        Assert ((Get-FileHash -LiteralPath $collision).Hash -eq $oldHash) 'Existing target must not be overwritten.'
        Assert (Test-Path -LiteralPath (Join-Path $destination 'child\same_R_1.jpg')) 'Collision must use numbered suffix.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $destination 'same_R.JPG'))) 'Unselected landscape must not be exported.'
        Read-TestImage ([IO.File]::ReadAllBytes((Join-Path $destination 'child\rotated_R.jpeg'))) { param($image)
            Assert ($image.Width -eq 1920 -and $image.Height -eq 2880) 'Makalu EXIF portrait export must be 1920 x 2880.'
            Assert ([Math]::Abs($image.HorizontalResolution - 72) -lt 1) 'Makalu DPI must be 72.'
        }
    }
    Test 'Export cancellation is between files and empty selection is harmless' {
        $items = @(Get-ResizerQueueItems -Paths @($landscape,$portrait))
        $state = @{ Done = 0 }
        $destination = Join-Path $fixture 'cancelled'
        $result = Invoke-ResizerQueueExport -Items $items -DestinationFolder $destination -Ratio Auto -ResizeMode Crop -TargetWidth 288 -TargetHeight 192 -JpegQuality 85 -OutputDpi 72 -ShouldCancel { $state.Done -ge 1 } -OnProgress { param($done) $state.Done = $done } -OnMessage {}
        Assert ($result.Cancelled -and $result.Total -eq 2 -and $result.Done -eq 1 -and $result.Failed -eq 0) 'Cancellation must not start the second file.'
        Assert (@(Get-ChildItem -LiteralPath $destination -Filter '*.jpg' -Recurse).Count -eq 1) 'Cancellation wrote extra files.'
        $empty = Invoke-ResizerQueueExport -Items @() -Ratio Auto -ResizeMode Pad -TargetWidth 288 -TargetHeight 192 -JpegQuality 85 -OutputDpi 72 -OnMessage {}
        Assert ($empty.Total -eq 0 -and $empty.Done -eq 0 -and @($empty.OutputFolders).Count -eq 0) 'Empty selection must not scan any source folder.'
    }
    Test 'Default export reports distinct roots, preserves landscape size and numbers repeat results' {
        $secondRoot = Join-Path $fixture 'second'
        $secondFile = Join-Path $secondRoot 'same.jpg'
        New-TestJpeg $secondFile
        $items = @(Get-ResizerQueueItems -Paths @($landscape,$secondFile,$landscape.ToLowerInvariant()))
        Assert ($items.Count -eq 2) 'File deduplication must be ordinal case-insensitive.'
        $result = Invoke-ResizerQueueExport -Items $items -OnMessage {}
        Assert ($result.Done -eq 2 -and @($result.OutputFolders).Count -eq 2) 'Default export must retain both source roots.'
        $output = Join-Path $source 'resize\same_R.JPG'
        Read-TestImage ([IO.File]::ReadAllBytes($output)) { param($image)
            Assert ($image.Width -eq 2880 -and $image.Height -eq 1920) 'Makalu landscape export must be 2880 x 1920.'
            Assert ([Math]::Abs($image.HorizontalResolution - 72) -lt 1) 'Default export DPI must be 72.'
        }
        $previousHash = (Get-FileHash -LiteralPath $output).Hash
        $result = Invoke-ResizerQueueExport -Items @($items[0]) -TargetWidth 288 -TargetHeight 192 -OnMessage {}
        Assert ($result.Done -eq 1 -and (Test-Path -LiteralPath (Join-Path $source 'resize\same_R_1.JPG'))) 'Repeated export must number outputs.'
        Assert ((Get-FileHash -LiteralPath $output).Hash -eq $previousHash) 'Repeated export replaced a previous result.'
    }
    Test 'Crop position and zoom select the exported part of the photo' {
        # The fixture is green on the left half and crimson on the right half.
        $rect = Get-CropSourceRect -ImageWidth 240 -ImageHeight 120 -TargetWidth 96 -TargetHeight 96
        Assert ($rect.X -eq 60 -and $rect.Y -eq 0 -and $rect.Width -eq 120 -and $rect.Height -eq 120) 'Default frame must be the largest centred one.'
        $rect = Get-CropSourceRect -ImageWidth 240 -ImageHeight 120 -TargetWidth 96 -TargetHeight 96 -CropX 1 -CropY 0 -CropZoom 2
        Assert ($rect.X -eq 180 -and $rect.Y -eq 0 -and $rect.Width -eq 60 -and $rect.Height -eq 60) 'Zoom 2 must halve the frame and keep it inside the photo.'
        $rect = Get-CropSourceRect -ImageWidth 240 -ImageHeight 120 -TargetWidth 96 -TargetHeight 96 -CropX 7 -CropY -3 -CropZoom 99
        Assert ($rect.X -eq 210 -and $rect.Y -eq 0 -and $rect.Width -eq 30) 'Out-of-range values must be clamped.'
        $rect = Get-CropSourceRect -ImageWidth 240 -ImageHeight 120 -TargetWidth 96 -TargetHeight 96 -CropZoom 0.5
        Assert ($rect.X -eq 0 -and $rect.Y -eq -60 -and $rect.Width -eq 240 -and $rect.Height -eq 240) 'Zoom 0.5 must double the frame and centre the photo inside it.'
        $rect = Get-CropSourceRect -ImageWidth 240 -ImageHeight 120 -TargetWidth 96 -TargetHeight 96 -CropY 0 -CropZoom 0.01
        Assert ($rect.Y -eq 0 -and $rect.Height -eq 1200) 'Zoom must not go below 0.1; position 0 keeps the photo at the top of the field.'
        # The reported case: a 1920 x 2880 photo in a 2880 x 1920 field fits whole at zoom 4/9, below the old limit of 0.5.
        $contain = Get-ResizerContainZoom -ImageWidth 1920 -ImageHeight 2880 -FrameWidth 2880 -FrameHeight 1920
        Assert ([Math]::Abs($contain - 4/9) -lt 1e-12) 'A portrait 2:3 photo must fit a landscape 3:2 field at zoom 4/9.'
        $rect = Get-CropSourceRect -ImageWidth 1920 -ImageHeight 2880 -TargetWidth 2880 -TargetHeight 1920 -CropZoom $contain
        Assert ([Math]::Abs($rect.X + 1200) -lt 1e-6 -and [Math]::Abs($rect.Y) -lt 1e-6 -and [Math]::Abs($rect.Width - 4320) -lt 1e-6 -and [Math]::Abs($rect.Height - 2880) -lt 1e-6) 'At the contain zoom the field must take in the whole photo.'

        Assert ((Get-ResizerCropZone -X 300 -Y 150 -Left 150 -Top 0 -Width 300 -Height 300) -eq 'M') 'Inside of the photo must move it.'
        Assert ((Get-ResizerCropZone -X 452 -Y 296 -Left 150 -Top 0 -Width 300 -Height 300) -eq 'BR' -and (Get-ResizerCropZone -X 148 -Y 150 -Left 150 -Top 0 -Width 300 -Height 300) -eq 'L') 'Corners and edges must be recognised.'
        Assert ((Get-ResizerCropZone -X 30 -Y 150 -Left 150 -Top 0 -Width 300 -Height 300) -eq '') 'A point away from the photo is no edge or corner.'
        Assert ((Get-ResizerCropZone -X 20 -Y 8 -Left 0 -Top 0 -Width 40 -Height 16) -eq 'M' -and (Get-ResizerCropZone -X 39 -Y 15 -Left 0 -Top 0 -Width 40 -Height 16) -eq 'BR') 'A small 40 x 16 photo must still be movable and resizable.'

        # The field is 600 x 400 on screen; the 1920 x 2880 photo fills it at 600 x 900, 250 px above and below (zoom 1).
        $fill = @{ FrameWidth=600.0; FrameHeight=400.0; ImageWidth=1920.0; ImageHeight=2880.0; Left=0.0; Top=-250.0; Width=600.0 }
        $moved = Get-ResizerPhotoDrag @fill -StartX 300 -StartY 200 -X 380 -Y 300
        Assert ($moved.CropX -eq 0.5 -and [Math]::Abs($moved.CropY - 0.3) -lt 1e-9 -and $moved.CropZoom -eq 1) 'Dragging the photo down must show a higher part of it; the axis without travel keeps its position.'
        $down = Get-ResizerPhotoDrag @fill -StartX 300 -StartY 200 -X 300 -Y 5200
        $up = Get-ResizerPhotoDrag @fill -StartX 300 -StartY 200 -X 300 -Y -4800
        Assert ($down.CropY -eq 0 -and $up.CropY -eq 1 -and $down.CropZoom -eq 1) 'A photo larger than the field must stop when its edge reaches the field edge.'
        $still = Get-ResizerPhotoDrag @fill -StartX 300 -StartY 200 -X 300 -Y 200
        Assert ($still.CropX -eq 0.5 -and $still.CropY -eq 0.5 -and $still.CropZoom -eq 1) 'A press without movement must keep the photo.'
        # The same photo whole in the field: 266.67 x 400 in the middle; now it moves sideways inside the field.
        $whole = @{ FrameWidth=600.0; FrameHeight=400.0; ImageWidth=1920.0; ImageHeight=2880.0; Left=(600-800/3)/2; Top=0.0; Width=800/3 }
        $right = Get-ResizerPhotoDrag @whole -StartX 300 -StartY 200 -X 5300 -Y 200
        $left = Get-ResizerPhotoDrag @whole -StartX 300 -StartY 200 -X -4700 -Y 900
        Assert ($right.CropX -eq 1 -and $left.CropX -eq 0 -and $left.CropY -eq 0.5 -and [Math]::Abs($right.CropZoom - 4/9) -lt 1e-12) 'A photo smaller than the field must stay inside it and keep its size.'
        $part = Get-ResizerPhotoDrag @whole -StartX 300 -StartY 200 -X 350 -Y 200
        Assert ([Math]::Abs($part.CropX - (500/3 + 50) / (1000/3)) -lt 1e-9) 'A small photo must follow the pointer by the same distance.'
        # Resizing around a point: that point of the photo stays under the same point of the field.
        $centre = Get-ResizerPhotoDrag @fill -Scale 2 -AnchorX 300 -AnchorY 200
        Assert ($centre.CropZoom -eq 2 -and $centre.CropX -eq 0.5 -and $centre.CropY -eq 0.5) 'Doubling around the field centre must keep the centre.'
        $origin = Get-ResizerPhotoDrag @fill -Scale 2 -AnchorX 0 -AnchorY 0
        Assert ($origin.CropZoom -eq 2 -and $origin.CropX -eq 0 -and [Math]::Abs($origin.CropY - 500/1400) -lt 1e-9) 'Doubling around the top-left corner of the field must keep the point shown there.'
        $limits = @((Get-ResizerPhotoDrag @fill -Scale 99 -AnchorX 300 -AnchorY 200).CropZoom, (Get-ResizerPhotoDrag @fill -Scale 0.001 -AnchorX 300 -AnchorY 200).CropZoom)
        Assert ($limits[0] -eq 4 -and $limits[1] -eq 0.1) 'Zoom must stay between 0.1 and 4.'
        $exact = Get-ResizerPhotoDrag @fill -Scale 0.99 -AnchorX 300 -AnchorY 200
        Assert ([Math]::Abs($exact.CropZoom - 0.99) -lt 1e-12) 'The slider and the wheel must get the exact size they ask for.'
        # Corners and edges of the photo resize it around the opposite corner or edge.
        $fill.Zone = 'BR'; $fill.StartX = 600.0; $fill.StartY = 650.0
        $corner = Get-ResizerPhotoDrag @fill -X 1200 -Y 1550
        Assert ([Math]::Abs($corner.CropZoom - 2) -lt 1e-9 -and $corner.CropX -eq 0 -and [Math]::Abs($corner.CropY - 250/1400) -lt 1e-9) 'The bottom-right corner must resize the photo around its top-left corner.'
        $press = Get-ResizerPhotoDrag @fill -X 600 -Y 650
        Assert ($press.CropZoom -eq 1 -and $press.CropY -eq 0.5) 'A press on a corner without movement must keep the photo.'
        $snap = Get-ResizerPhotoDrag @fill -X 606 -Y 659
        Assert ($snap.CropZoom -eq 1) 'A photo within 2 % of filling the field must snap to it.'
        $shrunk = Get-ResizerPhotoDrag @fill -X 270 -Y 155
        Assert ([Math]::Abs($shrunk.CropZoom - 4/9) -lt 1e-12 -and $shrunk.CropX -eq 0) 'A photo dragged close to the whole-photo size must snap to it.'
        # A 99 x 100 photo in a square field: "whole photo" is 99 %, next to 100 %. Each stop must be reachable.
        $close = @{ FrameWidth=500.0; FrameHeight=500.0; ImageWidth=99.0; ImageHeight=100.0; Left=0.0; Top=0.0; Width=1000.0; Zone='R'; StartX=1000.0; StartY=0.0 }
        Assert ((Get-ResizerContainZoom -ImageWidth 99 -ImageHeight 100 -FrameWidth 500 -FrameHeight 500) -eq 0.99) 'The whole-photo zoom of a 99 x 100 photo in a square field must be exactly 0.99.'
        Assert ((Get-ResizerPhotoDrag @close -X 500 -Y 0).CropZoom -eq 1 -and (Get-ResizerPhotoDrag @close -X 495 -Y 0).CropZoom -eq 0.99) 'A drag that lands exactly on one of two close stops must stay on it.'
        Assert ((Get-ResizerPhotoDrag @close -X 499 -Y 0).CropZoom -eq 1 -and (Get-ResizerPhotoDrag @close -X 496 -Y 0).CropZoom -eq 0.99) 'Between two close stops the nearer one must win.'
        Assert ((Get-ResizerWheelZoom -Zoom 1.1 -Delta -120 -ContainZoom 0.99) -eq 1 -and (Get-ResizerWheelZoom -Zoom 1 -Delta -120 -ContainZoom 0.99) -eq 0.99) 'The wheel going down must stop at 100 % first and at the whole photo next.'
        Assert ((Get-ResizerWheelZoom -Zoom 0.99 -Delta 120 -ContainZoom 0.99) -eq 1 -and (Get-ResizerWheelZoom -Zoom 1 -Delta 120 -ContainZoom 0.99) -eq 1.1) 'The wheel going up must stop at 100 % and then leave it.'
        Assert ((Get-ResizerWheelZoom -Zoom 0.9 -Delta 120 -ContainZoom 0.5) -eq 0.9 * 1.1 -and (Get-ResizerWheelZoom -Zoom (0.9 * 1.1) -Delta 120 -ContainZoom 0.5) -eq 1) 'The wheel must not snap before it passes a stop: 90 % goes to 99 %, then to 100 %.'
        # Up n steps and down n steps must end exactly on 100 %; the plain products drift (1.1^3 / 1.1^3 is not 1 in doubles).
        foreach ($count in 1..6) {
            $wheelZoom = 1.0
            foreach ($delta in (@(120) * $count + @(-120) * $count)) { $wheelZoom = Get-ResizerWheelZoom -Zoom $wheelZoom -Delta $delta -ContainZoom 0.5 }
            Assert ($wheelZoom -eq 1) "$count wheel steps up and down must land exactly on 100 %."
        }
        # A side pulled to "whole photo" in a field with a fractional size, then one wheel step up: it must leave for 100 %.
        $pulled = Get-ResizerPhotoDrag -FrameWidth 317.1 -FrameHeight 317.1 -ImageWidth 99 -ImageHeight 100 -Left 0 -Top 0 -Width 634.2 -Zone R -StartX 634.2 -StartY 0 -X 314 -Y 0
        Assert ([Math]::Abs($pulled.CropZoom - 0.99) -lt 1e-12 -and (Get-ResizerWheelZoom -Zoom $pulled.CropZoom -Delta 120 -ContainZoom 0.99) -eq 1) 'After a drag snapped to the whole photo one wheel step up must reach 100 %.'
        Assert ((Get-ResizerWheelZoom -Zoom 0.9899999999999999 -Delta 120 -ContainZoom 0.99) -eq 1) 'A zoom a rounding error away from a stop is on that stop.'
        $given = Get-ResizerPhotoDrag -FrameWidth 317.1 -FrameHeight 317.1 -ImageWidth 99 -ImageHeight 100 -Left 0 -Top 0 -Width 634.2 -Zone R -StartX 634.2 -StartY 0 -X 314 -Y 0 -ContainZoom 0.99
        Assert ($given.CropZoom -eq 0.99) 'A drag must snap to exactly the whole-photo zoom it is given.'
        # A stop of exactly 10 % survives a field measured in fractional screen units.
        $edgeFill = 317.09999999999997 * 10
        $atLimit = Get-ResizerPhotoDrag -FrameWidth 317.09999999999997 -FrameHeight 317.09999999999997 -ImageWidth 3000 -ImageHeight 300 -Left 0 -Top 0 -Width $edgeFill -Zone R -StartX $edgeFill -StartY 0 -X ($edgeFill * 0.1005) -Y 0
        Assert ($atLimit.CropZoom -eq 0.1) 'A photo that fits whole at exactly 10 % must snap to it in a field with a fractional size.'
        # "Whole photo" at 10.1 % sits next to the 10 % minimum: a short pull snaps to it, a long one reaches the minimum.
        $thin = @{ FrameWidth=500.0; FrameHeight=500.0; ImageWidth=1000.0; ImageHeight=101.0; Left=0.0; Top=0.0; Width=1000.0; Zone='R'; StartX=1000.0; StartY=0.0 }
        $thinFill = 500.0 * 1000 / 101
        Assert ((Get-ResizerPhotoDrag @thin -X ($thinFill * 0.1005) -Y 0).CropZoom -eq 0.101 -and (Get-ResizerPhotoDrag @thin -X ($thinFill * 0.05) -Y 0).CropZoom -eq 0.1) 'A stop near the minimum must not block the minimum itself.'
        Assert ((Get-ResizerWheelZoom -Zoom 0.105 -Delta -120 -ContainZoom 0.05) -eq 0.1 -and (Get-ResizerWheelZoom -Zoom 4 -Delta 120 -ContainZoom 0.4) -eq 4) 'The wheel must stay between 0.1 and 4 and ignore a stop below the minimum.'
        Assert ((Get-ResizerContainZoom -ImageWidth 3000 -ImageHeight 300 -FrameWidth 900 -FrameHeight 900) -eq 0.1) 'A photo that fits whole at exactly 10 % must not fall below the minimum by rounding.'
        # A 20:1 panorama fits a square field at 5 %, below the minimum: that stop does not exist.
        $pano = Get-ResizerPhotoDrag -FrameWidth 500 -FrameHeight 500 -ImageWidth 2000 -ImageHeight 100 -Left 0 -Top 200 -Width 2000 -Zone BR -StartX 2000 -StartY 300 -X 0 -Y 200
        Assert ($pano.CropZoom -eq 0.1) 'A corner drag must never go below the minimum zoom.'
        $fill.Zone = 'R'; $fill.StartX = 592.0; $fill.StartY = 200.0
        $edge = Get-ResizerPhotoDrag @fill -X 892 -Y 200
        Assert ([Math]::Abs($edge.CropZoom - 1.5) -lt 1e-9 -and $edge.CropX -eq 0 -and $edge.CropY -eq 0.5) 'The right edge must resize by the pointer movement around the left edge and stay vertically centred.'
        $fill.Zone = 'L'; $fill.StartX = 0.0
        $leftEdge = Get-ResizerPhotoDrag @fill -X -300 -Y 200
        Assert ([Math]::Abs($leftEdge.CropZoom - 1.5) -lt 1e-9 -and $leftEdge.CropX -eq 1 -and $leftEdge.CropY -eq 0.5) 'The left edge must resize around the right edge.'
        $fill.Zone = 'TL'; $fill.StartY = -250.0
        $topLeft = Get-ResizerPhotoDrag @fill -X -600 -Y -1150
        Assert ([Math]::Abs($topLeft.CropZoom - 2) -lt 1e-9 -and $topLeft.CropX -eq 1 -and [Math]::Abs($topLeft.CropY - 1150/1400) -lt 1e-9) 'The top-left corner must resize around the bottom-right corner.'
        $near = Get-ResizerPhotoDrag -FrameWidth 600 -FrameHeight 400 -ImageWidth 1920 -ImageHeight 2880 -Left 0 -Top -250 -Width 606 -Zone BR -StartX 606 -StartY 659 -X 606 -Y 659
        Assert ([Math]::Abs($near.CropZoom - 1.01) -lt 1e-9) 'A press without movement must not snap a photo that is near filling the field.'

        $destination = Join-Path $fixture 'crop-output'
        $item = @(Get-ResizerQueueItems -Paths @($landscape))[0]
        $index = 0
        foreach ($case in @(@(0.0,'green'), @(1.0,'crimson'))) {
            $cropped = $item | Select-Object *, @{n='CropX';e={$case[0]}}, @{n='CropY';e={0.5}}, @{n='CropZoom';e={1.5}}
            $result = Invoke-ResizerQueueExport -Items @($cropped) -DestinationFolder $destination -ResizeMode Crop -TargetWidth 96 -TargetHeight 96 -OnMessage {}
            Assert ($result.Done -eq 1) 'Cropped export must succeed.'
            $name = if ($index) { 'same_R_1.JPG' } else { 'same_R.JPG' }; $index++
            Read-TestImage ([IO.File]::ReadAllBytes((Join-Path $destination $name))) { param($image)
                Assert ($image.Width -eq 96 -and $image.Height -eq 96) 'Cropped export must keep the target size.'
                foreach ($point in @(@(4,48), @(48,48), @(91,48))) {
                    $color = $image.GetPixel($point[0], $point[1])
                    $isGreen = $color.G -gt $color.R
                    Assert ($isGreen -eq ($case[1] -eq 'green')) ('Frame at ' + $case[0] + ' must show only the ' + $case[1] + ' half.')
                }
            }
        }
        $centre = Invoke-ResizerQueueExport -Items @($item) -DestinationFolder $destination -ResizeMode Crop -TargetWidth 96 -TargetHeight 96 -OnMessage {}
        Read-TestImage ([IO.File]::ReadAllBytes((Join-Path $destination 'same_R_2.JPG'))) { param($image)
            Assert ($image.GetPixel(4,48).G -gt $image.GetPixel(4,48).R -and $image.GetPixel(91,48).R -gt $image.GetPixel(91,48).G) 'Items without crop fields must keep the centred frame.'
        }
        # Zoom 0.5: the whole 240 x 120 photo in the middle of a square result, white above and below.
        $options = @{ Width=96; Height=96; Ratio='Auto'; Mode='Crop'; Quality=85; Dpi=72; CropX=0.5; CropY=0.5; CropZoom=0.5 }
        $preview = Get-ResizerPreviewData -Path $landscape -Options $options
        $small = $item | Select-Object *, @{n='CropX';e={0.5}}, @{n='CropY';e={0.5}}, @{n='CropZoom';e={0.5}}
        $smallOut = Join-Path $fixture 'crop-zoom-out'
        [void](Invoke-ResizerQueueExport -Items @($small) -DestinationFolder $smallOut -ResizeMode Crop -TargetWidth 96 -TargetHeight 96 -OnMessage {})
        foreach ($bytes in @($preview.Bytes, [IO.File]::ReadAllBytes((Join-Path $smallOut 'same_R.JPG')))) {
            Read-TestImage $bytes { param($image)
                Assert ($image.Width -eq 96 -and $image.Height -eq 96) 'Zoomed-out result must keep the target size.'
                foreach ($point in @(@(4,6), @(91,6), @(48,90))) {
                    $color = $image.GetPixel($point[0], $point[1])
                    Assert ($color.R -gt 230 -and $color.G -gt 230 -and $color.B -gt 230) 'Zoom 0.5 must leave a white margin above and below the photo.'
                }
                Assert ($image.GetPixel(4,48).G -gt $image.GetPixel(4,48).R -and $image.GetPixel(91,48).R -gt $image.GetPixel(91,48).G) 'Zoom 0.5 must show the whole photo, edge to edge.'
            }
        }
        # Whole photo: the 120 x 240 fixture (green top, crimson bottom) in a 160 x 90 field is 45 px wide in the middle.
        # A field that does not turn: a vertical photo goes into exactly the horizontal size given, in any proportions.
        Assert-TargetAspectRatio -Ratio Fixed -TargetWidth 300 -TargetHeight 130
        $fixedOut = Join-Path $fixture 'fixed-field'
        $fixedResult = Invoke-ResizerQueueExport -Items @(Get-ResizerQueueItems -Paths @($exif)) -DestinationFolder $fixedOut -Ratio Fixed -ResizeMode Crop -TargetWidth 300 -TargetHeight 130
        $fixedImage = [Drawing.Image]::FromFile(@(Get-ChildItem -LiteralPath $fixedOut -File)[0].FullName)
        try { Assert ($fixedResult.Done -eq 1 -and $fixedImage.Width -eq 300 -and $fixedImage.Height -eq 130) 'A fixed field must give every photo exactly the size that was set.' } finally { $fixedImage.Dispose() }
        $fixedPreview = Get-ResizerPreviewData -Path $exif -Options @{ Width=300; Height=130; Ratio='Fixed'; Mode='Crop' }
        $fixedStream = New-Object IO.MemoryStream(,[byte[]]$fixedPreview.Bytes)
        $fixedImage = [Drawing.Image]::FromStream($fixedStream)
        try { Assert ([Math]::Abs($fixedImage.Width / $fixedImage.Height - 300 / 130) -lt 0.02 -and $fixedImage.Width -gt $fixedImage.Height) 'The preview of a fixed field must keep its proportions for a vertical photo.' } finally { $fixedImage.Dispose(); $fixedStream.Dispose() }
        $rotated = @(Get-ResizerQueueItems -Paths @($exif))[0]
        $wholeZoom = Get-ResizerContainZoom -ImageWidth 120 -ImageHeight 240 -FrameWidth 160 -FrameHeight 90
        $options = @{ Width=160; Height=90; Ratio='16:9'; Mode='Crop'; Quality=85; Dpi=72; CropX=0.5; CropY=0.5; CropZoom=$wholeZoom }
        $wholeItem = $rotated | Select-Object *, @{n='CropX';e={0.5}}, @{n='CropY';e={0.5}}, @{n='CropZoom';e={$wholeZoom}}
        $wholeOut = Join-Path $fixture 'crop-whole'
        [void](Invoke-ResizerQueueExport -Items @($wholeItem) -DestinationFolder $wholeOut -ResizeMode Crop -Ratio '16:9' -TargetWidth 160 -TargetHeight 90 -OnMessage {})
        foreach ($bytes in @((Get-ResizerPreviewData -Path $exif -Options $options).Bytes, [IO.File]::ReadAllBytes(@(Get-ChildItem -LiteralPath $wholeOut -File)[0].FullName))) {
            Read-TestImage $bytes { param($image)
                Assert ($image.Width -eq 160 -and $image.Height -eq 90) 'The whole-photo result must keep the target size.'
                foreach ($x in 10,45,115,150) { $color = $image.GetPixel($x, 45); Assert ($color.R -gt 230 -and $color.G -gt 230 -and $color.B -gt 230) 'A whole portrait photo in a landscape field must have white on both sides.' }
                Assert ($image.GetPixel(80,4).G -gt $image.GetPixel(80,4).R -and $image.GetPixel(80,85).R -gt $image.GetPixel(80,85).G) 'The whole photo must be visible from its top edge to its bottom edge.'
                # The photo is 45 px wide, from x = 57.5 to 102.5: colour just inside both edges, white just outside.
                foreach ($x in 61,99) { Assert ($image.GetPixel($x,4).G -gt $image.GetPixel($x,4).R + 40) 'The whole photo must keep its full width.' }
                foreach ($x in 52,108) { $color = $image.GetPixel($x, 4); Assert ($color.R -gt 230 -and $color.G -gt 230 -and $color.B -gt 230) 'The whole photo must not be wider than its proportions allow.' }
            }
        }
        # Frame 60 px wide at x = 45..105 lies inside the green half only when both the position and the zoom are applied.
        $options = @{ Width=96; Height=96; Ratio='Auto'; Mode='Crop'; Quality=85; Dpi=72; CropX=0.25; CropY=0.5; CropZoom=2.0 }
        $preview = Get-ResizerPreviewData -Path $landscape -Options $options
        $cropped = $item | Select-Object *, @{n='CropX';e={0.25}}, @{n='CropY';e={0.5}}, @{n='CropZoom';e={2.0}}
        [void](Invoke-ResizerQueueExport -Items @($cropped) -DestinationFolder $destination -ResizeMode Crop -TargetWidth 96 -TargetHeight 96 -OnMessage {})
        foreach ($bytes in @($preview.Bytes, [IO.File]::ReadAllBytes((Join-Path $destination 'same_R_3.JPG')))) {
            Read-TestImage $bytes { param($image)
                foreach ($x in 4,48,91) { Assert ($image.GetPixel($x,48).G -gt $image.GetPixel($x,48).R) 'Result preview and export must use the same position and zoom.' }
            }
        }
    }
    Test 'Vertical crop position reaches preview and export alike' {
        # The EXIF-rotated fixture is 120 x 240 with one colour in the top half and the other in the bottom half.
        $rotated = @(Get-ResizerQueueItems -Paths @($exif))[0]
        $green = @{}
        foreach ($index in 0,1) {
            $y = @(0.25, 0.75)[$index]
            $options = @{ Width=96; Height=96; Ratio='Auto'; Mode='Crop'; Quality=85; Dpi=72; CropX=0.5; CropY=$y; CropZoom=2.0 }
            $destination = Join-Path $fixture "crop-vertical-$index"
            $cropped = $rotated | Select-Object *, @{n='CropX';e={0.5}}, @{n='CropY';e={$y}}, @{n='CropZoom';e={2.0}}
            $result = Invoke-ResizerQueueExport -Items @($cropped) -DestinationFolder $destination -ResizeMode Crop -TargetWidth 96 -TargetHeight 96 -OnMessage {}
            Assert ($result.Done -eq 1) 'Vertical crop export must succeed.'
            $exported = [IO.File]::ReadAllBytes(@(Get-ChildItem -LiteralPath $destination -File)[0].FullName)
            $green[$index] = @()
            foreach ($bytes in @((Get-ResizerPreviewData -Path $exif -Options $options).Bytes, $exported)) {
                Read-TestImage $bytes { param($image)
                    Assert ($image.Width -eq 96 -and $image.Height -eq 96) 'Vertical crop must keep the target size.'
                    foreach ($row in 4,48,91) { $green[$index] += ($image.GetPixel(48,$row).G -gt $image.GetPixel(48,$row).R) }
                }
            }
        }
        # EXIF orientation 6 turns the stored left (green) half into the top half.
        Assert (@($green[0] | Where-Object { $_ }).Count -eq 6 -and @($green[1] | Where-Object { $_ }).Count -eq 0) 'The upper frame must show the green half and the lower frame the crimson half, in preview and export.'
    }
    Test 'Immediate cancellation writes no output and invalid options fail before writing' {
        $items = @(Get-ResizerQueueItems -Paths @($landscape))
        $destination = Join-Path $fixture 'no-writes'
        $result = Invoke-ResizerQueueExport -Items $items -DestinationFolder $destination -ShouldCancel { $true }
        Assert ($result.Cancelled -and $result.Done -eq 0 -and -not (Test-Path -LiteralPath $destination)) 'Pre-cancelled export must not create a destination.'
        Assert-Throws { Invoke-ResizerQueueExport -Items $items -DestinationFolder $destination -Ratio '16:9' -TargetWidth 100 -TargetHeight 100 } 'Invalid aspect ratio must fail before processing.'
        Assert-Throws { Invoke-ResizerQueueExport -Items $items -DestinationFolder $destination -OutputDpi 0 } 'Invalid DPI must be rejected.'
        Assert (-not (Test-Path -LiteralPath $destination)) 'Invalid options created an output folder.'
    }
    Test 'Result preview decodes real target codec output and Pad/Crop visibly differ' {
        $options = @{ Width=2880; Height=1920; Ratio='Auto'; Mode='Pad'; Quality=85; Dpi=72 }
        $preview = Get-ResizerPreviewData -Path $exif -Options $options
        Assert ($preview.SourceWidth -eq 120 -and $preview.SourceHeight -eq 240 -and $preview.TargetWidth -eq 1920 -and $preview.TargetHeight -eq 2880) 'Preview metadata must be EXIF-normalized.'
        Assert ($preview.Width -eq 1920 -and $preview.Height -eq 2880 -and $preview.Bytes -is [byte[]]) 'Result preview must not scale down the encoded target.'
        Assert ($preview.Bytes[0] -eq 255 -and $preview.Bytes[1] -eq 216) 'Result preview must use actual JPEG codec bytes.'
        Read-TestImage $preview.Bytes { param($image)
            Assert ($image.Width -eq 1920 -and $image.Height -eq 2880) 'Encoded JPEG dimensions differ from metadata.'
            $color = $image.GetPixel(2,2)
            Assert ($color.R -gt 245 -and $color.G -gt 245 -and $color.B -gt 245) 'Pad must leave a white margin.'
        }
        $options.Mode = 'Crop'; $options.Quality = 20
        $crop = Get-ResizerPreviewData -Path $exif -Options $options
        Read-TestImage $crop.Bytes { param($image)
            $color = $image.GetPixel(2,2)
            Assert ($color.R -lt 245 -or $color.G -lt 245 -or $color.B -lt 245) 'Crop must fill the target.'
        }
        Assert ($crop.Bytes.Length -ne $preview.Bytes.Length) 'Preview ignored mode/quality.'
        $options.Quality = 85
        $betterCrop = Get-ResizerPreviewData -Path $exif -Options $options
        Assert ([Convert]::ToBase64String($crop.Bytes) -ne [Convert]::ToBase64String($betterCrop.Bytes)) 'JPEG preview must reflect quality for the same mode and target.'
        Assert-Throws { Get-ResizerPreviewData -Path $corrupt -Options $options } 'Corrupt preview must surface an error.'
    }
    Test 'Original preview limits raster allocation and keeps original dimension metadata' {
        $large = Join-Path $fixture 'large.jpg'
        New-TestJpeg $large 3000 1500
        $preview = Get-ResizerPreviewData -Path $large -Options @{ Width=2880; Height=1920; Ratio='Auto'; Mode='Pad'; Quality=85; Dpi=72 } -Original
        Assert ($preview.SourceWidth -eq 3000 -and $preview.SourceHeight -eq 1500 -and $preview.Width -eq 2048 -and $preview.Height -eq 1024) 'Original preview must be bounded while retaining source metadata.'
        Read-TestImage $preview.Bytes { param($image) Assert ($image.Width -eq 2048 -and $image.Height -eq 1024) 'Original byte dimensions mismatch.' }
        $rotated = Get-ResizerPreviewData -Path $exif -Original
        Assert ($rotated.Width -eq 120 -and $rotated.Height -eq 240) 'Original preview must apply EXIF without upscaling.'
    }
    Test 'Preview deletes only its unique temporary leaf and releases handles' {
        $temporary = Join-Path $fixture 'preview-temp'
        [void][IO.Directory]::CreateDirectory($temporary)
        $sentinel = Join-Path $temporary 'keep.txt'
        [IO.File]::WriteAllText($sentinel, 'keep')
        $oldTemp = $env:TEMP; $oldTmp = $env:TMP
        try {
            $env:TEMP = $temporary; $env:TMP = $temporary
            $null = Get-ResizerPreviewData -Path $landscape -Options @{ Width=288; Height=192 }
            Assert (@(Get-ChildItem -LiteralPath $temporary -File).Count -eq 1 -and (Test-Path -LiteralPath $sentinel)) 'Preview leaked a temp file or deleted another file.'
        } finally { $env:TEMP = $oldTemp; $env:TMP = $oldTmp }
    }
    Test 'All source files remain byte-identical and unlocked' {
        foreach ($original in $originals) {
            Assert ((Get-FileHash -LiteralPath $original.Path).Hash -eq $original.Hash) 'Source SHA changed.'
            $handle = [IO.File]::Open($original.Path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            $handle.Dispose()
        }
    }
    Write-Host ("Queue tests: {0} passed, {1} failed (PowerShell {2})." -f $script:passes,$script:failures,$PSVersionTable.PSVersion)
    if ($script:failures) { throw "Queue tests failed: $script:failures" }
} finally {
    $resolved = [IO.Path]::GetFullPath($fixture)
    $prefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\resizer-queue-test-'
    if ($resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
