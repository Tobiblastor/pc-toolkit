# Builds toolkit.ico and "PC Toolkit.exe" (a tiny launcher that starts PCToolkit.ps1 with admin rights and no console window).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing

# ---------- icon: maroon rounded square with a white wrench glyph ----------
function New-IconPng([int]$size) {
  $bmp = New-Object Drawing.Bitmap $size, $size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'; $g.Clear([Drawing.Color]::Transparent)
  $r = [math]::Max(2, $size * 0.22); $m = [math]::Max(0.5, $size * 0.03); $w = $size - 2 * $m
  $path = New-Object Drawing.Drawing2D.GraphicsPath
  $path.AddArc($m, $m, 2 * $r, 2 * $r, 180, 90); $path.AddArc($m + $w - 2 * $r, $m, 2 * $r, 2 * $r, 270, 90)
  $path.AddArc($m + $w - 2 * $r, $m + $w - 2 * $r, 2 * $r, 2 * $r, 0, 90); $path.AddArc($m, $m + $w - 2 * $r, 2 * $r, 2 * $r, 90, 90); $path.CloseFigure()
  $brush = New-Object Drawing.Drawing2D.LinearGradientBrush ((New-Object Drawing.PointF 0, 0)), ((New-Object Drawing.PointF 0, $size)), ([Drawing.Color]::FromArgb(178, 22, 36)), ([Drawing.Color]::FromArgb(110, 6, 16))
  $g.FillPath($brush, $path)
  $font = New-Object Drawing.Font 'Segoe MDL2 Assets', ($size * 0.52), ([Drawing.FontStyle]::Regular), ([Drawing.GraphicsUnit]::Pixel)
  $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
  $g.DrawString([string][char]0xE90F, $font, [Drawing.Brushes]::White, (New-Object Drawing.RectangleF 0, ($size * 0.02), $size, $size), $sf)
  $g.Dispose()
  $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); , $ms.ToArray()
}
$sizes = 16, 24, 32, 48, 64, 256
$pngs = foreach ($s in $sizes) { , (New-IconPng $s) }
$ico = Join-Path $root 'toolkit.ico'
$fs = [IO.File]::Create($ico); $bw = New-Object IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $s = $sizes[$i]; $b = if ($s -ge 256) { 0 } else { $s }
  $bw.Write([byte]$b); $bw.Write([byte]$b); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([uint16]1); $bw.Write([uint16]32)
  $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$offset); $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Close()
[IO.File]::WriteAllBytes((Join-Path $PSScriptRoot 'icon-preview.png'), $pngs[-1])

# ---------- launcher exe ----------
$cs = Join-Path $PSScriptRoot 'Launcher.cs'
Set-Content $cs -Encoding UTF8 @'
using System; using System.Diagnostics; using System.IO;
[assembly: System.Reflection.AssemblyTitle("PC Toolkit")]
[assembly: System.Reflection.AssemblyProduct("PC Toolkit")]
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]
static class Launcher {
  [STAThread] static void Main(string[] args) {
    string dir = AppDomain.CurrentDomain.BaseDirectory;
    string script = Path.Combine(dir, "PCToolkit.ps1");
    string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
    string extra = (args.Length > 0 && args[0].Equals("-Tray", StringComparison.OrdinalIgnoreCase)) ? " -Tray" : "";
    var psi = new ProcessStartInfo(ps, "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\"" + extra);
    psi.UseShellExecute = false; psi.CreateNoWindow = true; psi.WorkingDirectory = dir;
    Process.Start(psi);
  }
}
'@
$man = Join-Path $PSScriptRoot 'app.manifest'
Set-Content $man -Encoding UTF8 @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <assemblyIdentity version="1.0.0.0" name="PCToolkit.Launcher"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2"><security><requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
    <requestedExecutionLevel level="requireAdministrator" uiAccess="false"/>
  </requestedPrivileges></security></trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1"><application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application></compatibility>
</assembly>
'@
$exe = Join-Path $root 'PC Toolkit.exe'
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /target:winexe /optimize+ "/out:$exe" "/win32icon:$ico" "/win32manifest:$man" $cs
if ($LASTEXITCODE) { throw "csc failed ($LASTEXITCODE)" }
Get-Item $exe, $ico | Select-Object Name, Length
