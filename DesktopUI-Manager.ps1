param(
    [ValidateSet('', 'Setup', 'Restart', 'Update', 'ConfigureBackup', 'Backup', 'Uninstall', 'Offset', 'SyncAI', 'OpenQNotchSettings')]
    [string]$Action = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$script:InstallDir = 'C:\Tools\DesktopUI'
$script:ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) }
$script:ManagerScript = Join-Path $script:InstallDir 'DesktopUI-Manager.ps1'
$script:BackupConfigPath = Join-Path $script:InstallDir 'backup-config.json'
$script:LocalBackupDir = Join-Path $script:InstallDir 'backups'
$script:RepoOwner = 'RayMorningstar'
$script:RepoName = 'Windows-DesktopUI-Suite'
$script:DefaultOffsetDips = 28
$script:EmbeddedConfigsBase64 = '__EMBEDDED_CONFIGS_BASE64__'
$script:QNotchDir = Join-Path $env:LOCALAPPDATA 'Programs\QNotch'
$script:QNotchExe = Join-Path $script:QNotchDir 'QNotch.exe'
$script:SetupExePath = Join-Path $script:InstallDir 'DesktopUI-Setup.exe'
$script:IconPath = Join-Path $script:InstallDir 'assets\desktopui-icon.ico'
$script:LogQueue = $null

function Write-Log([string]$Message, [switch]$Silent) {
    if ($Silent) { return }
    if ($null -ne $script:LogQueue) {
        $script:LogQueue.Enqueue($Message)
    } else {
        Write-Host $Message
    }
}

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

function Invoke-Download([string]$Url, [string]$OutFile) {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', 'DesktopUI-Manager')
    try {
        $wc.DownloadFile($Url, $OutFile)
    } finally {
        $wc.Dispose()
    }
}

function Invoke-ProcessWaitNoWindow([string]$FilePath, [string]$Arguments = '', [int]$TimeoutMs = 120000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.CreateNoWindow = $true
    $psi.UseShellExecute = $false
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $p = [System.Diagnostics.Process]::Start($psi)
    if ($p -and -not $p.WaitForExit($TimeoutMs)) {
        Write-Log "Warning: $FilePath exceeded wait timeout; continuing."
    }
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
                    Write-Log ("Warning: skipped locked file " + $item.FullName)
                }
            }
        }
    }
}

function Get-ExeSemVer([string]$ExePath) {
    if (-not (Test-Path -LiteralPath $ExePath)) { return '' }
    try {
        $vi = (Get-Item -LiteralPath $ExePath).VersionInfo
        if ($vi.FileVersion) {
            return "$($vi.FileMajorPart).$($vi.FileMinorPart).$($vi.FileBuildPart)"
        }
    } catch {}
    return ''
}

function Install-LatestMuelle {
    $muelleExe = Join-Path $env:LOCALAPPDATA 'Programs\Muelle\muelle.exe'
    $localVer = Get-ExeSemVer $muelleExe
    $remoteTag = ''
    $remoteVer = ''
    $downloadUrl = 'https://github.com/crafter-station/Muelle/releases/latest/download/Muelle-Setup.exe'

    Write-Log 'Checking latest Muelle release...'
    try {
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/crafter-station/Muelle/releases/latest' -Headers @{ 'User-Agent' = 'DesktopUI-Manager' } -TimeoutSec 20
        if ($rel.tag_name) {
            $remoteTag = [string]$rel.tag_name
            $remoteVer = ($remoteTag -replace '^[vV]', '').Trim()
        }
        $asset = $rel.assets | Where-Object { $_.name -eq 'Muelle-Setup.exe' } | Select-Object -First 1
        if ($asset -and $asset.browser_download_url) { $downloadUrl = [string]$asset.browser_download_url }
    } catch {
        Write-Log ('Warning: could not query Muelle release API: ' + $_.Exception.Message)
    }

    if ($remoteVer -and $localVer -and ($localVer -eq $remoteVer)) {
        Write-Log "Muelle ($remoteTag) is already up to date — skipping download."
        return $false
    }

    $installer = Join-Path $env:TEMP 'Muelle-Setup.exe'
    Write-Log ("Downloading Muelle" + ($(if ($remoteTag) { " ($remoteTag)" } else { '' })) + '...')
    try {
        Invoke-Download -Url $downloadUrl -OutFile $installer
        $mb = [Math]::Round((Get-Item -LiteralPath $installer).Length / 1MB, 2)
        Write-Log "Downloaded Muelle-Setup.exe ($mb MB). Installing silently..."
        Stop-Process -Name muelle -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        Invoke-ProcessWaitNoWindow -FilePath $installer -Arguments '/S' -TimeoutMs 60000
        Write-Log 'Muelle installed.'
        return $true
    } finally {
        if (Test-Path -LiteralPath $installer) { Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue }
    }
}

function Register-QNotchApp([string]$VersionTag = '') {
    if (-not (Test-Path -LiteralPath $script:QNotchExe)) { return }
    $startMenuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    Ensure-Directory $startMenuDir
    $qLnk = Join-Path $startMenuDir 'QNotch.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($qLnk)
    if (Test-Path -LiteralPath $script:SetupExePath) {
        $sc.TargetPath = $script:SetupExePath
        $sc.Arguments = '-Action OpenQNotchSettings'
    } else {
        $sc.TargetPath = 'conhost.exe'
        $sc.Arguments = "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:ManagerScript`" -Action OpenQNotchSettings"
    }
    $sc.WorkingDirectory = $script:InstallDir
    $sc.WindowStyle = 7
    $sc.IconLocation = "$script:QNotchExe,0"
    $sc.Save()

    $ver = Get-ExeSemVer $script:QNotchExe
    if ([string]::IsNullOrWhiteSpace($ver) -and $VersionTag) { $ver = ($VersionTag -replace '^[vV]', '').Trim() }
    if ([string]::IsNullOrWhiteSpace($ver)) { $ver = '0.16.0' }

    $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\QNotch'
    Ensure-Directory $regPath
    $uninstCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -Command `"Stop-Process -Name QNotch -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath '$script:QNotchDir' -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath '$qLnk' -Force -ErrorAction SilentlyContinue; Remove-Item -Path '$regPath' -Recurse -Force -ErrorAction SilentlyContinue`""
    Set-ItemProperty -Path $regPath -Name 'DisplayName' -Value 'QNotch'
    Set-ItemProperty -Path $regPath -Name 'DisplayVersion' -Value $ver
    Set-ItemProperty -Path $regPath -Name 'Publisher' -Value 'Somafet'
    Set-ItemProperty -Path $regPath -Name 'InstallLocation' -Value $script:QNotchDir
    Set-ItemProperty -Path $regPath -Name 'DisplayIcon' -Value $script:QNotchExe
    Set-ItemProperty -Path $regPath -Name 'UninstallString' -Value $uninstCmd
    Set-ItemProperty -Path $regPath -Name 'NoModify' -Value 1 -Type DWord
    Set-ItemProperty -Path $regPath -Name 'NoRepair' -Value 1 -Type DWord
}

