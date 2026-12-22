$ErrorActionPreference = 'SilentlyContinue'

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\SyncDesktopUIOnAILaunch_SingleInstance', [ref]$createdNew)
if (-not $createdNew) {
    $mutex.Dispose()
    exit 0
}

$patterns = @(
    # Assistants
    'antigravity', 'claude', 'chatgpt', 'gemini', 'deepseek', 'perplexity', 'poe', 'copilot', 'grok',
    # Coding IDEs & Agents
    'codex', 'cursor', 'windsurf', 'zed', 'trae', 'pearai', 't3code',
    # Local LLM Runtimes
    'ollama', 'lmstudio', 'lm studio', 'jan', 'gpt4all', 'anythingllm', 'msty'
)

function Test-AiProcessRunning {
    $procs = Get-Process -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $name = $p.ProcessName
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $lower = $name.ToLowerInvariant()
        $compact = $lower -replace '\s+', ''
        foreach ($pat in $patterns) {
            $patCompact = $pat -replace '\s+', ''
            if ($lower.Contains($pat) -or $compact.Contains($patCompact)) {
                return $true
            }
        }
    }
    return $false
}

try {
    while (-not (Test-AiProcessRunning)) {
        Start-Sleep -Seconds 5
    }

    # Wait 8 seconds for local ports / IPC services to finish binding.
    Start-Sleep -Seconds 8

    $restartBat = Join-Path $PSScriptRoot 'restart-ui.bat'
    if (Test-Path -LiteralPath $restartBat) {
        Start-Process -FilePath 'cmd.exe' -ArgumentList ('/c "' + $restartBat + '"') -WindowStyle Hidden -WorkingDirectory $PSScriptRoot -Wait
    }
}
finally {
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
}

exit 0
