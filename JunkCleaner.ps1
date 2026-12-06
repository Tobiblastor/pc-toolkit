# PC Toolkit - Junk Cleaner: finds temporary files and caches, shows how much each frees, deletes only what you tick.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')

$L = $env:LOCALAPPDATA; $R = $env:APPDATA
$Cats = @(
  @{ Id = 'usertemp'; Name = 'Temporary files (yours)'; Desc = 'Leftovers apps put in your Temp folder. Files newer than a day are kept.'; Paths = @("$env:TEMP\*"); Age = 1; On = $true }
  @{ Id = 'wintemp'; Name = 'Windows temporary files'; Desc = 'Windows'' own Temp folder. Files newer than a day are kept.'; Paths = @("$env:SystemRoot\Temp\*"); Age = 1; On = $true }
  @{ Id = 'wu'; Name = 'Windows Update leftovers'; Desc = 'Update files that were already installed.'; Paths = @("$env:SystemRoot\SoftwareDistribution\Download\*"); Age = 2; On = $true }
  @{ Id = 'do'; Name = 'Delivery Optimization cache'; Desc = 'Update pieces Windows keeps to share with other PCs.'; Special = 'do'; Paths = @("$env:SystemRoot\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache\*"); On = $true }
  @{ Id = 'dumps'; Name = 'Crash dumps and error reports'; Desc = 'Memory dumps and reports from programs or Windows that crashed.'; Paths = @("$env:SystemRoot\Minidump\*", "$env:SystemRoot\MEMORY.DMP", "$L\CrashDumps\*", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive\*", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue\*", "$L\Microsoft\Windows\WER\*"); On = $true }
  @{ Id = 'logs'; Name = 'Old Windows log files'; Desc = 'Setup and servicing logs older than a week.'; Paths = @("$env:SystemRoot\Logs\CBS\*.log", "$env:SystemRoot\Logs\CBS\*.cab", "$env:SystemRoot\Logs\DISM\*.log", "$env:SystemRoot\Logs\MoSetup\*.log"); Age = 7; On = $true }
  @{ Id = 'chrome'; Name = 'Chrome cache'; Desc = 'Cached web pages and images. You stay signed in; saved site data is not touched.'; Paths = @("$L\Google\Chrome\User Data\*\Cache\*", "$L\Google\Chrome\User Data\*\Code Cache\*", "$L\Google\Chrome\User Data\*\GPUCache\*"); Proc = 'chrome'; On = $true }
  @{ Id = 'edge'; Name = 'Edge cache'; Desc = 'Cached web pages and images. You stay signed in.'; Paths = @("$L\Microsoft\Edge\User Data\*\Cache\*", "$L\Microsoft\Edge\User Data\*\Code Cache\*", "$L\Microsoft\Edge\User Data\*\GPUCache\*"); Proc = 'msedge'; On = $true }
  @{ Id = 'firefox'; Name = 'Firefox cache'; Desc = 'Cached web pages and images. You stay signed in.'; Paths = @("$L\Mozilla\Firefox\Profiles\*\cache2\*"); Proc = 'firefox'; On = $true }
  @{ Id = 'discord'; Name = 'Discord cache'; Desc = 'Cached images and media from chats.'; Paths = @("$R\discord\Cache\*", "$R\discord\Code Cache\*", "$R\discord\GPUCache\*"); Proc = 'Discord'; On = $true }
  @{ Id = 'capcut'; Name = 'CapCut cache'; Desc = 'Preview and smart-crop cache. Your projects and drafts are not touched.'; Paths = @("$L\CapCut\User Data\Cache\*"); Proc = 'CapCut'; On = $true }
  @{ Id = 'shader'; Name = 'Graphics shader caches'; Desc = 'NVIDIA/AMD/DirectX shader caches. Safe, but games rebuild them, so the first match after cleaning can stutter.'; Paths = @("$L\NVIDIA\DXCache\*", "$L\NVIDIA\GLCache\*", "$L\D3DSCache\*", "$L\AMD\DxCache\*", "$L\AMD\DxcCache\*", "$L\AMD\VkCache\*", "$env:ProgramData\NVIDIA Corporation\NV_Cache\*"); On = $false }
  @{ Id = 'thumbs'; Name = 'Thumbnail cache'; Desc = 'Picture previews Explorer rebuilds when needed. Files in use are skipped.'; Paths = @("$L\Microsoft\Windows\Explorer\thumbcache_*.db"); On = $false }
  @{ Id = 'tkdl'; Name = 'PC Toolkit downloads'; Desc = 'Driver installers downloaded by Driver Updates (kept so you can reinstall).'; Paths = @("$PSScriptRoot\Downloads\*"); On = $false }
  @{ Id = 'recycle'; Name = 'Recycle Bin'; Desc = 'Everything in the Recycle Bin on every drive. Cannot be undone.'; Special = 'recycle'; On = $false }
)

