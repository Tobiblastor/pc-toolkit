# PC Toolkit - Duplicate Finder: identical files (by content) or similar-looking photos, across any drives/folders.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.IO; using System.Linq; using System.Collections.Generic; using System.Collections.Concurrent; using System.Threading; using System.Threading.Tasks; using System.Security.Cryptography; using System.Drawing;
public class DupFile { public string Path; public long Size; public DateTime Modified; public ulong PHash; public int Group; }
public class DupFinder {
  public long Scanned; public long Hashed; public volatile string Status = ""; public volatile bool Cancel;
  public string[] SkipNames = new string[0]; public bool SkipAppData = true;
  public Task<List<DupFile>> ExactAsync(string[] roots, long minSize) { return Task.Run(() => FindExact(roots, minSize)); }
  public Task<List<DupFile>> SimilarAsync(string[] roots, long minSize, int maxDistance) { return Task.Run(() => FindSimilar(roots, minSize, maxDistance)); }
  static readonly string[] ImgExt = { ".jpg", ".jpeg", ".png", ".bmp", ".gif", ".tif", ".tiff", ".webp" };
  List<DupFile> Collect(string[] roots, long minSize, bool imagesOnly) {
    var all = new List<DupFile>(); var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    var stack = new Stack<string>(roots);
    while (stack.Count > 0 && !Cancel) {
      var dir = stack.Pop(); if (!seen.Add(dir)) continue; Status = dir;
      DirectoryInfo di = new DirectoryInfo(dir);
      try {
        foreach (var f in di.EnumerateFiles()) {
          try {
            if (f.Length < minSize) continue;
            if (imagesOnly && Array.IndexOf(ImgExt, f.Extension.ToLowerInvariant()) < 0) continue;
            if ((f.Attributes & (FileAttributes.System)) != 0) continue;
            all.Add(new DupFile { Path = f.FullName, Size = f.Length, Modified = f.LastWriteTime }); Scanned++;
          } catch { }
        }
        foreach (var d in di.EnumerateDirectories()) {
          if ((d.Attributes & FileAttributes.ReparsePoint) != 0) continue;
          string n = d.Name;
          if (SkipNames.Any(s => string.Equals(s, n, StringComparison.OrdinalIgnoreCase))) continue;
          if (SkipAppData && string.Equals(n, "AppData", StringComparison.OrdinalIgnoreCase)) continue;
          stack.Push(d.FullName);
        }
      } catch { }
    }
    return all;
  }
  static string HashFile(string path, long limit) {
    using (var md5 = MD5.Create()) using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 1 << 20)) {
      if (limit <= 0) return BitConverter.ToString(md5.ComputeHash(fs));
      var buf = new byte[limit]; int read = 0, n; while (read < limit && (n = fs.Read(buf, read, (int)(limit - read))) > 0) read += n;
      return BitConverter.ToString(md5.ComputeHash(buf, 0, read));
    }
  }
  public List<DupFile> FindExact(string[] roots, long minSize) {
    Status = "Listing files..."; var all = Collect(roots, minSize, false);
    var bySize = all.GroupBy(f => f.Size).Where(g => g.Count() > 1).ToList();
    var result = new List<DupFile>(); int group = 0; object lk = new object();
    Status = "Comparing " + bySize.Sum(g => g.Count()) + " files with matching sizes...";
    Parallel.ForEach(bySize, new ParallelOptions { MaxDegreeOfParallelism = 4 }, g => {
      if (Cancel) return;
      var part = new Dictionary<string, List<DupFile>>();
      foreach (var f in g) { try { var h = HashFile(f.Path, 65536); if (!part.ContainsKey(h)) part[h] = new List<DupFile>(); part[h].Add(f); } catch { } Interlocked.Increment(ref Hashed); }
      foreach (var p in part.Values.Where(v => v.Count > 1)) {
        var full = new Dictionary<string, List<DupFile>>();
        foreach (var f in p) { try { var h = g.Key <= 65536 ? "same" : HashFile(f.Path, 0); if (!full.ContainsKey(h)) full[h] = new List<DupFile>(); full[h].Add(f); } catch { } }
        foreach (var v in full.Values.Where(v => v.Count > 1)) lock (lk) { group++; foreach (var f in v) { f.Group = group; result.Add(f); } }
      }
    });
    return result;
  }
  static ulong DHash(string path) {
    using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
    using (var img = Image.FromStream(fs, false, false))
    using (var thumb = img.GetThumbnailImage(9, 8, null, IntPtr.Zero))
    using (var bmp = new Bitmap(thumb)) {
      ulong h = 0; int bit = 0;
      for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) {
        Color a = bmp.GetPixel(x, y), b = bmp.GetPixel(x + 1, y);
        int la = a.R * 30 + a.G * 59 + a.B * 11, lb = b.R * 30 + b.G * 59 + b.B * 11;
        if (la > lb) h |= 1UL << bit; bit++;
      }
      return h;
    }
  }
  static int Bits(ulong v) { int c = 0; while (v != 0) { v &= v - 1; c++; } return c; }
  public List<DupFile> FindSimilar(string[] roots, long minSize, int maxDistance) {
    Status = "Listing photos..."; var all = Collect(roots, minSize, true);
    var ok = new ConcurrentBag<DupFile>();
    Status = "Fingerprinting " + all.Count + " photos...";
    Parallel.ForEach(all, new ParallelOptions { MaxDegreeOfParallelism = 4 }, f => { if (Cancel) return; try { f.PHash = DHash(f.Path); if (f.PHash != 0) ok.Add(f); } catch { } Interlocked.Increment(ref Hashed); });
    var list = ok.ToList(); int n = list.Count; var parent = Enumerable.Range(0, n).ToArray();
    Func<int, int> find = null; find = i => parent[i] == i ? i : (parent[i] = find(parent[i]));
    Status = "Comparing photos...";
    for (int i = 0; i < n && !Cancel; i++) for (int j = i + 1; j < n; j++) if (Bits(list[i].PHash ^ list[j].PHash) <= maxDistance) { int a = find(i), b = find(j); if (a != b) parent[a] = b; }
    var groups = Enumerable.Range(0, n).GroupBy(i => find(i)).Where(g => g.Count() > 1).ToList();
    var result = new List<DupFile>(); int gi = 0;
    foreach (var g in groups) { gi++; foreach (var i in g) { list[i].Group = gi; result.Add(list[i]); } }
    return result;
  }
}
'@

