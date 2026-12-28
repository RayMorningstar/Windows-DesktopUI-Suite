using System.Windows.Input;
using DesktopUI.Models;

namespace DesktopUI.ViewModels;

public sealed class SelectiveSetupViewModel : ObservableObject
{
    private bool _installMuelle = true;
    private bool _installQNotch = true;
    private bool _installDynamicTheme = true;
    private bool _installEverything = true;
    private bool _installPrism = true;

    public SelectiveSetupViewModel()
    {
        SelectAllCommand = new RelayCommand(_ => SetAll(true));
        DeselectAllCommand = new RelayCommand(_ => SetAll(false));
    }

    public ICommand SelectAllCommand { get; }
    public ICommand DeselectAllCommand { get; }

    public bool InstallMuelle
    {
        get => _installMuelle;
        set => SetProperty(ref _installMuelle, value);
    }

    public bool InstallQNotch
    {
        get => _installQNotch;
        set => SetProperty(ref _installQNotch, value);
    }

    public bool InstallDynamicTheme
    {
        get => _installDynamicTheme;
        set => SetProperty(ref _installDynamicTheme, value);
    }

    public bool InstallEverything
    {
        get => _installEverything;
        set => SetProperty(ref _installEverything, value);
    }

    public bool InstallPrism
    {
        get => _installPrism;
        set => SetProperty(ref _installPrism, value);
    }

    public SelectiveSetupOptions ToOptions() => new()
    {
        InstallMuelle = InstallMuelle,
        InstallQNotch = InstallQNotch,
        InstallDynamicTheme = InstallDynamicTheme,
        InstallEverything = InstallEverything,
        InstallPrism = InstallPrism
    };

    private void SetAll(bool value)
    {
        InstallMuelle = value;
        InstallQNotch = value;
        InstallDynamicTheme = value;
        InstallEverything = value;
        InstallPrism = value;
    }
}
