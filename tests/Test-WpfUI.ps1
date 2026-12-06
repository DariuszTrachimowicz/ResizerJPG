# Copyright (c) 2026 Dariusz Trachimowicz / Digital Xperts
# SPDX-License-Identifier: GPL-3.0-only
# See LICENSE for terms. Distributed WITHOUT ANY WARRANTY.
param([string]$ProgramFolder = '', [switch]$LiveUpdates, [switch]$QueueContractOnly)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = if ($ProgramFolder) { [IO.Path]::GetFullPath($ProgramFolder) } else { Split-Path -Parent $PSScriptRoot }
Add-Type -AssemblyName System.Drawing,PresentationFramework,PresentationCore,WindowsBase

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Get-VisualNodes($Node) {
    $Node
    if ($Node -is [Windows.Media.Visual] -or $Node -is [Windows.Media.Media3D.Visual3D]) {
        for ($index = 0; $index -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Node); $index++) {
            Get-VisualNodes ([Windows.Media.VisualTreeHelper]::GetChild($Node, $index))
        }
    }
}

function Assert-QueueTemplate($List, [switch]$IncludeCheckbox) {
    Assert ($null -ne $List.ItemTemplate) 'Photo queue must render individual photo viewmodels, not folder sources.'
    $nodes = @(Get-VisualNodes ($List.ItemTemplate.LoadContent()))
    $thumbnailBindings = @($nodes | Where-Object {
        if ($_ -is [Windows.Controls.Image]) {
            $binding = [Windows.Data.BindingOperations]::GetBinding($_, [Windows.Controls.Image]::SourceProperty)
            $null -ne $binding -and $binding.Path.Path -eq 'Thumbnail'
        }
    })
    Assert ($thumbnailBindings.Count -gt 0) 'Photo queue must display the photo viewmodel Thumbnail ImageSource.'
    if ($IncludeCheckbox) {
        $toggles = @($nodes | Where-Object { $_ -is [Windows.Controls.CheckBox] -and $_.Tag -eq 'PhotoToggle' })
        Assert ($toggles.Count -eq 1) 'Each photo needs its own PhotoToggle inclusion checkbox.'
        $binding = [Windows.Data.BindingOperations]::GetBinding($toggles[0], [Windows.Controls.Primitives.ToggleButton]::IsCheckedProperty)
        Assert ($null -ne $binding -and $binding.Path.Path -eq 'IsIncluded' -and $binding.Mode -eq 'TwoWay') 'PhotoToggle must bind IsIncluded TwoWay independently of preview selection.'
    }
}

# Load XAML without showing a window for the non-interactive TDD red cycle.
[xml]$contractXaml = Get-Content -LiteralPath (Join-Path $root 'ResizerWindow.xaml') -Raw
$contractReader = New-Object Xml.XmlNodeReader($contractXaml)
try { $contractWindow = [Windows.Markup.XamlReader]::Load($contractReader) } finally { $contractReader.Dispose() }
$contractSources = $contractWindow.FindName('Sources')
Assert ($contractSources -is [Windows.Controls.ListBox]) 'Sources must be a flat ListBox of photos.'
Assert-QueueTemplate $contractSources -IncludeCheckbox
$contractFilmstrip = $contractWindow.FindName('Filmstrip')
Assert ($contractFilmstrip -is [Windows.Controls.ListBox]) 'Photo queue must expose the synchronized thumbnail filmstrip.'
Assert-QueueTemplate $contractFilmstrip
$requiredNames = @(
    'MainLayout',
    'Before','After','Preview','PreviewSurface','PreviewScroll','EmptyPreview','EmptyText','DropHighlight',
    'Profile','Ratio','Preset','WidthBox','HeightBox','DpiBox','Quality','QualityNumber','Mode','FitPad','FitCrop',
    'DimensionsExpander','Settings','BrandLink','BrandLogo','UpdatesButton','UpdatesCaption','VersionFooter',
    'InstalledVersion','RepositoryLink','UpdateOverlay','CheckUpdate','InstallUpdate','CloseUpdates','AutoUpdate',
    'UpdateStatus','UpdateProgress','LogOverlay','Log','LogButton','CloseLog','AddFolder','AddFiles','RemoveSource',
    'ClearSources','Recursive','SelectAll','Output','ChooseOutput','DefaultOutput','OutputExample','OutputFilename',
    'SelectionCount','StartButton','StartCaption','Cancel','OpenOutput','Status','Progress','PhotoName',
    'PhotoDimensions','PreviewTitle','PrevPhoto','NextPhoto','PhotoCounter','Zoom','ZoomCaption','ZoomIn','ZoomOut','FitView',
    'FolderPlusIcon','ImagesIcon','TrashIcon','PrevIcon','NextIcon','EmptyImageIcon','OutputFolderIcon',
    'ResetIcon','PlayIcon','StopIcon','UpdatesIcon','CloseUpdatesIcon','CloseLogIcon'
)
foreach ($name in $requiredNames) {
    Assert ($null -ne $contractWindow.FindName($name)) ('Required event-binding control missing: ' + $name)
}
Assert ($contractWindow.FindName('PreviewSurface') -is [Windows.Controls.Grid]) 'PreviewSurface must remain a Grid around PreviewScroll.'
Assert ($contractWindow.FindName('PreviewScroll') -is [Windows.Controls.ScrollViewer]) 'PreviewScroll must support zoomed photo scrolling.'
Assert ($contractWindow.FindName('PreviewScroll').Focusable) 'PreviewScroll must be keyboard focusable for accessible scrolling.'
Assert ($contractWindow.FindName('Settings') -is [Windows.Controls.StackPanel]) 'Settings must remain a StackPanel for shared enable/disable.'
Assert ($contractWindow.FindName('Output').IsReadOnly -and $contractWindow.FindName('OutputFilename').IsReadOnly) 'Output paths and _R filename examples must not be editable.'
Assert ($contractWindow.FindName('OutputExample') -is [Windows.Controls.TextBox] -and $contractWindow.FindName('OutputExample').IsReadOnly) 'Full output path must be a selectable read-only TextBox.'
Assert ($contractWindow.FindName('SelectAll') -is [Windows.Controls.CheckBox] -and $contractWindow.FindName('SelectAll').IsThreeState) 'SelectAll must be a tri-state checkbox.'
Assert ($contractWindow.FindName('Mode').Visibility -eq 'Collapsed') 'Legacy Pad/Crop ComboBox must be collapsed.'
Assert ($contractWindow.FindName('Zoom').Minimum -eq 100 -and $contractWindow.FindName('Zoom').Maximum -eq 400) 'Photo zoom must span fitted 100 to 400 percent.'
Assert ($contractWindow.FindName('Cancel').Visibility -eq 'Collapsed') 'Stop action must be collapsed before processing.'
Write-Host 'PASS: queue thumbnails, inclusion binding and named XAML contract.'
if ($QueueContractOnly) { return }

$parseErrors = $null
$parseTokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ResizerJPG.ps1'), [ref]$parseTokens, [ref]$parseErrors)
Assert ($parseErrors.Count -eq 0) 'CLI script must remain parseable in Windows PowerShell 5.1.'
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) { . ([scriptblock]::Create($statement.Extent.Text)) }
}
. (Join-Path $root 'ResizerUI.ps1')
$metadata = Get-ResizerAppInfo -Directory $root

function Invoke-UiClick($Button) {
    $Button.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Button]::ClickEvent)))
}

function Invoke-UiEscape($Window) {
    $event = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($Window), [Environment]::TickCount, [Windows.Input.Key]::Escape)
    $event.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent
    $Window.RaiseEvent($event)
    Assert ($event.Handled) 'An open modal must handle Escape rather than passing it to the main view.'
    Invoke-ResizerUiEvents
}

function Wait-UiIdle($Ui, [string]$Operation) {
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    do {
        Invoke-ResizerUiEvents
        if (-not $Ui.State.Scanning -and -not $Ui.State.PreviewBusy -and -not $Ui.State.Busy) { return }
        Start-Sleep -Milliseconds 20
    } while ([DateTime]::UtcNow -lt $deadline)
    throw ('Timed out waiting for ' + $Operation + ': Scanning=' + $Ui.State.Scanning + '; PreviewBusy=' + $Ui.State.PreviewBusy + '; Busy=' + $Ui.State.Busy)
}

function Invoke-PhotoDrop($Window, [string[]]$Paths) {
    $data = New-Object Windows.DataObject
    $data.SetData([Windows.DataFormats]::FileDrop, $Paths)
    $constructor = [Windows.DragEventArgs].GetConstructors([Reflection.BindingFlags]'Instance,NonPublic')[0]
    $parameters = New-Object 'object[]' 5
    $parameters[0] = $data.PSObject.BaseObject
    $parameters[1] = [Windows.DragDropKeyStates]::None
    $parameters[2] = [Windows.DragDropEffects]::Copy
    $parameters[3] = $Window.PSObject.BaseObject
    $parameters[4] = (New-Object Windows.Point(0,0)).PSObject.BaseObject
    $drag = $constructor.Invoke($parameters)
    $drag.RoutedEvent = [Windows.DragDrop]::PreviewDragOverEvent
    $Window.RaiseEvent($drag)
    Assert ($drag.Effects -eq [Windows.DragDropEffects]::Copy) 'Photo and folder drag-over must be accepted.'
    $drag.RoutedEvent = [Windows.DragDrop]::PreviewDropEvent
    $drag.Handled = $false
    $Window.RaiseEvent($drag)
}

function Assert-ExportImage([string]$Path, [int]$Width, [int]$Height, [int]$Dpi = 72) {
    Assert (Test-Path -LiteralPath $Path -PathType Leaf) ('Missing safe suffixed export: ' + $Path)
    $image = [Drawing.Image]::FromFile($Path)
    try {
        Assert ($image.Width -eq $Width -and $image.Height -eq $Height) ('Incorrect Makalu dimensions ' + $image.Width + ' x ' + $image.Height + ': ' + $Path)
        Assert ([Math]::Abs($image.HorizontalResolution - $Dpi) -lt 1 -and [Math]::Abs($image.VerticalResolution - $Dpi) -lt 1) ('Incorrect export DPI: ' + $Path)
    } finally { $image.Dispose() }
}

