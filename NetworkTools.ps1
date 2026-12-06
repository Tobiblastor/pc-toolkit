# PC Toolkit - Network Tools: ping/packet-loss test, DNS switcher with benchmark, network repair.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')

$Targets = @(
  @{ Name = 'Your router (home network)'; Host = 'gateway'; Mode = 'icmp'; On = $true }
  @{ Name = 'Cloudflare (internet baseline)'; Host = '1.1.1.1'; Mode = 'icmp'; On = $true }
  @{ Name = 'Middle East (Bahrain)'; Host = 'dynamodb.me-south-1.amazonaws.com'; Mode = 'tcp'; On = $false }
  @{ Name = 'Middle East (UAE)'; Host = 'dynamodb.me-central-1.amazonaws.com'; Mode = 'tcp'; On = $true }
  @{ Name = 'Europe (Frankfurt)'; Host = 'dynamodb.eu-central-1.amazonaws.com'; Mode = 'tcp'; On = $true }
  @{ Name = 'Singapore'; Host = 'dynamodb.ap-southeast-1.amazonaws.com'; Mode = 'tcp'; On = $true }
  @{ Name = 'India (Mumbai)'; Host = 'dynamodb.ap-south-1.amazonaws.com'; Mode = 'tcp'; On = $false }
  @{ Name = 'Europe (Stockholm)'; Host = 'dynamodb.eu-north-1.amazonaws.com'; Mode = 'tcp'; On = $false }
)
$DnsPresets = [ordered]@{
  'Automatic (from your router / ISP)' = 'dhcp'
  'Cloudflare 1.1.1.1 (fast, private)' = @('1.1.1.1', '1.0.0.1')
  'Google 8.8.8.8' = @('8.8.8.8', '8.8.4.4')
  'Quad9 (blocks malware)' = @('9.9.9.9', '149.112.112.112')
  'Cloudflare for Families (blocks malware)' = @('1.1.1.2', '1.0.0.2')
  'AdGuard (blocks ads)' = @('94.140.14.14', '94.140.15.15')
}

# Game route targets. Riot IPs are community-listed (Riot publishes none) - users can add their own.
$DefaultRouteTargets = @(
#   Pin = the address range "Optimize best route" may send through a faster connection (game servers only).
  @{ Name = 'Valorant Singapore (Riot)'; Host = '151.106.248.1'; Normal = 80; On = $true; Custom = $false; Pin = '151.106.248.0/24' }
  @{ Name = 'Valorant Mumbai (Riot)'; Host = '151.106.246.1'; Normal = 75; On = $true; Custom = $false; Pin = '151.106.246.0/24' }
  @{ Name = 'Singapore reference (AWS)'; Host = 'dynamodb.ap-southeast-1.amazonaws.com'; Normal = 80; On = $true; Custom = $false; Pin = '' }
  @{ Name = 'Sydney (AWS)'; Host = 'dynamodb.ap-southeast-2.amazonaws.com'; Normal = 190; On = $true; Custom = $false; Pin = '' }
  @{ Name = 'London (AWS)'; Host = 'dynamodb.eu-west-2.amazonaws.com'; Normal = 125; On = $true; Custom = $false; Pin = '' }
)
$RouteLogPath = Join-Path $TkLogs 'route-log.csv'