$w = New-TkToolWindow 'Duplicate Finder' 'Finds copies of the same file across your drives, or photos that look the same (bursts, re-saves, edits). Removed files go to the Recycle Bin.' @'
    <Border DockPanel.Dock="Top" Style="{StaticResource Card}" Margin="0,0,0,10">
      <StackPanel>
        <DockPanel>
          <TextBlock Text="Look in:" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <Button x:Name="BtnAdd" DockPanel.Dock="Right" Content="Add folder..." Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
          <WrapPanel x:Name="Drives" VerticalAlignment="Center"/>
        </DockPanel>
        <TextBlock x:Name="Folders" Foreground="#BBB" Margin="0,6,0,0" TextWrapping="Wrap"/>
        <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
          <RadioButton x:Name="ModeExact" Content="Identical files" IsChecked="True" GroupName="m"/>
          <RadioButton x:Name="ModeSimilar" Content="Similar-looking photos" GroupName="m"/>
          <TextBlock Text="Ignore files smaller than" VerticalAlignment="Center" Margin="8,0,6,0"/>
          <TextBox x:Name="MinSize" Width="50" Text="1"/><TextBlock Text="MB" VerticalAlignment="Center" Margin="6,0,16,0"/>
          <CheckBox x:Name="SkipGames" Content="Skip game, program and AppData folders" IsChecked="True"/>
          <Button x:Name="BtnScan" Content="Find duplicates"/>
          <Button x:Name="BtnCancel" Content="Stop" Style="{StaticResource Ghost}" IsEnabled="False"/>
        </StackPanel>
      </StackPanel>
    </Border>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Button x:Name="BtnDelete" Content="Move ticked to Recycle Bin" IsEnabled="False"/>
      <TextBlock Text="Auto-tick:" VerticalAlignment="Center" Margin="8,0,6,0"/>
      <Button x:Name="KeepOldest" Content="Keep oldest" Style="{StaticResource Ghost}" Padding="10,5"/>
      <Button x:Name="KeepNewest" Content="Keep newest" Style="{StaticResource Ghost}" Padding="10,5"/>
      <Button x:Name="KeepShort" Content="Keep shortest path" Style="{StaticResource Ghost}" Padding="10,5"/>
      <Button x:Name="KeepLargest" Content="Keep best quality (largest)" Style="{StaticResource Ghost}" Padding="10,5"/>
      <TextBlock x:Name="Summary" VerticalAlignment="Center" FontWeight="SemiBold" Margin="8,0,0,0"/>
    </DockPanel>
    <DataGrid x:Name="Grid" RowHeight="34">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
          <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
        </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
        <DataGridTemplateColumn Header="" Width="44"><DataGridTemplateColumn.CellTemplate><DataTemplate>
          <Image Source="{Binding Image}" Width="40" Height="30" Stretch="UniformToFill"/>
        </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
        <DataGridTextColumn Header="Group" Binding="{Binding Group}" Width="150" IsReadOnly="True"/>
        <DataGridTextColumn Header="File" Binding="{Binding Path}" Width="*" IsReadOnly="True"/>
        <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="90" IsReadOnly="True"/>
        <DataGridTextColumn Header="Modified" Binding="{Binding Date}" Width="130" IsReadOnly="True"/>
      </DataGrid.Columns>
    </DataGrid>
