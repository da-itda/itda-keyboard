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

    /// <summary>Browsers, whose address bar fills in the rest of an address, selected, as the person types.</summary>
    private static readonly HashSet<string> BrowserPrograms = new(StringComparer.OrdinalIgnoreCase)
    {
        "chrome", "msedge", "firefox", "brave", "whale", "opera", "vivaldi", "arc", "zen", "floorp",
    };

    public bool Browser => BrowserPrograms.Contains(Program);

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

    /// <summary>The focused field: which one (UI Automation's runtime id, null if unknown), a
    /// password (keys there are never followed), or a terminal drawn in a web page.</summary>
    public readonly record struct Field(string? Id, bool Password, bool Terminal);

    /// <summary>xterm.js (the terminals of VS Code, Cursor, Orca, Hyper, Tabby …) takes keys in a
    /// hidden text area that stays empty: the screen check would read nothing there.</summary>
    private const string XtermInput = "xterm-helper-textarea";

    public static Field FocusedField()
    {
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element is null) return default;
            var current = element.Current;
            return new Field(string.Join('.', element.GetRuntimeId()), current.IsPassword,
                             current.ClassName?.Contains(XtermInput, StringComparison.Ordinal) == true);
        }
        catch (Exception exception) when (exception is ElementNotAvailableException or InvalidOperationException
                                              or System.Runtime.InteropServices.COMException)
        {
            return default;
        }
    }
}