function Get-AppInstallStatus {
    $muelleOk = Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Programs\Muelle\muelle.exe')
    $qnotchOk = Test-Path -LiteralPath $script:QNotchExe
    $dynOk = $false
    try { $dynOk = @(Get-AppxPackage -Name '*DynamicTheme*' -ErrorAction SilentlyContinue).Count -gt 0 } catch {}
    $evOk = (Test-Path -LiteralPath 'C:\Program Files\Everything\Everything.exe') -or
            (Test-Path -LiteralPath 'C:\Program Files (x86)\Everything\Everything.exe') -or
            ($null -ne (Get-Command 'Everything.exe' -ErrorAction SilentlyContinue))
    return [pscustomobject]@{
        Muelle       = $muelleOk
        QNotch       = $qnotchOk
        DynamicTheme = $dynOk
        Everything   = $evOk
    }
}

function Install-LatestOfficialQNotch {
    $verFile = Join-Path $script:QNotchDir 'version.txt'
    $localVer = Get-ExeSemVer $script:QNotchExe

    Write-Log 'Checking latest official QNotch release...'
    $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/Somafet/qnotch/releases/latest' -Headers @{ 'User-Agent' = 'DesktopUI-Manager' } -TimeoutSec 20
    $remoteTag = [string]$rel.tag_name
    $remoteVer = ($remoteTag -replace '^[vV]', '').Trim()
    $asset = $rel.assets | Where-Object { $_.name -eq 'QNotch-self-contained.zip' } | Select-Object -First 1
    if (-not $asset) { throw 'QNotch-self-contained.zip not found on latest Somafet/qnotch release.' }

    if ($remoteVer -and $localVer -and ($localVer -eq $remoteVer)) {
        Write-Log "QNotch ($remoteTag) is already up to date — skipping download."
        Register-QNotchApp $remoteTag
        return $false
    }

    $tmpZip = Join-Path $env:TEMP 'QNotch-self-contained.zip'
    try {
        Write-Log "Downloading official QNotch ($remoteTag)..."
        Invoke-Download -Url $asset.browser_download_url -OutFile $tmpZip
        $mb = [Math]::Round((Get-Item -LiteralPath $tmpZip).Length / 1MB, 2)
        Write-Log "Downloaded QNotch-self-contained.zip ($mb MB). Extracting..."
        Stop-Process -Name QNotch -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        Ensure-Directory $script:QNotchDir
        Invoke-ProcessWaitNoWindow -FilePath 'tar.exe' -Arguments "-xf `"$tmpZip`" -C `"$script:QNotchDir`"" -TimeoutMs 60000
        Set-Content -LiteralPath $verFile -Value ($remoteTag + '-' + $asset.id.ToString()) -Encoding ASCII
        Register-QNotchApp $remoteTag
        Write-Log "QNotch updated to $remoteTag."
        return $true
    } finally {
        if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue }
    }
}

