@echo off
setlocal

set "DESKTOPUI_DIR=%~dp0"
if "%DESKTOPUI_DIR:~-1%"=="\" set "DESKTOPUI_DIR=%DESKTOPUI_DIR:~0,-1%"

powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$ErrorActionPreference = 'Stop'; $qnotchDir = Join-Path $env:DESKTOPUI_DIR 'QNotch'; $verFile = Join-Path $qnotchDir 'version.txt'; $headers = @{ 'User-Agent' = 'QNotch-Updater' }; $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/Somafet/qnotch/releases/latest' -Headers $headers; $asset = $rel.assets | Where-Object { $_.name -eq 'QNotch-self-contained.zip' } | Select-Object -First 1; if (-not $asset) { Write-Error 'QNotch-self-contained.zip asset not found on latest official release.'; exit 1 }; $remoteTag = ($rel.tag_name.ToString() + '-' + $asset.id.ToString()); $localTag = if (Test-Path -LiteralPath $verFile) { (Get-Content -LiteralPath $verFile -Raw).Trim() } else { '' }; if ($remoteTag -eq $localTag) { Write-Host ('QNotch is already up to date (' + $localTag + ').'); exit 0 }; Write-Host ('New official QNotch release found: ' + $remoteTag); $tmpZip = Join-Path $env:TEMP 'QNotch-self-contained-update.zip'; try { curl.exe -fsSL -L -o $tmpZip $asset.browser_download_url; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }; Stop-Process -Name QNotch -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 1; if (-not (Test-Path -LiteralPath $qnotchDir)) { New-Item -ItemType Directory -Path $qnotchDir -Force | Out-Null }; tar.exe -xf $tmpZip -C $qnotchDir; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }; Set-Content -LiteralPath $verFile -Value $remoteTag -Encoding ASCII; Write-Host ('Updated QNotch to ' + $remoteTag); cmd.exe /c ('""' + (Join-Path $env:DESKTOPUI_DIR 'restart-ui.bat') + '""') } finally { if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue } }"

set "EXIT_CODE=%ERRORLEVEL%"
endlocal & exit /b %EXIT_CODE%
