# PC Toolkit - Mouse Test: measures the mouse polling rate (Hz) from raw USB reports and the input delay that rate adds.
# Listens only while a test runs AND this window is in front; it never reads input meant for other apps or games.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')

if (-not ('TkMouse' -as [type])) {
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text; using System.Threading;

public class TkMouseStats {
  public double LiveHz, AvgHz, PeakHz, P90Hz, ActiveSec, MedianUs, JitterUs, SteadyPct;
  public int Events; public double[] Bins; public bool InFront;
}

// Raw mouse listener on its own thread with a plain Win32 message loop.
// Registered only between Start and Stop; reports are kept only while the owner window is in front.
// Each report is tallied once on arrival (100 ms bins + interval histogram), so updates cost the same at any polling rate.
public static class TkMouse {
  delegate IntPtr WndProcFn(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct WNDCLASSEX { public uint cbSize, style; public WndProcFn lpfnWndProc; public int cbClsExtra, cbWndExtra; public IntPtr hInstance, hIcon, hCursor, hbrBackground; public string lpszMenuName, lpszClassName; public IntPtr hIconSm; }
  [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam, lParam; public uint time; public int x, y; public uint priv; }
  [StructLayout(LayoutKind.Sequential)] struct RAWINPUTDEVICE { public ushort UsagePage, Usage; public uint Flags; public IntPtr Target; }
  [StructLayout(LayoutKind.Sequential)] struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassEx(ref WNDCLASSEX c);
  [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowEx(uint exStyle, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
  [DllImport("user32.dll")] static extern IntPtr DefWindowProc(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr h, uint min, uint max);
  [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
  [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG m);
  [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
  [DllImport("user32.dll")] static extern void PostQuitMessage(int code);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);
  [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterRawInputDevices(RAWINPUTDEVICE[] d, uint n, uint size);
  [DllImport("user32.dll")] static extern uint GetRawInputData(IntPtr h, uint cmd, IntPtr data, ref uint size, uint headerSize);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint GetRawInputDeviceInfo(IntPtr dev, uint cmd, StringBuilder data, ref uint size);
  [DllImport("user32.dll")] static extern bool ClipCursor(ref RECT r);
  [DllImport("user32.dll", EntryPoint = "ClipCursor", SetLastError = true)] static extern bool ClipCursorOff(IntPtr none);

  const uint WM_INPUT = 0x00FF, WM_CLOSE = 0x0010, WM_DESTROY = 0x0002, RID_INPUT = 0x10000003, RIDEV_INPUTSINK = 0x100, RIDEV_REMOVE = 0x1, RIDI_DEVICENAME = 0x20000007;
  const int MaxBins = 1200;          // 120 s of 100 ms bins
  const int HistMaxUs = 25000;       // intervals up to 25 ms (longer = the mouse paused)

  class Dev {
    public long Start = -1, Last; public int N;
    public int[] Cnt = new int[MaxBins]; public long[] MaxGap = new long[MaxBins];
    public int[] Hist = new int[HistMaxUs + 1]; public double Sum, SumSq; public int NGap;
    public void Add(long t, double f, long bin) {
      if (Start < 0) Start = t;
      long b = (t - Start) / bin;
      if (b < MaxBins) {
        Cnt[b]++;
        if (N > 0) {
          long g = t - Last; if (g > MaxGap[b]) MaxGap[b] = g;
          double us = g * 1e6 / f;
          if (us <= HistMaxUs) { Hist[(int)us]++; Sum += us; SumSq += us * us; NGap++; }
        }
      }
      Last = t; N++;
    }
  }

  static readonly object lk = new object();
  static Dictionary<IntPtr, Dev> devs = new Dictionary<IntPtr, Dev>();
  static readonly double freq = Stopwatch.Frequency;
  static readonly long binTicks = Stopwatch.Frequency / 10;
  static IntPtr owner, sink, buf = Marshal.AllocHGlobal(256);
  static int hdr = Marshal.SizeOf(typeof(IntPtr)) == 8 ? 24 : 16;   // RAWINPUTHEADER size
  static volatile bool front;
  static WndProcFn proc = WndProc;   // kept alive for the lifetime of the class
  static string cls;
  static Thread thread;
  static ManualResetEvent ready = new ManualResetEvent(false);
  public static string Error = "";
  public static int InputMsgs; public static long HandlerTicks;   // diagnostics

  static IntPtr WndProc(IntPtr h, uint msg, IntPtr w, IntPtr l) {
    if (msg == WM_INPUT) {
      long t = Stopwatch.GetTimestamp(); InputMsgs++;
      if (front) {
        uint size = 256;
        uint got = GetRawInputData(l, RID_INPUT, buf, ref size, (uint)hdr);
        if (got != uint.MaxValue && got != 0 && Marshal.ReadInt32(buf, 0) == 0) {            // RIM_TYPEMOUSE
          int dx = Marshal.ReadInt32(buf, hdr + 12), dy = Marshal.ReadInt32(buf, hdr + 16);
          if (dx != 0 || dy != 0) {   // movement reports only: button-only reports do not show the polling rate
            IntPtr key = Marshal.ReadIntPtr(buf, 8);
            lock (lk) { Dev d; if (!devs.TryGetValue(key, out d)) { d = new Dev(); devs[key] = d; } d.Add(t, freq, binTicks); }
          }
        }
      }
      HandlerTicks += Stopwatch.GetTimestamp() - t;
    } else if (msg == WM_CLOSE) {
      var rid = new RAWINPUTDEVICE[] { new RAWINPUTDEVICE { UsagePage = 1, Usage = 2, Flags = RIDEV_REMOVE, Target = IntPtr.Zero } };
      RegisterRawInputDevices(rid, 1, (uint)Marshal.SizeOf(typeof(RAWINPUTDEVICE)));
      DestroyWindow(h); return IntPtr.Zero;
    } else if (msg == WM_DESTROY) {
      PostQuitMessage(0); return IntPtr.Zero;
    }
    return DefWindowProc(h, msg, w, l);
  }

  public static bool Running { get { return thread != null && thread.IsAlive; } }
  // the window tells the listener when it gains or loses focus (cheaper than asking Windows on every report)
  public static void SetFront(bool on) { front = on && GetForegroundWindow() == owner; if (!front) Unlock(); }

  public static void Start(IntPtr ownerHwnd) {
    Stop();
    lock (lk) { devs.Clear(); }
    InputMsgs = 0; HandlerTicks = 0;
    owner = ownerHwnd; Error = ""; ready.Reset(); front = GetForegroundWindow() == owner;
    thread = new Thread(() => {
      IntPtr inst = GetModuleHandle(null);
      if (cls == null) {
        cls = "TkMouseSink" + Process.GetCurrentProcess().Id;
        var wc = new WNDCLASSEX { cbSize = (uint)Marshal.SizeOf(typeof(WNDCLASSEX)), lpfnWndProc = proc, hInstance = inst, lpszClassName = cls };
        if (RegisterClassEx(ref wc) == 0) { Error = "Could not start the mouse listener (class error " + Marshal.GetLastWin32Error() + ")."; cls = null; ready.Set(); return; }
      }
      sink = CreateWindowEx(0, cls, "", 0, 0, 0, 0, 0, new IntPtr(-3), IntPtr.Zero, inst, IntPtr.Zero);   // message-only window
      if (sink == IntPtr.Zero) { Error = "Could not start the mouse listener (window error " + Marshal.GetLastWin32Error() + ")."; ready.Set(); return; }
      var rid = new RAWINPUTDEVICE[] { new RAWINPUTDEVICE { UsagePage = 1, Usage = 2, Flags = RIDEV_INPUTSINK, Target = sink } };
      if (!RegisterRawInputDevices(rid, 1, (uint)Marshal.SizeOf(typeof(RAWINPUTDEVICE)))) { Error = "Could not listen to the mouse (error " + Marshal.GetLastWin32Error() + ")."; DestroyWindow(sink); ready.Set(); return; }
      ready.Set();
      MSG m; while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref m); DispatchMessage(ref m); }
    });
    thread.IsBackground = true; thread.Priority = ThreadPriority.Highest; thread.Start();
    if (!ready.WaitOne(3000)) Error = "The mouse listener did not start in time.";
  }

  public static void Stop() {
    Unlock(); front = false;
    if (Running) { PostMessage(sink, WM_CLOSE, IntPtr.Zero, IntPtr.Zero); thread.Join(2000); }
    thread = null;
  }

  // ---- optional cursor lock: holds the pointer still so Windows and the window do not redraw it 8000 times a second.
  // Released by Stop, losing focus, Esc, or the watchdog when the window stops checking in (hang) for over 1 s.
  static volatile bool locked; static long lastPing; static Timer watchdog;
  public static bool Locked { get { return locked; } }
  public static void Lock(int x, int y) {
    var r = new RECT { Left = x, Top = y, Right = x + 1, Bottom = y + 1 };
    if (ClipCursor(ref r)) { locked = true; Ping(); }
    if (watchdog == null) watchdog = new Timer(_ => { if (locked && (Stopwatch.GetTimestamp() - Interlocked.Read(ref lastPing) > freq * 1.0 || GetForegroundWindow() != owner)) Unlock(); }, null, 250, 250);
  }
  public static void Ping() { Interlocked.Exchange(ref lastPing, Stopwatch.GetTimestamp()); }
  public static string LastUnlock = "";
  [DllImport("user32.dll")] static extern bool GetClipCursor(out RECT r);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
  // true while the cursor is still confined to a tiny box
  static bool HeldTiny() { RECT r; return GetClipCursor(out r) && (r.Right - r.Left) <= 2 && (r.Bottom - r.Top) <= 2; }
  public static void Unlock() {
    if (!locked) return;   // only ever undo our own hold, never another program's (games hold the cursor too)
    locked = false;
    // release, then confirm with Windows and retry: a stuck cursor is the one failure this tool must never leave behind
    for (int i = 0; i < 5; i++) { ClipCursorOff(IntPtr.Zero); if (!HeldTiny()) { LastUnlock = "released (try " + (i + 1) + ")"; return; } Thread.Sleep(20); }
    LastUnlock = "release failed: " + Marshal.GetLastWin32Error();
  }

  // test hook: feed synthetic report times (milliseconds) for one device to check the maths
  public static void LoadTest(double[] ms) {
    lock (lk) { devs.Clear(); var d = new Dev(); foreach (double v in ms) d.Add((long)(v * freq / 1000.0), freq, binTicks); devs[new IntPtr(1)] = d; }
  }

  static IntPtr TopKey() { IntPtr best = IntPtr.Zero; int n = -1; foreach (var kv in devs) if (kv.Value.N > n) { n = kv.Value.N; best = kv.Key; } return best; }
  public static int DeviceCount { get { lock (lk) { return devs.Count; } } }

  // device path of the mouse that moved the most, e.g. \\?\HID#VID_046D&PID_C08B&MI_00#...
  public static string TopDevice() {
    IntPtr best; lock (lk) { best = TopKey(); }
    if (best == IntPtr.Zero) return "";
    if (best == new IntPtr(1)) return "test";
    uint size = 0; GetRawInputDeviceInfo(best, RIDI_DEVICENAME, null, ref size);
    var sb = new StringBuilder((int)size + 1); GetRawInputDeviceInfo(best, RIDI_DEVICENAME, sb, ref size);
    return sb.ToString();
  }

  // Statistics for the mouse that moved the most (other mice and keyboards with mouse functions are ignored).
  public static TkMouseStats GetStats(long nowTick) {
    var st = new TkMouseStats(); st.Bins = new double[0]; st.InFront = GetForegroundWindow() == owner;
    int[] cnt; long[] gap; int[] hist; double sum, sumSq; int nGap, n; long start, last;
    lock (lk) {
      IntPtr k = TopKey(); if (k == IntPtr.Zero) return st;
      Dev d = devs[k]; n = d.N; start = d.Start; last = d.Last;
      if (n < 2) { st.Events = n; return st; }
      if (nowTick <= 0) nowTick = last + binTicks;
      int nb0 = (int)Math.Min(MaxBins, (nowTick - start) / binTicks);
      cnt = new int[Math.Max(nb0, 0)]; gap = new long[cnt.Length]; Array.Copy(d.Cnt, cnt, cnt.Length); Array.Copy(d.MaxGap, gap, cnt.Length);
      hist = (int[])d.Hist.Clone(); sum = d.Sum; sumSq = d.SumSq; nGap = d.NGap;
    }
    st.Events = n;
    int nb = cnt.Length; if (nb <= 0) return st;   // completed bins only
    long gapLimit = (long)(freq * 0.025);
    var active = new List<double>(); var bins = new double[nb]; var isActive = new bool[nb];
    for (int b = 0; b < nb; b++) {
      bins[b] = cnt[b] * 10.0;
      // a bin counts only if the mouse kept moving through all of it (no pause over 25 ms)
      isActive[b] = cnt[b] >= 5 && gap[b] <= gapLimit && b > 0 && cnt[b - 1] > 0;
      if (isActive[b]) active.Add(bins[b]);
    }
    int keep = Math.Min(nb, 150); st.Bins = new double[keep]; Array.Copy(bins, nb - keep, st.Bins, 0, keep);
    st.ActiveSec = active.Count / 10.0;
    var live = new List<double>(); for (int b = Math.Max(0, nb - 5); b < nb; b++) if (isActive[b]) live.Add(bins[b]);
    if (live.Count > 0) { double s = 0; foreach (var v in live) s += v; st.LiveHz = s / live.Count; }
    if (active.Count > 0) {
      double s = 0; foreach (var v in active) s += v; st.AvgHz = s / active.Count;
      active.Sort(); st.PeakHz = active[active.Count - 1]; st.P90Hz = active[(int)Math.Floor((active.Count - 1) * 0.9)];
    }
    if (nGap > 10) {
      int half = nGap / 2, acc = 0, med = 0; for (int i = 0; i <= HistMaxUs; i++) { acc += hist[i]; if (acc > half) { med = i; break; } }
      st.MedianUs = med + 0.5;
      double mean = sum / nGap; st.JitterUs = Math.Sqrt(Math.Max(0, sumSq / nGap - mean * mean));
      int lo = (int)Math.Floor(st.MedianUs * 0.75), hi = (int)Math.Ceiling(st.MedianUs * 1.25), ok = 0;
      for (int i = Math.Max(0, lo); i <= Math.Min(HistMaxUs, hi); i++) ok += hist[i];
      st.SteadyPct = 100.0 * ok / nGap;
    }
    return st;
  }

  // chart outline as WPF point text ("x,y x,y ..."), drawn as one filled shape
  public static string ChartPoints(double[] bins, double top, double w, double h, int slots) {
    var sb = new StringBuilder(); double bw = w / slots; double x = w - bins.Length * bw;
    var ci = System.Globalization.CultureInfo.InvariantCulture;
    sb.AppendFormat(ci, "{0:0.#},{1:0.#} ", x, h);
    foreach (double b in bins) {
      double y = h - Math.Min(h, h * b / top);
      sb.AppendFormat(ci, "{0:0.#},{1:0.#} {2:0.#},{1:0.#} ", x, y, x + bw); x += bw;
    }
    sb.AppendFormat(ci, "{0:0.#},{1:0.#}", w, h);
    return sb.ToString();
  }
}
'@
}

$w = New-TkToolWindow 'Mouse Test' 'Measures how often your mouse reports to the PC (polling rate) and the input delay that adds. Press Start, then move the mouse fast in circles.' @'
    <Border DockPanel.Dock="Top" Style="{StaticResource Card}" Margin="0,0,0,10" Padding="16">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnStart" Content="Start test" Padding="22,10" FontSize="14"/>
          <Button x:Name="BtnStop" Content="Stop" Style="{StaticResource Ghost}" Padding="22,10" FontSize="14" IsEnabled="False"/>
        </StackPanel>
        <StackPanel>
          <TextBlock x:Name="Prompt" FontSize="18" FontWeight="SemiBold" Text="Press Start test, then move your mouse quickly in big circles for about 5 seconds."/>
          <TextBlock x:Name="DeviceText" Foreground="#BBB" Margin="0,4,0,0" Text="Mouse: -"/>
          <CheckBox x:Name="ChkLock" Margin="0,8,0,0" IsChecked="True" Content="Hold the cursor still while testing (much smoother at 4000-8000 Hz). Any click, Esc or switching windows releases it." ToolTip="If the cursor is ever stuck anyway, Ctrl+Alt+Del then Esc always frees it."/>
        </StackPanel>
      </DockPanel>
    </Border>
    <TextBlock DockPanel.Dock="Bottom" Style="{StaticResource Muted}" Margin="0,10,0,0" Text="Added input delay is the wait between the mouse moving and its next report reaching the PC: on average half the report interval, at most one full interval. The full click-to-screen delay also includes the game, GPU and monitor, and can only be measured with a hardware sensor. This test listens only while it runs and this window is in front, and it never reads input meant for games."/>
    <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,6" IsHitTestVisible="False">
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,10,10"><StackPanel>
        <TextBlock Text="Polling rate (live)" Foreground="#AAA"/>
        <TextBlock x:Name="LiveHz" Text="-" FontSize="34" FontWeight="SemiBold"/>
        <TextBlock x:Name="LiveNote" Text="move the mouse" Foreground="#888"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,10,10"><StackPanel>
        <TextBlock Text="Your mouse is set to" Foreground="#AAA"/>
        <TextBlock x:Name="SetHz" Text="-" FontSize="34" FontWeight="SemiBold" Foreground="#FF5A66"/>
        <TextBlock x:Name="SetNote" Text="needs about 2 s of fast movement" Foreground="#888"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,10,10"><StackPanel>
        <TextBlock Text="Added input delay" Foreground="#AAA"/>
        <TextBlock x:Name="Delay" Text="-" FontSize="34" FontWeight="SemiBold"/>
        <TextBlock x:Name="DelayNote" Text="average (worst case)" Foreground="#888"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,0,10"><StackPanel>
        <TextBlock Text="Report timing" Foreground="#AAA"/>
        <TextBlock x:Name="Steady" Text="-" FontSize="34" FontWeight="SemiBold"/>
        <TextBlock x:Name="SteadyNote" Text="share of reports on time" Foreground="#888"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,10,0"><StackPanel>
        <TextBlock Text="Average while moving" Foreground="#AAA"/>
        <TextBlock x:Name="AvgHz" Text="-" FontSize="22" FontWeight="SemiBold"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,10,0"><StackPanel>
        <TextBlock Text="Peak" Foreground="#AAA"/>
        <TextBlock x:Name="PeakHz" Text="-" FontSize="22" FontWeight="SemiBold"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244" Margin="0,0,10,0"><StackPanel>
        <TextBlock Text="Time between reports" Foreground="#AAA"/>
        <TextBlock x:Name="Interval" Text="-" FontSize="22" FontWeight="SemiBold"/>
      </StackPanel></Border>
      <Border Style="{StaticResource Card}" Width="244"><StackPanel>
        <TextBlock Text="Reports counted" Foreground="#AAA"/>
        <TextBlock x:Name="Events" Text="-" FontSize="22" FontWeight="SemiBold"/>
      </StackPanel></Border>
    </WrapPanel>
    <Border Style="{StaticResource Card}" Padding="10" IsHitTestVisible="False">
      <DockPanel>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,4">
          <TextBlock x:Name="ScaleText" DockPanel.Dock="Right" Foreground="#888"/>
          <TextBlock Text="Polling rate over the last 15 seconds (each bar = 0.1 s)" Foreground="#AAA"/>
        </DockPanel>
        <Canvas x:Name="Chart" Width="1000" Height="170" HorizontalAlignment="Left" ClipToBounds="True" Background="#1E1E23"/>
      </DockPanel>
    </Border>
'@ 1080 820
$Window = $w.Window; $ui = $w.UI

$Standard = 125, 250, 500, 1000, 2000, 4000, 8000
$script:Hwnd = [IntPtr]::Zero
$script:StartedAt = $null
$script:DevCache = @{}
$Window.Add_SourceInitialized({ $script:Hwnd = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle })

# Quick label from the device path ("\\?\HID#VID_046D&PID_C08B&MI_00#..."): instant, used while the test runs.
function Get-MouseShortName([string]$path) {
  if ($path -eq 'test') { return 'test recording' }
  $vid = if ($path -match 'VID_([0-9A-F]{4})') { $Matches[1] }; $pid_ = if ($path -match 'PID_([0-9A-F]{4})') { $Matches[1] }
  if ($vid) { "USB mouse (VID $vid, PID $pid_)" } elseif ($path) { 'Mouse' } else { '-' }
}
# Product name from Device Manager: slow (about a second), so only looked up once the test has stopped.
function Get-MouseName([string]$path) {
  if (-not $path -or $path -eq 'test') { return (Get-MouseShortName $path) }
  if ($script:DevCache.ContainsKey($path)) { return $script:DevCache[$path] }
  $name = ''
  try {
    $id = ($path -replace '^\\\\\?\\', '' -replace '#\{[^}]+\}$', '').Replace('#', '\')
    $bus = (Get-PnpDeviceProperty -InstanceId $id -KeyName 'DEVPKEY_Device_BusReportedDeviceDesc' -ErrorAction SilentlyContinue).Data
    if (-not $bus) { $parent = (Get-PnpDeviceProperty -InstanceId $id -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue).Data; if ($parent) { $bus = (Get-PnpDeviceProperty -InstanceId $parent -KeyName 'DEVPKEY_Device_BusReportedDeviceDesc' -ErrorAction SilentlyContinue).Data } }
    if ($bus) { $name = $bus }
  } catch { }
  $short = Get-MouseShortName $path
  $name = if ($name) { "$name  ($($short -replace '^USB mouse \(|\)$', ''))" } else { $short }
  $script:DevCache[$path] = $name; $name
}

function Get-SetRate([double]$p90) { foreach ($s in $Standard) { if ($s -ge 0.9 * $p90) { return $s } }; 8000 }

# Chart: one filled shape (built in C#) plus grid lines that are redrawn only when the scale changes.
$ChartPoly = New-Object Windows.Shapes.Polygon -Property @{ Fill = '#C0202E' }
$script:ChartTop = 0
function Draw-Chart($bins) {
  $c = $ui.Chart
  $max = 1100; foreach ($b in $bins) { if ($b * 1.1 -gt $max) { $max = $b * 1.1 } }
  $top = @(1100, 2200, 4400, 8800) | Where-Object { $_ -ge $max } | Select-Object -First 1; if (-not $top) { $top = [math]::Ceiling($max) }
  if ($top -ne $script:ChartTop) {
    $script:ChartTop = $top; $c.Children.Clear()
    $ui.ScaleText.Text = "top = $([int]$top) Hz"
    foreach ($g in $Standard | Where-Object { $_ -lt $top -and $_ -ge 500 }) {
      $y = $c.Height - $c.Height * $g / $top
      [void]$c.Children.Add((New-Object Windows.Shapes.Line -Property @{ X1 = 0; X2 = $c.Width; Y1 = $y; Y2 = $y; Stroke = '#33333A'; StrokeThickness = 1 }))
      $tb = New-Object Windows.Controls.TextBlock -Property @{ Text = "$g"; Foreground = '#777'; FontSize = 10 }; [Windows.Controls.Canvas]::SetLeft($tb, 4); [Windows.Controls.Canvas]::SetTop($tb, $y - 13); [void]$c.Children.Add($tb)
    }
    [void]$c.Children.Add($ChartPoly)
  }
  $ChartPoly.Points = [Windows.Media.PointCollection]::Parse([TkMouse]::ChartPoints([double[]]$bins, $top, $c.Width, $c.Height, 150))
}

function Update-View([switch]$Final) {
  $s = [TkMouse]::GetStats($(if ($Final) { 0 } else { [Diagnostics.Stopwatch]::GetTimestamp() }))
  $ui.Events.Text = '{0:N0}' -f $s.Events
  if ($s.Events) {
    $path = [TkMouse]::TopDevice()
    $ui.DeviceText.Text = 'Mouse: ' + $(if ($Final) { Get-MouseName $path } else { Get-MouseShortName $path }) + $(if ([TkMouse]::DeviceCount -gt 1) { '   (several mice moved - showing the one that moved most)' } else { '' })
  }
  $ui.LiveHz.Text = if ($s.LiveHz -gt 0) { '{0:N0} Hz' -f $s.LiveHz } else { '-' }
  $ui.LiveNote.Text = if (-not $Final -and -not $s.InFront) { 'paused - click back into this window' } elseif ($s.LiveHz -gt 0) { 'measuring' } elseif ($Final) { '' } else { 'keep moving' }
  $ui.AvgHz.Text = if ($s.AvgHz -gt 0) { '{0:N0} Hz' -f $s.AvgHz } else { '-' }
  $ui.PeakHz.Text = if ($s.PeakHz -gt 0) { '{0:N0} Hz' -f $s.PeakHz } else { '-' }
  if ($s.ActiveSec -ge 1.5 -and $s.P90Hz -gt 0) {
    $set = Get-SetRate $s.P90Hz
    $ui.SetHz.Text = "$set Hz"
    $ui.SetNote.Text = if ($s.P90Hz -lt 0.85 * $set) { 'move faster to confirm' } else { 'confirmed by your movement' }
    $ui.Delay.Text = '{0:0.##} ms' -f (500 / $set)
    $ui.DelayNote.Text = 'average  ({0:0.##} ms worst case)' -f (1000 / $set)
  } else {
    $ui.SetHz.Text = '-'; $ui.SetNote.Text = "keep moving ($('{0:0.0}' -f $s.ActiveSec) of 1.5 s measured)"
    $ui.Delay.Text = '-'; $ui.DelayNote.Text = 'average (worst case)'
  }
  if ($s.MedianUs -gt 0) {
    $ui.Interval.Text = if ($s.MedianUs -ge 1000) { '{0:0.00} ms' -f ($s.MedianUs / 1000) } else { '{0:N0} us' -f $s.MedianUs }
    $ui.Steady.Text = '{0:N0} %' -f $s.SteadyPct
    $ui.SteadyNote.Text = 'on time (spread {0:0.###} ms)' -f ($s.JitterUs / 1000)
  }
  Draw-Chart $s.Bins
  $s
}

$timer = New-Object Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromMilliseconds(200)
$timer.Add_Tick({
  $tickSw = [Diagnostics.Stopwatch]::StartNew(); [TkMouse]::Ping()
  $s = Update-View
  if ($env:TK_MOUSEDEBUG) { '{0:N1} ms update | reports {1} live {2:N0} active {3}s set {4} front {5} input {6} listener {7:N2} us/report locked {8}' -f $tickSw.Elapsed.TotalMilliseconds, $s.Events, $s.LiveHz, $s.ActiveSec, $ui.SetHz.Text, $s.InFront, [TkMouse]::InputMsgs, $(if ([TkMouse]::InputMsgs) { [TkMouse]::HandlerTicks * 1e6 / [Diagnostics.Stopwatch]::Frequency / [TkMouse]::InputMsgs } else { 0 }), [TkMouse]::Locked | Add-Content $env:TK_MOUSEDEBUG }
  if (((Get-Date) - $script:StartedAt).TotalSeconds -ge 60) { Stop-MouseTest 'Stopped automatically after 60 seconds.' }
})

function Stop-MouseTest([string]$msg = 'Test stopped.') {
  $timer.Stop(); [TkMouse]::Stop()
  $ui.BtnStart.IsEnabled = $true; $ui.BtnStop.IsEnabled = $false
  $s = Update-View -Final
  $ui.Prompt.Text = 'Done. Press Start test to measure again.'
  if ($s.ActiveSec -ge 1.5) {
    $set = Get-SetRate $s.P90Hz
    $tip = if ($set -lt 1000) { " Most gaming mice can do 1000 Hz or more: raise it in your mouse's software to cut this delay." } else { '' }
    $ui.StatusText.Text = "$msg Polling rate $set Hz: about $('{0:0.##}' -f (500 / $set)) ms added delay on average.$tip"
  } else { $ui.StatusText.Text = "$msg Not enough fast movement to measure - try again and move in quick, big circles." }
}

$ui.BtnStart.Add_Click({
  [TkMouse]::Start($script:Hwnd)
  if ([TkMouse]::Error) { Show-TkMessage $Window ([TkMouse]::Error) 'Mouse Test' 'OK' 'Error' | Out-Null; return }
  $script:StartedAt = Get-Date
  $ui.BtnStart.IsEnabled = $false; $ui.BtnStop.IsEnabled = $true
  Lock-Pointer
  $ui.StatusText.Text = 'Listening to the mouse while this window is in front.'
  $timer.Start()
})
$ui.BtnStop.Add_Click({ Stop-MouseTest })
# Holds the cursor still in the middle of the window (if ticked) so Windows does not move and redraw it thousands of times a second.
function Lock-Pointer {
  if ($ui.ChkLock.IsChecked -and $Window.IsActive) {
    $pt = $Window.PointToScreen((New-Object Windows.Point ($Window.ActualWidth / 2), ($Window.ActualHeight / 2)))
    [TkMouse]::Lock([int]$pt.X, [int]$pt.Y)
  }
  $ui.Prompt.Text = if ([TkMouse]::Locked) { 'Move your mouse quickly in big circles - the cursor stays put. Click or press Esc to stop.' } else { 'Now move your mouse quickly in big circles...' }
}
$Window.Add_Deactivated({ [TkMouse]::SetFront($false); if ($timer.IsEnabled) { $ui.Prompt.Text = 'Paused - click back into this window and keep moving.' } })
$Window.Add_Activated({ [TkMouse]::SetFront($true); if ($timer.IsEnabled) { Lock-Pointer } })
# while the cursor is held still the Stop button cannot be reached, so any click or Esc stops the test
$Window.Add_PreviewMouseDown({ param($s, $e) if ($timer.IsEnabled -and [TkMouse]::Locked) { $e.Handled = $true; Stop-MouseTest } })
$Window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $timer.IsEnabled) { $e.Handled = $true; Stop-MouseTest } })
$Window.Add_Closing({ $timer.Stop(); [TkMouse]::Stop() })

$ui.StatusText.Text = 'Ready. Wired or 2.4 GHz wireless gives the real rate; Bluetooth mice usually report at 125-133 Hz.'
Draw-Chart @()
Register-TkSelfTest $Window 'mouse'
if ($env:TK_MOUSEAUTOSTART) { $Window.Add_Activated({ if ($script:AutoDone) { return }; $script:AutoDone = $true; $ui.BtnStart.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }) }
if ($env:TK_SELFTEST) {
  # self-test feeds a synthetic 1000 Hz recording (3 s moving, pause, 1 s moving) to check the maths and layout
  $Window.Add_ContentRendered({
    $ms = @(); $t = 0.0; for ($i = 0; $i -lt 3000; $i++) { $ms += $t; $t += 1.0 }; $t += 400; for ($i = 0; $i -lt 1000; $i++) { $ms += $t; $t += 1.0 }
    [TkMouse]::LoadTest([double[]]$ms); [void](Update-View -Final)
  })
}
[void]$Window.ShowDialog()
