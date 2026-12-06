# Driver Manager - detect drivers, update them through Windows Update, and clean out unused driver packages.
$ErrorActionPreference = 'Stop'
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
  exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
Add-Type -TypeDefinition @'
using System.ComponentModel;
public class DmRow : INotifyPropertyChanged {
  public event PropertyChangedEventHandler PropertyChanged;
  protected void On(string n) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(n)); }
  bool sel; public bool Selected { get { return sel; } set { sel = value; On("Selected"); } }
  bool can; public bool CanSelect { get { return can; } set { can = value; On("CanSelect"); } }
  string st; public string Status { get { return st; } set { st = value; On("Status"); } }
  string av; public string Available { get { return av; } set { av = value; On("Available"); } }
  public string Name { get; set; }
  public string Class { get; set; }
  public string Provider { get; set; }
  public string Version { get; set; }
  public string Date { get; set; }
  public string Inf { get; set; }
  public string OriginalName { get; set; }
  public string Id { get; set; }
  public string UpdateId { get; set; }
  public string UsedBy { get; set; }
  public string Kind { get; set; }
  public object Tag { get; set; }
}
'@

$Root = $PSScriptRoot
$EnginePath = Join-Path $Root 'DriverEngine.ps1'
$BackupRoot = Join-Path $Root 'Backups'
. $EnginePath
. (Join-Path $Root 'Common.ps1'); . (Join-Path $Root 'Core.ps1')

