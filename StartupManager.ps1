# PC Toolkit - Startup Manager: what starts with Windows, and switch items on/off (same switch Task Manager uses).
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')

$w = New-TkToolWindow 'Startup Manager' 'Everything that starts when you sign in. Untick to stop it starting - nothing is deleted, and you can tick it again any time.' @'
    <Border DockPanel.Dock="Top" Style="{StaticResource Card}" Margin="0,0,0,10">
      <DockPanel>
        <CheckBox x:Name="ShowServices" DockPanel.Dock="Right" Content="Show background services" />
        <TextBlock x:Name="BootInfo" Foreground="#DDD" VerticalAlignment="Center" TextWrapping="Wrap"/>
      </DockPanel>
    </Border>
    <DataGrid x:Name="Grid">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="Starts" Width="52"><DataGridTemplateColumn.CellTemplate><DataTemplate>
          <CheckBox IsChecked="{Binding Enabled, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
        </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
        <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="220" IsReadOnly="True"/>
        <DataGridTextColumn Header="Publisher" Binding="{Binding Publisher}" Width="170" IsReadOnly="True"/>
        <DataGridTextColumn Header="Type" Binding="{Binding Kind}" Width="120" IsReadOnly="True"/>
        <DataGridTextColumn Header="Slow-start warnings" Binding="{Binding Value1}" Width="130" IsReadOnly="True"/>
        <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="150" IsReadOnly="True"/>
        <DataGridTextColumn Header="Command" Binding="{Binding Detail}" Width="*" IsReadOnly="True"/>
      </DataGrid.Columns>
    </DataGrid>
'@ 1150 700
$Window = $w.Window; $ui = $w.UI
Initialize-TkJobs $ui.StatusText $ui.Busy
$Rows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]
$ui.Grid.ItemsSource = $Rows
$script:Loading = $false

$Collect = {
  function Get-Exe([string]$cmd) {
    if (-not $cmd) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
    if ($c -match '^"([^"]+)"') { return $Matches[1] }
    if ($c -match '^(.+?\.exe)\b') { return $Matches[1] }
    ($c -split ' ')[0]
  }
  function Get-Pub([string]$exe) { try { if ($exe -and (Test-Path -LiteralPath $exe)) { (Get-Item -LiteralPath $exe).VersionInfo.CompanyName } } catch { } }
  function Get-On([string]$key, [string]$name) { try { $v = (Get-ItemProperty -LiteralPath $key -Name $name -ErrorAction Stop).$name; -not ($v[0] -band 1) } catch { $true } }

  $Sync.Status = 'Reading startup programs...'
  $items = New-Object System.Collections.Generic.List[object]
  $runs = @(
    @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Where = 'this user' },
    @{ Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Where = 'all users' },
    @{ Key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'; Where = 'all users' })
  foreach ($r in $runs) {
    if (-not (Test-Path $r.Key)) { continue }
    $k = Get-Item $r.Key
    foreach ($n in $k.GetValueNames()) {
      if (-not $n) { continue }
      $cmd = [string]$k.GetValue($n); $exe = Get-Exe $cmd
      $items.Add([pscustomobject]@{ Name = $n; Kind = 'Registry'; Command = $cmd; Exe = $exe; Publisher = (Get-Pub $exe); Enabled = (Get-On $r.Appr $n); Approved = $r.Appr; ValueName = $n })
    }
  }
  $sh = New-Object -ComObject WScript.Shell
  foreach ($f in @(@{ Dir = [Environment]::GetFolderPath('Startup'); Appr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder' }, @{ Dir = [Environment]::GetFolderPath('CommonStartup'); Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder' })) {
    foreach ($file in Get-ChildItem -LiteralPath $f.Dir -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini') {
      $target = $file.FullName; if ($file.Extension -eq '.lnk') { try { $target = $sh.CreateShortcut($file.FullName).TargetPath } catch { } }
      $items.Add([pscustomobject]@{ Name = $file.BaseName; Kind = 'Startup folder'; Command = $target; Exe = $target; Publisher = (Get-Pub $target); Enabled = (Get-On $f.Appr $file.Name); Approved = $f.Appr; ValueName = $file.Name })
    }
  }
  $Sync.Status = 'Reading scheduled tasks that run at sign-in...'
  foreach ($t in Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.TaskPath -ne '\PC Toolkit\' }) {
    if (-not ($t.Triggers | Where-Object { $_.CimClass.CimClassName -in 'MSFT_TaskLogonTrigger', 'MSFT_TaskBootTrigger' })) { continue }
    $a = $t.Actions | Select-Object -First 1; $exe = [Environment]::ExpandEnvironmentVariables([string]$a.Execute).Trim('"')
    $items.Add([pscustomobject]@{ Name = $t.TaskName; Kind = 'Scheduled task'; Command = "$($a.Execute) $($a.Arguments)".Trim(); Exe = $exe; Publisher = $(if ($p = Get-Pub $exe) { $p } elseif ($t.Author -and $t.Author -notmatch '^(Administrator|NT AUTHORITY|S-1-)') { $t.Author } else { '' }); Enabled = ($t.State -ne 'Disabled'); TaskPath = $t.TaskPath; TaskName = $t.TaskName })
  }
  $Sync.Status = 'Reading background services...'
  $managed = @(Get-TkSetting 'StartupManagedServices' @())
  foreach ($s in Get-CimInstance Win32_Service) {
    $path = [string]$s.PathName
    if (-not $path -or $path -match '(?i)\\Windows\\(System32|SysWOW64)\\svchost\.exe' -or $path -match '(?i)^"?[A-Z]:\\Windows\\') { continue }
    if ($s.StartMode -ne 'Auto' -and $s.Name -notin $managed) { continue }
    $exe = Get-Exe $path
    $items.Add([pscustomobject]@{ Name = $s.DisplayName; Kind = 'Service'; Command = $path; Exe = $exe; Publisher = (Get-Pub $exe); Enabled = ($s.StartMode -eq 'Auto'); ServiceName = $s.Name; Running = ($s.State -eq 'Running') })
  }
  $Sync.Status = 'Reading boot performance log...'
  $boot = $null; $slow = @{}
  try {
    $e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction Stop
    $d = @{}; ([xml]$e.ToXml()).Event.EventData.Data | ForEach-Object { $d[$_.Name] = $_.'#text' }
    $boot = [pscustomobject]@{ When = $e.TimeCreated; TotalMs = [int]$d['BootTime']; MainMs = [int]$d['MainPathBootTime']; PostMs = [int]$d['BootPostBootTime'] }
  } catch { }
  try {
    foreach ($e in Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 101; StartTime = (Get-Date).AddDays(-90) } -ErrorAction Stop) {
      $d = @{}; ([xml]$e.ToXml()).Event.EventData.Data | ForEach-Object { $d[$_.Name] = $_.'#text' }
      $fn = ([string]$d['FileName']).ToLowerInvariant(); if ($fn) { $slow[$fn] = 1 + [int]$slow[$fn] }
    }
  } catch { }
  foreach ($i in $items) { $leaf = if ($i.Exe) { [IO.Path]::GetFileName($i.Exe).ToLowerInvariant() } else { '' }; $i | Add-Member Slow ([int]$slow[$leaf]) }
  [pscustomobject]@{ Items = $items.ToArray(); Boot = $boot }
}

