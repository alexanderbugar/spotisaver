# SpotiSaver for Windows 11 (Native WinUI 3)

Native Windows 11 port of SpotiSaver built with **WinUI 3 (Windows App SDK 1.6)** and **`Microsoft.UI.Composition`**.

## Highlights
- **Native Windows 11 UI**: Fluent 2 `NavigationView`, Mica backdrop, integrated title bar, settings search, and `SettingsCard` controls.
- **Exact SpotiSaver Springs & Continuous Squircles**:
  - Same analytic damped harmonic oscillator (`SpringResponse.TileFlip` ω₀ = 6.4, ζ = 0.94; `TilePop` ω₀ = 9.2, ζ = 0.86) driven at native display refresh rate (60 / 120 / 240 Hz) with 0% idle CPU when settled.
  - True G²-continuous Apple-style squircles (`SquircleGeometry` via `CompositionPath` + `CompositionGeometricClip` + `ShapeVisual` translucent rim).
  - Clean full-bleed mosaic adapted for standard Windows laptops (**no notch veil, no clock veil, no clock shadow**).
- **Spotify Personal Tier PKCE & Extended Streaming History**:
  - Loopback PKCE OAuth (`http://127.0.0.1:43821/callback`, no Client Secret).
  - Tokens encrypted at rest via **Windows DPAPI** (`DataProtectionScope.CurrentUser`).
  - Local-only Extended Streaming History (`Streaming_History_Audio_*.json`) importer with drag-and-drop.
  - Zero-idle-RAM scheduled refresh via **Windows Task Scheduler** (`SpotiSaver.exe --sync`).
- **Native Windows `.scr` Integration**:
  - Unpackaged, self-contained WinUI 3 app (`SpotiSaver.exe`) for reliable multi-monitor execution on `WinSta0\Screen-saver`.
  - Tiny (~45 KB) native Win32 C++ stub (`SpotiSaver.scr`) for `C:\Windows\System32` dropdown registration and `/p <HWND>` live preview inside Windows Screen Saver Settings (`desk.cpl`).

---

## Step-by-Step Setup on Your Windows 11 Laptop

### 1. Install Prerequisites (PowerShell)

1. **Windows 11** (22H2 / build `22621` or newer, x64 or ARM64).
2. **.NET 8 SDK** (required):
   ```powershell
   winget install Microsoft.DotNet.SDK.8
   ```
3. **Visual Studio C++ Build Tools** *(recommended — compiles the ~45 KB native `SpotiSaver.scr` stub so SpotiSaver appears in `System32` and renders live preview inside Windows Screen Saver Settings)*:
   ```powershell
   winget install Microsoft.VisualStudio.2022.BuildTools --override "--quiet --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
   ```
   > Close and reopen PowerShell after installing `.NET 8 SDK` so `dotnet` is on `PATH`.
   > If you skip C++ Build Tools, `build.ps1` still succeeds and creates a per-user `SpotiSaver.scr` copy — it will activate on idle, just without the `System32` dropdown entry or `desk.cpl` preview box.

### 2. Clone or Pull the Repo

```powershell
git clone https://github.com/alexanderbugar/spotisaver.git
cd spotisaver\windows
```
*(Or `git pull` if already cloned.)*

### 3. Build

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build.ps1
```

Optional flags:
- `-Configuration Debug` (default: `Release`)
- `-Arch x64` or `-Arch arm64` (auto-detected by default)

Build output is placed in `windows\dist\SpotiSaver\`.

### 4. Run & Test

```powershell
# Open the WinUI 3 Settings app
.\dist\SpotiSaver\SpotiSaver.exe

# Preview full-screen screensaver mode across all monitors immediately
.\dist\SpotiSaver\SpotiSaver.exe --screensaver
```

### 5. Install & Activate as Your Windows 11 Screen Saver

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install-screensaver.ps1
```

What this does:
- Copies the self-contained app to `%LocalAppData%\SpotiSaver\App\` (so moving or deleting the git clone won't break your screensaver).
- Records the path in `HKCU\Software\SpotiSaver\AppExePath`.
- Copies the tiny native `SpotiSaver.scr` stub into `C:\Windows\System32\` (one-time UAC prompt).
- Activates `SpotiSaver.scr` in `HKCU\Control Panel\Desktop` with a default 5-minute idle timeout (`-TimeoutSeconds 300`).

Options:
- **Zero-UAC per-user install** (skips `System32`; triggers on idle automatically, though `desk.cpl`'s dropdown only lists `System32` files):
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\install-screensaver.ps1 -PerUser
  ```
- **Custom wait time (e.g. 3 minutes)**:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\install-screensaver.ps1 -TimeoutSeconds 180
  ```
- **Open Windows Screen Saver Settings** (to adjust wait time or toggle *"On resume, display logon screen"*):
  ```powershell
  control.exe desk.cpl,,@screensaver
  ```
- You can also click **Install & Activate** directly on the **Overview** page inside the SpotiSaver app.

---

## Autorun & Background Behavior

**SpotiSaver does not need a login startup app or system tray process (0 MB idle RAM):**
- **Screen Saver (automatic after reboot):** Once installed, Windows itself triggers `SpotiSaver.scr` whenever your laptop is idle for the configured timeout — even right after a fresh reboot, without `SpotiSaver.exe` running.
- **Background Artwork Sync (optional, automatic after reboot):** Under **Music Source → Background refresh**, choosing **Daily** or **Weekly** creates a per-user Windows Task Scheduler job (`SpotiSaverBackgroundSync`). It runs `SpotiSaver.exe --sync` silently (skipping WinUI/GPU startup completely), refreshes your cached covers, and exits immediately.

---

## Spotify Setup (Same Personal App as macOS)

1. Open the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and select your Personal app.
2. Under **Settings → Redirect URIs**, ensure this exact URI is added:
   ```
   http://127.0.0.1:43821/callback
   ```
3. Open **SpotiSaver → Spotify**, paste your **Client ID**, and click **Sign In with Spotify...**.
4. *(Optional)* Drop your `Streaming_History_Audio_*.json` files onto the **History Import** page for lifetime top albums/tracks.

---

## CLI Reference

| Command | Behavior |
|---|---|
| `SpotiSaver.exe` or `--settings` | Opens the WinUI 3 Settings window |
| `SpotiSaver.exe --screensaver` (or `/s`) | Runs full-screen multi-monitor mosaic screensaver |
| `SpotiSaver.exe --sync` | Headless artwork sync if due (no UI, exits immediately) |
| `SpotiSaver.exe --sync --force` | Forces an immediate headless artwork sync |

---

## Opening in Visual Studio 2022 (Optional)

Open `windows\SpotiSaver.sln` in Visual Studio 2022 (with the **Windows application development** / **.NET desktop development** workload), choose **`x64`** or **`ARM64`** in the platform dropdown (not `Any CPU`), and press **F5** to build and debug `SpotiSaver.App`.

---

## Uninstall

```powershell
# Remove scheduled background sync task (if enabled)
schtasks /Delete /F /TN "SpotiSaverBackgroundSync" 2>$null

# Remove installed app and cached covers/settings
Remove-Item -Recurse -Force "$env:LOCALAPPDATA\SpotiSaver" -ErrorAction SilentlyContinue

# Remove System32 stub (run in elevated PowerShell if installed system-wide)
Remove-Item -Force "$env:SystemRoot\System32\SpotiSaver.scr" -ErrorAction SilentlyContinue
```
Then select `(None)` or another screen saver in `control.exe desk.cpl,,@screensaver`.
