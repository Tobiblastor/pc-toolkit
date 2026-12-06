# Official manufacturer driver checks (NVIDIA, AMD, ASUS) for Driver Manager.
# Only hardware model names are sent to the manufacturers; nothing personal.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$script:DmUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'

function Get-DmWeb([string]$Url) { (Invoke-WebRequest $Url -UseBasicParsing -UserAgent $script:DmUA -TimeoutSec 40).Content }

function New-DmVendorItem {
  param($Source, $Component, $Installed, $Latest, $Released, $Url, $Referer = '', $Size = '', $Kind = 'exe', $Signer = '', [string[]]$DeviceIds = @(), $Status = '', [bool]$Update = $false)
  [pscustomobject]@{ Source = $Source; Component = $Component; Installed = $Installed; Latest = $Latest; Released = $Released; Url = $Url; Referer = $Referer
    Size = $Size; Kind = $Kind; Signer = $Signer; DeviceIds = $DeviceIds; Status = $Status; UpdateAvailable = $Update }
}

# Returns $null when the two version strings are not in a comparable format
function Compare-DmVersion([string]$a, [string]$b) {
  $pa = $a -split '\.'; $pb = $b -split '\.'
  if ($pa.Count -ne $pb.Count -or $pa[0] -ne $pb[0]) { return $null }
  for ($i = 0; $i -lt $pa.Count; $i++) {
    $x = 0L; $y = 0L
    if (-not [long]::TryParse($pa[$i], [ref]$x) -or -not [long]::TryParse($pb[$i], [ref]$y)) { return $null }
    if ($x -ne $y) { return [math]::Sign($x - $y) }
  }
  0
}

function Get-DmPresentDrivers {
  $present = @{}; Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | ForEach-Object { $present[$_.InstanceId] = $true }
  @(Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceID -and $present[$_.DeviceID] })
}

# ---------- NVIDIA ----------
function Find-DmNvidiaUpdates($drivers) {
  $gpus = @($drivers | Where-Object { $_.DeviceClass -eq 'DISPLAY' -and $_.DeviceName -match '^NVIDIA ' })
  if (-not $gpus) { return }
  [xml]$products = Get-DmWeb 'https://www.nvidia.com/Download/API/lookupValueSearch.aspx?TypeID=3'
  foreach ($g in $gpus) {
    $name = $g.DeviceName -replace '^NVIDIA\s+', ''
    $installed = ''
    $digits = $g.DriverVersion -replace '\.', ''
    if ($digits.Length -ge 5) { $l5 = $digits.Substring($digits.Length - 5); $installed = '{0}.{1}' -f $l5.Substring(0, 3), $l5.Substring(3) }
    try {
      $p = $products.LookupValueSearch.LookupValues.LookupValue | Where-Object { $_.Name -eq $name } | Select-Object -First 1
      if (-not $p) { throw "NVIDIA has no download entry named '$name'" }
      $os = if ([Environment]::OSVersion.Version.Build -ge 22000) { 135 } else { 57 }
      $j = Get-DmWeb ("https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&psid={0}&pfid={1}&osID={2}&languageCode=1033&beta=0&isWHQL=1&dltype=-1&dch=1&upCRD=0&qnf=0&sort1=0&numberOfResults=1" -f $p.ParentID, $p.Value, $os) | ConvertFrom-Json
      $info = $j.IDS[0].downloadInfo
      if (-not $info.Version) { throw 'NVIDIA lookup returned no driver' }
      $rel = try { [datetime]::ParseExact($info.ReleaseDateTime, 'ddd MMM dd, yyyy', [Globalization.CultureInfo]::InvariantCulture).ToString('yyyy-MM-dd') } catch { $info.ReleaseDateTime }
      $cmp = if ($installed) { [math]::Sign([decimal]::Parse($info.Version, [Globalization.CultureInfo]::InvariantCulture) - [decimal]::Parse($installed, [Globalization.CultureInfo]::InvariantCulture)) } else { 1 }
      New-DmVendorItem -Source 'NVIDIA' -Component "$name - Game Ready driver" -Installed $installed -Latest $info.Version -Released $rel `
        -Url $info.DownloadURL -Size $info.DownloadURLFileSize -Kind 'exe' -Signer 'NVIDIA' -DeviceIds @($g.DeviceID) `
        -Status $(if ($cmp -gt 0) { 'Update available' } else { 'Up to date' }) -Update ($cmp -gt 0)
    } catch {
      New-DmVendorItem -Source 'NVIDIA' -Component $name -Installed $installed -Latest '' -Status "Could not check: $($_.Exception.Message)"
    }
  }
}

