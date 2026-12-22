param(
    [int]$DefaultOffsetDips = 28
)

$ErrorActionPreference = 'Stop'

Add-Type -ReferencedAssemblies 'System.Windows.Forms' -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

public sealed class QNotchOffsetWatcher
{
    private const int SW_HIDE = 0;
    private const int MONITOR_DEFAULTTONEAREST = 2;
    private const uint EVENT_OBJECT_LOCATIONCHANGE = 0x800B;
    private const uint WINEVENT_OUTOFCONTEXT = 0x0000;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOACTIVATE = 0x0010;
    private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    private static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    public delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
    }

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetConsoleWindow();

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("user32.dll")]
    private static extern bool SetProcessDPIAware();

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    private static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

    [DllImport("user32.dll")]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    [DllImport("user32.dll")]
    private static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);

    [DllImport("user32.dll")]
    private static extern bool UnhookWinEvent(IntPtr hWinEventHook);

    private readonly int _defaultOffsetDips;
    private readonly List<IntPtr> _trackedHwnds = new List<IntPtr>();
    private readonly WinEventDelegate _winEventProc;
    private IntPtr _hook = IntPtr.Zero;
    private Process _hookedProc = null;
    private IntPtr _muelleBarHwnd = IntPtr.Zero;
    private int _lastMuelleSearchTick = 0;

    private QNotchOffsetWatcher(int defaultOffsetDips)
    {
        _defaultOffsetDips = defaultOffsetDips;
        _winEventProc = new WinEventDelegate(OnWinEvent);
    }

    public static void Run(int defaultOffsetDips)
    {
        IntPtr consoleHwnd = GetConsoleWindow();
        if (consoleHwnd != IntPtr.Zero)
        {
            ShowWindow(consoleHwnd, SW_HIDE);
        }

        try
        {
            if (!SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))
            {
                SetProcessDPIAware();
            }
        }
        catch
        {
            try { SetProcessDPIAware(); } catch { }
        }

        bool createdNew = false;
        Mutex mutex = new Mutex(true, @"Local\QNotchOffsetWatcher_SingleInstance", out createdNew);
        try
        {
            if (!createdNew)
            {
                bool acquired = false;
                try
                {
                    acquired = mutex.WaitOne(0);
                }
                catch (AbandonedMutexException)
                {
                    acquired = true;
                }

                if (!acquired)
                {
                    return;
                }
            }

            QNotchOffsetWatcher watcher = new QNotchOffsetWatcher(defaultOffsetDips);
            watcher.StartLoop();
        }
        finally
        {
            try { mutex.ReleaseMutex(); } catch { }
            mutex.Dispose();
        }
    }

    private void StartLoop()
    {
        System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
        timer.Interval = 500;
        timer.Tick += delegate(object sender, EventArgs e)
        {
            Tick(timer);
        };

        Tick(timer);
        timer.Start();
        Application.Run();
        timer.Stop();
        timer.Dispose();
        Unhook();
    }

    private void Tick(System.Windows.Forms.Timer timer)
    {
        if (_hookedProc != null)
        {
            bool exited = false;
            try { exited = _hookedProc.HasExited; } catch { exited = true; }
            if (exited)
            {
                Unhook();
            }
        }

        if (_hookedProc == null)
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
                    EVENT_OBJECT_LOCATIONCHANGE,
                    EVENT_OBJECT_LOCATIONCHANGE,
                    IntPtr.Zero,
                    _winEventProc,
                    (uint)_hookedProc.Id,
                    0,
                    WINEVENT_OUTOFCONTEXT
                );

                timer.Interval = 500;
                RefreshWindows();
            }
            else
            {
                // Stay persistent with minimal polling until QNotch.exe starts again.
                timer.Interval = 1000;
                return;
            }
        }

        bool needRefresh = _trackedHwnds.Count == 0;
        if (!needRefresh)
        {
            for (int i = 0; i < _trackedHwnds.Count; i++)
            {
                IntPtr h = _trackedHwnds[i];
                if (!IsWindow(h) || !IsWindowVisible(h))
                {
                    needRefresh = true;
                    break;
                }
            }
        }

        if (needRefresh)
        {
            RefreshWindows();
        }

        for (int i = 0; i < _trackedHwnds.Count; i++)
        {
            ShiftIfAboveOffset(_trackedHwnds[i]);
        }
    }

    private void Unhook()
    {
        if (_hook != IntPtr.Zero)
        {
            UnhookWinEvent(_hook);
            _hook = IntPtr.Zero;
        }
        if (_hookedProc != null)
        {
            _hookedProc.Dispose();
            _hookedProc = null;
        }
        _trackedHwnds.Clear();
    }

    private void RefreshWindows()
    {
        _trackedHwnds.Clear();
        if (_hookedProc == null) return;
        uint targetPid = (uint)_hookedProc.Id;

        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            if (pid == targetPid && IsTargetNotchWindow(hWnd))
            {
                _trackedHwnds.Add(hWnd);
            }
            return true;
        }, IntPtr.Zero);
    }

    private static bool IsTargetNotchWindow(IntPtr hWnd)
    {
        if (!IsWindowVisible(hWnd)) return false;
        StringBuilder sb = new StringBuilder(64);
        int len = GetWindowText(hWnd, sb, sb.Capacity);
        if (len <= 0) return false;
        string title = sb.ToString();
        return title == "QNotch" || title == "QNotch pill";
    }

    private void OnWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime)
    {
        if (hwnd == IntPtr.Zero || idObject != 0 || idChild != 0) return;

        if (!_trackedHwnds.Contains(hwnd))
        {
            if (!IsTargetNotchWindow(hwnd)) return;
            _trackedHwnds.Add(hwnd);
        }

        ShiftIfAboveOffset(hwnd);
    }

    private void ShiftIfAboveOffset(IntPtr hWnd)
    {
        RECT rect;
        if (!GetWindowRect(hWnd, out rect)) return;

        int width = rect.Right - rect.Left;
        int height = rect.Bottom - rect.Top;
        if (width <= 0 || height <= 0 || rect.Left <= -10000) return;

        IntPtr hMon = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
        if (hMon == IntPtr.Zero) return;

        MONITORINFO mi = new MONITORINFO();
        mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfo(hMon, ref mi)) return;

        int targetY = GetTargetTopY(hMon, ref mi, hWnd);
        if (targetY <= mi.rcMonitor.Top) return;

        if (rect.Top >= targetY || rect.Top < mi.rcMonitor.Top - 500) return;

        SetWindowPos(hWnd, HWND_TOPMOST, rect.Left, targetY, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
    }

    private int GetTargetTopY(IntPtr hMon, ref MONITORINFO mi, IntPtr qNotchHwnd)
    {
        uint dpi = 96;
        try
        {
            uint d = GetDpiForWindow(qNotchHwnd);
            if (d > 0) dpi = d;
        }
        catch
        {
            dpi = 96;
        }

        int maxBarHeightPx = (int)Math.Round(200.0 * (dpi / 96.0));
        RECT barRect;

        if (TryGetMuelleBarRect(_muelleBarHwnd, hMon, mi.rcMonitor.Top, maxBarHeightPx, out barRect))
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

        int fallbackOffsetPx = (int)Math.Round(_defaultOffsetDips * (dpi / 96.0));
        return mi.rcMonitor.Top + fallbackOffsetPx;
    }

    private static bool TryGetMuelleBarRect(IntPtr hWnd, IntPtr targetMonitor, int monitorTop, int maxBarHeightPx, out RECT rect)
    {
        rect = new RECT();
        if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsWindowVisible(hWnd)) return false;

        StringBuilder cls = new StringBuilder(64);
        if (GetClassName(hWnd, cls, cls.Capacity) <= 0 || cls.ToString() != "MuelleMenuBar") return false;

        if (MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST) != targetMonitor) return false;

        if (!GetWindowRect(hWnd, out rect)) return false;
        int width = rect.Right - rect.Left;
        int height = rect.Bottom - rect.Top;
        if (width <= 0 || height <= 0 || height > maxBarHeightPx) return false;
        if (rect.Top < monitorTop - 50 || rect.Bottom <= monitorTop) return false;

        return true;
    }

    private static IntPtr FindMuelleBarWindow(IntPtr targetMonitor, int monitorTop, int maxBarHeightPx)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            RECT unused;
            if (TryGetMuelleBarRect(hWnd, targetMonitor, monitorTop, maxBarHeightPx, out unused))
            {
                found = hWnd;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@

[QNotchOffsetWatcher]::Run($DefaultOffsetDips)
