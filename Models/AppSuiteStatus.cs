namespace DesktopUI.Models;

public sealed class AppSuiteStatus
{
    public bool MuelleInstalled { get; init; }
    public bool QNotchInstalled { get; init; }
    public bool DynamicThemeInstalled { get; init; }
    public bool EverythingInstalled { get; init; }
    public bool EverythingServiceRunning { get; init; }
    public bool PrismInstalled { get; init; }
    public string PrismExePath { get; init; } = string.Empty;
}