$w = New-TkToolWindow 'Network Tools' 'Test ping and packet loss, watch the route to game servers, switch DNS servers, and repair a broken connection.' @'
    <TabControl x:Name="Tabs">
      <TabItem Header="Ping &amp; packet loss">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <Button x:Name="BtnPing" Content="Start test"/>
            <Button x:Name="BtnPingStop" Content="Stop" Style="{StaticResource Ghost}" IsEnabled="False"/>
            <TextBlock Text="Pings per target:" VerticalAlignment="Center" Margin="8,0,6,0"/>
            <TextBox x:Name="PingCount" Width="50" Text="50"/>
            <TextBlock Text="Custom server:" VerticalAlignment="Center" Margin="16,0,6,0"/>
            <TextBox x:Name="CustomHost" Width="200" ToolTip="Any IP or host name, for example a game server IP"/>
            <TextBlock/>
          </DockPanel>
          <TextBlock DockPanel.Dock="Bottom" Style="{StaticResource Muted}" Margin="0,8,0,0" Text="Region rows measure how far away each data-centre region is (game servers sit in the same regions). Packet loss to your router points at Wi-Fi/cable problems; loss only further out points at your provider."/>
          <DataGrid x:Name="GridPing">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Target" Binding="{Binding Name}" Width="230" IsReadOnly="True"/>
              <DataGridTextColumn Header="Average" Binding="{Binding Value1}" Width="90" IsReadOnly="True"/>
              <DataGridTextColumn Header="Best / worst" Binding="{Binding Value2}" Width="110" IsReadOnly="True"/>
              <DataGridTextColumn Header="Jitter" Binding="{Binding Value3}" Width="80" IsReadOnly="True"/>
              <DataGridTextColumn Header="Packet loss" Binding="{Binding Value4}" Width="100" IsReadOnly="True"/>
              <DataGridTextColumn Header="Verdict" Binding="{Binding Status}" Width="150" IsReadOnly="True"/>
              <DataGridTextColumn Header="Address" Binding="{Binding Detail}" Width="*" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>
      <TabItem Header="Game route">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <Button x:Name="BtnOptimize" Content="Optimize best route" ToolTip="Measures every server over every internet connection you have, ranks the servers, and sends game traffic through the fastest connection (until restart)"/>
            <Button x:Name="BtnRoute" Content="Check route now" Style="{StaticResource Ghost}"/>
            <Button x:Name="BtnWatch" Content="Start watching" Style="{StaticResource Ghost}" ToolTip="Re-checks the route in the background while this window is open, and logs every result"/>
            <TextBlock Text="every" VerticalAlignment="Center" Margin="0,0,6,0"/>
            <TextBox x:Name="WatchMin" Width="36" Text="3"/>
            <TextBlock Text="min" VerticalAlignment="Center" Margin="6,0,14,0"/>
            <CheckBox x:Name="ChkRouteAlert" Content="Alert me when a route turns bad" IsChecked="True"/>
            <Button x:Name="BtnRouteHelp" Content="How to fix a bad route" Style="{StaticResource Ghost}" DockPanel.Dock="Right" Margin="8,0,0,0"/>
            <Button x:Name="BtnReport" Content="Make ISP report" Style="{StaticResource Ghost}" DockPanel.Dock="Right" ToolTip="Builds a text report from the check history that you can send to your internet provider"/>
            <TextBlock/>
          </DockPanel>
          <DataGrid x:Name="GridRoute" DockPanel.Dock="Top" Height="182">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Server" Binding="{Binding Name}" Width="240" IsReadOnly="True"/>
              <DataGridTextColumn Header="Address" Binding="{Binding Detail}" Width="230" IsReadOnly="True"/>
              <DataGridTextColumn Header="Normal ping (edit)" Binding="{Binding Value5, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Width="120"/>
              <DataGridTextColumn Header="Now" Binding="{Binding Value1}" Width="110" IsReadOnly="True"/>
              <DataGridTextColumn Header="Verdict" Binding="{Binding Status}" Width="260" IsReadOnly="True"/>
              <DataGridTextColumn Header="Connection used" Binding="{Binding Value2}" Width="*" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,6,0,8">
            <TextBlock Text="Add a server IP:" VerticalAlignment="Center" Margin="0,0,6,0"/>
            <TextBox x:Name="NewRouteHost" Width="180"/>
            <TextBlock Text="normal ping (ms):" VerticalAlignment="Center" Margin="10,0,6,0"/>
            <TextBox x:Name="NewRouteNormal" Width="44" Text="80"/>
            <Button x:Name="BtnRouteAdd" Content="Add" Style="{StaticResource Ghost}" Margin="8,0,8,0"/>
            <Button x:Name="BtnRouteRemove" Content="Remove selected" Style="{StaticResource Ghost}"/>
          </StackPanel>
          <TextBlock DockPanel.Dock="Bottom" Style="{StaticResource Muted}" Margin="0,8,0,0" Text="Your provider, not your PC, picks the path to the game server. This tab measures that path so you can see when it is bad, test a fix, and prove it to your provider. Riot's servers do not answer pings, so their rows show the last router that does ('at least'). It only sends ping and trace packets and never touches Valorant or Vanguard."/>
          <DockPanel>
            <DockPanel DockPanel.Dock="Left" Width="560" Margin="0,0,10,0">
              <TextBlock x:Name="HopsTitle" DockPanel.Dock="Top" Text="Route: click a server above after a check" Foreground="#CCC" Margin="0,0,0,4"/>
              <DataGrid x:Name="GridHops">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="Hop" Binding="{Binding Group}" Width="40" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Address" Binding="{Binding Detail}" Width="120" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="190" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Best" Binding="{Binding Value1}" Width="65" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Average" Binding="{Binding Value2}" Width="65" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Replies" Binding="{Binding Value3}" Width="60" IsReadOnly="True"/>
                </DataGrid.Columns>
              </DataGrid>
            </DockPanel>
            <DockPanel>
              <TextBlock DockPanel.Dock="Top" Text="Check history (also saved in Logs\route-log.csv)" Foreground="#CCC" Margin="0,0,0,4"/>
              <DataGrid x:Name="GridRouteLog">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="Time" Binding="{Binding Date}" Width="110" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Server" Binding="{Binding Name}" Width="155" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Ping" Binding="{Binding Value1}" Width="75" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Verdict" Binding="{Binding Status}" Width="150" IsReadOnly="True"/>
                  <DataGridTextColumn Header="Connection" Binding="{Binding Value2}" Width="80" IsReadOnly="True"/>
                </DataGrid.Columns>
              </DataGrid>
            </DockPanel>
          </DockPanel>
        </DockPanel>
      </TabItem>
      <TabItem Header="DNS">
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,8">
            <TextBlock Text="Switch to:" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <ComboBox x:Name="DnsPick" Width="300"/>
            <Button x:Name="BtnDnsApply" Content="Apply to ticked adapters" Margin="8,0,8,0"/>
            <Button x:Name="BtnDnsBench" Content="Test DNS speed" Style="{StaticResource Ghost}"/>
          </StackPanel>
          <DataGrid x:Name="GridBench" DockPanel.Dock="Bottom" Height="230" Margin="0,10,0,0">
            <DataGrid.Columns>
              <DataGridTextColumn Header="DNS service" Binding="{Binding Name}" Width="330" IsReadOnly="True"/>
              <DataGridTextColumn Header="Average lookup" Binding="{Binding Value1}" Width="130" IsReadOnly="True"/>
              <DataGridTextColumn Header="Failures" Binding="{Binding Value2}" Width="90" IsReadOnly="True"/>
              <DataGridTextColumn Header="Servers" Binding="{Binding Detail}" Width="300" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
          <DataGrid x:Name="GridDns">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="" Width="34"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Selected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Network adapter" Binding="{Binding Name}" Width="330" IsReadOnly="True"/>
              <DataGridTextColumn Header="Type" Binding="{Binding Kind}" Width="120" IsReadOnly="True"/>
              <DataGridTextColumn Header="Current DNS" Binding="{Binding Status}" Width="400" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>
      <TabItem Header="Repair">
        <DockPanel>
          <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,10">
            <Button x:Name="BtnFlush" Content="Clear DNS cache" ToolTip="Fixes sites that will not load after a change. Instant, harmless."/>
            <Button x:Name="BtnRenew" Content="Renew IP address" Style="{StaticResource Ghost}" ToolTip="Gets a fresh address from your router. Internet drops for a few seconds."/>
            <Button x:Name="BtnReset" Content="Full network reset" Style="{StaticResource Ghost}" ToolTip="Resets Winsock and TCP/IP. Needs a restart."/>
          </WrapPanel>
          <TextBox x:Name="RepairLog" IsReadOnly="True" FontFamily="Consolas" FontSize="12" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#151518"/>
        </DockPanel>
      </TabItem>
    </TabControl>
'@ 1180 850
$Window = $w.Window; $ui = $w.UI
Initialize-TkJobs $ui.StatusText $ui.Busy
$PingRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridPing.ItemsSource = $PingRows
$DnsRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridDns.ItemsSource = $DnsRows
$BenchRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridBench.ItemsSource = $BenchRows
foreach ($k in $DnsPresets.Keys) { [void]$ui.DnsPick.Items.Add($k) }; $ui.DnsPick.SelectedIndex = 1
$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1).NextHop
foreach ($t in $Targets) { $h = if ($t.Host -eq 'gateway') { $gw } else { $t.Host }; if ($h) { $PingRows.Add((New-Object TkRow -Property @{ Name = $t.Name; Detail = $h; Selected = $t.On; Tag = $t.Mode; Status = '' })) } }

