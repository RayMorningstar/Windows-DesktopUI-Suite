using System.Diagnostics;

namespace DesktopUI.Services;

public sealed class SyncAiWatcherService
{
    private static readonly string[] AiClientPatterns =
    [
        "antigravity", "claude", "chatgpt", "gemini", "deepseek", "perplexity", "poe", "copilot", "grok",
        "codex", "cursor", "windsurf", "zed", "trae", "pearai", "t3code",
        "ollama", "lmstudio", "lm studio", "jan", "gpt4all", "anythingllm", "msty"
    ];

    private readonly SuiteOrchestratorService _orchestrator;

    public SyncAiWatcherService(SuiteOrchestratorService orchestrator)
    {
        _orchestrator = orchestrator;
    }

    public async Task RunAsync(CancellationToken ct = default)
    {
        using var mutex = new Mutex(true, @"Local\SyncDesktopUIOnAILaunch_SingleInstance", out bool createdNew);
        if (!createdNew)
        {
            return;
        }

        try
        {
            while (!ct.IsCancellationRequested)
            {
                if (IsAnyAiClientRunning())
                {
                    break;
                }
                await Task.Delay(TimeSpan.FromSeconds(5), ct).ConfigureAwait(false);
            }

            await Task.Delay(TimeSpan.FromSeconds(8), ct).ConfigureAwait(false);
            await _orchestrator.RestartAsync(silent: true, ct: ct).ConfigureAwait(false);
        }
        finally
        {
            try { mutex.ReleaseMutex(); } catch { }
        }
    }

    private static bool IsAnyAiClientRunning()
    {
        foreach (Process p in Process.GetProcesses())
        {
            try
            {
                string name = p.ProcessName;
                if (string.IsNullOrWhiteSpace(name))
                {
                    continue;
                }

                string lower = name.ToLowerInvariant();
                string compact = lower.Replace(" ", string.Empty);
                foreach (string pat in AiClientPatterns)
                {
                    if (lower.Contains(pat, StringComparison.Ordinal) ||
                        compact.Contains(pat.Replace(" ", string.Empty), StringComparison.Ordinal))
                    {
                        return true;
                    }
                }
            }
            catch
            {
                // Ignore restricted processes.
            }
            finally
            {
                p.Dispose();
            }
        }

        return false;
    }
}
