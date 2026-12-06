# PC Toolkit - File Organizer: sorts the loose files of a folder into sub-folders by type or by date, with preview and undo.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')
Add-Type -TypeDefinition @'
using System.ComponentModel;
public class OrgRow : INotifyPropertyChanged {
  public event PropertyChangedEventHandler PropertyChanged;
  bool sel; public bool Selected { get { return sel; } set { sel = value; if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs("Selected")); } }
  public string Name { get; set; }
  public string Category { get; set; }
  public long Size { get; set; }
  public string SizeText { get; set; }
  public string Modified { get; set; }
  public string Target { get; set; }
  public string Source { get; set; }
  public string DateSource { get; set; }
  public System.DateTime Taken { get; set; }
}
'@

$LogDir = Join-Path $PSScriptRoot 'Logs'
$Categories = [ordered]@{
  'Images'     = 'jpg jpeg png gif bmp webp heic heif tif tiff svg ico raw cr2 nef arw dng psd avif'
  'Videos'     = 'mp4 mkv avi mov wmv webm flv m4v mpg mpeg 3gp ts'
  'Music'      = 'mp3 wav flac aac ogg m4a wma opus aiff mid'
  'Documents'  = 'pdf doc docx txt rtf odt ods odp xls xlsx xlsm csv ppt pptx md epub pages key numbers'
  'Archives'   = 'zip rar 7z tar gz tgz bz2 xz iso img cab'
  'Installers' = 'exe msi msix msixbundle appx appxbundle'
  'Code'       = 'ps1 psm1 py js ts jsx tsx html htm css json xml bat cmd sh java c cpp h cs go rs php rb ini cfg conf yml yaml toml sql log reg'
  'Fonts'      = 'ttf otf woff woff2 fon'
  '3D & Design'= 'stl obj fbx blend 3mf ai eps indd fig xd sketch'
  'Torrents'   = 'torrent'
}
$ExtMap = @{}; foreach ($c in $Categories.Keys) { foreach ($e in $Categories[$c] -split ' ') { $ExtMap[".$e"] = $c } }