# ---------- ping test ----------
$PingSync = [hashtable]::Synchronized(@{})
$PingWork = {
  param($List, $Count, $Data)
  $resolved = @{}
  foreach ($t in $List) { try { $resolved[$t.Host] = ([Net.Dns]::GetHostAddresses($t.Host) | Where-Object AddressFamily -eq 'InterNetwork' | Select-Object -First 1).ToString() } catch { $resolved[$t.Host] = $null } ; $Data[$t.Host] = New-Object System.Collections.ArrayList }
  $ping = New-Object Net.NetworkInformation.Ping
  for ($i = 0; $i -lt $Count -and -not $Sync.Cancel; $i++) {
    foreach ($t in $List) {
      $ip = $resolved[$t.Host]; $ms = -1
      if ($ip) {
        if ($t.Mode -eq 'icmp') { try { $r = $ping.Send($ip, 1000); if ($r.Status -eq 'Success') { $ms = [double]$r.RoundtripTime } } catch { } }
        else {
          $c = New-Object Net.Sockets.TcpClient; $sw = [Diagnostics.Stopwatch]::StartNew()
          try { $task = $c.ConnectAsync($ip, 443); if ($task.Wait(1500) -and $c.Connected) { $ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 1) } } catch { } finally { $c.Close() }
        }
      }
      [void]$Data[$t.Host].Add($ms)
    }
    $Sync.Status = "Testing... round $($i + 1) of $Count"
    Start-Sleep -Milliseconds 200
  }
}
$pingTimer = New-Object Windows.Threading.DispatcherTimer; $pingTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$pingTimer.Add_Tick({ Update-PingRows; if (-not (Test-TkBusy)) { $pingTimer.Stop(); $ui.BtnPing.IsEnabled = $true; $ui.BtnPingStop.IsEnabled = $false; Update-PingRows; $ui.StatusText.Text = 'Test finished.' } })
function Update-PingRows {
  foreach ($r in $PingRows) {
    $d = $PingSync[$r.Detail]; if (-not $d -or $d.Count -eq 0) { continue }
    $s = @($d.ToArray()); $ok = @($s | Where-Object { $_ -ge 0 }); $loss = 100 * ($s.Count - $ok.Count) / $s.Count
    if ($ok.Count) {
      $avg = ($ok | Measure-Object -Average).Average; $j = 0; for ($i = 1; $i -lt $ok.Count; $i++) { $j += [math]::Abs($ok[$i] - $ok[$i - 1]) }; if ($ok.Count -gt 1) { $j = $j / ($ok.Count - 1) }
      $r.Value1 = '{0:N0} ms' -f $avg; $r.Value2 = '{0:N0} / {1:N0} ms' -f ($ok | Measure-Object -Minimum).Minimum, ($ok | Measure-Object -Maximum).Maximum; $r.Value3 = '{0:N1} ms' -f $j
      $r.Status = if ($loss -ge 2) { 'Packet loss - unstable' } elseif ($avg -lt 40) { 'Excellent' } elseif ($avg -lt 80) { 'Good' } elseif ($avg -lt 130) { 'Playable' } else { 'High ping' }
    } else { $r.Value1 = '-'; $r.Status = 'Not reachable from your network' }
    $r.Value4 = '{0:N1} %  ({1}/{2})' -f $loss, ($s.Count - $ok.Count), $s.Count
  }
}
$ui.BtnPing.Add_Click({
  $list = @($PingRows | Where-Object Selected | ForEach-Object { @{ Host = $_.Detail; Mode = $_.Tag } })
  if ($ui.CustomHost.Text.Trim()) {
    $h = $ui.CustomHost.Text.Trim(); $row = $PingRows | Where-Object Detail -eq $h | Select-Object -First 1
    if (-not $row) { $row = New-Object TkRow -Property @{ Name = "Custom: $h"; Detail = $h; Selected = $true; Tag = 'icmp' }; $PingRows.Add($row) }
    $list += @{ Host = $h; Mode = 'icmp' }
  }
  if (-not $list) { return }
  foreach ($r in $PingRows) { $r.Value1 = ''; $r.Value2 = ''; $r.Value3 = ''; $r.Value4 = ''; $r.Status = $(if ($r.Selected) { 'Testing...' } else { '' }) }
  $n = 50; [void][int]::TryParse($ui.PingCount.Text, [ref]$n); $n = [math]::Max(5, [math]::Min(500, $n))
  $PingSync.Clear()
  Start-TkJob $PingWork -Params @{ List = $list; Count = $n; Data = $PingSync }
  $ui.BtnPing.IsEnabled = $false; $ui.BtnPingStop.IsEnabled = $true; $pingTimer.Start()
})
$ui.BtnPingStop.Add_Click({ $script:TkSync.Cancel = $true })

# ---------- game route ----------
$RouteRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridRoute.ItemsSource = $RouteRows
$HopRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridHops.ItemsSource = $HopRows
$RouteLogRows = New-Object System.Collections.ObjectModel.ObservableCollection[TkRow]; $ui.GridRouteLog.ItemsSource = $RouteLogRows
$RouteNames = [hashtable]::Synchronized(@{})   # reverse-DNS cache shared with background checks
$script:RouteLevels = @{}                       # last verdict level per address, for alerts

function Add-RouteTarget($t) {
  $RouteRows.Add((New-Object TkRow -Property @{ Name = $t.Name; Detail = $t.Host; Value5 = "$($t.Normal)"; Selected = [bool]$t.On; Kind = $(if ($t.Custom) { 'custom' } else { 'default' }); Path = [string]$t.Pin; Status = ''; Tag = $null }))
}
function Save-RouteTargets {
  Save-TkSetting 'RouteTargets' @($RouteRows | ForEach-Object { [ordered]@{ Name = $_.Name; Host = $_.Detail; Normal = (Get-RouteNormal $_); On = $_.Selected; Custom = ($_.Kind -eq 'custom'); Pin = $_.Path } })
}
function Get-RouteNormal($row) { $n = 0; if ([int]::TryParse(($row.Value5 -replace '[^0-9]', ''), [ref]$n) -and $n -gt 0) { $n } else { 80 } }
# Built-in servers always come from the list above (keeping the user's tick and normal ping); custom ones from settings.
$saved = @(Get-TkSetting 'RouteTargets')
foreach ($d in $DefaultRouteTargets) {
  $s = $saved | Where-Object { $_ -and $_.Host -eq $d.Host -and -not $_.Custom } | Select-Object -First 1
  $t = $d.Clone(); if ($s) { $t.Normal = $s.Normal; $t.On = $s.On }
  Add-RouteTarget $t
}
foreach ($s in $saved | Where-Object { $_ -and $_.Custom }) { Add-RouteTarget $s }

