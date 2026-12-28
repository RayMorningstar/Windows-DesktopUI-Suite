using System.IO;
using DesktopUI.Models;

namespace DesktopUI.Services;

public sealed class SuiteOrchestratorService
{
    private readonly ProcessRunnerService _processRunner;
    private readonly SuiteStatusService _statusService;
    private readonly GitHubSuiteInstallerService _installer;
    private readonly WindowsIntegrationService _winIntegration;

    public SuiteOrchestratorService(
        ProcessRunnerService processRunner,
        SuiteStatusService statusService,
        GitHubSuiteInstallerService installer,
        WindowsIntegrationService winIntegration)
    {
        _processRunner = processRunner;
        _statusService = statusService;
        _installer = installer;
        _winIntegration = winIntegration;
    }

    public async Task SetupAsync(
        SelectiveSetupOptions options,
        IProgress<string>? log = null,
        IProgress<(int Percent, string Headline)>? progress = null,
        CancellationToken ct = default)
    {
        AppSuiteStatus status = _statusService.GetCurrentStatus();
        int totalSteps = Math.Max(1, options.SelectedCount + 1);
        int doneSteps = 0;

        int CalcPct(int done) => Math.Min(95, (int)Math.Round(done / (double)totalSteps * 100.0));

        bool applyMuelle = options.InstallMuelle && (!status.MuelleInstalled || options.OverwriteExistingMuelle);
        bool applyQNotch = options.InstallQNotch && (!status.QNotchInstalled || options.OverwriteExistingQNotch);
        bool applyEverything = options.InstallEverything && !status.EverythingInstalled;
        bool applyPrism = options.InstallPrism && (!status.PrismInstalled || options.OverwriteExistingPrism);

        await _installer.EnsureSuiteAssetsAndConfigsAsync(
            applyMuelle, applyQNotch, applyEverything, applyPrismConfig: false, log, ct).ConfigureAwait(false);

        if (options.InstallMuelle)
        {
            doneSteps++;
            progress?.Report((CalcPct(doneSteps), "Setting up Muelle..."));
            if (!status.MuelleInstalled)
            {
                _ = await _installer.InstallOrUpdateMuelleAsync(log, ct).ConfigureAwait(false);
            }
            else
            {
                log?.Report(options.OverwriteExistingMuelle
                    ? "Muelle is already installed â€” applied recommended settings."
                    : "Muelle is already installed â€” preserving existing settings.");
            }
        }

        if (options.InstallQNotch)
        {
            doneSteps++;
            progress?.Report((CalcPct(doneSteps), "Setting up QNotch..."));
            if (!status.QNotchInstalled)
            {
                _ = await _installer.InstallOrUpdateQNotchAsync(log, ct).ConfigureAwait(false);
            }
            else
            {
                _winIntegration.RegisterQNotchApp();
                log?.Report(options.OverwriteExistingQNotch
                    ? "QNotch is already installed â€” applied recommended settings."
                    : "QNotch is already installed â€” preserving existing settings.");
            }
        }

        if (options.InstallDynamicTheme)
        {
            doneSteps++;
            progress?.Report((CalcPct(doneSteps), "Setting up Dynamic Theme..."));
            if (!status.DynamicThemeInstalled)
            {
                log?.Report("Installing Dynamic Theme via winget...");
                await _processRunner.RunAsync(
                    "winget.exe",
                    "install --id 9NBLGGH1ZBKW -e --accept-package-agreements --accept-source-agreements",
                    log, 180_000, ct).ConfigureAwait(false);
            }
            else
            {
                log?.Report("Dynamic Theme is already installed â€” skipping.");
            }
        }

        if (options.InstallEverything)
        {
            doneSteps++;
            progress?.Report((CalcPct(doneSteps), "Setting up Voidtools Everything..."));
            if (!status.EverythingInstalled)
            {
                log?.Report("Installing Voidtools Everything via winget...");
                await _processRunner.RunAsync(
                    "winget.exe",
                    "install --id voidtools.Everything -e --accept-package-agreements --accept-source-agreements",
                    log, 180_000, ct).ConfigureAwait(false);
            }
            else
            {
                log?.Report("Voidtools Everything is already installed â€” skipping.");
            }

            _ = _processRunner.TryStartService("Everything", log);
        }

        if (options.InstallPrism)
        {
            doneSteps++;
            progress?.Report((CalcPct(doneSteps), "Setting up Prism..."));
            if (!status.PrismInstalled)
            {
                _ = await _installer.InstallOrUpdatePrismAsync(log, ct).ConfigureAwait(false);
            }
            else
            {
                _winIntegration.RegisterPrismApp();
                log?.Report(options.OverwriteExistingPrism
                    ? "Prism is already installed â€” applied recommended settings."
                    : "Prism is already installed â€” preserving existing settings.");
            }

            if (applyPrism)
            {
                await _installer.EnsureSuiteAssetsAndConfigsAsync(
                    applyMuelleConfig: false,
                    applyQNotchConfig: false,
                    applyEverythingConfig: false,
                    applyPrismConfig: true,
                    log, ct).ConfigureAwait(false);
            }
        }

        await _winIntegration.RegisterDesktopTasksAsync(log, ct).ConfigureAwait(false);
        await RestartAsync(silent: false, log, progress, ct).ConfigureAwait(false);
        progress?.Report((100, "Setup complete!"));
        log?.Report("First-time setup complete!");
    }

