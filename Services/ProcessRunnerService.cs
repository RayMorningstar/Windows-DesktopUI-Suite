using System.Diagnostics;
using System.Management;
using System.ServiceProcess;

namespace DesktopUI.Services;

public sealed class ProcessRunnerService
{
    public async Task<int> RunAsync(
        string fileName,
        string arguments,
        IProgress<string>? log = null,
        int timeoutMs = 120_000,
        CancellationToken cancellationToken = default)
    {
        var psi = new ProcessStartInfo
        {
            FileName = fileName,
            Arguments = arguments,
            CreateNoWindow = true,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true
        };

        using var proc = new Process { StartInfo = psi, EnableRaisingEvents = true };
        var tcs = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);

        proc.OutputDataReceived += (_, e) =>
        {
            if (!string.IsNullOrWhiteSpace(e.Data))
            {
                log?.Report(e.Data.Trim());
            }
        };

        proc.ErrorDataReceived += (_, e) =>
        {
            if (!string.IsNullOrWhiteSpace(e.Data))
            {
                log?.Report(e.Data.Trim());
            }
        };

        proc.Exited += (_, _) =>
        {
            try
            {
                tcs.TrySetResult(proc.ExitCode);
            }
            catch
            {
                tcs.TrySetResult(-1);
            }
        };

        if (!proc.Start())
        {
            log?.Report($"Warning: failed to start {fileName}.");
            return -1;
        }

        proc.BeginOutputReadLine();
        proc.BeginErrorReadLine();

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeoutCts.CancelAfter(timeoutMs);

        try
        {
            return await tcs.Task.WaitAsync(timeoutCts.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            log?.Report($"Warning: {fileName} exceeded wait timeout; continuing.");
            return -1;
        }
    }

    public void StartDetached(string fileName, string arguments = "", string? workingDirectory = null)
    {
        var psi = new ProcessStartInfo
        {
            FileName = fileName,
            Arguments = arguments,
            CreateNoWindow = true,
            UseShellExecute = false
        };

        if (!string.IsNullOrWhiteSpace(workingDirectory))
        {
            psi.WorkingDirectory = workingDirectory;
        }

        Process.Start(psi);
    }

    public void StopProcessesByNameContains(params string[] substrings)
    {
        foreach (Process p in Process.GetProcesses())
        {
            try
            {
                if (p.Id == Environment.ProcessId)
                {
                    continue;
                }

                string name = p.ProcessName;
                if (substrings.Any(s => name.Contains(s, StringComparison.OrdinalIgnoreCase)))
                {
                    p.Kill(entireProcessTree: true);
                }
            }
            catch
            {
                // Ignore processes that exit or deny access.
            }
            finally
            {
                p.Dispose();
            }
        }
    }

    public void StopSelfActionProcesses(string? actionFilter = null)
    {
        try
        {
            using var searcher = new ManagementObjectSearcher(
                "SELECT ProcessId, Name, CommandLine FROM Win32_Process WHERE Name = 'DesktopUI.exe' OR Name = 'powershell.exe'");

            foreach (ManagementObject obj in searcher.Get())
            {
                using (obj)
                {
                    int pid = Convert.ToInt32(obj["ProcessId"]);
                    if (pid == Environment.ProcessId)
                    {
                        continue;
                    }

                    string cmd = obj["CommandLine"]?.ToString() ?? string.Empty;
                    bool isSuiteWorker =
                        cmd.Contains("DesktopUI-Manager.ps1", StringComparison.OrdinalIgnoreCase) ||
                        cmd.Contains("DesktopUI.exe", StringComparison.OrdinalIgnoreCase);

                    if (!isSuiteWorker)
                    {
                        continue;
                    }

                    if (!string.IsNullOrWhiteSpace(actionFilter) &&
                        !cmd.Contains(actionFilter, StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }

                    try
                    {
                        using Process target = Process.GetProcessById(pid);
                        target.Kill(entireProcessTree: true);
                    }
                    catch
                    {
                        // Process already exited.
                    }
                }
            }
        }
        catch
        {
            // Ignore WMI query errors on shutdown/minimal environments.
        }
    }

    public bool IsServiceRunning(string serviceName)
    {
        try
        {
            using var sc = new ServiceController(serviceName);
            return sc.Status == ServiceControllerStatus.Running;
        }
        catch
        {
            return false;
        }
    }

    public bool TryStartService(string serviceName, IProgress<string>? log = null)
    {
        try
        {
            using var sc = new ServiceController(serviceName);
            if (sc.Status == ServiceControllerStatus.Running)
            {
                return true;
            }

            if (sc.Status == ServiceControllerStatus.Stopped || sc.Status == ServiceControllerStatus.Paused)
            {
                sc.Start();
                sc.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(10));
                log?.Report($"Started Windows service: {serviceName}");
                return sc.Status == ServiceControllerStatus.Running;
            }
        }
        catch (Exception ex)
        {
            log?.Report($"Note: could not start service '{serviceName}': {ex.Message}");
        }

        return false;
    }

    public bool TryStopService(string serviceName, IProgress<string>? log = null)
    {
        try
        {
            using var sc = new ServiceController(serviceName);
            if (sc.Status != ServiceControllerStatus.Stopped && sc.CanStop)
            {
                sc.Stop();
                sc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(10));
                log?.Report($"Stopped Windows service: {serviceName}");
                return true;
            }
        }
        catch
        {
            // Ignore missing or protected service.
        }

        return false;
    }
}