function Ensure-SuiteAssetsAndConfigs {
    param(
        [switch]$ApplyMuelleConfig,
        [switch]$ApplyQNotchConfig
    )

    Ensure-Directory $script:InstallDir
    $localConfigs = Join-Path $script:ScriptDir 'configs'
    $targetConfigs = Join-Path $script:InstallDir 'configs'

    if ($PSCommandPath -and $PSCommandPath -like '*.ps1' -and ($PSCommandPath -ne $script:ManagerScript)) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $script:ManagerScript -Force
    }

    $currentExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($currentExe -like '*DesktopUI-Setup.exe' -and ($currentExe -ne $script:SetupExePath)) {
        Copy-Item -LiteralPath $currentExe -Destination $script:SetupExePath -Force
    }

    if (-not [string]::IsNullOrWhiteSpace($script:EmbeddedConfigsBase64) -and $script:EmbeddedConfigsBase64 -ne '__EMBEDDED_CONFIGS_BASE64__') {
        $embZip = Join-Path $env:TEMP 'DesktopUI-Embedded-Configs.zip'
        try {
            [System.IO.File]::WriteAllBytes($embZip, [System.Convert]::FromBase64String($script:EmbeddedConfigsBase64))
            Ensure-Directory $targetConfigs
            Invoke-ProcessWaitNoWindow -FilePath 'tar.exe' -Arguments "-xf `"$embZip`" -C `"$targetConfigs`"" -TimeoutMs 30000
            Write-Log 'Extracted embedded configs.'
        } finally {
            if (Test-Path -LiteralPath $embZip) { Remove-Item -LiteralPath $embZip -Force -ErrorAction SilentlyContinue }
        }
    } elseif ((Test-Path -LiteralPath $localConfigs) -and ($localConfigs -ne $targetConfigs)) {
        Copy-TreeSafe $localConfigs $targetConfigs
    }

    if (-not (Test-Path -LiteralPath $script:ManagerScript)) {
        Write-Log "Downloading DesktopUI-Manager.ps1 from $script:RepoOwner/$script:RepoName..."
        Invoke-Download -Url "https://raw.githubusercontent.com/$script:RepoOwner/$script:RepoName/main/DesktopUI-Manager.ps1" -OutFile $script:ManagerScript
    }

    if (-not (Test-Path -LiteralPath $targetConfigs)) {
        Write-Log "Downloading configs from $script:RepoOwner/$script:RepoName..."
        $archiveZip = Join-Path $env:TEMP 'DesktopUI-Suite-main.zip'
        $extractDir = Join-Path $env:TEMP 'DesktopUI-Suite-extract'
        try {
            Invoke-Download -Url "https://github.com/$script:RepoOwner/$script:RepoName/archive/refs/heads/main.zip" -OutFile $archiveZip
            if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
            Ensure-Directory $extractDir
            Invoke-ProcessWaitNoWindow -FilePath 'tar.exe' -Arguments "-xf `"$archiveZip`" -C `"$extractDir`"" -TimeoutMs 60000
            $root = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
            if ($root) {
                $dlConfigs = Join-Path $root.FullName 'configs'
                if (Test-Path -LiteralPath $dlConfigs) { Copy-TreeSafe $dlConfigs $targetConfigs }
            }
        } finally {
            if (Test-Path -LiteralPath $archiveZip) { Remove-Item -LiteralPath $archiveZip -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    if ($ApplyMuelleConfig) {
        $mSrc = Join-Path $targetConfigs 'Muelle'
        if (Test-Path -LiteralPath $mSrc) { Copy-TreeSafe $mSrc (Join-Path $env:APPDATA 'Muelle') }
        Write-Log 'Applied default Muelle config.'
    }

    if ($ApplyQNotchConfig) {
        $qSrc = Join-Path $targetConfigs 'QNotch'
        if (Test-Path -LiteralPath $qSrc) { Copy-TreeSafe $qSrc (Join-Path $env:APPDATA 'QNotch') }
        Write-Log 'Applied default QNotch config.'
    }
}

function Register-DesktopTasks {
    $userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

    $startupDir = [Environment]::GetFolderPath('Startup')
    $lnkPath = Join-Path $startupDir 'QNotch-Offset.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($lnkPath)
    $sc.TargetPath = 'conhost.exe'
    $sc.Arguments = "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:ManagerScript`" -Action Offset"
    $sc.WorkingDirectory = $script:InstallDir
    $sc.WindowStyle = 7
    $sc.Save()

    Unregister-ScheduledTask -TaskName 'SyncMuelleOnAntigravity' -Confirm:$false -ErrorAction SilentlyContinue
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:ManagerScript`" -Action SyncAI"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName 'SyncDesktopUIOnAILaunch' -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description 'Waits for any desktop AI client launch at logon and restarts Muelle + QNotch.' -Force | Out-Null

    $startAction = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:ManagerScript`" -Action Restart"
    $startTrigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $startSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'StartDesktopUIOnLogon' -Action $startAction -Trigger $startTrigger -Settings $startSettings -Principal $principal `
        -Description 'Silently launches Muelle, QNotch, and the 28px Offset watcher at user logon.' -Force | Out-Null

    $startMenuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    Ensure-Directory $startMenuDir
    $suiteLnk = Join-Path $startMenuDir 'DesktopUI Suite.lnk'
    $scSuite = $shell.CreateShortcut($suiteLnk)
    if (Test-Path -LiteralPath $script:SetupExePath) {
        $scSuite.TargetPath = $script:SetupExePath
        $scSuite.IconLocation = "$script:SetupExePath,0"
    } else {
        $scSuite.TargetPath = 'powershell.exe'
        $scSuite.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script:ManagerScript`""
        if (Test-Path -LiteralPath $script:IconPath) { $scSuite.IconLocation = "$script:IconPath,0" }
    }
    $scSuite.WorkingDirectory = $script:InstallDir
    $scSuite.Save()

    Write-Log 'Registered silent logon tasks & Start Menu shortcuts.'
}

function Set-BackupTask([bool]$Enable) {
    Unregister-ScheduledTask -TaskName 'BackupDesktopUIToGoogleDrive' -Confirm:$false -ErrorAction SilentlyContinue
    if (-not $Enable) {
        Unregister-ScheduledTask -TaskName 'BackupDesktopUIToCloud' -Confirm:$false -ErrorAction SilentlyContinue
        return
    }
    $userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:ManagerScript`" -Action Backup"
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

function Save-BackupChoice([bool]$Enabled, [string]$Mode, [string[]]$Targets) {
    Ensure-Directory $script:InstallDir
    $cfg = [ordered]@{ Enabled = $Enabled; Mode = $Mode; Targets = @($Targets | Select-Object -Unique) }
    $cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:BackupConfigPath -Encoding UTF8
    Set-BackupTask -Enable $Enabled
    if ($Enabled) {
        Write-Log ("Backups ENABLED ($Mode): " + ($cfg.Targets -join '; '))
    } else {
        Write-Log 'Backups DISABLED and scheduled task removed.'
    }
}

function Invoke-ConfigureBackupCli {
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
    Write-Host ("  [$localOpt] Local folder only ($script:LocalBackupDir)")
    Write-Host ("  [$disableOpt] Disable backups")
    Write-Host ''
    $raw = Read-Host 'Select option(s) (comma-separated, e.g. 1,2)'

    $selected = New-Object System.Collections.Generic.List[string]
    $mode = 'disabled'
    $enabled = $false
    $tokens = $raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ }

    if ($tokens -contains $disableOpt -or $tokens.Count -eq 0) {
        $enabled = $false; $mode = 'disabled'
    } elseif ($tokens -contains $allOpt) {
        $enabled = $true; $mode = 'all'
        foreach ($d in $drives) { $selected.Add((Join-Path $d.Path 'DesktopUI-Backups')) }
        if ($selected.Count -eq 0) { $mode = 'local'; $selected.Add($script:LocalBackupDir) }
    } elseif ($tokens -contains $localOpt -and $tokens.Count -eq 1) {
        $enabled = $true; $mode = 'local'; $selected.Add($script:LocalBackupDir)
    } else {
        foreach ($n in $tokens) {
            if ($n -ge 1 -and $n -le $drives.Count) { $selected.Add((Join-Path $drives[$n - 1].Path 'DesktopUI-Backups')) }
            elseif ($n -eq $localOpt) { $selected.Add($script:LocalBackupDir) }
        }
        if ($selected.Count -gt 0) { $enabled = $true; $mode = 'selected' }
    }

    Save-BackupChoice -Enabled $enabled -Mode $mode -Targets $selected.ToArray()
}

function Invoke-Backup {
    if (-not (Test-Path -LiteralPath $script:BackupConfigPath)) {
        Write-Log 'backup-config.json not found. Run Configure Cloud Backup first.'
        return
    }
    $cfg = Get-Content -LiteralPath $script:BackupConfigPath -Raw | ConvertFrom-Json
    if (-not $cfg.Enabled -or -not $cfg.Targets -or $cfg.Targets.Count -eq 0) {
        Write-Log 'Backups are disabled in backup-config.json.'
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
        Get-ChildItem -LiteralPath $script:InstallDir -Force | Where-Object {
            $_.Name -notin @('QNotch', 'backups', '.git', 'qnotch-fork', 'backup-config.json', 'installed-versions.json', '.tokenade')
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
            Write-Log "Created backup: $destZip"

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

    $mExe = Join-Path $env:LOCALAPPDATA 'Programs\Muelle\muelle.exe'
    if (Test-Path -LiteralPath $script:QNotchExe) { Start-ProcessNoWindow -FilePath $script:QNotchExe -WorkingDirectory $script:QNotchDir }
    if (Test-Path -LiteralPath $mExe) { Start-ProcessNoWindow -FilePath $mExe -WorkingDirectory (Split-Path $mExe -Parent) }
    if (Test-Path -LiteralPath $script:ManagerScript) {
        Start-ProcessNoWindow -FilePath 'powershell.exe' -Arguments "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script:ManagerScript`" -Action Offset" -WorkingDirectory $script:InstallDir
    }
    Write-Log 'Muelle, QNotch, and Offset watcher restarted.' -Silent:$Silent
}

