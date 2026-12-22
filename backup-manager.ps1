param(
    [switch]$Configure
)

$ErrorActionPreference = 'Stop'
$desktopUiDir = $PSScriptRoot
$configPath = Join-Path $desktopUiDir 'backup-config.json'
$localBackupDir = Join-Path $desktopUiDir 'backups'
$silentVbs = Join-Path $desktopUiDir 'run-backup-silent.vbs'
$taskName = 'BackupDesktopUIToCloud'

function Get-DetectedCloudDrives {
    $found = New-Object System.Collections.Generic.List[object]
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    function Add-Drive([string]$label, [string]$path) {
        if ([string]::IsNullOrWhiteSpace($path)) { return }
        if (Test-Path -LiteralPath $path) {
            $norm = $path.TrimEnd('\')
            if ($seenPaths.Add($norm)) {
                $found.Add([pscustomobject]@{ Label = $label; Path = $norm })
            }
        }
    }

    # Google Drive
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

    # OneDrive Personal / Business
    Add-Drive 'OneDrive' $env:OneDrive
    Add-Drive 'OneDrive Consumer' $env:OneDriveConsumer
    Add-Drive 'OneDrive Commercial' $env:OneDriveCommercial
    Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Filter 'OneDrive*' -ErrorAction SilentlyContinue | ForEach-Object {
        Add-Drive ('OneDrive (' + $_.Name + ')') $_.FullName
    }

    # Dropbox
    Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Filter 'Dropbox*' -ErrorAction SilentlyContinue | ForEach-Object {
        Add-Drive ('Dropbox (' + $_.Name + ')') $_.FullName
    }

    # Proton Drive
    Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Filter 'Proton Drive*' -ErrorAction SilentlyContinue | ForEach-Object {
        Add-Drive ('Proton Drive (' + $_.Name + ')') $_.FullName
    }

    # iCloud Drive
    Add-Drive 'iCloud Drive' (Join-Path $env:USERPROFILE 'iCloudDrive')

    return $found
}

function Set-BackupScheduledTask([bool]$enable) {
    Unregister-ScheduledTask -TaskName 'BackupDesktopUIToGoogleDrive' -Confirm:$false -ErrorAction SilentlyContinue
    if (-not $enable) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        return
    }

    $userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument ('//B //Nologo "' + $silentVbs + '"')
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 2:00PM
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description 'Silently backs up DesktopUI configs and scripts weekly.' -Force | Out-Null
}

function Copy-TreeSafe([string]$src, [string]$dst) {
    if (-not (Test-Path -LiteralPath $src)) { return }
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $src -Force) {
        $target = Join-Path $dst $item.Name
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
                    Write-Warning ('Skipped locked file: ' + $item.FullName)
                }
            }
        }
    }
}

if ($Configure) {
    $drives = Get-DetectedCloudDrives
    Write-Host ''
    Write-Host '=== DesktopUI Multi-Cloud Backup Configuration ===' -ForegroundColor Cyan
    $idx = 1
    foreach ($d in $drives) {
        Write-Host ("  [$idx] $($d.Label) -> $($d.Path)")
        $idx++
    }
    $allOpt = $idx; $idx++
    $localOpt = $idx; $idx++
    $disableOpt = $idx

    Write-Host ("  [$allOpt] All detected cloud drives")
    Write-Host ("  [$localOpt] Local folder only ($localBackupDir)")
    Write-Host ("  [$disableOpt] Disable backups")
    Write-Host ''
    $raw = Read-Host 'Select option(s) (comma-separated for multiple drives, e.g. 1,2)'

    $selected = New-Object System.Collections.Generic.List[string]
    $mode = 'disabled'
    $enabled = $false

    $tokens = $raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ }
    if ($tokens -contains $disableOpt -or $tokens.Count -eq 0) {
        $enabled = $false
        $mode = 'disabled'
    } elseif ($tokens -contains $allOpt) {
        $enabled = $true
        $mode = 'all'
        foreach ($d in $drives) { $selected.Add((Join-Path $d.Path 'DesktopUI-Backups')) }
        if ($selected.Count -eq 0) {
            Write-Warning 'No cloud drives detected; falling back to local folder.'
            $mode = 'local'
            $selected.Add($localBackupDir)
        }
    } elseif ($tokens -contains $localOpt -and $tokens.Count -eq 1) {
        $enabled = $true
        $mode = 'local'
        $selected.Add($localBackupDir)
    } else {
        foreach ($n in $tokens) {
            if ($n -ge 1 -and $n -le $drives.Count) {
                $selected.Add((Join-Path $drives[$n - 1].Path 'DesktopUI-Backups'))
            } elseif ($n -eq $localOpt) {
                $selected.Add($localBackupDir)
            }
        }
        if ($selected.Count -gt 0) {
            $enabled = $true
            $mode = 'selected'
        }
    }

    $cfg = [ordered]@{
        Enabled = $enabled
        Mode    = $mode
        Targets = @($selected | Select-Object -Unique)
    }
    $cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $configPath -Encoding UTF8
    Set-BackupScheduledTask -enable $enabled

    if ($enabled) {
        Write-Host ("Backups ENABLED ($mode). Targets: " + ($cfg.Targets -join '; ')) -ForegroundColor Green
        Write-Host "Scheduled task '$taskName' registered (weekly, Sunday 2:00 PM)."
    } else {
        Write-Host "Backups DISABLED and scheduled task '$taskName' removed." -ForegroundColor Yellow
    }
    exit 0
}

