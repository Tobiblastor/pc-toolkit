# Driver Manager engine: detection, Windows Update driver search/install, driver-store analysis and cleanup.
# Dot-sourced by DriverManager.ps1 (UI) and by its background workers. Requires administrator rights.

function Write-DmLog([string]$msg) {
  if ($Sync -and $Sync.Log) { $Sync.Log.Enqueue(('[{0:HH:mm:ss}] {1}' -f (Get-Date), $msg)) } else { Write-Host $msg }
}
function Set-DmStatus([string]$msg) { if ($Sync) { $Sync.Status = $msg }; Write-DmLog $msg }

function Get-DmVersionKey([string]$v) { try { [version]($v -replace '[^\d\.]', '') } catch { [version]'0.0' } }

# ---------- Installed drivers (devices that are connected now) ----------
function Get-DmInstalledDrivers {
  $present = @{}
  Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | ForEach-Object { $present[$_.InstanceId] = $true }
  Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -and $_.InfName -and $_.DeviceID -and $present[$_.DeviceID] } | ForEach-Object {
    [pscustomobject]@{
      DeviceName = $_.DeviceName
      DeviceClass = $_.DeviceClass
      Provider = $_.DriverProviderName
      Version = $_.DriverVersion
      Date = if ($_.DriverDate) { $_.DriverDate.ToString('yyyy-MM-dd') } else { '' }
      InfName = $_.InfName
      DeviceId = $_.DeviceID
    }
  } | Sort-Object DeviceClass, DeviceName
}

# hardware/compatible ID (upper case) -> list of device instance IDs
function Get-DmHardwareIdMap {
  $map = @{}
  foreach ($e in Get-CimInstance Win32_PnPEntity) {
    foreach ($id in @($e.HardwareID) + @($e.CompatibleID)) {
      if (-not $id) { continue }
      $k = $id.ToUpperInvariant()
      if (-not $map.ContainsKey($k)) { $map[$k] = New-Object System.Collections.Generic.List[string] }
      $map[$k].Add($e.PNPDeviceID)
    }
  }
  $map
}

# ---------- Windows Update ----------
function New-DmUpdateSession { $s = New-Object -ComObject Microsoft.Update.Session; $s.ClientApplicationID = 'Driver Manager'; $s }

function Find-DmDriverUpdates {
  $searcher = (New-DmUpdateSession).CreateUpdateSearcher()
  $searcher.Online = $true
  $res = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
  $map = Get-DmHardwareIdMap
  foreach ($u in $res.Updates) {
    $ver = if ($u.Title -match '(\d+(\.\d+){2,})\s*$') { $Matches[1] } else { '' }
    $date = try { ([datetime]$u.DriverVerDate).ToString('yyyy-MM-dd') } catch { '' }
    $hw = [string]$u.DriverHardwareID
    $devs = if ($hw -and $map.ContainsKey($hw.ToUpperInvariant())) { @($map[$hw.ToUpperInvariant()]) } else { @() }
    [pscustomobject]@{
      UpdateId = $u.Identity.UpdateID
      Title = $u.Title
      Model = $u.DriverModel
      Manufacturer = $u.DriverManufacturer
      Class = $u.DriverClass
      HardwareId = $hw
      Version = $ver
      Date = $date
      SizeMB = [math]::Round($u.MaxDownloadSize / 1MB, 1)
      DeviceIds = $devs
    }
  }
}

