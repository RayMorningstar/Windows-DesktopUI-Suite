param(
    [ValidateSet('', 'Setup', 'Restart', 'Update', 'ConfigureBackup', 'Backup', 'Uninstall', 'Offset', 'SyncAI')]
    [string]$Action = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$InstallDir = 'C:\Tools\DesktopUI'
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) }
$ManagerScript = Join-Path $InstallDir 'DesktopUI-Manager.ps1'
$BackupConfigPath = Join-Path $InstallDir 'backup-config.json'
$LocalBackupDir = Join-Path $InstallDir 'backups'
$RepoOwner = 'RayMorningstar'
$RepoName = 'Windows-DesktopUI-Suite'
$DefaultOffsetDips = 28

function Ensure-Directory([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Start-ProcessNoWindow([string]$FilePath, [string]$Arguments = '', [string]$WorkingDirectory = '') {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }
    $psi.CreateNoWindow = $true
    $psi.UseShellExecute = $false
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    [void][System.Diagnostics.Process]::Start($psi)
}

function Copy-TreeSafe([string]$Src, [string]$Dst) {
    if (-not (Test-Path -LiteralPath $Src)) { return }
    Ensure-Directory $Dst
    foreach ($item in Get-ChildItem -LiteralPath $Src -Force) {
        $target = Join-Path $Dst $item.Name
        if ($item.PSIsContainer) {
            Copy-TreeSafe $item.FullName $target
        } else {
            try {
                Copy-Item -LiteralPath $item.FullName -Destination $target -Force -ErrorAction Stop
            } catch {
                try {
                    $inStream = [System.IO.File]::Open($item.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    try {
                        $outStream = [System.IO.File]::Create($target)
                        try { $inStream.CopyTo($outStream) } finally { $outStream.Dispose() }
                    } finally { $inStream.Dispose() }
                } catch {
                    Write-Warning ("Skipped locked file: " + $item.FullName)
                }
            }
        }
    }
}

function Install-LatestMuelle {
    $installer = Join-Path $env:TEMP 'Muelle-Setup.exe'
    Write-Host 'Downloading latest Muelle...' -ForegroundColor Cyan
    try {
        curl.exe -fL --connect-timeout 15 --max-time 120 -A 'DesktopUI-Manager' -o $installer 'https://github.com/crafter-station/Muelle/releases/latest/download/Muelle-Setup.exe'
        if ($LASTEXITCODE -ne 0) { throw "Failed to download Muelle-Setup.exe (exit $LASTEXITCODE)" }
        $mb = [Math]::Round((Get-Item -LiteralPath $installer).Length / 1MB, 2)
        Write-Host "Downloaded Muelle-Setup.exe ($mb MB). Installing silently..." -ForegroundColor Cyan
        Stop-Process -Name muelle -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        $proc = Start-Process -FilePath $installer -ArgumentList '/S' -PassThru
        if ($proc -and -not $proc.WaitForExit(60000)) {
            Write-Warning 'Muelle installer exceeded 60s wait; continuing.'
        }
        Write-Host 'Muelle installed.' -ForegroundColor Green
    } finally {
        if (Test-Path -LiteralPath $installer) { Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue }
    }
}

function Install-LatestOfficialQNotch {
    $qnotchDir = Join-Path $InstallDir 'QNotch'
    $verFile = Join-Path $qnotchDir 'version.txt'
    $tmpZip = Join-Path $env:TEMP 'QNotch-self-contained.zip'
    Write-Host 'Checking latest official QNotch release...' -ForegroundColor Cyan
    try {
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/Somafet/qnotch/releases/latest' -Headers @{ 'User-Agent' = 'DesktopUI-Manager' } -TimeoutSec 20
        $asset = $rel.assets | Where-Object { $_.name -eq 'QNotch-self-contained.zip' } | Select-Object -First 1
        if (-not $asset) { throw 'QNotch-self-contained.zip not found on latest Somafet/qnotch release.' }
        $remoteTag = $rel.tag_name.ToString() + '-' + $asset.id.ToString()
        $localTag = if (Test-Path -LiteralPath $verFile) { (Get-Content -LiteralPath $verFile -Raw).Trim() } else { '' }
        if ($remoteTag -eq $localTag -and (Test-Path -LiteralPath (Join-Path $qnotchDir 'QNotch.exe'))) {
            Write-Host "QNotch is already up to date ($localTag)." -ForegroundColor Green
            return
        }
        Write-Host "Downloading official QNotch ($remoteTag)..." -ForegroundColor Cyan
        curl.exe -fL --connect-timeout 15 --max-time 120 -A 'DesktopUI-Manager' -o $tmpZip $asset.browser_download_url
        if ($LASTEXITCODE -ne 0) { throw "Failed to download QNotch-self-contained.zip (exit $LASTEXITCODE)" }
        $mb = [Math]::Round((Get-Item -LiteralPath $tmpZip).Length / 1MB, 2)
        Write-Host "Downloaded QNotch-self-contained.zip ($mb MB). Extracting..." -ForegroundColor Cyan
        Stop-Process -Name QNotch -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        Ensure-Directory $qnotchDir
        tar.exe -xf $tmpZip -C $qnotchDir
        if ($LASTEXITCODE -ne 0) { throw "tar.exe extraction failed (exit $LASTEXITCODE)" }
        Set-Content -LiteralPath $verFile -Value $remoteTag -Encoding ASCII
        Write-Host "QNotch updated to $remoteTag." -ForegroundColor Green
    } finally {
        if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue }
    }
}

function Ensure-SuiteAssetsAndConfigs {
    Ensure-Directory $InstallDir
    $localConfigs = Join-Path $ScriptDir 'configs'
    $targetConfigs = Join-Path $InstallDir 'configs'

    if ($PSCommandPath -and $PSCommandPath -like '*.ps1' -and ($PSCommandPath -ne $ManagerScript)) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $ManagerScript -Force
    }

    if (Test-Path -LiteralPath $localConfigs) {
        if ($localConfigs -ne $targetConfigs) {
            Copy-TreeSafe $localConfigs $targetConfigs
        }
    }

    if (-not (Test-Path -LiteralPath $ManagerScript) -or -not (Test-Path -LiteralPath $targetConfigs)) {
        Write-Host "Downloading configs and DesktopUI-Manager.ps1 from $RepoOwner/$RepoName..." -ForegroundColor Cyan
        $archiveZip = Join-Path $env:TEMP 'DesktopUI-Suite-main.zip'
        $extractDir = Join-Path $env:TEMP 'DesktopUI-Suite-extract'
        try {
            curl.exe -fL --connect-timeout 15 --max-time 120 -A 'DesktopUI-Manager' -o $archiveZip "https://github.com/$RepoOwner/$RepoName/archive/refs/heads/main.zip"
            if ($LASTEXITCODE -ne 0) { throw 'Could not download suite archive from GitHub.' }
            if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
            Ensure-Directory $extractDir
            tar.exe -xf $archiveZip -C $extractDir
            $root = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
            if ($root) {
                $dlManager = Join-Path $root.FullName 'DesktopUI-Manager.ps1'
                $dlConfigs = Join-Path $root.FullName 'configs'
                if ((Test-Path -LiteralPath $dlManager) -and -not (Test-Path -LiteralPath $ManagerScript)) {
                    Copy-Item -LiteralPath $dlManager -Destination $ManagerScript -Force
                }
                if ((Test-Path -LiteralPath $dlConfigs) -and -not (Test-Path -LiteralPath $targetConfigs)) {
                    Copy-TreeSafe $dlConfigs $targetConfigs
                }
            }
        } finally {
            if (Test-Path -LiteralPath $archiveZip) { Remove-Item -LiteralPath $archiveZip -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    $mSrc = Join-Path $targetConfigs 'Muelle'
    if (Test-Path -LiteralPath $mSrc) { Copy-TreeSafe $mSrc (Join-Path $env:APPDATA 'Muelle') }

    $qSrc = Join-Path $targetConfigs 'QNotch'
    if (Test-Path -LiteralPath $qSrc) { Copy-TreeSafe $qSrc (Join-Path $env:APPDATA 'QNotch') }
}

function Register-DesktopTasks {
    $userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

    # Startup shortcut for Offset watcher (conhost --headless prevents console flash)
    $startupDir = [Environment]::GetFolderPath('Startup')
    $lnkPath = Join-Path $startupDir 'QNotch-Offset.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($lnkPath)
    $sc.TargetPath = 'conhost.exe'
    $sc.Arguments = "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ManagerScript`" -Action Offset"
    $sc.WorkingDirectory = $InstallDir
    $sc.WindowStyle = 7
    $sc.Save()

    # Silent logon task for AI launch sync (conhost --headless prevents console flash)
    Unregister-ScheduledTask -TaskName 'SyncMuelleOnAntigravity' -Confirm:$false -ErrorAction SilentlyContinue
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ManagerScript`" -Action SyncAI"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName 'SyncDesktopUIOnAILaunch' -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description 'Waits for any desktop AI client launch at logon and restarts Muelle + QNotch.' -Force | Out-Null

    # Silent logon task to start Muelle, QNotch, and Offset watcher at user logon
    $startAction = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ManagerScript`" -Action Restart"
    $startTrigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $startSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'StartDesktopUIOnLogon' -Action $startAction -Trigger $startTrigger -Settings $startSettings -Principal $principal `
        -Description 'Silently launches Muelle, QNotch, and the 28px Offset watcher at user logon.' -Force | Out-Null
}

function Set-BackupTask([bool]$Enable) {
    Unregister-ScheduledTask -TaskName 'BackupDesktopUIToGoogleDrive' -Confirm:$false -ErrorAction SilentlyContinue
    if (-not $Enable) {
        Unregister-ScheduledTask -TaskName 'BackupDesktopUIToCloud' -Confirm:$false -ErrorAction SilentlyContinue
        return
    }
    $userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ManagerScript`" -Action Backup"
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 2:00PM
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName 'BackupDesktopUIToCloud' -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description 'Silently backs up DesktopUI configs and scripts weekly.' -Force | Out-Null
}

function Get-DetectedCloudDrives {
    $found = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    function Add-Drive([string]$Label, [string]$Path) {
        if ([string]::IsNullOrWhiteSpace($Path)) { return }
        if (Test-Path -LiteralPath $Path) {
            $norm = $Path.TrimEnd('\')
            if ($seen.Add($norm)) { $found.Add([pscustomobject]@{ Label = $Label; Path = $norm }) }
        }
    }

    Add-Drive 'Google Drive' 'G:\My Drive'
    Add-Drive 'Google Drive' (Join-Path $env:USERPROFILE 'Google Drive\My Drive')
    Add-Drive 'Google Drive' (Join-Path $env:USERPROFILE 'Google Drive')
    foreach ($d in ([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady })) {
        try {
            if ($d.VolumeLabel -eq 'Google Drive') {
                $myDrive = Join-Path $d.RootDirectory.FullName 'My Drive'
                if (Test-Path -LiteralPath $myDrive) { Add-Drive 'Google Drive' $myDrive }
                else { Add-Drive 'Google Drive' $d.RootDirectory.FullName }
            }
        } catch {}
    }

    Add-Drive 'OneDrive' $env:OneDrive
    Add-Drive 'OneDrive Consumer' $env:OneDriveConsumer
    Add-Drive 'OneDrive Commercial' $env:OneDriveCommercial
    Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Filter 'OneDrive*' -ErrorAction SilentlyContinue | ForEach-Object { Add-Drive ('OneDrive (' + $_.Name + ')') $_.FullName }
    Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Filter 'Dropbox*' -ErrorAction SilentlyContinue | ForEach-Object { Add-Drive ('Dropbox (' + $_.Name + ')') $_.FullName }
    Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Filter 'Proton Drive*' -ErrorAction SilentlyContinue | ForEach-Object { Add-Drive ('Proton Drive (' + $_.Name + ')') $_.FullName }
    Add-Drive 'iCloud Drive' (Join-Path $env:USERPROFILE 'iCloudDrive')
    return $found
}

function Invoke-ConfigureBackup {
    Ensure-Directory $InstallDir
    $drives = Get-DetectedCloudDrives
    Write-Host ''
    Write-Host '=== DesktopUI Cloud Backup Configuration ===' -ForegroundColor Cyan
    $idx = 1
    foreach ($d in $drives) {
        Write-Host ("  [$idx] $($d.Label) -> $($d.Path)")
        $idx++
    }
    $allOpt = $idx; $idx++
    $localOpt = $idx; $idx++
    $disableOpt = $idx

    Write-Host ("  [$allOpt] All detected cloud drives")
    Write-Host ("  [$localOpt] Local folder only ($LocalBackupDir)")
    Write-Host ("  [$disableOpt] Disable backups")
    Write-Host ''
    $raw = Read-Host 'Select option(s) (comma-separated for multiple, e.g. 1,2)'

    $selected = New-Object System.Collections.Generic.List[string]
    $mode = 'disabled'
    $enabled = $false
    $tokens = $raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ }

    if ($tokens -contains $disableOpt -or $tokens.Count -eq 0) {
        $enabled = $false; $mode = 'disabled'
    } elseif ($tokens -contains $allOpt) {
        $enabled = $true; $mode = 'all'
        foreach ($d in $drives) { $selected.Add((Join-Path $d.Path 'DesktopUI-Backups')) }
        if ($selected.Count -eq 0) { $mode = 'local'; $selected.Add($LocalBackupDir) }
    } elseif ($tokens -contains $localOpt -and $tokens.Count -eq 1) {
        $enabled = $true; $mode = 'local'; $selected.Add($LocalBackupDir)
    } else {
        foreach ($n in $tokens) {
            if ($n -ge 1 -and $n -le $drives.Count) { $selected.Add((Join-Path $drives[$n - 1].Path 'DesktopUI-Backups')) }
            elseif ($n -eq $localOpt) { $selected.Add($LocalBackupDir) }
        }
        if ($selected.Count -gt 0) { $enabled = $true; $mode = 'selected' }
    }

    $cfg = [ordered]@{ Enabled = $enabled; Mode = $mode; Targets = @($selected | Select-Object -Unique) }
    $cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $BackupConfigPath -Encoding UTF8
    Set-BackupTask -Enable $enabled

    if ($enabled) {
        Write-Host ("Backups ENABLED ($mode): " + ($cfg.Targets -join '; ')) -ForegroundColor Green
    } else {
        Write-Host 'Backups DISABLED and scheduled task removed.' -ForegroundColor Yellow
    }
}

function Invoke-Backup {
    if (-not (Test-Path -LiteralPath $BackupConfigPath)) {
        Write-Host 'backup-config.json not found. Run Configure Backup first.' -ForegroundColor Yellow
        return
    }
    $cfg = Get-Content -LiteralPath $BackupConfigPath -Raw | ConvertFrom-Json
    if (-not $cfg.Enabled -or -not $cfg.Targets -or $cfg.Targets.Count -eq 0) {
        Write-Host 'Backups are disabled in backup-config.json.' -ForegroundColor Yellow
        return
    }

    $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
    $zipName = 'DesktopUI-Backup-' + $ts + '.zip'
    $tempRoot = Join-Path $env:TEMP ('DesktopUI-Backup-Stage-' + $ts)
    $tempZip = Join-Path $env:TEMP $zipName

    try {
        Ensure-Directory $tempRoot
        Copy-TreeSafe (Join-Path $env:APPDATA 'Muelle') (Join-Path $tempRoot 'AppData\Muelle')
        foreach ($qSrc in @((Join-Path $env:USERPROFILE '.qnotch'), (Join-Path $env:APPDATA 'QNotch'), (Join-Path $env:LOCALAPPDATA 'QNotch'))) {
            if (Test-Path -LiteralPath $qSrc) {
                Copy-TreeSafe $qSrc (Join-Path $tempRoot ('QNotchConfig\' + (Split-Path $qSrc -Leaf)))
            }
        }
        Copy-TreeSafe (Join-Path $env:APPDATA 'Everything') (Join-Path $tempRoot 'AppData\Everything')

        $scriptsDst = Join-Path $tempRoot 'DesktopUI'
        Ensure-Directory $scriptsDst
        Get-ChildItem -LiteralPath $InstallDir -Force | Where-Object {
            $_.Name -notin @('QNotch', 'backups', '.git', 'qnotch-fork', 'backup-config.json', '.tokenade')
        } | ForEach-Object {
            $dstItem = Join-Path $scriptsDst $_.Name
            if ($_.PSIsContainer) { Copy-TreeSafe $_.FullName $dstItem }
            else { Copy-Item -LiteralPath $_.FullName -Destination $dstItem -Force }
        }

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($tempRoot, $tempZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)

        foreach ($targetDir in $cfg.Targets) {
            Ensure-Directory $targetDir
            $destZip = Join-Path $targetDir $zipName
            Copy-Item -LiteralPath $tempZip -Destination $destZip -Force
            Write-Host "Created backup: $destZip" -ForegroundColor Green

            $existing = Get-ChildItem -LiteralPath $targetDir -Filter 'DesktopUI-Backup-*.zip' -File | Sort-Object LastWriteTime -Descending
            foreach ($old in ($existing | Select-Object -Skip 5)) {
                Remove-Item -LiteralPath $old.FullName -Force
            }
        }
    } finally {
        if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-Restart {
    param([switch]$Silent)

    Stop-Process -Name QNotch -Force -ErrorAction SilentlyContinue
    Stop-Process -Name muelle -Force -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process | Where-Object {
        $_.Name -eq 'powershell.exe' -and $_.ProcessId -ne $PID -and $_.CommandLine -like '*DesktopUI-Manager.ps1*-Action Offset*'
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 1

    $qExe = Join-Path $InstallDir 'QNotch\QNotch.exe'
    $mExe = Join-Path $env:LOCALAPPDATA 'Programs\Muelle\muelle.exe'
    if (Test-Path -LiteralPath $qExe) { Start-ProcessNoWindow -FilePath $qExe -WorkingDirectory (Split-Path $qExe -Parent) }
    if (Test-Path -LiteralPath $mExe) { Start-ProcessNoWindow -FilePath $mExe -WorkingDirectory (Split-Path $mExe -Parent) }
    if (Test-Path -LiteralPath $ManagerScript) {
        Start-ProcessNoWindow -FilePath 'powershell.exe' -Arguments "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ManagerScript`" -Action Offset" -WorkingDirectory $InstallDir
    }
    if (-not $Silent) {
        Write-Host 'Muelle, QNotch, and Offset watcher restarted.' -ForegroundColor Green
    }
}

function Invoke-Setup {
    Ensure-SuiteAssetsAndConfigs
    Write-Host 'Installing Dynamic Theme & Voidtools Everything...' -ForegroundColor Cyan
    winget install --id 9NBLGGH1ZBKW -e --accept-package-agreements --accept-source-agreements
    winget install --id voidtools.Everything -e --accept-package-agreements --accept-source-agreements
    Install-LatestMuelle
    Install-LatestOfficialQNotch
    Register-DesktopTasks
    Invoke-ConfigureBackup
    Invoke-Restart
}

function Invoke-Update {
    Install-LatestMuelle
    Install-LatestOfficialQNotch
    Invoke-Restart
}

function Invoke-Uninstall {
    Write-Host 'Stopping DesktopUI processes and removing scheduled tasks...' -ForegroundColor Yellow
    Stop-Process -Name QNotch -Force -ErrorAction SilentlyContinue
    Stop-Process -Name muelle -Force -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process | Where-Object {
        $_.Name -eq 'powershell.exe' -and $_.ProcessId -ne $PID -and $_.CommandLine -like '*DesktopUI-Manager.ps1*'
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    Unregister-ScheduledTask -TaskName 'StartDesktopUIOnLogon' -Confirm:$false -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName 'SyncDesktopUIOnAILaunch' -Confirm:$false -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName 'BackupDesktopUIToCloud' -Confirm:$false -ErrorAction SilentlyContinue
    $lnkPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'QNotch-Offset.lnk'
    if (Test-Path -LiteralPath $lnkPath) { Remove-Item -LiteralPath $lnkPath -Force -ErrorAction SilentlyContinue }

    $muelleUninst = Join-Path $env:LOCALAPPDATA 'Programs\Muelle\uninstall.exe'
    if (Test-Path -LiteralPath $muelleUninst) {
        Start-Process -FilePath $muelleUninst -ArgumentList '/S' -Wait
    }
    $qDir = Join-Path $InstallDir 'QNotch'
    if (Test-Path -LiteralPath $qDir) { Remove-Item -LiteralPath $qDir -Recurse -Force -ErrorAction SilentlyContinue }

    winget uninstall --id 9NBLGGH1ZBKW -e --accept-source-agreements
    winget uninstall --id voidtools.Everything -e --accept-source-agreements

    Write-Host 'Restoring Windows Explorer taskbar...' -ForegroundColor Cyan
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    Start-Process -FilePath 'explorer.exe'
    Write-Host 'Uninstall complete and stock Windows restored.' -ForegroundColor Green
}

function Invoke-OffsetWatcher {
    Add-Type -ReferencedAssemblies 'System.Windows.Forms' -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

public sealed class QNotchOffsetWatcher
{
    private const int SW_HIDE = 0;
    private const int MONITOR_DEFAULTTONEAREST = 2;
    private const uint EVENT_OBJECT_LOCATIONCHANGE = 0x800B;
    private const uint WINEVENT_OUTOFCONTEXT = 0x0000;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOACTIVATE = 0x0010;
    private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    private static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    public delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }

    [DllImport("kernel32.dll")] private static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);
    [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
    [DllImport("user32.dll")] private static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);
    [DllImport("user32.dll")] private static extern bool UnhookWinEvent(IntPtr hWinEventHook);

    private readonly int _defaultOffsetDips;
    private readonly List<IntPtr> _trackedHwnds = new List<IntPtr>();
    private readonly WinEventDelegate _winEventProc;
    private IntPtr _hook = IntPtr.Zero;
    private Process _hookedProc = null;
    private IntPtr _muelleBarHwnd = IntPtr.Zero;
    private int _lastMuelleSearchTick = 0;

    private QNotchOffsetWatcher(int defaultOffsetDips)
    {
        _defaultOffsetDips = defaultOffsetDips;
        _winEventProc = new WinEventDelegate(OnWinEvent);
    }

    public static void Run(int defaultOffsetDips)
    {
        IntPtr consoleHwnd = GetConsoleWindow();
        if (consoleHwnd != IntPtr.Zero) ShowWindow(consoleHwnd, SW_HIDE);

        try { if (!SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)) SetProcessDPIAware(); }
        catch { try { SetProcessDPIAware(); } catch { } }

        bool createdNew = false;
        Mutex mutex = new Mutex(true, @"Local\QNotchOffsetWatcher_SingleInstance", out createdNew);
        try
        {
            if (!createdNew)
            {
                bool acquired = false;
                try { acquired = mutex.WaitOne(0); } catch (AbandonedMutexException) { acquired = true; }
                if (!acquired) return;
            }
            new QNotchOffsetWatcher(defaultOffsetDips).StartLoop();
        }
        finally
        {
            try { mutex.ReleaseMutex(); } catch { }
            mutex.Dispose();
        }
    }

    private void StartLoop()
    {
        System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
        timer.Interval = 500;
        timer.Tick += delegate(object sender, EventArgs e) { Tick(timer); };
        Tick(timer);
        timer.Start();
        Application.Run();
        timer.Stop();
        timer.Dispose();
        Unhook();
    }

    private void Tick(System.Windows.Forms.Timer timer)
    {
        if (_hookedProc != null)
        {
            bool exited = false;
            try { exited = _hookedProc.HasExited; } catch { exited = true; }
            if (exited) Unhook();
        }

        if (_hookedProc == null)
        {
            Process[] procs = Process.GetProcessesByName("QNotch");
            if (procs.Length > 0)
            {
                _hookedProc = procs[0];
                for (int i = 1; i < procs.Length; i++) procs[i].Dispose();
                _hook = SetWinEventHook(EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE, IntPtr.Zero, _winEventProc, (uint)_hookedProc.Id, 0, WINEVENT_OUTOFCONTEXT);
                timer.Interval = 500;
                RefreshWindows();
            }
            else
            {
                timer.Interval = 1000;
                return;
            }
        }

        bool needRefresh = _trackedHwnds.Count == 0;
        if (!needRefresh)
        {
            for (int i = 0; i < _trackedHwnds.Count; i++)
            {
                if (!IsWindow(_trackedHwnds[i]) || !IsWindowVisible(_trackedHwnds[i])) { needRefresh = true; break; }
            }
        }
        if (needRefresh) RefreshWindows();
        for (int i = 0; i < _trackedHwnds.Count; i++) ShiftIfAboveOffset(_trackedHwnds[i]);
    }

    private void Unhook()
    {
        if (_hook != IntPtr.Zero) { UnhookWinEvent(_hook); _hook = IntPtr.Zero; }
        if (_hookedProc != null) { _hookedProc.Dispose(); _hookedProc = null; }
        _trackedHwnds.Clear();
    }

    private void RefreshWindows()
    {
        _trackedHwnds.Clear();
        if (_hookedProc == null) return;
        uint targetPid = (uint)_hookedProc.Id;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            if (pid == targetPid && IsTargetNotchWindow(hWnd)) _trackedHwnds.Add(hWnd);
            return true;
        }, IntPtr.Zero);
    }

    private static bool IsTargetNotchWindow(IntPtr hWnd)
    {
        if (!IsWindowVisible(hWnd)) return false;
        StringBuilder sb = new StringBuilder(64);
        if (GetWindowText(hWnd, sb, sb.Capacity) <= 0) return false;
        string title = sb.ToString();
        return title == "QNotch" || title == "QNotch pill";
    }

    private void OnWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime)
    {
        if (hwnd == IntPtr.Zero || idObject != 0 || idChild != 0) return;
        if (!_trackedHwnds.Contains(hwnd))
        {
            if (!IsTargetNotchWindow(hwnd)) return;
            _trackedHwnds.Add(hwnd);
        }
        ShiftIfAboveOffset(hwnd);
    }

    private void ShiftIfAboveOffset(IntPtr hWnd)
    {
        RECT rect;
        if (!GetWindowRect(hWnd, out rect)) return;
        if (rect.Right - rect.Left <= 0 || rect.Bottom - rect.Top <= 0 || rect.Left <= -10000) return;

        IntPtr hMon = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
        if (hMon == IntPtr.Zero) return;
        MONITORINFO mi = new MONITORINFO();
        mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfo(hMon, ref mi)) return;

        int targetY = GetTargetTopY(hMon, ref mi, hWnd);
        if (targetY <= mi.rcMonitor.Top) return;
        if (rect.Top >= targetY || rect.Top < mi.rcMonitor.Top - 500) return;
        SetWindowPos(hWnd, HWND_TOPMOST, rect.Left, targetY, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
    }

    private int GetTargetTopY(IntPtr hMon, ref MONITORINFO mi, IntPtr qNotchHwnd)
    {
        uint dpi = 96;
        try { uint d = GetDpiForWindow(qNotchHwnd); if (d > 0) dpi = d; } catch { dpi = 96; }
        int maxBarHeightPx = (int)Math.Round(200.0 * (dpi / 96.0));
        RECT barRect;

        if (TryGetMuelleBarRect(_muelleBarHwnd, hMon, mi.rcMonitor.Top, maxBarHeightPx, out barRect)) return barRect.Bottom;

        _muelleBarHwnd = IntPtr.Zero;
        int now = Environment.TickCount;
        if (unchecked(now - _lastMuelleSearchTick) >= 500 || _lastMuelleSearchTick == 0)
        {
            _lastMuelleSearchTick = now;
            IntPtr foundHwnd = FindMuelleBarWindow(hMon, mi.rcMonitor.Top, maxBarHeightPx);
            if (foundHwnd != IntPtr.Zero && TryGetMuelleBarRect(foundHwnd, hMon, mi.rcMonitor.Top, maxBarHeightPx, out barRect))
            {
                _muelleBarHwnd = foundHwnd;
                return barRect.Bottom;
            }
        }

        return mi.rcMonitor.Top + (int)Math.Round(_defaultOffsetDips * (dpi / 96.0));
    }

    private static bool TryGetMuelleBarRect(IntPtr hWnd, IntPtr targetMonitor, int monitorTop, int maxBarHeightPx, out RECT rect)
    {
        rect = new RECT();
        if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsWindowVisible(hWnd)) return false;
        StringBuilder cls = new StringBuilder(64);
        if (GetClassName(hWnd, cls, cls.Capacity) <= 0 || cls.ToString() != "MuelleMenuBar") return false;
        if (MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST) != targetMonitor) return false;
        if (!GetWindowRect(hWnd, out rect)) return false;
        int height = rect.Bottom - rect.Top;
        if (rect.Right - rect.Left <= 0 || height <= 0 || height > maxBarHeightPx) return false;
        if (rect.Top < monitorTop - 50 || rect.Bottom <= monitorTop) return false;
        return true;
    }

    private static IntPtr FindMuelleBarWindow(IntPtr targetMonitor, int monitorTop, int maxBarHeightPx)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            RECT unused;
            if (TryGetMuelleBarRect(hWnd, targetMonitor, monitorTop, maxBarHeightPx, out unused)) { found = hWnd; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@
    [QNotchOffsetWatcher]::Run($DefaultOffsetDips)
}

function Invoke-SyncAIWatcher {
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($true, 'Local\SyncDesktopUIOnAILaunch_SingleInstance', [ref]$createdNew)
    if (-not $createdNew) { $mutex.Dispose(); return }

    $patterns = @(
        'antigravity', 'claude', 'chatgpt', 'gemini', 'deepseek', 'perplexity', 'poe', 'copilot', 'grok',
        'codex', 'cursor', 'windsurf', 'zed', 'trae', 'pearai', 't3code',
        'ollama', 'lmstudio', 'lm studio', 'jan', 'gpt4all', 'anythingllm', 'msty'
    )

    try {
        while ($true) {
            $hit = $false
            foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
                $n = $p.ProcessName
                if ([string]::IsNullOrWhiteSpace($n)) { continue }
                $lower = $n.ToLowerInvariant()
                $compact = $lower -replace '\s+', ''
                foreach ($pat in $patterns) {
                    if ($lower.Contains($pat) -or $compact.Contains(($pat -replace '\s+', ''))) { $hit = $true; break }
                }
                if ($hit) { break }
            }
            if ($hit) { break }
            Start-Sleep -Seconds 5
        }

        Start-Sleep -Seconds 8
        Invoke-Restart -Silent
    } finally {
        try { $mutex.ReleaseMutex() } catch {}
        $mutex.Dispose()
    }
}

function Show-InteractiveMenu {
    while ($true) {
        Write-Host ''
        Write-Host '============================================' -ForegroundColor Cyan
        Write-Host '       Windows DesktopUI Suite Manager      ' -ForegroundColor Cyan
        Write-Host '============================================' -ForegroundColor Cyan
        Write-Host '  1. First-Time Install & Setup'
        Write-Host '  2. Restart Muelle & QNotch'
        Write-Host '  3. Update Muelle & QNotch Now'
        Write-Host '  4. Configure Cloud Backup'
        Write-Host '  5. Run Backup Now'
        Write-Host '  6. Uninstall & Restore Stock Windows'
        Write-Host '  0. Exit'
        Write-Host ''
        $choice = (Read-Host 'Select an option [0-6]').Trim()
        switch ($choice) {
            '1' { Invoke-Setup }
            '2' { Invoke-Restart }
            '3' { Invoke-Update }
            '4' { Invoke-ConfigureBackup }
            '5' { Invoke-Backup }
            '6' { Invoke-Uninstall }
            '0' { return }
            default { Write-Host 'Invalid choice.' -ForegroundColor Red }
        }
    }
}

switch ($Action) {
    'Setup'           { Invoke-Setup }
    'Restart'         { Invoke-Restart }
    'Update'          { Invoke-Update }
    'ConfigureBackup' { Invoke-ConfigureBackup }
    'Backup'          { Invoke-Backup }
    'Uninstall'       { Invoke-Uninstall }
    'Offset'          { Invoke-OffsetWatcher }
    'SyncAI'          { Invoke-SyncAIWatcher }
    default           { Show-InteractiveMenu }
}
