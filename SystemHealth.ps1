# PC Toolkit - System Health: live temperatures and load, disk health, free space, memory hogs - on one page.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')

$w = New-TkToolWindow 'System Health' 'Live temperatures and load, drive health and space, and what is using your memory. Updates every 2 seconds.' @'
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel>
        <UniformGrid Columns="4" Margin="0,0,0,10">
          <Border Style="{StaticResource Card}" Margin="0,0,8,0"><StackPanel>
            <TextBlock Text="CPU" Style="{StaticResource Muted}"/>
            <TextBlock x:Name="CpuLoad" FontSize="26" FontWeight="SemiBold" Text="-"/>
            <TextBlock x:Name="CpuTemp" Foreground="#DDD" TextWrapping="Wrap"/>
            <TextBlock x:Name="CpuName" Style="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,6,0,0"/>
          </StackPanel></Border>
          <Border Style="{StaticResource Card}" Margin="0,0,8,0"><StackPanel>
            <TextBlock Text="Graphics card" Style="{StaticResource Muted}"/>
            <TextBlock x:Name="GpuLoad" FontSize="26" FontWeight="SemiBold" Text="-"/>
            <TextBlock x:Name="GpuTemp" Foreground="#DDD" TextWrapping="Wrap"/>
            <TextBlock x:Name="GpuName" Style="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,6,0,0"/>
          </StackPanel></Border>
          <Border Style="{StaticResource Card}" Margin="0,0,8,0"><StackPanel>
            <TextBlock Text="Memory (RAM)" Style="{StaticResource Muted}"/>
            <TextBlock x:Name="RamLoad" FontSize="26" FontWeight="SemiBold" Text="-"/>
            <ProgressBar x:Name="RamBar" Height="6" Maximum="100" Margin="0,6,0,0"/>
            <TextBlock x:Name="RamText" Style="{StaticResource Muted}" Margin="0,6,0,0"/>
          </StackPanel></Border>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock Text="This PC" Style="{StaticResource Muted}"/>
            <TextBlock x:Name="Uptime" FontSize="18" FontWeight="SemiBold" Margin="0,4,0,0"/>
            <TextBlock x:Name="SysInfo" Style="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,6,0,0"/>
          </StackPanel></Border>
        </UniformGrid>
        <TextBlock Text="Drives" Style="{StaticResource H1}" FontSize="16" Margin="0,4,0,6"/>
        <DataGrid x:Name="GridDisk" MaxHeight="220" Margin="0,0,0,10">
          <DataGrid.Columns>
            <DataGridTextColumn Header="Drive" Binding="{Binding Name}" Width="290" IsReadOnly="True"/>
            <DataGridTextColumn Header="Type" Binding="{Binding Kind}" Width="80" IsReadOnly="True"/>
            <DataGridTextColumn Header="Health" Binding="{Binding Status}" Width="110" IsReadOnly="True"/>
            <DataGridTextColumn Header="Temperature" Binding="{Binding Value1}" Width="100" IsReadOnly="True"/>
            <DataGridTextColumn Header="Wear" Binding="{Binding Value2}" Width="80" IsReadOnly="True"/>
            <DataGridTextColumn Header="Powered on" Binding="{Binding Value3}" Width="110" IsReadOnly="True"/>
            <DataGridTextColumn Header="Partitions" Binding="{Binding Detail}" Width="*" IsReadOnly="True"/>
          </DataGrid.Columns>
        </DataGrid>
        <UniformGrid Columns="2">
          <StackPanel Margin="0,0,8,0">
            <TextBlock Text="Free space" Style="{StaticResource H1}" FontSize="16" Margin="0,4,0,6"/>
            <ItemsControl x:Name="Volumes"/>
          </StackPanel>
          <StackPanel>
            <TextBlock Text="Using the most memory" Style="{StaticResource H1}" FontSize="16" Margin="0,4,0,6"/>
            <DataGrid x:Name="GridProc" Height="260">
              <DataGrid.Columns>
                <DataGridTextColumn Header="App" Binding="{Binding Name}" Width="260" IsReadOnly="True"/>
                <DataGridTextColumn Header="Memory" Binding="{Binding SizeText}" Width="90" IsReadOnly="True"/>
                <DataGridTextColumn Header="Windows" Binding="{Binding Value1}" Width="*" IsReadOnly="True"/>
              </DataGrid.Columns>
            </DataGrid>
          </StackPanel>
        </UniformGrid>
      </StackPanel>
    </ScrollViewer>
'@ 1180 820
$Window = $w.Window; $ui = $w.UI
$DiskRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridDisk.ItemsSource = $DiskRows
$ProcRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridProc.ItemsSource = $ProcRows

