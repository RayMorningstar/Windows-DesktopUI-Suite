# Windows DesktopUI Suite

A one-click Windows 11 desktop customization suite featuring **Muelle** (macOS-style menu bar + intelligent dock), **official QNotch** (aligned flush beneath Muelle), **Dynamic Theme**, and **Voidtools Everything**, all managed by a single unified tool.

## Download & Install

1. Download **`DesktopUI-Setup.exe`** (or **`DesktopUI-Suite-Windows.zip`**) from the [**Latest Releases**](https://github.com/Kushwanth-Doddi/Windows-DesktopUI-Suite/releases/latest) page:
   - Direct download: [`DesktopUI-Setup.exe`](https://github.com/Kushwanth-Doddi/Windows-DesktopUI-Suite/releases/latest/download/DesktopUI-Setup.exe)
2. Double-click `DesktopUI-Setup.exe`.
   > **Windows SmartScreen note:** Because this executable is compiled automatically by GitHub Actions without a paid code-signing certificate, Windows Defender SmartScreen may show *"Windows protected your PC"*. Click **More info** → **Run anyway** to launch the installer.
3. Choose **`1. First-Time Install & Setup`** from the interactive menu.

## What `DesktopUI-Manager.ps1` / `DesktopUI-Setup.exe` Includes

- **`1. First-Time Install & Setup`**: Installs Muelle, official QNotch, Dynamic Theme, and Everything; restores sanitized `configs/`; configures multi-cloud backups; and registers silent background tasks (`SyncDesktopUIOnAILaunch` + `QNotch-Offset`).
- **`2. Restart Muelle & QNotch`**: Cleanly restarts Muelle, QNotch, and the Win32 flush-alignment watcher.
- **`3. Update Muelle & QNotch Now`**: Downloads the latest official Muelle and QNotch releases from GitHub and restarts them.
- **`4. Configure Cloud Backup`**: Lets you back up configs and scripts to Google Drive, OneDrive, Dropbox, Proton Drive, iCloud Drive, local folder only, or disable backups.
- **`5. Run Backup Now`**: Creates a timestamped backup `.zip` (retaining the 5 newest per target).
- **`6. Uninstall & Restore Stock Windows`**: Cleanly stops and uninstalls everything and restores the native Windows taskbar.
