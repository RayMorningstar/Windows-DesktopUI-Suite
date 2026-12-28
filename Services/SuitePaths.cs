using System.IO;

namespace DesktopUI.Services;

public static class SuitePaths
{
    public const string InstallDir = @"C:\Tools\DesktopUI";
    public const string RepoOwner = "RayMorningstar";
    public const string RepoName = "Windows-DesktopUI-Suite";
    public const int DefaultOffsetDips = 28;

    public static string LocalAppData => Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    public static string RoamingAppData => Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
    public static string UserProfile => Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    public static string StartupDir => Environment.GetFolderPath(Environment.SpecialFolder.Startup);
    public static string StartMenuProgramsDir => Path.Combine(RoamingAppData, "Microsoft", "Windows", "Start Menu", "Programs");

    public static string CurrentExePath => Environment.ProcessPath ?? Path.Combine(AppContext.BaseDirectory, "DesktopUI.exe");
    public static string AppDir => Path.GetDirectoryName(CurrentExePath) ?? InstallDir;
    public static string InstalledExePath => Path.Combine(InstallDir, "DesktopUI.exe");
    public static string BackupConfigPath => Path.Combine(InstallDir, "backup-config.json");
    public static string LocalBackupDir => Path.Combine(InstallDir, "backups");
    public static string ConfigsDir => Path.Combine(InstallDir, "configs");
    public static string IconPath => Path.Combine(InstallDir, "assets", "app.ico");

    public static string MuelleDir => Path.Combine(LocalAppData, "Programs", "Muelle");
    public static string MuelleExe => Path.Combine(MuelleDir, "muelle.exe");
    public static string MuelleUninstallExe => Path.Combine(MuelleDir, "uninstall.exe");
    public static string MuelleAppDataDir => Path.Combine(RoamingAppData, "Muelle");

    public static string QNotchDir => Path.Combine(LocalAppData, "Programs", "QNotch");
    public static string QNotchExe => Path.Combine(QNotchDir, "QNotch.exe");
    public static string QNotchAppDataDir => Path.Combine(RoamingAppData, "QNotch");

    public static string PrismDir => Path.Combine(LocalAppData, "Programs", "Prism");
    public static string PrismExe => Path.Combine(PrismDir, "Prism.exe");

    public static void EnsureDirectory(string? path)
    {
        if (string.IsNullOrWhiteSpace(path))
        {
            return;
        }

        if (!Directory.Exists(path))
        {
            Directory.CreateDirectory(path);
        }
    }

    public static void CopyTreeSafe(string? src, string? dst, Action<string>? log = null)
    {
        if (string.IsNullOrWhiteSpace(src) || string.IsNullOrWhiteSpace(dst) || !Directory.Exists(src))
        {
            return;
        }

        EnsureDirectory(dst);

        foreach (string dir in Directory.EnumerateDirectories(src))
        {
            string name = Path.GetFileName(dir);
            CopyTreeSafe(dir, Path.Combine(dst, name), log);
        }

        foreach (string file in Directory.EnumerateFiles(src))
        {
            string target = Path.Combine(dst, Path.GetFileName(file));
            try
            {
                File.Copy(file, target, overwrite: true);
            }
            catch
            {
                try
                {
                    using var inStream = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                    using var outStream = File.Create(target);
                    inStream.CopyTo(outStream);
                }
                catch
                {
                    log?.Invoke($"Warning: skipped locked file {file}");
                }
            }
        }
    }

    public static void SafeDeleteDirectory(string? path)
    {
        if (string.IsNullOrWhiteSpace(path) || !Directory.Exists(path))
        {
            return;
        }

        try
        {
            Directory.Delete(path, recursive: true);
        }
        catch
        {
            // Ignore locked remnants during cleanup.
        }
    }

    public static void SafeDeleteFile(string? path)
    {
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
        {
            return;
        }

        try
        {
            File.Delete(path);
        }
        catch
        {
            // Ignore locked remnants during cleanup.
        }
    }
}
