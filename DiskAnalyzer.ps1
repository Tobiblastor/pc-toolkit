# PC Toolkit - Disk Space Analyzer: shows what is taking space on a drive or folder, biggest first.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -TypeDefinition @'
using System; using System.IO; using System.Collections.Generic; using System.Collections.Concurrent; using System.Threading; using System.Threading.Tasks;
public class ExtStat { public long Size; public long Count; }
public class MapRect { public double X, Y, W, H; public int Index; }
public static class TreeMap {
  // Squarified treemap: lays out sizes (sorted biggest first) inside the rectangle, keeping boxes close to square.
  public static List<MapRect> Layout(double[] sizes, double x, double y, double w, double h) {
    var res = new List<MapRect>(); double total = 0; foreach (var v in sizes) total += v;
    if (total <= 0 || w <= 0 || h <= 0) return res;
    double scale = w * h / total; int i = 0;
    while (i < sizes.Length) {
      double side = Math.Min(w, h); var row = new List<int>(); double rowSum = 0, worst = double.MaxValue;
      while (i < sizes.Length) {
        double a = sizes[i] * scale; if (a <= 0) { i++; continue; }
        double ns = rowSum + a, mx = a, mn = a; foreach (var r in row) { double ra = sizes[r] * scale; mx = Math.Max(mx, ra); mn = Math.Min(mn, ra); }
        double nw = Math.Max(side * side * mx / (ns * ns), (ns * ns) / (side * side * mn));
        if (row.Count > 0 && nw > worst) break;
        row.Add(i); rowSum = ns; worst = nw; i++;
      }
      if (row.Count == 0) break;
      double thick = rowSum / side, off = 0;
      foreach (var r in row) {
        double len = sizes[r] * scale / thick;
        if (w >= h) res.Add(new MapRect { X = x, Y = y + off, W = thick, H = len, Index = r }); else res.Add(new MapRect { X = x + off, Y = y, W = len, H = thick, Index = r });
        off += len;
      }
      if (w >= h) { x += thick; w -= thick; } else { y += thick; h -= thick; }
    }
    return res;
  }
}
public class DiskNode { public string Name; public string FullPath; public long Size; public long Files; public long Folders; public bool Denied; public DiskNode Parent; public List<DiskNode> Children = new List<DiskNode>(); }
public class BigFile { public string FullPath { get; set; } public long Size { get; set; } public DateTime Modified { get; set; } }
public class DiskScanner {
  public long FilesScanned; public long Errors; public volatile string Current = ""; public volatile bool Cancel;
  public ConcurrentDictionary<string, ExtStat> Ext = new ConcurrentDictionary<string, ExtStat>(StringComparer.OrdinalIgnoreCase);
  public ConcurrentBag<BigFile> OldLarge = new ConcurrentBag<BigFile>(); public long OldLargeMin = 50L * 1024 * 1024; DateTime oldCut = DateTime.Now.AddMonths(-6);
  readonly object lk = new object(); readonly List<BigFile> big = new List<BigFile>(); long bigMin = 0; const int BigMax = 300;
  public Task<DiskNode> ScanAsync(string path) { return Task.Run(() => Scan(path)); }
  public DiskNode Scan(string path) { var root = new DiskNode { Name = path, FullPath = path }; Walk(root, 0); return root; }
  void Walk(DiskNode n, int depth) {
    if (Cancel) return;
    DirectoryInfo di = new DirectoryInfo(n.FullPath); Current = n.FullPath;
    try {
      foreach (var f in di.EnumerateFiles()) {
        long len = 0; try { len = f.Length; } catch { continue; }
        n.Size += len; n.Files++; Interlocked.Increment(ref FilesScanned);
        string ext = f.Extension; if (ext.Length == 0 || ext.Length > 12) ext = "(none)";
        var st = Ext.GetOrAdd(ext, k => new ExtStat()); Interlocked.Add(ref st.Size, len); Interlocked.Increment(ref st.Count);
        if (len >= OldLargeMin) { DateTime m; try { m = f.LastWriteTime; } catch { m = DateTime.MaxValue; } if (m < oldCut) OldLarge.Add(new BigFile { FullPath = f.FullName, Size = len, Modified = m }); }
        if (len > Interlocked.Read(ref bigMin)) AddBig(f, len);
      }
    } catch { n.Denied = true; Interlocked.Increment(ref Errors); }
    var subs = new List<DiskNode>();
    try { foreach (var d in di.EnumerateDirectories()) { if ((d.Attributes & FileAttributes.ReparsePoint) != 0) continue; subs.Add(new DiskNode { Name = d.Name, FullPath = d.FullName, Parent = n }); } }
    catch { n.Denied = true; }
    if (depth < 2) Parallel.ForEach(subs, s => Walk(s, depth + 1)); else foreach (var s in subs) Walk(s, depth + 1);
    foreach (var s in subs) { n.Size += s.Size; n.Files += s.Files; n.Folders += 1 + s.Folders; }
    subs.Sort((a, b) => b.Size.CompareTo(a.Size));
    n.Children = subs;
  }
  void AddBig(FileInfo f, long len) {
    lock (lk) {
      if (big.Count >= BigMax && len <= bigMin) return;
      DateTime m; try { m = f.LastWriteTime; } catch { m = DateTime.MinValue; }
      big.Add(new BigFile { FullPath = f.FullName, Size = len, Modified = m });
      if (big.Count > BigMax * 2) Trim();
    }
  }
  void Trim() { big.Sort((a, b) => b.Size.CompareTo(a.Size)); big.RemoveRange(BigMax, big.Count - BigMax); Interlocked.Exchange(ref bigMin, big[big.Count - 1].Size); }
  public List<BigFile> Largest() { lock (lk) { if (big.Count > BigMax) Trim(); var l = new List<BigFile>(big); l.Sort((a, b) => b.Size.CompareTo(a.Size)); return l; } }
}
public class DiskRow {
  public string Icon { get; set; } public string Name { get; set; } public string FullPath { get; set; } public long Size { get; set; } public string SizeText { get; set; }
  public double Percent { get; set; } public string PercentText { get; set; } public string Items { get; set; } public string Modified { get; set; } public bool IsDir { get; set; } public object Node { get; set; }
}
'@

