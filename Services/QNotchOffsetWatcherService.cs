using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace DesktopUI.Services;

public sealed class QNotchOffsetWatcherService
{
    private const int SwHide = 0;
    private const int MonitorDefaultToNearest = 2;
    private const uint EventObjectLocationChange = 0x800B;
    private const uint WinEventOutOfContext = 0x0000;
    private const uint SwpNoSize = 0x0001;
    private const uint SwpNoActivate = 0x0010;
    private static readonly IntPtr HwndTopmost = new(-1);
    private static readonly IntPtr DpiAwarenessContextPerMonitorAwareV2 = new(-4);

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    private delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left; public int Top; public int Right; public int Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo { public int cbSize; public Rect rcMonitor; public Rect rcWork; public uint dwFlags; }

    [DllImport("kernel32.dll")] private static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out Rect lpRect);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);
    [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MonitorInfo lpmi);
    [DllImport("user32.dll")] private static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);
    [DllImport("user32.dll")] private static extern bool UnhookWinEvent(IntPtr hWinEventHook);

    private readonly int _defaultOffsetDips;
    private readonly List<IntPtr> _trackedHwnds = [];
    private readonly WinEventDelegate _winEventProc;
    private IntPtr _hook = IntPtr.Zero;
    private Process? _hookedProc;
    private IntPtr _muelleBarHwnd = IntPtr.Zero;
    private int _lastMuelleSearchTick;

    private QNotchOffsetWatcherService(int defaultOffsetDips)
    {
        _defaultOffsetDips = defaultOffsetDips;
        _winEventProc = OnWinEvent;
    }

    public static void Run(int defaultOffsetDips = SuitePaths.DefaultOffsetDips)
    {
        IntPtr consoleHwnd = GetConsoleWindow();
        if (consoleHwnd != IntPtr.Zero)
        {
            ShowWindow(consoleHwnd, SwHide);
        }

        try
        {
            if (!SetProcessDpiAwarenessContext(DpiAwarenessContextPerMonitorAwareV2))
            {
                SetProcessDPIAware();
            }
        }
        catch
        {
            try { SetProcessDPIAware(); } catch { }
        }

        using var mutex = new Mutex(true, @"Local\QNotchOffsetWatcher_SingleInstance", out bool createdNew);
        try
        {
            if (!createdNew)
            {
                bool acquired;
                try { acquired = mutex.WaitOne(0); }
                catch (AbandonedMutexException) { acquired = true; }
                if (!acquired)
                {
                    return;
                }
            }

            new QNotchOffsetWatcherService(defaultOffsetDips).StartLoop();
        }
        finally
        {
            try { mutex.ReleaseMutex(); } catch { }
        }
    }

    private void StartLoop()
    {
        using var timer = new System.Windows.Forms.Timer { Interval = 500 };
        timer.Tick += (_, _) => Tick(timer);
        Tick(timer);
        timer.Start();
        System.Windows.Forms.Application.Run();
        timer.Stop();
        Unhook();
    }

    private void Tick(System.Windows.Forms.Timer timer)
    {
        if (_hookedProc is not null)
        {
            bool exited;
            try { exited = _hookedProc.HasExited; }
            catch { exited = true; }
            if (exited)
            {
                Unhook();
            }
        }

        if (_hookedProc is null)
        {
            Process[] procs = Process.GetProcessesByName("QNotch");
            if (procs.Length > 0)
            {
                _hookedProc = procs[0];
                for (int i = 1; i < procs.Length; i++)
                {
                    procs[i].Dispose();
                }

                _hook = SetWinEventHook(
                    EventObjectLocationChange,
                    EventObjectLocationChange,
                    IntPtr.Zero,
                    _winEventProc,
                    (uint)_hookedProc.Id,
                    0,
                    WinEventOutOfContext);

                timer.Interval = 500;
                RefreshWindows();
            }
            else
            {
                timer.Interval = 1000;
                return;
            }
        }

        bool needRefresh = _trackedHwnds.Count == 0 ||
                           _trackedHwnds.Any(h => !IsWindow(h) || !IsWindowVisible(h));

        if (needRefresh)
        {
            RefreshWindows();
        }

        foreach (IntPtr hwnd in _trackedHwnds)
        {
            ShiftIfAboveOffset(hwnd);
        }
    }

    private void Unhook()
    {
        if (_hook != IntPtr.Zero)
        {
            UnhookWinEvent(_hook);
            _hook = IntPtr.Zero;
        }

        _hookedProc?.Dispose();
        _hookedProc = null;
        _trackedHwnds.Clear();
    }

    private void RefreshWindows()
    {
        _trackedHwnds.Clear();
        if (_hookedProc is null)
        {
            return;
        }

        uint targetPid = (uint)_hookedProc.Id;
        EnumWindows((hWnd, _) =>
        {
            GetWindowThreadProcessId(hWnd, out uint pid);
            if (pid == targetPid && IsTargetNotchWindow(hWnd))
            {
                _trackedHwnds.Add(hWnd);
            }
            return true;
        }, IntPtr.Zero);
    }

    private static bool IsTargetNotchWindow(IntPtr hWnd)
    {
        if (!IsWindowVisible(hWnd))
        {
            return false;
        }

        var sb = new StringBuilder(64);
        if (GetWindowText(hWnd, sb, sb.Capacity) <= 0)
        {
            return false;
        }

        string title = sb.ToString();
        return title == "QNotch" || title == "QNotch pill";
    }

    private void OnWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime)
    {
        if (hwnd == IntPtr.Zero || idObject != 0 || idChild != 0)
        {
            return;
        }

        if (!_trackedHwnds.Contains(hwnd))
        {
            if (!IsTargetNotchWindow(hwnd))
            {
                return;
            }
            _trackedHwnds.Add(hwnd);
        }

        ShiftIfAboveOffset(hwnd);
    }

    private void ShiftIfAboveOffset(IntPtr hWnd)
    {
        if (!GetWindowRect(hWnd, out Rect rect))
        {
            return;
        }

        if (rect.Right - rect.Left <= 0 || rect.Bottom - rect.Top <= 0 || rect.Left <= -10000)
        {
            return;
        }

        IntPtr hMon = MonitorFromWindow(hWnd, MonitorDefaultToNearest);
        if (hMon == IntPtr.Zero)
        {
            return;
        }

        var mi = new MonitorInfo { cbSize = Marshal.SizeOf<MonitorInfo>() };
        if (!GetMonitorInfo(hMon, ref mi))
        {
            return;
        }

        int targetY = GetTargetTopY(hMon, ref mi, hWnd);
        if (targetY <= mi.rcMonitor.Top || rect.Top >= targetY || rect.Top < mi.rcMonitor.Top - 500)
        {
            return;
        }

        SetWindowPos(hWnd, HwndTopmost, rect.Left, targetY, 0, 0, SwpNoSize | SwpNoActivate);
    }

    private int GetTargetTopY(IntPtr hMon, ref MonitorInfo mi, IntPtr qNotchHwnd)
    {
        uint dpi = 96;
        try
        {
            uint d = GetDpiForWindow(qNotchHwnd);
            if (d > 0)
            {
                dpi = d;
            }
        }
        catch
        {
            dpi = 96;
        }

        int maxBarHeightPx = (int)Math.Round(200.0 * (dpi / 96.0));
        if (TryGetMuelleBarRect(_muelleBarHwnd, hMon, mi.rcMonitor.Top, maxBarHeightPx, out Rect barRect))
        {
            return barRect.Bottom;
        }

        _muelleBarHwnd = IntPtr.Zero;
        int now = Environment.TickCount;
        if (unchecked(now - _lastMuelleSearchTick) >= 500 || _lastMuelleSearchTick == 0)
        {
            _lastMuelleSearchTick = now;
            IntPtr foundHwnd = FindMuelleBarWindow(hMon, mi.rcMonitor.Top, maxBarHeightPx);
            if (foundHwnd != IntPtr.Zero && TryGetMuelleBarRect(foundHwnd, hMon, mi.rcMonitor.Top, maxBarHeightPx, out barRect))
            {
                _muelleBarHwnd = foundHwnd;
                return barRect.Bottom;
            }
        }

        return mi.rcMonitor.Top + (int)Math.Round(_defaultOffsetDips * (dpi / 96.0));
    }

    private static bool TryGetMuelleBarRect(IntPtr hWnd, IntPtr targetMonitor, int monitorTop, int maxBarHeightPx, out Rect rect)
    {
        rect = default;
        if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsWindowVisible(hWnd))
        {
            return false;
        }

        var cls = new StringBuilder(64);
        if (GetClassName(hWnd, cls, cls.Capacity) <= 0 || cls.ToString() != "MuelleMenuBar")
        {
            return false;
        }

        if (MonitorFromWindow(hWnd, MonitorDefaultToNearest) != targetMonitor)
        {
            return false;
        }

        if (!GetWindowRect(hWnd, out rect))
        {
            return false;
        }

        int height = rect.Bottom - rect.Top;
        return rect.Right - rect.Left > 0 && height > 0 && height <= maxBarHeightPx &&
               rect.Top >= monitorTop - 50 && rect.Bottom > monitorTop;
    }

    private static IntPtr FindMuelleBarWindow(IntPtr targetMonitor, int monitorTop, int maxBarHeightPx)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows((hWnd, _) =>
        {
            if (TryGetMuelleBarRect(hWnd, targetMonitor, monitorTop, maxBarHeightPx, out Rect _))
            {
                found = hWnd;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
