# Engine functions shared by several tools, the background auto-organizer and the Activity History undo.

# ---------- File organizing ----------
$script:TkCategories = [ordered]@{
  'Images'      = 'jpg jpeg png gif bmp webp heic heif tif tiff svg ico raw cr2 nef arw dng psd avif'
  'Videos'      = 'mp4 mkv avi mov wmv webm flv m4v mpg mpeg 3gp ts'
  'Music'       = 'mp3 wav flac aac ogg m4a wma opus aiff mid'
  'Documents'   = 'pdf doc docx txt rtf odt ods odp xls xlsx xlsm csv ppt pptx md epub pages key numbers'
  'Archives'    = 'zip rar 7z tar gz tgz bz2 xz iso img cab'
  'Installers'  = 'exe msi msix msixbundle appx appxbundle'
  'Code'        = 'ps1 psm1 py js ts jsx tsx html htm css json xml bat cmd sh java c cpp h cs go rs php rb ini cfg conf yml yaml toml sql log reg'
  'Fonts'       = 'ttf otf woff woff2 fon'
  '3D & Design' = 'stl obj fbx blend 3mf ai eps indd fig xd sketch'
  'Torrents'    = 'torrent'
}
$script:TkExtMap = @{}; foreach ($c in $script:TkCategories.Keys) { foreach ($e in $script:TkCategories[$c] -split ' ') { $script:TkExtMap[".$e"] = $c } }
function Get-TkCategory([string]$ext) { $c = $script:TkExtMap[$ext.ToLowerInvariant()]; if ($c) { $c } else { 'Other' } }

function Get-TkFreeName([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $path }
  $d = Split-Path $path -Parent; $b = [IO.Path]::GetFileNameWithoutExtension($path); $e = [IO.Path]::GetExtension($path); $i = 2
  while (Test-Path -LiteralPath (Join-Path $d "$b ($i)$e")) { $i++ }
  Join-Path $d "$b ($i)$e"
}

# Plans moves for the loose files of $Dir. Mode: Type | Date | Both
function Get-TkOrganizePlan([string]$Dir, [string]$Mode = 'Type', [switch]$SkipRecent) {
  $cut = (Get-Date).AddHours(-24)
  foreach ($f in Get-ChildItem -LiteralPath $Dir -File -Force -ErrorAction SilentlyContinue) {
    if ($f.Extension -in '.lnk', '.url', '.crdownload', '.part', '.partial', '.tmp', '.download', '.opdownload') { continue }
    if ($f.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) { continue }
    if ($f.Name -in 'desktop.ini', 'thumbs.db') { continue }
    if ($SkipRecent -and $f.LastWriteTime -gt $cut) { continue }
    $cat = Get-TkCategory $f.Extension
    $sub = switch ($Mode) { 'Date' { '{0}\{1}' -f $f.LastWriteTime.ToString('yyyy'), $f.LastWriteTime.ToString('MM - MMMM', [Globalization.CultureInfo]::InvariantCulture) } 'Both' { "$cat\$($f.LastWriteTime.Year)" } default { $cat } }
    [pscustomobject]@{ Source = $f.FullName; Target = (Join-Path $sub $f.Name); Size = $f.Length }
  }
}

# Executes a plan; returns @{ Moved; Failed; Log }
function Invoke-TkOrganizePlan([string]$Dir, $Plan, [string]$Tool = 'File Organizer') {
  New-Item -ItemType Directory -Force $script:TkLogs | Out-Null
  $log = Join-Path $script:TkLogs ('organize-{0:yyyy-MM-dd_HHmmss}.tsv' -f (Get-Date))
  $lines = New-Object System.Collections.Generic.List[string]; $lines.Add("original`tnew"); $lines.Add("#root`t$Dir")
  $moved = 0; $failed = New-Object System.Collections.Generic.List[string]
  try {
    foreach ($p in $Plan) {
      try {
        if ((Join-Path $Dir $p.Target) -eq $p.Source) { continue }
        $dest = Get-TkFreeName (Join-Path $Dir $p.Target)
        New-Item -ItemType Directory -Force (Split-Path $dest -Parent) | Out-Null
        Move-Item -LiteralPath $p.Source -Destination $dest
        $lines.Add("$($p.Source)`t$dest"); $moved++
      } catch { $failed.Add("$([IO.Path]::GetFileName($p.Source)): $($_.Exception.Message)") }
    }
  } finally { [IO.File]::WriteAllLines($log, $lines, [Text.Encoding]::UTF8) }
  if ($moved) { Write-TkHistory $Tool 'Organized files' "$moved file(s) in $Dir" @{ Type = 'organize'; Log = $log } }
  @{ Moved = $moved; Failed = $failed.ToArray(); Log = $log }
}

