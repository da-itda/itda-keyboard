using System.Runtime.InteropServices;

namespace KeyboardItda.Platform;

/// <summary>
/// Every key the person presses, before any app sees it (a low-level keyboard hook). The hook
/// runs on its own thread with its own message loop: Windows drops a hook that answers late,
/// so nothing slow may run in <see cref="Handler"/>; it only says whether to hold the key back.
/// </summary>
public sealed class KeyboardHook : IDisposable
{
    /// <param name="Extra">The extra information a posted key carries (<see cref="InputPoster.Tag"/> and the like); 0 for the keyboard.</param>
    public readonly record struct KeyEvent(uint VirtualKey, uint ScanCode, bool Down, bool Extended, bool Injected, nint Extra, uint Time)
    {
        public bool Ours => Extra == InputPoster.Tag;
    }

    /// <summary>Returns true to hold the key back from the app.</summary>
    public delegate bool KeyHandler(in KeyEvent key);

    /// <summary>A mouse button went down (anywhere): the caret may have moved.</summary>
    public Action? MouseDown { get; set; }

    /// <summary>Another window came to the front, or the focus moved inside one (a field).</summary>
    public Action? FocusChanged { get; set; }

    // One hook per process: the callback is static (it is called from native code).
    private static KeyboardHook? current;

    private readonly KeyHandler handler;
    private Thread thread;
    private readonly ManualResetEventSlim started = new();
    /// <summary>When either hook last heard anything (32-bit tick, as <see cref="Native.GetLastInputInfo"/> gives).</summary>
    private static uint lastHeard = (uint)Environment.TickCount;
    private uint threadId;
    private nint hook;
    private nint mouseHook;
    private nint foregroundEvents, focusEvents;
    private int failure;

    private KeyboardHook(KeyHandler handler)
    {
        this.handler = handler;
        thread = NewThread();
    }

    private Thread NewThread() => new(Run) { IsBackground = true, Name = "KeyboardHook", Priority = ThreadPriority.Highest };

    /// <summary>
    /// Whether Windows has dropped the hooks: it does so without a word when a callback answers
    /// late (LowLevelHooksTimeout), and keys then go by unseen until the app is restarted, which
    /// someone who never shuts the computer down may not do for weeks. Seen as input Windows
    /// recorded more than two seconds after either hook last heard anything (mouse moves too).
    /// </summary>
    public static bool LooksDropped()
    {
        var info = new Native.LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf<Native.LASTINPUTINFO>() };
        if (!Native.GetLastInputInfo(ref info)) return false;
        // Signed difference of two wrapping 32-bit ticks.
        return (int)(info.dwTime - Volatile.Read(ref lastHeard)) > 2000;
    }

    /// <summary>Takes the hooks down and puts them up again, on a fresh thread.</summary>
    public void Reinstall()
    {
        if (threadId != 0) Native.PostThreadMessageW(threadId, Native.WM_QUIT, 0, 0);
        thread.Join(1000);
        started.Reset();
        hook = mouseHook = 0;
        threadId = 0;
        thread = NewThread();
        thread.Start();
        started.Wait(2000);
        Volatile.Write(ref lastHeard, (uint)Environment.TickCount);
    }

    /// <summary>Whether the keyboard hook is up.</summary>
    public bool Installed => hook != 0;

    public static KeyboardHook Start(KeyHandler handler)
    {
        if (current is not null) throw new InvalidOperationException("이미 키 가로채기가 켜져 있습니다.");
        var instance = new KeyboardHook(handler);
        current = instance;
        instance.thread.Start();
        instance.started.Wait();
        if (instance.hook == 0)
        {
            current = null;
            throw new InvalidOperationException($"SetWindowsHookEx 실패 (오류 {instance.failure})");
        }
        return instance;
    }

    private unsafe void Run()
    {
        threadId = Native.GetCurrentThreadId();
        hook = Native.SetWindowsHookExW(Native.WH_KEYBOARD_LL, &Callback, Native.GetModuleHandleW(null), 0);
        failure = Marshal.GetLastPInvokeError();
        started.Set();
        if (hook == 0) return;
        mouseHook = Native.SetWindowsHookExW(Native.WH_MOUSE_LL, &MouseCallback, Native.GetModuleHandleW(null), 0);
        // Out of context: called here, on this thread's message loop, for every process but this one.
        foregroundEvents = Native.SetWinEventHook(Native.EVENT_SYSTEM_FOREGROUND, Native.EVENT_SYSTEM_FOREGROUND, 0, &FocusCallback, 0, 0,
                                                  Native.WINEVENT_OUTOFCONTEXT | Native.WINEVENT_SKIPOWNPROCESS);
        focusEvents = Native.SetWinEventHook(Native.EVENT_OBJECT_FOCUS, Native.EVENT_OBJECT_FOCUS, 0, &FocusCallback, 0, 0,
                                             Native.WINEVENT_OUTOFCONTEXT | Native.WINEVENT_SKIPOWNPROCESS);
        while (Native.GetMessageW(out _, 0, 0, 0) > 0) { }
        if (foregroundEvents != 0) Native.UnhookWinEvent(foregroundEvents);
        if (focusEvents != 0) Native.UnhookWinEvent(focusEvents);
        Native.UnhookWindowsHookEx(hook);
        if (mouseHook != 0) Native.UnhookWindowsHookEx(mouseHook);
    }

    [UnmanagedCallersOnly]
    private static unsafe nint Callback(int code, nint wParam, nint lParam)
    {
        var self = current;
        Volatile.Write(ref lastHeard, (uint)Environment.TickCount);
        if (code >= 0 && self is not null)
        {
            var data = (Native.KBDLLHOOKSTRUCT*)lParam;
            var down = wParam == (nint)Native.WM_KEYDOWN || wParam == (nint)Native.WM_SYSKEYDOWN;
            var key = new KeyEvent(data->vkCode, data->scanCode, down, (data->flags & Native.LLKHF_EXTENDED) != 0,
                                   (data->flags & Native.LLKHF_INJECTED) != 0, data->dwExtraInfo, data->time);
            bool hold;
            try { hold = self.handler(in key); }
            catch { hold = false; }
            if (hold) return 1;
        }
        return Native.CallNextHookEx(0, code, wParam, lParam);
    }

    [UnmanagedCallersOnly]
    private static nint MouseCallback(int code, nint wParam, nint lParam)
    {
        Volatile.Write(ref lastHeard, (uint)Environment.TickCount);
        if (code >= 0 && current?.MouseDown is { } mouseDown
            && wParam is Native.WM_LBUTTONDOWN or Native.WM_RBUTTONDOWN or Native.WM_MBUTTONDOWN)
        {
            try { mouseDown(); }
            catch { /* never in the way of the click */ }
        }
        return Native.CallNextHookEx(0, code, wParam, lParam);
    }

    [UnmanagedCallersOnly]
    private static void FocusCallback(nint hook, uint @event, nint window, int objectId, int childId, uint thread, uint time)
    {
        try { current?.FocusChanged?.Invoke(); }
        catch { /* nothing to undo */ }
    }

    public void Dispose()
    {
        if (threadId != 0) Native.PostThreadMessageW(threadId, Native.WM_QUIT, 0, 0);
        thread.Join(1000);
        current = null;
        started.Dispose();
    }
}
