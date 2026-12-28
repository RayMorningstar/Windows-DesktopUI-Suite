using System.IO;
using System.IO.Compression;
using System.Text.Json;
using System.Text.RegularExpressions;
using DesktopUI.Models;

namespace DesktopUI.Services;

public sealed class BackupService
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };
    private static readonly HashSet<string> SkipPrismDirs = new(StringComparer.OrdinalIgnoreCase)
    {
        "tools", "logs", "cache", "code cache", "gpucache", "ebwebview", "native-messaging", "temp", "tmp"
    };

    private readonly WindowsIntegrationService _winIntegration;

    public BackupService(WindowsIntegrationService winIntegration)
    {
        _winIntegration = winIntegration;
    }

    public List<CloudDriveOption> GetDetectedCloudDrives()
    {
        var results = new List<CloudDriveOption>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        void AddDrive(string label, string? path)
        {
            if (string.IsNullOrWhiteSpace(path) || !Directory.Exists(path))
            {
                return;
            }

            string norm = path.TrimEnd('\\');
            if (seen.Add(norm))
            {
                results.Add(new CloudDriveOption
                {
                    Label = label,
                    Path = norm,
                    BackupFolder = Path.Combine(norm, "DesktopUI-Backups")
                });
            }
        }

        AddDrive("Google Drive", @"G:\My Drive");
        AddDrive("Google Drive", Path.Combine(SuitePaths.UserProfile, "Google Drive", "My Drive"));
        AddDrive("Google Drive", Path.Combine(SuitePaths.UserProfile, "Google Drive"));

        foreach (DriveInfo d in DriveInfo.GetDrives().Where(x => x.IsReady))
        {
            try
            {
                if (string.Equals(d.VolumeLabel, "Google Drive", StringComparison.OrdinalIgnoreCase))
                {
                    string myDrive = Path.Combine(d.RootDirectory.FullName, "My Drive");
                    AddDrive("Google Drive", Directory.Exists(myDrive) ? myDrive : d.RootDirectory.FullName);
                }
            }
            catch
            {
                // Ignore inaccessible drives.
            }
        }

        AddDrive("OneDrive", Environment.GetEnvironmentVariable("OneDrive"));
        AddDrive("OneDrive Consumer", Environment.GetEnvironmentVariable("OneDriveConsumer"));
        AddDrive("OneDrive Commercial", Environment.GetEnvironmentVariable("OneDriveCommercial"));

        foreach ((string filter, string prefix) in new[] { ("OneDrive*", "OneDrive"), ("Dropbox*", "Dropbox"), ("Proton Drive*", "Proton Drive") })
        {
            try
            {
                foreach (string dir in Directory.EnumerateDirectories(SuitePaths.UserProfile, filter))
                {
                    AddDrive($"{prefix} ({Path.GetFileName(dir)})", dir);
                }
            }
            catch
            {
                // Ignore inaccessible folders.
            }
        }

        AddDrive("iCloud Drive", Path.Combine(SuitePaths.UserProfile, "iCloudDrive"));
        return results;
    }

    public async Task SaveBackupChoiceAsync(bool enabled, string mode, IEnumerable<string> targets, IProgress<string>? log = null, CancellationToken ct = default)
    {
        SuitePaths.EnsureDirectory(SuitePaths.InstallDir);
        var cfg = new BackupConfiguration
        {
            Enabled = enabled,
            Mode = mode,
            Targets = targets.Distinct(StringComparer.OrdinalIgnoreCase).ToList()
        };

        string json = JsonSerializer.Serialize(cfg, JsonOptions);
        await File.WriteAllTextAsync(SuitePaths.BackupConfigPath, json, ct).ConfigureAwait(false);
        await _winIntegration.SetBackupTaskAsync(enabled, ct).ConfigureAwait(false);

        log?.Report(enabled
            ? $"Backups ENABLED ({mode}): {string.Join("; ", cfg.Targets)}"
            : "Backups DISABLED and scheduled task removed.");
    }

    public async Task RunBackupAsync(
        IProgress<string>? log = null,
        IProgress<(int Percent, string Headline)>? progress = null,
        CancellationToken ct = default)
    {
        if (!File.Exists(SuitePaths.BackupConfigPath))
        {
            log?.Report("backup-config.json not found. Run Configure Cloud Backup first.");
            progress?.Report((100, "No backup configuration found."));
            return;
        }

        string raw = await File.ReadAllTextAsync(SuitePaths.BackupConfigPath, ct).ConfigureAwait(false);
        BackupConfiguration? cfg = JsonSerializer.Deserialize<BackupConfiguration>(raw);
        if (cfg is null || !cfg.Enabled || cfg.Targets.Count == 0)
        {
            log?.Report("Backups are disabled in backup-config.json.");
            progress?.Report((100, "Backups are disabled."));
            return;
        }

        progress?.Report((15, "Staging app configs..."));
        string ts = DateTime.Now.ToString("yyyyMMdd-HHmmss");
        string zipName = $"DesktopUI-Backup-{ts}.zip";
        string tempRoot = Path.Combine(Path.GetTempPath(), $"DesktopUI-Backup-Stage-{ts}");
        string tempZip = Path.Combine(Path.GetTempPath(), zipName);

        try
        {
            SuitePaths.EnsureDirectory(tempRoot);
            SuitePaths.CopyTreeSafe(SuitePaths.MuelleAppDataDir, Path.Combine(tempRoot, "AppData", "Muelle"), msg => log?.Report(msg));

            foreach (string qSrc in new[]
                     {
                         Path.Combine(SuitePaths.UserProfile, ".qnotch"),
                         SuitePaths.QNotchAppDataDir,
                         Path.Combine(SuitePaths.LocalAppData, "QNotch")
                     })
            {
                if (Directory.Exists(qSrc))
                {
                    SuitePaths.CopyTreeSafe(qSrc, Path.Combine(tempRoot, "QNotchConfig", Path.GetFileName(qSrc)), msg => log?.Report(msg));
                }
            }

            SuitePaths.CopyTreeSafe(Path.Combine(SuitePaths.RoamingAppData, "Everything"), Path.Combine(tempRoot, "AppData", "Everything"), msg => log?.Report(msg));

            foreach ((string label, string pSrc) in new[]
                     {
                         ("AppData_Prism", Path.Combine(SuitePaths.RoamingAppData, "Prism")),
                         ("AppData_dev.prism.app", Path.Combine(SuitePaths.RoamingAppData, "dev.prism.app")),
                         ("LocalAppData_Prism", Path.Combine(SuitePaths.LocalAppData, "Prism")),
                         ("LocalAppData_dev.prism.app", Path.Combine(SuitePaths.LocalAppData, "dev.prism.app")),
                         ("Portable_PrismData", Path.Combine(SuitePaths.PrismDir, "data"))
                     })
            {
                if (Directory.Exists(pSrc))
                {
                    CopyPrismTreeFiltered(pSrc, Path.Combine(tempRoot, "PrismConfig", label), sanitizeForRepo: false);
                }
            }

            ExportSanitizedSuiteConfigs(log);

            progress?.Report((55, "Compressing snapshot archive..."));
            string scriptsDst = Path.Combine(tempRoot, "DesktopUI");
            SuitePaths.EnsureDirectory(scriptsDst);
            var skipRootItems = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "QNotch", "backups", ".git", "qnotch-fork", "backup-config.json", "installed-versions.json", ".tokenade", "bin", "obj"
            };

            if (Directory.Exists(SuitePaths.InstallDir))
            {
                foreach (string entry in Directory.EnumerateFileSystemEntries(SuitePaths.InstallDir))
                {
                    ct.ThrowIfCancellationRequested();
                    string name = Path.GetFileName(entry);
                    if (skipRootItems.Contains(name))
                    {
                        continue;
                    }

                    string dstItem = Path.Combine(scriptsDst, name);
                    if (Directory.Exists(entry))
                    {
                        SuitePaths.CopyTreeSafe(entry, dstItem, msg => log?.Report(msg));
                    }
                    else
                    {
                        File.Copy(entry, dstItem, overwrite: true);
                    }
                }
            }

            SuitePaths.SafeDeleteFile(tempZip);
            ZipFile.CreateFromDirectory(tempRoot, tempZip, CompressionLevel.Optimal, includeBaseDirectory: false);

            int totalTargets = Math.Max(1, cfg.Targets.Count);
            int idx = 0;
            foreach (string targetDir in cfg.Targets)
            {
                ct.ThrowIfCancellationRequested();
                idx++;
                SuitePaths.EnsureDirectory(targetDir);
                string destZip = Path.Combine(targetDir, zipName);
                File.Copy(tempZip, destZip, overwrite: true);
                log?.Report($"Created backup: {destZip}");

                List<FileInfo> existing = new DirectoryInfo(targetDir)
                    .GetFiles("DesktopUI-Backup-*.zip")
                    .OrderByDescending(f => f.LastWriteTimeUtc)
                    .ToList();

                foreach (FileInfo old in existing.Skip(5))
                {
                    SuitePaths.SafeDeleteFile(old.FullName);
                }

                int pct = 60 + (int)Math.Round(idx / (double)totalTargets * 38.0);
                progress?.Report((Math.Min(99, pct), $"Saved backup to target {idx}/{totalTargets}"));
            }

            progress?.Report((100, "Backup complete!"));
        }
        finally
        {
            SuitePaths.SafeDeleteDirectory(tempRoot);
            SuitePaths.SafeDeleteFile(tempZip);
        }
    }

    public void ExportSanitizedSuiteConfigs(IProgress<string>? log = null)
    {
        string? repoRoot = new[] { SuitePaths.AppDir, SuitePaths.InstallDir }
            .FirstOrDefault(c => !string.IsNullOrWhiteSpace(c) &&
                                 Directory.Exists(Path.Combine(c, ".git")) &&
                                 Directory.Exists(Path.Combine(c, "configs")));

        if (repoRoot is null)
        {
            return;
        }

        string configsRoot = Path.Combine(repoRoot, "configs");

        if (Directory.Exists(SuitePaths.MuelleAppDataDir))
        {
            string mDst = Path.Combine(configsRoot, "Muelle");
            SuitePaths.EnsureDirectory(mDst);
            foreach (string mf in new[] { "config.json", "launchpad-pins.txt", "config.toml", "settings.json" })
            {
                string src = Path.Combine(SuitePaths.MuelleAppDataDir, mf);
                if (File.Exists(src))
                {
                    ExportSanitizedTextCopy(src, Path.Combine(mDst, mf));
                }
            }

            string mCfg = Path.Combine(mDst, "config.json");
            if (File.Exists(mCfg))
            {
                SanitizeMuelleConfigJson(mCfg);
            }
        }

        if (Directory.Exists(SuitePaths.QNotchAppDataDir))
        {
            string qDst = Path.Combine(configsRoot, "QNotch");
            SuitePaths.EnsureDirectory(qDst);
            foreach (string qf in new[] { "colorpicker.json", "gamemode.json", "general.json", "notifications.json", "timer.json", "weather.json", "windows-presentation.json" })
            {
                string src = Path.Combine(SuitePaths.QNotchAppDataDir, qf);
                if (File.Exists(src))
                {
                    ExportSanitizedTextCopy(src, Path.Combine(qDst, qf));
                }
            }
        }

        string eSrc = Path.Combine(SuitePaths.RoamingAppData, "Everything", "Everything.ini");
        if (File.Exists(eSrc))
        {
            ExportSanitizedTextCopy(eSrc, Path.Combine(configsRoot, "Everything", "Everything.ini"));
        }

        string repoPrismCfg = Path.Combine(configsRoot, "prism");
        SuitePaths.SafeDeleteDirectory(repoPrismCfg);
        foreach (string src in new[]
                 {
                     Path.Combine(SuitePaths.RoamingAppData, "dev.prism.app"),
                     Path.Combine(SuitePaths.RoamingAppData, "Prism"),
                     Path.Combine(SuitePaths.LocalAppData, "dev.prism.app"),
                     Path.Combine(SuitePaths.LocalAppData, "Prism"),
                     Path.Combine(SuitePaths.PrismDir, "data")
                 })
        {
            if (Directory.Exists(src))
            {
                CopyPrismTreeFiltered(src, repoPrismCfg, sanitizeForRepo: true);
            }
        }

        if (Directory.Exists(repoPrismCfg))
        {
            log?.Report(@"Exported sanitized Prism config to configs\prism.");
        }
        log?.Report(@"Synced sanitized app configs into repo configs\.");
    }

    private static void ExportSanitizedTextCopy(string srcFile, string dstFile)
    {
        SuitePaths.EnsureDirectory(Path.GetDirectoryName(dstFile));
        string raw = File.ReadAllText(srcFile);
        string escUser = Regex.Escape(SuitePaths.UserProfile);
        string escUserJson = Regex.Escape(SuitePaths.UserProfile.Replace(@"\", @"\\"));
        string clean = Regex.Replace(raw, escUserJson, "%USERPROFILE%", RegexOptions.IgnoreCase);
        clean = Regex.Replace(clean, escUser, "%USERPROFILE%", RegexOptions.IgnoreCase);
        File.WriteAllText(dstFile, clean);
    }

    private static void SanitizeMuelleConfigJson(string jsonPath)
    {
        try
        {
            using JsonDocument doc = JsonDocument.Parse(File.ReadAllText(jsonPath));
            if (doc.RootElement.ValueKind != JsonValueKind.Object)
            {
                return;
            }

            var dict = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(doc.RootElement.GetRawText());
            if (dict is null)
            {
                return;
            }

            foreach (string prop in new[] { "pinned", "recent", "taskbarPins" })
            {
                if (dict.TryGetValue(prop, out JsonElement el) && el.ValueKind == JsonValueKind.Array)
                {
                    List<string> filtered = el.EnumerateArray()
                        .Where(x => x.ValueKind == JsonValueKind.String)
                        .Select(x => x.GetString() ?? string.Empty)
                        .Where(s => !string.IsNullOrWhiteSpace(s) && !Regex.IsMatch(s, @"(?i)(%USERPROFILE%|c:\\+users\\+)"))
                        .ToList();
                    dict[prop] = JsonSerializer.SerializeToElement(filtered);
                }
            }

            File.WriteAllText(jsonPath, JsonSerializer.Serialize(dict, JsonOptions));
        }
        catch
        {
            // Keep sanitized text copy if JSON schema varies.
        }
    }

    private static void CopyPrismTreeFiltered(string src, string dst, bool sanitizeForRepo)
    {
        if (!Directory.Exists(src))
        {
            return;
        }

        foreach (string dir in Directory.EnumerateDirectories(src))
        {
            string name = Path.GetFileName(dir);
            if (SkipPrismDirs.Contains(name))
            {
                continue;
            }

            CopyPrismTreeFiltered(dir, Path.Combine(dst, name), sanitizeForRepo);
        }

        foreach (string file in Directory.EnumerateFiles(src))
        {
            string name = Path.GetFileName(file);
            if (sanitizeForRepo)
            {
                if (name.Equals("ipc.json", StringComparison.OrdinalIgnoreCase) ||
                    Regex.IsMatch(name, @"\.(db|db-wal|db-shm|sqlite|sqlite3|log)$", RegexOptions.IgnoreCase))
                {
                    continue;
                }
            }

            SuitePaths.EnsureDirectory(dst);
            string target = Path.Combine(dst, name);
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
                    // Skip locked files.
                }
            }
        }
    }
}