$w = New-TkToolWindow 'Junk Cleaner' 'Temporary files and caches that are safe to remove. Nothing is deleted until you press Clean.' @'
    <DockPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Button x:Name="BtnClean" Content="Clean selected" IsEnabled="False"/>
      <Button x:Name="BtnScan" Content="Scan again" Style="{StaticResource Ghost}"/>
      <TextBlock x:Name="Summary" VerticalAlignment="Center" FontSize="15" FontWeight="SemiBold" Margin="8,0,0,0"/>
    </DockPanel>
    <DataGrid x:Name="Grid">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
          <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center" Margin="0"/>
        </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
        <DataGridTextColumn Header="What" Binding="{Binding Name}" Width="220" IsReadOnly="True" FontWeight="SemiBold"/>
        <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Size" Width="100" IsReadOnly="True"/>
        <DataGridTextColumn Header="Files" Binding="{Binding Value1}" Width="80" IsReadOnly="True"/>
        <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="190" IsReadOnly="True"/>
        <DataGridTextColumn Header="Details" Binding="{Binding Detail}" Width="*" IsReadOnly="True"/>
      </DataGrid.Columns>
    </DataGrid>
'@ 1100 680
$Window = $w.Window; $ui = $w.UI
Initialize-TkJobs $ui.StatusText $ui.Busy
$Rows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]
$ui.Grid.ItemsSource = $Rows
foreach ($c in $Cats) {
  $r = New-Object TkRow -Property @{ Name = $c.Name; Detail = $c.Desc; Selected = $c.On; Status = 'Scanning...'; Tag = $c; SizeText = '...' }
  $r.Add_PropertyChanged({ param($s, $e) if ($e.PropertyName -eq 'Selected') { Update-Summary } }); $Rows.Add($r)
}

# shared by scan and clean jobs: lists the files of one category
$Enum = @'
function Get-JunkFiles($c) {
  $cut = if ($c.Age) { (Get-Date).AddDays(-$c.Age) } else { [datetime]::MaxValue }
  if ($c.Special -eq 'recycle') {
    foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' }) {
      Get-ChildItem -LiteralPath (Join-Path $d.RootDirectory.FullName '$Recycle.Bin') -Recurse -File -Force -ErrorAction SilentlyContinue
    }
    return
  }
  foreach ($pat in $c.Paths) {
    foreach ($it in Get-ChildItem -Path $pat -Force -ErrorAction SilentlyContinue) {
      if ($it.PSIsContainer) { Get-ChildItem -LiteralPath $it.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cut } }
      elseif ($it.LastWriteTime -lt $cut) { $it }
    }
  }
}
'@

