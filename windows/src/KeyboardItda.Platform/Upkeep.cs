using System.Runtime.InteropServices;

namespace KeyboardItda.Platform;

/// <summary>What the app needs to look after itself while it stays on for weeks.</summary>
public static class Upkeep
{
    /// <summary>Milliseconds since the person last pressed a key or moved the mouse.</summary>
    public static long IdleMs()
    {
        var info = new Native.LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf<Native.LASTINPUTINFO>() };
        if (!Native.GetLastInputInfo(ref info)) return 0;
        // Both ticks wrap after 49 days; their difference does not.
        return (uint)Environment.TickCount - info.dwTime;
    }

    /// <summary>Hands the memory pages not in use back to the system (Task Manager's figure drops).</summary>
    public static void TrimWorkingSet() => Native.SetProcessWorkingSetSize(Native.GetCurrentProcess(), -1, -1);
}
