# PC Toolkit - home screen + tray icon. Each tool opens in its own window (own process), so several can be open at once.
param([switch]$Tray)
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`"$(if ($Tray) { ' -Tray' })"
  exit
}
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# ---------- one copy only: a second launch just brings this window forward ----------
$created = $false
$mutex = New-Object Threading.Mutex($true, 'Local\PCToolkit-Home', [ref]$created)
$wake = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'Local\PCToolkit-Show')
if (-not $created -and -not $env:TK_SELFTEST) { [void]$wake.Set(); exit }

$Tools = @(
  @{ Key = 'drivers';  File = 'DriverManager.ps1';   Name = 'Driver Updates';      Glyph = 0xE772; Text = 'Check drivers against Windows Update, NVIDIA, AMD and ASUS. Update, back up, and clean out unused ones.' }
  @{ Key = 'junk';     File = 'JunkCleaner.ps1';     Name = 'Junk Cleaner';        Glyph = 0xE74D; Text = 'Free space from temp files, update leftovers, crash dumps and browser/app caches.' }
  @{ Key = 'game';     File = 'GameBooster.ps1';     Name = 'Game Mode';           Glyph = 0xE7FC; Text = 'Close background apps, max performance and free RAM before playing. Never touches games or anti-cheat.' }
  @{ Key = 'startup';  File = 'StartupManager.ps1';  Name = 'Startup Manager';     Glyph = 0xE7E8; Text = 'See everything that starts with Windows and how long boot takes. Switch items off to start faster.' }
  @{ Key = 'health';   File = 'SystemHealth.ps1';    Name = 'System Health';       Glyph = 0xE9D9; Text = 'Live CPU and GPU temperatures and load, drive health and wear, free space and memory use.' }
  @{ Key = 'disk';     File = 'DiskAnalyzer.ps1';    Name = 'Disk Space Analyzer'; Glyph = 0xEDA2; Text = 'Map of what fills your drives, file types, big old files - send what you do not need to the Recycle Bin.' }
  @{ Key = 'organize'; File = 'FileOrganizer.ps1';   Name = 'File Organizer';      Glyph = 0xE8B7; Text = 'Tidy Downloads or Desktop, sort phone photos by month or place, and auto-organize daily.' }
  @{ Key = 'dupes';    File = 'DuplicateFinder.ps1'; Name = 'Duplicate Finder';    Glyph = 0xE8C8; Text = 'Find identical files and similar-looking photos across all drives and keep just one.' }
  @{ Key = 'apps';     File = 'AppUninstaller.ps1';  Name = 'App Uninstaller';     Glyph = 0xE71D; Text = 'Every program with its size and last use. Uninstall several at once and remove leftovers.' }
  @{ Key = 'net';      File = 'NetworkTools.ps1';    Name = 'Network Tools';       Glyph = 0xE968; Text = 'Ping and packet loss, game server route watch and ISP report, faster DNS in one click, and network repair.' }
  @{ Key = 'mouse';    File = 'MouseTest.ps1';       Name = 'Mouse Test';          Glyph = 0xE962; Text = 'Measure your mouse polling rate (Hz), report timing and the input delay it adds. Just move the mouse.' }
  @{ Key = 'history'; File = 'History.ps1';         Name = 'Activity History';    Glyph = 0xE81C; Text = 'Everything PC Toolkit changed, with Undo for moves, startup, DNS and game route changes.' }
)

$w = New-TkWindow @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Toolkit" Height="780" Width="1130" MinWidth="860" MinHeight="560" WindowStartupLocation="CenterScreen"
        Background="#1B1B1F" Foreground="#EEE" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources><!--THEME-->
    <Style x:Key="Tile" TargetType="Button">
      <Setter Property="Foreground" Value="White"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,14,14"/>
      <Setter Property="Width" Value="250"/><Setter Property="Height" Value="178"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="#26262C" CornerRadius="10" BorderThickness="2" BorderBrush="#26262C" Padding="18,16"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#A8141F"/><Setter TargetName="b" Property="Background" Value="#2C2228"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#3A1A20"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel Margin="28,22">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,20">
      <Border x:Name="GamePill" DockPanel.Dock="Right" Background="#8C0A14" CornerRadius="12" Padding="12,5" VerticalAlignment="Center" Visibility="Collapsed">
        <TextBlock Text="Game Mode ON" FontWeight="SemiBold"/>
      </Border>
      <StackPanel>
        <TextBlock Text="PC Toolkit" FontSize="30" FontWeight="SemiBold"/>
        <TextBlock x:Name="Sub" Foreground="#AAA" Text="Choose a tool. Closing this window keeps PC Toolkit in the tray (bottom-right) for quick actions."/>
      </StackPanel>
    </DockPanel>
    <TextBlock DockPanel.Dock="Bottom" x:Name="Foot" Foreground="#777" Margin="0,8,0,0" TextWrapping="Wrap"/>
    <ScrollViewer VerticalScrollBarVisibility="Auto"><WrapPanel x:Name="Tiles"/></ScrollViewer>
  </DockPanel>
</Window>
'@
$HomeWin = $w.Window; $ui = $w.UI
$IconPath = Join-Path $PSScriptRoot 'toolkit.ico'
if (Test-Path $IconPath) { try { $HomeWin.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([uri]$IconPath) } catch { } }

function Open-Tool([string]$file) {
  $p = Join-Path $PSScriptRoot $file
  Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$p`"" -WindowStyle Hidden
  $ui.Sub.Text = "Opening $([IO.Path]::GetFileNameWithoutExtension($file))... (it appears in its own window)"
}

