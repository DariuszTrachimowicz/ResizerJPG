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
        Assert ($rect.Y -eq 0 -and $rect.Height -eq 240) 'Zoom must not go below 0.5; position 0 keeps the photo at the top of the frame.'

        # Dragging: a 600 x 300 displayed photo with a square 300 x 300 frame at x = 150 (zoom 1).
        $frame = @{ Left=150.0; Top=0.0; Width=300.0; Height=300.0; BaseWidth=300.0; ImageWidth=600.0; ImageHeight=300.0; StartX=300.0; StartY=150.0 }
        Assert ((Get-ResizerCropZone -X 300 -Y 150 -Left 150 -Top 0 -Width 300 -Height 300) -eq 'M') 'Inside of the frame must move it.'
        Assert ((Get-ResizerCropZone -X 452 -Y 296 -Left 150 -Top 0 -Width 300 -Height 300) -eq 'BR' -and (Get-ResizerCropZone -X 148 -Y 150 -Left 150 -Top 0 -Width 300 -Height 300) -eq 'L') 'Corners and edges must be recognised.'
        Assert ((Get-ResizerCropZone -X 30 -Y 150 -Left 150 -Top 0 -Width 300 -Height 300) -eq '') 'Outside of the frame must not start a drag.'
        $moved = Get-ResizerCropDrag -Zone M @frame -X 1000 -Y 150
        Assert ($moved.CropX -eq 1 -and $moved.CropY -eq 0.5 -and $moved.CropZoom -eq 1) 'Moving must stop at the photo edge and keep the size.'
        $frame.StartX = 450.0; $frame.StartY = 300.0
        $corner = Get-ResizerCropDrag -Zone BR @frame -X 300 -Y 150
        Assert ($corner.CropZoom -eq 2 -and [Math]::Abs($corner.CropX - 150/450) -lt 1e-9 -and $corner.CropY -eq 0) 'Bottom-right corner must resize around the top-left corner.'
        $narrow = Get-ResizerCropDrag -Zone M -Left 0 -Top 0 -Width 399.6 -Height 266.4 -BaseWidth 399.6 -ImageWidth 400 -ImageHeight 266.4 -StartX 200 -StartY 100 -X 200 -Y 100 -CropX 0 -CropY 0.5
        $flat = Get-ResizerCropDrag -Zone M -Left 0 -Top 0.4 -Width 400 -Height 266 -BaseWidth 400 -ImageWidth 400 -ImageHeight 266.4 -StartX 200 -StartY 100 -X 260 -Y 180 -CropX 0.5 -CropY 1
        Assert ($narrow.CropX -eq 0 -and $narrow.CropY -eq 0.5 -and $flat.CropX -eq 0.5 -and $flat.CropY -eq 1) 'Travel below half a displayed pixel must keep the starting position on that axis.'
        $oneAxis = Get-ResizerCropDrag -Zone BR @frame -X 390 -Y 300
        Assert ([Math]::Abs($oneAxis.CropZoom - 300/270) -lt 1e-9) 'A corner dragged along one axis must still resize the frame.'
        $still = Get-ResizerCropDrag -Zone BR @frame -X 450 -Y 300
        Assert ($still.CropZoom -eq 1 -and $still.CropX -eq 0.5) 'A press without movement must keep the frame.'
        $offset = Get-ResizerCropDrag -Zone R -Left 150 -Top 0 -Width 300 -Height 300 -BaseWidth 300 -ImageWidth 600 -ImageHeight 300 -StartX 442 -StartY 150 -X 392 -Y 150
        Assert ([Math]::Abs($offset.CropZoom - 300/250) -lt 1e-9) 'A press 8 px inside the edge must resize by the pointer movement only.'
        Assert ((Get-ResizerCropZone -X 20 -Y 8 -Left 0 -Top 0 -Width 40 -Height 16) -eq 'M' -and (Get-ResizerCropZone -X 39 -Y 15 -Left 0 -Top 0 -Width 40 -Height 16) -eq 'BR') 'A small 40 x 16 frame must still be movable and resizable.'
        $frame.StartX = 150.0
        $edge = Get-ResizerCropDrag -Zone L @frame -X 300 -Y 150
        Assert ($edge.CropZoom -eq 2 -and [Math]::Abs($edge.CropX - 300/450) -lt 1e-9 -and $edge.CropY -eq 0.5) 'Left edge must resize around the right edge and stay vertically centred.'
        $frame.StartX = 450.0
        $tiny = Get-ResizerCropDrag -Zone BR @frame -X 151 -Y 1
        $huge = Get-ResizerCropDrag -Zone BR @frame -X 5000 -Y 5000
        Assert ($tiny.CropZoom -eq 4 -and $huge.CropZoom -eq 0.5 -and $huge.CropY -eq 0) 'Resizing must stay between zoom 0.5 and 4 and keep the anchored corner.'
        $snap = Get-ResizerCropDrag -Zone BR @frame -X 455 -Y 305
        Assert ($snap.CropZoom -eq 1) 'A frame within 2 % of the full photo must snap to it.'
        $near = Get-ResizerCropDrag -Zone B -Left 0 -Top 0 -Width 100 -Height 11 -BaseWidth 101 -ImageWidth 200 -ImageHeight 100 -StartX 50 -StartY 11 -X 50 -Y 11
        Assert ([Math]::Abs($near.CropZoom - 1.01) -lt 1e-9) 'A press without movement must not snap a frame that is near the full photo.'
        # A 600 x 600 frame around the 600 x 300 photo: the photo must stay inside the frame.
        $outer = @{ Zone='M'; Left=0.0; Top=-150.0; Width=600.0; Height=600.0; BaseWidth=300.0; ImageWidth=600.0; ImageHeight=300.0; StartX=300.0; StartY=150.0 }
        $down = Get-ResizerCropDrag @outer -X 300 -Y 1150
        $up = Get-ResizerCropDrag @outer -X 300 -Y -850
        Assert ($down.CropY -eq 0 -and $up.CropY -eq 1 -and $down.CropZoom -eq 0.5 -and $down.CropX -eq 0.5) 'A frame larger than the photo must stop when the photo touches its edge.'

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