# ---------- AMD chipset ----------
function Find-DmAmdChipsetUpdate($boardName, $asusChipset) {
  $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Manufacturer
  if ($cpu -notmatch 'AMD') { return }
  $inst = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -match '^AMD Chipset Software' } | Select-Object -First 1
  $installed = if ($inst) { [string]$inst.DisplayVersion } else { '' }
  $latest = ''; $url = ''; $released = ''; $source = 'AMD'
  if ($boardName -match '\b(X870E|X870|B850|B840|X670E|X670|B650E|B650|A620|X570|B550|A520|X470|B450|X370|B350|A320)\b') {
    $chip = $Matches[1].ToLowerInvariant(); $sock = if ($chip -match '^(x870|b850|b840|x670|b650|a620)') { 'am5' } else { 'am4' }
    try {
      $page = Get-DmWeb "https://www.amd.com/en/support/downloads/drivers.html/chipsets/$sock/$chip.html"
      $m = [regex]::Match($page, 'https://drivers\.amd\.com/drivers/amd_chipset_software_([\d\.]+)\.exe')
      if ($m.Success) { $latest = $m.Groups[1].Value.TrimEnd('.'); $url = $m.Value }
    } catch { }
  }
  if (-not $latest -and $asusChipset) { $latest = $asusChipset.Version; $url = $asusChipset.Url; $released = $asusChipset.Released; $source = 'ASUS' }
  if (-not $latest) { return New-DmVendorItem -Source 'AMD' -Component 'AMD Chipset Software' -Installed $installed -Status 'Could not check: AMD site did not answer' }
  if ($asusChipset -and $asusChipset.Version -eq $latest) { $released = $asusChipset.Released }
  $cmp = if ($installed) { Compare-DmVersion $latest $installed } else { 1 }
  $status = if (-not $installed) { 'Not installed as a package - official package recommended' } elseif ($cmp -gt 0) { 'Update available' } else { 'Up to date' }
  New-DmVendorItem -Source $source -Component 'AMD Chipset Software' -Installed $(if ($installed) { $installed } else { '(individual drivers only)' }) -Latest $latest -Released $released `
    -Url $url -Referer 'https://www.amd.com/' -Kind $(if ($url -like '*.zip*') { 'zip' } else { 'exe' }) -Signer 'Advanced Micro Devices|AMD|ASUSTeK' -Status $status -Update ($cmp -gt 0)
}

# ---------- ASUS motherboard drivers (LAN / Wi-Fi / Bluetooth / Audio) ----------
function Find-DmAsusUpdates($drivers, $boardName) {
  $os = if ([Environment]::OSVersion.Version.Build -ge 22000) { 52 } else { 45 }
  $j = Get-DmWeb ("https://www.asus.com/support/api/product.asmx/GetPDDrivers?website=global&model={0}&pdhashedid=&osid={1}" -f [uri]::EscapeDataString($boardName), $os) | ConvertFrom-Json
  if ($j.Status -ne 'SUCCESS') { throw "ASUS has no driver list for '$boardName'" }
  $files = @{}
  foreach ($c in $j.Result.Obj) {
    $files[$c.Name] = @($c.Files | ForEach-Object {
      [pscustomobject]@{ Title = ($_.Title -replace '<[^>]+>', ' '); Version = $_.Version; Released = ($_.ReleaseDate -replace '/', '-'); Size = $_.FileSize
        Url = ($_.DownloadUrl.Global -replace ' ', '%20') }
    } | Sort-Object Released -Descending)
  }
  $chipset = $files['Chipset'] | Select-Object -First 1

  $rules = @(
    @{ Cat = 'LAN'; Label = 'Ethernet'; Match = { $_.DeviceClass -eq 'NET' -and $_.DeviceName -match 'Ethernet|GbE|Family Controller|LAN' -and $_.DeviceName -notmatch 'Wi-?Fi|Wireless|802\.11|Virtual|Bluetooth' -and $_.DriverProviderName -notmatch '^Microsoft' } }
    @{ Cat = 'Wireless'; Label = 'Wi-Fi'; Match = { $_.DeviceClass -eq 'NET' -and $_.DeviceName -match 'Wi-?Fi|Wireless|802\.11' -and $_.DeviceName -notmatch 'Virtual|Direct' -and $_.DriverProviderName -notmatch '^Microsoft' } }
    @{ Cat = 'Bluetooth'; Label = 'Bluetooth'; Match = { $_.DeviceClass -eq 'BLUETOOTH' -and $_.DriverProviderName -notmatch '^Microsoft' } }
    @{ Cat = 'Audio'; Label = 'Audio'; Match = { $_.DeviceClass -eq 'MEDIA' -and $_.DeviceName -match 'Realtek.*Audio|Realtek USB Audio' } }
  )
  $items = foreach ($r in $rules) {
    $dev = $drivers | Where-Object $r.Match | Select-Object -First 1
    if (-not $dev -or -not $files[$r.Cat]) { continue }
    $vendor = ($dev.DriverProviderName + ' ' + $dev.DeviceName) | Select-String -Pattern 'Realtek|Intel|MediaTek|Qualcomm|Killer|AMD' | ForEach-Object { $_.Matches[0].Value } | Select-Object -First 1
    $cands = @($files[$r.Cat] | Where-Object { -not $vendor -or $_.Title -match $vendor })
    $chipTok = [regex]::Match($dev.DeviceName, '\b\d{4}[A-Z]{0,2}\b').Value
    if ($chipTok -and ($cands | Where-Object { $_.Title -match $chipTok })) { $cands = @($cands | Where-Object { $_.Title -match $chipTok }) }
    $best = $cands | Select-Object -First 1
    if (-not $best) { continue }
    $cmp = Compare-DmVersion $best.Version $dev.DriverVersion
    $status = if ($null -eq $cmp) { 'Different version scheme - compare manually' } elseif ($cmp -gt 0) { 'Update available' } elseif ($cmp -lt 0) { 'Installed is newer than the official board driver' } else { 'Up to date' }
    New-DmVendorItem -Source 'ASUS' -Component "$($r.Label): $($dev.DeviceName)" -Installed $dev.DriverVersion -Latest $best.Version -Released $best.Released `
      -Url $best.Url -Size $best.Size -Kind 'zip' -Signer 'Realtek|Intel|MediaTek|Qualcomm|ASUSTeK|Advanced Micro Devices|AMD|Microsoft' -DeviceIds @($dev.DeviceID) -Status $status -Update ($cmp -gt 0)
  }
  [pscustomobject]@{ Items = @($items); Chipset = $chipset }
}

