using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class CaptureProbe {
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder name, int length);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int length);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int processId);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool IsChild(IntPtr window, IntPtr child);
    delegate bool EnumWindowCallback(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr window, EnumWindowCallback callback, IntPtr data);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll", SetLastError=true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern bool GetUserObjectInformation(IntPtr handle, int index, StringBuilder name, uint bytes, out uint required);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr handle);
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    public static void UsePhysicalCoordinates() { SetProcessDPIAware(); }

    public static string InputDesktop() {
        IntPtr handle = OpenInputDesktop(0, false, 1);
        if (handle == IntPtr.Zero) return "inacessivel:" + Marshal.GetLastWin32Error();
        try {
            StringBuilder name = new StringBuilder(128);
            uint bytes;
            return GetUserObjectInformation(handle, 2, name, 256, out bytes) ? name.ToString() : "indeterminado";
        } finally { CloseDesktop(handle); }
    }
    public static string WindowClass(IntPtr window) {
        StringBuilder name = new StringBuilder(256);
        GetClassName(window, name, name.Capacity);
        return name.ToString();
    }
    public static string ForegroundClass() { return WindowClass(GetForegroundWindow()); }
    public static string WindowTitle(IntPtr window) {
        StringBuilder text = new StringBuilder(256);
        GetWindowText(window, text, text.Capacity);
        return text.ToString();
    }
    public static int WindowProcessId(IntPtr window) {
        int processId;
        GetWindowThreadProcessId(window, out processId);
        return processId;
    }
    public static bool IsOwnedWindow(IntPtr root, IntPtr window, int processId) {
        return root != IntPtr.Zero && window != IntPtr.Zero && processId > 0 &&
            WindowProcessId(root) == processId && WindowProcessId(window) == processId &&
            (root == window || IsChild(root, window));
    }
    public static IntPtr[] OwnedChildWindows(IntPtr root, int processId) {
        var children = new List<IntPtr>();
        if (!IsOwnedWindow(root, root, processId)) return children.ToArray();
        EnumChildWindows(root, (window, _) => {
            if (WindowProcessId(window) != processId) return true;
            children.Add(window);
            return children.Count < 32;
        }, IntPtr.Zero);
        if (children.Count == 32) throw new InvalidOperationException("Limite de janelas filhas na pesquisa do cabeçalho.");
        return children.ToArray();
    }
    public static bool DismissForeground(IntPtr window, int processId, bool startMenu) {
        if (GetForegroundWindow() != window || WindowProcessId(window) != processId) return false;
        if (!startMenu) return PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero);
        keybd_event(0x1b, 0, 0, UIntPtr.Zero);
        keybd_event(0x1b, 0, 2, UIntPtr.Zero);
        return true;
    }
    public static bool TryClickControl(IntPtr fixture, IntPtr control) {
        Rect rect;
        if (!IsChild(fixture, control) || !IsWindowVisible(control) ||
            !GetClientRect(control, out rect) || rect.Right <= 0 || rect.Bottom <= 0) return false;
        Point point = new Point { X = rect.Right / 2, Y = rect.Bottom / 2 };
        if (!ClientToScreen(control, ref point) || WindowFromPoint(point) != control) return false;
        if (!SetCursorPos(point.X, point.Y) || WindowFromPoint(point) != control) return false;
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
        return true;
    }
    public static void Chord(byte modifier, byte key) {
        keybd_event(modifier, 0, modifier == 0x5b ? 1u : 0u, UIntPtr.Zero);
        keybd_event(key, 0, 0, UIntPtr.Zero);
        keybd_event(key, 0, 2, UIntPtr.Zero);
        keybd_event(modifier, 0, modifier == 0x5b ? 3u : 2u, UIntPtr.Zero);
    }
    public static void Click(int x, int y) {
        if (!SetCursorPos(x, y)) throw new InvalidOperationException("O cursor não chegou ao controlo.");
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }
}
