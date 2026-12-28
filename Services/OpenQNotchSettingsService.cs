using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Automation;

namespace DesktopUI.Services;

public sealed class OpenQNotchSettingsService
{
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    private readonly ProcessRunnerService _processRunner;

    public OpenQNotchSettingsService(ProcessRunnerService processRunner)
    {
        _processRunner = processRunner;
    }

    public async Task ExecuteAsync(CancellationToken ct = default)
    {
        if (Process.GetProcessesByName("QNotch").Length == 0 && File.Exists(SuitePaths.QNotchExe))
        {
            _processRunner.StartDetached(SuitePaths.QNotchExe, "", SuitePaths.QNotchDir);
            await Task.Delay(TimeSpan.FromSeconds(2), ct).ConfigureAwait(false);
        }

        IntPtr hwnd = FindQNotchWindow();
        if (hwnd != IntPtr.Zero)
        {
            _ = SetForegroundWindow(hwnd);
            await Task.Delay(100, ct).ConfigureAwait(false);
        }

        System.Windows.Forms.SendKeys.SendWait("^+q");
        await Task.Delay(300, ct).ConfigureAwait(false);

        bool invoked = false;
        try
        {
            AutomationElement? root = hwnd != IntPtr.Zero
                ? AutomationElement.FromHandle(hwnd)
                : AutomationElement.RootElement;

            if (root is not null)
            {
                var btnCond = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button);
                AutomationElementCollection buttons = root.FindAll(TreeScope.Descendants, btnCond);
                foreach (AutomationElement btn in buttons)
                {
                    string name = btn.Current.Name ?? string.Empty;
                    string aid = btn.Current.AutomationId ?? string.Empty;
                    if (name.Contains("Settings", StringComparison.OrdinalIgnoreCase) ||
                        aid.Contains("Settings", StringComparison.OrdinalIgnoreCase))
                    {
                        if (btn.TryGetCurrentPattern(InvokePattern.Pattern, out object? patternObj) &&
                            patternObj is InvokePattern invokePattern)
                        {
                            invokePattern.Invoke();
                            invoked = true;
                            break;
                        }
                    }
                }
            }
        }
        catch
        {
            // Fall back to standard settings shortcut below.
        }

        if (!invoked)
        {
            System.Windows.Forms.SendKeys.SendWait("^,");
        }
    }

    private static IntPtr FindQNotchWindow()
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows((hWnd, _) =>
        {
            if (!IsWindowVisible(hWnd))
            {
                return true;
            }

            var sb = new StringBuilder(64);
            if (GetWindowText(hWnd, sb, sb.Capacity) > 0)
            {
                string title = sb.ToString();
                if (title == "QNotch" || title == "QNotch pill")
                {
                    found = hWnd;
                    return false;
                }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