# ---------- live monitor in its own thread ----------
$Live = [hashtable]::Synchronized(@{ Stop = $false; Data = $null })
$rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $rs.SessionStateProxy.SetVariable('Live', $Live)
$mon = [powershell]::Create(); $mon.Runspace = $rs
[void]$mon.AddScript({
  Add-Type -TypeDefinition @'
using System; using System.IO.MemoryMappedFiles; using System.Text; using System.Collections.Generic;
public static class Mahm {
  [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
  static long pi, pk, pu;
  // CPU load in % since the previous call (kernel time includes idle time).
  public static double CpuLoad() {
    long i, k, u; GetSystemTimes(out i, out k, out u);
    long di = i - pi, dt = (k - pk) + (u - pu); pi = i; pk = k; pu = u;
    return dt <= 0 ? 0 : Math.Max(0, Math.Min(100, 100.0 * (dt - di) / dt));
  }
  // Reads MSI Afterburner's shared sensor memory (only while Afterburner is running). Returns name -> value.
  public static Dictionary<string, float> Read() {
    var d = new Dictionary<string, float>();
    try {
      using (var mmf = MemoryMappedFile.OpenExisting("MAHMSharedMemory", MemoryMappedFileRights.Read))
      using (var v = mmf.CreateViewAccessor(0, 0, MemoryMappedFileAccess.Read)) {
        if (v.ReadUInt32(0) != 0x4D41484D) return d;
        int hdr = v.ReadInt32(8), n = v.ReadInt32(12), size = v.ReadInt32(16);
        var buf = new byte[260];
        for (int i = 0; i < n; i++) {
          long o = hdr + (long)i * size; v.ReadArray(o, buf, 0, 260);
          string name = Encoding.ASCII.GetString(buf).Split('\0')[0];
          float val = v.ReadSingle(o + 260 * 5);
          d[name] = val;
        }
      }
    } catch { }
    return d;
  }
}
'@
  [void][Mahm]::CpuLoad()
  $smi = "$env:SystemRoot\System32\nvidia-smi.exe"
  while (-not $Live.Stop) {
    Start-Sleep -Milliseconds 1500
    $d = @{ Cpu = [Mahm]::CpuLoad() }
    $os = Get-CimInstance Win32_OperatingSystem
    $d.RamTotal = [long]$os.TotalVisibleMemorySize * 1KB; $d.RamFree = [long]$os.FreePhysicalMemory * 1KB
    if (Test-Path $smi) {
      $l = & $smi --query-gpu=name,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,fan.speed --format=csv,noheader,nounits 2>$null | Select-Object -First 1
      if ($l) { $p = $l -split ',\s*'; $d.Gpu = @{ Name = $p[0]; Temp = $p[1]; Load = $p[2]; MemUsed = $p[3]; MemTotal = $p[4]; Power = $p[5]; Fan = $p[6] } }
    }
    $m = [Mahm]::Read()
    $ct = $null; foreach ($k in 'CPU temperature', 'GPU1 temperature') { if ($m.ContainsKey($k) -and $m[$k] -gt 0 -and $m[$k] -lt 150) { $ct = @{ Value = $m[$k]; Source = $k }; break } }
    if (-not $ct) { try { $z = Get-CimInstance -Namespace root/wmi MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1; if ($z) { $ct = @{ Value = [math]::Round($z.CurrentTemperature / 10 - 273.15); Source = 'ACPI' } } } catch { } }
    $d.CpuTemp = $ct
    $Live.Data = $d
  }
})
$monHandle = $mon.BeginInvoke()

$tick = New-Object Windows.Threading.DispatcherTimer; $tick.Interval = [TimeSpan]::FromSeconds(1)
$tick.Add_Tick({
  $d = $Live.Data; if (-not $d) { return }
  $ui.CpuLoad.Text = '{0:N0} %' -f $d.Cpu
  $ui.CpuTemp.Text = if ($d.CpuTemp) {
    $note = switch ($d.CpuTemp.Source) { 'GPU1 temperature' { '  (via Afterburner)' } 'ACPI' { ' (motherboard sensor)' } default { '' } }
    '{0:N0} C{1}' -f $d.CpuTemp.Value, $note
  } else { 'Temperature: start MSI Afterburner to read it' }
  if ($d.Gpu) {
    $g = $d.Gpu; $ui.GpuLoad.Text = "$($g.Load) %"; $ui.GpuName.Text = $g.Name
    $ui.GpuTemp.Text = '{0} C  |  VRAM {1:N1} / {2:N0} GB  |  {3:N0} W  |  fan {4} %' -f $g.Temp, ([double]$g.MemUsed / 1024), ([double]$g.MemTotal / 1024), [double]$g.Power, $g.Fan
  }
  $used = $d.RamTotal - $d.RamFree; $pct = 100 * $used / $d.RamTotal
  $ui.RamLoad.Text = '{0:N0} %' -f $pct; $ui.RamBar.Value = $pct
  $ui.RamText.Text = '{0} used of {1}' -f (Format-TkSize $used), (Format-TkSize $d.RamTotal)
  $up = (Get-Date) - $script:Boot; $ui.Uptime.Text = 'Up for {0}d {1}h {2}m' -f $up.Days, $up.Hours, $up.Minutes
})
$tick.Start()

# ---------- slower-changing info ----------
function Load-Static {
  $cs = Get-CimInstance Win32_ComputerSystem; $os = Get-CimInstance Win32_OperatingSystem; $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  $bb = Get-CimInstance Win32_BaseBoard; $bios = Get-CimInstance Win32_BIOS
  $script:Boot = $os.LastBootUpTime
  $ui.CpuName.Text = "$($cpu.Name.Trim()) - $($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads"
  $ui.SysInfo.Text = "$($os.Caption) (build $($os.BuildNumber))`n$($bb.Manufacturer) $($bb.Product)`nBIOS $($bios.SMBIOSBIOSVersion)"
  $ui.GpuName.Text = ((Get-CimInstance Win32_VideoController).Name -join ' + ')

  $DiskRows.Clear()
  foreach ($pd in Get-PhysicalDisk | Sort-Object DeviceId) {
    $rc = try { $pd | Get-StorageReliabilityCounter -ErrorAction Stop } catch { $null }
    $parts = @(Get-Partition -DiskNumber $pd.DeviceId -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object { "$($_.DriveLetter):" }) -join ' '
    $health = switch ([string]$pd.HealthStatus) { 'Healthy' { 'Healthy' } 'Warning' { 'WARNING' } 'Unhealthy' { 'FAILING' } default { [string]$pd.HealthStatus } }
    $DiskRows.Add((New-Object TkRow -Property @{ Name = "$($pd.FriendlyName) ($(Format-TkSize $pd.Size))"; Kind = [string]$pd.MediaType; Status = $health; Detail = $parts
      Value1 = $(if ($rc -and $rc.Temperature) { "$($rc.Temperature) C" } else { '-' }); Value2 = $(if ($rc -and $null -ne $rc.Wear) { "$($rc.Wear) %" } else { '-' })
      Value3 = $(if ($rc -and $rc.PowerOnHours) { '{0:N0} days' -f ($rc.PowerOnHours / 24) } else { '-' }) }))
  }

  $ui.Volumes.Items.Clear()
  foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' }) {
    $usedPct = 100 * ($d.TotalSize - $d.TotalFreeSpace) / $d.TotalSize
    $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '0,0,0,8'
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = '{0} {1} - {2} free of {3}{4}' -f $d.Name, $(if ($d.VolumeLabel) { $d.VolumeLabel } else { 'Local Disk' }), (Format-TkSize $d.TotalFreeSpace), (Format-TkSize $d.TotalSize), $(if ($usedPct -ge 90) { '   - almost full!' } else { '' })
    if ($usedPct -ge 90) { $t.Foreground = '#FF6B75' }
    $pb = New-Object Windows.Controls.ProgressBar; $pb.Height = 8; $pb.Maximum = 100; $pb.Value = $usedPct; $pb.Margin = '0,4,0,0'
    if ($usedPct -ge 90) { $pb.Foreground = '#E0303E' }
    [void]$sp.Children.Add($t); [void]$sp.Children.Add($pb); [void]$ui.Volumes.Items.Add($sp)
  }
  Load-Procs
}
function Load-Procs {
  $ProcRows.Clear()
  foreach ($g in Get-Process | Group-Object ProcessName | Sort-Object { ($_.Group | Measure-Object WorkingSet64 -Sum).Sum } -Descending | Select-Object -First 12) {
    $mem = ($g.Group | Measure-Object WorkingSet64 -Sum).Sum
    $desc = try { $g.Group[0].MainModule.FileVersionInfo.FileDescription } catch { '' }; if (-not $desc) { $desc = $g.Name }
    $ProcRows.Add((New-Object TkRow -Property @{ Name = $desc; SizeText = (Format-TkSize $mem); Value1 = "$($g.Count) process(es)" }))
  }
}
$slow = New-Object Windows.Threading.DispatcherTimer; $slow.Interval = [TimeSpan]::FromSeconds(10); $slow.Add_Tick({ Load-Procs }); $slow.Start()

$script:Boot = Get-Date
$Window.Add_ContentRendered({ Load-Static; $ui.StatusText.Text = 'Live. CPU temperature comes from MSI Afterburner when it is running.' })
$Window.Add_Closing({ $tick.Stop(); $slow.Stop(); $Live.Stop = $true; try { $mon.Stop(); $rs.Close() } catch { } })
Register-TkSelfTest $Window 'health' $null { [bool]$Live.Data -and $DiskRows.Count -gt 0 }
[void]$Window.ShowDialog()