if (-not (Test-Path -LiteralPath $configPath)) {
    Write-Host 'backup-config.json not found. Run configure-backup.bat first.'
    exit 0
}

$cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
if (-not $cfg.Enabled -or -not $cfg.Targets -or $cfg.Targets.Count -eq 0) {
    Write-Host 'Backups are disabled in backup-config.json. Exiting.'
    exit 0
}

$ts = Get-Date -Format 'yyyyMMdd-HHmmss'
$zipName = 'DesktopUI-Backup-' + $ts + '.zip'
$tempRoot = Join-Path $env:TEMP ('DesktopUI-Backup-Stage-' + $ts)
$tempZip = Join-Path $env:TEMP $zipName

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    Copy-TreeSafe (Join-Path $env:APPDATA 'Muelle') (Join-Path $tempRoot 'AppData\Muelle')
    foreach ($qSrc in @((Join-Path $env:USERPROFILE '.qnotch'), (Join-Path $env:APPDATA 'QNotch'), (Join-Path $env:LOCALAPPDATA 'QNotch'))) {
        if (Test-Path -LiteralPath $qSrc) {
            $leaf = Split-Path $qSrc -Leaf
            Copy-TreeSafe $qSrc (Join-Path $tempRoot ('QNotchConfig\' + $leaf))
        }
    }
    Copy-TreeSafe (Join-Path $env:APPDATA 'Everything') (Join-Path $tempRoot 'AppData\Everything')

    $scriptsDst = Join-Path $tempRoot 'DesktopUI'
    New-Item -ItemType Directory -Path $scriptsDst -Force | Out-Null
    Get-ChildItem -LiteralPath $desktopUiDir -Force | Where-Object {
        $_.Name -notin @('QNotch', 'backups', '.git', 'qnotch-fork', 'backup-config.json')
    } | ForEach-Object {
        $dstItem = Join-Path $scriptsDst $_.Name
        if ($_.PSIsContainer) { Copy-TreeSafe $_.FullName $dstItem }
        else { Copy-Item -LiteralPath $_.FullName -Destination $dstItem -Force }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($tempRoot, $tempZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)

    foreach ($targetDir in $cfg.Targets) {
        if (-not (Test-Path -LiteralPath $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        $destZip = Join-Path $targetDir $zipName
        Copy-Item -LiteralPath $tempZip -Destination $destZip -Force
        Write-Host ('Created backup: ' + $destZip)

        $existing = Get-ChildItem -LiteralPath $targetDir -Filter 'DesktopUI-Backup-*.zip' -File | Sort-Object LastWriteTime -Descending
        foreach ($old in ($existing | Select-Object -Skip 5)) {
            Remove-Item -LiteralPath $old.FullName -Force
            Write-Host ('Pruned old backup: ' + $old.FullName)
        }
    }
}
finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue }
}