function Show-Items($res) {
  $script:Loading = $true
  $Rows.Clear()
  foreach ($i in @($res.Items | Sort-Object { $_.Kind -eq 'Service' }, { -not $_.Enabled }, Name)) {
    $row = New-Object TkRow -Property @{ Name = $i.Name; Kind = $i.Kind; Publisher = $i.Publisher; Detail = $i.Command; Enabled = [bool]$i.Enabled; Tag = $i
      Value1 = $(if ($i.Slow) { "$($i.Slow) in 90 days" } else { '' }); Status = $(if ($i.Enabled) { 'Starts with Windows' } else { 'Off' }) }
    $row.Add_PropertyChanged({ param($s, $e) if ($e.PropertyName -eq 'Enabled' -and -not $script:Loading) { Set-RowState $s } })
    $Rows.Add($row)
  }
  $script:Loading = $false
  if ($res.Boot) {
    $b = $res.Boot
    $ui.BootInfo.Text = "Last start-up ({0:d MMM, HH:mm}): {1:N1} s in total - {2:N1} s until the desktop appeared, then {3:N1} s for start-up apps to finish loading." -f $b.When, ($b.TotalMs / 1000), ($b.MainMs / 1000), ($b.PostMs / 1000)
  } else { $ui.BootInfo.Text = 'Windows has not recorded a start-up time yet (its boot performance log is empty or switched off).' }
  Update-View
}

function Update-View {
  $v = [Windows.Data.CollectionViewSource]::GetDefaultView($Rows)
  $v.Filter = [Predicate[object]] { param($r) $ui.ShowServices.IsChecked -or $r.Kind -ne 'Service' }
  $on = @($Rows | Where-Object { $_.Enabled -and $_.Kind -ne 'Service' }).Count
  $ui.StatusText.Text = "$on program(s) start with Windows. Untick anything you don't need running all the time."
}

function Set-RowState($row) {
  $i = $row.Tag; $on = [bool]$row.Enabled
  if ($i.Kind -eq 'Service' -and -not $on) {
    if ((Show-TkMessage $Window "Stop '$($i.Name)' from starting automatically?`n`nIt will be set to 'Manual': it can still start when something needs it. Some services are needed by their app (for example zapret, VPNs, mouse/RGB software)." 'Background service' 'OKCancel' 'Warning') -ne 'OK') {
      $script:Loading = $true; $row.Enabled = $true; $script:Loading = $false; return
    }
    $m = @(Get-TkSetting 'StartupManagedServices' @()); if ($i.ServiceName -notin $m) { Save-TkSetting 'StartupManagedServices' (@($m) + $i.ServiceName) }
  }
  try {
    Set-TkStartupState $i $on
    $row.Status = if ($on) { 'Starts with Windows' } else { 'Off' }
    $undo = @{ Type = 'startup'; Kind = $i.Kind; Approved = $i.Approved; ValueName = $i.ValueName; TaskPath = $i.TaskPath; TaskName = $i.TaskName; ServiceName = $i.ServiceName; Restore = (-not $on) }
    Write-TkHistory 'Startup Manager' $(if ($on) { 'Startup item turned on' } else { 'Startup item turned off' }) $i.Name $undo
    $ui.StatusText.Text = "$($i.Name): $(if ($on) { 'will start with Windows again' } else { 'will no longer start with Windows' }). Takes effect next time you sign in."
  } catch {
    $script:Loading = $true; $row.Enabled = -not $on; $script:Loading = $false
    $ui.StatusText.Text = "Could not change $($i.Name): $($_.Exception.Message)"
  }
}

$ui.ShowServices.Add_Click({ Update-View })
$Window.Add_ContentRendered({ Start-TkJob $Collect -Load 'Core.ps1' -OnDone { param($out, $err) if ($out) { Show-Items $out[0] } } })
$Window.Add_Closing({ Stop-TkJobs })
Register-TkSelfTest $Window 'startup' $null { $Rows.Count -gt 0 }
[void]$Window.ShowDialog()

