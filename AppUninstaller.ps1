# PC Toolkit - App Uninstaller: installed programs with size and last use; uninstall several in a row, then clear leftovers.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')

$w = New-TkToolWindow 'App Uninstaller' 'Every installed program with its size and when you last used it. Tick several and uninstall them one after another, then remove the folders they leave behind.' @'
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
      <TextBlock Text="Search:" VerticalAlignment="Center" Margin="0,0,8,0"/>
      <TextBox x:Name="Search" Width="260"/>
      <CheckBox x:Name="Quiet" Content="Silent uninstall where the app supports it" Margin="16,0,0,0"/>
      <TextBlock/>
    </DockPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Button x:Name="BtnUninstall" Content="Uninstall ticked" IsEnabled="False"/>
      <Button x:Name="BtnRefresh" Content="Refresh" Style="{StaticResource Ghost}"/>
      <Button x:Name="BtnLeftDel" Content="Remove ticked leftovers" Style="{StaticResource Ghost}" IsEnabled="False"/>
      <TextBlock x:Name="Summary" VerticalAlignment="Center" Margin="8,0,0,0" Foreground="#BBB"/>
    </DockPanel>
    <TabControl x:Name="Tabs">
      <TabItem Header="Programs">
        <DataGrid x:Name="Grid">
          <DataGrid.Columns>
            <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
              <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center" Margin="0"/>
            </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
            <DataGridTextColumn Header="Program" Binding="{Binding Name}" Width="280" IsReadOnly="True"/>
            <DataGridTextColumn Header="Publisher" Binding="{Binding Publisher}" Width="180" IsReadOnly="True"/>
            <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="90" IsReadOnly="True"/>
            <DataGridTextColumn Header="Installed" Binding="{Binding Date}" Width="95" IsReadOnly="True"/>
            <DataGridTextColumn Header="Last used" Binding="{Binding Value1}" Width="110" IsReadOnly="True"/>
            <DataGridTextColumn Header="Version" Binding="{Binding Version}" Width="110" IsReadOnly="True"/>
            <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="*" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
      </TabItem>
      <TabItem Header="Store apps">
        <DataGrid x:Name="GridStore">
          <DataGrid.Columns>
            <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
              <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
            </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
            <DataGridTextColumn Header="App" Binding="{Binding Name}" Width="330" IsReadOnly="True"/>
            <DataGridTextColumn Header="Publisher" Binding="{Binding Publisher}" Width="260" IsReadOnly="True"/>
            <DataGridTextColumn Header="Version" Binding="{Binding Version}" Width="150" IsReadOnly="True"/>
            <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="250" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
      </TabItem>
      <TabItem Header="Leftovers">
        <DataGrid x:Name="GridLeft">
          <DataGrid.Columns>
            <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
              <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
            </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
            <DataGridTextColumn Header="Left behind by" Binding="{Binding Name}" Width="230" IsReadOnly="True"/>
            <DataGridTextColumn Header="Folder" Binding="{Binding Path}" Width="560" IsReadOnly="True"/>
            <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
      </TabItem>
    </TabControl>
'@ 1180 760
$Window = $w.Window; $ui = $w.UI
Initialize-TkJobs $ui.StatusText $ui.Busy
$Apps = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.Grid.ItemsSource = $Apps
$Store = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridStore.ItemsSource = $Store
$Left = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridLeft.ItemsSource = $Left
$Protected = 'Microsoft Visual C\+\+|\.NET (Runtime|Framework|Desktop Runtime)|ASP\.NET Core|WebView2 Runtime|DirectX|Windows Software Development Kit|Microsoft Update Health|Windows SDK|NVIDIA Graphics Driver|NVIDIA HD Audio|NVIDIA PhysX|AMD Chipset|Realtek (High Definition )?Audio Driver'