# Verdict from the measured latency. When the server stays silent the latency is only a lower bound:
# it can prove a route is bad, but a low value cannot prove it is good.
function Get-RouteVerdict([double]$Lat, [bool]$Reached, [int]$Normal, [int]$LastHop) {
  if ($Lat -lt 0) { return @{ Level = 'unknown'; Text = 'No reply at all - check your connection' } }
  $d = [math]::Round($Lat - $Normal)
  if ($d -gt 35) { return @{ Level = 'bad'; Text = "Bad route (+$d ms over normal)" } }
  if ($d -gt 15) { return @{ Level = 'slow'; Text = "Slower than normal (+$d ms)" } }
  if ($Reached) { return @{ Level = 'good'; Text = 'Good route' } }
  if ($Lat -lt $Normal * 0.6) { return @{ Level = 'unknown'; Text = "Can't tell - route hidden after hop $LastHop" } }
  @{ Level = 'good'; Text = 'Looks normal (last part hidden)' }
}
function Format-RoutePing([double]$Lat, [bool]$Reached) { if ($Lat -lt 0) { '-' } elseif ($Reached) { '{0:N0} ms' -f $Lat } else { 'at least {0:N0}' -f $Lat } }

function Add-RouteLogRow($time, $name, $ping, $verdict, $via, [switch]$Top) {
  $r = New-Object TkRow -Property @{ Date = $time; Name = $name; Value1 = $ping; Status = $verdict; Value2 = $via }
  if ($Top) { $RouteLogRows.Insert(0, $r) } else { $RouteLogRows.Add($r) }
}
if (Test-Path $RouteLogPath) {
  try { foreach ($e in @(Import-Csv $RouteLogPath | Select-Object -Last 300) | Sort-Object Time -Descending) { Add-RouteLogRow $e.Time $e.Server (Format-RoutePing ([double]$e.PingMs) ($e.Reached -eq 'True')) $e.Verdict $e.Connection } } catch { }
}

# Background trace: TTL-limited pings, timed with a stopwatch (.NET reports 0 ms round-trip for TTL-expired replies).
$RouteWork = {
  param($List, $Names, $Paths)
  $buf = New-Object byte[] 32
  function Trace-Target($t, $ip) {
    $via = ''
    if ($ip) { try { $via = (Find-NetRoute -RemoteIPAddress $ip -ErrorAction Stop | Where-Object { $_.InterfaceAlias } | Select-Object -First 1).InterfaceAlias } catch { } }
    $hops = New-Object System.Collections.ArrayList; $reached = $false; $silent = 0
    if ($ip) {
      $ping = New-Object Net.NetworkInformation.Ping
      for ($ttl = 1; $ttl -le 30 -and -not $Sync.Cancel; $ttl++) {
        $opt = New-Object Net.NetworkInformation.PingOptions($ttl, $true)
        $times = @(); $addr = $null; $sent = 0; $hit = $false
        for ($k = 0; $k -lt 4; $k++) {
          $sent++; $sw = [Diagnostics.Stopwatch]::StartNew(); $r = $null
          try { $r = $ping.Send($ip, 1000, $buf, $opt) } catch { }
          $ms = $sw.Elapsed.TotalMilliseconds
          if ($r -and ($r.Status -eq 'Success' -or $r.Status -eq 'TtlExpired' -or $r.Status -eq 'TimeExceeded')) {
            $times += $(if ($r.Status -eq 'Success' -and $r.RoundtripTime -gt 0) { [double]$r.RoundtripTime } else { $ms })
            $addr = $r.Address.ToString(); if ($r.Status -eq 'Success') { $hit = $true }
          } elseif ($k -eq 0) { break }   # silent hop: one probe is enough, move on
        }
        if ($addr) {
          $silent = 0
          if (-not $Names.ContainsKey($addr)) {
            $Names[$addr] = ''
            if ($addr -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)') {
              try { $Names[$addr] = (Resolve-DnsName -Name $addr -Type PTR -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object NameHost | Select-Object -First 1).NameHost } catch { }
            } else { $Names[$addr] = '(inside the network)' }
          }
          [void]$hops.Add([pscustomobject]@{ N = $ttl; Ip = $addr; Name = $Names[$addr]; Best = ($times | Measure-Object -Minimum).Minimum; Avg = ($times | Measure-Object -Average).Average; Got = $times.Count; Sent = $sent })
        } else {
          [void]$hops.Add([pscustomobject]@{ N = $ttl; Ip = '*'; Name = 'no reply'; Best = -1; Avg = -1; Got = 0; Sent = $sent })
          $silent++
        }
        if ($hit) { $reached = $true; break }
        if ($silent -ge 5) { break }   # the middle of the path does not answer
      }
      # drop the trailing silent hops so the table ends at the last router that answered
      while ($hops.Count -and $hops[$hops.Count - 1].Got -eq 0) { $hops.RemoveAt($hops.Count - 1) }
      # routers in the middle may be silent while the server itself answers: ping it directly
      if (-not $reached -and -not $Sync.Cancel) {
        $times = @()
        for ($k = 0; $k -lt 4; $k++) { try { $r = $ping.Send($ip, 1500); if ($r.Status -eq 'Success') { $times += [double]$r.RoundtripTime } elseif ($k -eq 0) { break } } catch { break } }
        if ($times) {
          $reached = $true
          [void]$hops.Add([pscustomobject]@{ N = '...'; Ip = $ip; Name = 'the server (routers between are silent)'; Best = ($times | Measure-Object -Minimum).Minimum; Avg = ($times | Measure-Object -Average).Average; Got = $times.Count; Sent = 4 })
        }
      }
    }
    $last = @($hops | Where-Object Got -gt 0 | Select-Object -Last 1)
    [pscustomobject]@{ Host = $t.Host; Ip = $ip; Via = $via; IfIndex = $null; Hops = @($hops); Reached = $reached; Lat = $(if ($last) { [double]$last[0].Best } else { -1 }); LastHop = [int](@(0) + @($hops | Where-Object { $_.Got -gt 0 -and $_.N -is [int] } | ForEach-Object N))[-1] }
  }

  foreach ($t in $List) { $t.Ip = $null; try { $t.Ip = ([Net.Dns]::GetHostAddresses($t.Host) | Where-Object AddressFamily -eq 'InterNetwork' | Select-Object -First 1).ToString() } catch { } }
  if (-not $Paths -or @($Paths).Count -lt 2) {
    foreach ($t in $List) { if ($Sync.Cancel) { break }; $Sync.Status = "Tracing the route to $($t.Name)..."; Trace-Target $t $t.Ip }
    return
  }
  # Several internet connections: measure each server over each one by adding a temporary host route
  # (until the trace ends; never stored, so a restart clears it even if this is interrupted).
  foreach ($p in $Paths) {
    foreach ($t in $List) {
      if ($Sync.Cancel) { break }
      $Sync.Status = "Tracing $($t.Name) over $($p.Alias)..."
      $added = $null
      try {
        if ($t.Ip) {
          Get-NetRoute -DestinationPrefix "$($t.Ip)/32" -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
          $added = New-NetRoute -DestinationPrefix "$($t.Ip)/32" -InterfaceIndex $p.IfIndex -NextHop $p.NextHop -RouteMetric 1 -PolicyStore ActiveStore -ErrorAction Stop
        }
        $o = Trace-Target $t $t.Ip
      } catch {
        $o = [pscustomobject]@{ Host = $t.Host; Ip = $t.Ip; Via = $p.Alias; IfIndex = $null; Hops = @(); Reached = $false; Lat = -1; LastHop = 0 }
      } finally {
        if ($added) { $added | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue }
      }
      $o.Via = $p.Alias; $o.IfIndex = $p.IfIndex; $o
    }
  }
}

