using System.IO;
using System.Reflection;
using System.Security;
using System.Security.Principal;
using DesktopUI.Models;
using Microsoft.Win32;

namespace DesktopUI.Services;

public sealed class WindowsIntegrationService
{
    private readonly ProcessRunnerService _processRunner;
    private readonly SuiteStatusService _statusService;

    public WindowsIntegrationService(ProcessRunnerService processRunner, SuiteStatusService statusService)
    {
        _processRunner = processRunner;
        _statusService = statusService;
    }

    public static void CreateShortcut(
        string shortcutPath,
        string targetPath,
        string arguments = "",
        string workingDirectory = "",
        string iconLocation = "",
        int windowStyle = 1)
    {
        string? parent = Path.GetDirectoryName(shortcutPath);
        SuitePaths.EnsureDirectory(parent);

        Type? shellType = Type.GetTypeFromProgID("WScript.Shell");
        if (shellType is null)
        {
            return;
        }

        object? shell = Activator.CreateInstance(shellType);
        if (shell is null)
        {
            return;
        }

        object? sc = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, [shortcutPath]);
        if (sc is null)
        {
            return;
        }

        Type scType = sc.GetType();
        scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, sc, [targetPath]);
        if (!string.IsNullOrEmpty(arguments))
        {
            scType.InvokeMember("Arguments", BindingFlags.SetProperty, null, sc, [arguments]);
        }
        if (!string.IsNullOrEmpty(workingDirectory))
        {
            scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, sc, [workingDirectory]);
        }
        if (!string.IsNullOrEmpty(iconLocation))
        {
            scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, sc, [iconLocation]);
        }
        scType.InvokeMember("WindowStyle", BindingFlags.SetProperty, null, sc, [windowStyle]);
        scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
    }

    public void RegisterQNotchApp(string versionTag = "")
    {
        if (!File.Exists(SuitePaths.QNotchExe))
        {
            return;
        }

        SuitePaths.EnsureDirectory(SuitePaths.StartMenuProgramsDir);
        string qLnk = Path.Combine(SuitePaths.StartMenuProgramsDir, "QNotch.lnk");
        string suiteExe = ResolveNativeExePath();

        CreateShortcut(
            qLnk,
            suiteExe,
            "-Action OpenQNotchSettings",
            SuitePaths.InstallDir,
            $"{SuitePaths.QNotchExe},0");

        string ver = _statusService.GetExeSemVer(SuitePaths.QNotchExe);
        if (string.IsNullOrWhiteSpace(ver) && !string.IsNullOrWhiteSpace(versionTag))
        {
            ver = versionTag.TrimStart('v', 'V').Trim();
        }
        if (string.IsNullOrWhiteSpace(ver))
        {
            ver = "0.16.0";
        }

        const string regSubKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\QNotch";
        using RegistryKey key = Registry.CurrentUser.CreateSubKey(regSubKey);
        string uninstallCmd = $"\"{suiteExe}\" -Action Uninstall";

        key.SetValue("DisplayName", "QNotch");
        key.SetValue("DisplayVersion", ver);
        key.SetValue("Publisher", "Somafet");
        key.SetValue("InstallLocation", SuitePaths.QNotchDir);
        key.SetValue("DisplayIcon", SuitePaths.QNotchExe);
        key.SetValue("UninstallString", uninstallCmd);
        key.SetValue("NoModify", 1, RegistryValueKind.DWord);
        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
    }

    public void RegisterPrismApp(string versionTag = "")
    {
        string exe = _statusService.ResolvePrismExePath();
        if (string.IsNullOrWhiteSpace(exe))
        {
            return;
        }

        SuitePaths.EnsureDirectory(SuitePaths.StartMenuProgramsDir);
        string pLnk = Path.Combine(SuitePaths.StartMenuProgramsDir, "Prism.lnk");
        string dir = Path.GetDirectoryName(exe) ?? SuitePaths.PrismDir;

        CreateShortcut(pLnk, exe, "", dir, $"{exe},0");

        string ver = _statusService.GetExeSemVer(exe);
        if (string.IsNullOrWhiteSpace(ver) && !string.IsNullOrWhiteSpace(versionTag))
        {
            ver = versionTag.TrimStart('v', 'V').Trim();
        }
        if (string.IsNullOrWhiteSpace(ver))
        {
            ver = "1.4.4";
        }

        const string regSubKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Prism";
        using RegistryKey key = Registry.CurrentUser.CreateSubKey(regSubKey);
        string uninstallCmd = $"powershell.exe -NoProfile -Command \"Stop-Process -Name '*Prism*' -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath '{dir}' -Recurse -Force -ErrorAction SilentlyContinue\"";

        key.SetValue("DisplayName", "Prism Download Manager");
        key.SetValue("DisplayVersion", ver);
        key.SetValue("Publisher", "FortoGraphy");
        key.SetValue("InstallLocation", dir);
        key.SetValue("DisplayIcon", exe);
        key.SetValue("UninstallString", uninstallCmd);
        key.SetValue("NoModify", 1, RegistryValueKind.DWord);
        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
    }

    public async Task RegisterDesktopTasksAsync(IProgress<string>? log = null, CancellationToken ct = default)
    {
        AppSuiteStatus status = _statusService.GetCurrentStatus();
        string suiteExe = ResolveNativeExePath();
        string offsetLnk = Path.Combine(SuitePaths.StartupDir, "QNotch-Offset.lnk");

        if (status.MuelleInstalled && status.QNotchInstalled)
        {
            CreateShortcut(
                offsetLnk,
                suiteExe,
                "-Action Offset",
                SuitePaths.InstallDir,
                "",
                windowStyle: 7);
        }
        else
        {
            SuitePaths.SafeDeleteFile(offsetLnk);
            _processRunner.StopSelfActionProcesses("Offset");
        }

        await UnregisterScheduledTaskAsync("SyncMuelleOnAntigravity", ct).ConfigureAwait(false);

        if (status.MuelleInstalled)
        {
            await RegisterLogonTaskAsync(
                "SyncDesktopUIOnAILaunch",
                suiteExe,
                "-Action SyncAI",
                "Waits for any desktop AI client launch at logon and restarts Muelle + QNotch.",
                unlimitedRuntime: true,
                ct).ConfigureAwait(false);
        }
        else
        {
            await UnregisterScheduledTaskAsync("SyncDesktopUIOnAILaunch", ct).ConfigureAwait(false);
        }

        if (status.MuelleInstalled || status.QNotchInstalled)
        {
            await RegisterLogonTaskAsync(
                "StartDesktopUIOnLogon",
                suiteExe,
                "-Action Restart",
                "Silently launches Muelle, QNotch, and the 28px Offset watcher at user logon.",
                unlimitedRuntime: false,
                ct).ConfigureAwait(false);
        }
        else
        {
            await UnregisterScheduledTaskAsync("StartDesktopUIOnLogon", ct).ConfigureAwait(false);
        }

        SuitePaths.EnsureDirectory(SuitePaths.StartMenuProgramsDir);
        string suiteLnk = Path.Combine(SuitePaths.StartMenuProgramsDir, "DesktopUI Suite.lnk");
        string iconLoc = File.Exists(SuitePaths.IconPath) ? $"{SuitePaths.IconPath},0" : $"{suiteExe},0";
        CreateShortcut(suiteLnk, suiteExe, "", SuitePaths.InstallDir, iconLoc);

        log?.Report("Updated logon tasks & Start Menu shortcuts.");
    }

    public async Task SetBackupTaskAsync(bool enable, CancellationToken ct = default)
    {
        await UnregisterScheduledTaskAsync("BackupDesktopUIToGoogleDrive", ct).ConfigureAwait(false);
        if (!enable)
        {
            await UnregisterScheduledTaskAsync("BackupDesktopUIToCloud", ct).ConfigureAwait(false);
            return;
        }

        string userId = SecurityElement.Escape(WindowsIdentity.GetCurrent().Name);
        string suiteExe = SecurityElement.Escape(ResolveNativeExePath());
        string workDir = SecurityElement.Escape(SuitePaths.InstallDir);

        string xml = $"""
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Silently backs up DesktopUI configs and scripts weekly.</Description>
  </RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-01-04T14:00:00</StartBoundary>
      <Enabled>true</Enabled>
      <ScheduleByWeek>
        <DaysOfWeek>
          <Sunday />
        </DaysOfWeek>
        <WeeksInterval>1</WeeksInterval>
      </ScheduleByWeek>
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>{userId}</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>{suiteExe}</Command>
      <Arguments>-Action Backup</Arguments>
      <WorkingDirectory>{workDir}</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
""";

        string tempXml = Path.Combine(Path.GetTempPath(), "DesktopUI-BackupTask.xml");
        try
        {
            await File.WriteAllTextAsync(tempXml, xml, ct).ConfigureAwait(false);
            await _processRunner.RunAsync("schtasks.exe", $"/Create /TN \"BackupDesktopUIToCloud\" /XML \"{tempXml}\" /F", null, 30_000, ct).ConfigureAwait(false);
        }
        finally
        {
            SuitePaths.SafeDeleteFile(tempXml);
        }
    }

    public async Task UnregisterScheduledTaskAsync(string taskName, CancellationToken ct = default)
    {
        await _processRunner.RunAsync("schtasks.exe", $"/Delete /TN \"{taskName}\" /F", null, 15_000, ct).ConfigureAwait(false);
    }

    private async Task RegisterLogonTaskAsync(
        string taskName,
        string command,
        string arguments,
        string description,
        bool unlimitedRuntime,
        CancellationToken ct)
    {
        string userId = SecurityElement.Escape(WindowsIdentity.GetCurrent().Name);
        string escCmd = SecurityElement.Escape(command);
        string escArgs = SecurityElement.Escape(arguments);
        string escDir = SecurityElement.Escape(SuitePaths.InstallDir);
        string escDesc = SecurityElement.Escape(description);
        string execLimit = unlimitedRuntime ? "<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>" : string.Empty;

        string xml = $"""
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>{escDesc}</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>{userId}</UserId>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>{userId}</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    {execLimit}
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>{escCmd}</Command>
      <Arguments>{escArgs}</Arguments>
      <WorkingDirectory>{escDir}</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
""";

        string tempXml = Path.Combine(Path.GetTempPath(), $"DesktopUI-{taskName}.xml");
        try
        {
            await File.WriteAllTextAsync(tempXml, xml, ct).ConfigureAwait(false);
            await _processRunner.RunAsync("schtasks.exe", $"/Create /TN \"{taskName}\" /XML \"{tempXml}\" /F", null, 30_000, ct).ConfigureAwait(false);
        }
        finally
        {
            SuitePaths.SafeDeleteFile(tempXml);
        }
    }

    public static string ResolveNativeExePath()
    {
        if (File.Exists(SuitePaths.InstalledExePath))
        {
            return SuitePaths.InstalledExePath;
        }

        return SuitePaths.CurrentExePath;
    }

    public static void RemoveUninstallRegistryEntries()
    {
        foreach (string name in new[] { "QNotch", "Prism" })
        {
            try
            {
                Registry.CurrentUser.DeleteSubKeyTree($@"Software\Microsoft\Windows\CurrentVersion\Uninstall\{name}", throwOnMissingSubKey: false);
            }
            catch
            {
                // Ignore missing subkey.
            }
        }
    }
}