$w = New-TkWindow @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Toolkit - File Organizer" Height="700" Width="1100" MinHeight="480" MinWidth="820" WindowStartupLocation="CenterScreen"
        Background="#1B1B1F" Foreground="#EEE" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources><!--THEME--></Window.Resources>
  <DockPanel Margin="16">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,12">
      <Button x:Name="BtnGallery" HorizontalAlignment="Right" Margin="0,0,0,-34" Padding="14,8" ToolTip="Pick your phone's camera folder and sort photos and videos into month folders, earliest first">
        <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8EA;" FontFamily="Segoe MDL2 Assets" Margin="0,0,8,0" VerticalAlignment="Center"/><TextBlock Text="Mobile Gallery Organizer"/></StackPanel>
      </Button>
      <TextBlock Text="File Organizer" FontSize="24" FontWeight="SemiBold"/>
      <TextBlock Foreground="#AAA" Text="Sorts the loose files in a folder into sub-folders. Nothing moves until you press Organize, and every move can be undone."/>
    </StackPanel>
    <Border DockPanel.Dock="Top" Background="#232328" CornerRadius="6" Padding="12" Margin="0,0,0,10">
      <StackPanel>
        <DockPanel>
          <TextBlock Text="Folder:" VerticalAlignment="Center" Margin="0,0,8,0"/>
          <Button x:Name="BtnBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
          <Button x:Name="BtnDocs" DockPanel.Dock="Right" Content="Documents" Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
          <Button x:Name="BtnDown" DockPanel.Dock="Right" Content="Downloads" Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
          <Button x:Name="BtnDesk" DockPanel.Dock="Right" Content="Desktop" Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
          <TextBox x:Name="FolderBox"/>
        </DockPanel>
        <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
          <TextBlock Text="Sort by:" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <RadioButton x:Name="ByType" Content="File type (Images, Videos, Documents...)" IsChecked="True" GroupName="mode"/>
          <RadioButton x:Name="ByDate" Content="Date (Year \ Month)" GroupName="mode"/>
          <RadioButton x:Name="ByBoth" Content="Type, then year" GroupName="mode"/>
          <RadioButton x:Name="ByGallery" Content="Mobile gallery (photos and videos by month taken)" GroupName="mode"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
          <CheckBox x:Name="SkipLinks" Content="Leave shortcuts in place" IsChecked="True"/>
          <CheckBox x:Name="SkipHidden" Content="Leave hidden and system files" IsChecked="True"/>
          <CheckBox x:Name="SkipRecent" Content="Leave files changed in the last 24 hours" IsChecked="False"/>
          <Button x:Name="BtnPreview" Content="Preview" Margin="8,0,0,0"/>
        </StackPanel>
        <StackPanel x:Name="GalleryOpts" Orientation="Horizontal" Margin="0,8,0,0" Visibility="Collapsed">
          <TextBlock Text="Gallery:" VerticalAlignment="Center" Margin="0,0,10,0" Foreground="#E6A0A8"/>
          <CheckBox x:Name="IncludeSub" Content="Include sub-folders (Camera, Screenshots...)" IsChecked="True"/>
          <CheckBox x:Name="RenameByDate" Content="Rename to date taken, so files list earliest to latest everywhere" IsChecked="True"/>
          <CheckBox x:Name="GroupPlace" Content="Group by place" IsChecked="False" ToolTip="Puts photos in folders named after the town they were taken in (from the phone's GPS). Town names are looked up online at OpenStreetMap using approximate locations (about 10 km); results are remembered."/>
        </StackPanel>
      </StackPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="#232328" CornerRadius="4" Padding="10,6" Margin="0,10,0,0">
      <TextBlock x:Name="StatusText" Foreground="#CCC" Text="Pick a folder and press Preview."/>
    </Border>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Button x:Name="BtnOrganize" Content="Organize selected" IsEnabled="False"/>
      <Button x:Name="BtnUndo" Content="Undo last organize" Style="{StaticResource Ghost}"/>
      <Button x:Name="BtnOpen" Content="Open folder" Style="{StaticResource Ghost}"/>
      <Button x:Name="BtnAuto" Content="Auto-organize daily: off" Style="{StaticResource Ghost}" ToolTip="Tidy this folder automatically once a day, using the chosen mode. Files changed in the last 24 hours and unfinished downloads are left alone."/>
      <TextBlock x:Name="Summary" Foreground="#AAA" VerticalAlignment="Center"/>
    </DockPanel>
    <DataGrid x:Name="Grid">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
          <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
        </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
        <DataGridTextColumn Header="File" Binding="{Binding Name}" Width="2*" IsReadOnly="True"/>
        <DataGridTextColumn Header="Type" Binding="{Binding Category}" Width="110" IsReadOnly="True"/>
        <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="90" IsReadOnly="True"/>
        <DataGridTextColumn Header="Modified" Binding="{Binding Modified}" Width="130" IsReadOnly="True"/>
        <DataGridTextColumn Header="Date from" Binding="{Binding DateSource}" Width="110" IsReadOnly="True" Visibility="Collapsed"/>
        <DataGridTextColumn Header="Moves to" Binding="{Binding Target}" Width="1.3*" IsReadOnly="True"/>
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
'@
$Window = $w.Window; $ui = $w.UI
$Rows = New-Object System.Collections.ObjectModel.ObservableCollection[OrgRow]
$ui.Grid.ItemsSource = $Rows
$ui.FolderBox.Text = [Environment]::GetFolderPath('UserProfile') + '\Downloads'

function Update-OrgSummary {
  $sel = @($Rows | Where-Object Selected)
  $folders = @($sel | ForEach-Object { Split-Path $_.Target -Parent } | Select-Object -Unique).Count
  $ui.Summary.Text = "  $($sel.Count) of $($Rows.Count) files selected, into $folders folder(s)  ($(Format-TkSize (($sel | Measure-Object Size -Sum).Sum)))"
  $ui.BtnOrganize.IsEnabled = $sel.Count -gt 0
}

function Get-TargetSubfolder($f) {
  $cat = $ExtMap[$f.Extension.ToLowerInvariant()]; if (-not $cat) { $cat = 'Other' }
  $year = $f.LastWriteTime.ToString('yyyy'); $month = $f.LastWriteTime.ToString('MM - MMMM', [Globalization.CultureInfo]::InvariantCulture)
  if ($ui.ByDate.IsChecked) { return @($cat, "$year\$month") }
  if ($ui.ByBoth.IsChecked) { return @($cat, "$cat\$year") }
  @($cat, $cat)
}

