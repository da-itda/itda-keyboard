namespace KeyboardItda.Platform;

/// <summary>Bringing a window of this app to the front.</summary>
public static class Foreground
{
    /// <summary>Windows lets a process take the foreground only right after input; a tagged
    /// Alt press counts as that input.</summary>
    public static bool Bring(nint window)
    {
        if (Native.GetForegroundWindow() == window) return true;
        if (Native.SetForegroundWindow(window) && Native.GetForegroundWindow() == window) return true;
        InputPoster.Keys([0x12]);
        Native.SetForegroundWindow(window);
        return Native.GetForegroundWindow() == window;
    }
}
