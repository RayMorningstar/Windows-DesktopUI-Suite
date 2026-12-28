namespace DesktopUI.Models;

public sealed class SelectiveSetupOptions
{
    public bool InstallMuelle { get; set; } = true;
    public bool InstallQNotch { get; set; } = true;
    public bool InstallDynamicTheme { get; set; } = true;
    public bool InstallEverything { get; set; } = true;
    public bool InstallPrism { get; set; } = true;

    public bool OverwriteExistingMuelle { get; set; }
    public bool OverwriteExistingQNotch { get; set; }
    public bool OverwriteExistingPrism { get; set; }

    public int SelectedCount =>
        (InstallMuelle ? 1 : 0) +
        (InstallQNotch ? 1 : 0) +
        (InstallDynamicTheme ? 1 : 0) +
        (InstallEverything ? 1 : 0) +
        (InstallPrism ? 1 : 0);
}