function Find-DmVendorUpdates {
  $drivers = Get-DmPresentDrivers
  $board = Get-CimInstance Win32_BaseBoard
  $out = New-Object System.Collections.Generic.List[object]
  Set-DmStatus 'Checking NVIDIA for graphics driver updates...'
  try { foreach ($i in @(Find-DmNvidiaUpdates $drivers)) { if ($i) { $out.Add($i) } } } catch { $out.Add((New-DmVendorItem -Source 'NVIDIA' -Component 'Graphics driver' -Status "Could not check: $($_.Exception.Message)")) }
  $asusChipset = $null
  if ($board.Manufacturer -match 'ASUS') {
    Set-DmStatus "Checking ASUS for $($board.Product) drivers..."
    try { $a = Find-DmAsusUpdates $drivers $board.Product; foreach ($i in $a.Items) { $out.Add($i) }; $asusChipset = $a.Chipset }
    catch { $out.Add((New-DmVendorItem -Source 'ASUS' -Component "Board drivers ($($board.Product))" -Status "Could not check: $($_.Exception.Message)")) }
  }
  Set-DmStatus 'Checking AMD for chipset updates...'
  try { $c = Find-DmAmdChipsetUpdate $board.Product $asusChipset; if ($c) { $out.Add($c) } } catch { $out.Add((New-DmVendorItem -Source 'AMD' -Component 'AMD Chipset Software' -Status "Could not check: $($_.Exception.Message)")) }
  $out.ToArray()
}

