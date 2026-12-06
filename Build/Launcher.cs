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