$w = New-TkWindow @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Toolkit - Disk Space Analyzer" Height="760" Width="1150" MinHeight="520" MinWidth="860" WindowStartupLocation="CenterScreen"
        Background="#1B1B1F" Foreground="#EEE" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources><!--THEME--></Window.Resources>
  <DockPanel Margin="16">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,10">
      <TextBlock Text="Disk Space Analyzer" FontSize="24" FontWeight="SemiBold"/>
      <TextBlock Foreground="#AAA" Text="Pick a drive to see what is using the space, biggest first. Double-click a folder (or click a box on the Map) to look inside it."/>
    </StackPanel>
    <WrapPanel x:Name="Drives" DockPanel.Dock="Top" Margin="0,0,0,10"/>
    <Border DockPanel.Dock="Bottom" Background="#232328" CornerRadius="4" Padding="10,6" Margin="0,10,0,0">
      <DockPanel>
        <Button x:Name="BtnCancel" DockPanel.Dock="Right" Content="Stop" Style="{StaticResource Ghost}" Padding="10,2" Visibility="Collapsed" Margin="8,0,0,0"/>
        <ProgressBar x:Name="Busy" DockPanel.Dock="Right" Width="160" Height="6" IsIndeterminate="True" Visibility="Hidden"/>
        <TextBlock x:Name="StatusText" Foreground="#CCC" Text="Choose a drive above, or scan a single folder." TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </Border>
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
      <Button x:Name="BtnUp" Content="Up" Style="{StaticResource Ghost}" IsEnabled="False"/>
      <Button x:Name="BtnFolder" DockPanel.Dock="Right" Content="Scan a folder..." Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
      <Button x:Name="BtnDelete" DockPanel.Dock="Right" Content="Delete (Recycle Bin)" IsEnabled="False" Margin="8,0,0,0"/>
      <Button x:Name="BtnExplorer" DockPanel.Dock="Right" Content="Show in Explorer" Style="{StaticResource Ghost}" IsEnabled="False" Margin="8,0,0,0"/>
      <TextBlock x:Name="PathText" VerticalAlignment="Center" FontSize="14" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
    </DockPanel>
    <TabControl x:Name="Tabs" Background="#1B1B1F" BorderThickness="0" Padding="0,8,0,0">
      <TabItem Header="Folder contents">
        <DataGrid x:Name="GridItems">
          <DataGrid.Columns>
            <DataGridTextColumn Header="" Binding="{Binding Icon}" Width="30" IsReadOnly="True" FontFamily="Segoe MDL2 Assets"/>
            <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="2*" IsReadOnly="True"/>
            <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
            <DataGridTemplateColumn Header="Share" Width="1.2*" SortMemberPath="Size"><DataGridTemplateColumn.CellTemplate><DataTemplate>
              <Grid Margin="2,6"><ProgressBar Value="{Binding Percent, Mode=OneWay}" Maximum="100" Height="12"/>
                <TextBlock Text="{Binding PercentText}" FontSize="10" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="White"/></Grid>
            </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
            <DataGridTextColumn Header="Contains" Binding="{Binding Items}" Width="150" IsReadOnly="True"/>
            <DataGridTextColumn Header="Modified" Binding="{Binding Modified}" Width="130" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
      </TabItem>
      <TabItem Header="Map">
        <Border x:Name="MapHost" Background="#151518" ClipToBounds="True">
          <Canvas x:Name="Map"/>
        </Border>
      </TabItem>
      <TabItem Header="Largest files">
        <DataGrid x:Name="GridBig">
          <DataGrid.Columns>
            <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
            <DataGridTextColumn Header="File" Binding="{Binding Name}" Width="330" IsReadOnly="True"/>
            <DataGridTextColumn Header="Folder" Binding="{Binding Items}" Width="520" IsReadOnly="True"/>
            <DataGridTextColumn Header="Modified" Binding="{Binding Modified}" Width="130" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
      </TabItem>
      <TabItem Header="Old &amp; large">
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,8">
            <TextBlock Text="Files of 50 MB or more not changed in" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <ComboBox x:Name="OldAge" Width="120" SelectedIndex="1">
              <ComboBoxItem Content="6 months"/><ComboBoxItem Content="1 year"/><ComboBoxItem Content="2 years"/><ComboBoxItem Content="3 years"/>
            </ComboBox>
            <TextBlock x:Name="OldSummary" VerticalAlignment="Center" Margin="12,0,0,0" Foreground="#BBB"/>
          </StackPanel>
          <DataGrid x:Name="GridOld">
            <DataGrid.Columns>
              <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
              <DataGridTextColumn Header="File" Binding="{Binding Name}" Width="330" IsReadOnly="True"/>
              <DataGridTextColumn Header="Folder" Binding="{Binding Items}" Width="470" IsReadOnly="True"/>
              <DataGridTextColumn Header="Last changed" Binding="{Binding Modified}" Width="130" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>
      <TabItem Header="By file type">
        <DataGrid x:Name="GridTypes">
          <DataGrid.Columns>
            <DataGridTextColumn Header="Kind" Binding="{Binding Icon}" Width="130" IsReadOnly="True"/>
            <DataGridTextColumn Header="Extension" Binding="{Binding Name}" Width="140" IsReadOnly="True"/>
            <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
            <DataGridTemplateColumn Header="Share" Width="300" SortMemberPath="Size"><DataGridTemplateColumn.CellTemplate><DataTemplate>
              <Grid Margin="2,6"><ProgressBar Value="{Binding Percent, Mode=OneWay}" Maximum="100" Height="12"/>
                <TextBlock Text="{Binding PercentText}" FontSize="10" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="White"/></Grid>
            </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
            <DataGridTextColumn Header="Files" Binding="{Binding Items}" Width="120" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
      </TabItem>
    </TabControl>
  </DockPanel>
