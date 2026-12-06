# PC Toolkit - weekly driver check (run by the scheduled task "\PC Toolkit\Driver check"). No window; shows a notification if updates exist.
param([switch]$Quiet)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
. (Join-Path $PSScriptRoot 'DriverEngine.ps1')
$log = Join-Path $script:TkLogs 'driver-check.log'
New-Item -ItemType Directory -Force $script:TkLogs | Out-Null
$found = New-Object System.Collections.Generic.List[string]
try { foreach ($v in @(Find-DmVendorUpdates | Where-Object UpdateAvailable)) { $found.Add("$($v.Component) $($v.Latest)") } } catch { Add-Content $log "$(Get-Date -f s)  manufacturer check failed: $($_.Exception.Message)" -Encoding UTF8 }
try { foreach ($u in @(Find-DmDriverUpdates)) { $found.Add($u.Title) } } catch { Add-Content $log "$(Get-Date -f s)  Windows Update check failed: $($_.Exception.Message)" -Encoding UTF8 }
Add-Content $log "$(Get-Date -f s)  $($found.Count) update(s): $($found -join '; ')" -Encoding UTF8
Save-TkSetting 'LastDriverCheck' ([pscustomobject]@{ Time = (Get-Date).ToString('s'); Count = $found.Count; Items = @($found) })
if ($found.Count -and -not $Quiet -and -not $env:TK_SELFTEST) {
  [void](Show-TkToast "$($found.Count) driver update(s) available" ((($found | Select-Object -First 3) -join ', ') + ' - open PC Toolkit > Driver Updates to install.'))
}
$found