function Show-RouteHops($row) {
  $HopRows.Clear()
  if (-not $row -or -not $row.Tag) { $ui.HopsTitle.Text = 'Route: click a server above after a check'; return }
  $res = $row.Tag
  $ui.HopsTitle.Text = "Route to $($row.Name)" + $(if ($res.Reached) { ' - reached the server' } elseif ($res.Ip) { ' (the server hides the last part)' } else { ' - address could not be resolved' })
  foreach ($h in $res.Hops) {
    $HopRows.Add((New-Object TkRow -Property @{ Group = "$($h.N)"; Detail = $h.Ip; Name = $h.Name; Value1 = $(if ($h.Best -ge 0) { '{0:N0} ms' -f $h.Best } else { '-' }); Value2 = $(if ($h.Avg -ge 0) { '{0:N0} ms' -f $h.Avg } else { '-' }); Value3 = "$($h.Got)/$($h.Sent)" }))
  }
}
$ui.GridRoute.Add_SelectionChanged({ Show-RouteHops $ui.GridRoute.SelectedItem })

# Shows one result in its server row, the history grid and route-log.csv; returns the verdict.
function Write-RouteResult($row, $res, [string]$now, [switch]$NoRow) {
  $v = Get-RouteVerdict $res.Lat $res.Reached (Get-RouteNormal $row) $res.LastHop
  $ping = Format-RoutePing $res.Lat $res.Reached
  if (-not $NoRow) { $row.Tag = $res; $row.Value1 = $ping; $row.Status = $v.Text; $row.Value2 = $res.Via }
  Add-RouteLogRow $now $row.Name $ping $v.Text $res.Via -Top
  try {
    New-Item -ItemType Directory -Force $TkLogs | Out-Null
    [pscustomobject][ordered]@{ Time = $now; Server = $row.Name; Address = $res.Host; PingMs = [math]::Round($res.Lat); Reached = $res.Reached; Normal = (Get-RouteNormal $row); Level = $v.Level; Verdict = $v.Text; Connection = $res.Via; Path = (($res.Hops | ForEach-Object { if ($_.Got) { '{0}:{1}={2:N0}' -f $_.N, $_.Ip, $_.Best } else { "$($_.N):*" } }) -join ' ') } |
      Export-Csv $RouteLogPath -Append -NoTypeInformation -Encoding UTF8
  } catch { }
  $v
}
function Get-RouteJobList($rows) { @($rows | ForEach-Object { @{ Name = $_.Name; Host = $_.Detail; Ip = $null } }) }
function Set-RouteButtons([bool]$On) { $ui.BtnRoute.IsEnabled = $On; $ui.BtnOptimize.IsEnabled = $On }

function Start-RouteCheck([switch]$Quiet) {
  if (Test-TkBusy) { if (-not $Quiet) { $ui.StatusText.Text = 'Another test is running - try again when it finishes.' }; return }
  $sel = @($RouteRows | Where-Object Selected); if (-not $sel) { if (-not $Quiet) { $ui.StatusText.Text = 'Tick at least one server.' }; return }
  Save-RouteTargets
  foreach ($r in $sel) { $r.Status = 'Checking...' }
  Set-RouteButtons $false
  Start-TkJob $RouteWork -Params @{ List = (Get-RouteJobList $sel); Names = $RouteNames; Paths = $null } -OnDone {
    param($out, $err)
    Set-RouteButtons $true
    $now = Get-Date -Format 'yyyy-MM-dd HH:mm'; $bad = @()
    foreach ($res in @($out)) {
      $row = $RouteRows | Where-Object Detail -eq $res.Host | Select-Object -First 1; if (-not $row) { continue }
      $v = Write-RouteResult $row $res $now
      if ($v.Level -eq 'bad' -and $script:RouteLevels[$res.Host] -ne 'bad') { $bad += "$($row.Name): $($row.Value1)" }
      $script:RouteLevels[$res.Host] = $v.Level
    }
    while ($RouteLogRows.Count -gt 500) { $RouteLogRows.RemoveAt($RouteLogRows.Count - 1) }
    if (-not $ui.GridRoute.SelectedItem -and $RouteRows.Count) { $ui.GridRoute.SelectedIndex = 0 } else { Show-RouteHops $ui.GridRoute.SelectedItem }
    $ui.StatusText.Text = "Route checked at $(Get-Date -Format HH:mm)." + $(if ($script:RouteWatch.IsEnabled) { " Next check in $([int]$script:RouteWatch.Interval.TotalMinutes) min." } else { '' })
    if ($bad -and $ui.ChkRouteAlert.IsChecked) { [void](Show-TkToast 'Bad route right now' (($bad -join '; ') + ' - consider waiting or using your fix before queueing.')) }
  }
}
$ui.BtnRoute.Add_Click({ Start-RouteCheck })

