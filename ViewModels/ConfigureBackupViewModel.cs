using System.Collections.ObjectModel;
using DesktopUI.Models;
using DesktopUI.Services;

namespace DesktopUI.ViewModels;

public sealed class BackupTargetItem : ObservableObject
{
    private bool _isChecked;

    public required string DisplayLabel { get; init; }
    public required string TargetFolder { get; init; }

    public bool IsChecked
    {
        get => _isChecked;
        set => SetProperty(ref _isChecked, value);
    }
}

public sealed class ConfigureBackupViewModel : ObservableObject
{
    private readonly BackupService _backupService;
    private bool _useLocalFolder;
    private bool _disableBackups;

    public ConfigureBackupViewModel(BackupService backupService)
    {
        _backupService = backupService;
        List<CloudDriveOption> drives = _backupService.GetDetectedCloudDrives();
        foreach (CloudDriveOption drive in drives)
        {
            CloudTargets.Add(new BackupTargetItem
            {
                DisplayLabel = $"{drive.Label}  ({drive.Path})",
                TargetFolder = drive.BackupFolder,
                IsChecked = true
            });
        }

        _useLocalFolder = drives.Count == 0;
    }

    public ObservableCollection<BackupTargetItem> CloudTargets { get; } = [];
    public string LocalFolderLabel => $"Local folder ({SuitePaths.LocalBackupDir})";
    public bool DestinationsEnabled => !DisableBackups;

    public bool UseLocalFolder
    {
        get => _useLocalFolder;
        set => SetProperty(ref _useLocalFolder, value);
    }

    public bool DisableBackups
    {
        get => _disableBackups;
        set
        {
            if (SetProperty(ref _disableBackups, value))
            {
                if (value)
                {
                    foreach (BackupTargetItem item in CloudTargets)
                    {
                        item.IsChecked = false;
                    }
                    UseLocalFolder = false;
                }
                OnPropertyChanged(nameof(DestinationsEnabled));
            }
        }
    }

    public async Task SaveAsync(IProgress<string>? log = null)
    {
        if (DisableBackups)
        {
            await _backupService.SaveBackupChoiceAsync(false, "disabled", [], log);
            return;
        }

        List<string> selected = CloudTargets
            .Where(t => t.IsChecked)
            .Select(t => t.TargetFolder)
            .ToList();

        if (UseLocalFolder)
        {
            selected.Add(SuitePaths.LocalBackupDir);
        }

        if (selected.Count == 0)
        {
            await _backupService.SaveBackupChoiceAsync(false, "disabled", [], log);
            return;
        }

        string mode = selected.Count == 1 && string.Equals(selected[0], SuitePaths.LocalBackupDir, StringComparison.OrdinalIgnoreCase)
            ? "local"
            : "selected";

        await _backupService.SaveBackupChoiceAsync(true, mode, selected, log);
    }
}
