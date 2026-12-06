# PC Toolkit

A free, open-source collection of Windows PC tools in one app: driver updates, junk cleaning, game mode, startup control, system health, disk space, file organizing, duplicates, app uninstalling, network and game-route checks, and a mouse polling-rate test.

Plain PowerShell + WPF: no installer, no account, no telemetry. Every tool runs as its own window, and changes it makes are recorded in **Activity History**, with Undo where possible.

## Tools

| Tool | What it does |
|---|---|
| Driver Updates | Checks drivers against Windows Update, NVIDIA, AMD and ASUS. Update, back up, and clean out unused ones. |
| Junk Cleaner | Frees space from temp files, update leftovers, crash dumps and browser/app caches. |
| Game Mode | Closes background apps, sets max performance and frees RAM before playing. Never touches games or anti-cheat. |
| Startup Manager | Shows everything that starts with Windows and how long boot takes. Switch items off to start faster. |
| System Health | Live CPU and GPU temperatures and load, drive health and wear, free space and memory use. |
| Disk Space Analyzer | Map of what fills your drives; send what you don't need to the Recycle Bin. |
| File Organizer | Tidies Downloads or Desktop, sorts phone photos by month or place, and can auto-organize daily. |
| Duplicate Finder | Finds identical files and similar-looking photos and keeps just one. |
| App Uninstaller | Every program with its size and last use. Uninstall several at once and remove leftovers. |
| Network Tools | Ping and packet loss, game-server route watch with an ISP report, one-click DNS, network repair. |
| Mouse Test | Measures your mouse polling rate (Hz), report timing and the input delay it adds. |
| Activity History | Everything PC Toolkit changed, with Undo for moves, startup, DNS and game-route changes. |

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1 (built in)
- Administrator rights (drivers, startup items, DNS and routes need them)

## Run it

1. Download or clone this repository.
2. Right-click `PCToolkit.ps1` > **Run with PowerShell**, or from an administrator PowerShell:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\PCToolkit.ps1
   ```

### Optional: build the launcher

`Build\build-launcher.ps1` compiles `PC Toolkit.exe`, a tiny launcher that starts the app with admin rights and no console window, using the C# compiler that ships with Windows (.NET Framework 4). You build it yourself from the source in `Build\`, so no prebuilt binary is published.

```powershell
powershell -ExecutionPolicy Bypass -File .\Build\build-launcher.ps1
```

## Privacy

PC Toolkit has no telemetry, analytics, accounts or update checks. It keeps everything on your PC:

- `settings.json` – your preferences, saved next to the scripts
- `Logs\` – Activity History and tool logs
- `Downloads\` – driver installers you choose to download

None of these are part of this repository (see `.gitignore`).

The app only goes online when you use a feature that needs it:

| Feature | Contacts | What is sent |
|---|---|---|
| Driver Updates | Windows Update, nvidia.com, amd.com, asus.com | Your GPU / motherboard model, to look up the matching driver |
| File Organizer > *Group by place* (off by default) | nominatim.openstreetmap.org | Rounded GPS coordinates of your photos, to get town names. Results are cached locally. |
| Network Tools | The servers you choose to test (Cloudflare, AWS regions, game servers) | Pings and route traces only |

## Safety

- Game Mode and the network tools never read, close or touch game or anti-cheat processes. Route changes are only made while the game is closed, and they reset on restart.
- Disk Space Analyzer and Duplicate Finder send files to the Recycle Bin rather than deleting them outright.
- Mouse Test listens to the mouse only while a test runs and only while its own window is in front.

## License

[MIT](LICENSE)
