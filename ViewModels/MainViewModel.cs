using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Input;
using DesktopUI.Models;
using DesktopUI.Services;

namespace DesktopUI.ViewModels;

public sealed class MainViewModel : ObservableObject
{
    private readonly SuiteStatusService _statusService;
    private readonly SuiteOrchestratorService _orchestrator;
    private readonly BackupService _backupService;
    private readonly ProcessRunnerService _processRunner;
    private readonly StringBuilder _logBuilder = new();

    private AppSuiteStatus _status = new();
    private string _statusHeadline = "Ready";
    private string _percentText = string.Empty;
    private double _progressValue;
    private bool _showDetails;
    private bool _isBusy;
    private string _logText = string.Empty;

    public MainViewModel(
        SuiteStatusService statusService,
        SuiteOrchestratorService orchestrator,
        BackupService backupService,
        ProcessRunnerService processRunner)
    {
        _statusService = statusService;
        _orchestrator = orchestrator;
        _backupService = backupService;
        _processRunner = processRunner;

        SetupCommand = new RelayCommand(_ => _ = ExecuteSetupFlowAsync(), _ => !IsBusy);
        RestartCommand = new RelayCommand(_ => _ = RunTaskAsync("Restart Muelle & QNotch", (log, prog) => _orchestrator.RestartAsync(false, log, prog), refreshBadges: false), _ => !IsBusy);
        UpdateCommand = new RelayCommand(_ => _ = RunTaskAsync("Update Installed Apps", (log, prog) => _orchestrator.UpdateAsync(log, prog), refreshBadges: true), _ => !IsBusy);
        ConfigureBackupCommand = new RelayCommand(_ => _ = ExecuteConfigureBackupAsync(), _ => !IsBusy);
        BackupCommand = new RelayCommand(_ => _ = RunTaskAsync("Run Backup", (log, prog) => _backupService.RunBackupAsync(log, prog), refreshBadges: false), _ => !IsBusy);
        UninstallCommand = new RelayCommand(_ => _ = ExecuteUninstallFlowAsync(), _ => !IsBusy);
        ToggleDetailsCommand = new RelayCommand(_ => ShowDetails = !ShowDetails);
        RefreshStatusCommand = new RelayCommand(_ => RefreshStatus());

        RefreshStatus();
        AppendLog("DesktopUI Suite Manager ready.");
        if (_status.EverythingInstalled)
        {
            string svcState = _status.EverythingServiceRunning ? "running" : "stopped";
            AppendLog($"Voidtools Everything service detected ({svcState}).");
        }
    }

    public Func<SelectiveSetupOptions?>? RequestSelectiveSetup { get; set; }
    public Func<Task>? RequestConfigureBackup { get; set; }
    public Func<string, string, bool>? RequestConfirmQuestion { get; set; }
    public Func<string, string, bool>? RequestConfirmWarning { get; set; }
    public Action? RequestCloseWindow { get; set; }

    public ICommand SetupCommand { get; }
    public ICommand RestartCommand { get; }
    public ICommand UpdateCommand { get; }
    public ICommand ConfigureBackupCommand { get; }
    public ICommand BackupCommand { get; }
    public ICommand UninstallCommand { get; }
    public ICommand ToggleDetailsCommand { get; }
    public ICommand RefreshStatusCommand { get; }

    public string MuelleBadgeText => FormatBadge(_status.MuelleInstalled);
    public bool MuelleInstalled => _status.MuelleInstalled;

    public string QNotchBadgeText => FormatBadge(_status.QNotchInstalled);
    public bool QNotchInstalled => _status.QNotchInstalled;

    public string DynamicThemeBadgeText => FormatBadge(_status.DynamicThemeInstalled);
    public bool DynamicThemeInstalled => _status.DynamicThemeInstalled;

    public string EverythingBadgeText => FormatBadge(_status.EverythingInstalled);
    public bool EverythingInstalled => _status.EverythingInstalled;

    public string PrismBadgeText => FormatBadge(_status.PrismInstalled);
    public bool PrismInstalled => _status.PrismInstalled;

    public bool IsBusy
    {
        get => _isBusy;
        private set
        {
            if (SetProperty(ref _isBusy, value))
            {
                OnPropertyChanged(nameof(IsNotBusy));
                CommandManager.InvalidateRequerySuggested();
            }
        }
    }

    public bool IsNotBusy => !IsBusy;

    public string StatusHeadline
    {
        get => _statusHeadline;
        set => SetProperty(ref _statusHeadline, value);
    }

    public string PercentText
    {
        get => _percentText;
        set => SetProperty(ref _percentText, value);
    }

    public double ProgressValue
    {
        get => _progressValue;
        set => SetProperty(ref _progressValue, value);
    }

    public bool ShowDetails
    {
        get => _showDetails;
        set
        {
            if (SetProperty(ref _showDetails, value))
            {
                OnPropertyChanged(nameof(DetailsToggleLabel));
                OnPropertyChanged(nameof(DetailsVisibility));
            }
        }
    }

    public string DetailsToggleLabel => ShowDetails ? "Hide details \u25B4" : "Show details \u25BE";
    public Visibility DetailsVisibility => ShowDetails ? Visibility.Visible : Visibility.Collapsed;

    public string LogText
    {
        get => _logText;
        private set => SetProperty(ref _logText, value);
    }

    public void RefreshStatus()
    {
        _status = _statusService.GetCurrentStatus();
        OnPropertyChanged(nameof(MuelleBadgeText));
        OnPropertyChanged(nameof(MuelleInstalled));
        OnPropertyChanged(nameof(QNotchBadgeText));
        OnPropertyChanged(nameof(QNotchInstalled));
        OnPropertyChanged(nameof(DynamicThemeBadgeText));
        OnPropertyChanged(nameof(DynamicThemeInstalled));
        OnPropertyChanged(nameof(EverythingBadgeText));
        OnPropertyChanged(nameof(EverythingInstalled));
        OnPropertyChanged(nameof(PrismBadgeText));
        OnPropertyChanged(nameof(PrismInstalled));
    }