function Save-UiRender($Window, [int]$Width, [int]$Height, [string]$Name) {
    $Window.Width = $Width
    $Window.Height = $Height
    $Window.UpdateLayout()
    Invoke-ResizerUiEvents
    Assert ($Window.Content.ActualWidth -gt 0 -and $Window.Content.ActualHeight -gt 0) 'Rendered client surface must not be blank.'
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$Window.Content.ActualWidth, [int]$Window.Content.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($Window.Content)
    $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create((Join-Path $PSScriptRoot $Name))
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
}

$fixture = Join-Path ([IO.Path]::GetTempPath()) ('resizer-wpf-test-' + [guid]::NewGuid())
$previousConfigDir = $env:RESIZER_CONFIG_DIR
$sourceA = Join-Path $fixture 'Kolekcja'
$sourceB = Join-Path $fixture 'Inne zdjecia'
$originalHashes = @{}
[void](New-Item -ItemType Directory -Path $sourceA, $sourceB, (Join-Path $sourceB 'child'), (Join-Path $sourceB 'resize'))
try {
    # Saved sizes and other settings of this run stay in the fixture, away from the real ones.
    $env:RESIZER_CONFIG_DIR = Join-Path $fixture 'config'
    [void](New-Item -ItemType Directory -Path $env:RESIZER_CONFIG_DIR)
    [IO.File]::WriteAllText((Join-Path $env:RESIZER_CONFIG_DIR 'settings.json'), '{"Sizes":["00300 x 200","300 x 200","junk","0 x 5",["400","x","400"],"900 x 900\n","700 x 900"]}')
    foreach ($size in @(@(480,720,'produkt-pion.jpg'), @(720,480,'produkt-poziom.jpg'))) {
        $image = New-Object Drawing.Bitmap($size[0], $size[1])
        $g = [Drawing.Graphics]::FromImage($image)
        try {
            $g.Clear([Drawing.Color]::White)
            $g.FillRectangle([Drawing.Brushes]::DarkCyan,100,100,240,260)
            $g.FillEllipse([Drawing.Brushes]::Coral,155,155,120,120)
            $image.Save((Join-Path $sourceA $size[2]), [Drawing.Imaging.ImageFormat]::Jpeg)
        } finally { $g.Dispose(); $image.Dispose() }
    }
    Copy-Item -LiteralPath (Join-Path $sourceA 'produkt-pion.jpg') -Destination (Join-Path $sourceB 'inne.jpg')
    Copy-Item -LiteralPath (Join-Path $sourceA 'produkt-pion.jpg') -Destination (Join-Path $sourceB 'resize\ignored_R.jpg')
    foreach ($path in @((Join-Path $sourceA 'produkt-pion.jpg'), (Join-Path $sourceA 'produkt-poziom.jpg'), (Join-Path $sourceB 'inne.jpg'))) {
        $originalHashes[$path] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
    $script:uiFailure = ''
    Show-ResizerWindow -InitialFolders @($sourceA) -OnShown {
        param($window)
        $ui = $window.Tag
        try {
            Assert ($ui.ContainsKey('QueueItems')) 'Window.Tag must expose QueueItems rather than folder source state.'
            Assert ($ui.ContainsKey('State') -and $ui.State -is [hashtable]) 'Window.Tag must expose asynchronous State.'
            foreach ($key in @('Scanning','Busy','PreviewBusy','Cancelling')) { Assert ($ui.State.ContainsKey($key)) ('Missing asynchronous state: ' + $key) }
            Wait-UiIdle $ui 'initial scan and preview'
            Assert ($ui.QueueItems -is [Collections.Specialized.INotifyCollectionChanged]) 'QueueItems must be an observable photo collection.'
            Assert ($ui.QueueItems.Count -eq 2 -and $ui.Sources.Items.Count -eq 2) 'Initial folder must show two individual photos.'
            Assert ($ui.Sources.ItemsSource -is [Windows.Data.ListCollectionView]) 'Sources must expose a grouped ListCollectionView.'
            $groups = @($ui.Sources.ItemsSource.GroupDescriptions | Where-Object { $_.PropertyName -eq 'SourceRoot' })
            Assert ($groups.Count -eq 1 -and $ui.Sources.ItemsSource.Groups.Count -eq 1) 'Photo rows must group by SourceRoot.'
            Assert ($ui.Filmstrip.Items.Count -eq 2) 'Filmstrip must contain the same initial photos.'
            foreach ($photo in $ui.QueueItems) {
                foreach ($property in @('FullPath','SourceRoot','SourceName','RelativePath','Name','Details','Orientation','OriginalWidth','OriginalHeight','Thumbnail','IsIncluded','Status','LastOutputPath')) {
                    Assert ($null -ne $photo.PSObject.Properties[$property]) ('Photo viewmodel missing: ' + $property)
                }
                Assert ($photo -is [ComponentModel.INotifyPropertyChanged]) 'Photo inclusion must notify the UI.'
                Assert ($photo.Thumbnail -is [Windows.Media.ImageSource] -and $photo.Thumbnail.PixelWidth -gt 0) 'Photo row must have a decoded thumbnail.'
                Assert ($photo.IsIncluded) 'Initial photos must be included by default.'
            }
            Assert ($ui.SelectAll.IsChecked -eq $true) 'SelectAll must initially show all included.'
            Assert ($ui.Profile.SelectedItem.Content -eq 'Makalu Sklep') 'Makalu Sklep must be the default profile.'
            Assert ($ui.Ratio.SelectedItem.Tag -eq 'Auto' -and $ui.Quality.Value -eq 85 -and $ui.DpiBox.Text -eq '72') 'Makalu defaults must remain Auto 2:3, JPG 85 and 72 DPI.'
            Assert ($ui.VersionFooter.Text -like ('*' + $metadata.version) -and $ui.InstalledVersion.Text -like ('*' + $metadata.version)) 'Installed version must appear in both places.'
            Assert ($null -ne $ui.BrandLogo.Source) 'Original brand logo must render.'
            Assert ($null -ne $ui.Preview.Source -and $ui.Preview.Source.PixelWidth -gt 1) 'Initial preview must be nonblank.'
            $portrait = @($ui.QueueItems | Where-Object { $_.Name -eq 'produkt-pion.jpg' })[0]
            $landscape = @($ui.QueueItems | Where-Object { $_.Name -eq 'produkt-poziom.jpg' })[0]
            $ui.Sources.SelectedItem = $portrait
            $ui.Before.IsChecked = $true
            Wait-UiIdle $ui 'original portrait'
            Assert ($ui.ContainsKey('SourcePath')) 'Window.Tag must expose the accessible source path context control.'
            Assert ($ui.SourcePath -is [Windows.Controls.TextBox] -and $ui.SourcePath.IsReadOnly) 'Source path context control must be a selectable read-only TextBox.'
            Assert ($null -ne $ui.PhotoName.ContextMenu -and $ui.PhotoName.ContextMenu.Items.Contains($ui.SourcePath)) 'Source path TextBox must be present in PhotoName.ContextMenu.'
            Assert ($ui.SourcePath.Text -eq (Join-Path $sourceA 'produkt-pion.jpg')) 'PhotoName context must expose the full selected portrait source path.'
            Assert ([Windows.Automation.AutomationProperties]::GetHelpText($ui.PhotoName) -eq (Join-Path $sourceA 'produkt-pion.jpg')) 'Accessible photo help must expose the full selected source path.'
            Assert ($ui.Preview.Source.PixelWidth -eq 480 -and $ui.Preview.Source.PixelHeight -eq 720) 'Before preview must retain source dimensions.'
            Assert ([object]::ReferenceEquals($ui.Filmstrip.SelectedItem, $portrait)) 'Sources selection must synchronize Filmstrip.'
            $ui.Filmstrip.SelectedItem = $landscape
            Wait-UiIdle $ui 'filmstrip landscape'
            Assert ($ui.SourcePath.Text -eq (Join-Path $sourceA 'produkt-poziom.jpg')) 'PhotoName source path context must follow filmstrip selection.'
            Assert ([object]::ReferenceEquals($ui.Sources.SelectedItem, $landscape)) 'Filmstrip selection must synchronize Sources.'
            Assert ($ui.Preview.Source.PixelWidth -eq 720 -and $ui.Preview.Source.PixelWidth -le 2048) 'Original preview must use the source with a bounded decode.'
            $ui.After.IsChecked = $true
            Wait-UiIdle $ui 'native result preview'
            Assert ($ui.Preview.Source.PixelWidth -eq 2880 -and $ui.Preview.Source.PixelHeight -eq 1920) 'After preview must use full native Makalu landscape dimensions.'
            Invoke-PhotoDrop $window @((Join-Path $sourceA 'produkt-pion.jpg'))
            Wait-UiIdle $ui 'duplicate JPG drop'
            Assert ($ui.QueueItems.Count -eq 2) 'A covered JPG must not be duplicated.'
            $ui.Recursive.IsChecked = $false
            Invoke-UiClick $ui.Recursive
            Invoke-PhotoDrop $window @($sourceA, $sourceB, (Join-Path $sourceB 'child'))
            Wait-UiIdle $ui 'multiple folder drop'
            Assert ($ui.QueueItems.Count -eq 3 -and $ui.Sources.Items.Count -eq 3 -and $ui.Filmstrip.Items.Count -eq 3) 'Two folders and an empty child must add only the third unique photo.'
            $ui.Recursive.IsChecked = $true
            Invoke-UiClick $ui.Recursive
            Wait-UiIdle $ui 'recursive rescan'
            Assert ($ui.QueueItems.Count -eq 3) 'Recursive rescan must deduplicate photos and ignore resize outputs.'
            Assert (@($ui.Sources.ItemsSource.Groups).Count -eq 2) 'Individual photos must remain grouped under their two containing sources.'
            $portrait = @($ui.QueueItems | Where-Object { $_.Name -eq 'produkt-pion.jpg' })[0]
            $landscape = @($ui.QueueItems | Where-Object { $_.Name -eq 'produkt-poziom.jpg' })[0]
            $window.UpdateLayout()
            $groupExpanders = @((Get-VisualNodes $ui.Sources) | Where-Object { $_ -is [Windows.Controls.Expander] })
            Assert ($groupExpanders.Count -eq 2) 'Both containing folders must have collapsible photo groups.'
            $groupExpanders[0].IsExpanded = $false
            $window.UpdateLayout()
            Assert ($ui.QueueItems.Count -eq 3 -and $ui.Filmstrip.Items.Count -eq 3) 'Collapsing a folder group must not remove photos from the queue or filmstrip.'
            $groupExpanders[0].IsExpanded = $true
            $excluded = @($ui.QueueItems | Where-Object { $_.Name -eq 'inne.jpg' })[0]
            $ui.Sources.SelectedItem = $excluded
            Wait-UiIdle $ui 'preview selected but excluded photo'
            $excluded.IsIncluded = $false
            Invoke-ResizerUiEvents
            Assert ([object]::ReferenceEquals($ui.Sources.SelectedItem, $excluded)) 'Inclusion checkbox must not change preview selection.'
            Assert ($ui.StartCaption.Text -match '2' -and $ui.SelectionCount.Text -match '2') 'PropertyChanged must immediately update the count of two included photos.'
            Assert ($null -eq $ui.SelectAll.IsChecked) 'SelectAll must show indeterminate for a partially included queue.'
            $ui.SelectAll.IsChecked = $false
            Invoke-UiClick $ui.SelectAll
            Invoke-ResizerUiEvents
            Assert (@($ui.QueueItems | Where-Object { $_.IsIncluded }).Count -eq 0 -and -not $ui.StartButton.IsEnabled) 'Unchecking SelectAll must exclude every photo and disable export.'
            $ui.SelectAll.IsChecked = $true
            Invoke-UiClick $ui.SelectAll
            Invoke-ResizerUiEvents
            Assert (@($ui.QueueItems | Where-Object { $_.IsIncluded }).Count -eq 3) 'Checking SelectAll must include every photo.'
            $excluded.IsIncluded = $false
            Invoke-ResizerUiEvents
            $ui.Sources.SelectedIndex = 0
            Wait-UiIdle $ui 'first navigation photo'
            for ($index = 1; $index -le 2; $index++) {
                Invoke-UiClick $ui.NextPhoto
                Wait-UiIdle $ui 'next photo'
                Assert ($ui.PhotoCounter.Text -eq ('{0} / 3' -f ($index + 1))) 'Navigation must include all three photos, including unchecked rows.'
            }
            Invoke-UiClick $ui.PrevPhoto
            Wait-UiIdle $ui 'previous photo'
            Assert ($ui.PhotoCounter.Text -eq '2 / 3') 'Previous navigation must stay synchronized with photo rows.'
            $ui.Zoom.Value = 250
            Invoke-ResizerUiEvents
            Assert ($ui.ZoomCaption.Text -match '250') 'Zoom caption must follow the slider.'
            Invoke-UiClick $ui.ZoomIn
            Assert ($ui.Zoom.Value -gt 250) 'Zoom-in command must increase fitted percentage.'
            $zoomBeforeOut = $ui.Zoom.Value
            Invoke-UiClick $ui.ZoomOut
            Assert ($ui.Zoom.Value -lt $zoomBeforeOut) 'Zoom-out command must decrease fitted percentage.'
            Invoke-UiClick $ui.FitView
            Assert ($ui.Zoom.Value -eq 100) 'FitView must reset zoom to fitted 100 percent.'
            $ui.FitCrop.IsChecked = $true
            Wait-UiIdle $ui 'crop segment'
            $window.UpdateLayout()
            $cropPhoto = $ui.Sources.SelectedItem
            $photoLeft = { [Windows.Controls.Canvas]::GetLeft($ui.Preview) }; $photoTop = { [Windows.Controls.Canvas]::GetTop($ui.Preview) }
            Assert ($ui.Mode.SelectedIndex -eq 1) 'Visible crop segment must drive legacy export mode.'
            Assert ($ui.CropPanel.Visibility -eq 'Visible') 'Crop mode must show the field controls.'
            Assert ($ui.Before.IsChecked -and $ui.CropOverlay.Visibility -eq 'Visible') 'Choosing crop must open the field with the photo in it.'
            $ui.After.IsChecked = $true
            Wait-UiIdle $ui 'result in crop mode'
            $window.UpdateLayout()
            Assert ($ui.CropOverlay.Visibility -ne 'Visible' -and [Math]::Abs($ui.Preview.Width - $ui.PreviewStage.Width) -lt 0.01 -and (& $photoLeft) -eq 0 -and (& $photoTop) -eq 0) 'The field must not cover the rendered result, which fills the stage.'
            Invoke-UiClick $ui.CropEdit
            Wait-UiIdle $ui 'field editor'
            $window.UpdateLayout()
            $fieldWidth = $ui.PreviewStage.Width; $fieldHeight = $ui.PreviewStage.Height
            $fieldCorner = $ui.PreviewStage.TranslatePoint((New-Object Windows.Point(0, 0)), $ui.PreviewSurface)
            Assert ($ui.Before.IsChecked -and $ui.CropOverlay.Visibility -eq 'Visible') 'The editor must open on the original preview.'
            Assert ([Math]::Abs($ui.CropFrame.Width - $fieldWidth) -lt 0.01 -and [Math]::Abs($ui.Preview.Width - $fieldWidth) -lt 1 -and -not $ui.CropReset.IsEnabled) 'A 2:3 photo must start filling its field, with no manual setting.'
            $fieldShare = [Math]::Max($fieldWidth / ($ui.PreviewSurface.ActualWidth - 40), $fieldHeight / ($ui.PreviewSurface.ActualHeight - 40))
            Assert ([Math]::Abs($fieldShare - 0.85) -lt 0.005 -and [Math]::Abs($fieldWidth / $fieldHeight - 1.5) -lt 1e-9) 'The field must take 85 % of the room in the result proportions, leaving the photo around it visible.'
            Assert (& $ui.CropDrag.Start ($fieldWidth / 2) ($fieldHeight / 2)) 'The photo can be grabbed.'
            & $ui.CropDrag.Move ($fieldWidth / 2 + 80) ($fieldHeight / 2 + 40)
            & $ui.CropDrag.Stop
            Assert (-not $ui.State.Crop.ContainsKey($cropPhoto.FullPath) -and -not $ui.CropReset.IsEnabled) 'A drag that cannot move the photo must not create a manual setting.'
            $ui.CropZoom.Value = 200
            Invoke-ResizerUiEvents
            $window.UpdateLayout()
            Assert ($ui.State.Crop.ContainsKey($cropPhoto.FullPath) -and $ui.State.Crop[$cropPhoto.FullPath].CropZoom -eq 2) 'The size must be stored for the selected photo only.'
            Assert ([Math]::Abs($ui.Preview.Width - 2 * $fieldWidth) -lt 1 -and [Math]::Abs((& $photoLeft) + $fieldWidth / 2) -lt 1 -and [Math]::Abs((& $photoTop) + $fieldHeight / 2) -lt 1) 'At 200 % the photo is twice the field and stays centred.'
            Assert ([Math]::Abs($ui.PreviewStage.Width - $fieldWidth) -lt 0.01 -and [Math]::Abs($ui.PreviewStage.Height - $fieldHeight) -lt 0.01 -and ($ui.PreviewStage.TranslatePoint((New-Object Windows.Point(0, 0)), $ui.PreviewSurface) - $fieldCorner).Length -lt 0.01) 'The field must stay put, in size and in place, while the photo is resized.'
            Assert ($ui.CropReset.IsEnabled -and $ui.CropZoomCaption.Text -eq '200 %') 'Zoom 200 must enable reset and show in the caption.'
            Assert ($ui.CropHint.Text -match 'powi') 'A photo part smaller than the result must warn about upscaling.'
            Assert ($null -ne $ui.CropHandles.Data -and $ui.CropHandles.Data.Children.Count -eq 8) 'The photo must show eight resize handles.'
            Save-UiRender $window 1440 1024 'Resizer-crop.png'
            # Pull the bottom-right corner of the photo in by a third: the top-left corner stays, zoom goes from 2 to 4/3.
            $corner = @(((& $photoLeft) + $ui.Preview.Width), ((& $photoTop) + $ui.Preview.Height))
            Assert (& $ui.CropDrag.Start $corner[0] $corner[1]) 'A press on the photo corner must start a drag.'
            & $ui.CropDrag.Move ($corner[0] - 2 * $fieldWidth / 3) ($corner[1] - 2 * $fieldHeight / 3)
            & $ui.CropDrag.Stop
            Assert ([Math]::Abs($ui.State.Crop[$cropPhoto.FullPath].CropZoom - 4/3) -lt 1e-6 -and [Math]::Abs((& $photoLeft) + $fieldWidth / 3) -lt 1 -and [Math]::Abs($ui.Preview.Width - 4 * $fieldWidth / 3) -lt 1) 'A corner drag must resize the photo; the photo slides back so that it still covers the field.'
            Assert (& $ui.CropDrag.Start -200 -200) 'A press outside the photo must move it too.'
            & $ui.CropDrag.Stop
            Assert ([Math]::Abs($ui.State.Crop[$cropPhoto.FullPath].CropZoom - 4/3) -lt 1e-6) 'A press without movement must change nothing.'
            Assert (& $ui.CropDrag.Start ($fieldWidth / 2) ($fieldHeight / 2)) 'A press inside the photo must start a move.'
            & $ui.CropDrag.Move ($fieldWidth / 2 + 5000) ($fieldHeight / 2 + 5000)
            & $ui.CropDrag.Stop
            Assert ([Math]::Abs((& $photoLeft)) -lt 1 -and [Math]::Abs((& $photoTop)) -lt 1) 'The photo dragged right and down must stop with its top-left corner in the corner of the field.'
            Assert ($ui.State.Crop[$cropPhoto.FullPath].CropX -eq 0 -and $ui.State.Crop[$cropPhoto.FullPath].CropY -eq 0 -and $null -eq $ui.State.CropDrag) 'The dragged photo must be stored.'
            Save-UiRender $window 1440 1024 'Resizer-crop-dragged.png'
            $ui.After.IsChecked = $true
            Wait-UiIdle $ui 'result of the dragged photo'
            Assert ($ui.Preview.Source.PixelWidth -eq 2880 -and $ui.CropOverlay.Visibility -ne 'Visible') 'The result preview must render the dragged photo without the overlay.'
            # Result point (60 %, 50 %) is the teal square for the dragged photo and white background for the default one.
            $resultPixel = New-Object byte[] 4
            $ui.Preview.Source.CopyPixels((New-Object Windows.Int32Rect(1728, 960, 1, 1)), $resultPixel, 4, 0)
            Assert ($resultPixel[2] -lt 128) 'The result preview must be rendered from the dragged photo.'
            Save-UiRender $window 1440 1024 'Resizer-crop-result.png'
            $ui.Before.IsChecked = $true
            Wait-UiIdle $ui 'back to the field editor'
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            Assert (-not $ui.State.Crop.ContainsKey($cropPhoto.FullPath) -and $ui.CropZoom.Value -eq 100) 'Reset must remove the manual setting.'
            # Below 100 % the photo is smaller than the field, which stays where it was.
            $ui.CropZoom.Value = 50
            Invoke-ResizerUiEvents
            $window.UpdateLayout()
            Assert ($ui.State.Crop[$cropPhoto.FullPath].CropZoom -eq 0.5 -and $ui.CropZoomCaption.Text -eq '50 %') 'The slider must reach 50 %.'
            Assert ([Math]::Abs($ui.Preview.Width - $fieldWidth / 2) -lt 1 -and [Math]::Abs((& $photoLeft) - $fieldWidth / 4) -lt 1 -and [Math]::Abs($ui.PreviewStage.Width - $fieldWidth) -lt 0.01) 'At 50 % the photo is half the field, centred, and the field has not moved.'
            Assert ($ui.CropHint.Text -match 'bia') 'A photo smaller than the field must announce the white background.'
            Save-UiRender $window 1440 1024 'Resizer-crop-zoom-out.png'
            # The shade around the field takes the mouse, so a press away from the small photo still moves it.
            Assert ($window.InputHitTest($ui.CropOverlay.TranslatePoint((New-Object Windows.Point(-30, -30)), $window)) -eq $ui.CropShade -and $window.InputHitTest($ui.CropOverlay.TranslatePoint((New-Object Windows.Point(5, 5)), $window)) -eq $ui.CropOverlay) 'Seen from the window, points outside the photo must hit the overlay: its shade outside the field, the overlay itself inside.'
            Assert (& $ui.CropDrag.Start -30 -30) 'A press outside the field must start a move.'
            & $ui.CropDrag.Move -10 -30
            & $ui.CropDrag.Stop
            Assert ([Math]::Abs($ui.State.Crop[$cropPhoto.FullPath].CropX - (0.5 + 20 / ($fieldWidth / 2))) -lt 1e-6 -and $ui.State.Crop[$cropPhoto.FullPath].CropY -eq 0.5) 'A drag started outside the photo must move it by the pointer distance.'
            # Pulling the corner out to almost the full size snaps the photo to the field.
            $corner = @(((& $photoLeft) + $ui.Preview.Width), ((& $photoTop) + $ui.Preview.Height))
            Assert (& $ui.CropDrag.Start $corner[0] $corner[1]) 'The corner of a small photo can be grabbed.'
            & $ui.CropDrag.Move ($corner[0] + $fieldWidth / 2 - 3) ($corner[1] + $fieldHeight / 2 - 3)
            & $ui.CropDrag.Stop
            $window.UpdateLayout()
            Assert ($ui.State.Crop[$cropPhoto.FullPath].CropZoom -eq 1 -and [Math]::Abs($ui.Preview.Width - $fieldWidth) -lt 1) 'A corner released near the full size must snap to 100 %.'
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            # Moving the default photo and returning to the start leaves no manual setting; the wheel is ignored while busy.
            $ui.Sources.SelectedItem = $landscape
            $ui.Ratio.SelectedIndex = 2
            Wait-UiIdle $ui 'photo with horizontal travel'
            $window.UpdateLayout()
            $grab = @(($ui.PreviewStage.Width / 2), ($ui.PreviewStage.Height / 2))
            Assert (& $ui.CropDrag.Start $grab[0] $grab[1]) 'The default photo can be grabbed.'
            & $ui.CropDrag.Move ($grab[0] + 40) $grab[1]
            Assert ($ui.State.Crop.ContainsKey($landscape.FullPath) -and $ui.State.Crop[$landscape.FullPath].CropX -lt 0.5) 'Dragging the photo to the right must show more of its left side, stored during the gesture.'
            & $ui.CropDrag.Move $grab[0] $grab[1]
            & $ui.CropDrag.Stop
            Assert (-not $ui.State.Crop.ContainsKey($landscape.FullPath)) 'A gesture that returns to its start must leave the queue-wide setting in charge.'
            # The slider used during a drag ends the drag and keeps the slider value.
            Assert (& $ui.CropDrag.Start $grab[0] $grab[1]) 'The photo can be grabbed again.'
            & $ui.CropDrag.Move ($grab[0] + 40) $grab[1]
            $ui.CropZoom.Value = 150
            Invoke-ResizerUiEvents
            & $ui.CropDrag.Move ($grab[0] + 80) $grab[1]
            Assert ($null -eq $ui.State.CropDrag -and $ui.CropZoom.Value -eq 150 -and $ui.State.Crop[$landscape.FullPath].CropZoom -eq 1.5) 'A slider change during a drag must end the drag and keep the chosen size.'
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            # Reset during a drag ends it; the later move must not bring the setting back.
            Assert (& $ui.CropDrag.Start $grab[0] $grab[1]) 'The photo can be grabbed before a reset.'
            & $ui.CropDrag.Move ($grab[0] + 40) $grab[1]
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            & $ui.CropDrag.Move ($grab[0] + 80) $grab[1]
            Assert ($null -eq $ui.State.CropDrag -and -not $ui.State.Crop.ContainsKey($landscape.FullPath)) 'Reset during a drag must leave the photo without a manual setting.'
            # Changing the result proportions during a drag ends it; the later move must not store anything.
            Assert (& $ui.CropDrag.Start $grab[0] $grab[1]) 'The photo can be grabbed before the proportions change.'
            $ui.Ratio.SelectedIndex = 1
            Invoke-ResizerUiEvents
            & $ui.CropDrag.Move ($grab[0] + 60) $grab[1]
            Assert ($null -eq $ui.State.CropDrag -and -not $ui.State.Crop.ContainsKey($landscape.FullPath)) 'A settings change must end the drag without storing anything.'
            $ui.Ratio.SelectedIndex = 2
            Wait-UiIdle $ui 'vertical result restored'
            $window.UpdateLayout()
            $wheel = New-Object Windows.Input.MouseWheelEventArgs([Windows.Input.Mouse]::PrimaryDevice, 0, 120)
            $wheel.RoutedEvent = [Windows.UIElement]::MouseWheelEvent
            $ui.State.Busy = $true
            $ui.CropOverlay.RaiseEvent($wheel)
            $ui.State.Busy = $false
            Assert ($ui.CropZoom.Value -eq 100 -and -not $ui.State.Crop.ContainsKey($landscape.FullPath)) 'The wheel must not change the photo while work is running.'
            # The wheel resizes around the pointer: the point of the photo under it stays there.
            $grab = @(($ui.PreviewStage.Width / 4), ($ui.PreviewStage.Height / 2))
            $under = ($grab[0] - (& $photoLeft)) / $ui.Preview.Width
            Assert (& $ui.CropDrag.Wheel $grab[0] $grab[1] 120) 'The wheel over the field must resize the photo.'
            Assert ([Math]::Abs($ui.CropZoom.Value - 110) -lt 1e-9 -and $ui.CropZoomCaption.Text -eq '110 %' -and $ui.State.Crop[$landscape.FullPath].CropZoom -eq 1.1) 'One wheel step must enlarge the photo by 10 %.'
            Assert ([Math]::Abs(($grab[0] - (& $photoLeft)) / $ui.Preview.Width - $under) -lt 1e-6) 'The wheel must keep the point under the pointer in place.'
            [void](& $ui.CropDrag.Wheel $grab[0] $grab[1] -120)
            Assert ($ui.State.Crop[$landscape.FullPath].CropZoom -eq 1) 'A wheel step back must land exactly on 100 %.'
            # "Whole photo" shrinks the landscape photo into the vertical field; the wheel then stops exactly at 100 % on the way up.
            Invoke-UiClick $ui.CropWhole
            Invoke-ResizerUiEvents
            $window.UpdateLayout()
            $wholeZoom = $ui.State.Crop[$landscape.FullPath].CropZoom
            Assert ($wholeZoom -lt 0.5 -and [Math]::Abs($ui.Preview.Width - $ui.PreviewStage.Width) -lt 1 -and $ui.Preview.Height -lt $ui.PreviewStage.Height -and [Math]::Abs((& $photoLeft)) -lt 1) 'The whole photo must fit the field edge to edge, below the old 50 % limit.'
            Assert ($ui.CropHint.Text -match 'bia' -and $ui.CropZoomCaption.Text -eq ('{0} %' -f [int][Math]::Round($wholeZoom * 100))) 'The whole photo must announce the white background and show its size.'
            Save-UiRender $window 1440 1024 'Resizer-crop-whole.png'
            foreach ($step in 1..30) { if ($ui.State.Crop[$landscape.FullPath].CropZoom -ge 1) { break }; [void](& $ui.CropDrag.Wheel $grab[0] $grab[1] 120) }
            Assert ($ui.State.Crop[$landscape.FullPath].CropZoom -eq 1) 'The wheel must stop exactly at 100 % when it grows a small photo.'
            foreach ($step in 1..30) { if ($ui.State.Crop[$landscape.FullPath].CropZoom -le $wholeZoom) { break }; [void](& $ui.CropDrag.Wheel $grab[0] $grab[1] -120) }
            Assert ($ui.State.Crop[$landscape.FullPath].CropZoom -eq $wholeZoom) 'The wheel must stop exactly at the whole photo when it shrinks a large one.'
            $ui.CropZoom.Value = 200
            Invoke-ResizerUiEvents
            Assert (& $ui.CropDrag.Start 10 10) 'The enlarged photo can be grabbed.'
            & $ui.CropDrag.Move 40 25
            & $ui.CropDrag.Stop
            $placed = $ui.State.Crop[$landscape.FullPath]
            Assert ($placed.CropX -ne 0.5 -and $placed.CropY -ne 0.5) 'The enlarged photo must move on both axes.'
            Invoke-UiClick $ui.CropFill
            Invoke-ResizerUiEvents
            Assert ($ui.State.Crop[$landscape.FullPath].CropZoom -eq 1 -and $ui.CropZoom.Value -eq 100) '"Fill the field" must return to 100 %.'
            Assert ($ui.State.Crop[$landscape.FullPath].CropX -eq $placed.CropX -and $ui.State.Crop[$landscape.FullPath].CropY -eq $placed.CropY) '"Fill the field" must keep the stored position.'
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            Invoke-UiClick $ui.CropFill
            Invoke-ResizerUiEvents
            Assert (-not $ui.State.Crop.ContainsKey($landscape.FullPath)) '"Fill the field" on a photo that already fills it must not create a manual setting.'
            # At the size limit the wheel still belongs to the photo: it must not scroll the preview instead.
            $ui.CropZoom.Value = 400
            Invoke-ResizerUiEvents
            $wheel = New-Object Windows.Input.MouseWheelEventArgs([Windows.Input.Mouse]::PrimaryDevice, 0, 120)
            $wheel.RoutedEvent = [Windows.UIElement]::MouseWheelEvent
            $ui.CropOverlay.RaiseEvent($wheel)
            Assert ($wheel.Handled -and $ui.State.Crop[$landscape.FullPath].CropZoom -eq 4) 'The wheel at 400 % must be consumed without changing the photo.'
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            $ui.Ratio.SelectedIndex = 0
            $ui.Sources.SelectedItem = $cropPhoto
            Wait-UiIdle $ui 'back to the first cropped photo'
            $window.UpdateLayout()
            # A field resized during a gesture ends it instead of applying stale geometry.
            $ui.CropZoom.Value = 200
            Invoke-ResizerUiEvents
            $storedCrop = $ui.State.Crop[$cropPhoto.FullPath]
            Assert (& $ui.CropDrag.Start ($ui.PreviewStage.Width / 2) ($ui.PreviewStage.Height / 2)) 'A move must start before the preview is resized.'
            $ui.Zoom.Value = 150
            Invoke-ResizerUiEvents
            & $ui.CropDrag.Move 0 0
            Assert ($null -eq $ui.State.CropDrag -and $ui.State.Crop[$cropPhoto.FullPath].CropX -eq $storedCrop.CropX -and $ui.State.Crop[$cropPhoto.FullPath].CropY -eq $storedCrop.CropY) 'A resized preview must end the gesture without moving the photo.'
            $ui.Zoom.Value = 100
            Invoke-ResizerUiEvents
            # A window resized in height only moves the centred field without changing its width: the gesture ends too.
            $stageWidth = $ui.PreviewStage.Width
            Assert (& $ui.CropDrag.Start ($ui.PreviewStage.Width / 2) ($ui.PreviewStage.Height / 2)) 'A move must start before the window is resized.'
            $window.Height += 60
            $window.UpdateLayout()
            Invoke-ResizerUiEvents
            Assert ($ui.PreviewStage.Width -eq $stageWidth -and $null -eq $ui.State.CropDrag) 'The resize itself must end the gesture, before any further mouse movement.'
            & $ui.CropDrag.Move 0 0
            Assert ($ui.PreviewStage.Width -eq $stageWidth -and $null -eq $ui.State.CropDrag -and $ui.State.Crop[$cropPhoto.FullPath].CropX -eq $storedCrop.CropX -and $ui.State.Crop[$cropPhoto.FullPath].CropY -eq $storedCrop.CropY) 'A window resized in height only must end the gesture without moving the photo.'
            $window.Height -= 60
            $window.UpdateLayout()
            Invoke-ResizerUiEvents
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            # The field belongs to the photo whose original is displayed: no field and no stray edits while another photo loads.
            $ui.CropZoom.Value = 200
            Invoke-ResizerUiEvents
            Assert (& $ui.CropDrag.Start ($ui.PreviewStage.Width / 2) ($ui.PreviewStage.Height / 2)) 'A move must start before the selection changes.'
            $otherPhoto = @($ui.QueueItems | Where-Object { $_.FullPath -ne $cropPhoto.FullPath })[0]
            $ui.Sources.SelectedItem = $otherPhoto
            Assert ($null -eq $ui.State.CropDrag -and $ui.CropOverlay.Visibility -ne 'Visible') 'Changing the photo must end the gesture and hide the field until its original is shown.'
            & $ui.CropDrag.Move 0 0
            Assert (-not (& $ui.CropDrag.Start 10 10) -and -not (& $ui.CropDrag.Wheel 10 10 120) -and -not $ui.State.Crop.ContainsKey($otherPhoto.FullPath)) 'A gesture must never edit a photo whose original is not shown yet.'
            Wait-UiIdle $ui 'original of the other photo'
            Assert ($ui.CropOverlay.Visibility -eq 'Visible' -and $ui.State.ShownOriginalPath -eq $otherPhoto.FullPath) 'The field must return with the matching original.'
            $ui.Sources.SelectedItem = $cropPhoto
            Wait-UiIdle $ui 'back to the cropped photo'
            Invoke-UiClick $ui.CropReset
            Invoke-ResizerUiEvents
            # A 9:16 result from this photo leaves horizontal travel, so the queue-wide position becomes visible.
            $ui.Sources.SelectedItem = $landscape
            $ui.Ratio.SelectedIndex = 2
            Wait-UiIdle $ui 'vertical result from a landscape photo'
            $window.UpdateLayout()
            $ui.CropAnchor.SelectedIndex = 3
            Wait-UiIdle $ui 'left anchor'
            Assert ([Math]::Abs((& $photoLeft)) -lt 1 -and $ui.Preview.Width -gt 2 * $ui.PreviewStage.Width) 'Left anchor must put the left edge of the photo on the left edge of the field.'
            $ui.CropAnchor.SelectedIndex = 4
            Wait-UiIdle $ui 'right anchor'
            Assert ([Math]::Abs((& $photoLeft) + $ui.Preview.Width - $ui.PreviewStage.Width) -lt 1) 'Right anchor must put the right edge of the photo on the right edge of the field.'
            Assert (-not $ui.State.Crop.ContainsKey($landscape.FullPath)) 'The queue-wide position must not create a manual setting.'
            # A photo that could not be read has no size: its controls are off and a click must not store NaN.
            $realWidth = $landscape.OriginalWidth; $realHeight = $landscape.OriginalHeight; $landscape.OriginalWidth = 0; $landscape.OriginalHeight = 0
            $ui.CropAnchor.SelectedIndex = 0
            Wait-UiIdle $ui 'photo without a size'
            Assert (-not $ui.CropWhole.IsEnabled -and -not $ui.CropFill.IsEnabled -and -not $ui.CropZoom.IsEnabled -and $ui.CropOverlay.Visibility -ne 'Visible') 'A photo without a size must not offer the field controls.'
            Invoke-UiClick $ui.CropWhole
            Invoke-UiClick $ui.CropFill
            Invoke-ResizerUiEvents
            Assert (-not $ui.State.Crop.ContainsKey($landscape.FullPath) -and -not (& $ui.CropDrag.Start 10 10)) 'A photo without a size must never get a stored setting.'
            $landscape.OriginalWidth = $realWidth; $landscape.OriginalHeight = $realHeight
            $ui.Ratio.SelectedIndex = 0
            $ui.After.IsChecked = $true
            Wait-UiIdle $ui 'crop defaults restored'
            $ui.FitPad.IsChecked = $true
            Wait-UiIdle $ui 'white pad segment'
            Assert ($ui.Mode.SelectedIndex -eq 0) 'Visible whole-photo segment must restore Pad.'
            Assert ($ui.CropPanel.Visibility -ne 'Visible' -and $ui.CropOverlay.Visibility -ne 'Visible') 'Whole-photo mode must hide the frame controls.'
            $ui.Quality.Value = 75
            Wait-UiIdle $ui 'custom quality'
            Assert ($ui.QualityNumber.Text -eq '75') 'Quality label must follow the slider.'
            $ui.Profile.SelectedIndex = 0
            Wait-UiIdle $ui 'Makalu reset'
            Assert ($ui.Quality.Value -eq 85 -and $ui.WidthBox.Text -eq '2880' -and $ui.DpiBox.Text -eq '72') 'Profile must restore Makalu dimensions, quality and DPI.'
            foreach ($invalid in @(@('DpiBox','0'), @('WidthBox','invalid'), @('HeightBox','0'))) {
                $box = $ui[$invalid[0]]
                $saved = $box.Text
                $box.Text = $invalid[1]
                $ui.DimensionsExpander.IsExpanded = $false
                [void]$ui.StartButton.Focus()
                Invoke-UiClick $ui.StartButton
                Wait-UiIdle $ui 'invalid custom settings'
                Assert (-not $ui.State.Busy -and $ui.Status.Text -match 'Niepopraw|wartosc|proporcj') 'Invalid custom dimensions or DPI must produce a validation status.'
                if ($invalid[0] -in @('WidthBox','DpiBox')) {
                    Assert ($ui.DimensionsExpander.IsExpanded) ('Invalid ' + $invalid[0] + ' must expand advanced settings.')
                    Assert ($box.IsKeyboardFocused) ('Start with invalid ' + $invalid[0] + ' must focus the offending field.')
                }
                Assert (@(Get-ChildItem -LiteralPath $sourceA -Filter '*_R.jpg' -Recurse).Count -eq 0) 'Invalid settings must not export any photo.'
                $box.Text = $saved
                Wait-UiIdle $ui 'restore valid settings'
            }
            # Typing into a size box switched to the fixed field; the store profile brings the automatic orientation back.
            $ui.Profile.SelectedIndex = 1
            $ui.Profile.SelectedIndex = 0
            Wait-UiIdle $ui 'store profile after typed sizes'
            Assert ([string]$ui.Ratio.SelectedItem.Tag -eq 'Auto' -and $ui.WidthBox.Text -eq '2880' -and $ui.HeightBox.Text -eq '1920') 'The store profile must restore the automatic orientation and its size.'
            Invoke-UiClick $ui.StartButton
            Assert ($ui.State.Busy) 'Export must start asynchronously and expose Busy before completion.'
            Assert ($ui.Cancel.Visibility -eq 'Visible' -and $ui.Cancel.IsEnabled) 'Busy export must expose an enabled stop command.'
            $window.UpdateLayout()
            $cancelWords = @((Get-VisualNodes $ui.Cancel) | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Text -eq 'Zatrzymaj' })
            Assert ($cancelWords.Count -gt 0) 'Stop command must visibly say Zatrzymaj.'
            Invoke-UiClick $ui.Cancel
            Assert ($ui.State.Cancelling -and -not $ui.Cancel.IsEnabled) 'Immediate cancellation must set Cancelling and disable repeated stop requests.'
            # PropertyChanged updates counts synchronously; it must not re-enable a pending stop action.
            $excluded.IsIncluded = $true
            Assert ($ui.State.Cancelling -and -not $ui.Cancel.IsEnabled) 'Changing inclusion during cancellation must not re-enable Cancel.'
            $excluded.IsIncluded = $false
            Assert ($ui.State.Cancelling -and -not $ui.Cancel.IsEnabled) 'Restoring the subset during cancellation must keep Cancel disabled.'
            Wait-UiIdle $ui 'cancellation'
            Assert ($ui.Status.Text -match '^Zatrzymano') 'Immediate cancellation request must stop the asynchronous batch.'
            $progressValues = New-Object 'Collections.Generic.List[double]'
            $onProgress = { param($sender, $event) $progressValues.Add($event.NewValue) }.GetNewClosure()
            $ui.Progress.Add_ValueChanged($onProgress)
            # Export from the window: one photo with its own frame (top-left, 75 %), the other on the queue-wide setting.
            $framed = @($ui.QueueItems | Where-Object { $_.FullPath -like '*produkt-poziom.jpg' })[0]
            $ui.FitCrop.IsChecked = $true
            $ui.State.Crop[$framed.FullPath] = @{ CropX=0.0; CropY=0.0; CropZoom=(4.0/3.0) }
            Wait-UiIdle $ui 'crop mode before export'
            Invoke-UiClick $ui.StartButton
            Assert ($ui.State.Busy -and -not $ui.State.Cancelling) 'The next export must start without stale cancellation state.'
            Wait-UiIdle $ui 'restart with included subset'
            $ui.Progress.Remove_ValueChanged($onProgress)
            Assert ($ui.Status.Text -match 'zapisano: 2.*bledy: 0') 'Restart must export the two included photos, not just the preview selection.'
            Assert (@($progressValues | Where-Object { $_ -gt 0 -and $_ -lt $ui.Progress.Maximum }).Count -gt 0) 'Processed progress must advance between files, not only at batch completion.'
            Assert-ExportImage (Join-Path $sourceA 'resize\produkt-pion_R.jpg') 1920 2880
            Assert-ExportImage (Join-Path $sourceA 'resize\produkt-poziom_R.jpg') 2880 1920
            # Point (60 %, 50 %): teal square inside the manual frame, white background in an uncropped photo.
            foreach ($check in @(@('produkt-poziom_R.jpg',1728,960,$true), @('produkt-pion_R.jpg',1152,300,$false))) {
                $exportedImage = New-Object Drawing.Bitmap((Join-Path $sourceA ('resize\' + $check[0])))
                try { $red = $exportedImage.GetPixel($check[1], $check[2]).R } finally { $exportedImage.Dispose() }
                Assert (($red -lt 128) -eq $check[3]) ('Window export must apply the manual frame only to its photo: ' + $check[0])
            }
            $ui.State.Crop.Clear()
            $ui.FitPad.IsChecked = $true
            Wait-UiIdle $ui 'whole-photo mode restored after export'
            Assert (-not (Test-Path -LiteralPath (Join-Path $sourceB 'resize\inne_R.jpg'))) 'Unchecked photo must not be exported.'
            Assert (@(Get-ChildItem -LiteralPath $sourceA -Filter '*_R.jpg' -Recurse).Count -eq 2) 'Subset export must have exactly two generated outputs.'
            Assert ($ui.StartButton.IsEnabled -and $ui.Cancel.Visibility -eq 'Collapsed' -and $ui.OpenOutput.IsEnabled) 'Completion must reset processing controls and enable opening output.'
            $excluded.IsIncluded = $true
            Invoke-ResizerUiEvents
            Assert ($ui.StartCaption.Text -match '3') 'Restoring inclusion must immediately restore export count.'
            Invoke-UiClick $ui.StartButton
            Wait-UiIdle $ui 'all included photos'
            Assert ($ui.Status.Text -match 'zapisano: 3.*bledy: 0') 'Restored inclusion must export all three photos.'
            Assert-ExportImage (Join-Path $sourceB 'resize\inne_R.jpg') 1920 2880
            foreach ($path in $originalHashes.Keys) {
                Assert ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq $originalHashes[$path]) ('Original photo changed: ' + $path)
            }
            # Repeated exports retain _R and add a collision counter instead of overwriting earlier results.
            Assert ($ui.OutputFilename.IsReadOnly -and $ui.OutputFilename.Text -match '_R(?:_\d+)?\.jpg$') 'Generated name example must preserve uneditable _R suffix with an optional collision counter.'
            Assert ($ui.OutputExample.IsReadOnly -and [IO.Path]::IsPathRooted($ui.OutputExample.Text) -and (Test-Path -LiteralPath $ui.OutputExample.Text -PathType Leaf)) 'Selectable output example must expose the full path to an actual exported file.'
            Invoke-UiClick $ui.UpdatesButton
            Assert ($ui.UpdateOverlay.Visibility -eq 'Visible') 'Updates overlay must open.'
            Assert (-not $ui.MainLayout.IsEnabled) 'Updates modal must disable the underlying main view.'
            Invoke-ResizerUiEvents
            Assert ($ui.CheckUpdate.IsKeyboardFocused) 'Opening updates must focus its check command.'
            $installed = [pscustomobject]@{repository=$metadata.repository;version='2.1.0';releaseAsset=$metadata.releaseAsset}
            $priorStable = [pscustomobject]@{draft=$false;prerelease=$false;tag_name='v2.0.0';assets=@()}
            $comparison = Get-ResizerRelease -Metadata $installed -Release $priorStable
            Assert (-not $comparison.Available -and $comparison.Status -eq 'Current') 'Installed 2.1.0 must count as current against previously published stable 2.0.0.'
            if ($LiveUpdates) {
                Invoke-UiClick $ui.CheckUpdate
                $deadline = [DateTime]::UtcNow.AddSeconds(30)
                while ($ui.UpdateProgress.Visibility -eq 'Visible' -and [DateTime]::UtcNow -lt $deadline) {
                    Invoke-ResizerUiEvents
                    Start-Sleep -Milliseconds 20
                }
                Assert ($ui.UpdateProgress.Visibility -ne 'Visible') 'Live update check must complete before its deadline.'
                Assert ($ui.UpdateStatus.Text -eq 'Masz aktualna wersje programu.') 'Live update check must treat installed version equal to or newer than stable as current.'
                Write-Host 'PASS: live asynchronous stable release comparison (no publication or install).'
            }
            Invoke-UiClick $ui.CloseUpdates
            Assert ($ui.UpdateOverlay.Visibility -eq 'Collapsed') 'Updates overlay must close.'
            Assert ($ui.MainLayout.IsEnabled -and $ui.UpdatesButton.IsKeyboardFocused) 'Closing updates must re-enable the main view and restore trigger focus.'
            Invoke-UiClick $ui.UpdatesButton
            Invoke-UiEscape $window
            Assert ($ui.UpdateOverlay.Visibility -eq 'Collapsed' -and $ui.MainLayout.IsEnabled -and $ui.UpdatesButton.IsKeyboardFocused) 'Escape must close updates and restore main view focus.'
            Invoke-UiClick $ui.LogButton
            Assert ($ui.LogOverlay.Visibility -eq 'Visible') 'Log overlay must open.'
            Assert (-not $ui.MainLayout.IsEnabled) 'Log modal must disable the underlying main view.'
            Invoke-ResizerUiEvents
            Assert ($ui.CloseLog.IsKeyboardFocused) 'Opening the log must focus its close command.'
            Invoke-UiClick $ui.CloseLog
            Assert ($ui.LogOverlay.Visibility -eq 'Collapsed') 'Log overlay must close.'
            Assert ($ui.MainLayout.IsEnabled -and $ui.LogButton.IsKeyboardFocused) 'Closing the log must re-enable the main view and restore trigger focus.'
            Invoke-UiClick $ui.LogButton
            Invoke-UiEscape $window
            Assert ($ui.LogOverlay.Visibility -eq 'Collapsed' -and $ui.MainLayout.IsEnabled -and $ui.LogButton.IsKeyboardFocused) 'Escape must close the log and restore main view focus.'
            $ui.Sources.SelectedItem = $portrait
            $ui.Before.IsChecked = $true
            Wait-UiIdle $ui 'render fixture preview'
            Save-UiRender $window 1440 1024 'Resizer-v2.png'
            Save-UiRender $window 1000 680 'Resizer-v2-compact.png'
            # Fitted 100 percent must be recalculated when the window shrinks, including image margins.
            Assert ($ui.Zoom.Value -eq 100) 'Compact render must remain at fitted 100 percent.'
            Assert ($ui.Preview.Width + 24 -le $ui.PreviewScroll.ViewportWidth + 1) ('Compact fitted preview exceeds viewport width: image+margin={0}; viewport={1}.' -f ($ui.Preview.Width + 24), $ui.PreviewScroll.ViewportWidth)
            Assert ($ui.Preview.Height + 24 -le $ui.PreviewScroll.ViewportHeight + 1) ('Compact fitted preview exceeds viewport height: image+margin={0}; viewport={1}.' -f ($ui.Preview.Height + 24), $ui.PreviewScroll.ViewportHeight)
            Assert ($ui.PreviewScroll.ScrollableWidth -le 1 -and $ui.PreviewScroll.ScrollableHeight -le 1) ('Compact fitted preview must not scroll at 100 percent: width={0}; height={1}.' -f $ui.PreviewScroll.ScrollableWidth, $ui.PreviewScroll.ScrollableHeight)
            $ui.Sources.SelectedItem = $excluded
            Wait-UiIdle $ui 'remove photo selection'
            Invoke-UiClick $ui.RemoveSource
            Wait-UiIdle $ui 'remove individual photo'
            Assert ($ui.QueueItems.Count -eq 2 -and $ui.Filmstrip.Items.Count -eq 2) 'RemoveSource must remove one photo, not its whole source folder.'
            & $ui.AddSources @($excluded.FullPath)
            Wait-UiIdle $ui 're-add removed photo'
            Assert ($ui.QueueItems.Count -eq 3 -and @($ui.QueueItems | Where-Object FullPath -eq $excluded.FullPath).Count -eq 1) 'An explicitly re-added photo must not remain excluded by removal history.'
            Invoke-UiClick $ui.ClearSources
            Wait-UiIdle $ui 'clear photo queue'
            Assert ($ui.QueueItems.Count -eq 0 -and $ui.Sources.Items.Count -eq 0 -and $ui.Filmstrip.Items.Count -eq 0) 'ClearSources must clear both queue views.'
            Assert ($ui.EmptyPreview.Visibility -eq 'Visible' -and -not $ui.StartButton.IsEnabled) 'Empty queue must restore empty preview and disable export.'
            # The field can be set and seen before any photo is added.
            $ui.Profile.SelectedIndex = 0
            Invoke-ResizerUiEvents
            Assert ([Math]::Abs([Math]::Max($ui.EmptyField.Width / ($ui.PreviewSurface.ActualWidth - 40), $ui.EmptyField.Height / ($ui.PreviewSurface.ActualHeight - 130)) - 1) -lt 0.01 -and $ui.EmptyField.Width -le $ui.PreviewSurface.ActualWidth -and $ui.EmptyPreview.ActualHeight -le $ui.PreviewSurface.ActualHeight) 'The empty field must be as large as the preview allows and stay inside it with its caption.'
            Assert ($ui.EmptyField.Visibility -eq 'Visible' -and [Math]::Abs($ui.EmptyField.Width / $ui.EmptyField.Height - 1.5) -lt 1e-9 -and $ui.EmptyFieldSize.Text -match '^Pole 2880 . 1920 px' -and $ui.EmptyFieldSize.Text -match '1920 . 2880') 'The empty preview must show the field of the profile and name both of its orientations.'
            # Walking through a size box without typing keeps the profile and its automatic orientation.
            $ui.WidthBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::GotFocusEvent)))
            $ui.WidthBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Invoke-ResizerUiEvents
            Assert ($ui.Profile.SelectedIndex -eq 0 -and [string]$ui.Ratio.SelectedItem.Tag -eq 'Auto') 'Leaving a size box untouched must change nothing.'
            # A typed size is the field: the width stays the width even when it is the shorter side.
            $ui.WidthBox.Text = '419'; $ui.HeightBox.Text = '731'
            $ui.HeightBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Invoke-ResizerUiEvents
            Assert ($ui.Mode.SelectedIndex -eq 0 -and [bool]$ui.WorkSeries.IsChecked) 'A typed size must not change the job or the fit.'
            Assert ([string]$ui.Ratio.SelectedItem.Tag -eq 'Auto' -and $ui.Profile.SelectedIndex -eq 1 -and [string]$ui.Preset.SelectedItem -eq 'Wlasny') 'A typed size must not change the orientation chosen by the user.'
            Assert ($ui.EmptyFieldSize.Text -match '^Pole 419 . 731 px' -and $ui.EmptyFieldSize.Text -match 'poziome: 731 . 419 px$' -and $ui.EmptyField.Width -lt $ui.EmptyField.Height) 'The empty field must be drawn as typed and name the size photos of the other orientation get.'
            $ui.WidthBox.Text = '731'; $ui.HeightBox.Text = '419'
            $ui.HeightBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            $ui.Ratio.SelectedIndex = 3
            Invoke-ResizerUiEvents
            Assert ([string]$ui.Ratio.SelectedItem.Tag -eq 'Fixed' -and $ui.WidthBox.Text -eq '731' -and $ui.HeightBox.Text -eq '419' -and $ui.SizePair.Visibility -eq 'Collapsed') 'A field that does not turn must keep the entered size and hide the two automatic sizes.'
            # Enter applies the typed size.
            $ui.WidthBox.Text = '500'
            Assert ($ui.HeightBox.Focus()) 'The height box must take the focus.'
            $ui.HeightBox.Text = '1000'
            Invoke-ResizerUiEvents
            Assert ($ui.EmptyFieldSize.Text -match '^Pole 731 . 419 px$') 'A typed size must wait for Enter or for leaving the box.'
            $enter = New-Object Windows.Input.KeyEventArgs([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($ui.HeightBox), 0, [Windows.Input.Key]::Return)
            $enter.RoutedEvent = [Windows.Input.Keyboard]::KeyDownEvent
            $ui.HeightBox.RaiseEvent($enter)
            Invoke-ResizerUiEvents
            Assert ([Math]::Abs($ui.EmptyField.Width / $ui.EmptyField.Height - 0.5) -lt 1e-9 -and $ui.EmptyFieldSize.Text -eq (T 'Pole 500 \u00D7 1000 px')) 'The empty field must follow the entered size, also a vertical one.'
            Save-UiRender $window 1440 1024 'Resizer-empty-field.png'
            # A window resized while a size is being typed keeps the field last applied.
            $ui.WidthBox.Text = '9'
            $emptyHeight = $ui.EmptyField.Height
            $window.Height += 40
            $window.UpdateLayout()
            Invoke-ResizerUiEvents
            Assert ($ui.EmptyField.Height -gt $emptyHeight + 10 -and [Math]::Abs($ui.EmptyField.Width / $ui.EmptyField.Height - 0.5) -lt 1e-9 -and $ui.EmptyFieldSize.Text -eq (T 'Pole 500 \u00D7 1000 px')) 'Resizing the window must not apply a size that is still being typed.'
            $window.Height -= 40
            $window.UpdateLayout()
            $ui.WidthBox.Text = 'x'
            $ui.WidthBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Invoke-ResizerUiEvents
            Assert ($ui.EmptyField.Visibility -eq 'Collapsed' -and $ui.EmptyFieldSize.Text -eq '') 'An invalid size must not draw a field.'
            $ui.WidthBox.Text = '500'
            $ui.WidthBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Invoke-ResizerUiEvents
            Assert ($ui.EmptyField.Visibility -eq 'Visible' -and $ui.EmptyFieldSize.Text -match '^Pole 500 . 1000 px$') 'A corrected size must draw the field again.'
            # Sizes can be saved to the list, remembered between runs and removed again.
            $settingsFile = Join-Path $env:RESIZER_CONFIG_DIR 'settings.json'
            # The file written before the window opened had sizes only, with a duplicate under leading zeros and two bad entries.
            Assert (@($ui.Preset.Items | Where-Object { $_ -like '*zapisany*' }) -join '|' -eq '300 x 200 (zapisany)|700 x 900 (zapisany)') 'Saved sizes must be read back, each once, without the damaged entries.'
            foreach ($stored in '300 x 200', '700 x 900') {
                $ui.Preset.SelectedItem = "$stored (zapisany)"
                Invoke-ResizerUiEvents
                Invoke-UiClick $ui.RemoveSize
                Invoke-ResizerUiEvents
            }
            Assert (@($ui.Preset.Items | Where-Object { $_ -like '*zapisany*' }).Count -eq 0 -and $ui.WidthBox.Text -eq '700' -and $ui.HeightBox.Text -eq '900') 'Removed sizes must leave the list and keep the field.'
            # A size that cannot be written to the file must not stay on the list.
            Remove-Item -LiteralPath $settingsFile
            [void](New-Item -ItemType Directory -Path $settingsFile)
            Invoke-UiClick $ui.SaveSize
            Invoke-ResizerUiEvents
            Assert ($ui.Status.Text -match '^Nie udalo sie zapisac rozmiaru' -and @($ui.Preset.Items | Where-Object { $_ -like '*zapisany*' }).Count -eq 0) 'A failed save must leave the list unchanged so it can be tried again.'
            Remove-Item -LiteralPath $settingsFile
            Invoke-UiClick $ui.SaveSize
            Invoke-ResizerUiEvents
            Assert ([string]$ui.Preset.SelectedItem -eq '700 x 900 (zapisany)' -and @((Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json).Sizes) -join '|' -eq '700 x 900') 'After the cause is gone the same save must succeed, in the window and in the file.'
            # A settings file that cannot be read must not be replaced by an empty list.
            [IO.File]::WriteAllText($settingsFile, '{"Sizes":["700 x 900"')
            Invoke-UiClick $ui.RemoveSize
            Invoke-ResizerUiEvents
            Assert ($ui.Status.Text -match '^Nie udalo sie zapisac listy rozmiarow' -and [string]$ui.Preset.SelectedItem -eq '700 x 900 (zapisany)' -and $ui.RemoveSize.IsEnabled -and (Get-Content -LiteralPath $settingsFile -Raw) -eq '{"Sizes":["700 x 900"') 'A failed removal must keep the entry, the selection and the file.'
            # Another window saved a size meanwhile: this window keeps it when it changes the list.
            [IO.File]::WriteAllText($settingsFile, '{"CheckOnStartup":false,"Sizes":["700 x 900","640 x 480"]}')
            Invoke-UiClick $ui.RemoveSize
            Invoke-ResizerUiEvents
            Assert (@($ui.Preset.Items | Where-Object { $_ -like '*zapisany*' }) -join '|' -eq '640 x 480 (zapisany)' -and @((Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json).Sizes) -join '|' -eq '640 x 480') 'A size saved by another window must survive a change made in this one.'
            $ui.Preset.SelectedItem = '640 x 480 (zapisany)'
            Invoke-ResizerUiEvents
            Invoke-UiClick $ui.RemoveSize
            Invoke-ResizerUiEvents
            $ui.WidthBox.Text = '500'; $ui.HeightBox.Text = '1000'
            $ui.HeightBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Invoke-ResizerUiEvents
            Assert (-not $ui.RemoveSize.IsEnabled) 'Only a saved size can be removed from the list.'
            Invoke-UiClick $ui.SaveSize
            Invoke-ResizerUiEvents
            Assert ([string]$ui.Preset.SelectedItem -eq '500 x 1000 (zapisany)' -and $ui.RemoveSize.IsEnabled -and @((Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json).Sizes) -contains '500 x 1000') 'Saving must add the typed size to the list and to the settings file.'
            Invoke-UiClick $ui.SaveSize
            Invoke-ResizerUiEvents
            Assert (@($ui.Preset.Items | Where-Object { $_ -eq '500 x 1000 (zapisany)' }).Count -eq 1) 'Saving the same size twice must keep one entry.'
            $ui.Profile.SelectedIndex = 0
            Invoke-ResizerUiEvents
            Assert ($ui.WidthBox.Text -eq '2880' -and $ui.Preset.Items -contains '500 x 1000 (zapisany)' -and -not $ui.RemoveSize.IsEnabled) 'The saved size must stay on the list under the store profile.'
            $ui.Preset.SelectedItem = '500 x 1000 (zapisany)'
            Invoke-ResizerUiEvents
            Assert ($ui.WidthBox.Text -eq '500' -and $ui.HeightBox.Text -eq '1000' -and [string]$ui.Ratio.SelectedItem.Tag -eq 'Auto' -and $ui.Mode.SelectedIndex -eq 0 -and [string]$ui.Preset.SelectedItem -eq '500 x 1000 (zapisany)' -and $ui.EmptyFieldSize.Text -match '^Pole 500 . 1000 px') 'Choosing a saved size must set that size and keep the chosen orientation.'
            $ui.WidthBox.Text = 'x'
            Invoke-UiClick $ui.SaveSize
            Invoke-ResizerUiEvents
            Assert ($ui.Status.Text -match '^Wpisz szerokosc' -and @((Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json).Sizes).Count -eq 1) 'An invalid size must not be saved.'
            $ui.WidthBox.Text = '500'
            $ui.Preset.SelectedItem = '500 x 1000 (zapisany)'
            Invoke-ResizerUiEvents
            Invoke-UiClick $ui.RemoveSize
            Invoke-ResizerUiEvents
            Assert (@($ui.Preset.Items | Where-Object { $_ -like '*zapisany*' }).Count -eq 0 -and -not $ui.RemoveSize.IsEnabled -and @((Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json).Sizes).Count -eq 0) 'Removing must take the size off the list and out of the settings file.'
            Assert ($ui.WidthBox.Text -eq '500' -and $ui.HeightBox.Text -eq '1000' -and [string]$ui.Ratio.SelectedItem.Tag -eq 'Auto' -and $ui.EmptyFieldSize.Text -match '^Pole 500 . 1000 px') 'Removing a size from the list must leave the field as it is.'
            # The second job: cropping in a field of exactly the typed size.
            $ui.WorkField.IsChecked = $true
            Invoke-ResizerUiEvents
            Assert ($ui.WidthBox.Text -eq '500' -and $ui.HeightBox.Text -eq '1000' -and $ui.Mode.SelectedIndex -eq 1 -and $ui.Ratio.Visibility -eq 'Collapsed' -and $ui.FitRow.Visibility -eq 'Collapsed' -and $ui.SizePair.Visibility -eq 'Collapsed' -and $ui.EmptyFieldSize.Text -match '^Pole 500 . 1000 px$') 'The field job must keep the size, crop, and hide the orientation and the fit.'
            # A horizontal photo dropped into the vertical field keeps the field as it was set.
            & $ui.AddSources @($landscape.FullPath)
            Wait-UiIdle $ui 'photo added to a set field'
            Assert ($ui.Mode.SelectedIndex -eq 1 -and $ui.CropOverlay.Visibility -eq 'Visible' -and $ui.PhotoDimensions.Text -match '^Pole 500 . 1000 px \| zdj.cie ') 'A photo added to a set field must show that field straight away and name its size.'
            Assert ($ui.EmptyPreview.Visibility -eq 'Collapsed' -and [Math]::Abs($ui.PreviewStage.Width / $ui.PreviewStage.Height - 0.5) -lt 1e-9) 'A photo added afterwards must land in the field that was set, not turn it.'
            # The reported case: with a horizontal photo in the field, changing only the width must leave the height alone.
            $ui.WidthBox.Text = '400'
            $ui.WidthBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Wait-UiIdle $ui 'narrower field with a photo in it'
            Assert ($ui.HeightBox.Text -eq '1000' -and $ui.PhotoDimensions.Text -match ('^Pole 400 . 1000 px . zdj.cie {0} . {1} px$' -f $landscape.OriginalWidth, $landscape.OriginalHeight) -and [Math]::Abs($ui.PreviewStage.Width / $ui.PreviewStage.Height - 0.4) -lt 1e-9) 'Changing the width of the field under a photo must change the width only.'
            # The reported folder: back in the series job a typed vertical size gives horizontal photos its horizontal form.
            $ui.WorkSeries.IsChecked = $true
            Wait-UiIdle $ui 'back to the series job'
            Assert ($ui.Mode.SelectedIndex -eq 0 -and $ui.Ratio.Visibility -eq 'Visible' -and $ui.FitRow.Visibility -eq 'Visible' -and [string]$ui.Ratio.SelectedItem.Tag -eq 'Auto') 'The series job must bring back its own fit and orientation.'
            $ui.WidthBox.Text = '472'; $ui.HeightBox.Text = '708'
            $ui.HeightBox.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.UIElement]::LostFocusEvent)))
            Wait-UiIdle $ui 'typed vertical size in the series job'
            $queued = @($ui.QueueItems | Where-Object FullPath -eq $landscape.FullPath)[0]
            Assert ([string]$ui.Ratio.SelectedItem.Tag -eq 'Auto' -and $ui.Mode.SelectedIndex -eq 0 -and [bool]$ui.WorkSeries.IsChecked -and $queued.Details -match '^708 x 472 px') ('In the series job a horizontal photo must get the horizontal form of a typed vertical size. Got: ' + $queued.Details)
            $ui.FitCrop.IsChecked = $true
            Wait-UiIdle $ui 'series crop of the typed size'
            Assert ([Math]::Abs($ui.PreviewStage.Width / $ui.PreviewStage.Height - 708 / 472) -lt 1e-9 -and $ui.PhotoDimensions.Text -match '^Pole 708 . 472 px .* pole obr.cone do zdj.cia$') 'Cropping a series must turn the field to the photo and say so.'
            $ui.Profile.SelectedIndex = 0
            Wait-UiIdle $ui 'store profile after the series crop'
            Invoke-UiClick $ui.ClearSources
            Wait-UiIdle $ui 'clear after the fixed field'
            $ui.Profile.SelectedIndex = 0
            Invoke-ResizerUiEvents
            Write-Host 'PASS: photo queue, groups, thumbnails, tri-state inclusion, native preview, navigation, zoom, drop, validation, asynchronous cancellation/restart, original-safe export, overlays and two renders.'
        } catch {
            $script:uiFailure = $_.ToString() + "`n" + $_.ScriptStackTrace
        } finally {
            # Allow asynchronous workers to finish before closing their window.
            if ($ui.ContainsKey('State')) {
                if ($ui.State.Busy) { Invoke-UiClick $ui.Cancel }
                try { Wait-UiIdle $ui 'safe window close' } catch {
                    if (-not $script:uiFailure) { $script:uiFailure = $_.ToString() }
                }
            }
            $window.Close()
        }
    }
    if ($script:uiFailure) { throw $script:uiFailure }
} finally {
    $env:RESIZER_CONFIG_DIR = $previousConfigDir
    $full = [IO.Path]::GetFullPath($fixture)
    $prefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\resizer-wpf-test-'
    if ($full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { Remove-Item -LiteralPath $full -Recurse -Force }
}
