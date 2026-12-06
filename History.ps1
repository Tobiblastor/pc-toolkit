# PC Toolkit - Activity History: everything the toolkit changed, with Undo where possible.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')

$w = New-TkToolWindow 'Activity History' 'Every change PC Toolkit made, newest first. Moves, startup, DNS and game route changes can be undone here.' @'
    <DockPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Button x:Name="BtnUndo" Content="Undo selected" IsEnabled="False"/>
      <Button x:Name="BtnLogs" Content="Open logs folder" Style="{StaticResource Ghost}"/>
      <TextBlock/>
    </DockPanel>
    <DataGrid x:Name="Grid" SelectionMode="Single">
      <DataGrid.Columns>
        <DataGridTextColumn Header="When" Binding="{Binding Date}" Width="150" IsReadOnly="True"/>
        <DataGridTextColumn Header="Tool" Binding="{Binding Group}" Width="140" IsReadOnly="True"/>
        <DataGridTextColumn Header="What happened" Binding="{Binding Name}" Width="200" IsReadOnly="True"/>
        <DataGridTextColumn Header="Undo" Binding="{Binding Status}" Width="110" IsReadOnly="True"/>
        <DataGridTextColumn Header="Details" Binding="{Binding Detail}" Width="*" IsReadOnly="True"/>
      </DataGrid.Columns>
    </DataGrid>
'@ 1100 680
$Window = $w.Window; $ui = $w.UI
$Rows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.Grid.ItemsSource = $Rows
$HistFile = Join-Path $script:TkLogs 'history.jsonl'

function Read-History { if (Test-Path $HistFile) { @(Get-Content $HistFile -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { try { $_ | ConvertFrom-Json } catch { } }) } else { @() } }
function Load-History {
  $Rows.Clear()
  $all = @(Read-History); if ($all.Count) { [array]::Reverse($all) }
  foreach ($h in $all) {
    $can = $h.Undo -and $h.Undo.Type -in 'organize', 'startup', 'dns', 'route'
    $Rows.Add((New-Object TkRow -Property @{ Date = $h.Time; Group = $h.Tool; Name = $h.Action; Detail = $h.Detail; Tag = $h
      Status = $(if ($h.Undone) { 'Undone' } elseif ($can) { 'Can undo' } else { '' }) }))
  }
  $ui.StatusText.Text = "$($Rows.Count) recorded change(s)."
}
function Set-Undone([string]$Id) {
  $lines = Get-Content $HistFile -Encoding UTF8
  $out = foreach ($l in $lines) { if ($l -and $l.Contains($Id)) { $o = $l | ConvertFrom-Json; $o.Undone = $true; $o | ConvertTo-Json -Compress -Depth 8 } else { $l } }
  Set-Content $HistFile $out -Encoding UTF8
}

$ui.Grid.Add_SelectionChanged({ $r = $ui.Grid.SelectedItem; $ui.BtnUndo.IsEnabled = [bool]($r -and $r.Status -eq 'Can undo') })
$ui.BtnUndo.Add_Click({
  $r = $ui.Grid.SelectedItem; if (-not $r) { return }; $h = $r.Tag; $u = $h.Undo
  if ((Show-TkMessage $Window "Undo this change?`n`n$($h.Action): $($h.Detail)" 'Undo' 'OKCancel' 'Question') -ne 'OK') { return }
  try {
    $msg = switch ($u.Type) {
      'organize' {
        if (-not (Test-Path -LiteralPath $u.Log)) {
          if (Test-Path -LiteralPath "$($u.Log).undone") { Set-Undone $h.Id; Load-History; $ui.StatusText.Text = 'That organize was already undone in File Organizer.'; return }
          throw "The move log is missing ($($u.Log))."
        }
        $res = Undo-TkOrganizeLog $u.Log
        "$($res.Back) file(s) moved back$(if ($res.Skipped) { "; $($res.Skipped) skipped (moved or renamed since)" })."
      }
      'startup' { Set-TkStartupState $u ([bool]$u.Restore); "Startup item set back to: $(if ($u.Restore) { 'on' } else { 'off' })." }
      'route' {
        if (Test-TkValorantRunning) { throw 'Close Valorant first - routes are only changed while the game is closed.' }
        Remove-TkGamePin $u.Prefix; "Game traffic for $($u.Prefix) uses your normal connection again."
      }
      'dns' { Set-TkDns ([int]$u.IfIndex) $u.Servers; "DNS set back to: $(if ($u.Servers -eq 'dhcp' -or -not $u.Servers) { 'automatic' } else { $u.Servers -join ', ' })." }
    }
    Set-Undone $h.Id
    Write-TkHistory 'Activity History' "Undid: $($h.Action)" $h.Detail $null
    Load-History
    $ui.StatusText.Text = $msg
  } catch { Show-TkMessage $Window "Could not undo: $($_.Exception.Message)" 'Undo' 'OK' 'Error' | Out-Null }
})
$ui.BtnLogs.Add_Click({ New-Item -ItemType Directory -Force $script:TkLogs | Out-Null; Start-Process explorer.exe $script:TkLogs })

Load-History
Register-TkSelfTest $Window 'history'
[void]$Window.ShowDialog()

