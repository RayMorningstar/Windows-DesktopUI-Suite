using System.Windows.Input;

namespace DesktopUI.Models;

public sealed class SuiteActionItem
{
    public required string Key { get; init; }
    public required string Title { get; init; }
    public required string Subtitle { get; init; }
    public required string Glyph { get; init; }
    public required string IconColorHex { get; init; }
    public string Variant { get; init; } = "Default";
    public ICommand? Command { get; init; }
}
