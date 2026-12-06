# Shared theme, background jobs, settings, history and helpers for every PC Toolkit window.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic
$script:TkRoot = $PSScriptRoot
$script:TkLogs = Join-Path $PSScriptRoot 'Logs'

Add-Type -TypeDefinition @'
using System; using System.IO; using System.ComponentModel;
public class TkRow : INotifyPropertyChanged {
  public event PropertyChangedEventHandler PropertyChanged;
  void On(string n) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(n)); }
  bool sel; public bool Selected { get { return sel; } set { if (sel != value) { sel = value; On("Selected"); } } }
  bool ena; public bool Enabled { get { return ena; } set { if (ena != value) { ena = value; On("Enabled"); } } }
  bool can = true; public bool CanSelect { get { return can; } set { can = value; On("CanSelect"); } }
  string st; public string Status { get { return st; } set { st = value; On("Status"); } }
  string v1; public string Value1 { get { return v1; } set { v1 = value; On("Value1"); } }
  string v2; public string Value2 { get { return v2; } set { v2 = value; On("Value2"); } }
  string v3; public string Value3 { get { return v3; } set { v3 = value; On("Value3"); } }
  string v4; public string Value4 { get { return v4; } set { v4 = value; On("Value4"); } }
  string v5; public string Value5 { get { return v5; } set { v5 = value; On("Value5"); } }
  public string Name { get; set; }
  public string Kind { get; set; }
  public string Detail { get; set; }
  public string Path { get; set; }
  public string Publisher { get; set; }
  public string Version { get; set; }
  public string Date { get; set; }
  public string Group { get; set; }
  public long Size { get; set; }
  public string SizeText { get; set; }
  public double Percent { get; set; }
  public object Tag { get; set; }
  public object Image { get; set; }
}
public static class TkFs {
  public static long FolderSize(string path) {
    long total = 0;
    try {
      var di = new DirectoryInfo(path);
      foreach (var f in di.EnumerateFiles()) { try { total += f.Length; } catch { } }
      foreach (var d in di.EnumerateDirectories()) { if ((d.Attributes & FileAttributes.ReparsePoint) == 0) total += FolderSize(d.FullName); }
    } catch { }
    return total;
  }
}
'@

$script:TkTheme = @'
    <Style TargetType="Button">
      <Setter Property="Background" Value="#8C0A14"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="16,7"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#A8141F"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Background" Value="#444"/><Setter Property="Foreground" Value="#999"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
      <Setter Property="HorizontalContentAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}"><Setter Property="Background" Value="#33333A"/></Style>
    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="#232328"/><Setter Property="Foreground" Value="#EEE"/><Setter Property="RowBackground" Value="#232328"/>
      <Setter Property="AlternatingRowBackground" Value="#29292F"/><Setter Property="BorderBrush" Value="#333"/><Setter Property="GridLinesVisibility" Value="None"/>
      <Setter Property="HeadersVisibility" Value="Column"/><Setter Property="AutoGenerateColumns" Value="False"/><Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="SelectionMode" Value="Extended"/><Setter Property="RowHeight" Value="26"/>
    </Style>
    <Style TargetType="DataGridColumnHeader"><Setter Property="Background" Value="#2E2E35"/><Setter Property="Foreground" Value="#CCC"/><Setter Property="Padding" Value="6,5"/><Setter Property="BorderThickness" Value="0,0,1,0"/><Setter Property="BorderBrush" Value="#3A3A42"/></Style>
    <Style TargetType="DataGridCell"><Setter Property="BorderThickness" Value="0"/><Style.Triggers><Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#5A1018"/><Setter Property="Foreground" Value="White"/></Trigger></Style.Triggers></Style>
    <Style TargetType="TabItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabItem">
        <Border x:Name="b" Padding="16,8" Margin="0,0,4,0" Background="#26262C" CornerRadius="4,4,0,0"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#8C0A14"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter><Setter Property="Foreground" Value="White"/>
    </Style>
    <Style TargetType="TabControl"><Setter Property="Background" Value="#1B1B1F"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="0,8,0,0"/></Style>
    <Style TargetType="TextBox"><Setter Property="Background" Value="#26262C"/><Setter Property="Foreground" Value="#EEE"/><Setter Property="BorderBrush" Value="#444"/><Setter Property="Padding" Value="5,4"/><Setter Property="CaretBrush" Value="White"/></Style>
    <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#DDD"/><Setter Property="Margin" Value="0,0,16,0"/><Setter Property="VerticalAlignment" Value="Center"/></Style>
    <Style TargetType="RadioButton"><Setter Property="Foreground" Value="#DDD"/><Setter Property="Margin" Value="0,0,16,0"/><Setter Property="VerticalAlignment" Value="Center"/></Style>
    <Style TargetType="ProgressBar"><Setter Property="Foreground" Value="#C0202E"/><Setter Property="Background" Value="#333"/><Setter Property="BorderThickness" Value="0"/></Style>
    <Style x:Key="Card" TargetType="Border"><Setter Property="Background" Value="#232328"/><Setter Property="CornerRadius" Value="6"/><Setter Property="Padding" Value="12"/></Style>
    <Style x:Key="Muted" TargetType="TextBlock"><Setter Property="Foreground" Value="#AAA"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
    <Style x:Key="H1" TargetType="TextBlock"><Setter Property="FontSize" Value="24"/><Setter Property="FontWeight" Value="SemiBold"/></Style>
