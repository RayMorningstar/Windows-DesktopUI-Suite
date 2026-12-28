# DesktopUI Suite

A native Windows 11 **C# WPF (.NET 9 + WPF-UI 4.3.0)** desktop suite manager featuring a fixed-size dark card UI, AMOLED black draggable title bar with pop-out macOS window controls, native Windows Registry & Service management, installed-only app updating, and multi-cloud configuration backup/cleanup utilities.

![Unified Windows 11 Desktop Preview](assets/combined-desktop-preview.png)

---

## Features

- **Native Dark Windows 11 Shell:** Built with `.NET 9` (`net9.0-windows`) and `WPF-UI 4.3.0` (`#111318` / `#1A1D24` / `#2B303C` dark card palette, `#000000` AMOLED draggable title bar, rounded DWM corners, and macOS `#FFBD2E` / `#FF5F56` Minimize & Close buttons).
- **Live Status Monitoring:** Detects installed state and version metadata natively via the Windows Registry (`HKCU`/`HKLM`), filesystem paths, AppX packages, and `System.ServiceProcess.ServiceController` (including Voidtools Everything background service status).
- **Selective App Installer:** Interactive modal to install **Muelle**, **QNotch**, **Dynamic Theme**, **Voidtools Everything**, and **Prism Download Manager** cleanly with optional overwrite prompts for existing configs.
- **Installed-Only App Updater:** Checks GitHub Releases (`crafter-station/Muelle`, `Somafet/qnotch`, `FortoGraphy/prism-download-manager`) and `winget` upgrades exclusively for apps already installed on the system.
- **Native Win32 Background Watchers & Tasks:** Includes built-in headless C# modes (`-Action Offset` via Win32 `SetWinEventHook`, `-Action SyncAI`, `-Action OpenQNotchSettings` via UI Automation, `-Action Restart`, `-Action Backup`) and native Task Scheduler / Start Menu integrations with zero console windows.
- **Multi-Cloud Backup & System Cleanup:** Compresses app configs into timestamped `.zip` snapshots across Google Drive, OneDrive, Dropbox, Proton Drive, iCloud Drive, or `backups/` (retaining the 5 newest), and cleanly uninstalls suite apps, Registry uninstall entries, Startup shortcuts, and scheduled tasks while restoring `explorer.exe`.

---

## Quick Start

1. Download **`DesktopUI.exe`** from the [**Latest Releases**](https://github.com/RayMorningstar/Windows-DesktopUI-Suite/releases/latest) page.
2. Run **`DesktopUI.exe`** (requests Administrator elevation via `app.manifest` to manage Windows services, scheduled tasks, and `winget` packages cleanly).
3. Use the **First-Time Install & Setup**, **Restart**, **Update**, **Configure Cloud Backup**, **Run Backup Now**, or **Uninstall & Restore Stock Windows** action cards, and expand **Show details ▾** for real-time progress logs.

> **Windows SmartScreen Note:** Unsigned release builds may show Windows Defender SmartScreen (*"Windows protected your PC"*). Click **More info** -> **Run anyway** to proceed.

---

## Building from Source

```powershell
dotnet publish DesktopUI.csproj -c Release -r win-x64 --self-contained false -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o ./publish
```