# ---------- download + install ----------
function Save-DmDownload([string]$Url, [string]$Referer, [string]$Dest, [string]$Label) {
  $req = [Net.HttpWebRequest]::Create($Url); $req.UserAgent = $script:DmUA; if ($Referer) { $req.Referer = $Referer }
  $req.Timeout = 60000; $req.ReadWriteTimeout = 120000
  $resp = $req.GetResponse(); $total = $resp.ContentLength
  if ((Test-Path $Dest) -and (Get-Item $Dest).Length -eq $total) { $resp.Close(); return }
  $in = $resp.GetResponseStream(); $out = [IO.File]::Create("$Dest.part")
  try {
    $buf = New-Object byte[] 1048576; $done = 0L; $last = [datetime]::MinValue
    while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
      $out.Write($buf, 0, $n); $done += $n
      if (((Get-Date) - $last).TotalMilliseconds -gt 400) { $Sync.Status = 'Downloading {0}: {1:N0} of {2:N0} MB' -f $Label, ($done / 1MB), ($total / 1MB); $last = Get-Date }
    }
  } finally { $out.Close(); $in.Close(); $resp.Close() }
  Move-Item "$Dest.part" $Dest -Force
}

function Test-DmSignature([string]$File, [string]$SignerPattern) {
  $sig = Get-AuthenticodeSignature $File
  if ($sig.Status -ne 'Valid') { throw "Digital signature of $(Split-Path $File -Leaf) is not valid ($($sig.Status)) - not running it." }
  $subject = $sig.SignerCertificate.Subject
  if ($SignerPattern -and $subject -notmatch $SignerPattern) { throw "$(Split-Path $File -Leaf) is signed by '$subject', not the expected manufacturer - not running it." }
  $subject
}

function Install-DmVendorItem($Item, [string]$DownloadRoot) {
  New-Item -ItemType Directory -Force $DownloadRoot | Out-Null
  $name = [IO.Path]::GetFileName(([uri]$Item.Url).AbsolutePath)
  $file = Join-Path $DownloadRoot $name
  Save-DmDownload $Item.Url $Item.Referer $file $Item.Component
  Write-DmLog "Downloaded $name"
  if ($Item.Kind -eq 'exe') {
    $signer = Test-DmSignature $file $Item.Signer; Write-DmLog "Signature OK: $signer"
    Set-DmStatus "Running the official $($Item.Source) installer for $($Item.Component) - follow its window..."
    $p = Start-Process $file -PassThru -Wait
    return "Installer finished (exit code $($p.ExitCode))"
  }
  $dir = Join-Path $DownloadRoot ([IO.Path]::GetFileNameWithoutExtension($name))
  if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
  Expand-Archive $file $dir -Force
  $setup = Get-ChildItem $dir -Recurse -Filter *.exe | Where-Object { $_.Name -match '^(AsusSetup|Setup|Install|Installer)\.exe$' } | Sort-Object { $_.FullName.Split('\').Count }, { $_.Name -ne 'AsusSetup.exe' } | Select-Object -First 1
  if ($setup) {
    $signer = Test-DmSignature $setup.FullName $Item.Signer; Write-DmLog "Signature OK: $signer"
    Set-DmStatus "Running the official installer for $($Item.Component) - follow its window..."
    $p = Start-Process $setup.FullName -WorkingDirectory $setup.DirectoryName -PassThru -Wait
    return "Installer finished (exit code $($p.ExitCode))"
  }
  Set-DmStatus "Installing driver files for $($Item.Component)..."
  $o = & pnputil.exe /add-driver (Join-Path $dir '*.inf') /subdirs /install 2>&1 | Out-String
  Write-DmLog $o.Trim()
  if ($LASTEXITCODE -notin 0, 3010) { throw "Windows could not install the driver files (pnputil exit $LASTEXITCODE)" }
  if ($LASTEXITCODE -eq 3010) { 'Installed - restart needed' } else { 'Installed' }
}

