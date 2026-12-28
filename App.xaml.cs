using System.Windows;
using DesktopUI.Models;
using DesktopUI.Services;
using DesktopUI.ViewModels;
using DesktopUI.Views;
using Wpf.Ui.Appearance;

namespace DesktopUI;

public partial class App : System.Windows.Application
{
    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        ApplicationThemeManager.Apply(ApplicationTheme.Dark);

        var processRunner = new ProcessRunnerService();
        var statusService = new SuiteStatusService(processRunner);
        var winIntegration = new WindowsIntegrationService(processRunner, statusService);
        var installer = new GitHubSuiteInstallerService(processRunner, statusService, winIntegration);
        var orchestrator = new SuiteOrchestratorService(processRunner, statusService, installer, winIntegration);
        var backupService = new BackupService(winIntegration);

        string action = ParseActionArg(e.Args);
        if (!string.IsNullOrEmpty(action))
        {
            await RunHeadlessActionAsync(action, orchestrator, backupService, processRunner);
            Shutdown();
            return;
        }

        var viewModel = new MainViewModel(statusService, orchestrator, backupService, processRunner);
        var window = new MainWindow { DataContext = viewModel };

        viewModel.RequestSelectiveSetup = () =>
        {
            var dlgVm = new SelectiveSetupViewModel();
            var dlg = new SelectiveSetupWindow
            {
                Owner = window,
                DataContext = dlgVm
            };
            return dlg.ShowDialog() == true ? dlgVm.ToOptions() : null;
        };

        viewModel.RequestConfigureBackup = async () =>
        {
            var dlgVm = new ConfigureBackupViewModel(backupService);
            var dlg = new ConfigureBackupWindow
            {
                Owner = window,
                DataContext = dlgVm
            };
            if (dlg.ShowDialog() == true)
            {
                await dlgVm.SaveAsync(new Progress<string>(msg => viewModel.AppendLog(msg)));
            }
        };

        viewModel.RequestConfirmQuestion = (message, title) =>
            System.Windows.MessageBox.Show(window, message, title, MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes;

        viewModel.RequestConfirmWarning = (message, title) =>
            System.Windows.MessageBox.Show(window, message, title, MessageBoxButton.YesNo, MessageBoxImage.Warning) == MessageBoxResult.Yes;

        viewModel.RequestCloseWindow = () => window.Close();

        MainWindow = window;
        window.Show();
    }

    private static string ParseActionArg(string[] args)
    {
        for (int i = 0; i < args.Length; i++)
        {
            string arg = args[i];
            if ((arg.Equals("-Action", StringComparison.OrdinalIgnoreCase) ||
                 arg.Equals("--action", StringComparison.OrdinalIgnoreCase)) &&
                i + 1 < args.Length)
            {
                return args[i + 1].Trim();
            }
        }

        return string.Empty;
    }

    private static async Task RunHeadlessActionAsync(
        string action,
        SuiteOrchestratorService orchestrator,
        BackupService backupService,
        ProcessRunnerService processRunner)
    {
        switch (action.ToLowerInvariant())
        {
            case "setup":
                await orchestrator.SetupAsync(new SelectiveSetupOptions());
                break;

            case "restart":
                await orchestrator.RestartAsync(silent: true);
                break;

            case "update":
                await orchestrator.UpdateAsync();
                break;

            case "backup":
                await backupService.RunBackupAsync();
                break;

            case "uninstall":
                await orchestrator.UninstallAsync();
                break;

            case "offset":
                QNotchOffsetWatcherService.Run(SuitePaths.DefaultOffsetDips);
                break;

            case "syncai":
                await new SyncAiWatcherService(orchestrator).RunAsync();
                break;

            case "openqnotchsettings":
                await new OpenQNotchSettingsService(processRunner).ExecuteAsync();
                break;

            case "configurebackup":
                var dlgVm = new ConfigureBackupViewModel(backupService);
                var dlg = new ConfigureBackupWindow { DataContext = dlgVm, WindowStartupLocation = WindowStartupLocation.CenterScreen };
                if (dlg.ShowDialog() == true)
                {
                    await dlgVm.SaveAsync();
                }
                break;
        }
    }
}
