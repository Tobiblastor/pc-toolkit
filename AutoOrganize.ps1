# PC Toolkit - daily auto-organize (run by the scheduled task "\PC Toolkit\Auto organize"). No window.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1'); . (Join-Path $PSScriptRoot 'Core.ps1')
$log = Join-Path $script:TkLogs 'auto-organize.log'
New-Item -ItemType Directory -Force $script:TkLogs | Out-Null
$total = 0
foreach ($a in @(Get-TkSetting 'AutoOrganize' @() | Where-Object { $_.Folder })) {
  try {
    if (-not (Test-Path -LiteralPath $a.Folder -PathType Container)) { Add-Content $log "$(Get-Date -f s)  $($a.Folder): folder not found" -Encoding UTF8; continue }
    $plan = @(Get-TkOrganizePlan $a.Folder $a.Mode -SkipRecent)
    if (-not $plan) { Add-Content $log "$(Get-Date -f s)  $($a.Folder): nothing to do" -Encoding UTF8; continue }
    $r = Invoke-TkOrganizePlan $a.Folder $plan 'Auto organize'
    $total += $r.Moved
    Add-Content $log "$(Get-Date -f s)  $($a.Folder): moved $($r.Moved), failed $($r.Failed.Count)" -Encoding UTF8
  } catch { Add-Content $log "$(Get-Date -f s)  $($a.Folder): ERROR $($_.Exception.Message)" -Encoding UTF8 }
}
if ($total -and -not $env:TK_SELFTEST) { [void](Show-TkToast 'PC Toolkit tidied your folders' "$total file(s) organized. Open Activity History to see or undo.") }