'@

# Standard window shell: title + subtitle, content, status bar with busy indicator.
$script:TkWindowHead = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Toolkit - {TITLE}" Height="{H}" Width="{W}" MinHeight="480" MinWidth="820" WindowStartupLocation="CenterScreen"
        Background="#1B1B1F" Foreground="#EEE" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources><!--THEME--></Window.Resources>
  <DockPanel Margin="16">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,12">
      <TextBlock Text="{TITLE}" Style="{StaticResource H1}"/>
      <TextBlock Style="{StaticResource Muted}" Text="{SUB}"/>
    </StackPanel>
    <Border DockPanel.Dock="Bottom" Background="#232328" CornerRadius="4" Padding="10,6" Margin="0,10,0,0">
      <DockPanel>
        <ProgressBar x:Name="Busy" DockPanel.Dock="Right" Width="160" Height="6" IsIndeterminate="True" Visibility="Hidden"/>
        <TextBlock x:Name="StatusText" Foreground="#CCC" Text="Ready" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </Border>
'@
function New-TkToolWindow([string]$Title, [string]$Sub, [string]$Body, [int]$Width = 1100, [int]$Height = 720) {
  $head = $script:TkWindowHead.Replace('{TITLE}', [Security.SecurityElement]::Escape($Title)).Replace('{SUB}', [Security.SecurityElement]::Escape($Sub)).Replace('{W}', $Width).Replace('{H}', $Height)
  New-TkWindow ($head + $Body + "`n  </DockPanel>`n</Window>")
}

# Builds a window from XAML whose <Window.Resources> contains <!--THEME-->; returns @{ Window; UI = name -> element }
function New-TkWindow([string]$Xaml) {
  [xml]$x = $Xaml.Replace('<!--THEME-->', $script:TkTheme)
  $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
  $ui = @{}
  $x.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); if ($n) { $ui[$n] = $w.FindName($n) } }
  $ico = Join-Path $script:TkRoot 'toolkit.ico'; if (Test-Path $ico) { try { $w.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([uri]$ico) } catch { } }
  @{ Window = $w; UI = $ui }
}