    public void AppendLog(string line)
    {
        if (_logBuilder.Length > 0)
        {
            _logBuilder.AppendLine();
        }
        _logBuilder.Append(line);
        LogText = _logBuilder.ToString();
    }

    private async Task ExecuteSetupFlowAsync()
    {
        SelectiveSetupOptions? options = RequestSelectiveSetup?.Invoke();
        if (options is null)
        {
            return;
        }

        if (options.SelectedCount == 0)
        {
            AppendLog("No apps selected for installation.");
            return;
        }

        AppSuiteStatus st = _statusService.GetCurrentStatus();
        var existing = new List<string>();
        if (options.InstallMuelle && st.MuelleInstalled) existing.Add("Muelle");
        if (options.InstallQNotch && st.QNotchInstalled) existing.Add("QNotch");
        if (options.InstallPrism && st.PrismInstalled) existing.Add("Prism");

        if (existing.Count > 0 && RequestConfirmQuestion is not null)
        {
            string names = string.Join(", ", existing);
            bool overwrite = RequestConfirmQuestion(
                $"{names} is already installed. Would you like to overwrite its current settings with the recommended DesktopUI Suite configuration?",
                "Existing Settings Found");

            if (overwrite)
            {
                options.OverwriteExistingMuelle = options.InstallMuelle && st.MuelleInstalled;
                options.OverwriteExistingQNotch = options.InstallQNotch && st.QNotchInstalled;
                options.OverwriteExistingPrism = options.InstallPrism && st.PrismInstalled;
            }
        }

        bool succeeded = await RunTaskAsync(
            "First-Time Install & Setup",
            (log, prog) => _orchestrator.SetupAsync(options, log, prog),
            refreshBadges: true);

        if (!succeeded)
        {
            return;
        }

        if (RequestConfigureBackup is not null)
        {
            await RequestConfigureBackup();
        }

        TryOfferExternalInstallerCleanup();
    }

    private async Task ExecuteConfigureBackupAsync()
    {
        if (RequestConfigureBackup is not null)
        {
            await RequestConfigureBackup();
        }
    }

    private async Task ExecuteUninstallFlowAsync()
    {
        bool confirmed = RequestConfirmWarning?.Invoke(
            "Uninstall Muelle, QNotch, Dynamic Theme, Everything, and Prism, remove scheduled tasks, and restore the native Windows taskbar?",
            "Confirm Uninstall") ?? false;

        if (!confirmed)
        {
            return;
        }

        await RunTaskAsync("Uninstall & Restore Stock Windows", (log, prog) => _orchestrator.UninstallAsync(log, prog), refreshBadges: true);
    }

    private async Task<bool> RunTaskAsync(
        string label,
        Func<IProgress<string>, IProgress<(int Percent, string Headline)>, Task> work,
        bool refreshBadges)
    {
        IsBusy = true;
        ProgressValue = 5;
        PercentText = "5%";
        StatusHeadline = $"{label}...";
        AppendLog($"--- {label} ---");

        var logProgress = new Progress<string>(msg => AppendLog(msg));
        var barProgress = new Progress<(int Percent, string Headline)>(update =>
        {
            int pct = Math.Clamp(update.Percent, 0, 100);
            ProgressValue = pct;
            PercentText = $"{pct}%";
            if (!string.IsNullOrWhiteSpace(update.Headline))
            {
                StatusHeadline = update.Headline;
            }
        });

        try
        {
            await work(logProgress, barProgress);
            ProgressValue = 100;
            PercentText = "100%";
            if (string.Equals(StatusHeadline, $"{label}...", StringComparison.Ordinal))
            {
                StatusHeadline = "Done!";
            }
            return true;
        }
        catch (Exception ex)
        {
            AppendLog($"ERROR: {ex.Message}");
            StatusHeadline = $"Error: {ex.Message}";
            ProgressValue = 100;
            PercentText = "100%";
            return false;
        }
        finally
        {
            IsBusy = false;
            if (refreshBadges)
            {
                RefreshStatus();
            }
        }
    }

    private void TryOfferExternalInstallerCleanup()
    {
        try
        {
            string exeNow = SuitePaths.CurrentExePath;
            string exeParent = (Path.GetDirectoryName(exeNow) ?? string.Empty).TrimEnd('\\');
            if (!exeNow.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(exeParent, SuitePaths.InstallDir.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            {
                return;
            }

            string parentName = Path.GetFileName(exeParent);
            bool deleteConfirmed = RequestConfirmQuestion?.Invoke(
                $"Setup complete! Would you like to remove the temporary executable from your {parentName} folder?",
                "Clean Up Temporary Installer") ?? false;

            if (!deleteConfirmed)
            {
                return;
            }

            SuitePaths.EnsureDirectory(SuitePaths.InstallDir);
            if (!File.Exists(SuitePaths.InstalledExePath))
            {
                File.Copy(exeNow, SuitePaths.InstalledExePath, overwrite: true);
            }

            if (File.Exists(SuitePaths.InstalledExePath))
            {
                _processRunner.StartDetached("cmd.exe", $"/c ping 127.0.0.1 -n 3 > nul & del /f /q \"{exeNow}\"");
                RequestCloseWindow?.Invoke();
            }
        }
        catch
        {
            // Ignore cleanup errors on exit.
        }
    }

    private static string FormatBadge(bool installed)
        => installed ? "\u2713 Installed" : "\u2022 Not Installed";
}