function Start-Scan {
  foreach ($r in $Rows) { $r.Status = 'Scanning...'; $r.SizeText = '...' }
  $ui.BtnClean.IsEnabled = $false
  Start-TkJob ([scriptblock]::Create("param(`$Cats)`n" + $Enum + @'
foreach ($c in $Cats) {
  $Sync.Status = "Measuring: $($c.Name)..."
  $size = 0L; $n = 0
  foreach ($f in Get-JunkFiles $c) { $size += $f.Length; $n++ }
  $running = if ($c.Proc) { [bool](Get-Process -Name $c.Proc -ErrorAction SilentlyContinue) } else { $false }
  [pscustomobject]@{ Id = $c.Id; Size = $size; Count = $n; Running = $running }
}
$Sync.Status = 'Scan complete.'
'@)) -Params @{ Cats = $Cats } -OnDone {
    param($out, $err)
    foreach ($o in $out) {
      $r = $Rows | Where-Object { $_.Tag.Id -eq $o.Id }
      $r.Size = $o.Size; $r.SizeText = Format-TkSize $o.Size; $r.Value1 = '{0:N0}' -f $o.Count
      $r.Status = if ($o.Running) { "Close $($r.Tag.Proc) first to clean this" } elseif ($o.Size -eq 0) { 'Already clean' } else { 'Can be cleaned' }
      $r.CanSelect = -not $o.Running -and $o.Size -gt 0
      if (-not $r.CanSelect) { $r.Selected = $false }
    }
    $ui.Grid.Items.Refresh(); Update-Summary
    $ui.StatusText.Text = 'Scan complete. Tick what you want to remove, then press Clean selected.'
  }
}

function Update-Summary {
  $sel = @($Rows | Where-Object { $_.Selected -and $_.CanSelect })
  $sum = ($sel | Measure-Object Size -Sum).Sum
  $ui.Summary.Text = "Selected: $(Format-TkSize $sum)"
  $ui.BtnClean.IsEnabled = $sel.Count -gt 0 -and -not (Test-TkBusy)
}

$ui.BtnScan.Add_Click({ Start-Scan })
$ui.BtnClean.Add_Click({
  $sel = @($Rows | Where-Object { $_.Selected -and $_.CanSelect })
  if (-not $sel) { return }
  $list = ($sel | ForEach-Object { "- $($_.Name) ($($_.SizeText))" }) -join "`n"
  if ((Show-TkMessage $Window "Permanently delete these files?`n`n$list`n`nFiles that are in use are skipped automatically." 'Clean junk' 'OKCancel' 'Warning') -ne 'OK') { return }
  $ui.BtnClean.IsEnabled = $false
  Start-TkJob ([scriptblock]::Create("param(`$Cats)`n" + $Enum + @'
$total = 0L
foreach ($c in $Cats) {
  $Sync.Status = "Cleaning: $($c.Name)..."
  if ($c.Proc -and (Get-Process -Name $c.Proc -ErrorAction SilentlyContinue)) { [pscustomobject]@{ Id = $c.Id; Freed = 0; Skipped = -1 }; continue }
  $freed = 0L; $skipped = 0
  if ($c.Special -eq 'recycle') {
    $before = 0L; foreach ($f in Get-JunkFiles $c) { $before += $f.Length }
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    $after = 0L; foreach ($f in Get-JunkFiles $c) { $after += $f.Length }
    $freed = $before - $after
  } else {
    if ($c.Special -eq 'do') { try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop } catch { } }
    foreach ($f in @(Get-JunkFiles $c)) {
      try { $len = $f.Length; Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $len } catch { $skipped++ }
    }
    # remove folders the deleted files left empty (never the cache roots themselves)
    foreach ($pat in $c.Paths) {
      foreach ($it in Get-ChildItem -Path $pat -Directory -Force -ErrorAction SilentlyContinue) {
        Get-ChildItem -LiteralPath $it.FullName -Recurse -Directory -Force -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending |
          ForEach-Object { if (-not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } }
        if (-not (Get-ChildItem -LiteralPath $it.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $it.FullName -Force -ErrorAction SilentlyContinue }
      }
    }
  }
  $total += $freed
  [pscustomobject]@{ Id = $c.Id; Freed = $freed; Skipped = $skipped }
}
Write-TkHistory 'Junk Cleaner' 'Cleaned junk files' ("Freed {0} from: {1}" -f (Format-TkSize $total), (($Cats | ForEach-Object Name) -join ', '))
'@)) -Params @{ Cats = @($sel | ForEach-Object Tag) } -OnDone {
    param($out, $err)
    $total = 0L; $notes = @()
    foreach ($o in $out) {
      $r = $Rows | Where-Object { $_.Tag.Id -eq $o.Id }; $total += $o.Freed
      if ($o.Skipped -lt 0) { $notes += "$($r.Name): skipped - close $($r.Tag.Proc) and try again" }
      elseif ($o.Skipped -gt 0) { $notes += "$($r.Name): $($o.Skipped) file(s) were in use and kept" }
    }
    $msg = "Freed $(Format-TkSize $total)."; if ($notes) { $msg += "`n`n" + ($notes -join "`n") }
    Show-TkMessage $Window $msg 'Cleaning finished' | Out-Null
    Start-Scan
    $ui.StatusText.Text = "Freed $(Format-TkSize $total)."
  }
})

$Window.Add_ContentRendered({ Start-Scan })
$Window.Add_Closing({ Stop-TkJobs })
Register-TkSelfTest $Window 'junk' $null { -not ($Rows | Where-Object { $_.Status -eq 'Scanning...' }) }
[void]$Window.ShowDialog()