$Sync = [hashtable]::Synchronized(@{ Status = 'Ready'; Log = New-Object System.Collections.Concurrent.ConcurrentQueue[string] })

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Toolkit - Driver Updates" Height="720" Width="1180" MinHeight="500" MinWidth="900" WindowStartupLocation="CenterScreen"
        Background="#1B1B1F" Foreground="#EEE" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <SolidColorBrush x:Key="Accent" Color="#8C0A14"/>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#8C0A14"/><Setter Property="Foreground" Value="White"/><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="16,7"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#A8141F"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Background" Value="#444"/><Setter Property="Foreground" Value="#999"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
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
  </Window.Resources>
  <DockPanel Margin="16">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
        <Button x:Name="BtnWeekly" Content="Weekly check: off" Style="{StaticResource Ghost}" ToolTip="Check for driver updates every week in the background and show a notification when there are some. Nothing is installed automatically."/>
        <Button x:Name="BtnBackupAll" Content="Back up all drivers" Style="{StaticResource Ghost}" ToolTip="Copies every installed third-party driver into a dated folder, so you can reinstall them after a Windows reset or a bad update."/>
        <Button x:Name="BtnRescan" Content="Rescan" Style="{StaticResource Ghost}"/>
        <Button x:Name="BtnCheck" Content="Check for updates"/>
      </StackPanel>
      <StackPanel>
        <TextBlock Text="Driver Updates" FontSize="24" FontWeight="SemiBold"/>
        <TextBlock x:Name="Summary" Foreground="#AAA" Text="Scanning..." TextWrapping="Wrap"/>
      </StackPanel>
    </DockPanel>
    <Border DockPanel.Dock="Bottom" Background="#232328" CornerRadius="4" Padding="10,6" Margin="0,10,0,0">
      <DockPanel>
        <ProgressBar x:Name="Busy" DockPanel.Dock="Right" Width="160" Height="6" IsIndeterminate="True" Visibility="Hidden" Foreground="#C0202E" Background="#333" BorderThickness="0"/>
        <TextBlock x:Name="StatusText" Foreground="#CCC" Text="Ready" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </Border>
    <TabControl x:Name="Tabs" Background="#1B1B1F" BorderThickness="0" Padding="0,8,0,0">
      <TabItem Header="Installed drivers">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <StackPanel Orientation="Horizontal" DockPanel.Dock="Right">
              <Button x:Name="BtnUpdate" Content="Update selected" IsEnabled="False"/>
            </StackPanel>
            <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <TextBox x:Name="Search" Width="260" Background="#26262C" Foreground="#EEE" BorderBrush="#444" Padding="4" HorizontalAlignment="Left"/>
            <CheckBox x:Name="OnlyUpdates" Content="Show only drivers with updates" Foreground="#CCC" VerticalAlignment="Center" Margin="16,0,0,0"/>
          </DockPanel>
          <DataGrid x:Name="GridDrivers">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Device" Binding="{Binding Name}" Width="2*" IsReadOnly="True"/>
              <DataGridTextColumn Header="Type" Binding="{Binding Class}" Width="*" IsReadOnly="True"/>
              <DataGridTextColumn Header="Provider" Binding="{Binding Provider}" Width="*" IsReadOnly="True"/>
              <DataGridTextColumn Header="Installed version" Binding="{Binding Version}" Width="*" IsReadOnly="True"/>
              <DataGridTextColumn Header="Date" Binding="{Binding Date}" Width="90" IsReadOnly="True"/>
              <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="*" IsReadOnly="True"/>
              <DataGridTextColumn Header="Available update" Binding="{Binding Available}" Width="1.6*" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>
      <TabItem Header="Manufacturer updates">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <Button x:Name="BtnVendorUpdate" DockPanel.Dock="Right" Content="Update selected" IsEnabled="False"/>
            <TextBlock TextWrapping="Wrap" Foreground="#BBB" VerticalAlignment="Center" Margin="0,0,12,0"
              Text="Latest official drivers straight from NVIDIA, AMD and your motherboard maker (ASUS). Update downloads the official file, checks its digital signature, then opens the manufacturer's own installer - follow its window."/>
          </DockPanel>
          <DataGrid x:Name="GridVendor">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Source" Binding="{Binding Provider}" Width="70" IsReadOnly="True"/>
              <DataGridTextColumn Header="Component" Binding="{Binding Name}" Width="330" IsReadOnly="True"/>
              <DataGridTextColumn Header="Installed" Binding="{Binding Version}" Width="160" IsReadOnly="True"/>
              <DataGridTextColumn Header="Latest official" Binding="{Binding Available}" Width="130" IsReadOnly="True"/>
              <DataGridTextColumn Header="Released" Binding="{Binding Date}" Width="90" IsReadOnly="True"/>
              <DataGridTextColumn Header="Size" Binding="{Binding Class}" Width="75" IsReadOnly="True"/>
              <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="380" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>
      <TabItem Header="Unused drivers &amp; cleanup">
        <Grid>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="3*"/><RowDefinition Height="Auto"/><RowDefinition Height="2*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#BBB" Margin="0,0,0,8"
            Text="Driver packages stored on this PC. Old versions are pre-ticked. Drivers that are in use, boot-critical, or used by software are protected and cannot be ticked. Everything removed is backed up first and can be restored."/>
          <DataGrid Grid.Row="1" x:Name="GridStore">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Driver file" Binding="{Binding OriginalName}" Width="190" IsReadOnly="True"/>
              <DataGridTextColumn Header="Provider" Binding="{Binding Provider}" Width="170" IsReadOnly="True"/>
              <DataGridTextColumn Header="Type" Binding="{Binding Class}" Width="110" IsReadOnly="True"/>
              <DataGridTextColumn Header="Version" Binding="{Binding Version}" Width="135" IsReadOnly="True"/>
              <DataGridTextColumn Header="Date" Binding="{Binding Date}" Width="90" IsReadOnly="True"/>
              <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="300" IsReadOnly="True"/>
              <DataGridTextColumn Header="Used by" Binding="{Binding UsedBy}" Width="220" IsReadOnly="True"/>
              <DataGridTextColumn Header="Store name" Binding="{Binding Inf}" Width="80" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
          <DockPanel Grid.Row="2" Margin="0,12,0,6">
            <Button x:Name="BtnGhostAll" DockPanel.Dock="Right" Content="Tick all" Style="{StaticResource Ghost}" Padding="10,3"/>
            <TextBlock TextWrapping="Wrap" Foreground="#BBB" VerticalAlignment="Center"
              Text="Disconnected devices: leftover records of hardware that is no longer plugged in (old USB sticks, headsets...). Removing them is harmless; they come back if you plug the device in again."/>
          </DockPanel>
          <DataGrid Grid.Row="3" x:Name="GridGhosts">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Device" Binding="{Binding Name}" Width="320" IsReadOnly="True"/>
              <DataGridTextColumn Header="Type" Binding="{Binding Class}" Width="150" IsReadOnly="True"/>
              <DataGridTextColumn Header="Device ID" Binding="{Binding Id}" Width="620" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
          <StackPanel Grid.Row="4" Orientation="Horizontal" Margin="0,10,0,0">
            <Button x:Name="BtnClean" Content="Clean selected"/>
            <Button x:Name="BtnBackups" Content="Open backups folder" Style="{StaticResource Ghost}"/>
            <TextBlock x:Name="CleanInfo" Foreground="#AAA" VerticalAlignment="Center"/>
          </StackPanel>
        </Grid>
      </TabItem>
      <TabItem Header="Log">
        <TextBox x:Name="LogBox" IsReadOnly="True" Background="#151518" Foreground="#CCC" FontFamily="Consolas" FontSize="12" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" BorderThickness="0"/>
      </TabItem>
    </TabControl>
  </DockPanel>