foreach ($t in $Tools) {
  $sp = New-Object Windows.Controls.StackPanel
  $ib = New-Object Windows.Controls.Border; $ib.Background = '#8C0A14'; $ib.CornerRadius = 8; $ib.Width = 44; $ib.Height = 44; $ib.HorizontalAlignment = 'Left'
  $g = New-Object Windows.Controls.TextBlock; $g.Text = [string][char]$t.Glyph; $g.FontFamily = 'Segoe MDL2 Assets'; $g.FontSize = 22; $g.HorizontalAlignment = 'Center'; $g.VerticalAlignment = 'Center'; $ib.Child = $g
  $n = New-Object Windows.Controls.TextBlock; $n.Text = $t.Name; $n.FontSize = 17; $n.FontWeight = 'SemiBold'; $n.Margin = '0,12,0,4'
  $d = New-Object Windows.Controls.TextBlock; $d.Text = $t.Text; $d.TextWrapping = 'Wrap'; $d.Foreground = '#BBB'; $d.FontSize = 12
  [void]$sp.Children.Add($ib); [void]$sp.Children.Add($n); [void]$sp.Children.Add($d)
  $b = New-Object Windows.Controls.Button; $b.Style = $HomeWin.FindResource('Tile'); $b.Content = $sp; $b.Tag = $t.File; $b.Name = "Tile_$($t.Key)"
  $b.Add_Click({ param($s) Open-Tool $s.Tag })
  [void]$ui.Tiles.Children.Add($b)
}

function Update-Foot {
  $parts = foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' }) { "$($d.Name.TrimEnd('\')) $(Format-TkSize $d.TotalFreeSpace) free" }
  $last = Get-TkSetting 'LastDriverCheck'
  $ui.Foot.Text = 'Drives:  ' + ($parts -join '    ') + $(if ($last) { "      |      Last driver check: $(([datetime]$last.Time).ToString('d MMM HH:mm')) - $($last.Count) update(s)" } else { '' })
  $gm = Get-TkSetting 'GameModeState'
  $ui.GamePill.Visibility = if ($gm -and $gm.Active) { 'Visible' } else { 'Collapsed' }
}

