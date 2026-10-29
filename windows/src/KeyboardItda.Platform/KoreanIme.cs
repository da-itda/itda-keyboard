namespace KeyboardItda.Platform;

/// <summary>
/// The Microsoft Korean IME of the window being typed in: whether it is in Hangul or English
/// mode, and switching it. On Windows the two are one input method with a mode (the 한/영 key),
/// not two input sources as on the Mac. The mode is asked of the window's default IME window
/// (WM_IME_CONTROL), which works across processes.
/// </summary>
public static class KoreanIme
{
    private const int HangulBit = 0x1; // IME_CMODE_NATIVE (IME_CMODE_HANGUL)

    public readonly record struct Target(nint Window, nint Focus, uint Thread, string Class, string Title, ushort Language);

    /// <summary>The Hangul bit of the conversion mode is what decides: the Korean IME's open
    /// status lags behind it and can read closed while keys are composed in Hangul.</summary>
    public readonly record struct State(bool Open, int Conversion)
    {
        public bool Hangul => (Conversion & HangulBit) != 0;
    }

    /// <summary>The window with the keyboard focus, in the app in front.</summary>
    public static Target Front()
    {
        var window = Native.GetForegroundWindow();
        var thread = Native.GetWindowThreadProcessId(window, out _);
        var info = new Native.GUITHREADINFO { cbSize = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.GUITHREADINFO>() };
        var focus = Native.GetGUIThreadInfo(thread, ref info) && info.hwndFocus != 0 ? info.hwndFocus : window;
        var language = (ushort)(Native.GetKeyboardLayout(thread) & 0xFFFF);
        return new Target(window, focus, thread, Native.ClassName(focus), Native.Title(window), language);
    }

    /// <summary>A console window does not tell its keyboard layout (0); this program's own is
    /// then the best guess, as the layout is the same for every app unless set per app.</summary>
    public static bool IsKorean(Target target) =>
        (target.Language != 0 ? target.Language : (ushort)(Native.GetKeyboardLayout(0) & 0xFFFF)) == 0x0412;

    private static nint? Control(nint window, nint command, nint value = 0)
    {
        var ime = Native.ImmGetDefaultIMEWnd(window);
        if (ime == 0) return null;
        return Native.SendMessageTimeoutW(ime, Native.WM_IME_CONTROL, command, value, Native.SMTO_ABORTIFHUNG, 200, out var result) == 0
            ? null : result;
    }

    public static State? Read(Target target)
    {
        if (Control(target.Focus, Native.IMC_GETOPENSTATUS) is not { } open) return null;
        if (Control(target.Focus, Native.IMC_GETCONVERSIONMODE) is not { } conversion) return null;
        return new State(open != 0, (int)conversion);
    }

    /// <summary>Puts the input method in Hangul or English mode; false if the window would not say.</summary>
    public static bool Set(Target target, bool hangul)
    {
        if (Read(target) is not { } state) return false;
        if (hangul) Control(target.Focus, Native.IMC_SETOPENSTATUS, 1);
        var conversion = hangul ? state.Conversion | HangulBit : state.Conversion & ~HangulBit;
        return Control(target.Focus, Native.IMC_SETCONVERSIONMODE, conversion) is not null;
    }

    /// <summary>Switches the mode and makes sure it took: a field whose input context is not
    /// active yet (a new one nothing was typed into) ignores the message, and then the 한/영
    /// key is pressed instead.</summary>
    public static bool Switch(Target target, bool hangul)
    {
        if (Read(target) is { } state && state.Hangul == hangul) return true;
        Set(target, hangul);
        for (var attempt = 0; attempt < 4; attempt++)
        {
            if (Read(target) is { } now && now.Hangul == hangul) return true;
            Thread.Sleep(15);
        }
        InputPoster.Keys([InputPoster.Hangul]);
        for (var attempt = 0; attempt < 10; attempt++)
        {
            if (Read(target) is { } now && now.Hangul == hangul) return true;
            Thread.Sleep(15);
        }
        return false;
    }

    /// <summary>Closes the syllable being composed, leaving the mode as it was: switching the mode
    /// commits it. Needed before text is posted: an IMM32 field puts posted text before the
    /// open syllable, and the open syllable takes Backspace one key at a time.</summary>
    public static void Commit(Target target)
    {
        if (Read(target) is not { Hangul: true }) return;
        Set(target, hangul: false);
        Set(target, hangul: true);
    }
}