# ---------- optimize best route ----------
# 1. Removes earlier toolkit route changes so everything is measured fresh.
# 2. Measures every ticked server over every internet connection (Ethernet, Wi-Fi, phone hotspot, VPN or gaming tunnel).
# 3. Ranks the servers, and when another connection is clearly faster for a game server, offers to send
#    that server's traffic through it. Routes are kept only until restart and can be undone in Activity History.
# Windows routes are changed only while Valorant is closed.
function Start-RouteOptimize {
  if (Test-TkBusy) { $ui.StatusText.Text = 'Another test is running - try again when it finishes.'; return }
  $sel = @($RouteRows | Where-Object Selected); if (-not $sel) { $ui.StatusText.Text = 'Tick at least one server.'; return }
  $paths = @(Get-TkInternetPaths)
  if (-not $paths) { Show-TkMessage $Window 'No working internet connection was found.' 'Optimize best route' 'OK' 'Warning' | Out-Null; return }
  $pins = @(Get-TkGamePins)
  if (($paths.Count -gt 1 -or $pins) -and (Test-TkValorantRunning)) {
    Show-TkMessage $Window "Close Valorant first.`n`nOptimizing changes Windows network routes, and PC Toolkit only does that while the game is closed. Run it before you start the game." 'Optimize best route' 'OK' 'Warning' | Out-Null; return
  }
  foreach ($p in $pins) { Remove-TkGamePin $p.Prefix; Write-TkHistory 'Network Tools' 'Game route removed' "$($p.Prefix) no longer forced through $($p.Alias)" $null }
  Save-RouteTargets
  foreach ($r in $sel) { $r.Status = $(if ($paths.Count -gt 1) { "Measuring over $($paths.Count) connections..." } else { 'Measuring...' }) }
  Set-RouteButtons $false
  $script:OptPaths = $paths
  Start-TkJob $RouteWork -Params @{ List = (Get-RouteJobList $sel); Names = $RouteNames; Paths = $(if ($paths.Count -gt 1) { $paths } else { $null }) } -OnDone {
    param($out, $err)
    Set-RouteButtons $true
    $paths = $script:OptPaths; $default = $paths[0]
    $now = Get-Date -Format 'yyyy-MM-dd HH:mm'
    $ranking = @(); $offers = @()
    foreach ($row in $RouteRows) {
      $all = @($out | Where-Object { $_.Host -eq $row.Detail }); if (-not $all) { continue }
      # the row shows the connection Windows uses by default; every connection goes to the history
      $cur = if ($paths.Count -gt 1) { $all | Where-Object { $_.IfIndex -eq $default.IfIndex } | Select-Object -First 1 } else { $all[0] }
      if (-not $cur) { $cur = $all[0] }
      foreach ($res in $all) { $v = Write-RouteResult $row $res $now -NoRow:($res -ne $cur); if ($res -eq $cur) { $script:RouteLevels[$res.Host] = $v.Level; $curV = $v } }
      if ($cur.Lat -ge 0) { $ranking += [pscustomobject]@{ Name = $row.Name; Lat = $cur.Lat; Reached = $cur.Reached; Text = $curV.Text } }
      # another connection must be at least 15 ms faster to be worth switching
      $best = $all | Where-Object { $_.Lat -ge 0 } | Sort-Object Lat | Select-Object -First 1
      if ($paths.Count -gt 1 -and $row.Path -and $best -and $best.IfIndex -ne $default.IfIndex -and ($cur.Lat -lt 0 -or $cur.Lat - $best.Lat -ge 15)) {
        $p = $paths | Where-Object IfIndex -eq $best.IfIndex | Select-Object -First 1
        $offers += [pscustomobject]@{ Row = $row; Prefix = $row.Path; Path = $p; From = $cur.Lat; To = $best.Lat; Sure = [bool]$best.Reached }
      }
    }
    while ($RouteLogRows.Count -gt 500) { $RouteLogRows.RemoveAt($RouteLogRows.Count - 1) }
    if (-not $ui.GridRoute.SelectedItem -and $RouteRows.Count) { $ui.GridRoute.SelectedIndex = 0 } else { Show-RouteHops $ui.GridRoute.SelectedItem }

    $lines = @('Servers ranked by ping right now (fastest first):', '')
    $i = 0; foreach ($k in $ranking | Sort-Object Lat) { $i++; $lines += "$i. $($k.Name): $(Format-RoutePing $k.Lat $k.Reached) ms - $($k.Text)".Replace(' ms ms', ' ms') }
    if ($ranking | Where-Object { -not $_.Reached }) { $lines += ''; $lines += "'at least' = that server hides the last part of the route, so its real ping is that number or higher." }
    $lines += ''
    if ($paths.Count -lt 2) {
      $lines += "You have one internet connection ($($default.Alias)), so there is no other route to switch to. Your provider decides this path."
      $lines += ''
      $lines += 'To give Optimize a choice, connect a second route and press it again. For example, turn on a gaming VPN (ExitLag, NoPing, Mudfish or Cloudflare WARP), or connect to a phone hotspot from a different provider over Wi-Fi while Ethernet stays plugged in. It will then measure both and send game traffic through the faster one.'
      Show-TkMessage $Window ($lines -join "`n") 'Optimize best route' 'OK' 'Information' | Out-Null
      $ui.StatusText.Text = 'Optimize finished - one connection, nothing to switch.'
      return
    }
    if (-not $offers) {
      $lines += "Your current connection ($($default.Alias)) is already the fastest route for your game servers (others were not at least 15 ms faster). Nothing was changed."
      Show-TkMessage $Window ($lines -join "`n") 'Optimize best route' 'OK' 'Information' | Out-Null
      $ui.StatusText.Text = 'Optimize finished - already on the best route.'
      return
    }
    $lines += 'A faster route was found:'
    foreach ($o in $offers) { $lines += "- $($o.Row.Name): $(if ($o.From -ge 0) { '{0:N0}' -f $o.From } else { 'no reply' }) ms now -> $('{0:N0}' -f $o.To) ms through $($o.Path.Alias)$(if (-not $o.Sure) { ' (estimate: the server hides the last part - confirm the ping in game)' })" }
    $lines += ''
    $lines += 'Send this game traffic through the faster connection? Everything else stays on your normal connection. It lasts until you restart the PC, and you can undo it in Activity History.'
    if ((Show-TkMessage $Window ($lines -join "`n") 'Optimize best route' 'OKCancel' 'Question') -ne 'OK') { $ui.StatusText.Text = 'Optimize finished - nothing changed.'; return }
    if ($env:TK_SELFTEST) { return }
    $done = @()
    foreach ($o in $offers) {
      try {
        Add-TkGamePin $o.Prefix $o.Path
        Write-TkHistory 'Network Tools' 'Game route optimized' "$($o.Row.Name) ($($o.Prefix)) now goes through $($o.Path.Alias)" @{ Type = 'route'; Prefix = $o.Prefix }
        $o.Row.Value2 = "$($o.Path.Alias) (optimized)"; $done += $o.Row.Name
      } catch { Show-TkMessage $Window "Could not change the route for $($o.Row.Name): $($_.Exception.Message)" 'Optimize best route' 'OK' 'Error' | Out-Null }
    }
    if ($done) { $ui.StatusText.Text = "Optimized: $($done -join ', '). Lasts until restart." }
  }
}
$ui.BtnOptimize.Add_Click({ Start-RouteOptimize })