$ListApps = {
  $Sync.Status = 'Reading installed programs...'
  $pf = @{}; Get-ChildItem "$env:SystemRoot\Prefetch\*.pf" -ErrorAction SilentlyContinue | ForEach-Object { $k = ($_.Name -replace '-[0-9A-F]{8}\.pf$', '').ToUpperInvariant(); if (-not $pf[$k] -or $pf[$k] -lt $_.LastWriteTime) { $pf[$k] = $_.LastWriteTime } }
  $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
  $seen = @{}
  $list = foreach ($e in Get-ItemProperty $keys -ErrorAction SilentlyContinue) {
    if (-not $e.DisplayName -or -not $e.UninstallString -or $e.SystemComponent -eq 1 -or $e.ParentKeyName -or $e.ReleaseType -in 'Update', 'Hotfix', 'Security Update') { continue }
    $id = "$($e.DisplayName)|$($e.DisplayVersion)"; if ($seen[$id]) { continue }; $seen[$id] = 1
    $loc = [string]$e.InstallLocation; if (-not $loc -and $e.DisplayIcon) { $ic = ([string]$e.DisplayIcon -split ',')[0].Trim('"'); if ($ic -and (Test-Path -LiteralPath $ic -PathType Leaf)) { $loc = Split-Path $ic -Parent } }
    $loc = $loc.Trim('"').TrimEnd('\')
    $size = 0L
    if ($e.EstimatedSize) { $size = [long]$e.EstimatedSize * 1KB } elseif ($loc -and (Test-Path -LiteralPath $loc) -and -not (Test-TkProtectedPath $loc)) { $Sync.Status = "Measuring $($e.DisplayName)..."; $size = [TkFs]::FolderSize($loc) }
    $last = $null
    if ($loc -and (Test-Path -LiteralPath $loc) -and -not (Test-TkProtectedPath $loc) -and $pf.Count) {
      foreach ($x in Get-ChildItem -LiteralPath $loc -Filter *.exe -File -ErrorAction SilentlyContinue) { $t = $pf[$x.Name.ToUpperInvariant()]; if ($t -and (-not $last -or $t -gt $last)) { $last = $t } }
    }
    $date = if ($e.InstallDate -match '^\d{8}$') { [datetime]::ParseExact($e.InstallDate, 'yyyyMMdd', $null).ToString('yyyy-MM-dd') } else { '' }
    [pscustomobject]@{ Name = $e.DisplayName; Publisher = $e.Publisher; Version = $e.DisplayVersion; Size = $size; Installed = $date; LastUsed = $last; Location = $loc
      Uninstall = $e.UninstallString; Quiet = $e.QuietUninstallString; Key = $e.PSPath }
  }
  $Sync.Status = 'Reading Store apps...'
  $store = foreach ($p in Get-AppxPackage -ErrorAction SilentlyContinue) {
    if ($p.IsFramework -or $p.NonRemovable -or $p.SignatureKind -eq 'System' -or $p.IsResourcePackage) { continue }
    $disp = $p.Name; try { $m = Get-AppxPackageManifest $p; $dn = [string]$m.Package.Properties.DisplayName; if ($dn -and $dn -notlike 'ms-resource:*') { $disp = $dn } } catch { }
    [pscustomobject]@{ Name = $disp; Publisher = ($p.Publisher -replace '^CN=([^,]+).*', '$1'); Version = $p.Version; Full = $p.PackageFullName }
  }
  [pscustomobject]@{ Apps = @($list); Store = @($store); Prefetch = ($pf.Count -gt 0) }
}

function Load-All {
  $Apps.Clear(); $Store.Clear()
  Start-TkJob $ListApps -OnDone {
    param($out, $err)
    $r = $out | Select-Object -Last 1
    foreach ($a in $r.Apps | Sort-Object Size -Descending) {
      $prot = $a.Name -match $Protected
      $lu = if ($a.LastUsed) { $days = ((Get-Date) - $a.LastUsed).Days; if ($days -le 0) { 'today' } elseif ($days -lt 60) { "$days days ago" } else { $a.LastUsed.ToString('yyyy-MM-dd') } } elseif ($r.Prefetch) { 'not recently' } else { 'unknown' }
      $row = New-Object TkRow -Property @{ Name = $a.Name; Publisher = $a.Publisher; Version = $a.Version; Size = $a.Size; SizeText = $(if ($a.Size) { Format-TkSize $a.Size } else { '' }); Date = $a.Installed
        Value1 = $lu; CanSelect = -not $prot; Status = $(if ($prot) { 'Shared runtime/driver - other apps need it' } else { '' }); Tag = $a }
      $row.Add_PropertyChanged({ Update-Summary }); $Apps.Add($row)
    }
    foreach ($s in $r.Store | Sort-Object Name) { $row = New-Object TkRow -Property @{ Name = $s.Name; Publisher = $s.Publisher; Version = $s.Version; Tag = $s }; $row.Add_PropertyChanged({ Update-Summary }); $Store.Add($row) }
    $ui.StatusText.Text = "$($Apps.Count) programs and $($Store.Count) Store apps.$(if (-not $r.Prefetch) { ' (Last-used dates are unavailable: Windows Prefetch is switched off on this PC.)' })"
    Update-Filter; Update-Summary
  }
}
function Update-Filter { foreach ($g in $ui.Grid, $ui.GridStore) { $v = [Windows.Data.CollectionViewSource]::GetDefaultView($g.ItemsSource); $v.Filter = [Predicate[object]] { param($r) -not $ui.Search.Text -or "$($r.Name) $($r.Publisher)".IndexOf($ui.Search.Text, [StringComparison]::OrdinalIgnoreCase) -ge 0 } } }
function Update-Summary {
  $a = @($Apps | Where-Object Selected); $s = @($Store | Where-Object Selected)
  $ui.Summary.Text = "  $($a.Count + $s.Count) ticked$(if ($a) { ', ' + (Format-TkSize (($a | Measure-Object Size -Sum).Sum)) })"
  $ui.BtnUninstall.IsEnabled = ($a.Count + $s.Count) -gt 0 -and -not (Test-TkBusy)
  $ui.BtnLeftDel.IsEnabled = [bool]($Left | Where-Object Selected)
}
$ui.Search.Add_TextChanged({ Update-Filter })

$ui.BtnUninstall.Add_Click({
  $a = @($Apps | Where-Object Selected | ForEach-Object Tag); $s = @($Store | Where-Object Selected | ForEach-Object Tag)
  $names = (@($a.Name) + @($s.Name) | Where-Object { $_ }) -join "`n- "
  if ((Show-TkMessage $Window "Uninstall these one after another?`n`n- $names`n`nEach program's own uninstaller opens - follow its steps." 'Uninstall' 'OKCancel' 'Question') -ne 'OK') { return }
  $ui.BtnUninstall.IsEnabled = $false
  Start-TkJob {
    param($Apps, $Store, $Quiet)
    $res = New-Object System.Collections.Generic.List[object]
    foreach ($a in $Apps) {
      $Sync.Status = "Uninstalling $($a.Name) - follow its window..."
      try {
        $cmd = if ($Quiet -and $a.Quiet) { $a.Quiet } else { $a.Uninstall }
        $cmd = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
        if ($cmd -match '(?i)msiexec(\.exe)?\s+/[IX]\s*(\{[0-9A-F-]+\})') { $exe = 'msiexec.exe'; $argl = "/x $($Matches[2])" + $(if ($Quiet) { ' /qb /norestart' } else { '' }) }
        elseif ($cmd -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $argl = $Matches[2] }
        elseif ($cmd -match '^(.+?\.exe)\s*(.*)$') { $exe = $Matches[1]; $argl = $Matches[2] }
        else { $exe = $cmd; $argl = '' }
        $p = if ($argl) { Start-Process $exe -ArgumentList $argl -PassThru -Wait } else { Start-Process $exe -PassThru -Wait }
        Start-Sleep 2
        $gone = -not (Test-Path -LiteralPath $a.Key)
        $res.Add([pscustomobject]@{ Name = $a.Name; Ok = $gone; Note = $(if ($gone) { 'Uninstalled' } else { "Still installed (uninstaller exit code $($p.ExitCode) - it may have been cancelled or needs a restart)" }); Location = $a.Location; Publisher = $a.Publisher })
      } catch { $res.Add([pscustomobject]@{ Name = $a.Name; Ok = $false; Note = $_.Exception.Message; Location = $a.Location; Publisher = $a.Publisher }) }
    }
    foreach ($s in $Store) {
      $Sync.Status = "Removing $($s.Name)..."
      try { Remove-AppxPackage -Package $s.Full -ErrorAction Stop; $res.Add([pscustomobject]@{ Name = $s.Name; Ok = $true; Note = 'Removed' }) } catch { $res.Add([pscustomobject]@{ Name = $s.Name; Ok = $false; Note = $_.Exception.Message }) }
    }
    # leftover folders of programs that are gone
    $Sync.Status = 'Looking for leftover folders...'
    $left = New-Object System.Collections.Generic.List[object]
    foreach ($r in $res | Where-Object { $_.Ok -and $_.PSObject.Properties['Location'] }) {
      $cands = @($r.Location)
      foreach ($base in $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA) { $cands += Join-Path $base $r.Name; if ($r.Publisher) { $cands += Join-Path (Join-Path $base $r.Publisher) $r.Name } }
      $still = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | ForEach-Object { ([string]$_.InstallLocation).Trim('"').TrimEnd('\') } | Where-Object { $_ })
      foreach ($c in $cands | Where-Object { $_ } | Select-Object -Unique) {
        if ($c -match '(?i)\\Common Files$' -or ($still | Where-Object { $_ -eq $c -or $_.StartsWith($c + '\', [StringComparison]::OrdinalIgnoreCase) })) { continue }
        if ((Test-Path -LiteralPath $c -PathType Container) -and -not (Test-TkProtectedPath $c)) { $left.Add([pscustomobject]@{ App = $r.Name; Path = $c; Size = [TkFs]::FolderSize($c) }) }
      }
    }
    $done = @($res | Where-Object Ok)
    if ($done) { Write-TkHistory 'App Uninstaller' 'Uninstalled programs' (($done.Name) -join ', ') $null }
    [pscustomobject]@{ Results = $res.ToArray(); Left = $left.ToArray() }
  } -Params @{ Apps = $a; Store = $s; Quiet = [bool]$ui.Quiet.IsChecked } -OnDone {
    param($out, $err)
    $r = $out | Select-Object -Last 1; if (-not $r) { return }
    foreach ($l in $r.Left) { $row = New-Object TkRow -Property @{ Name = $l.App; Path = $l.Path; Size = $l.Size; SizeText = (Format-TkSize $l.Size); Selected = $false }; $row.Add_PropertyChanged({ Update-Summary }); $Left.Add($row) }
    $msg = ($r.Results | ForEach-Object { "$(if ($_.Ok) { 'OK' } else { 'NOT DONE' }) - $($_.Name): $($_.Note)" }) -join "`n"
    if ($r.Left) { $msg += "`n`n$($r.Left.Count) leftover folder(s) found - see the Leftovers tab." }
    Show-TkMessage $Window $msg 'Uninstall finished' | Out-Null
    if ($r.Left) { $ui.Tabs.SelectedIndex = 2 }
    Load-All
  }
})

$ui.BtnLeftDel.Add_Click({
  $sel = @($Left | Where-Object Selected); if (-not $sel) { return }
  if ((Show-TkMessage $Window "Move $($sel.Count) leftover folder(s) to the Recycle Bin?`n`n$(($sel.Path) -join "`n")" 'Remove leftovers' 'OKCancel' 'Question') -ne 'OK') { return }
  foreach ($r in $sel) { try { Move-TkToRecycleBin $r.Path; [void]$Left.Remove($r) } catch { $r.Status = $_.Exception.Message } }
  Write-TkHistory 'App Uninstaller' 'Removed leftover folders' (($sel.Path) -join '; ') $null
  Update-Summary
})
$ui.BtnRefresh.Add_Click({ Load-All })

$Window.Add_ContentRendered({ Load-All })
$Window.Add_Closing({ Stop-TkJobs })
Register-TkSelfTest $Window 'apps' $ui.Tabs { $Apps.Count -gt 0 }
[void]$Window.ShowDialog()