'@ 1150 760
$Window = $w.Window; $ui = $w.UI
$Rows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]
$ui.Grid.ItemsSource = $Rows
$script:Extra = New-Object System.Collections.Generic.List[string]
$script:Finder = $null; $script:Task = $null

foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -in 'Fixed', 'Removable' }) {
  $cb = New-Object Windows.Controls.CheckBox; $cb.Content = "$($d.Name.TrimEnd('\')) $(if ($d.VolumeLabel) { $d.VolumeLabel } else { 'Local Disk' })"; $cb.Tag = $d.RootDirectory.FullName
  $cb.IsChecked = $false; [void]$ui.Drives.Children.Add($cb)
}
function Get-Roots { @($ui.Drives.Children | Where-Object IsChecked | ForEach-Object Tag) + @($script:Extra) }
function Show-Folders { $ui.Folders.Text = if ($script:Extra.Count) { 'Folders: ' + ($script:Extra -join '   |   ') } else { 'Tip: tick drives above, or add specific folders (for example your Pictures or phone backup folder).' } }
$ui.BtnAdd.Add_Click({ $d = New-Object System.Windows.Forms.FolderBrowserDialog; if ($d.ShowDialog() -eq 'OK') { $script:Extra.Add($d.SelectedPath); Show-Folders } })

function Update-Summary {
  $sel = @($Rows | Where-Object Selected)
  $ui.Summary.Text = "  {0} file(s) ticked - {1} would be freed" -f $sel.Count, (Format-TkSize (($sel | Measure-Object Size -Sum).Sum))
  $ui.BtnDelete.IsEnabled = $sel.Count -gt 0
}

$timer = New-Object Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
  if (-not $script:Task) { return }
  if (-not $script:Task.IsCompleted) { $ui.StatusText.Text = '{0}  ({1:N0} files found, {2:N0} checked)' -f $script:Finder.Status, $script:Finder.Scanned, $script:Finder.Hashed; return }
  $t = $script:Task; $script:Task = $null
  $ui.Busy.Visibility = 'Hidden'; $ui.BtnScan.IsEnabled = $true; $ui.BtnCancel.IsEnabled = $false
  if ($t.IsFaulted) { $ui.StatusText.Text = "Search failed: $($t.Exception.InnerException.Message)"; return }
  Show-Results $t.Result
})
$timer.Start()

function Show-Results($files) {
  $Rows.Clear()
  $similar = [bool]$ui.ModeSimilar.IsChecked
  $groups = $files | Group-Object Group | Sort-Object { ($_.Group | Measure-Object Size -Sum).Sum } -Descending
  $gi = 0
  foreach ($g in $groups) {
    $gi++; $label = '#{0} - {1} files' -f $gi, $g.Count
    foreach ($f in ($g.Group | Sort-Object Modified)) {
      $img = $null
      if ($similar -or $f.Path -match '\.(jpe?g|png|bmp|gif|webp)$') {
        try { $img = New-Object Windows.Media.Imaging.BitmapImage; $img.BeginInit(); $img.UriSource = [uri]$f.Path; $img.DecodePixelWidth = 64; $img.CacheOption = 'OnLoad'; $img.CreateOptions = 'IgnoreColorProfile'; $img.EndInit(); $img.Freeze() } catch { $img = $null }
      }
      $row = New-Object TkRow -Property @{ Group = $label; Path = $f.Path; Size = $f.Size; SizeText = (Format-TkSize $f.Size); Date = $f.Modified.ToString('yyyy-MM-dd HH:mm'); Image = $img; Tag = $gi }
      $row.Add_PropertyChanged({ Update-Summary }); $Rows.Add($row)
    }
  }
  Set-AutoTick $(if ($similar) { 'largest' } else { 'oldest' })
  $waste = ($groups | ForEach-Object { ($_.Group | Measure-Object Size -Sum).Sum - ($_.Group | Measure-Object Size -Maximum).Maximum } | Measure-Object -Sum).Sum
  $ui.StatusText.Text = if ($groups) { "$(@($groups).Count) group(s) of duplicates. Extra copies use $(Format-TkSize $waste). One file in every group is always kept." } else { 'No duplicates found.' }
  Update-Summary
}

