namespace DesktopUI.Models;

public sealed class CloudDriveOption
{
    public required string Label { get; init; }
    public required string Path { get; init; }
    public required string BackupFolder { get; init; }
}

public sealed class BackupConfiguration
{
    public bool Enabled { get; set; }
    public string Mode { get; set; } = "disabled";
    public List<string> Targets { get; set; } = [];
}