function Format-TkSize([double]$b) {
  if ($b -ge 1TB) { '{0:N2} TB' -f ($b / 1TB) } elseif ($b -ge 1GB) { '{0:N2} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) } elseif ($b -ge 1KB) { '{0:N0} KB' -f ($b / 1KB) } else { '{0:N0} B' -f $b }
}

function Show-TkMessage($Owner, [string]$Text, [string]$Title = 'PC Toolkit', [string]$Buttons = 'OK', [string]$Icon = 'Information') {
  if ($env:TK_SELFTEST) { return 'OK' }
  if ($Owner) { [Windows.MessageBox]::Show($Owner, $Text, $Title, $Buttons, $Icon) } else { [Windows.MessageBox]::Show($Text, $Title, $Buttons, $Icon) }
}

function Move-TkToRecycleBin([string]$Path) {
  if (Test-Path -LiteralPath $Path -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
  else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
}

# Paths that tools must never delete or move
function Test-TkProtectedPath([string]$p) {
  $p = $p.TrimEnd('\'); $prof = [Environment]::GetFolderPath('UserProfile').TrimEnd('\')
  if ($p -match '^[A-Za-z]:$') { return $true }
  if ($p -match '^[A-Za-z]:\\(Windows|Program Files|Program Files \(x86\)|ProgramData|Recovery|Boot|System Volume Information|\$Recycle\.Bin|Users)$') { return $true }
  if ($p -match '^[A-Za-z]:\\Windows\\') { return $true }
  if ($p -match '^[A-Za-z]:\\(pagefile|hiberfil|swapfile)\.sys$') { return $true }
  if ($p -in $prof, "$prof\AppData", "$prof\AppData\Local", "$prof\AppData\Roaming", "$prof\Desktop", "$prof\Documents", "$prof\Downloads", "$prof\Pictures", "$prof\Videos", "$prof\Music") { return $true }
  $false
}

# ---------- settings ----------
function Get-TkSettings {
  $p = Join-Path $script:TkRoot 'settings.json'
  if (Test-Path $p) { try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { } }
  [pscustomobject]@{}
}
function Get-TkSetting([string]$Name, $Default = $null) { $s = Get-TkSettings; if ($s.PSObject.Properties[$Name]) { $s.$Name } else { $Default } }
function Save-TkSetting([string]$Name, $Value) {
  $s = Get-TkSettings; $s | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
  $s | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $script:TkRoot 'settings.json') -Encoding UTF8
}

# ---------- activity history ----------
function Write-TkHistory([string]$Tool, [string]$Action, [string]$Detail, $Undo = $null) {
  New-Item -ItemType Directory -Force $script:TkLogs | Out-Null
  $o = [ordered]@{ Id = [guid]::NewGuid().ToString(); Time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); Tool = $Tool; Action = $Action; Detail = $Detail; Undo = $Undo; Undone = $false }
  Add-Content (Join-Path $script:TkLogs 'history.jsonl') ($o | ConvertTo-Json -Compress -Depth 8) -Encoding UTF8
}

# ---------- background jobs (keep windows responsive) ----------
function Initialize-TkJobs($StatusText, $BusyBar) {
  $script:TkJobs = New-Object System.Collections.ArrayList
  $script:TkSync = [hashtable]::Synchronized(@{ Status = ''; Done = 0; Total = 0; Cancel = $false; Data = $null })
  $script:TkStatusTextCtl = $StatusText; $script:TkBusyCtl = $BusyBar
  $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromMilliseconds(250)
  $t.Add_Tick({
    if ($script:TkJobs.Count -and $script:TkSync.Status) { $script:TkStatusTextCtl.Text = $script:TkSync.Status }
    foreach ($j in @($script:TkJobs)) {
      if (-not $j.Handle.IsCompleted) { continue }
      $out = $null; $err = $null
      try { $out = $j.PS.EndInvoke($j.Handle) } catch { $err = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message } }
      $j.PS.Dispose(); $j.RS.Close(); [void]$script:TkJobs.Remove($j)
      if ($script:TkBusyCtl) { $script:TkBusyCtl.Visibility = if ($script:TkJobs.Count) { 'Visible' } else { 'Hidden' } }
      if ($err) { $script:TkStatusTextCtl.Text = "Error: $err" }
      if ($j.OnDone) { try { & $j.OnDone $out $err } catch { $script:TkStatusTextCtl.Text = "Error: $($_.Exception.Message)" } }
    }
  })
  $t.Start(); $script:TkJobTimer = $t
}
function Start-TkJob([scriptblock]$Work, [hashtable]$Params = @{}, [scriptblock]$OnDone = $null, [string[]]$Load = @()) {
  $script:TkSync.Cancel = $false; $script:TkSync.Done = 0; $script:TkSync.Total = 0; $script:TkSync.Status = ''
  $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
  $rs.SessionStateProxy.SetVariable('Sync', $script:TkSync)
  $ps = [powershell]::Create(); $ps.Runspace = $rs
  foreach ($f in @((Join-Path $script:TkRoot 'Common.ps1')) + @($Load | ForEach-Object { Join-Path $script:TkRoot $_ })) { [void]$ps.AddScript(". '$f'").Invoke(); $ps.Commands.Clear() }
  [void]$ps.AddScript($Work.ToString()); foreach ($k in $Params.Keys) { [void]$ps.AddParameter($k, $Params[$k]) }
  [void]$script:TkJobs.Add(@{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); OnDone = $OnDone })
  if ($script:TkBusyCtl) { $script:TkBusyCtl.Visibility = 'Visible' }
}
function Test-TkBusy { [bool]($script:TkJobs -and $script:TkJobs.Count) }
function Stop-TkJobs { if ($script:TkJobTimer) { $script:TkJobTimer.Stop() }; if ($script:TkSync) { $script:TkSync.Cancel = $true }; foreach ($j in @($script:TkJobs)) { try { $j.PS.Stop(); $j.RS.Close() } catch { } } }

# ---------- notifications ----------
function Show-TkToast([string]$Title, [string]$Text) {
  try {
    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    $xml = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02)
    $t = $xml.GetElementsByTagName('text'); [void]$t.Item(0).AppendChild($xml.CreateTextNode($Title)); [void]$t.Item(1).AppendChild($xml.CreateTextNode($Text))
    $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe').Show($toast)
    $true
  } catch { $false }
}

# ---------- self-test (verification only): screenshots every tab once work is finished, then closes ----------
function Save-TkShot($Window, [string]$Path) {
  $Window.UpdateLayout()
  $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$Window.ActualWidth), ([int]$Window.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
  $bmp.Render($Window); $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
  $fs = [IO.File]::Create($Path); $enc.Save($fs); $fs.Close()
}
function Register-TkSelfTest($Window, [string]$Name, $Tabs = $null, [scriptblock]$Ready = $null) {
  if (-not $env:TK_SELFTEST) { return }
  $script:TkST = @{ W = $Window; Name = $Name; Tabs = $Tabs; Ready = $Ready; I = 0; Wait = 0 }
  $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromSeconds(1.5)
  $t.Add_Tick({
    $s = $script:TkST; $s.Wait++
    if ($s.Wait -lt 100 -and ((Test-TkBusy) -or ($s.Ready -and -not (& $s.Ready)))) { return }
    Save-TkShot $s.W (Join-Path $env:TK_SELFTEST "$($s.Name)-$($s.I).png")
    $n = if ($s.Tabs) { $s.Tabs.Items.Count } else { 1 }
    $s.I++
    if ($s.I -lt $n) { $s.Tabs.SelectedIndex = $s.I } else { $s.W.Close() }
  })
  $t.Start()
}

