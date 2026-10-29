using System.Windows.Automation;

namespace KeyboardItda.Platform;

/// <summary>The app in front: which program, whether it is a terminal, whether the focused
/// field is a password.</summary>
public readonly record struct FrontApp(nint Window, string Program, string Class, bool Terminal)
{
    /// <summary>Terminals draw their own text: what is on screen cannot be read back (or only
    /// the whole buffer), and a click does not move the cursor.</summary>
    private static readonly HashSet<string> TerminalPrograms = new(StringComparer.OrdinalIgnoreCase)
    {
        "WindowsTerminal", "conhost", "OpenConsole", "wezterm-gui", "alacritty", "mintty", "Hyper", "Tabby",
        "ghostty", "kitty", "putty", "MobaXterm", "Termius", "warp",
    };

    private static readonly HashSet<string> TerminalClasses = new(StringComparer.Ordinal)
    {
        "ConsoleWindowClass", "CASCADIA_HOSTING_WINDOW_CLASS", "PseudoConsoleWindow", "mintty", "PuTTY",
    };

    /// <summary>Cheap: the window class alone, for the hook to use at once.</summary>
    public static bool LooksLikeTerminal(nint window) => TerminalClasses.Contains(Native.ClassName(window));

    public static FrontApp Read()
    {
        var window = Native.GetForegroundWindow();
        Native.GetWindowThreadProcessId(window, out var processId);
        var program = ProgramName(processId);
        var windowClass = Native.ClassName(window);
        return new FrontApp(window, program, windowClass, TerminalClasses.Contains(windowClass) || TerminalPrograms.Contains(program));
    }

    private static string ProgramName(uint processId)
    {
        var process = Native.OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, processId);
        if (process == 0) return "?";
        try
        {
            var buffer = new char[1024];
            var size = (uint)buffer.Length;
            return Native.QueryFullProcessImageNameW(process, 0, buffer, ref size)
                ? System.IO.Path.GetFileNameWithoutExtension(new string(buffer, 0, (int)size)) : "?";
        }
        finally { Native.CloseHandle(process); }
    }

    /// <summary>The focused field is a password: keys there are never followed.</summary>
    public static bool FocusIsPassword()
    {
        try { return AutomationElement.FocusedElement?.Current.IsPassword == true; }
        catch (Exception exception) when (exception is ElementNotAvailableException or InvalidOperationException
                                              or System.Runtime.InteropServices.COMException)
        {
            return false;
        }
    }
}