function Invoke-Setup {
    param(
        [switch]$SkipBackupConfig,
        [switch]$OverwriteExistingMuelle,
        [switch]$OverwriteExistingQNotch
    )

    $status = Get-AppInstallStatus
    $applyMuelle = (-not $status.Muelle) -or $OverwriteExistingMuelle
    $applyQNotch = (-not $status.QNotch) -or $OverwriteExistingQNotch
    Ensure-SuiteAssetsAndConfigs -ApplyMuelleConfig:$applyMuelle -ApplyQNotchConfig:$applyQNotch

    if (-not $status.Muelle) {
        [void](Install-LatestMuelle)
    } else {
        $msg = if ($OverwriteExistingMuelle) { 'Muelle is already installed — applied recommended settings.' } else { 'Muelle is already installed — preserving existing settings.' }
        Write-Log $msg
    }

    if (-not $status.QNotch) {
        [void](Install-LatestOfficialQNotch)
    } else {
        Register-QNotchApp
        $msg = if ($OverwriteExistingQNotch) { 'QNotch is already installed — applied recommended settings.' } else { 'QNotch is already installed — preserving existing settings.' }
        Write-Log $msg
    }

    if (-not $status.DynamicTheme) {
        Write-Log 'Installing Dynamic Theme via winget...'
        Invoke-ProcessWaitNoWindow -FilePath 'winget.exe' -Arguments 'install --id 9NBLGGH1ZBKW -e --accept-package-agreements --accept-source-agreements' -TimeoutMs 180000
    } else {
        Write-Log 'Dynamic Theme is already installed — skipping.'
    }

    if (-not $status.Everything) {
        Write-Log 'Installing Voidtools Everything via winget...'
        Invoke-ProcessWaitNoWindow -FilePath 'winget.exe' -Arguments 'install --id voidtools.Everything -e --accept-package-agreements --accept-source-agreements' -TimeoutMs 180000
    } else {
        Write-Log 'Voidtools Everything is already installed — skipping.'
    }

    Register-DesktopTasks
    Invoke-Restart
    if (-not $SkipBackupConfig) {
        Invoke-ConfigureBackupCli
    }
    Write-Log 'First-time setup complete!'
}

function Invoke-Update {
    $mUpdated = Install-LatestMuelle
    $qUpdated = Install-LatestOfficialQNotch
    if ($mUpdated -or $qUpdated) {
        Invoke-Restart
    } else {
        Write-Log 'Both Muelle and QNotch are already up to date — no restart needed.'
    }
}

function Invoke-Uninstall {
    Write-Log 'Stopping DesktopUI processes and removing scheduled tasks...'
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
        Invoke-ProcessWaitNoWindow -FilePath $muelleUninst -Arguments '/S' -TimeoutMs 60000
    }
    if (Test-Path -LiteralPath $script:QNotchDir) { Remove-Item -LiteralPath $script:QNotchDir -Recurse -Force -ErrorAction SilentlyContinue }
    $startMenuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    Remove-Item -LiteralPath (Join-Path $startMenuDir 'QNotch.lnk') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $startMenuDir 'DesktopUI Suite.lnk') -Force -ErrorAction SilentlyContinue
    Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\QNotch' -Recurse -Force -ErrorAction SilentlyContinue

    Invoke-ProcessWaitNoWindow -FilePath 'winget.exe' -Arguments 'uninstall --id 9NBLGGH1ZBKW -e --accept-source-agreements' -TimeoutMs 120000
    Invoke-ProcessWaitNoWindow -FilePath 'winget.exe' -Arguments 'uninstall --id voidtools.Everything -e --accept-source-agreements' -TimeoutMs 120000

    Write-Log 'Restoring Windows Explorer taskbar...'
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    Start-Process -FilePath 'explorer.exe'
    Write-Log 'Uninstall complete and stock Windows restored.'
}

function Invoke-OpenQNotchSettings {
    if (-not (Get-Process -Name 'QNotch' -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath $script:QNotchExe) {
            Start-ProcessNoWindow -FilePath $script:QNotchExe -WorkingDirectory $script:QNotchDir
            Start-Sleep -Seconds 2
        }
    }

    Add-Type -AssemblyName System.Windows.Forms, UIAutomationClient, UIAutomationTypes
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class QNotchFocusHelper {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    public static IntPtr FindQNotchWindow() {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam) {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder sb = new StringBuilder(64);
            if (GetWindowText(hWnd, sb, sb.Capacity) > 0) {
                string t = sb.ToString();
                if (t == "QNotch" || t == "QNotch pill") { found = hWnd; return false; }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@

    $hwnd = [QNotchFocusHelper]::FindQNotchWindow()
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][QNotchFocusHelper]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 100
    }

    [System.Windows.Forms.SendKeys]::SendWait('^+q')
    Start-Sleep -Milliseconds 300

    $invoked = $false
    try {
        $root = if ($hwnd -ne [IntPtr]::Zero) {
            [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
        } else {
            [System.Windows.Automation.AutomationElement]::RootElement
        }
        if ($root) {
            $btnCond = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
                [System.Windows.Automation.ControlType]::Button
            )
            $buttons = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btnCond)
            foreach ($btn in $buttons) {
                $name = [string]$btn.Current.Name
                $aid = [string]$btn.Current.AutomationId
                if ($name -match 'Settings' -or $aid -match 'Settings') {
                    $pat = $null
                    if ($btn.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pat)) {
                        $pat.Invoke()
                        $invoked = $true
                        break
                    }
                }
            }
        }
    } catch {}

    if (-not $invoked) {
        [System.Windows.Forms.SendKeys]::SendWait('^{,}')
    }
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
    [QNotchOffsetWatcher]::Run($script:DefaultOffsetDips)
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