$script:RouteWatch = New-Object Windows.Threading.DispatcherTimer
$script:RouteWatch.Add_Tick({ Start-RouteCheck -Quiet })
$ui.BtnWatch.Add_Click({
  if ($script:RouteWatch.IsEnabled) { $script:RouteWatch.Stop(); $ui.BtnWatch.Content = 'Start watching'; $ui.WatchMin.IsEnabled = $true; $ui.StatusText.Text = 'Stopped watching the route.'; return }
  $m = 3; [void][int]::TryParse($ui.WatchMin.Text, [ref]$m); $m = [math]::Max(1, [math]::Min(60, $m)); $ui.WatchMin.Text = "$m"
  $script:RouteWatch.Interval = [TimeSpan]::FromMinutes($m); $script:RouteWatch.Start()
  $ui.BtnWatch.Content = 'Stop watching'; $ui.WatchMin.IsEnabled = $false
  Start-RouteCheck -Quiet
})

$ui.BtnRouteAdd.Add_Click({
  $h = $ui.NewRouteHost.Text.Trim(); if (-not $h) { return }
  if ($RouteRows | Where-Object Detail -eq $h) { $ui.StatusText.Text = "$h is already in the list."; return }
  $n = 80; [void][int]::TryParse($ui.NewRouteNormal.Text, [ref]$n)
  $ipv4 = $null; $pin = if ([Net.IPAddress]::TryParse($h, [ref]$ipv4) -and $ipv4.AddressFamily -eq 'InterNetwork') { "$h/32" } else { '' }
  Add-RouteTarget @{ Name = "Custom: $h"; Host = $h; Normal = $n; On = $true; Custom = $true; Pin = $pin }
  $ui.NewRouteHost.Text = ''; Save-RouteTargets
})
$ui.BtnRouteRemove.Add_Click({
  $r = $ui.GridRoute.SelectedItem; if (-not $r) { $ui.StatusText.Text = 'Click a server row first.'; return }
  if ($r.Kind -ne 'custom') { $ui.StatusText.Text = 'Built-in servers cannot be removed - untick them instead.'; return }
  [void]$RouteRows.Remove($r); Save-RouteTargets; Show-RouteHops $null
})

$ui.BtnRouteHelp.Add_Click({
  Show-TkMessage $Window @'
Why your ping changes from match to match

Your internet provider, not your PC, decides which path your game traffic takes to Singapore. Sometimes it uses a short path (say 80 ms), other times a long detour (140 ms or more). Valorant may also put a match on a different Singapore server that your provider routes differently.

No Windows setting, DNS change or "TCP tweak" can change this path. Tools that promise to fix ping that way do not work for game traffic.

What actually works:

1. Prove it to your provider. Press "Start watching" and leave this window open while you play for a few days. Then press "Make ISP report" and send the file to your provider's support. Ask them to check their routing to Riot Games' Singapore servers. The report shows dates, times and where the delay starts.

2. Use a gaming route service, such as ExitLag, NoPing, Mudfish or Cloudflare WARP. These carry your game traffic over their own network path and can avoid the detour. Check that the one you pick supports Valorant. Test it here: check with it turned on, then turned off. The "Connection used" column shows which one was used. Keep it only if the numbers improve.

"Optimize best route" does this for you. With a second connection turned on (a gaming VPN, or a phone hotspot from another provider over Wi-Fi), it measures every server through each connection. It then sends only the game servers' traffic through whichever is faster, until restart. You can undo it in Activity History.

3. When the Singapore route is bad, compare Mumbai in the list. It may be faster at that moment.

This tab only sends normal ping and trace packets to the servers. It never touches Valorant, Vanguard or your game files.
'@ 'How to fix a bad route' 'OK' 'Information' | Out-Null
})

