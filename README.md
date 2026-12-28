# DesktopUI Suite (v2.0.0)

**v2.0.0** is a complete rewrite in **native C# WPF (`.NET 9` / `net9.0-windows` with `WPF-UI 4.3.0`)** — delivering **zero antivirus false positives** (replacing the legacy PowerShell `ps2exe` wrapper, archived on the [`legacy-powershell`](../../tree/legacy-powershell) branch).

![Unified Windows 11 Desktop Preview](assets/combined-desktop-preview.png)

---

## What's New in v2.0.0

- **Zero Antivirus False Positives:** Compiled directly as a native single-file `.NET 9` WPF desktop application (`DesktopUI.exe`) without PowerShell script-to-EXE wrapping.
- **AMOLED Black Title Bar & macOS Controls:** Fixed-size dark card UI (`#111318` / `#1A1D24` / `#2B303C`) with an `#000000` draggable top bar, pop-out macOS-style **Minimize (`#FFBD2E`)** and **Close (`#FF5F56`)** buttons, and the native DesktopUI Suite icon (`assets/app_logo.png` / `assets/app.ico`).
- **Native Windows Registry & Service Controls:** Directly reads and manages per-user Registry state (`HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall`, AppX packages), Windows Services via `System.ServiceProcess.ServiceController` (such as Voidtools Everything), WMI process management (`System.Management`), Windows Task Scheduler XML jobs, and a native Win32 `SetWinEventHook` offset watcher (`-Action Offset`) with zero hidden PowerShell windows.
- **Installed-Only App Updater:** Checks official GitHub Releases (`crafter-station/Muelle`, `Somafet/qnotch`, `FortoGraphy/prism-download-manager`) and `winget` upgrades exclusively for suite apps already installed on your PC.
- **System Cleanup & Multi-Cloud Backups:** Stages and rotates the 5 newest `.zip` config snapshots across Google Drive, OneDrive, Dropbox, Proton Drive, iCloud Drive, or `backups/`, and cleanly uninstalls suite apps, tasks, shortcuts, and Registry entries while restoring `explorer.exe`.

---

## Quick Start

1. Download **`DesktopUI.exe`** from the [**v2.0.0 Latest Release**](https://github.com/RayMorningstar/Windows-DesktopUI-Suite/releases/latest) page.
2. Launch **`DesktopUI.exe`** (requests Administrator elevation via `app.manifest` to manage Windows services, scheduled tasks, and `winget` installs cleanly).
3. Select any action card (**First-Time Install & Setup**, **Restart Muelle & QNotch**, **Update Muelle & QNotch Now**, **Configure Cloud Backup**, **Run Backup Now**, or **Uninstall & Restore Stock Windows**) and click **Show details ▾** for real-time progress logs.

> **Windows SmartScreen Note:** Because personal open-source releases are not EV code-signed, SmartScreen may display *"Windows protected your PC"* on first launch. Click **More info** -> **Run anyway**.

---

## Suite Components

- **Muelle** (`https://github.com/crafter-station/Muelle`) — macOS-style top menu bar and dock.
- **QNotch** (`https://github.com/Somafet/qnotch`) — Windows 11 Dynamic Island overlay aligned flush below Muelle via `-Action Offset`.
- **Dynamic Theme** (`9NBLGGH1ZBKW`) — Daily Windows Spotlight lock screen and Bing desktop wallpapers.
- **Voidtools Everything** (`voidtools.Everything`) — Instant `<0.1s` file search & background indexing service.
- **Prism Download Manager** (`https://github.com/FortoGraphy/prism-download-manager`) — Open-source multi-connection download manager.

---

## Building from Source

```powershell
dotnet publish DesktopUI.csproj -c Release -r win-x64 --self-contained false -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o ./publish
```