function Show-ConfigureBackupDialog([System.Windows.Window]$Owner) {
    $drives = Get-DetectedCloudDrives
    [xml]$dlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Configure Cloud Backup" Width="460" SizeToContent="Height"
        WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="#18181B" Foreground="#F4F4F5" FontFamily="Segoe UI">
    <Border Padding="20">
        <StackPanel>
            <TextBlock Text="Select Cloud Backup Destinations" FontSize="15" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <TextBlock Text="Retains the 5 newest timestamped .zip snapshots per target." FontSize="12" Foreground="#A1A1AA" Margin="0,0,0,14"/>
            <StackPanel x:Name="OptionsPanel" Margin="0,0,0,16"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="CancelBtn" Content="Cancel" Width="90" Height="32" Margin="0,0,8,0"
                        Background="#27272A" Foreground="#F4F4F5" BorderBrush="#3F3F46"/>
                <Button x:Name="SaveBtn" Content="Save" Width="90" Height="32"
                        Background="#3B82F6" Foreground="#FFFFFF" BorderThickness="0" FontWeight="SemiBold"/>
            </StackPanel>
        </StackPanel>
    </Border>
</Window>
"@
    $dlg = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dlgXaml))
    $dlg.Owner = $Owner
    $panel = $dlg.FindName('OptionsPanel')

    $driveChecks = New-Object System.Collections.Generic.List[object]
    foreach ($d in $drives) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = "$($d.Label)  ($($d.Path))"
        $cb.Tag = Join-Path $d.Path 'DesktopUI-Backups'
        $cb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F4F4F5')
        $cb.Margin = '0,4,0,4'
        $cb.IsChecked = $true
        [void]$panel.Children.Add($cb)
        $driveChecks.Add($cb)
    }

    $localCb = New-Object System.Windows.Controls.CheckBox
    $localCb.Content = "Local folder ($script:LocalBackupDir)"
    $localCb.Tag = $script:LocalBackupDir
    $localCb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F4F4F5')
    $localCb.Margin = '0,8,0,4'
    $localCb.IsChecked = ($drives.Count -eq 0)
    [void]$panel.Children.Add($localCb)

    $disableCb = New-Object System.Windows.Controls.CheckBox
    $disableCb.Content = 'Disable backups'
    $disableCb.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#F87171')
    $disableCb.Margin = '0,8,0,4'
    [void]$panel.Children.Add($disableCb)

    $disableCb.Add_Checked({
        foreach ($c in $driveChecks) { $c.IsChecked = $false; $c.IsEnabled = $false }
        $localCb.IsChecked = $false; $localCb.IsEnabled = $false
    })
    $disableCb.Add_Unchecked({
        foreach ($c in $driveChecks) { $c.IsEnabled = $true }
        $localCb.IsEnabled = $true
    })

    $dlg.FindName('CancelBtn').Add_Click({ $dlg.DialogResult = $false; $dlg.Close() })
    $dlg.FindName('SaveBtn').Add_Click({
        try {
            if ($disableCb.IsChecked) {
                Save-BackupChoice -Enabled $false -Mode 'disabled' -Targets @()
            } else {
                $targets = New-Object System.Collections.Generic.List[string]
                foreach ($c in $driveChecks) { if ($c.IsChecked) { $targets.Add([string]$c.Tag) } }
                if ($localCb.IsChecked) { $targets.Add([string]$localCb.Tag) }
                if ($targets.Count -eq 0) {
                    Save-BackupChoice -Enabled $false -Mode 'disabled' -Targets @()
                } else {
                    $mode = if ($targets.Count -eq 1 -and $targets[0] -eq $script:LocalBackupDir) { 'local' } else { 'selected' }
                    Save-BackupChoice -Enabled $true -Mode $mode -Targets $targets.ToArray()
                }
            }
            $dlg.DialogResult = $true
            $dlg.Close()
        } catch {
            Write-Log ('ERROR: ' + $_.Exception.Message)
        }
    })

    [void]$dlg.ShowDialog()
}

