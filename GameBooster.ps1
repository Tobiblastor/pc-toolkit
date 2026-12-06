# PC Toolkit - Game Mode Booster: one button before gaming, one after. Never touches games or anti-cheat.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')

$w = New-TkToolWindow 'Game Mode Booster' 'Closes the background apps you choose, switches to the high-performance power plan and frees cached memory. End Game Mode puts everything back. Games and anti-cheat are never touched.' @'
    <Border DockPanel.Dock="Top" Style="{StaticResource Card}" Margin="0,0,0,10" Padding="18">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnStart" Content="Start Game Mode" Padding="22,10" FontSize="14"/>
          <Button x:Name="BtnStop" Content="End Game Mode" Style="{StaticResource Ghost}" Padding="22,10" FontSize="14"/>
        </StackPanel>
        <StackPanel>
          <TextBlock x:Name="ModeText" FontSize="22" FontWeight="SemiBold"/>
          <TextBlock x:Name="RamText" Foreground="#BBB" Margin="0,4,0,0"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,10">
      <CheckBox x:Name="OptPower" Content="Switch to High performance power plan" IsChecked="True"/>
      <CheckBox x:Name="OptPurge" Content="Free cached (standby) memory" IsChecked="True"/>
      <CheckBox x:Name="OptReopen" Content="Reopen closed apps when Game Mode ends" IsChecked="True"/>
    </StackPanel>
    <TextBlock DockPanel.Dock="Top" Text="Apps to close when Game Mode starts (your choice is remembered):" Margin="0,0,0,6" Foreground="#DDD"/>
    <DataGrid x:Name="Grid">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="Close" Width="52"><DataGridTemplateColumn.CellTemplate><DataTemplate>
          <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
        </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
        <DataGridTextColumn Header="App" Binding="{Binding Name}" Width="240" IsReadOnly="True"/>
        <DataGridTextColumn Header="Process" Binding="{Binding Kind}" Width="170" IsReadOnly="True"/>
        <DataGridTextColumn Header="Memory" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
        <DataGridTextColumn Header="Note" Binding="{Binding Status}" Width="*" IsReadOnly="True"/>
      </DataGrid.Columns>
    </DataGrid>
'@ 1050 700
$Window = $w.Window; $ui = $w.UI
Initialize-TkJobs $ui.StatusText $ui.Busy
$Rows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]
$ui.Grid.ItemsSource = $Rows
$Suggest = @{ 'OneDrive' = 'Syncs files in the background'; 'msedge' = 'Edge often keeps running in the background'; 'DriverBooster' = 'Driver Booster - scans and pop-ups'; 'ScanWinUpd' = 'IObit background updater'
  'CapCut' = 'Video editor'; 'Spotify' = 'Music - untick if you listen while playing'; 'Teams' = 'Chat app'; 'ms-teams' = 'Chat app'; 'EpicGamesLauncher' = 'Game launcher'; 'EADesktop' = 'Game launcher'; 'Overwolf' = 'Overlay app' }
$PreTick = 'OneDrive', 'DriverBooster', 'ScanWinUpd', 'msedge', 'CapCut'

function Load-Apps {
  $Rows.Clear()
  $saved = @(Get-TkSetting 'GameModeApps' $PreTick)
  $sess = [Diagnostics.Process]::GetCurrentProcess().SessionId
  $groups = Get-Process | Where-Object { $_.SessionId -eq $sess -and $_.Path -and $_.Path -notlike "$env:SystemRoot\*" -and $_.ProcessName -notin $script:TkNeverClose -and $_.Id -ne $PID } | Group-Object ProcessName
  $seen = @{}
  foreach ($g in $groups | Sort-Object { ($_.Group | Measure-Object WorkingSet64 -Sum).Sum } -Descending) {
    $p = $g.Group[0]; $mem = ($g.Group | Measure-Object WorkingSet64 -Sum).Sum
    $desc = try { $p.MainModule.FileVersionInfo.FileDescription } catch { '' }; if (-not $desc) { $desc = $g.Name }
    $row = New-Object TkRow -Property @{ Name = $desc; Kind = "$($g.Name).exe"; Size = $mem; SizeText = (Format-TkSize $mem); Selected = ($g.Name -in $saved); Status = [string]$Suggest[$g.Name]; Tag = $g.Name }
    $row.Add_PropertyChanged({ Save-Choice }); $Rows.Add($row); $seen[$g.Name] = 1
  }
  foreach ($n in $saved) { if (-not $seen[$n]) { $row = New-Object TkRow -Property @{ Name = $n; Kind = "$n.exe"; SizeText = '-'; Selected = $true; Status = 'Not running right now'; Tag = $n }; $row.Add_PropertyChanged({ Save-Choice }); $Rows.Add($row) } }
}
function Save-Choice { Save-TkSetting 'GameModeApps' @($Rows | Where-Object Selected | ForEach-Object Tag) }

function Update-Mode {
  $st = Get-TkSetting 'GameModeState'
  $on = $st -and $st.Active
  $ui.ModeText.Text = if ($on) { 'Game Mode is ON' } else { 'Game Mode is off' }
  $ui.ModeText.Foreground = if ($on) { '#FF5A66' } else { '#EEE' }
  $ui.BtnStart.IsEnabled = -not $on; $ui.BtnStop.IsEnabled = [bool]$on
  $os = Get-CimInstance Win32_OperatingSystem
  $ui.RamText.Text = 'RAM: {0} available of {1}  |  Power plan: {2}' -f (Format-TkSize ($os.FreePhysicalMemory * 1KB)), (Format-TkSize ($os.TotalVisibleMemorySize * 1KB)), ((powercfg /getactivescheme) -replace '.*\((.*)\).*', '$1')
}

$ui.BtnStart.Add_Click({
  $apps = @($Rows | Where-Object Selected | ForEach-Object Tag)
  $ui.BtnStart.IsEnabled = $false
  Start-TkJob { param($Apps, $Power, $Purge) $Sync.Status = 'Starting Game Mode...'; Start-TkGameMode $Apps $Power $Purge } -Load 'Core.ps1' -Params @{ Apps = [string[]]$apps; Power = [bool]$ui.OptPower.IsChecked; Purge = [bool]$ui.OptPurge.IsChecked } -OnDone {
    param($out, $err)
    $s = $out | Select-Object -Last 1
    if ($s) { $ui.StatusText.Text = "Game Mode on. Closed: $(if ($s.Closed) { ($s.Closed.Name -join ', ') } else { 'nothing' }). Freed about $($s.FreedMB) MB of RAM." }
    Update-Mode; Load-Apps
  }
})
$ui.BtnStop.Add_Click({
  Start-TkJob { param($Reopen) $Sync.Status = 'Ending Game Mode...'; Stop-TkGameMode $Reopen } -Load 'Core.ps1' -Params @{ Reopen = [bool]$ui.OptReopen.IsChecked } -OnDone {
    param($out, $err)
    $s = $out | Select-Object -Last 1
    if ($s) { $ui.StatusText.Text = "Game Mode off. Power plan restored: $($s.PowerRestored). Reopened: $(if ($s.Reopened) { $s.Reopened -join ', ' } else { 'nothing' })." }
    Update-Mode; Load-Apps
  }
})

Load-Apps; Update-Mode
$ui.StatusText.Text = 'Tick the apps to close, then press Start Game Mode before you play.'
$Window.Add_Closing({ Stop-TkJobs })
Register-TkSelfTest $Window 'game'
[void]$Window.ShowDialog()