</Window>
'@

$Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
try { $Window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([uri](Join-Path $Root 'toolkit.ico')) } catch { }
$ui = @{}
$xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); $ui[$n] = $Window.FindName($n) }

$Drivers = New-Object System.Collections.ObjectModel.ObservableCollection[DmRow]
$Store = New-Object System.Collections.ObjectModel.ObservableCollection[DmRow]
$Ghosts = New-Object System.Collections.ObjectModel.ObservableCollection[DmRow]
$Vendor = New-Object System.Collections.ObjectModel.ObservableCollection[DmRow]
$script:VendorChecked = $false; $script:AutoCheck = $true
$ui.GridDrivers.ItemsSource = $Drivers; $ui.GridStore.ItemsSource = $Store; $ui.GridGhosts.ItemsSource = $Ghosts; $ui.GridVendor.ItemsSource = $Vendor
$script:UpdatesChecked = $false

$view = [Windows.Data.CollectionViewSource]::GetDefaultView($Drivers)
$view.Filter = [Predicate[object]] {
  param($r)
  $q = $ui.Search.Text
  if ($ui.OnlyUpdates.IsChecked -and -not $r.UpdateId) { return $false }
  if (-not $q) { return $true }
  ("$($r.Name) $($r.Class) $($r.Provider) $($r.Version)").IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0
}
$ui.Search.Add_TextChanged({ $view.Refresh() })
$ui.OnlyUpdates.Add_Click({ $view.Refresh() })

function Write-UiLog([string]$m) { $Sync.Log.Enqueue(('[{0:HH:mm:ss}] {1}' -f (Get-Date), $m)) }

# ---------- background jobs ----------
$script:Jobs = New-Object System.Collections.ArrayList
function Start-DmJob([scriptblock]$Work, [hashtable]$Params, [scriptblock]$OnDone) {
  $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
  $rs.SessionStateProxy.SetVariable('Sync', $Sync)
  $ps = [powershell]::Create(); $ps.Runspace = $rs
  [void]$ps.AddScript(". '$EnginePath'").Invoke(); $ps.Commands.Clear()
  [void]$ps.AddScript($Work.ToString())
  if ($Params) { foreach ($k in $Params.Keys) { [void]$ps.AddParameter($k, $Params[$k]) } }
  [void]$script:Jobs.Add(@{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); OnDone = $OnDone })
  Update-Buttons
}
function Update-Buttons {
  $busy = $script:Jobs.Count -gt 0
  $ui.Busy.Visibility = if ($busy) { 'Visible' } else { 'Hidden' }
  $ui.BtnRescan.IsEnabled = -not $busy; $ui.BtnCheck.IsEnabled = -not $busy; $ui.BtnClean.IsEnabled = -not $busy
  $ui.BtnUpdate.IsEnabled = (-not $busy) -and [bool]($Drivers | Where-Object { $_.Selected -and $_.UpdateId })
  $ui.BtnVendorUpdate.IsEnabled = (-not $busy) -and [bool]($Vendor | Where-Object { $_.Selected -and $_.CanSelect })
}