</Window>
'@
$Window = $w.Window; $ui = $w.UI
$Items = New-Object System.Collections.ObjectModel.ObservableCollection[DiskRow]
$Big = New-Object System.Collections.ObjectModel.ObservableCollection[DiskRow]
$Old = New-Object System.Collections.ObjectModel.ObservableCollection[DiskRow]; $Types = New-Object System.Collections.ObjectModel.ObservableCollection[DiskRow]
$ui.GridItems.ItemsSource = $Items; $ui.GridBig.ItemsSource = $Big; $ui.GridOld.ItemsSource = $Old; $ui.GridTypes.ItemsSource = $Types
$script:Root = $null; $script:Node = $null; $script:Scanner = $null; $script:Task = $null

# ---------- drive cards ----------
function Show-Drives {
  $ui.Drives.Children.Clear()
  foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -in 'Fixed', 'Removable' }) {
    $used = $d.TotalSize - $d.TotalFreeSpace; $pct = if ($d.TotalSize) { 100 * $used / $d.TotalSize } else { 0 }
    $label = if ($d.VolumeLabel) { $d.VolumeLabel } else { 'Local Disk' }
    $sp = New-Object Windows.Controls.StackPanel; $sp.Width = 210
    $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = "$label ($($d.Name.TrimEnd('\')))"; $t1.FontWeight = 'SemiBold'; $t1.FontSize = 14; [void]$sp.Children.Add($t1)
    $pb = New-Object Windows.Controls.ProgressBar; $pb.Value = $pct; $pb.Height = 8; $pb.Margin = '0,6,0,6'
    if ($pct -ge 90) { $pb.Foreground = [Windows.Media.Brushes]::OrangeRed }
    [void]$sp.Children.Add($pb)
    $t2 = New-Object Windows.Controls.TextBlock; $t2.Text = "$(Format-TkSize $d.TotalFreeSpace) free of $(Format-TkSize $d.TotalSize)"; $t2.Foreground = '#BBB'; [void]$sp.Children.Add($t2)
    $b = New-Object Windows.Controls.Button; $b.Content = $sp; $b.Style = $Window.FindResource('Ghost'); $b.Padding = '14,10'; $b.Margin = '0,0,10,0'
    $b.HorizontalContentAlignment = 'Left'; $b.Tag = $d.RootDirectory.FullName; $b.ToolTip = "Scan $($d.Name)"
    $b.Add_Click({ param($s) Start-DiskScan $s.Tag })
    [void]$ui.Drives.Children.Add($b)
  }
}

