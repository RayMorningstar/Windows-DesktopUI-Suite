using System.Diagnostics;
using System.IO;
using DesktopUI.Models;
using Microsoft.Win32;

namespace DesktopUI.Services;

public sealed class SuiteStatusService
{
    private readonly ProcessRunnerService _processRunner;

    public SuiteStatusService(ProcessRunnerService processRunner)
    {
        _processRunner = processRunner;
    }

    public AppSuiteStatus GetCurrentStatus()
    {
        string programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        string programFilesX86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);

        bool muelleOk = File.Exists(SuitePaths.MuelleExe);
        bool qnotchOk = File.Exists(SuitePaths.QNotchExe);

        bool everythingOk =
            File.Exists(Path.Combine(programFiles, "Everything", "Everything.exe")) ||
            File.Exists(Path.Combine(programFilesX86, "Everything", "Everything.exe")) ||
            IsEverythingOnPath();

        bool everythingServiceRunning = everythingOk && _processRunner.IsServiceRunning("Everything");

        string prismExe = ResolvePrismExePath(programFiles);
        bool prismOk = !string.IsNullOrWhiteSpace(prismExe);
        bool dynamicThemeOk = IsDynamicThemeInstalled();

        return new AppSuiteStatus
        {
            MuelleInstalled = muelleOk,
            QNotchInstalled = qnotchOk,
            DynamicThemeInstalled = dynamicThemeOk,
            EverythingInstalled = everythingOk,
            EverythingServiceRunning = everythingServiceRunning,
            PrismInstalled = prismOk,
            PrismExePath = prismExe
        };
    }

    public string GetExeSemVer(string? exePath)
    {
        if (string.IsNullOrWhiteSpace(exePath) || !File.Exists(exePath))
        {
            return string.Empty;
        }

        try
        {
            FileVersionInfo vi = FileVersionInfo.GetVersionInfo(exePath);
            if (!string.IsNullOrWhiteSpace(vi.FileVersion))
            {
                return $"{vi.FileMajorPart}.{vi.FileMinorPart}.{vi.FileBuildPart}";
            }
        }
        catch
        {
            // Ignore unreadable file metadata.
        }

        return string.Empty;
    }

    public string ResolvePrismExePath(string? programFiles = null)
    {
        programFiles ??= Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        string[] candidates =
        [
            SuitePaths.PrismExe,
            Path.Combine(SuitePaths.PrismDir, "prism-download-manager.exe"),
            Path.Combine(SuitePaths.LocalAppData, "Prism", "Prism.exe"),
            Path.Combine(programFiles, "Prism", "Prism.exe"),
            Path.Combine(programFiles, "Prism Download Manager", "Prism.exe")
        ];

        foreach (string candidate in candidates)
        {
            if (File.Exists(candidate))
            {
                return candidate;
            }
        }

        if (Directory.Exists(SuitePaths.PrismDir))
        {
            string? firstExe = Directory.EnumerateFiles(SuitePaths.PrismDir, "*.exe", SearchOption.TopDirectoryOnly).FirstOrDefault();
            if (!string.IsNullOrEmpty(firstExe))
            {
                return firstExe;
            }
        }

        foreach (RegistryKey root in new[] { Registry.CurrentUser, Registry.LocalMachine })
        {
            try
            {
                using RegistryKey? uninst = root.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall");
                if (uninst is null)
                {
                    continue;
                }

                foreach (string subName in uninst.GetSubKeyNames())
                {
                    using RegistryKey? sub = uninst.OpenSubKey(subName);
                    string? disp = sub?.GetValue("DisplayName")?.ToString();
                    string? loc = sub?.GetValue("InstallLocation")?.ToString();
                    if (!string.IsNullOrWhiteSpace(disp) &&
                        disp.Contains("Prism", StringComparison.OrdinalIgnoreCase) &&
                        !string.IsNullOrWhiteSpace(loc) &&
                        Directory.Exists(loc))
                    {
                        string? exe = Directory.EnumerateFiles(loc, "*.exe", SearchOption.TopDirectoryOnly).FirstOrDefault();
                        if (!string.IsNullOrEmpty(exe))
                        {
                            return exe;
                        }
                    }
                }
            }
            catch
            {
                // Ignore restricted uninstall keys.
            }
        }

        return string.Empty;
    }

    private static bool IsEverythingOnPath()
    {
        string? pathEnv = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrWhiteSpace(pathEnv))
        {
            return false;
        }

        foreach (string dir in pathEnv.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                if (File.Exists(Path.Combine(dir, "Everything.exe")))
                {
                    return true;
                }
            }
            catch
            {
                // Ignore malformed PATH entries.
            }
        }

        return false;
    }

    private static bool IsDynamicThemeInstalled()
    {
        string packagesDir = Path.Combine(SuitePaths.LocalAppData, "Packages");
        if (Directory.Exists(packagesDir))
        {
            try
            {
                if (Directory.EnumerateDirectories(packagesDir, "*DynamicTheme*", SearchOption.TopDirectoryOnly).Any())
                {
                    return true;
                }
            }
            catch
            {
                // Fall back to Store repository registry lookup.
            }
        }

        const string appxReg = @"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages";
        using RegistryKey? key = Registry.CurrentUser.OpenSubKey(appxReg);
        if (key is null)
        {
            return false;
        }

        return key.GetSubKeyNames().Any(n => n.Contains("DynamicTheme", StringComparison.OrdinalIgnoreCase));
    }
}