# Puts files from an organize log back; returns @{ Back; Skipped }
function Undo-TkOrganizeLog([string]$LogPath) {
  $all = Get-Content $LogPath -Encoding UTF8
  $rootLine = $all | Where-Object { $_ -like "#root`t*" } | Select-Object -First 1
  $orgRoot = if ($rootLine) { ($rootLine -split "`t")[1] } else { $null }
  $entries = @($all | Select-Object -Skip 1 | Where-Object { $_ -and $_ -notlike "#root`t*" } | ForEach-Object { $p = $_ -split "`t"; [pscustomobject]@{ Original = $p[0]; New = $p[1] } })
  $back = 0; $skip = 0; $dirs = New-Object System.Collections.Generic.HashSet[string]
  foreach ($e in $entries) {
    if ((Test-Path -LiteralPath $e.New) -and -not (Test-Path -LiteralPath $e.Original)) {
      New-Item -ItemType Directory -Force (Split-Path $e.Original -Parent) | Out-Null
      Move-Item -LiteralPath $e.New -Destination $e.Original; $back++
      $d = Split-Path $e.New -Parent
      if ($orgRoot) { while ($d -and $d.StartsWith($orgRoot.TrimEnd('\') + '\') -and $d -ne (Split-Path $e.Original -Parent)) { [void]$dirs.Add($d); $d = Split-Path $d -Parent } }
      else { while ($d -and $d.Length -gt (Split-Path $e.Original -Parent).Length) { [void]$dirs.Add($d); $d = Split-Path $d -Parent } }
    } else { $skip++ }
  }
  foreach ($d in ($dirs | Sort-Object Length -Descending)) { if ((Test-Path -LiteralPath $d) -and -not (Get-ChildItem -LiteralPath $d -Force)) { Remove-Item -LiteralPath $d } }
  if ($LogPath -notlike '*.undone') { Rename-Item $LogPath ((Split-Path $LogPath -Leaf) + '.undone') }
  @{ Back = $back; Skipped = $skip }
}

# ---------- Startup items ----------
function Set-TkStartupState($Item, [bool]$On) {
  switch ($Item.Kind) {
    { $_ -in 'Registry', 'Startup folder' } {
      if (-not (Test-Path $Item.Approved)) { New-Item -Path $Item.Approved | Out-Null }
      $bytes = New-Object byte[] 12; $bytes[0] = $(if ($On) { 2 } else { 3 })
      if (-not $On) { [BitConverter]::GetBytes((Get-Date).ToFileTime()).CopyTo($bytes, 4) }
      New-ItemProperty -LiteralPath $Item.Approved -Name $Item.ValueName -PropertyType Binary -Value $bytes -Force | Out-Null
    }
    'Scheduled task' { if ($On) { Enable-ScheduledTask -TaskPath $Item.TaskPath -TaskName $Item.TaskName | Out-Null } else { Disable-ScheduledTask -TaskPath $Item.TaskPath -TaskName $Item.TaskName | Out-Null } }
    'Service' { Set-Service -Name $Item.ServiceName -StartupType $(if ($On) { 'Automatic' } else { 'Manual' }) }
  }
}

# ---------- DNS ----------
function Set-TkDns([int]$IfIndex, $Servers) {
  if (-not $Servers -or $Servers -eq 'dhcp') { Set-DnsClientServerAddress -InterfaceIndex $IfIndex -ResetServerAddresses }
  else { Set-DnsClientServerAddress -InterfaceIndex $IfIndex -ServerAddresses @($Servers) }
  Clear-DnsClientCache
}

# ---------- game routes (Network Tools > Game route > Optimize) ----------
# Internet connections that can carry traffic: interfaces with an IPv4 default route (VPNs often use two /1 halves).
function Get-TkInternetPaths {
  $seen = @{}
  $routes = Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -in '0.0.0.0/0', '0.0.0.0/1', '128.0.0.0/1' }
  foreach ($r in $routes | Sort-Object { $_.RouteMetric + (Get-NetIPInterface -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).InterfaceMetric }) {
    if ($seen[$r.ifIndex]) { continue }
    $a = Get-NetAdapter -InterfaceIndex $r.ifIndex -IncludeHidden -ErrorAction SilentlyContinue
    if ($a -and $a.Status -ne 'Up') { continue }
    if (-not (Get-NetIPAddress -InterfaceIndex $r.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue)) { continue }
    $seen[$r.ifIndex] = $true
    [pscustomobject]@{ IfIndex = [int]$r.ifIndex; Alias = $r.InterfaceAlias; NextHop = $r.NextHop }
  }
}
# Routes added by Optimize live only in the active store (gone after a restart) and are tracked in settings.
function Get-TkGamePins { @(Get-TkSetting 'GamePins' @()) | Where-Object { $_ -and (Get-NetRoute -DestinationPrefix $_.Prefix -PolicyStore ActiveStore -ErrorAction SilentlyContinue) } }
function Add-TkGamePin([string]$Prefix, $Path) {
  Get-NetRoute -DestinationPrefix $Prefix -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
  New-NetRoute -DestinationPrefix $Prefix -InterfaceIndex $Path.IfIndex -NextHop $Path.NextHop -RouteMetric 1 -PolicyStore ActiveStore -ErrorAction Stop | Out-Null
  $list = @(@(Get-TkSetting 'GamePins' @()) | Where-Object { $_ -and $_.Prefix -ne $Prefix }) + @([pscustomobject]@{ Prefix = $Prefix; IfIndex = $Path.IfIndex; Alias = $Path.Alias })
  Save-TkSetting 'GamePins' $list
}
function Remove-TkGamePin([string]$Prefix) {
  Get-NetRoute -DestinationPrefix $Prefix -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
  Save-TkSetting 'GamePins' @(@(Get-TkSetting 'GamePins' @()) | Where-Object { $_ -and $_.Prefix -ne $Prefix })
}
# Only checks whether the game is open (by process name); never touches it.
function Test-TkValorantRunning { [bool](Get-Process -Name 'VALORANT', 'VALORANT-Win64-Shipping' -ErrorAction SilentlyContinue) }

# ---------- Game Mode ----------
$script:TkNeverClose = 'explorer dwm csrss winlogon wininit services lsass svchost System Idle smss audiodg fontdrvhost sihost ctfmon RuntimeBroker ShellExperienceHost StartMenuExperienceHost SearchHost SearchApp TextInputHost ApplicationFrameHost SecurityHealthSystray SecurityHealthService powershell pwsh conhost dllhost taskhostw WmiPrvSE spoolsv vgc vgtray RiotClientServices RiotClientUx RiotClientCrashHandler VALORANT VALORANT-Win64-Shipping deadlock steam steamwebhelper MSIAfterburner RTSS RTSSHooksLoader64 EncoderServer64 nvcontainer NVDisplay.Container winws LockApp UserOOBEBroker' -split ' '

Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Diagnostics;
public static class TkMem {
  [DllImport("ntdll.dll")] static extern int NtSetSystemInformation(int cls, ref int info, int len);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr h, int acc, out IntPtr tok);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool LookupPrivilegeValue(string sys, string name, out long luid);
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct TP { public int Count; public long Luid; public int Attr; }
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr tok, bool dis, ref TP n, int len, IntPtr p, IntPtr r);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  // Empties the standby list (cached memory Windows keeps around). Returns NTSTATUS (0 = success).
  public static int PurgeStandby() {
    IntPtr t; if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0x28, out t)) return -1;
    try { TP tp = new TP(); tp.Count = 1; tp.Attr = 2; LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out tp.Luid); AdjustTokenPrivileges(t, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero); }
    finally { CloseHandle(t); }
    int cmd = 4; return NtSetSystemInformation(80, ref cmd, 4);
  }
}
'@

