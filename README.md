# Windows DesktopUI Suite

All-in-one Windows 11 macOS-style desktop suite installer (**Muelle + QNotch + Dynamic Theme + Everything**) with pre-configured settings, automatic flush alignment, AI-launch auto-sync, and multi-cloud backup.

![Unified Windows 11 Desktop Preview](assets/combined-desktop-preview.png)

---

## Quick Start & Safety Notes

1. Download **`DesktopUI-Setup.exe`** (or **`DesktopUI-Suite-Windows.zip`**) from the [**Latest Releases**](https://github.com/RayMorningstar/Windows-DesktopUI-Suite/releases/latest) page:
   - Direct download: [`DesktopUI-Setup.exe`](https://github.com/RayMorningstar/Windows-DesktopUI-Suite/releases/latest/download/DesktopUI-Setup.exe)
2. Double-click **`DesktopUI-Setup.exe`**.
   > **Windows SmartScreen Note:** Because `DesktopUI-Setup.exe` is compiled automatically by GitHub Actions without a paid EV code-signing certificate, Windows Defender SmartScreen may show *"Windows protected your PC"*. Click **More info** → **Run anyway** to run the installer.
3. Use the clickable dark-themed **DesktopUI Suite** GUI window (custom icon, live app status badges, and CCleaner-style progress bar with zero terminal windows):
   - **First-Time Install & Setup** — Checks each app individually (**Muelle**, **QNotch**, **Dynamic Theme**, **Voidtools Everything**); installs only missing apps and applies embedded `configs/` only for newly installed apps (preserving existing settings); registers QNotch under `%LOCALAPPDATA%\Programs\QNotch` with a Start Menu shortcut and Windows *Installed apps* entry; creates a `DesktopUI Suite` Start Menu shortcut; registers silent logon tasks (`StartDesktopUIOnLogon`, `SyncDesktopUIOnAILaunch`, `QNotch-Offset`); launches the desktop UI; configures cloud backup; and optionally cleans up a temporary `Downloads` installer.
   - **Restart Muelle & QNotch** — Cleanly restarts `muelle.exe`, `QNotch.exe`, and the 28px Win32 flush-alignment watcher.
   - **Update Muelle & QNotch Now** — Checks GitHub Releases for newer tags of Muelle and QNotch before downloading, updates only what changed, and restarts cleanly.
   - **Configure Cloud Backup** — Checkbox selector for Google Drive, OneDrive, Dropbox, Proton Drive, iCloud Drive, local folder only (`backups/`), or disabling backups (`backup-config.json`).
   - **Run Backup Now** — Compresses your Muelle, QNotch, and Everything configs plus suite scripts into a timestamped `.zip` in your selected destination(s), keeping the 5 newest backups per target.
   - **Uninstall & Restore Stock Windows** — Prompts for confirmation, cleanly stops Muelle, QNotch, and background watchers, removes scheduled tasks and shortcuts, uninstalls Muelle, QNotch, Dynamic Theme, and Everything, and restarts `explorer.exe` to restore the native Windows taskbar.

---

## What `DesktopUI-Setup.exe` Installs

### 1. Muelle
- **Official Repo:** https://github.com/crafter-station/Muelle | **License:** MIT
- Lightweight Rust macOS-style dock with icon magnification, Genie minimize effect, top menu bar, and live AI quota monitoring.

![Muelle Official Preview](https://github.com/user-attachments/assets/580b235e-6141-493a-a333-8f2b96f3acca)

---

### 2. QNotch
- **Official Repo:** https://github.com/Somafet/qnotch | **License:** MIT
- Performance-first Windows 11 Dynamic Island overlay for media controls, clipboard history, file shelf, timer, and passive Game Mode network speeds — automatically aligned 28px flush below Muelle's menu bar via `DesktopUI-Manager.ps1 -Action Offset`.

![QNotch Official Preview](assets/qnotch-overview.gif)

---

### 3. Dynamic Theme
- **Official Store Page:** https://apps.microsoft.com/detail/9nblggh1zbkw | **License:** Free Microsoft Store App (`winget install 9NBLGGH1ZBKW`)
- Automatically rotates daily Windows Spotlight lock screen photos (without text clutter) and matching Bing desktop wallpapers.

---

### 4. Voidtools Everything
- **Official Website:** https://www.voidtools.com/ | **License:** Freeware (`winget install voidtools.Everything`)
- Instantaneous `<0.1s` filename search across your entire SSD while keeping native Windows File Explorer as your default file manager.
