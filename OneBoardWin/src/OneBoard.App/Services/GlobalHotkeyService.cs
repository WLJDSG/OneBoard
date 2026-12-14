using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace OneBoard.App.Services;

[Flags]
public enum HotkeyModifiers : uint
{
    None = 0x0000,
    Alt = 0x0001,
    Control = 0x0002,
    Shift = 0x0004,
    Win = 0x0008,
    NoRepeat = 0x4000
}

/// <summary>
/// Win32 全局热键管理器：通过隐藏消息窗口监听 WM_HOTKEY（零轮询、0 CPU 唤醒）。
/// </summary>
public sealed class GlobalHotkeyService : IDisposable
{
    private const int WmHotkey = 0x0312;
    private readonly HwndSource? _hwndSource;
    private readonly Dictionary<int, Action> _callbacks = new();
    private int _nextId = 0x4000;
    private bool _disposed;

    public GlobalHotkeyService()
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }

        var parameters = new HwndSourceParameters("OneBoard.GlobalHotkeySink")
        {
            Width = 0,
            Height = 0,
            WindowStyle = 0
        };
        _hwndSource = new HwndSource(parameters);
        _hwndSource.AddHook(WndProc);
    }

    public int Register(HotkeyModifiers modifiers, uint virtualKey, Action callback)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        ArgumentNullException.ThrowIfNull(callback);

        if (_hwndSource is null)
        {
            return -1;
        }

        var id = ++_nextId;
        if (!RegisterHotKey(_hwndSource.Handle, id, (uint)(modifiers | HotkeyModifiers.NoRepeat), virtualKey))
        {
            return -1;
        }

        _callbacks[id] = callback;
        return id;
    }

    public void Unregister(int id)
    {
        if (_hwndSource is null || id <= 0)
        {
            return;
        }

        if (_callbacks.Remove(id))
        {
            UnregisterHotKey(_hwndSource.Handle, id);
        }
    }

    private nint WndProc(nint hwnd, int msg, nint wParam, nint lParam, ref bool handled)
    {
        if (msg == WmHotkey && _callbacks.TryGetValue(wParam.ToInt32(), out var action))
        {
            handled = true;
            action();
        }

        return nint.Zero;
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        if (_hwndSource is not null)
        {
            foreach (var id in _callbacks.Keys.ToArray())
            {
                UnregisterHotKey(_hwndSource.Handle, id);
            }

            _callbacks.Clear();
            _hwndSource.RemoveHook(WndProc);
            _hwndSource.Dispose();
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(nint hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnregisterHotKey(nint hWnd, int id);
}