function Start-Preview {
  # use the full, canonical folder path so already-organized files are recognised
  try { $full = (Get-Item -LiteralPath $ui.FolderBox.Text.Trim() -ErrorAction Stop).FullName; if ($full -ne $ui.FolderBox.Text) { $ui.FolderBox.Text = $full } } catch { }
  Set-GalleryColumns ([bool]$ui.ByGallery.IsChecked)
  if ($ui.ByGallery.IsChecked) { Start-GalleryPreview; return }
  $Rows.Clear()
  $dir = $ui.FolderBox.Text.Trim().TrimEnd('\')
  if (-not (Test-Path -LiteralPath $dir -PathType Container)) { $ui.StatusText.Text = 'That folder does not exist.'; Update-OrgSummary; return }
  if ($dir -match '^[A-Za-z]:$' -or $dir -match '^[A-Za-z]:\\(Windows|Program Files|Program Files \(x86\)|ProgramData)(\\|$)') { $ui.StatusText.Text = 'For safety, drive roots and system folders cannot be organized.'; Update-OrgSummary; return }
  $cut = (Get-Date).AddHours(-24)
  $files = Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue
  foreach ($f in $files) {
    if ($ui.SkipLinks.IsChecked -and $f.Extension -in '.lnk', '.url') { continue }
    if ($ui.SkipHidden.IsChecked -and ($f.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))) { continue }
    if ($f.Name -in 'desktop.ini', 'thumbs.db') { continue }
    if ($ui.SkipRecent.IsChecked -and $f.LastWriteTime -gt $cut) { continue }
    $t = Get-TargetSubfolder $f
    $Rows.Add((New-Object OrgRow -Property @{ Selected = $true; Name = $f.Name; Category = $t[0]; Size = $f.Length; SizeText = (Format-TkSize $f.Length)
      Modified = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'); Target = (Join-Path $t[1] $f.Name); Source = $f.FullName }))
  }
  foreach ($r in $Rows) { $r.Add_PropertyChanged({ Update-OrgSummary }) }
  $ui.StatusText.Text = if ($Rows.Count) { "Preview ready - untick anything you want to leave where it is, then press Organize selected." } else { 'No loose files to organize in this folder.' }
  Update-OrgSummary
}

function Get-FreeName([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $path }
  $d = Split-Path $path -Parent; $b = [IO.Path]::GetFileNameWithoutExtension($path); $e = [IO.Path]::GetExtension($path); $i = 2
  while (Test-Path -LiteralPath (Join-Path $d "$b ($i)$e")) { $i++ }
  Join-Path $d "$b ($i)$e"
}

function Invoke-Organize {
  $dir = $ui.FolderBox.Text.Trim().TrimEnd('\')
  $sel = @($Rows | Where-Object Selected)
  if (-not $sel) { return }
  if ((Show-TkMessage $Window "Move $($sel.Count) file(s) into sub-folders of`n$dir ?`n`nYou can undo this with 'Undo last organize'." 'Organize files' 'OKCancel' 'Question') -ne 'OK') { return }
  New-Item -ItemType Directory -Force $LogDir | Out-Null
  $log = Join-Path $LogDir ('organize-{0:yyyy-MM-dd_HHmmss}.tsv' -f (Get-Date))
  $lines = New-Object System.Collections.Generic.List[string]; $lines.Add("original`tnew"); $lines.Add("#root`t$dir")
  $moved = 0; $failed = New-Object System.Collections.Generic.List[string]
  $Window.Cursor = 'Wait'
  try {
    foreach ($r in $sel) {
      try {
        $dest = Get-FreeName (Join-Path $dir $r.Target)
        if ((Join-Path $dir $r.Target) -eq $r.Source) { continue }
        New-Item -ItemType Directory -Force (Split-Path $dest -Parent) | Out-Null
        Move-Item -LiteralPath $r.Source -Destination $dest
        $lines.Add("$($r.Source)`t$dest"); $moved++
      } catch { $failed.Add("$($r.Name): $($_.Exception.Message)") }
    }
  } finally { $Window.Cursor = $null; [IO.File]::WriteAllLines($log, $lines, [Text.Encoding]::UTF8) }
  if ($moved) { Write-TkHistory 'File Organizer' 'Organized files' "$moved file(s) in $dir" @{ Type = 'organize'; Log = $log } }
  $msg = "$moved file(s) organized."
  if ($failed.Count) { $msg += "`n`nNot moved (probably open in another program):`n" + (($failed | Select-Object -First 12) -join "`n") }
  Show-TkMessage $Window $msg 'Done' | Out-Null
  Start-Preview
  $ui.StatusText.Text = "$moved file(s) organized. Undo log: $log"
}

function Invoke-Undo {
  $last = Get-ChildItem $LogDir -Filter 'organize-*.tsv' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $last) { Show-TkMessage $Window 'There is nothing to undo.' | Out-Null; return }
  $rootLine = Get-Content $last.FullName -Encoding UTF8 | Where-Object { $_ -like "#root`t*" } | Select-Object -First 1
  $orgRoot = if ($rootLine) { ($rootLine -split "`t")[1] } else { $null }
  $entries = @(Get-Content $last.FullName -Encoding UTF8 | Select-Object -Skip 1 | Where-Object { $_ -notlike "#root`t*" } | ForEach-Object { $p = $_ -split "`t"; [pscustomobject]@{ Original = $p[0]; New = $p[1] } })
  if ((Show-TkMessage $Window "Put $($entries.Count) file(s) from the organize on $($last.LastWriteTime.ToString('yyyy-MM-dd HH:mm')) back where they were?" 'Undo organize' 'OKCancel' 'Question') -ne 'OK') { return }
  $back = 0; $skip = 0; $dirs = New-Object System.Collections.Generic.HashSet[string]
  foreach ($e in $entries) {
    if ((Test-Path -LiteralPath $e.New) -and -not (Test-Path -LiteralPath $e.Original)) {
      Move-Item -LiteralPath $e.New -Destination $e.Original; $back++
      $d = Split-Path $e.New -Parent
      if ($orgRoot) { while ($d -and $d.StartsWith($orgRoot.TrimEnd('\') + '\') -and $d -ne (Split-Path $e.Original -Parent)) { [void]$dirs.Add($d); $d = Split-Path $d -Parent } }
      else { while ($d -and $d.Length -gt (Split-Path $e.Original -Parent).Length) { [void]$dirs.Add($d); $d = Split-Path $d -Parent } }
    } else { $skip++ }
  }
  foreach ($d in ($dirs | Sort-Object Length -Descending)) { if ((Test-Path -LiteralPath $d) -and -not (Get-ChildItem -LiteralPath $d -Force)) { Remove-Item -LiteralPath $d } }
  Rename-Item $last.FullName ($last.Name + '.undone')
  Show-TkMessage $Window "$back file(s) moved back.$(if ($skip) { " $skip skipped (already moved or renamed)." })" 'Undo complete' | Out-Null
  Start-Preview
}

# ---------- Mobile gallery ----------
$GalleryExt = '.jpg .jpeg .png .heic .heif .webp .gif .dng .raw .cr2 .nef .arw .tif .tiff .bmp .mp4 .mov .3gp .mkv .m4v .avi' -split ' '
$VideoExt = '.mp4 .mov .3gp .mkv .m4v .avi' -split ' '
$Months = 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
$DateReader = {
  param($Paths, $Sync, $Gps, $Cache)
  Add-Type -AssemblyName System.Drawing
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $min = [datetime]'1995-01-01'; $max = (Get-Date).AddDays(1)
  $shell = New-Object -ComObject Shell.Application; $ns = @{}
  $rx = [regex]'(?<!\d)((?:19|20)\d{2})[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12]\d|3[01])(?:[-_ T.]{1,3}([01]\d|2[0-3])[-_.:]?([0-5]\d)[-_.:]?([0-5]\d))?(?!\d)'
  foreach ($p in $Paths) {
    $d = $null; $src = ''; $lat = $null; $lon = $null
    $name = [IO.Path]::GetFileName($p); $ext = [IO.Path]::GetExtension($p).ToLowerInvariant()
    # 1. camera data inside JPEG/TIFF (local time, exactly as the phone wrote it)
    if ($ext -in '.jpg', '.jpeg', '.tif', '.tiff') {
      try {
        $fs = [IO.File]::OpenRead($p)
        try { $img = [Drawing.Image]::FromStream($fs, $false, $false)
          try { foreach ($id in 0x9003, 0x9004) { if ($img.PropertyIdList -contains $id) {
                $t = [Text.Encoding]::ASCII.GetString($img.GetPropertyItem($id).Value).Trim([char]0).Trim(); $x = [datetime]::MinValue
                if ([datetime]::TryParseExact($t, 'yyyy:MM:dd HH:mm:ss', $inv, 'None', [ref]$x) -and $x -gt $min -and $x -lt $max) { $d = $x; $src = 'Camera data'; break } } }
                if ($Gps -and ($img.PropertyIdList -contains 2) -and ($img.PropertyIdList -contains 4)) {
                  $conv = { param($b) $v = 0.0; for ($k = 0; $k -lt 3; $k++) { $n = [BitConverter]::ToUInt32($b, $k * 8); $dd = [BitConverter]::ToUInt32($b, $k * 8 + 4); if ($dd) { $v += ($n / $dd) / [math]::Pow(60, $k) } }; $v }
                  $la = & $conv $img.GetPropertyItem(2).Value; $lo = & $conv $img.GetPropertyItem(4).Value
                  if (($img.PropertyIdList -contains 1) -and [char]$img.GetPropertyItem(1).Value[0] -eq 'S') { $la = -$la }
                  if (($img.PropertyIdList -contains 3) -and [char]$img.GetPropertyItem(3).Value[0] -eq 'W') { $lo = -$lo }
                  if ($la -ne 0 -or $lo -ne 0) { $lat = $la; $lon = $lo } } }
          finally { $img.Dispose() } } finally { $fs.Dispose() }
      } catch { }
    }
    # 2. date in the file name (IMG_20250114_093012, PXL_..., VID_..., Screenshot_2025-01-14-09-30-12, IMG-20250114-WA0001)
    $m = $null
    if (-not $d) { $m = $rx.Match($name); if ($m.Success -and $m.Groups[4].Success) {
        try { $x = [datetime]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value, [int]$m.Groups[4].Value, [int]$m.Groups[5].Value, [int]$m.Groups[6].Value); if ($x -gt $min -and $x -lt $max) { $d = $x; $src = 'File name' } } catch { } } }
    # 3. Windows photo/video metadata (HEIC, PNG, videos) - Windows gives it in UTC, so convert to local time
    if (-not $d) {
      try {
        $dir = [IO.Path]::GetDirectoryName($p); if (-not $ns.ContainsKey($dir)) { $ns[$dir] = $shell.Namespace($dir) }
        $it = $ns[$dir].ParseName($name)
        foreach ($prop in 'System.Photo.DateTaken', 'System.Media.DateEncoded') {
          $v = $it.ExtendedProperty($prop)
          if ($v) { $x = [datetime]::SpecifyKind([datetime]$v, 'Utc').ToLocalTime(); if ($x -gt $min -and $x -lt $max) { $d = $x; $src = 'Camera data'; break } }
        }
      } catch { }
    }
    # 4. date-only file names (WhatsApp etc.)
    if (-not $d -and $m -and $m.Success) { try { $x = [datetime]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value); if ($x -gt $min -and $x -lt $max) { $d = $x; $src = 'File name (day)' } } catch { } }
    # 5. last resort: the file's own modified date
    if (-not $d) { $d = [IO.File]::GetLastWriteTime($p); $src = 'File date (guess)' }
    # GPS for HEIC/PNG/videos via Windows metadata
    if ($Gps -and $null -eq $lat) {
      try {
        $dir = [IO.Path]::GetDirectoryName($p); if (-not $ns.ContainsKey($dir)) { $ns[$dir] = $shell.Namespace($dir) }
        $it = $ns[$dir].ParseName($name)
        $la = $it.ExtendedProperty('System.GPS.LatitudeDecimal'); $lo = $it.ExtendedProperty('System.GPS.LongitudeDecimal')
        if ($null -eq $la) {
          $a = $it.ExtendedProperty('System.GPS.Latitude'); $b = $it.ExtendedProperty('System.GPS.Longitude')
          if ($a -and $b) { $la = $a[0] + $a[1] / 60 + $a[2] / 3600; $lo = $b[0] + $b[1] / 60 + $b[2] / 3600
            if ($it.ExtendedProperty('System.GPS.LatitudeRef') -eq 'S') { $la = -$la }; if ($it.ExtendedProperty('System.GPS.LongitudeRef') -eq 'W') { $lo = -$lo } }
        }
        if ($null -ne $la -and ([double]$la -ne 0 -or [double]$lo -ne 0)) { $lat = [double]$la; $lon = [double]$lo }
      } catch { }
    }
    $Sync.Done++
    [pscustomobject]@{ Path = $p; Taken = $d; Source = $src; Lat = $lat; Lon = $lon; Place = $null }
  }
}

$PlaceLookup = {
  param($Items, $Sync, $Cache)
  $keys = @($Items | Where-Object { $null -ne $_.Lat } | ForEach-Object { [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:F1},{1:F1}', $_.Lat, $_.Lon) } | Select-Object -Unique)
  $i = 0
  foreach ($k in $keys) {
    $i++
    if ($Cache.ContainsKey($k)) { continue }
    $Sync.Status = "Looking up place names... $i of $($keys.Count)"
    $ll = $k -split ','
    try {
      $u = "https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=10&accept-language=en&lat=$($ll[0])&lon=$($ll[1])"
      $r = Invoke-RestMethod $u -UserAgent 'PCToolkit-GalleryOrganizer/1.0' -TimeoutSec 15
      $a = $r.address; $town = @($a.city, $a.town, $a.village, $a.municipality, $a.county, $a.state) | Where-Object { $_ } | Select-Object -First 1
      $Cache[$k] = if ($town) { "$town, $($a.country)" } elseif ($a.country) { $a.country } else { 'Unknown place' }
    } catch { $Cache[$k] = $null }
    Start-Sleep -Milliseconds 1100
  }
  foreach ($it in $Items) {
    $it.Place = if ($null -ne $it.Lat) { $c = $Cache[([string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:F1},{1:F1}', $it.Lat, $it.Lon))]; if ($c) { $c } else { 'Unknown place' } } else { 'No location' }
    $it.Place = ($it.Place -replace '[\\/:*?"<>|]', '-').Trim().TrimEnd('.')
  }
  $Items
}

$script:GJob = $null
$gTimer = New-Object Windows.Threading.DispatcherTimer; $gTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$gTimer.Add_Tick({
  $j = $script:GJob; if (-not $j) { return }
  if (-not $j.Handle.IsCompleted) { $ui.StatusText.Text = if ($j.Sync.Status) { $j.Sync.Status } else { "Reading the date each photo/video was taken... $($j.Sync.Done) of $($j.Total)" }; return }
  $gTimer.Stop(); $script:GJob = $null
  try { $res = @($j.PS.EndInvoke($j.Handle)) } catch { $ui.StatusText.Text = "Could not read dates: $($_.Exception.Message)"; return } finally { $j.PS.Dispose(); $j.RS.Close() }
  Set-Busy $false
  if ($ui.GroupPlace.IsChecked -and $script:PlaceCache.Count) { $o = [ordered]@{}; foreach ($k in $script:PlaceCache.Keys) { if ($script:PlaceCache[$k]) { $o[$k] = $script:PlaceCache[$k] } }; Save-TkSetting 'PlaceCache' ([pscustomobject]$o) }
  Show-GalleryPlan $j.Dir $res
})

function Set-Busy([bool]$b) { foreach ($c in 'BtnPreview', 'BtnGallery', 'BtnOrganize', 'BtnUndo', 'BtnBrowse', 'BtnDesk', 'BtnDown', 'BtnDocs') { $ui[$c].IsEnabled = -not $b }; if (-not $b) { Update-OrgSummary } }

function Set-GalleryColumns([bool]$on) {
  $ui.GalleryOpts.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
  $ui.Grid.Columns[4].Header = if ($on) { 'Date taken' } else { 'Modified' }
  $ui.Grid.Columns[5].Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
}

function Start-GalleryPreview {
  $Rows.Clear(); Update-OrgSummary
  $dir = $ui.FolderBox.Text.Trim().TrimEnd('\')
  if (-not (Test-Path -LiteralPath $dir -PathType Container)) { $ui.StatusText.Text = 'That folder does not exist.'; return }
  if ($dir -match '^[A-Za-z]:$' -or $dir -match '^[A-Za-z]:\\(Windows|Program Files|Program Files \(x86\)|ProgramData)(\\|$)') { $ui.StatusText.Text = 'For safety, drive roots and system folders cannot be organized.'; return }
  $files = @(Get-ChildItem -LiteralPath $dir -File -Force -Recurse:([bool]$ui.IncludeSub.IsChecked) -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension.ToLowerInvariant() -in $GalleryExt -and -not ($_.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) -and $_.FullName -notmatch '\\\.(thumbnails|trashed)' })
  if (-not $files) { $ui.StatusText.Text = 'No photos or videos found in this folder.'; return }
  $sync = [hashtable]::Synchronized(@{ Done = 0 })
  $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
  $ps = [powershell]::Create(); $ps.Runspace = $rs
  $script:PlaceCache = @{}; $pc = Get-TkSetting 'PlaceCache'; if ($pc) { foreach ($p in $pc.PSObject.Properties) { $script:PlaceCache[$p.Name] = $p.Value } }
  $gps = [bool]$ui.GroupPlace.IsChecked
  $script:PlaceCache = [hashtable]::Synchronized($script:PlaceCache)
  $sync.Status = ''
  $script_ = if ($gps) { '$r = @(& { ' + $DateReader.ToString() + ' } @args); & { ' + $PlaceLookup.ToString() + ' } $r $args[1] $args[3]' } else { $DateReader.ToString() }
  [void]$ps.AddScript($script_).AddArgument([string[]]$files.FullName).AddArgument($sync).AddArgument($gps).AddArgument($script:PlaceCache)
  $script:GJob = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); Sync = $sync; Total = $files.Count; Dir = $dir }
  Set-Busy $true; $gTimer.Start()
}

function Show-GalleryPlan([string]$dir, $res) {
  $Rows.Clear()
  $years = @($res | ForEach-Object { $_.Taken.Year } | Select-Object -Unique)
  $multiYear = $years.Count -gt 1
  foreach ($r in ($res | Sort-Object Taken, Path)) {
    $fi = [IO.FileInfo]$r.Path; $t = $r.Taken
    $month = '{0:D2} {1}' -f $t.Month, $Months[$t.Month - 1]
    $folder = if ($multiYear) { "$($t.Year)\$month" } else { $month }
    if ($ui.GroupPlace.IsChecked -and $r.Place) { $folder = Join-Path $r.Place $folder }
    $newName = if ($ui.RenameByDate.IsChecked) { $t.ToString('yyyy-MM-dd HH.mm.ss', [Globalization.CultureInfo]::InvariantCulture) + $fi.Extension.ToLowerInvariant() } else { $fi.Name }
    $target = Join-Path $folder $newName
    if ((Join-Path $dir $target) -eq $fi.FullName) { continue }   # already organized
    $Rows.Add((New-Object OrgRow -Property @{ Selected = $true; Name = $fi.FullName.Substring($dir.Length).TrimStart('\'); Category = $(if ($fi.Extension.ToLowerInvariant() -in $VideoExt) { 'Video' } else { 'Photo' }) + $(if ($r.Place) { ' - ' + $r.Place } else { '' })
      Size = $fi.Length; SizeText = (Format-TkSize $fi.Length); Modified = $t.ToString('yyyy-MM-dd HH:mm:ss'); Taken = $t; DateSource = $r.Source; Target = $target; Source = $fi.FullName }))
  }
  foreach ($row in $Rows) { $row.Add_PropertyChanged({ Update-OrgSummary }) }
  $guess = @($Rows | Where-Object { $_.DateSource -like 'File date*' }).Count
  $span = if ($Rows.Count) { "from $($Rows[0].Taken.ToString('d MMM yyyy')) to $($Rows[$Rows.Count - 1].Taken.ToString('d MMM yyyy'))" } else { '' }
  $ui.StatusText.Text = if ($Rows.Count) { "$($Rows.Count) photos/videos $span, listed earliest first.$(if ($multiYear) { ' Spans several years, so months are grouped inside year folders.' })$(if ($guess) { " $guess had no camera date - their file date is used." })" } else { 'Everything here is already organized by month.' }
  Update-OrgSummary
}

$ui.BtnGallery.Add_Click({
  $d = New-Object System.Windows.Forms.FolderBrowserDialog; $d.Description = 'Choose the folder with your phone camera photos (for example a copied DCIM\Camera folder)'
  $d.SelectedPath = $ui.FolderBox.Text
  if ($d.ShowDialog() -ne 'OK') { return }
  $ui.FolderBox.Text = $d.SelectedPath; $ui.ByGallery.IsChecked = $true; Set-GalleryColumns $true; Start-GalleryPreview
})

# ---------- daily auto-organize ----------
function Get-AutoList { @(Get-TkSetting 'AutoOrganize' @() | Where-Object { $_.Folder }) }
function Update-AutoButton {
  $dir = $ui.FolderBox.Text.Trim().TrimEnd('\')
  $hit = Get-AutoList | Where-Object { $_.Folder -eq $dir }
  $ui.BtnAuto.Content = if ($hit) { "Auto-organize daily: ON ($($hit.Mode))" } else { 'Auto-organize daily: off' }
}
$ui.BtnAuto.Add_Click({
  $dir = $ui.FolderBox.Text.Trim().TrimEnd('\')
  $list = Get-AutoList; $hit = $list | Where-Object { $_.Folder -eq $dir }
  if ($hit) {
    if ((Show-TkMessage $Window "Stop organizing this folder automatically?`n`n$dir" 'Auto-organize' 'OKCancel' 'Question') -ne 'OK') { return }
    $list = @($list | Where-Object { $_.Folder -ne $dir })
  } else {
    if ($ui.ByGallery.IsChecked) { Show-TkMessage $Window 'Auto-organize works with File type, Date, or Type-then-year. Pick one of those first.' | Out-Null; return }
    if (-not (Test-Path -LiteralPath $dir -PathType Container) -or $dir -match '^[A-Za-z]:$') { Show-TkMessage $Window 'Choose a valid folder first.' | Out-Null; return }
    $mode = if ($ui.ByDate.IsChecked) { 'Date' } elseif ($ui.ByBoth.IsChecked) { 'Both' } else { 'Type' }
    if ((Show-TkMessage $Window "Organize this folder automatically every day (by $mode)?`n`n$dir`n`nFiles changed in the last 24 hours and unfinished downloads are left alone. Every run is logged in Activity History, where you can undo it." 'Auto-organize' 'OKCancel' 'Question') -ne 'OK') { return }
    $list = @($list) + [pscustomobject]@{ Folder = $dir; Mode = $mode }
  }
  Save-TkSetting 'AutoOrganize' @($list)
  if ($list.Count) { Register-TkTask 'Auto organize' 'AutoOrganize.ps1' '' (New-ScheduledTaskTrigger -Daily -At '13:00') } else { Remove-TkTask 'Auto organize' }
  Write-TkHistory 'File Organizer' $(if ($hit) { 'Auto-organize turned off' } else { 'Auto-organize turned on' }) $dir $null
  Update-AutoButton
})
$ui.FolderBox.Add_TextChanged({ Update-AutoButton })

$ui.BtnPreview.Add_Click({ Start-Preview })
$ui.BtnOrganize.Add_Click({ Invoke-Organize })
$ui.BtnUndo.Add_Click({ Invoke-Undo })
$ui.BtnOpen.Add_Click({ if (Test-Path -LiteralPath $ui.FolderBox.Text) { Start-Process explorer.exe $ui.FolderBox.Text } })
$ui.BtnDesk.Add_Click({ $ui.FolderBox.Text = [Environment]::GetFolderPath('Desktop'); Start-Preview })
$ui.BtnDown.Add_Click({ $ui.FolderBox.Text = [Environment]::GetFolderPath('UserProfile') + '\Downloads'; Start-Preview })
$ui.BtnDocs.Add_Click({ $ui.FolderBox.Text = [Environment]::GetFolderPath('MyDocuments'); Start-Preview })
$ui.BtnBrowse.Add_Click({
  $d = New-Object System.Windows.Forms.FolderBrowserDialog; $d.SelectedPath = $ui.FolderBox.Text; $d.Description = 'Choose the folder to organize'
  if ($d.ShowDialog() -eq 'OK') { $ui.FolderBox.Text = $d.SelectedPath; Start-Preview }
})
foreach ($c in 'ByType', 'ByDate', 'ByBoth', 'ByGallery', 'SkipLinks', 'SkipHidden', 'SkipRecent', 'IncludeSub', 'RenameByDate', 'GroupPlace') { $ui[$c].Add_Click({ if ($Rows.Count -or $ui.ByGallery.IsChecked) { Start-Preview } }) }

$Window.Add_Closing({ $gTimer.Stop(); if ($script:GJob) { try { $script:GJob.PS.Stop(); $script:GJob.RS.Close() } catch { } } })
$Window.Add_ContentRendered({
  Update-AutoButton
  if ($env:TK_GALLERY) { $ui.FolderBox.Text = $env:TK_GALLERY; $ui.ByGallery.IsChecked = $true }
  Start-Preview
  if ($env:TK_SELFTEST) {
    # Self-test only: confirmations auto-accept; steps run once the date reading has finished
    function global:Show-TkMessage { 'OK' }
    $script:step = 0
    $st = New-Object Windows.Threading.DispatcherTimer; $st.Interval = [TimeSpan]::FromSeconds(1)
    $st.Add_Tick({
      if ($script:GJob) { return }
      switch ($script:step) {
        0 { Save-TkShot $Window (Join-Path $env:TK_SELFTEST 'org-preview.png'); if (-not $env:TK_DOMOVE) { $Window.Close(); return } ; Invoke-Organize }
        1 { Save-TkShot $Window (Join-Path $env:TK_SELFTEST 'org-after.png'); Invoke-Undo }
        2 { Save-TkShot $Window (Join-Path $env:TK_SELFTEST 'org-undone.png'); $Window.Close() }
      }
      $script:step++
    }); $st.Start()
  }
})
[void]$Window.ShowDialog()