    public async Task RestartAsync(
        bool silent = false,
        IProgress<string>? log = null,
        IProgress<(int Percent, string Headline)>? progress = null,
        CancellationToken ct = default)
    {
        if (!silent)
        {
            progress?.Report((30, "Stopping Muelle & QNotch..."));
        }

        _processRunner.StopProcessesByNameContains("QNotch", "muelle");
        _processRunner.StopSelfActionProcesses("Offset");
        await Task.Delay(1000, ct).ConfigureAwait(false);

        AppSuiteStatus status = _statusService.GetCurrentStatus();
        if (!silent)
        {
            progress?.Report((70, "Launching DesktopUI components..."));
        }

        if (status.QNotchInstalled)
        {
            _processRunner.StartDetached(SuitePaths.QNotchExe, "", SuitePaths.QNotchDir);
        }

        if (status.MuelleInstalled)
        {
            _processRunner.StartDetached(SuitePaths.MuelleExe, "", SuitePaths.MuelleDir);
        }

        if (status.MuelleInstalled && status.QNotchInstalled)
        {
            string exePath = WindowsIntegrationService.ResolveNativeExePath();
            _processRunner.StartDetached(exePath, "-Action Offset", SuitePaths.InstallDir);
        }

        if (!silent)
        {
            log?.Report("Desktop UI restarted.");
            progress?.Report((100, "Desktop UI restarted!"));
        }
    }

    public async Task UpdateAsync(
        IProgress<string>? log = null,
        IProgress<(int Percent, string Headline)>? progress = null,
        CancellationToken ct = default)
    {
        AppSuiteStatus status = _statusService.GetCurrentStatus();
        int installedCount =
            (status.MuelleInstalled ? 1 : 0) +
            (status.QNotchInstalled ? 1 : 0) +
            (status.PrismInstalled ? 1 : 0) +
            (status.EverythingInstalled ? 1 : 0) +
            (status.DynamicThemeInstalled ? 1 : 0);

        int count = Math.Max(1, installedCount);
        int done = 0;

        bool mUpdated = false;
        bool qUpdated = false;
        bool pUpdated = false;

        if (status.MuelleInstalled)
        {
            done++;
            progress?.Report(((int)Math.Round(done / (double)count * 90.0), "Checking Muelle updates..."));
            mUpdated = await _installer.InstallOrUpdateMuelleAsync(log, ct).ConfigureAwait(false);
        }
        else
        {
            log?.Report("Muelle is not installed â€” skipping update.");
        }

        if (status.QNotchInstalled)
        {
            done++;
            progress?.Report(((int)Math.Round(done / (double)count * 90.0), "Checking QNotch updates..."));
            qUpdated = await _installer.InstallOrUpdateQNotchAsync(log, ct).ConfigureAwait(false);
        }
        else
        {
            log?.Report("QNotch is not installed â€” skipping update.");
        }

        if (status.PrismInstalled)
        {
            done++;
            progress?.Report(((int)Math.Round(done / (double)count * 90.0), "Checking Prism updates..."));
            pUpdated = await _installer.InstallOrUpdatePrismAsync(log, ct).ConfigureAwait(false);
        }
        else
        {
            log?.Report("Prism is not installed â€” skipping update.");
        }

        if (status.EverythingInstalled)
        {
            done++;
            progress?.Report(((int)Math.Round(done / (double)count * 90.0), "Checking Everything updates..."));
            await _processRunner.RunAsync(
                "winget.exe",
                "upgrade --id voidtools.Everything -e --accept-package-agreements --accept-source-agreements",
                log, 120_000, ct).ConfigureAwait(false);
        }
        else
        {
            log?.Report("Everything is not installed â€” skipping update.");
        }

        if (status.DynamicThemeInstalled)
        {
            done++;
            progress?.Report(((int)Math.Round(done / (double)count * 90.0), "Checking Dynamic Theme updates..."));
            await _processRunner.RunAsync(
                "winget.exe",
                "upgrade --id 9NBLGGH1ZBKW -e --accept-package-agreements --accept-source-agreements",
                log, 120_000, ct).ConfigureAwait(false);
        }
        else
        {
            log?.Report("Dynamic Theme is not installed â€” skipping update.");
        }

        if (mUpdated || qUpdated)
        {
            await RestartAsync(silent: false, log, progress, ct).ConfigureAwait(false);
        }
        else if (pUpdated)
        {
            log?.Report("Prism updated.");
        }
        else
        {
            log?.Report("All installed apps are already up to date!");
        }

        progress?.Report((100, "Update check complete!"));
    }

