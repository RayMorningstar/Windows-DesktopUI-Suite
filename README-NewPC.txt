================================================================================
Windows-DesktopUI-Suite — New-PC Setup & Reference Guide
================================================================================

1. DESKTOP UI STACK
-------------------
- Muelle (top menu bar + intelligent dock)
  - Installer: https://github.com/crafter-station/Muelle/releases/latest/download/Muelle-Setup.exe
  - Config:    %APPDATA%\Muelle (sanitized baseline in configs\Muelle\)
  - Binary:    %LOCALAPPDATA%\Programs\Muelle\muelle.exe

- QNotch (dynamic notch overlay — official release)
  - Release:   https://github.com/Somafet/qnotch/releases/latest (QNotch-self-contained.zip)
  - Location:  C:\Tools\DesktopUI\QNotch\QNotch.exe
  - Config:    %APPDATA%\QNotch (sanitized baseline in configs\QNotch\)
  - Hotkeys:   Ctrl+Shift+Q (toggle notch), Ctrl+Shift+G (toggle Game Mode)
  - Alignment: offset-qnotch.ps1 dynamically detects MuelleMenuBar's bottom edge
               (default fallback: 28 DIPs) via Win32 SetWinEventHook so QNotch
               sits flush beneath Muelle with zero gap.

- Dynamic Theme
  - Install:   winget install --id 9NBLGGH1ZBKW -e --accept-package-agreements --accept-source-agreements
  - Settings:  Lock screen = Windows Spotlight | Background = Bing

- Voidtools Everything + Native Windows File Explorer
  - Everything: winget install --id voidtools.Everything -e --accept-package-agreements --accept-source-agreements
                (Uses default $exec("%1") so folders open directly in native File Explorer)
  - Windows Enhanced Search: Enabled (with game folders excluded)


2. SCRIPTS & CONFIGS IN C:\Tools\DesktopUI
------------------------------------------
- setup-all.ps1               : One-shot New-PC bootstrapper (installs Muelle, official
                                QNotch, Dynamic Theme, Everything; restores configs\;
                                creates Startup shortcut + SyncDesktopUIOnAILaunch task;
                                runs configure-backup.bat; launches UI).
- restart-ui.bat              : Force-closes QNotch.exe and muelle.exe, waits 1s, and
                                relaunches QNotch, Muelle, and offset-qnotch.ps1.
- offset-qnotch.ps1           : Persistent single-instance Win32 SetWinEventHook watcher
                                keeping QNotch snapped flush below MuelleMenuBar.
- sync-ui-on-ai-launch.ps1    : Polls every 5s at logon for any AI assistant, coding IDE/agent,
                                or local LLM runtime, waits 8s, and runs restart-ui.bat.
- run-sync-silent.vbs         : Silent wrapper for SyncDesktopUIOnAILaunch logon task.
- backup-manager.ps1          : Multi-cloud backup manager (-Configure interactive menu for
                                Google Drive, OneDrive, Dropbox, Proton Drive, iCloud Drive,
                                All, Local only, or Disable; retains 5 newest zips/target).
- configure-backup.bat        : Interactive launcher for backup-manager.ps1 -Configure.
- backup-to-cloud.bat         : Runs backup-manager.ps1 using backup-config.json.
- run-backup-silent.vbs       : Silent wrapper for weekly BackupDesktopUIToCloud task.
- update-qnotch.bat           : Checks Somafet/qnotch latest official release against
                                QNotch\version.txt, updates if newer, and runs restart-ui.bat.
- configs\                    : Sanitized Muelle & QNotch config baselines (no tokens/logs).


3. QUICK RESTORE ON A NEW PC
----------------------------
1. Clone your private repo into C:\Tools\DesktopUI:
     git clone https://github.com/Kushwanth-Doddi/Windows-DesktopUI-Suite.git C:\Tools\DesktopUI
2. Run in PowerShell:
     powershell -ExecutionPolicy Bypass -File C:\Tools\DesktopUI\setup-all.ps1