function Get-TkActiveScheme { $o = powercfg /getactivescheme; if ("$o" -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') { $Matches[1] } }
function Get-TkFastScheme {
  $list = powercfg /list | Out-String
  foreach ($g in 'e9a42b02-d5df-448d-aa00-03f14749eb61', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') { if ($list -match $g) { return $g } }
  $m = [regex]::Match($list, '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\s+\((Ultimate Performance|High performance)\)'); if ($m.Success) { return $m.Groups[1].Value }
  $o = powercfg -duplicatescheme 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c | Out-String
  if ($o -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') { $Matches[1] }
}
function Get-TkFreeRamBytes { [long](Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory).FreeAndZeroPageListBytes }

function Start-TkGameMode([string[]]$AppNames, [bool]$Power = $true, [bool]$Purge = $true) {
  $state = [ordered]@{ Active = $true; Started = (Get-Date).ToString('s'); PrevScheme = $null; Closed = @(); FreedMB = 0 }
  $before = Get-TkFreeRamBytes
  $closed = New-Object System.Collections.Generic.List[object]
  foreach ($n in $AppNames) {
    if ($n -in $script:TkNeverClose) { continue }
    $procs = @(Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId })
    if (-not $procs) { continue }
    $path = ($procs | Where-Object { $_.Path } | Select-Object -First 1).Path
    foreach ($p in $procs) { try { [void]$p.CloseMainWindow() } catch { } }
    Start-Sleep -Milliseconds 1500
    Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $closed.Add([pscustomobject]@{ Name = $n; Path = $path })
  }
  $state.Closed = $closed.ToArray()
  if ($Power) { $prev = Get-TkActiveScheme; $fast = Get-TkFastScheme; if ($fast -and $prev -ne $fast) { powercfg /setactive $fast; $state.PrevScheme = $prev } }
  if ($Purge) { Start-Sleep -Milliseconds 500; [void][TkMem]::PurgeStandby() }
  $state.FreedMB = [math]::Round(((Get-TkFreeRamBytes) - $before) / 1MB)
  Save-TkSetting 'GameModeState' ([pscustomobject]$state)
  Write-TkHistory 'Game Mode' 'Game Mode on' ("Closed: {0}; power plan {1}; {2} MB RAM freed" -f $(if ($closed.Count) { ($closed.Name -join ', ') } else { 'nothing' }), $(if ($state.PrevScheme) { 'switched to High performance' } else { 'unchanged' }), $state.FreedMB)
  [pscustomobject]$state
}

function Stop-TkGameMode([bool]$Reopen = $true) {
  $st = Get-TkSetting 'GameModeState'
  if (-not $st -or -not $st.Active) { return $null }
  if ($st.PrevScheme) { powercfg /setactive $st.PrevScheme }
  $reopened = @()
  if ($Reopen) { foreach ($c in @($st.Closed)) { if ($c.Path -and (Test-Path $c.Path) -and -not (Get-Process -Name $c.Name -ErrorAction SilentlyContinue)) { try { Start-Process $c.Path; $reopened += $c.Name } catch { } } } }
  Save-TkSetting 'GameModeState' ([pscustomobject]@{ Active = $false })
  Write-TkHistory 'Game Mode' 'Game Mode off' ("Power plan restored: {0}; reopened: {1}" -f [bool]$st.PrevScheme, $(if ($reopened) { $reopened -join ', ' } else { 'nothing' }))
  [pscustomobject]@{ Reopened = $reopened; PowerRestored = [bool]$st.PrevScheme }
}

# ---------- scheduled tasks created by the toolkit ----------
function Register-TkTask([string]$Name, [string]$Script, [string]$Arguments, $Trigger, [switch]$Elevated) {
  $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $action = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $script:TkRoot $Script)`" $Arguments"
  $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel $(if ($Elevated) { 'Highest' } else { 'Limited' })
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
  Register-ScheduledTask -TaskPath '\PC Toolkit\' -TaskName $Name -Action $action -Trigger $Trigger -Principal $principal -Settings $settings -Force | Out-Null
}
function Get-TkTask([string]$Name) { Get-ScheduledTask -TaskPath '\PC Toolkit\' -TaskName $Name -ErrorAction SilentlyContinue }
function Remove-TkTask([string]$Name) { Unregister-ScheduledTask -TaskPath '\PC Toolkit\' -TaskName $Name -Confirm:$false -ErrorAction SilentlyContinue }