$ui.BtnReport.Add_Click({
  if (-not (Test-Path $RouteLogPath)) { Show-TkMessage $Window 'There is no history yet. Press "Start watching" and let it run while you play, then make the report.' 'ISP report' | Out-Null; return }
  $all = @(Import-Csv $RouteLogPath); $since = (Get-Date).AddDays(-14).ToString('yyyy-MM-dd HH:mm')
  $rows = @($all | Where-Object { $_.Time -ge $since -and $_.Level -ne 'unknown' -and [double]$_.PingMs -ge 0 })
  if (-not $rows) { Show-TkMessage $Window 'No usable checks from the last 14 days yet.' 'ISP report' | Out-Null; return }
  $sb = New-Object Text.StringBuilder
  $first = ($rows | Sort-Object Time | Select-Object -First 1).Time; $lastT = ($rows | Sort-Object Time | Select-Object -Last 1).Time
  [void]$sb.AppendLine('Network route report - latency to game servers')
  [void]$sb.AppendLine("Measurements from $first to $lastT ($($rows.Count) checks).")
  [void]$sb.AppendLine('Method: traceroute (ICMP, TTL-limited). For servers that do not answer ping, the figure is the latency to the last router that answers on the path, so the real latency is at least that.')
  [void]$sb.AppendLine('')
  [void]$sb.AppendLine('Summary')
  foreach ($g in $rows | Group-Object Address) {
    $p = @($g.Group | ForEach-Object { [double]$_.PingMs } | Sort-Object); $med = $p[[int][math]::Floor(($p.Count - 1) / 2)]
    $badRows = @($g.Group | Where-Object Level -eq 'bad'); $goodRows = @($g.Group | Where-Object Level -eq 'good')
    [void]$sb.AppendLine("- $($g.Group[0].Server) ($($g.Name)), normal about $($g.Group[0].Normal) ms:")
    [void]$sb.AppendLine("    lowest $($p[0]) ms, median $med ms, highest $($p[-1]) ms; good $($goodRows.Count) times, bad (more than 35 ms over normal) $($badRows.Count) of $($p.Count) checks.")
    if ($badRows) {
      $hours = ($badRows | ForEach-Object { ([datetime]$_.Time).Hour } | Group-Object | Sort-Object Count -Descending | Select-Object -First 6 | ForEach-Object { '{0:00}:00 ({1}x)' -f [int]$_.Name, $_.Count }) -join ', '
      [void]$sb.AppendLine("    bad route most often around: $hours")
      $b = $badRows | Sort-Object { [double]$_.PingMs } -Descending | Select-Object -First 1
      $gd = $goodRows | Sort-Object { [double]$_.PingMs } | Select-Object -First 1
      [void]$sb.AppendLine("    example bad path  ($($b.Time), $($b.PingMs) ms): $($b.Path)")
      if ($gd) { [void]$sb.AppendLine("    example good path ($($gd.Time), $($gd.PingMs) ms): $($gd.Path)") }
    }
  }
  [void]$sb.AppendLine('')
  [void]$sb.AppendLine('Request: the latency to these destinations changes between a normal value and a much higher one, with no change on my side (same PC, same connection). Please check your routing towards these addresses, especially the hop where the delay first appears in the bad paths above.')
  [void]$sb.AppendLine('')
  [void]$sb.AppendLine('All checks (time, server, address, latency ms, verdict, connection, path as hop:router=ms)')
  foreach ($r in $rows | Sort-Object Time) { [void]$sb.AppendLine("$($r.Time) | $($r.Server) | $($r.Address) | $($r.PingMs) | $($r.Verdict) | $($r.Connection) | $($r.Path)") }
  $file = Join-Path $TkLogs ("ISP-route-report-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmm'))
  Set-Content $file $sb.ToString() -Encoding UTF8
  Write-TkHistory 'Network Tools' 'ISP route report created' $file $null
  if (-not $env:TK_SELFTEST) { Start-Process notepad.exe $file }
  $ui.StatusText.Text = "Report saved: $file"
})

# ---------- DNS ----------
function Load-Adapters {
  $DnsRows.Clear()
  foreach ($a in Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up') {
    $cur = (Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses
    $auto = $false; try { $nic = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter "InterfaceIndex=$($a.ifIndex)"; $auto = -not (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($nic.SettingID)" -Name NameServer -ErrorAction Stop).NameServer } catch { $auto = $true }
    $label = ($cur -join ', ') + $(if ($auto) { '  (automatic)' } else { '  (set manually)' })
    $DnsRows.Add((New-Object TkRow -Property @{ Name = "$($a.Name) - $($a.InterfaceDescription)"; Kind = $(if ($a.PhysicalMediaType -match '802\.11|Wireless') { 'Wi-Fi' } else { 'Ethernet' }); Status = $label; Selected = $true; Tag = @{ Index = $a.ifIndex; Current = $(if ($auto) { 'dhcp' } else { @($cur) }) } }))
  }
}
$ui.BtnDnsApply.Add_Click({
  $name = [string]$ui.DnsPick.SelectedItem; $servers = $DnsPresets[$name]
  $sel = @($DnsRows | Where-Object Selected); if (-not $sel) { return }
  if ((Show-TkMessage $Window "Switch $($sel.Count) adapter(s) to:`n$name`n`nYour connection may blink for a second. You can undo this in Activity History." 'Change DNS' 'OKCancel' 'Question') -ne 'OK') { return }
  foreach ($r in $sel) {
    try { Set-TkDns $r.Tag.Index $servers; Write-TkHistory 'Network Tools' 'DNS changed' "$($r.Name) -> $name" @{ Type = 'dns'; IfIndex = $r.Tag.Index; Servers = $r.Tag.Current } }
    catch { Show-TkMessage $Window "Could not change $($r.Name): $($_.Exception.Message)" 'DNS' 'OK' 'Error' | Out-Null }
  }
  Load-Adapters; $ui.StatusText.Text = "DNS switched to $name."
})
$ui.BtnDnsBench.Add_Click({
  $BenchRows.Clear()
  Start-TkJob {
    param($Presets)
    $domains = 'google.com', 'youtube.com', 'discord.com', 'riotgames.com', 'steampowered.com', 'wikipedia.org', 'microsoft.com', 'cloudflare.com'
    $cur = @(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses } | Select-Object -First 1 -ExpandProperty ServerAddresses)
    foreach ($k in $Presets.Keys) {
      $servers = if ($Presets[$k] -eq 'dhcp') { $cur } else { $Presets[$k] }
      if (-not $servers) { continue }
      $Sync.Status = "Testing $k..."
      $times = @(); $fail = 0
      foreach ($d in $domains) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try { Resolve-DnsName -Name $d -Server $servers[0] -DnsOnly -NoHostsFile -QuickTimeout -Type A -ErrorAction Stop | Out-Null; $times += $sw.Elapsed.TotalMilliseconds } catch { $fail++ }
      }
      [pscustomobject]@{ Name = $(if ($Presets[$k] -eq 'dhcp') { 'Your current DNS' } else { $k }); Avg = $(if ($times) { ($times | Measure-Object -Average).Average } else { 99999 }); Fail = $fail; Servers = ($servers -join ', ') }
    }
  } -Params @{ Presets = $DnsPresets } -OnDone {
    param($out, $err)
    foreach ($o in $out | Sort-Object Avg) { $BenchRows.Add((New-Object TkRow -Property @{ Name = $o.Name; Value1 = $(if ($o.Avg -lt 99999) { '{0:N0} ms' -f $o.Avg } else { 'no answer' }); Value2 = "$($o.Fail)"; Detail = $o.Servers })) }
    $ui.StatusText.Text = 'DNS test done - fastest at the top. (Lookups are cached after the first visit, so differences matter most for new sites.)'
  }
})

# ---------- repair ----------
function Add-Log([string]$t) { $ui.RepairLog.AppendText("[$(Get-Date -Format HH:mm:ss)] $t`r`n"); $ui.RepairLog.ScrollToEnd() }
$ui.BtnFlush.Add_Click({ Clear-DnsClientCache; Add-Log 'DNS cache cleared.'; Write-TkHistory 'Network Tools' 'DNS cache cleared' '' $null })
$ui.BtnRenew.Add_Click({
  if ((Show-TkMessage $Window 'Your internet will drop for a few seconds while a new address is requested. Continue?' 'Renew IP' 'OKCancel' 'Question') -ne 'OK') { return }
  Add-Log 'Releasing and renewing IP address...'
  Start-TkJob { (ipconfig /release | Out-String) + (ipconfig /renew | Out-String) } -OnDone { param($out, $err) Add-Log (($out -join '') -split "`r?`n" | Where-Object { $_ -match 'IPv4|Default Gateway|adapter' } | Out-String).Trim(); Add-Log 'Done.'; Write-TkHistory 'Network Tools' 'IP address renewed' '' $null }
})
$ui.BtnReset.Add_Click({
  if ((Show-TkMessage $Window "Reset Windows networking (Winsock and TCP/IP) to defaults?`n`nUse this only when the internet is broken and nothing else helped. You must restart afterwards. Manually set IP addresses are cleared; VPN apps may need reinstalling." 'Full network reset' 'OKCancel' 'Warning') -ne 'OK') { return }
  Add-Log ((netsh winsock reset | Out-String).Trim()); Add-Log ((netsh int ip reset | Out-String).Trim())
  Add-Log 'Reset done - restart your PC to finish.'; Write-TkHistory 'Network Tools' 'Full network reset' 'Winsock + TCP/IP reset' $null
})

Load-Adapters
$ui.StatusText.Text = 'Press Start test to measure ping and packet loss.'
$Window.Add_Closing({ $pingTimer.Stop(); $script:RouteWatch.Stop(); Stop-TkJobs })
if ($env:TK_SELFTEST) { $ui.PingCount.Text = '10'; $Window.Add_ContentRendered({ Start-RouteOptimize; $ui.BtnPing.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }) }
Register-TkSelfTest $Window 'net' $ui.Tabs
[void]$Window.ShowDialog()