# ---------- scanning ----------
function Start-DiskScan([string]$path) {
  if ($script:Task -and -not $script:Task.IsCompleted) { return }
  $Items.Clear(); $Big.Clear(); $Old.Clear(); $Types.Clear(); $ui.Map.Children.Clear(); $ui.PathText.Text = $path
  $script:Scanner = New-Object DiskScanner
  $script:Task = $script:Scanner.ScanAsync($path)
  $script:ScanStart = Get-Date
  $ui.Busy.Visibility = 'Visible'; $ui.BtnCancel.Visibility = 'Visible'
  foreach ($c in $ui.Drives.Children) { $c.IsEnabled = $false }; $ui.BtnFolder.IsEnabled = $false
}

$timer = New-Object Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({
  if (-not $script:Task) { return }
  if (-not $script:Task.IsCompleted) { $ui.StatusText.Text = 'Scanning... {0:N0} files  -  {1}' -f $script:Scanner.FilesScanned, $script:Scanner.Current; return }
  $t = $script:Task; $script:Task = $null
  $ui.Busy.Visibility = 'Hidden'; $ui.BtnCancel.Visibility = 'Collapsed'
  foreach ($c in $ui.Drives.Children) { $c.IsEnabled = $true }; $ui.BtnFolder.IsEnabled = $true
  if ($t.IsFaulted) { $ui.StatusText.Text = "Scan failed: $($t.Exception.InnerException.Message)"; return }
  $script:Root = $t.Result
  $secs = ((Get-Date) - $script:ScanStart).TotalSeconds
  $ui.StatusText.Text = '{0}: {1} in {2:N0} files and {3:N0} folders (scanned in {4:N0}s){5}{6}' -f $script:Root.FullPath, (Format-TkSize $script:Root.Size), $script:Root.Files, $script:Root.Folders, $secs,
    $(if ($script:Scanner.Errors) { " - $($script:Scanner.Errors) protected folders skipped" } else { '' }), $(if ($script:Scanner.Cancel) { ' - STOPPED EARLY, totals incomplete' } else { '' })
  foreach ($f in $script:Scanner.Largest()) {
    $Big.Add((New-Object DiskRow -Property @{ Name = [IO.Path]::GetFileName($f.FullPath); FullPath = $f.FullPath; Size = $f.Size; SizeText = (Format-TkSize $f.Size)
      Items = [IO.Path]::GetDirectoryName($f.FullPath); Modified = $f.Modified.ToString('yyyy-MM-dd HH:mm'); IsDir = $false }))
  }
  Show-Types; Show-Old
  Show-Node $script:Root
  Show-Drives
})
$timer.Start()
$ui.BtnCancel.Add_Click({ if ($script:Scanner) { $script:Scanner.Cancel = $true } })