$timer = New-Object Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
  $ui.StatusText.Text = $Sync.Status
  $line = $null; $added = $false
  while ($Sync.Log.TryDequeue([ref]$line)) { $ui.LogBox.AppendText($line + "`r`n"); $added = $true }
  if ($added) { $ui.LogBox.ScrollToEnd() }
  foreach ($j in @($script:Jobs)) {
    if (-not $j.Handle.IsCompleted) { continue }
    $out = $null
    try { $out = $j.PS.EndInvoke($j.Handle) } catch { Write-UiLog "ERROR: $($_.Exception.InnerException.Message)$($_.Exception.Message)"; $Sync.Status = 'Something went wrong - see the Log tab.' }
    foreach ($e in $j.PS.Streams.Error) { Write-UiLog "ERROR: $e" }
    $j.PS.Dispose(); $j.RS.Close(); $script:Jobs.Remove($j)
    if ($out) { try { & $j.OnDone @($out) } catch { Write-UiLog "ERROR (UI): $($_.Exception.Message)" } }
    Update-Buttons
  }
})
$timer.Start()

# ---------- actions ----------
function Update-Summary {
  $upd = @($Drivers | Where-Object UpdateId).Count
  $old = @($Store | Where-Object { $_.CanSelect -and $_.Kind -eq 'Old' }).Count
  $unused = @($Store | Where-Object { $_.CanSelect -and $_.Kind -ne 'Old' }).Count
  $vend = @($Vendor | Where-Object CanSelect).Count
  $u = if ($script:UpdatesChecked -or $script:VendorChecked) { "$upd Windows Update + $vend manufacturer update(s)" } else { 'updates not checked yet' }
  $ui.Summary.Text = "$($Drivers.Count) device drivers  |  $u  |  $old old + $unused unused driver packages  |  $($Ghosts.Count) disconnected device records"
  $ui.CleanInfo.Text = "  $(@($Store | Where-Object Selected).Count) package(s) and $(@($Ghosts | Where-Object Selected).Count) device record(s) ticked"
}

function Start-Scan {
  $Sync.Status = 'Scanning drivers...'
  Start-DmJob -Work {
    Set-DmStatus 'Reading installed drivers...'
    $d = @(Get-DmInstalledDrivers)
    Set-DmStatus 'Analysing stored driver packages...'
    $r = Get-DmDriverStoreReport
    Set-DmStatus "Scan complete: $($d.Count) drivers, $($r.Packages.Count) stored packages, $($r.Ghosts.Count) disconnected devices."
    [pscustomobject]@{ Drivers = $d; Packages = $r.Packages; Ghosts = $r.Ghosts }
  } -OnDone {
    param($res)
    $res = $res[0]
    $Drivers.Clear(); $Store.Clear(); $Ghosts.Clear()
    foreach ($d in $res.Drivers) { $Drivers.Add((New-Object DmRow -Property @{ Name = $d.DeviceName; Class = $d.DeviceClass; Provider = $d.Provider; Version = $d.Version; Date = $d.Date; Inf = $d.InfName; Id = $d.DeviceId; Status = 'Not checked'; CanSelect = $false })) }
    $order = @{ Old = 0; Unused = 1; Ghost = 2; InUse = 4 }
    foreach ($p in @($res.Packages | Sort-Object { -not $_.CanSelect }, { $order[$_.Kind] }, Class, OriginalName)) { $Store.Add((New-Object DmRow -Property @{ Name = $p.OriginalName; OriginalName = $p.OriginalName; Provider = $p.Provider; Class = $p.Class; Version = $p.Version; Date = $p.Date; Inf = $p.Inf; Status = $p.Status; Kind = $p.Kind; CanSelect = $p.CanSelect; Selected = $p.Selected; UsedBy = $p.UsedBy })) }
    foreach ($g in $res.Ghosts) { $Ghosts.Add((New-Object DmRow -Property @{ Name = $g.Name; Class = $g.Class; Id = $g.InstanceId; CanSelect = $true })) }
    foreach ($r in @($Store) + @($Ghosts) + @($Drivers)) { $r.Add_PropertyChanged({ Update-Summary; Update-Buttons }) }
    $script:UpdatesChecked = $false
    Apply-VendorMarks; Update-Summary
    if ($script:AutoCheck) { $script:AutoCheck = $false; Start-UpdateCheck; Start-VendorCheck }
  }
}