function Install-DmDriverUpdates([string[]]$UpdateIds) {
  $session = New-DmUpdateSession
  $searcher = $session.CreateUpdateSearcher(); $searcher.Online = $true
  Set-DmStatus 'Preparing driver updates...'
  $found = $searcher.Search("IsInstalled=0 and Type='Driver'")
  $todo = @($found.Updates | Where-Object { $UpdateIds -contains $_.Identity.UpdateID })
  $codes = @{ 0 = 'Not started'; 1 = 'In progress'; 2 = 'Installed'; 3 = 'Installed with errors'; 4 = 'Failed'; 5 = 'Aborted' }
  $i = 0
  foreach ($u in $todo) {
    $i++
    $result = [pscustomobject]@{ UpdateId = $u.Identity.UpdateID; Title = $u.Title; Result = ''; RebootRequired = $false; Error = '' }
    try {
      if (-not $u.EulaAccepted) { $u.AcceptEula() }
      $coll = New-Object -ComObject Microsoft.Update.UpdateColl; [void]$coll.Add($u)
      Set-DmStatus "Downloading $i of $($todo.Count): $($u.Title)"
      $dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll; $dr = $dl.Download()
      if ($dr.ResultCode -notin 2, 3) { throw "Download failed ($($codes[[int]$dr.ResultCode]), HRESULT 0x{0:X8})" -f $dr.HResult }
      Set-DmStatus "Installing $i of $($todo.Count): $($u.Title)"
      $inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll; $ir = $inst.Install()
      $ur = $ir.GetUpdateResult(0)
      $result.Result = $codes[[int]$ur.ResultCode]; $result.RebootRequired = [bool]$ur.RebootRequired
      if ($ur.ResultCode -notin 2, 3) { $result.Error = 'HRESULT 0x{0:X8}' -f $ur.HResult }
    } catch { $result.Result = 'Failed'; $result.Error = $_.Exception.Message }
    Write-DmLog "$($result.Result): $($u.Title) $($result.Error)"
    $result
  }
  $missing = @($UpdateIds | Where-Object { $_ -notin @($todo | ForEach-Object { $_.Identity.UpdateID }) })
  foreach ($m in $missing) { [pscustomobject]@{ UpdateId = $m; Title = $m; Result = 'No longer offered'; RebootRequired = $false; Error = '' } }
}

# ---------- Driver store analysis ----------
function Get-DmDriverStoreReport {
  $all = @(Get-PnpDevice -ErrorAction SilentlyContinue)
  # Ask Windows' own PnP utility which devices each driver package is installed on (authoritative, includes extensions)
  $raw = & pnputil.exe /enum-drivers /devices | Out-String
  $use = @{}
  foreach ($block in ($raw -split '(?m)(?=^Published Name:)')) {
    if ($block -notmatch '(?m)^Published Name:\s+(\S+)') { continue }
    $inf = $Matches[1].ToLowerInvariant()
    $use[$inf] = @{ P = New-Object System.Collections.Generic.List[string]; G = New-Object System.Collections.Generic.List[string] }
    foreach ($dm in [regex]::Matches($block, '(?ms)Instance ID:\s+(?<id>[^\r\n]+)\s+Device Description:\s+(?<name>[^\r\n]+)\s+Status:\s+(?<st>[^\r\n]+)')) {
      $name = $dm.Groups['name'].Value.Trim()
      if ($dm.Groups['st'].Value.Trim() -eq 'Disconnected') { $use[$inf].G.Add($name) } else { $use[$inf].P.Add($name) }
    }
  }
  if ($use.Count -eq 0 -or -not ($use.Values | Where-Object { $_.P.Count -gt 0 })) { throw 'Could not read which devices use each driver package - cleanup analysis stopped to stay safe.' }
  $pkgs = @(Get-WindowsDriver -Online -ErrorAction Stop)
  $groups = $pkgs | Group-Object { '{0}|{1}|{2}' -f (Split-Path $_.OriginalFileName -Leaf).ToLowerInvariant(), $_.ProviderName, $_.ClassName }
  $newest = @{}
  foreach ($g in $groups) { $newest[$g.Name] = $g.Group | Sort-Object { Get-DmVersionKey $_.Version }, Date -Descending | Select-Object -First 1 }

  $packages = foreach ($p in $pkgs) {
    $inf = $p.Driver.ToLowerInvariant()
    $key = '{0}|{1}|{2}' -f (Split-Path $p.OriginalFileName -Leaf).ToLowerInvariant(), $p.ProviderName, $p.ClassName
    $u = $use[$inf]; $pc = if ($u) { $u.P.Count } else { 0 }; $gc = if ($u) { $u.G.Count } else { 0 }
    $top = $newest[$key]
    $status = ''; $kind = ''; $canSelect = $true; $selected = $false
    if ($pc -gt 0) { $status = 'In use'; $kind = 'InUse'; $canSelect = $false }
    elseif ($top -and $top.Driver -ne $p.Driver -and (Get-DmVersionKey $top.Version) -ge (Get-DmVersionKey $p.Version)) {
      $status = "Old version (v$($top.Version) is installed)"; $kind = 'Old'; $selected = $true
    }
    elseif ($gc -gt 0) { $status = 'Only for disconnected devices'; $kind = 'Ghost' }
    else { $status = 'Not used by any device'; $kind = 'Unused' }
    if ($p.BootCritical -and $canSelect) { $canSelect = $false; $selected = $false; $status += ' - boot-critical, protected' }
    # These are used by software / the network or print stack, not by devices, so "no devices" does not mean unused
    if ($canSelect -and $p.ClassName -in 'NetService', 'NetTrans', 'NetClient', 'Printer', 'HSM', 'LegacyDriver', 'Extension') {
      $canSelect = $false; $selected = $false; $status = 'Used by software, not a device - protected'
    }
    $usedBy = if ($u) { (@($u.P) + @($u.G | ForEach-Object { "$_ (disconnected)" })) -join '; ' } else { '' }
    [pscustomobject]@{
      Inf = $p.Driver; OriginalName = (Split-Path $p.OriginalFileName -Leaf); Provider = $p.ProviderName; Class = $p.ClassName
      Version = $p.Version; Date = if ($p.Date) { ([datetime]$p.Date).ToString('yyyy-MM-dd') } else { '' }
      Status = $status; Kind = $kind; CanSelect = $canSelect; Selected = $selected; UsedBy = $usedBy
    }
  }

  $ghosts = foreach ($d in $all) {
    if ($d.Present -or $d.InstanceId -match '^(ROOT|HTREE)\\') { continue }
    [pscustomobject]@{
      Name = if ($d.FriendlyName) { $d.FriendlyName } else { '(unnamed device)' }
      Class = $d.Class; InstanceId = $d.InstanceId
    }
  }
  [pscustomobject]@{ Packages = @($packages | Sort-Object Kind, Class, OriginalName); Ghosts = @($ghosts | Sort-Object Class, Name) }
}