# ---------- browsing ----------
function Show-Node($node) {
  $script:Node = $node; $Items.Clear()
  $ui.PathText.Text = "$($node.FullPath)   -   $(Format-TkSize $node.Size)"
  $ui.BtnUp.IsEnabled = [bool]$node.Parent
  $total = [math]::Max([long]1, [long]$node.Size)
  $rows = New-Object System.Collections.Generic.List[object]
  foreach ($c in $node.Children) {
    $rows.Add((New-Object DiskRow -Property @{ Icon = [string][char]0xED25; Name = $c.Name; FullPath = $c.FullPath; Size = $c.Size; SizeText = (Format-TkSize $c.Size)
      Percent = 100 * $c.Size / $total; PercentText = ('{0:N1}%' -f (100 * $c.Size / $total)); Items = $(if ($c.Denied -and $c.Files -eq 0) { 'access denied' } else { '{0:N0} files' -f $c.Files }); IsDir = $true; Node = $c }))
  }
  try {
    foreach ($f in ([IO.DirectoryInfo]$node.FullPath).EnumerateFiles()) {
      $rows.Add((New-Object DiskRow -Property @{ Icon = [string][char]0xE8A5; Name = $f.Name; FullPath = $f.FullName; Size = $f.Length; SizeText = (Format-TkSize $f.Length)
        Percent = 100 * $f.Length / $total; PercentText = ('{0:N1}%' -f (100 * $f.Length / $total)); Items = ''; Modified = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'); IsDir = $false }))
    }
  } catch { }
  foreach ($r in ($rows | Sort-Object Size -Descending | Select-Object -First 2000)) { $Items.Add($r) }
  if ($ui.Tabs.SelectedIndex -ne 1) { $ui.Tabs.SelectedIndex = 0 }
  Draw-Map
}

# ---------- treemap ----------
$MapColors = '#8E1B2A', '#2B5C8A', '#3E7D4E', '#8A6A1F', '#5E3E8A', '#1F7A7A', '#8A3E6A', '#55606E'
function Draw-Map {
  $c = $ui.Map; $c.Children.Clear()
  $wd = $ui.MapHost.ActualWidth; $ht = $ui.MapHost.ActualHeight
  if (-not $script:Node -or $wd -lt 50 -or $ht -lt 50) { return }
  $list = @($Items | Where-Object { $_.Size -gt 0 } | Select-Object -First 80)
  if (-not $list) { return }
  $rects = [TreeMap]::Layout([double[]]@($list | ForEach-Object { $_.Size }), 0, 0, $wd, $ht)
  foreach ($r in $rects) {
    $it = $list[$r.Index]
    $b = New-Object Windows.Controls.Border
    $b.Width = [math]::Max(0, $r.W - 2); $b.Height = [math]::Max(0, $r.H - 2)
    $col = if ($it.IsDir) { $MapColors[$r.Index % $MapColors.Count] } else { '#3A3A42' }
    $b.Background = $col; $b.BorderBrush = '#151518'; $b.BorderThickness = 1; $b.CornerRadius = 3
    $b.ToolTip = "$($it.Name)`n$($it.SizeText) ($($it.PercentText))$(if ($it.IsDir) { "`nClick to open" })"
    if ($r.W -gt 70 -and $r.H -gt 34) {
      $tb = New-Object Windows.Controls.TextBlock; $tb.Text = "$($it.Name)`n$($it.SizeText)"; $tb.Margin = '6,4,4,4'; $tb.Foreground = 'White'; $tb.TextTrimming = 'CharacterEllipsis'; $tb.FontSize = $(if ($r.W -gt 180 -and $r.H -gt 80) { 14 } else { 11 })
      $b.Child = $tb
    }
    $b.Tag = $it; $b.Cursor = $(if ($it.IsDir) { 'Hand' } else { 'Arrow' })
    $b.Add_MouseLeftButtonUp({ param($s) $it = $s.Tag; if ($it.IsDir) { Show-Node $it.Node } })
    [Windows.Controls.Canvas]::SetLeft($b, $r.X + 1); [Windows.Controls.Canvas]::SetTop($b, $r.Y + 1)
    [void]$c.Children.Add($b)
  }
}
$ui.MapHost.Add_SizeChanged({ Draw-Map })

# ---------- by file type / old & large ----------
$ExtraKinds = @{ 'App & system files' = '.dll .sys .ocx .drv .mui .cat .manifest .msp .node .so .pdb .lib'; 'Game data' = '.vpk .pak .ucas .utoc .bsa .ba2 .wad .rpf .assets .bundle .dem .vtf .vmt .bik .wem .bnk'
  'Disk images & VMs' = '.vhd .vhdx .vmdk .qcow2 .wim .esd .vdi'; 'Databases & caches' = '.db .sqlite .ldb .edb .dat .bin .cache .idx .blob .pack'; 'Temporary' = '.tmp .temp .bak .old .dmp .etl' }
$ExtraKindMap = @{}; foreach ($k in $ExtraKinds.Keys) { foreach ($e in $ExtraKinds[$k] -split ' ') { $ExtraKindMap[$e] = $k } }
function Get-KindName([string]$ext) { $c = Get-TkCategory $ext; if ($c -ne 'Other') { return $c }; $k = $ExtraKindMap[$ext.ToLowerInvariant()]; if ($k) { $k } elseif ($ext -eq '(none)') { 'No extension' } else { 'Other' } }
function Show-Types {
  $Types.Clear(); $total = [math]::Max([long]1, [long]$script:Root.Size)
  foreach ($kv in @($script:Scanner.Ext.GetEnumerator() | Sort-Object { $_.Value.Size } -Descending | Select-Object -First 300)) {
    $sz = $kv.Value.Size; $pct = 100 * $sz / $total
    $Types.Add((New-Object DiskRow -Property @{ Icon = (Get-KindName $kv.Key); Name = $kv.Key.ToLowerInvariant(); Size = $sz; SizeText = (Format-TkSize $sz); Percent = $pct; PercentText = ('{0:N1}%' -f $pct); Items = ('{0:N0}' -f $kv.Value.Count) }))
  }
}
function Show-Old {
  $Old.Clear(); if (-not $script:Scanner) { return }
  $months = @(6, 12, 24, 36)[[math]::Max(0, $ui.OldAge.SelectedIndex)]
  $cut = (Get-Date).AddMonths(-$months)
  $list = @($script:Scanner.OldLarge | Where-Object { $_.Modified -lt $cut -and (Test-Path -LiteralPath $_.FullPath) } | Sort-Object Size -Descending | Select-Object -First 1500)
  foreach ($f in $list) { $Old.Add((New-Object DiskRow -Property @{ Name = [IO.Path]::GetFileName($f.FullPath); FullPath = $f.FullPath; Size = $f.Size; SizeText = (Format-TkSize $f.Size); Items = [IO.Path]::GetDirectoryName($f.FullPath); Modified = $f.Modified.ToString('yyyy-MM-dd'); IsDir = $false })) }
  $ui.OldSummary.Text = "$($list.Count) file(s), $(Format-TkSize (($list | Measure-Object Size -Sum).Sum)) in total"
}
$ui.OldAge.Add_SelectionChanged({ if ($script:Root) { Show-Old } })

$ui.GridItems.Add_MouseDoubleClick({ $r = $ui.GridItems.SelectedItem; if ($r -and $r.IsDir) { Show-Node $r.Node } elseif ($r) { Start-Process explorer.exe "/select,`"$($r.FullPath)`"" } })
$ui.GridBig.Add_MouseDoubleClick({ $r = $ui.GridBig.SelectedItem; if ($r) { Start-Process explorer.exe "/select,`"$($r.FullPath)`"" } })
$ui.GridOld.Add_MouseDoubleClick({ $r = $ui.GridOld.SelectedItem; if ($r) { Start-Process explorer.exe "/select,`"$($r.FullPath)`"" } })
$ui.BtnUp.Add_Click({ if ($script:Node -and $script:Node.Parent) { Show-Node $script:Node.Parent } })
function Get-SelectedRow { switch ($ui.Tabs.SelectedIndex) { 0 { $ui.GridItems.SelectedItem } 2 { $ui.GridBig.SelectedItem } 3 { $ui.GridOld.SelectedItem } default { $null } } }
$sel = { $r = Get-SelectedRow; $ui.BtnExplorer.IsEnabled = [bool]$r; $ui.BtnDelete.IsEnabled = [bool]$r }
$ui.GridItems.Add_SelectionChanged($sel); $ui.GridBig.Add_SelectionChanged($sel); $ui.GridOld.Add_SelectionChanged($sel); $ui.Tabs.Add_SelectionChanged($sel)
$ui.BtnExplorer.Add_Click({ $r = Get-SelectedRow; if ($r) { Start-Process explorer.exe "/select,`"$($r.FullPath)`"" } })
$ui.BtnFolder.Add_Click({
  $d = New-Object System.Windows.Forms.FolderBrowserDialog; $d.Description = 'Choose a folder to analyse'
  if ($d.ShowDialog() -eq 'OK') { Start-DiskScan $d.SelectedPath }
})

# ---------- delete (to Recycle Bin, never system locations) ----------
function Test-Protected([string]$p) {
  $p = $p.TrimEnd('\'); $prof = [Environment]::GetFolderPath('UserProfile').TrimEnd('\')
  if ($p -match '^[A-Za-z]:$') { return $true }
  if ($p -match '^[A-Za-z]:\\(Windows|Program Files|Program Files \(x86\)|ProgramData|Recovery|Boot|System Volume Information|\$Recycle\.Bin|Users)$') { return $true }
  if ($p -match '^[A-Za-z]:\\Windows\\') { return $true }
  if ($p -match '^[A-Za-z]:\\(pagefile|hiberfil|swapfile)\.sys$') { return $true }
  if ($p -in $prof, "$prof\AppData", "$prof\AppData\Local", "$prof\AppData\Roaming", "$prof\Desktop", "$prof\Documents", "$prof\Downloads") { return $true }
  $false
}
$ui.BtnDelete.Add_Click({
  $r = Get-SelectedRow; if (-not $r) { return }
  if (Test-Protected $r.FullPath) { Show-TkMessage $Window "$($r.FullPath)`n`nis a system or main user folder and is protected from deletion here." 'Protected' 'OK' 'Warning' | Out-Null; return }
  $what = if ($r.IsDir) { 'folder and everything in it' } else { 'file' }
  if ((Show-TkMessage $Window "Move this $what to the Recycle Bin?`n`n$($r.FullPath)`n$($r.SizeText)" 'Delete' 'OKCancel' 'Warning') -ne 'OK') { return }
  try {
    if ($r.IsDir) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($r.FullPath, 'OnlyErrorDialogs', 'SendToRecycleBin') }
    else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($r.FullPath, 'OnlyErrorDialogs', 'SendToRecycleBin') }
  } catch { Show-TkMessage $Window "Could not delete: $($_.Exception.Message)" 'Delete failed' 'OK' 'Error' | Out-Null; return }
  # take the size off the tree so the numbers stay right
  $n = if ($r.IsDir) { $r.Node.Parent } else { $script:Node }
  if ($r.IsDir) { [void]$r.Node.Parent.Children.Remove($r.Node) }
  if (-not $r.IsDir -and $ui.Tabs.SelectedIndex -ne 0) {
    $n = $null; $p = $script:Root; $dirPath = [IO.Path]::GetDirectoryName($r.FullPath)
    while ($p) { if ($p.FullPath -eq $dirPath) { $n = $p; break }; $p = $p.Children | Where-Object { $dirPath.StartsWith($_.FullPath.TrimEnd('\') + '\') -or $dirPath -eq $_.FullPath } | Select-Object -First 1 }
  }
  while ($n) { $n.Size -= $r.Size; $n = $n.Parent }
  foreach ($coll in $Big, $Old) { foreach ($b in @($coll | Where-Object { $_.FullPath -eq $r.FullPath -or $_.FullPath.StartsWith($r.FullPath.TrimEnd('\') + '\') })) { [void]$coll.Remove($b) } }
  Write-TkHistory 'Disk Analyzer' 'Moved to Recycle Bin' "$($r.FullPath) ($($r.SizeText))" $null
  $ui.StatusText.Text = "Moved to Recycle Bin: $($r.FullPath) ($($r.SizeText)). Empty the Recycle Bin to actually free the space."
  $tab = $ui.Tabs.SelectedIndex; Show-Node $script:Node; $ui.Tabs.SelectedIndex = $tab; Show-Drives
})

Show-Drives
if ($env:TK_SELFTEST) {
  $Window.Add_ContentRendered({ Start-DiskScan $env:TK_SCAN })
  $st = New-Object Windows.Threading.DispatcherTimer; $st.Interval = [TimeSpan]::FromSeconds(1); $script:stDone = 0
  $st.Add_Tick({
    if ($script:Task -or -not $script:Root) { return }
    $ui.Tabs.SelectedIndex = $script:stDone; $Window.UpdateLayout(); if ($script:stDone -eq 1) { Draw-Map }
    Save-TkShot $Window (Join-Path $env:TK_SELFTEST "disk$($script:stDone).png"); $script:stDone++
    if ($script:stDone -gt 4) { $Window.Close() }
  }); $st.Start()
}
$Window.Add_Closing({ $timer.Stop(); if ($script:Scanner) { $script:Scanner.Cancel = $true } })
[void]$Window.ShowDialog()