function Show-WpfGui {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    $script:LogQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'

    [xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DesktopUI Suite" Width="560" SizeToContent="Height"
        WindowStartupLocation="CenterScreen" WindowStyle="None" AllowsTransparency="False"
        Background="Transparent" ResizeMode="NoResize"
        Foreground="#F8FAFC" FontFamily="Segoe UI Variable, Segoe UI">
    <WindowChrome.WindowChrome>
        <WindowChrome CaptionHeight="42" GlassFrameThickness="-1" CornerRadius="12" ResizeBorderThickness="0"/>
    </WindowChrome.WindowChrome>
    <Window.Resources>
        <Style x:Key="TrafficBtn" TargetType="Button">
            <Setter Property="Width" Value="16"/>
            <Setter Property="Height" Value="16"/>
            <Setter Property="Margin" Value="4,0"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Dot" Background="{TemplateBinding Background}" CornerRadius="8"
                                BorderBrush="#22FFFFFF" BorderThickness="0.8" RenderTransformOrigin="0.5,0.5">
                            <Border.RenderTransform>
                                <ScaleTransform ScaleX="1" ScaleY="1"/>
                            </Border.RenderTransform>
                            <ContentPresenter x:Name="IconHost" Width="9" Height="9" HorizontalAlignment="Center"
                                              VerticalAlignment="Center" Opacity="0"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="IconHost" Property="Opacity" Value="1"/>
                                <Setter TargetName="Dot" Property="BorderBrush" Value="#66FFFFFF"/>
                                <Setter TargetName="Dot" Property="RenderTransform">
                                    <Setter.Value>
                                        <ScaleTransform ScaleX="1.15" ScaleY="1.15"/>
                                    </Setter.Value>
                                </Setter>
                                <Setter TargetName="Dot" Property="Effect">
                                    <Setter.Value>
                                        <DropShadowEffect Color="#FFFFFF" ShadowDepth="0" BlurRadius="8" Opacity="0.35"/>
                                    </Setter.Value>
                                </Setter>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="CardBtn" TargetType="Button">
            <Setter Property="Height" Value="54"/>
            <Setter Property="Margin" Value="0,0,0,8"/>
            <Setter Property="Padding" Value="14,0"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Background" Value="#1A1D24"/>
            <Setter Property="Foreground" Value="#F8FAFC"/>
            <Setter Property="BorderBrush" Value="#2B303C"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#232833"/><Setter TargetName="Bd" Property="BorderBrush" Value="#3E4656"/></Trigger>
                            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2B313E"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.48"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryCardBtn" TargetType="Button" BasedOn="{StaticResource CardBtn}">
            <Setter Property="Background" Value="#1A2642"/>
            <Setter Property="BorderBrush" Value="#3B82F6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#213154"/><Setter TargetName="Bd" Property="BorderBrush" Value="#60A5FA"/></Trigger>
                            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#283C66"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.48"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DangerCardBtn" TargetType="Button" BasedOn="{StaticResource CardBtn}">
            <Setter Property="Background" Value="#1E171B"/>
            <Setter Property="BorderBrush" Value="#4C242B"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2B1E24"/><Setter TargetName="Bd" Property="BorderBrush" Value="#7F1D1D"/></Trigger>
                            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#36242B"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.48"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ModernProgress" TargetType="ProgressBar">
            <Setter Property="Height" Value="8"/>
            <Setter Property="Minimum" Value="0"/>
            <Setter Property="Maximum" Value="100"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ProgressBar">
                        <Border x:Name="PART_Track" Background="#262B36" CornerRadius="4">
                            <Border x:Name="PART_Indicator" HorizontalAlignment="Left" Background="#3B82F6" CornerRadius="4"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Border Background="#CC111318">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>

            <!-- Frosted Glass (Acrylic) Title Bar -->
            <Border x:Name="TitleBar" Grid.Row="0" Background="#CC161B26"
                    BorderBrush="#1FFFFFFF" BorderThickness="0,0,0,1" Padding="18,11">
                <DockPanel LastChildFill="False">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <Image x:Name="TitleIcon" Width="18" Height="18" Margin="0,0,9,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                        <TextBlock Text="DesktopUI Suite" FontSize="13.5" FontWeight="SemiBold" Foreground="#F8FAFC" VerticalAlignment="Center"/>
                    </StackPanel>
                    <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
                        <Button x:Name="BtnMin" Style="{StaticResource TrafficBtn}" Background="#F59E0B" ToolTip="Minimize"
                                WindowChrome.IsHitTestVisibleInChrome="True">
                            <Path Data="M 1.5,4.5 L 7.5,4.5" Stroke="#141820" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        </Button>
                        <Button x:Name="BtnClose" Style="{StaticResource TrafficBtn}" Background="#EF4444" Margin="4,0,0,0" ToolTip="Close"
                                WindowChrome.IsHitTestVisibleInChrome="True">
                            <Path Data="M 1.8,1.8 L 7.2,7.2 M 7.2,1.8 L 1.8,7.2" Stroke="#141820" StrokeThickness="1.7" StrokeStartLineCap="Round"/>
                        </Button>
                    </StackPanel>
                </DockPanel>
            </Border>

            <Grid Grid.Row="1" Margin="22,16,22,20">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <StackPanel Grid.Row="0" Margin="0,0,0,12">
                    <TextBlock Text="macOS-style dock, Dynamic Island &amp; smart desktop tools" FontSize="12.5" Foreground="#94A3B8" Margin="0,0,0,10"/>
            <Border Background="#1A1D24" BorderBrush="#2B303C" BorderThickness="1" CornerRadius="8" Padding="10,7">
                <UniformGrid Columns="4">
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock Text="Muelle" FontSize="11" FontWeight="SemiBold" Foreground="#CBD5E1" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="BadgeMuelle" Text="Checking..." FontSize="10.5" Foreground="#64748B" HorizontalAlignment="Center" Margin="0,2,0,0"/>
                    </StackPanel>
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock Text="QNotch" FontSize="11" FontWeight="SemiBold" Foreground="#CBD5E1" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="BadgeQNotch" Text="Checking..." FontSize="10.5" Foreground="#64748B" HorizontalAlignment="Center" Margin="0,2,0,0"/>
                    </StackPanel>
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock Text="Dynamic Theme" FontSize="11" FontWeight="SemiBold" Foreground="#CBD5E1" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="BadgeDynamicTheme" Text="Checking..." FontSize="10.5" Foreground="#64748B" HorizontalAlignment="Center" Margin="0,2,0,0"/>
                    </StackPanel>
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock Text="Everything" FontSize="11" FontWeight="SemiBold" Foreground="#CBD5E1" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="BadgeEverything" Text="Checking..." FontSize="10.5" Foreground="#64748B" HorizontalAlignment="Center" Margin="0,2,0,0"/>
                    </StackPanel>
                </UniformGrid>
            </Border>
        </StackPanel>

        <StackPanel Grid.Row="1">
            <Button x:Name="BtnSetup" Style="{StaticResource PrimaryCardBtn}">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#60A5FA" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="First-Time Install &amp; Setup" FontSize="13.5" FontWeight="SemiBold" Foreground="#F8FAFC"/>
                        <TextBlock Text="Install Muelle, QNotch, Dynamic Theme &amp; Everything with presets" FontSize="11.5" Foreground="#94A3B8"/>
                    </StackPanel>
                </Grid>
            </Button>

            <Button x:Name="BtnRestart" Style="{StaticResource CardBtn}">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#38BDF8" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="Restart Muelle &amp; QNotch" FontSize="13.5" FontWeight="SemiBold" Foreground="#F8FAFC"/>
                        <TextBlock Text="Reload menu bar, dock, notch &amp; 28px flush alignment" FontSize="11.5" Foreground="#94A3B8"/>
                    </StackPanel>
                </Grid>
            </Button>

            <Button x:Name="BtnUpdate" Style="{StaticResource CardBtn}">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#34D399" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="Update Muelle &amp; QNotch Now" FontSize="13.5" FontWeight="SemiBold" Foreground="#F8FAFC"/>
                        <TextBlock Text="Check GitHub Releases and install only newer versions" FontSize="11.5" Foreground="#94A3B8"/>
                    </StackPanel>
                </Grid>
            </Button>

            <Button x:Name="BtnConfigBackup" Style="{StaticResource CardBtn}">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE753;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#A78BFA" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="Configure Cloud Backup" FontSize="13.5" FontWeight="SemiBold" Foreground="#F8FAFC"/>
                        <TextBlock Text="Choose Google Drive, OneDrive, Dropbox, Proton or local" FontSize="11.5" Foreground="#94A3B8"/>
                    </StackPanel>
                </Grid>
            </Button>

            <Button x:Name="BtnBackup" Style="{StaticResource CardBtn}">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE74E;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#FBBF24" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="Run Backup Now" FontSize="13.5" FontWeight="SemiBold" Foreground="#F8FAFC"/>
                        <TextBlock Text="Save a timestamped .zip snapshot of your configs &amp; scripts" FontSize="11.5" Foreground="#94A3B8"/>
                    </StackPanel>
                </Grid>
            </Button>

            <Button x:Name="BtnUninstall" Style="{StaticResource DangerCardBtn}" Margin="0,0,0,14">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" FontSize="16" Foreground="#F87171" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="Uninstall &amp; Restore Stock Windows" FontSize="13.5" FontWeight="SemiBold" Foreground="#FCA5A5"/>
                        <TextBlock Text="Remove suite apps, tasks and restore native taskbar" FontSize="11.5" Foreground="#94A3B8"/>
                    </StackPanel>
                </Grid>
            </Button>
        </StackPanel>

        <!-- CCleaner-style Progress Section -->
        <Border Grid.Row="2" Background="#1A1D24" BorderBrush="#2B303C" BorderThickness="1" CornerRadius="10" Padding="14">
            <StackPanel>
                <DockPanel Margin="0,0,0,8">
                    <TextBlock x:Name="StatusHeadline" Text="Ready" FontSize="13" FontWeight="SemiBold" Foreground="#F1F5F9"
                               TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                    <TextBlock x:Name="PercentText" Text="" FontSize="12" Foreground="#94A3B8" DockPanel.Dock="Right"
                               HorizontalAlignment="Right" VerticalAlignment="Center"/>
                </DockPanel>
                <ProgressBar x:Name="MainProgress" Style="{StaticResource ModernProgress}" Value="0"/>

                <Button x:Name="DetailsToggleBtn" Background="Transparent" BorderThickness="0" Padding="0" Margin="0,10,0,0"
                        HorizontalAlignment="Left" Cursor="Hand" Foreground="#94A3B8" FontSize="11.5" Content="Show details &#x25BE;"/>

                <Border x:Name="DetailsBorder" Visibility="Collapsed" Background="#111318" BorderBrush="#262B36" BorderThickness="1"
                        CornerRadius="8" Padding="8" Margin="0,8,0,0" Height="130">
                    <TextBox x:Name="LogBox" IsReadOnly="True" Background="Transparent" Foreground="#CBD5E1" BorderThickness="0"
                             FontFamily="Consolas" FontSize="11" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" AcceptsReturn="True"/>
                </Border>
            </StackPanel>
        </Border>
            </Grid>
        </Grid>
    </Border>
</Window>
"@

    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $win.Add_SourceInitialized({
        try {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DwmAcrylicHelper {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
'@
            $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
            if ($hwnd -ne [IntPtr]::Zero) {
                $dark = 1
                [void][DwmAcrylicHelper]::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
                $round = 2
                [void][DwmAcrylicHelper]::DwmSetWindowAttribute($hwnd, 33, [ref]$round, 4)
                $acrylic = 3
                [void][DwmAcrylicHelper]::DwmSetWindowAttribute($hwnd, 38, [ref]$acrylic, 4)
            }
        } catch {}
    })
    try {
        $currentExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if (Test-Path -LiteralPath $script:IconPath) {
            $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($script:IconPath))
        } elseif ($currentExe -like '*DesktopUI-Setup.exe') {
            Add-Type -AssemblyName System.Drawing
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($currentExe)
            if ($ico) {
                $win.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
                    $ico.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            }
        }
        $titleIcon = $win.FindName('TitleIcon')
        if ($titleIcon -and $win.Icon) { $titleIcon.Source = $win.Icon }
    } catch {}

    $win.FindName('TitleBar').Add_MouseLeftButtonDown({
        if ($_.ChangedButton -eq [System.Windows.Input.MouseButton]::Left) {
            try { $win.DragMove() } catch {}
        }
    })
    $win.FindName('BtnMin').Add_Click({ $win.WindowState = [System.Windows.WindowState]::Minimized })
    $win.FindName('BtnClose').Add_Click({ $win.Close() })

    $logBox = $win.FindName('LogBox')
    $statusHeadline = $win.FindName('StatusHeadline')
    $percentText = $win.FindName('PercentText')
    $progressBar = $win.FindName('MainProgress')
    $detailsBtn = $win.FindName('DetailsToggleBtn')
    $detailsBorder = $win.FindName('DetailsBorder')
    $badgeMuelle = $win.FindName('BadgeMuelle')
    $badgeQNotch = $win.FindName('BadgeQNotch')
    $badgeDynamic = $win.FindName('BadgeDynamicTheme')
    $badgeEverything = $win.FindName('BadgeEverything')
    $buttons = @(
        $win.FindName('BtnSetup'),
        $win.FindName('BtnRestart'),
        $win.FindName('BtnUpdate'),
        $win.FindName('BtnConfigBackup'),
        $win.FindName('BtnBackup'),
        $win.FindName('BtnUninstall')
    )

    function Update-StatusBadges {
        $st = Get-AppInstallStatus
        $green = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#4ADE80')
        $muted = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#64748B')
        $pairs = @(
            @($badgeMuelle, $st.Muelle),
            @($badgeQNotch, $st.QNotch),
            @($badgeDynamic, $st.DynamicTheme),
            @($badgeEverything, $st.Everything)
        )
        foreach ($pair in $pairs) {
            if ($pair[1]) {
                $pair[0].Text = [char]0x2713 + ' Installed'
                $pair[0].Foreground = $green
            } else {
                $pair[0].Text = [char]0x2022 + ' Not Installed'
                $pair[0].Foreground = $muted
            }
        }
    }

    $detailsBtn.Add_Click({
        if ($detailsBorder.Visibility -eq [System.Windows.Visibility]::Collapsed) {
            $detailsBorder.Visibility = [System.Windows.Visibility]::Visible
            $detailsBtn.Content = ('Hide details ' + [char]0x25B4)
        } else {
            $detailsBorder.Visibility = [System.Windows.Visibility]::Collapsed
            $detailsBtn.Content = ('Show details ' + [char]0x25BE)
        }
    })

    $script:ActivePs = $null
    $script:ActiveAsync = $null
    $script:ActiveRunspace = $null
    $script:CurrentCommand = ''
    $script:CurrentProgress = 0

    function Set-UiBusy([bool]$Busy, [string]$Headline, [int]$Progress = -1) {
        foreach ($b in $buttons) { $b.IsEnabled = -not $Busy }
        if (-not [string]::IsNullOrWhiteSpace($Headline)) { $statusHeadline.Text = $Headline }
        if ($Progress -ge 0) {
            $script:CurrentProgress = [Math]::Min(100, $Progress)
            $progressBar.Value = $script:CurrentProgress
            $percentText.Text = if ($script:CurrentProgress -gt 0) { "$($script:CurrentProgress)%" } else { '' }
        }
    }

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(100)
    $timer.Add_Tick({
        $msg = ''
        while ($script:LogQueue.TryDequeue([ref]$msg)) {
            if ($logBox.Text.Length -gt 0) { $logBox.AppendText("`r`n") }
            $logBox.AppendText($msg)
            $logBox.ScrollToEnd()
            if (-not $msg.StartsWith('---')) {
                $statusHeadline.Text = $msg
                if ($null -ne $script:ActiveAsync -and $script:CurrentProgress -lt 90) {
                    $next = [Math]::Min(90, $script:CurrentProgress + 12)
                    Set-UiBusy $true $msg $next
                }
            }
        }
        if ($null -ne $script:ActiveAsync -and $script:ActiveAsync.IsCompleted) {
            $finishedCmd = $script:CurrentCommand
            $hadErr = $false
            try {
                [void]$script:ActivePs.EndInvoke($script:ActiveAsync)
                if ($script:ActivePs.Streams.Error.Count -gt 0) {
                    $hadErr = $true
                    foreach ($err in $script:ActivePs.Streams.Error) {
                        $script:LogQueue.Enqueue('ERROR: ' + $err.ToString())
                    }
                    Set-UiBusy $false 'Completed with errors.' 100
                } else {
                    $doneText = if ($statusHeadline.Text -and $statusHeadline.Text -ne 'Ready') { $statusHeadline.Text } else { 'Done!' }
                    Set-UiBusy $false $doneText 100
                }
            } catch {
                $hadErr = $true
                $script:LogQueue.Enqueue('ERROR: ' + $_.Exception.Message)
                Set-UiBusy $false ('Error: ' + $_.Exception.Message) 100
            } finally {
                $script:ActivePs.Dispose()
                $script:ActiveRunspace.Dispose()
                $script:ActivePs = $null
                $script:ActiveAsync = $null
                $script:ActiveRunspace = $null
                $script:CurrentCommand = ''
            }

            if ($finishedCmd -in @('Invoke-Setup', 'Invoke-Update', 'Invoke-Uninstall')) {
                Update-StatusBadges
            }
            if (-not $hadErr -and $finishedCmd -eq 'Invoke-Setup') {
                try { Show-ConfigureBackupDialog $win } catch { Write-Log ('ERROR: ' + $_.Exception.Message) }
                try {
                    $exeNow = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
                    $exeParent = (Split-Path -Path $exeNow -Parent).TrimEnd('\')
                    if ($exeNow -like '*DesktopUI-Setup.exe' -and $exeParent -ne $script:InstallDir.TrimEnd('\')) {
                        $parentName = Split-Path -Path $exeParent -Leaf
                        $delRes = [System.Windows.MessageBox]::Show(
                            $win,
                            "Setup complete! Would you like to remove the temporary installer from your $parentName folder?",
                            'Clean Up Temporary Installer',
                            [System.Windows.MessageBoxButton]::YesNo,
                            [System.Windows.MessageBoxImage]::Question
                        )
                        if ($delRes -eq [System.Windows.MessageBoxResult]::Yes) {
                            Ensure-Directory $script:InstallDir
                            if (-not (Test-Path -LiteralPath $script:SetupExePath)) {
                                Copy-Item -LiteralPath $exeNow -Destination $script:SetupExePath -Force
                            }
                            if (Test-Path -LiteralPath $script:SetupExePath) {
                                Start-ProcessNoWindow -FilePath 'cmd.exe' -Arguments "/c ping 127.0.0.1 -n 3 > nul & del /f /q `"$exeNow`""
                                $win.Close()
                            }
                        }
                    }
                } catch {}
            }
        }
    })
    $timer.Start()

    function Start-BackgroundAction([string]$Label, [string]$CommandName, [hashtable]$Params = @{}) {
        if ($null -ne $script:ActiveAsync) { return }
        $script:CurrentCommand = $CommandName
        Set-UiBusy $true "$Label..." 10
        $script:LogQueue.Enqueue("--- $Label ---")

        $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        $exportFuncs = @(
            'Write-Log', 'Ensure-Directory', 'Start-ProcessNoWindow', 'Invoke-Download', 'Invoke-ProcessWaitNoWindow', 'Copy-TreeSafe',
            'Get-ExeSemVer', 'Register-QNotchApp', 'Get-AppInstallStatus', 'Install-LatestMuelle',
            'Install-LatestOfficialQNotch', 'Ensure-SuiteAssetsAndConfigs', 'Register-DesktopTasks',
            'Set-BackupTask', 'Get-DetectedCloudDrives', 'Save-BackupChoice', 'Invoke-Backup',
            'Invoke-Restart', 'Invoke-Setup', 'Invoke-Update', 'Invoke-Uninstall'
        )
        foreach ($fnName in $exportFuncs) {
            $fn = Get-Item ("Function:\" + $fnName)
            $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($fn.Name, $fn.Definition)))
        }
        $exportVars = @('InstallDir', 'ScriptDir', 'ManagerScript', 'BackupConfigPath', 'LocalBackupDir', 'RepoOwner', 'RepoName', 'DefaultOffsetDips', 'EmbeddedConfigsBase64', 'QNotchDir', 'QNotchExe', 'SetupExePath', 'IconPath')
        foreach ($varName in $exportVars) {
            $val = Get-Variable -Name $varName -Scope Script -ValueOnly
            $iss.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry($varName, $val, $null)))
        }
        $iss.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry('LogQueue', $script:LogQueue, $null)))

        $rs = [runspacefactory]::CreateRunspace($iss)
        $rs.ApartmentState = 'STA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        $prologue = '$ErrorActionPreference = "Stop"; $ProgressPreference = "SilentlyContinue"; $script:LogQueue = $LogQueue; ' +
            (($exportVars | ForEach-Object { "`$script:$_ = `$$_" }) -join '; ')
        [void]$ps.AddScript($prologue).AddStatement()
        [void]$ps.AddCommand($CommandName)
        foreach ($kv in $Params.GetEnumerator()) { [void]$ps.AddParameter($kv.Key, $kv.Value) }

        $script:ActiveRunspace = $rs
        $script:ActivePs = $ps
        $script:ActiveAsync = $ps.BeginInvoke()
    }

    $buttons[0].Add_Click({
        try {
            $st = Get-AppInstallStatus
            $existing = New-Object System.Collections.Generic.List[string]
            if ($st.Muelle) { $existing.Add('Muelle') }
            if ($st.QNotch) { $existing.Add('QNotch') }

            $overwriteMuelle = $false
            $overwriteQNotch = $false
            if ($existing.Count -gt 0) {
                $names = $existing -join ' and '
                $res = [System.Windows.MessageBox]::Show(
                    $win,
                    "$names is already installed. Would you like to overwrite its current settings with the recommended DesktopUI Suite configuration?",
                    'Existing Settings Found',
                    [System.Windows.MessageBoxButton]::YesNo,
                    [System.Windows.MessageBoxImage]::Question
                )
                if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                    $overwriteMuelle = $st.Muelle
                    $overwriteQNotch = $st.QNotch
                }
            }

            Start-BackgroundAction 'First-Time Install & Setup' 'Invoke-Setup' @{
                SkipBackupConfig        = $true
                OverwriteExistingMuelle = $overwriteMuelle
                OverwriteExistingQNotch = $overwriteQNotch
            }
        } catch { Write-Log ('ERROR: ' + $_.Exception.Message) }
    })
    $buttons[1].Add_Click({ try { Start-BackgroundAction 'Restart Muelle & QNotch' 'Invoke-Restart' } catch { Write-Log ('ERROR: ' + $_.Exception.Message) } })
    $buttons[2].Add_Click({ try { Start-BackgroundAction 'Update Muelle & QNotch' 'Invoke-Update' } catch { Write-Log ('ERROR: ' + $_.Exception.Message) } })
    $buttons[3].Add_Click({ try { Show-ConfigureBackupDialog $win } catch { Write-Log ('ERROR: ' + $_.Exception.Message) } })
    $buttons[4].Add_Click({ try { Start-BackgroundAction 'Run Backup' 'Invoke-Backup' } catch { Write-Log ('ERROR: ' + $_.Exception.Message) } })
    $buttons[5].Add_Click({
        try {
            $res = [System.Windows.MessageBox]::Show(
                $win,
                'Uninstall Muelle, QNotch, Dynamic Theme, and Everything, remove scheduled tasks, and restore the native Windows taskbar?',
                'Confirm Uninstall',
                [System.Windows.MessageBoxButton]::YesNo,
                [System.Windows.MessageBoxImage]::Warning
            )
            if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                Start-BackgroundAction 'Uninstall & Restore Stock Windows' 'Invoke-Uninstall'
            }
        } catch { Write-Log ('ERROR: ' + $_.Exception.Message) }
    })

    $win.Add_Closing({
        $timer.Stop()
        if ($null -ne $script:ActivePs) {
            try { $script:ActivePs.Stop(); $script:ActivePs.Dispose(); $script:ActiveRunspace.Dispose() } catch {}
        }
    })

    Update-StatusBadges
    Write-Log 'DesktopUI Suite Manager ready.'
    [void]$win.ShowDialog()
}

switch ($Action) {
    'Setup'           { Invoke-Setup }
    'Restart'         { Invoke-Restart }
    'Update'          { Invoke-Update }
    'ConfigureBackup' { Invoke-ConfigureBackupCli }
    'Backup'          { Invoke-Backup }
    'Uninstall'       { Invoke-Uninstall }
    'Offset'             { Invoke-OffsetWatcher }
    'SyncAI'             { Invoke-SyncAIWatcher }
    'OpenQNotchSettings' { Invoke-OpenQNotchSettings }
    default              { Show-WpfGui }
}

