using System.Runtime.InteropServices;

namespace KeyboardItda.Platform;

/// <summary>
/// Every key the person presses, before any app sees it (a low-level keyboard hook). The hook
/// runs on its own thread with its own message loop: Windows drops a hook that answers late,
/// so nothing slow may run in <see cref="Handler"/>; it only says whether to hold the key back.
/// </summary>
public sealed class KeyboardHook : IDisposable
{
    public readonly record struct KeyEvent(uint VirtualKey, uint ScanCode, bool Down, bool Injected, bool Ours, uint Time);

    /// <summary>Returns true to hold the key back from the app.</summary>
    public delegate bool KeyHandler(in KeyEvent key);

    // One hook per process: the callback is static (it is called from native code).
    private static KeyboardHook? current;

    private readonly KeyHandler handler;
    private readonly Thread thread;
    private readonly ManualResetEventSlim started = new();
    private uint threadId;
    private nint hook;
    private int failure;

    private KeyboardHook(KeyHandler handler)
    {
        this.handler = handler;
        thread = new Thread(Run) { IsBackground = true, Name = "KeyboardHook", Priority = ThreadPriority.Highest };
    }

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
        while (Native.GetMessageW(out _, 0, 0, 0) > 0) { }
        Native.UnhookWindowsHookEx(hook);
    }

    [UnmanagedCallersOnly]
    private static unsafe nint Callback(int code, nint wParam, nint lParam)
    {
        var self = current;
        if (code >= 0 && self is not null)
        {
            var data = (Native.KBDLLHOOKSTRUCT*)lParam;
            var down = wParam == (nint)Native.WM_KEYDOWN || wParam == (nint)Native.WM_SYSKEYDOWN;
            var key = new KeyEvent(data->vkCode, data->scanCode, down, (data->flags & Native.LLKHF_INJECTED) != 0,
                                   data->dwExtraInfo == InputPoster.Tag, data->time);
            bool hold;
            try { hold = self.handler(in key); }
            catch { hold = false; }
            if (hold) return 1;
        }
        return Native.CallNextHookEx(0, code, wParam, lParam);
    }

    public void Dispose()
    {
        if (threadId != 0) Native.PostThreadMessageW(threadId, Native.WM_QUIT, 0, 0);
        thread.Join(1000);
        current = null;
        started.Dispose();
    }
}
