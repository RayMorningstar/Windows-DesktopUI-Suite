$ErrorActionPreference = 'Stop'
$desktopUiDir = $PSScriptRoot

Write-Host '=== Windows-DesktopUI-Suite Setup ===' -ForegroundColor Cyan

# 1. Install Dynamic Theme & Voidtools Everything via winget
Write-Host 'Installing Dynamic Theme and Voidtools Everything...'
winget install --id 9NBLGGH1ZBKW -e --accept-package-agreements --accept-source-agreements
winget install --id voidtools.Everything -e --accept-package-agreements --accept-source-agreements

# 2. Download & install Muelle (per-user)
$muelleInstaller = Join-Path $env:TEMP 'Muelle-Setup.exe'
Write-Host 'Downloading Muelle...'
curl.exe -fsSL -L -o $muelleInstaller 'https://github.com/crafter-station/Muelle/releases/latest/download/Muelle-Setup.exe'
Start-Process -FilePath $muelleInstaller -ArgumentList '/S' -Wait
Remove-Item -LiteralPath $muelleInstaller -Force -ErrorAction SilentlyContinue

# 3. Download & extract official QNotch
$qnotchDir = Join-Path $desktopUiDir 'QNotch'
$qnotchZip = Join-Path $env:TEMP 'QNotch-self-contained.zip'
Write-Host 'Downloading official QNotch...'
$rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/Somafet/qnotch/releases/latest' -Headers @{ 'User-Agent' = 'DesktopUI-Setup' }
$asset = $rel.assets | Where-Object { $_.name -eq 'QNotch-self-contained.zip' } | Select-Object -First 1
curl.exe -fsSL -L -o $qnotchZip $asset.browser_download_url
New-Item -ItemType Directory -Path $qnotchDir -Force | Out-Null
tar.exe -xf $qnotchZip -C $qnotchDir
Set-Content -LiteralPath (Join-Path $qnotchDir 'version.txt') -Value ($rel.tag_name.ToString() + '-' + $asset.id.ToString()) -Encoding ASCII
Remove-Item -LiteralPath $qnotchZip -Force -ErrorAction SilentlyContinue

# 4. Restore sanitized configs
$muelleCfgSrc = Join-Path $desktopUiDir 'configs\Muelle'
$muelleCfgDst = Join-Path $env:APPDATA 'Muelle'
if (Test-Path -LiteralPath $muelleCfgSrc) {
    New-Item -ItemType Directory -Path $muelleCfgDst -Force | Out-Null
    Copy-Item -Path (Join-Path $muelleCfgSrc '*') -Destination $muelleCfgDst -Recurse -Force
}

$qnotchCfgSrc = Join-Path $desktopUiDir 'configs\QNotch'
$qnotchCfgDst = Join-Path $env:APPDATA 'QNotch'
if (Test-Path -LiteralPath $qnotchCfgSrc) {
    New-Item -ItemType Directory -Path $qnotchCfgDst -Force | Out-Null
    Copy-Item -Path (Join-Path $qnotchCfgSrc '*') -Destination $qnotchCfgDst -Recurse -Force
}

# 5. Startup shortcut for offset-qnotch.ps1
$startupDir = [Environment]::GetFolderPath('Startup')
$lnkPath = Join-Path $startupDir 'QNotch-Offset.lnk'
$shell = New-Object -ComObject WScript.Shell
$sc = $shell.CreateShortcut($lnkPath)
$sc.TargetPath = 'powershell.exe'
$sc.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $desktopUiDir 'offset-qnotch.ps1') + '"'
$sc.WorkingDirectory = $desktopUiDir
$sc.WindowStyle = 7
$sc.Save()

# 6. Register silent logon task SyncDesktopUIOnAILaunch
$userId = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$syncVbs = Join-Path $desktopUiDir 'run-sync-silent.vbs'
$action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument ('//B //Nologo "' + $syncVbs + '"')
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
$principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName 'SyncDesktopUIOnAILaunch' -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
    -Description 'Waits for any AI client/agent launch at logon and restarts Muelle + QNotch via restart-ui.bat.' -Force | Out-Null

# 7. Interactive multi-cloud backup configuration
& (Join-Path $desktopUiDir 'backup-manager.ps1') -Configure

# 8. Launch UI
cmd.exe /c ('"' + (Join-Path $desktopUiDir 'restart-ui.bat') + '"')
Write-Host 'Setup complete!' -ForegroundColor Green
