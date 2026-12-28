using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Net.Http.Json;
using DesktopUI.Models;

namespace DesktopUI.Services;

public sealed class GitHubSuiteInstallerService
{
    private readonly HttpClient _http;
    private readonly ProcessRunnerService _processRunner;
    private readonly SuiteStatusService _statusService;
    private readonly WindowsIntegrationService _winIntegration;

    public GitHubSuiteInstallerService(
        ProcessRunnerService processRunner,
        SuiteStatusService statusService,
        WindowsIntegrationService winIntegration)
    {
        _processRunner = processRunner;
        _statusService = statusService;
        _winIntegration = winIntegration;

        _http = new HttpClient { Timeout = TimeSpan.FromSeconds(120) };
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("DesktopUI-Manager");
    }

    public async Task EnsureSuiteAssetsAndConfigsAsync(
        bool applyMuelleConfig,
        bool applyQNotchConfig,
        bool applyEverythingConfig,
        bool applyPrismConfig,
        IProgress<string>? log = null,
        CancellationToken ct = default)
    {
        SuitePaths.EnsureDirectory(SuitePaths.InstallDir);
        string localConfigs = Path.Combine(SuitePaths.AppDir, "configs");
        string targetConfigs = SuitePaths.ConfigsDir;

        if (!string.Equals(SuitePaths.CurrentExePath, SuitePaths.InstalledExePath, StringComparison.OrdinalIgnoreCase) &&
            SuitePaths.CurrentExePath.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) &&
            File.Exists(SuitePaths.CurrentExePath))
        {
            try
            {
                File.Copy(SuitePaths.CurrentExePath, SuitePaths.InstalledExePath, overwrite: true);
            }
            catch
            {
                // Ignore if already locked by running instance at destination.
            }
        }