function Start-UpdateCheck {
  Start-DmJob -Work {
    Set-DmStatus 'Asking Windows Update for newer drivers (this can take a minute or two)...'
    $u = @(Find-DmDriverUpdates)
    Set-DmStatus "Update check complete: $($u.Count) driver update(s) available."
    [pscustomobject]@{ Updates = $u }
  } -OnDone {
    param($res)
    $ups = @($res[0].Updates)
    foreach ($r in $Drivers) { $r.UpdateId = $null; $r.Available = ''; $r.Status = 'Up to date'; $r.CanSelect = $false; $r.Selected = $false }
    foreach ($u in $ups) {
      $label = ("{0} {1} ({2} MB)" -f $u.Version, $u.Date, $u.SizeMB).Trim()
      $rows = @($Drivers | Where-Object { $u.DeviceIds -contains $_.Id })
      if ($rows.Count -eq 0) {
        $row = New-Object DmRow -Property @{ Name = $(if ($u.Model) { $u.Model } else { $u.Title }); Class = $u.Class; Provider = $u.Manufacturer; Version = '(not installed)'; Date = '' }
        $row.Add_PropertyChanged({ Update-Summary; Update-Buttons }); $Drivers.Add($row); $rows = @($row)
      }
      foreach ($r in $rows) { $r.UpdateId = $u.UpdateId; $r.Available = $label; $r.Status = 'Update available'; $r.CanSelect = $true; $r.Selected = $true }
    }
    $script:UpdatesChecked = $true
    Apply-VendorMarks; $view.Refresh(); Update-Summary; Update-Buttons
  }
}

$ui.BtnRescan.Add_Click({ Start-Scan })