    public async Task UninstallAsync(
        IProgress<string>? log = null,
        IProgress<(int Percent, string Headline)>? progress = null,
        CancellationToken ct = default)
    {
        progress?.Report((15, "Stopping DesktopUI processes and tasks..."));
        log?.Report("Stopping DesktopUI processes and removing scheduled tasks...");

        _processRunner.StopProcessesByNameContains("QNotch", "muelle", "Prism");
        _processRunner.StopSelfActionProcesses();
        _ = _processRunner.TryStopService("Everything", log);

        await _winIntegration.UnregisterScheduledTaskAsync("StartDesktopUIOnLogon", ct).ConfigureAwait(false);
        await _winIntegration.UnregisterScheduledTaskAsync("SyncDesktopUIOnAILaunch", ct).ConfigureAwait(false);
        await _winIntegration.UnregisterScheduledTaskAsync("BackupDesktopUIToCloud", ct).ConfigureAwait(false);
        SuitePaths.SafeDeleteFile(Path.Combine(SuitePaths.StartupDir, "QNotch-Offset.lnk"));

        progress?.Report((40, "Uninstalling installed suite apps..."));
        if (File.Exists(SuitePaths.MuelleUninstallExe))
        {
            await _processRunner.RunAsync(SuitePaths.MuelleUninstallExe, "/S", log, 60_000, ct).ConfigureAwait(false);
        }

        SuitePaths.SafeDeleteDirectory(SuitePaths.QNotchDir);
        SuitePaths.SafeDeleteDirectory(SuitePaths.PrismDir);

        SuitePaths.SafeDeleteFile(Path.Combine(SuitePaths.StartMenuProgramsDir, "QNotch.lnk"));
        SuitePaths.SafeDeleteFile(Path.Combine(SuitePaths.StartMenuProgramsDir, "Prism.lnk"));
        SuitePaths.SafeDeleteFile(Path.Combine(SuitePaths.StartMenuProgramsDir, "DesktopUI Suite.lnk"));
        WindowsIntegrationService.RemoveUninstallRegistryEntries();

        progress?.Report((70, "Removing Dynamic Theme & Everything..."));
        await _processRunner.RunAsync("winget.exe", "uninstall --id 9NBLGGH1ZBKW -e --accept-source-agreements", log, 120_000, ct).ConfigureAwait(false);
        await _processRunner.RunAsync("winget.exe", "uninstall --id voidtools.Everything -e --accept-source-agreements", log, 120_000, ct).ConfigureAwait(false);

        progress?.Report((90, "Restoring Windows Explorer taskbar..."));
        log?.Report("Restoring Windows Explorer taskbar...");
        _processRunner.StopProcessesByNameContains("explorer");
        await Task.Delay(1000, ct).ConfigureAwait(false);
        _processRunner.StartDetached("explorer.exe");

        progress?.Report((100, "Uninstall complete and stock Windows restored."));
        log?.Report("Uninstall complete and stock Windows restored.");
    }
}