        if (Directory.Exists(localConfigs) &&
            !string.Equals(localConfigs.TrimEnd('\\'), targetConfigs.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
        {
            SuitePaths.CopyTreeSafe(localConfigs, targetConfigs, msg => log?.Report(msg));
        }

        if (!Directory.Exists(targetConfigs))
        {
            log?.Report($"Downloading configs from {SuitePaths.RepoOwner}/{SuitePaths.RepoName}...");
            string archiveZip = Path.Combine(Path.GetTempPath(), "DesktopUI-Suite-main.zip");
            string extractDir = Path.Combine(Path.GetTempPath(), "DesktopUI-Suite-extract");
            try
            {
                await DownloadFileAsync($"https://github.com/{SuitePaths.RepoOwner}/{SuitePaths.RepoName}/archive/refs/heads/main.zip", archiveZip, ct).ConfigureAwait(false);
                SuitePaths.SafeDeleteDirectory(extractDir);
                SuitePaths.EnsureDirectory(extractDir);
                ZipFile.ExtractToDirectory(archiveZip, extractDir, overwriteFiles: true);
                string? root = Directory.EnumerateDirectories(extractDir).FirstOrDefault();
                if (!string.IsNullOrEmpty(root))
                {
                    string dlConfigs = Path.Combine(root, "configs");
                    if (Directory.Exists(dlConfigs))
                    {
                        SuitePaths.CopyTreeSafe(dlConfigs, targetConfigs, msg => log?.Report(msg));
                    }
                }
            }
            finally
            {
                SuitePaths.SafeDeleteFile(archiveZip);
                SuitePaths.SafeDeleteDirectory(extractDir);
            }
        }

        if (applyMuelleConfig)
        {
            string mSrc = Path.Combine(targetConfigs, "Muelle");
            if (Directory.Exists(mSrc))
            {
                SuitePaths.CopyTreeSafe(mSrc, SuitePaths.MuelleAppDataDir, msg => log?.Report(msg));
                log?.Report("Applied default Muelle config.");
            }
        }

        if (applyQNotchConfig)
        {
            string qSrc = Path.Combine(targetConfigs, "QNotch");
            if (Directory.Exists(qSrc))
            {
                SuitePaths.CopyTreeSafe(qSrc, SuitePaths.QNotchAppDataDir, msg => log?.Report(msg));
                log?.Report("Applied default QNotch config.");
            }
        }

        if (applyEverythingConfig)
        {
            string eSrc = Path.Combine(targetConfigs, "Everything");
            if (Directory.Exists(eSrc))
            {
                SuitePaths.CopyTreeSafe(eSrc, Path.Combine(SuitePaths.RoamingAppData, "Everything"), msg => log?.Report(msg));
                log?.Report("Applied default Everything config.");
            }
        }

        if (applyPrismConfig)
        {
            string pSrc = Path.Combine(targetConfigs, "prism");
            if (Directory.Exists(pSrc))
            {
                bool isPortable = File.Exists(Path.Combine(SuitePaths.PrismDir, "portable.txt")) ||
                                  Directory.Exists(Path.Combine(SuitePaths.PrismDir, "data"));
                string pDst = isPortable
                    ? Path.Combine(SuitePaths.PrismDir, "data")
                    : Path.Combine(SuitePaths.RoamingAppData, "dev.prism.app");
                SuitePaths.CopyTreeSafe(pSrc, pDst, msg => log?.Report(msg));
                log?.Report("Applied default Prism config.");
            }
        }
    }

    public async Task<bool> InstallOrUpdateMuelleAsync(IProgress<string>? log = null, CancellationToken ct = default)
    {
        string localVer = _statusService.GetExeSemVer(SuitePaths.MuelleExe);
        string remoteTag = string.Empty;
        string remoteVer = string.Empty;
        string downloadUrl = "https://github.com/crafter-station/Muelle/releases/latest/download/Muelle-Setup.exe";

        log?.Report("Checking latest Muelle release...");
        try
        {
            GitHubReleaseInfo? rel = await _http.GetFromJsonAsync<GitHubReleaseInfo>(
                "https://api.github.com/repos/crafter-station/Muelle/releases/latest", ct).ConfigureAwait(false);

            if (rel is not null)
            {
                remoteTag = rel.TagName ?? string.Empty;
                remoteVer = remoteTag.TrimStart('v', 'V').Trim();
                GitHubReleaseAsset? asset = rel.Assets.FirstOrDefault(a => string.Equals(a.Name, "Muelle-Setup.exe", StringComparison.OrdinalIgnoreCase));
                if (!string.IsNullOrWhiteSpace(asset?.BrowserDownloadUrl))
                {
                    downloadUrl = asset.BrowserDownloadUrl;
                }
            }
        }
        catch (Exception ex)
        {
            log?.Report($"Warning: could not query Muelle release API: {ex.Message}");
        }

        if (!string.IsNullOrWhiteSpace(remoteVer) &&
            !string.IsNullOrWhiteSpace(localVer) &&
            string.Equals(localVer, remoteVer, StringComparison.OrdinalIgnoreCase))
        {
            log?.Report($"Muelle ({remoteTag}) is already up to date â€” skipping download.");
            return false;
        }

        string installer = Path.Combine(Path.GetTempPath(), "Muelle-Setup.exe");
        string tagSuffix = string.IsNullOrWhiteSpace(remoteTag) ? string.Empty : $" ({remoteTag})";
        log?.Report($"Downloading Muelle{tagSuffix}...");
        try
        {
            await DownloadFileAsync(downloadUrl, installer, ct).ConfigureAwait(false);
            double mb = Math.Round(new FileInfo(installer).Length / (1024.0 * 1024.0), 2);
            log?.Report($"Downloaded Muelle-Setup.exe ({mb:0.00} MB). Installing silently...");
            _processRunner.StopProcessesByNameContains("muelle");
            await Task.Delay(1000, ct).ConfigureAwait(false);
            await _processRunner.RunAsync(installer, "/S", log, 60_000, ct).ConfigureAwait(false);
            log?.Report("Muelle installed.");
            return true;
        }
        finally
        {
            SuitePaths.SafeDeleteFile(installer);
        }
    }

    public async Task<bool> InstallOrUpdateQNotchAsync(IProgress<string>? log = null, CancellationToken ct = default)
    {
        string verFile = Path.Combine(SuitePaths.QNotchDir, "version.txt");
        string localVer = _statusService.GetExeSemVer(SuitePaths.QNotchExe);

        log?.Report("Checking latest official QNotch release...");
        GitHubReleaseInfo? rel = await _http.GetFromJsonAsync<GitHubReleaseInfo>(
            "https://api.github.com/repos/Somafet/qnotch/releases/latest", ct).ConfigureAwait(false);

        if (rel is null)
        {
            throw new InvalidOperationException("Failed to fetch Somafet/qnotch release metadata.");
        }

        string remoteTag = rel.TagName ?? string.Empty;
        string remoteVer = remoteTag.TrimStart('v', 'V').Trim();
        GitHubReleaseAsset? asset = rel.Assets.FirstOrDefault(a =>
            string.Equals(a.Name, "QNotch-self-contained.zip", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(a.BrowserDownloadUrl));

        if (asset is null || string.IsNullOrWhiteSpace(asset.BrowserDownloadUrl))
        {
            throw new InvalidOperationException("QNotch-self-contained.zip not found on latest Somafet/qnotch release.");
        }

        if (!string.IsNullOrWhiteSpace(remoteVer) &&
            !string.IsNullOrWhiteSpace(localVer) &&
            string.Equals(localVer, remoteVer, StringComparison.OrdinalIgnoreCase))
        {
            log?.Report($"QNotch ({remoteTag}) is already up to date â€” skipping download.");
            _winIntegration.RegisterQNotchApp(remoteTag);
            return false;
        }

        string tmpZip = Path.Combine(Path.GetTempPath(), "QNotch-self-contained.zip");
        try
        {
            log?.Report($"Downloading official QNotch ({remoteTag})...");
            await DownloadFileAsync(asset.BrowserDownloadUrl, tmpZip, ct).ConfigureAwait(false);
            double mb = Math.Round(new FileInfo(tmpZip).Length / (1024.0 * 1024.0), 2);
            log?.Report($"Downloaded QNotch-self-contained.zip ({mb:0.00} MB). Extracting...");
            _processRunner.StopProcessesByNameContains("QNotch");
            await Task.Delay(1000, ct).ConfigureAwait(false);
            SuitePaths.EnsureDirectory(SuitePaths.QNotchDir);
            ZipFile.ExtractToDirectory(tmpZip, SuitePaths.QNotchDir, overwriteFiles: true);
            await File.WriteAllTextAsync(verFile, $"{remoteTag}-{asset.Id}", ct).ConfigureAwait(false);
            _winIntegration.RegisterQNotchApp(remoteTag);
            log?.Report($"QNotch updated to {remoteTag}.");
            return true;
        }
        finally
        {
            SuitePaths.SafeDeleteFile(tmpZip);
        }
    }

    public async Task<bool> InstallOrUpdatePrismAsync(IProgress<string>? log = null, CancellationToken ct = default)
    {
        string existingExe = _statusService.ResolvePrismExePath();
        string localVer = _statusService.GetExeSemVer(existingExe);
        string verFile = Path.Combine(SuitePaths.PrismDir, "version.txt");
        string localTag = File.Exists(verFile) ? (await File.ReadAllTextAsync(verFile, ct).ConfigureAwait(false)).Trim() : string.Empty;

        log?.Report("Checking latest Prism release...");
        GitHubReleaseInfo? rel = await _http.GetFromJsonAsync<GitHubReleaseInfo>(
            "https://api.github.com/repos/FortoGraphy/prism-download-manager/releases/latest", ct).ConfigureAwait(false);

        if (rel is null)
        {
            log?.Report("Warning: could not fetch FortoGraphy/prism-download-manager release metadata; skipping Prism.");
            return false;
        }

        string remoteTag = rel.TagName ?? string.Empty;
        string remoteVer = remoteTag.TrimStart('v', 'V').Trim();

        if (!string.IsNullOrWhiteSpace(existingExe) &&
            ((!string.IsNullOrWhiteSpace(remoteVer) && !string.IsNullOrWhiteSpace(localVer) && string.Equals(localVer, remoteVer, StringComparison.OrdinalIgnoreCase)) ||
             (!string.IsNullOrWhiteSpace(remoteTag) && string.Equals(localTag, remoteTag, StringComparison.OrdinalIgnoreCase))))
        {
            log?.Report($"Prism ({remoteTag}) is already up to date â€” skipping download.");
            _winIntegration.RegisterPrismApp(remoteTag);
            return false;
        }

        GitHubReleaseAsset? zipAsset = rel.Assets.FirstOrDefault(a =>
            !string.IsNullOrWhiteSpace(a.Name) &&
            a.Name.EndsWith("windows-x64-portable.zip", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(a.BrowserDownloadUrl));

        if (zipAsset is not null && !string.IsNullOrWhiteSpace(zipAsset.BrowserDownloadUrl))
        {
            string tmpZip = Path.Combine(Path.GetTempPath(), "Prism-portable.zip");
            string stageDir = Path.Combine(Path.GetTempPath(), "Prism-stage");
            try
            {
                log?.Report($"Downloading Prism ({remoteTag})...");
                await DownloadFileAsync(zipAsset.BrowserDownloadUrl, tmpZip, ct).ConfigureAwait(false);
                double mb = Math.Round(new FileInfo(tmpZip).Length / (1024.0 * 1024.0), 2);
                log?.Report($"Downloaded {zipAsset.Name} ({mb:0.00} MB). Installing...");
                _processRunner.StopProcessesByNameContains("Prism");
                await Task.Delay(1000, ct).ConfigureAwait(false);
                SuitePaths.SafeDeleteDirectory(stageDir);
                SuitePaths.EnsureDirectory(stageDir);
                ZipFile.ExtractToDirectory(tmpZip, stageDir, overwriteFiles: true);
                SuitePaths.EnsureDirectory(SuitePaths.PrismDir);

                string? nestedExe = Directory.EnumerateFiles(stageDir, "*.exe", SearchOption.AllDirectories).FirstOrDefault();
                string srcRoot = nestedExe is not null ? (Path.GetDirectoryName(nestedExe) ?? stageDir) : stageDir;
                SuitePaths.CopyTreeSafe(srcRoot, SuitePaths.PrismDir, msg => log?.Report(msg));
                await File.WriteAllTextAsync(verFile, remoteTag, ct).ConfigureAwait(false);
                _winIntegration.RegisterPrismApp(remoteTag);
                log?.Report($"Prism updated to {remoteTag}.");
                return true;
            }
            finally
            {
                SuitePaths.SafeDeleteFile(tmpZip);
                SuitePaths.SafeDeleteDirectory(stageDir);
            }
        }

        GitHubReleaseAsset? exeAsset = rel.Assets.FirstOrDefault(a =>
            !string.IsNullOrWhiteSpace(a.Name) &&
            a.Name.EndsWith("x64-setup.exe", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(a.BrowserDownloadUrl));

        if (exeAsset is null || string.IsNullOrWhiteSpace(exeAsset.BrowserDownloadUrl))
        {
            log?.Report("Warning: No Windows x64 asset URL found on latest FortoGraphy/prism-download-manager release; skipping Prism.");
            return false;
        }

        string tmpExe = Path.Combine(Path.GetTempPath(), "Prism-Setup.exe");
        try
        {
            log?.Report($"Downloading Prism installer ({remoteTag})...");
            await DownloadFileAsync(exeAsset.BrowserDownloadUrl, tmpExe, ct).ConfigureAwait(false);
            _processRunner.StopProcessesByNameContains("Prism");
            await Task.Delay(1000, ct).ConfigureAwait(false);
            await _processRunner.RunAsync(tmpExe, "/S", log, 90_000, ct).ConfigureAwait(false);
            _winIntegration.RegisterPrismApp(remoteTag);
            log?.Report($"Prism updated to {remoteTag}.");
            return true;
        }
        finally
        {
            SuitePaths.SafeDeleteFile(tmpExe);
        }
    }

    private async Task DownloadFileAsync(string url, string destinationPath, CancellationToken ct)
    {
        using HttpResponseMessage response = await _http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        await using Stream netStream = await response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        await using FileStream fileStream = File.Create(destinationPath);
        await netStream.CopyToAsync(fileStream, ct).ConfigureAwait(false);
    }
}