# ---------- Cleanup (always backs up first, never forces removal of in-use drivers) ----------
function Invoke-DmCleanup([string[]]$Infs, [string[]]$GhostIds, [string]$BackupRoot) {
  $results = New-Object System.Collections.Generic.List[object]
  $dir = Join-Path $BackupRoot (Get-Date -Format 'yyyy-MM-dd_HHmmss')
  New-Item -ItemType Directory -Force $dir | Out-Null
  Set-DmStatus 'Creating a system restore point (skipped if System Restore is off)...'
  try { Checkpoint-Computer -Description 'Driver Manager cleanup' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop; Write-DmLog 'Restore point created.' }
  catch { Write-DmLog "Restore point not created: $($_.Exception.Message)" }

  $i = 0
  foreach ($inf in $Infs) {
    $i++; Set-DmStatus "Backing up and removing driver package $i of $($Infs.Count): $inf"
    $target = Join-Path $dir ($inf -replace '\.inf$', '')
    New-Item -ItemType Directory -Force $target | Out-Null
    $exp = & pnputil.exe /export-driver $inf $target 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { $results.Add([pscustomobject]@{ Item = $inf; Result = 'Skipped (backup failed)'; Detail = $exp.Trim() }); continue }
    $del = & pnputil.exe /delete-driver $inf 2>&1 | Out-String
    $ok = $LASTEXITCODE -in 0, 3010
    $results.Add([pscustomobject]@{ Item = $inf; Result = $(if ($ok) { 'Removed (backed up)' } else { 'Not removed (Windows refused - probably still needed)' }); Detail = $del.Trim() })
    Write-DmLog "$inf -> $($results[-1].Result)"
  }

  $i = 0
  foreach ($id in $GhostIds) {
    $i++; Set-DmStatus "Removing disconnected device record $i of $($GhostIds.Count)"
    $out = & pnputil.exe /remove-device $id 2>&1 | Out-String
    $ok = $LASTEXITCODE -in 0, 3010
    $results.Add([pscustomobject]@{ Item = $id; Result = $(if ($ok) { 'Device record removed' } else { 'Not removed' }); Detail = $out.Trim() })
    Write-DmLog "$id -> $($results[-1].Result)"
  }

  @"
These are driver packages Driver Manager removed on $(Get-Date -Format 'yyyy-MM-dd HH:mm').
To put ALL of them back, right-click RESTORE-ALL.cmd and choose 'Run as administrator'.
To put back just one, run as admin:  pnputil /add-driver "<folder>\*.inf" /install
"@ | Set-Content (Join-Path $dir 'README.txt') -Encoding UTF8
  "@echo off`r`npnputil /add-driver `"%~dp0*.inf`" /subdirs /install`r`npause" | Set-Content (Join-Path $dir 'RESTORE-ALL.cmd') -Encoding ASCII
  [pscustomobject]@{ BackupFolder = $dir; Results = $results.ToArray() }
}


# Official manufacturer checks
. (Join-Path $PSScriptRoot 'DriverVendors.ps1')