# ---------- tray ----------
$TrayIcon = New-Object System.Windows.Forms.NotifyIcon
$TrayIcon.Icon = if (Test-Path $IconPath) { New-Object System.Drawing.Icon $IconPath } else { [System.Drawing.SystemIcons]::Application }
$TrayIcon.Text = 'PC Toolkit'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
function Add-Item([string]$text, [scriptblock]$action) { $i = $menu.Items.Add($text); $i.Add_Click($action); $i }
$miOpen = Add-Item 'Open PC Toolkit' { Show-Home }
$miOpen.Font = New-Object System.Drawing.Font($miOpen.Font, [System.Drawing.FontStyle]::Bold)
[void]$menu.Items.Add('-')
$miGame = Add-Item 'Start Game Mode' { Switch-GameMode }
$miJunk = Add-Item 'Junk Cleaner...' { Open-Tool 'JunkCleaner.ps1' }
$miDrv = Add-Item 'Check for driver updates now' { Start-DriverCheck }
$miHealth = Add-Item 'System Health...' { Open-Tool 'SystemHealth.ps1' }
[void]$menu.Items.Add('-')
$miBoot = Add-Item 'Start PC Toolkit with Windows (in tray)' { Switch-Autostart }
[void]$menu.Items.Add('-')
$miExit = Add-Item 'Exit' { Exit-Toolkit }
$menu.Add_Opening({
  $gm = Get-TkSetting 'GameModeState'; $script:GameOn = [bool]($gm -and $gm.Active)
  $miGame.Text = if ($script:GameOn) { 'End Game Mode' } else { 'Start Game Mode (uses your Game Mode settings)' }
  $miBoot.Checked = [bool](Get-ScheduledTask -TaskPath '\PC Toolkit\' -TaskName 'Tray at sign-in' -ErrorAction SilentlyContinue)
})
$TrayIcon.ContextMenuStrip = $menu
$TrayIcon.Add_MouseDoubleClick({ Show-Home })
$TrayIcon.Visible = $true

function Show-Home { Update-Foot; $HomeWin.Show(); if ($HomeWin.WindowState -eq 'Minimized') { $HomeWin.WindowState = 'Normal' }; [void]$HomeWin.Activate() }
function Show-Balloon([string]$title, [string]$text) { $TrayIcon.ShowBalloonTip(4000, $title, $text, [System.Windows.Forms.ToolTipIcon]::Info) }

# quick actions run in the background so the tray never freezes
Initialize-TkJobs (New-Object Windows.Controls.TextBlock) $null
function Switch-GameMode {
  if ($script:GameOn) {
    Start-TkJob { Stop-TkGameMode $true } -Load 'Core.ps1' -OnDone { param($out, $err) Update-Foot; Show-Balloon 'Game Mode off' $(if ($err) { $err } else { 'Power plan restored and closed apps reopened.' }) }
  } else {
    $apps = [string[]]@(Get-TkSetting 'GameModeApps' @('OneDrive', 'DriverBooster', 'ScanWinUpd', 'msedge', 'CapCut'))
    Start-TkJob { param($Apps) Start-TkGameMode $Apps $true $true } -Load 'Core.ps1' -Params @{ Apps = $apps } -OnDone {
      param($out, $err); $s = $out | Select-Object -Last 1; Update-Foot
      Show-Balloon 'Game Mode on' $(if ($err) { $err } else { "Closed: $(if ($s.Closed) { $s.Closed.Name -join ', ' } else { 'nothing' }). Freed ~$($s.FreedMB) MB RAM. Have fun!" })
    }
  }
}
function Start-DriverCheck {
  Show-Balloon 'Checking drivers' 'Looking for updates from Windows Update, NVIDIA, AMD and ASUS...'
  Start-TkJob { & (Join-Path $script:TkRoot 'DriverCheck.ps1') -Quiet } -OnDone {
    param($out, $err); Update-Foot
    $items = @($out | Where-Object { $_ -is [string] -and $_ -notmatch '^Checking ' })
    if ($items) { Show-Balloon "$($items.Count) driver update(s) available" (($items -join "`n") + "`nOpen Driver Updates to install.") } else { Show-Balloon 'Drivers are up to date' 'No driver updates found.' }
  }
}
function Switch-Autostart {
  . (Join-Path $PSScriptRoot 'Core.ps1')
  if (Get-TkTask 'Tray at sign-in') { Remove-TkTask 'Tray at sign-in'; Show-Balloon 'PC Toolkit' 'Will no longer start with Windows.' }
  else { Register-TkTask 'Tray at sign-in' 'PCToolkit.ps1' '-Tray' (New-ScheduledTaskTrigger -AtLogOn -User ([Security.Principal.WindowsIdentity]::GetCurrent().Name)) -Elevated; Show-Balloon 'PC Toolkit' 'Will start quietly in the tray when you sign in.' }
}
function Exit-Toolkit { Stop-TkJobs; $TrayIcon.Visible = $false; $TrayIcon.Dispose(); $script:Exiting = $true; $HomeWin.Close(); $HomeWin.Dispatcher.InvokeShutdown() }

# closing the window hides it to the tray (Exit is in the tray menu)
$HomeWin.Add_Closing({ param($s, $e)
  if ($script:Exiting -or $env:TK_SELFTEST) { return }
  $e.Cancel = $true; $HomeWin.Hide()
  if (-not $script:Told) { $script:Told = $true; Show-Balloon 'PC Toolkit is still here' 'Right-click the tray icon for Game Mode, Junk Cleaner and driver checks. Choose Exit there to close it completely.' }
})
$HomeWin.Add_Activated({ Update-Foot })
$poll = New-Object Windows.Threading.DispatcherTimer; $poll.Interval = [TimeSpan]::FromMilliseconds(400)
$poll.Add_Tick({ if ($wake.WaitOne(0)) { Show-Home } })
$poll.Start()

Update-Foot
if ($env:TK_SELFTEST) {
  $HomeWin.Add_ContentRendered({
    Save-TkShot $HomeWin (Join-Path $env:TK_SELFTEST 'home.png')
    if ($env:TK_OPENTEST) { $b = $ui.Tiles.Children | Where-Object { $_.Tag -eq $env:TK_OPENTEST }; $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    Exit-Toolkit
  })
}
if (-not $Tray) { $HomeWin.Show() }
[Windows.Threading.Dispatcher]::Run()
$TrayIcon.Visible = $false; $TrayIcon.Dispose()
if ($created) { $mutex.ReleaseMutex() }