function Set-AutoTick([string]$keep) {
  foreach ($g in $Rows | Group-Object Tag) {
    $k = switch ($keep) { 'oldest' { $g.Group | Sort-Object Date | Select-Object -First 1 } 'newest' { $g.Group | Sort-Object Date -Descending | Select-Object -First 1 } 'short' { $g.Group | Sort-Object { $_.Path.Length }, Path | Select-Object -First 1 } 'largest' { $g.Group | Sort-Object Size -Descending | Select-Object -First 1 } }
    foreach ($r in $g.Group) { $r.Selected = -not [object]::ReferenceEquals($r, $k) }
  }
  Update-Summary
}
$ui.KeepOldest.Add_Click({ Set-AutoTick 'oldest' }); $ui.KeepNewest.Add_Click({ Set-AutoTick 'newest' }); $ui.KeepShort.Add_Click({ Set-AutoTick 'short' }); $ui.KeepLargest.Add_Click({ Set-AutoTick 'largest' })

$ui.BtnScan.Add_Click({
  $roots = @(Get-Roots | Where-Object { $_ })
  if (-not $roots) { Show-TkMessage $Window 'Tick at least one drive or add a folder.' | Out-Null; return }
  $mb = 1.0; [void][double]::TryParse($ui.MinSize.Text, [ref]$mb)
  $script:Finder = New-Object DupFinder
  $skip = @('$Recycle.Bin', 'System Volume Information', 'Windows', 'Recovery', 'node_modules', '.git')
  if ($ui.SkipGames.IsChecked) { $skip += 'Program Files', 'Program Files (x86)', 'ProgramData', 'steamapps', 'SteamLibrary', 'Riot Games', 'Epic Games', 'XboxGames', 'WindowsApps', 'Battle.net', 'EA Games', 'Ubisoft' } else { $script:Finder.SkipAppData = $false }
  $script:Finder.SkipNames = [string[]]$skip
  $min = [long]($mb * 1MB); $f = $script:Finder
  $script:Task = if ($ui.ModeSimilar.IsChecked) { $f.SimilarAsync([string[]]$roots, [long][math]::Min($min, 20KB), 6) } else { $f.ExactAsync([string[]]$roots, $min) }

  $ui.Busy.Visibility = 'Visible'; $ui.BtnScan.IsEnabled = $false; $ui.BtnCancel.IsEnabled = $true; $Rows.Clear()
})
$ui.BtnCancel.Add_Click({ if ($script:Finder) { $script:Finder.Cancel = $true } })

$ui.BtnDelete.Add_Click({
  $sel = @($Rows | Where-Object Selected)
  foreach ($g in $Rows | Group-Object Tag) { if (-not ($g.Group | Where-Object { -not $_.Selected })) { Show-TkMessage $Window "Group $($g.Group[0].Group) has every copy ticked. Untick at least one file to keep." 'Keep one copy' 'OK' 'Warning' | Out-Null; return } }
  if ((Show-TkMessage $Window "Move $($sel.Count) file(s) ($(Format-TkSize (($sel | Measure-Object Size -Sum).Sum))) to the Recycle Bin?" 'Remove duplicates' 'OKCancel' 'Question') -ne 'OK') { return }
  $ok = 0; $freed = 0L; $fail = @()
  foreach ($r in $sel) { try { Move-TkToRecycleBin $r.Path; $ok++; $freed += $r.Size; [void]$Rows.Remove($r) } catch { $fail += $r.Path } }
  Write-TkHistory 'Duplicate Finder' 'Removed duplicates' "$ok file(s), $(Format-TkSize $freed) moved to the Recycle Bin" $null
  foreach ($g in @($Rows | Group-Object Tag)) { if ($g.Count -lt 2) { foreach ($r in $g.Group) { [void]$Rows.Remove($r) } } }
  $ui.StatusText.Text = "$ok file(s) moved to the Recycle Bin ($(Format-TkSize $freed)).$(if ($fail) { " $($fail.Count) could not be moved." })"
  Update-Summary
})

Show-Folders
$Window.Add_Closing({ $timer.Stop(); if ($script:Finder) { $script:Finder.Cancel = $true } })
if ($env:TK_SELFTEST) {
  $Window.Add_ContentRendered({ if ($env:TK_DUPDIR) { $script:Extra.Add($env:TK_DUPDIR); Show-Folders; if ($env:TK_DUPMODE -eq 'similar') { $ui.ModeSimilar.IsChecked = $true }; $ui.MinSize.Text = '0'; $ui.BtnScan.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) } })
}
Register-TkSelfTest $Window 'dup' $null { -not $script:Task }
[void]$Window.ShowDialog()