# ---------- full driver backup ----------
$ui.BtnBackupAll.Add_Click({
  $dest = Join-Path $BackupRoot ('Full-{0:yyyy-MM-dd_HHmm}' -f (Get-Date))
  if ((Show-TkMessage $Window "Copy all installed third-party drivers to:`n$dest`n`nTakes a minute or two. To restore later: Device Manager > Update driver > Browse my computer > pick this folder (tick Include subfolders)." 'Back up drivers' 'OKCancel' 'Question') -ne 'OK') { return }
  $ui.BtnBackupAll.IsEnabled = $false
  Start-DmJob -Work { param($Dest) Set-DmStatus "Backing up drivers to $Dest..."; New-Item -ItemType Directory -Force $Dest | Out-Null; [pscustomobject]@{ N = @(Export-WindowsDriver -Online -Destination $Dest).Count; Dest = $Dest } } -Params @{ Dest = $dest } -OnDone {
    param($res)
    $ui.BtnBackupAll.IsEnabled = $true
    $r = $res | Select-Object -Last 1; $n = $r.N; $dest = $r.Dest
    $size = (Get-ChildItem $dest -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    $Sync.Status = "Backed up $n driver(s) ($(Format-TkSize $size)) to $dest"; Write-UiLog $Sync.Status
    Write-TkHistory 'Driver Updates' 'Drivers backed up' "$n driver(s) to $dest" $null
  }
})

# ---------- weekly background check ----------
function Update-WeeklyButton { $ui.BtnWeekly.Content = if (Get-TkTask 'Driver check') { 'Weekly check: ON' } else { 'Weekly check: off' } }
$ui.BtnWeekly.Add_Click({
  if (Get-TkTask 'Driver check') {
    Remove-TkTask 'Driver check'; Write-TkHistory 'Driver Updates' 'Weekly driver check turned off' '' $null
  } else {
    if ((Show-TkMessage $Window "Check for driver updates every Sunday at 12:00 (or at the next sign-in if the PC was off)?`n`nYou get a notification when updates are found. Nothing is installed without you." 'Weekly check' 'OKCancel' 'Question') -ne 'OK') { return }
    Register-TkTask 'Driver check' 'DriverCheck.ps1' '' (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At '12:00') -Elevated
    Write-TkHistory 'Driver Updates' 'Weekly driver check turned on' 'Sundays 12:00' $null
  }
  Update-WeeklyButton
})
Update-WeeklyButton
$ui.BtnCheck.Add_Click({ Start-UpdateCheck; Start-VendorCheck })

# Mark devices in the Installed tab that have a newer official manufacturer driver
function Apply-VendorMarks {
  foreach ($v in $Vendor) {
    if (-not $v.CanSelect -or -not $v.Tag) { continue }
    foreach ($r in @($Drivers | Where-Object { $v.Tag.DeviceIds -contains $_.Id })) {
      if (-not $r.UpdateId) { $r.Status = "Newer official driver ($($v.Provider))"; $r.Available = "$($v.Available) - see Manufacturer updates tab" }
    }
  }
}

function Start-VendorCheck {
  Start-DmJob -Work { [pscustomobject]@{ Items = @(Find-DmVendorUpdates) } } -OnDone {
    param($res)
    $Vendor.Clear()
    foreach ($i in @($res[0].Items)) {
      $row = New-Object DmRow -Property @{ Provider = $i.Source; Name = $i.Component; Version = $i.Installed; Available = $i.Latest; Date = $i.Released; Class = $i.Size
        Status = $i.Status; CanSelect = [bool]$i.UpdateAvailable; Selected = [bool]$i.UpdateAvailable; Tag = $i }
      $row.Add_PropertyChanged({ Update-Summary; Update-Buttons }); $Vendor.Add($row)
    }
    $script:VendorChecked = $true
    $n = @($Vendor | Where-Object CanSelect).Count
    $Sync.Status = "Manufacturer check complete: $n official update(s) available."
    Write-UiLog $Sync.Status
    Apply-VendorMarks; Update-Summary; Update-Buttons
  }
}

$ui.BtnVendorUpdate.Add_Click({
  $items = @($Vendor | Where-Object { $_.Selected -and $_.CanSelect } | ForEach-Object Tag)
  if (-not $items) { return }
  $list = ($items | ForEach-Object { "- $($_.Component): $($_.Installed) -> $($_.Latest) ($($_.Size))" }) -join "`n"
  $msg = "Download and install these official drivers?`n`n$list`n`nEach file's digital signature is checked first. The manufacturer's installer then opens - follow its steps (for NVIDIA, 'Express' keeps your current NVIDIA settings). Your screen may flicker during graphics updates."
  if ([Windows.MessageBox]::Show($Window, $msg, 'Install official drivers', 'OKCancel', 'Question') -ne 'OK') { return }
  Start-DmJob -Work {
    param($Items, $DownloadRoot)
    $results = foreach ($it in $Items) {
      try { $r = Install-DmVendorItem $it $DownloadRoot; [pscustomobject]@{ Component = $it.Component; Result = $r; Ok = $true } }
      catch { Write-DmLog "FAILED $($it.Component): $($_.Exception.Message)"; [pscustomobject]@{ Component = $it.Component; Result = $_.Exception.Message; Ok = $false } }
    }
    Set-DmStatus 'Official driver installs finished.'
    [pscustomobject]@{ Results = @($results) }
  } -Params @{ Items = $items; DownloadRoot = (Join-Path $Root 'Downloads') } -OnDone {
    param($res)
    $results = @($res[0].Results)
    $msg = ($results | ForEach-Object { "$(if ($_.Ok) { 'OK' } else { 'FAILED' }) - $($_.Component): $($_.Result)" }) -join "`n"
    [Windows.MessageBox]::Show($Window, "$msg`n`nA restart is recommended after driver installs. Press Rescan / Check for updates afterwards to confirm.", 'Official driver installs', 'OK', 'Information') | Out-Null
  }
})

$ui.BtnUpdate.Add_Click({
  $ids = @($Drivers | Where-Object { $_.Selected -and $_.UpdateId } | ForEach-Object UpdateId | Select-Object -Unique)
  if (-not $ids) { return }
  $ok = [Windows.MessageBox]::Show($Window, "Download and install $($ids.Count) driver update(s) from Windows Update?`n`nYour screen may flicker during graphics driver updates. Some updates need a restart.", 'Update drivers', 'OKCancel', 'Question')
  if ($ok -ne 'OK') { return }
  Start-DmJob -Work { param($Ids) [pscustomobject]@{ Results = @(Install-DmDriverUpdates $Ids) } } -Params @{ Ids = [string[]]$ids } -OnDone {
    param($res)
    $results = @($res[0].Results)
    foreach ($x in $results) { foreach ($r in @($Drivers | Where-Object UpdateId -eq $x.UpdateId)) { $r.Status = $x.Result; $r.Selected = $false; $r.CanSelect = $false } }
    $good = @($results | Where-Object { $_.Result -like 'Installed*' }).Count
    $reboot = [bool]($results | Where-Object RebootRequired)
    $msg = "$good of $($results.Count) driver update(s) installed."
    $failed = @($results | Where-Object { $_.Result -notlike 'Installed*' })
    if ($failed) { $msg += "`n`nNot installed:`n" + (($failed | ForEach-Object { "- $($_.Title): $($_.Result) $($_.Error)" }) -join "`n") }
    if ($reboot) { $msg += "`n`nRestart your PC to finish installing." }
    $Sync.Status = "$good of $($results.Count) updates installed." + $(if ($reboot) { ' Restart required.' } else { '' })
    [Windows.MessageBox]::Show($Window, $msg, 'Driver updates', 'OK', 'Information') | Out-Null
    if (-not $reboot) { Start-Scan }
  }
})

$ui.BtnGhostAll.Add_Click({ $tick = [bool]($Ghosts | Where-Object { -not $_.Selected } | Select-Object -First 1); foreach ($g in $Ghosts) { $g.Selected = $tick } })

$ui.BtnClean.Add_Click({
  $infs = @($Store | Where-Object { $_.Selected -and $_.CanSelect } | ForEach-Object Inf)
  $gids = @($Ghosts | Where-Object Selected | ForEach-Object Id)
  if (-not $infs -and -not $gids) { [Windows.MessageBox]::Show($Window, 'Nothing is ticked.', 'Clean up', 'OK', 'Information') | Out-Null; return }
  $ok = [Windows.MessageBox]::Show($Window, "Remove $($infs.Count) driver package(s) and $($gids.Count) disconnected device record(s)?`n`nEvery driver package is backed up first (Open backups folder > RESTORE-ALL.cmd puts them back). Windows refuses to remove anything that is still needed.", 'Clean up drivers', 'OKCancel', 'Warning')
  if ($ok -ne 'OK') { return }
  Start-DmJob -Work { param($Infs, $Gids, $BackupRoot) Invoke-DmCleanup $Infs $Gids $BackupRoot } -Params @{ Infs = [string[]]$infs; Gids = [string[]]$gids; BackupRoot = $BackupRoot } -OnDone {
    param($res)
    $r = $res[0]; $results = @($r.Results)
    $okCount = @($results | Where-Object { $_.Result -like 'Removed*' -or $_.Result -like 'Device record removed' }).Count
    $msg = "$okCount of $($results.Count) item(s) cleaned.`n`nBackup: $($r.BackupFolder)"
    $skipped = @($results | Where-Object { $_.Result -notlike 'Removed*' -and $_.Result -ne 'Device record removed' })
    if ($skipped) { $msg += "`n`nKept (Windows said they are still needed or could not be backed up):`n" + (($skipped | Select-Object -First 15 | ForEach-Object { "- $($_.Item)" }) -join "`n") }
    [Windows.MessageBox]::Show($Window, $msg, 'Clean up finished', 'OK', 'Information') | Out-Null
    Start-Scan
  }
})

$ui.BtnBackups.Add_Click({ New-Item -ItemType Directory -Force $BackupRoot | Out-Null; Start-Process explorer.exe $BackupRoot })

# Self-test: DM_SELFTEST=<folder> scans, saves a picture of each tab, then closes (used for verification only)
if ($env:DM_SELFTEST) {
  $script:shot = 0
  $st = New-Object Windows.Threading.DispatcherTimer; $st.Interval = [TimeSpan]::FromSeconds(2)
  $st.Add_Tick({
    if ($script:Jobs.Count -gt 0 -or $Drivers.Count -eq 0) { return }
    $ui.Tabs.SelectedIndex = $script:shot; $Window.UpdateLayout()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$Window.ActualWidth), ([int]$Window.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($Window); $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create((Join-Path $env:DM_SELFTEST "tab$($script:shot).png")); $enc.Save($fs); $fs.Close()
    $script:shot++; if ($script:shot -gt 3) { $Window.Close() }
  })
  $st.Start()
}

$Window.Add_ContentRendered({ Start-Scan })
$Window.Add_Closing({ $timer.Stop(); foreach ($j in $script:Jobs) { try { $j.PS.Stop(); $j.RS.Close() } catch { } } })
[void]$Window.ShowDialog()









