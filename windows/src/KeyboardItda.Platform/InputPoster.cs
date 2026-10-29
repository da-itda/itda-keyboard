using System.Diagnostics;
using System.Runtime.InteropServices;

namespace KeyboardItda.Platform;

/// <summary>
/// Posts keys and text as if typed (SendInput). Everything posted carries <see cref="Tag"/>,
/// so the hook can tell the app's own keys from the person's.
/// </summary>
public static class InputPoster
{
    /// <summary>"KBIT", in each posted key's extra information.</summary>
    public const nint Tag = 0x4B424954;

    public const ushort Back = 0x08, Space = 0x20, Left = 0x25, Right = 0x27, Hangul = 0x15, Escape = 0x1B;

    private static Native.INPUT Key(ushort virtualKey, bool up)
    {
        var flags = up ? Native.KEYEVENTF_KEYUP : 0;
        if (virtualKey is Left or Right or 0x21 or 0x22 or 0x23 or 0x24 or 0x26 or 0x28 or 0x2D or 0x2E)
            flags |= Native.KEYEVENTF_EXTENDEDKEY;
        return new Native.INPUT
        {
            type = Native.INPUT_KEYBOARD,
            u = new Native.InputUnion
            {
                ki = new Native.KEYBDINPUT
                {
                    wVk = virtualKey, wScan = (ushort)Native.MapVirtualKeyW(virtualKey, 0), dwFlags = flags, dwExtraInfo = Tag,
                },
            },
        };
    }

    private static Native.INPUT Unit(char unit, bool up) => new()
    {
        type = Native.INPUT_KEYBOARD,
        u = new Native.InputUnion
        {
            ki = new Native.KEYBDINPUT
            {
                wScan = unit, dwFlags = Native.KEYEVENTF_UNICODE | (up ? Native.KEYEVENTF_KEYUP : 0), dwExtraInfo = Tag,
            },
        },
    };

    /// <summary>Called before anything is posted; may throw to stop it (the probe checks its
    /// own window is still in front).</summary>
    public static Action? Before { get; set; }

    /// <summary>The pause after each Backspace when none is given. Notepad (Windows 11) drops
    /// Backspaces that come faster than about 5ms apart, and then the text lands in the wrong
    /// place: 27 Backspaces 4ms apart lost two in half the runs, 6ms and more lost none in
    /// 36 (measured on the PC). Text after paced Backspaces needs no more than a short pause.</summary>
    public static double BackspacePause { get; set; } = 8;

    /// <summary>The pause after each key or character of text when none is given.</summary>
    public static double TextPause { get; set; } = 2;

    /// <summary>The pause after each key the input method composes (<see cref="Typed"/>). Notepad's
    /// Korean IME took keys 2ms apart out of order (gksrmf came out 한그m); 10ms is still far
    /// quicker than anyone types.</summary>
    public static double ComposePause { get; set; } = 10;

    private static int Send(List<Native.INPUT> inputs, double? pause)
    {
        Before?.Invoke();
        var milliseconds = pause ?? TextPause;
        if (milliseconds <= 0)
            return (int)Native.SendInput((uint)inputs.Count, [.. inputs], Marshal.SizeOf<Native.INPUT>());
        // One press (down and up) at a time. Thread.Sleep would wait a whole timer tick (up to
        // 15.6ms), so the pause is waited out on the clock.
        var sent = 0;
        var ticks = (long)(milliseconds / 1000 * Stopwatch.Frequency);
        for (var index = 0; index < inputs.Count; index += 2)
        {
            sent += (int)Native.SendInput(2, [inputs[index], inputs[index + 1]], Marshal.SizeOf<Native.INPUT>());
            var until = Stopwatch.GetTimestamp() + ticks;
            while (Stopwatch.GetTimestamp() < until) Thread.Yield();
        }
        return sent;
    }

    /// <summary>Presses each virtual key in turn (down, up), <paramref name="pause"/> ms apart
    /// (0: in one burst).</summary>
    public static int Keys(IEnumerable<ushort> virtualKeys, double? pause = null)
    {
        var inputs = new List<Native.INPUT>();
        foreach (var key in virtualKeys) { inputs.Add(Key(key, false)); inputs.Add(Key(key, true)); }
        return Send(inputs, pause);
    }

    /// <summary>Holds the keys down in order and lets them go in reverse (Ctrl+A is [0x11, 'A']).</summary>
    public static int Chord(params ushort[] virtualKeys)
    {
        Before?.Invoke();
        var inputs = virtualKeys.Select(k => Key(k, false)).Concat(virtualKeys.Reverse().Select(k => Key(k, true))).ToArray();
        return (int)Native.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Native.INPUT>());
    }

    /// <summary>Types ASCII letters and spaces as key presses, so an input method composes them
    /// as the person's own keys (in Korean mode "gksrmf" becomes 한글).</summary>
    public static int Typed(string keys, double? pause = null) =>
        Keys(keys.Select(c => (ushort)char.ToUpperInvariant(c)), pause ?? ComposePause);

    public static int Backspaces(int count, double? pause = null) => Keys(Enumerable.Repeat(Back, count), pause ?? BackspacePause);

    /// <summary>Text as it is, past any input method (each UTF-16 unit as a Unicode key).</summary>
    public static int Text(string text, double? pause = null)
    {
        var inputs = new List<Native.INPUT>();
        foreach (var unit in text) { inputs.Add(Unit(unit, false)); inputs.Add(Unit(unit, true)); }
        return Send(inputs, pause);
    }
}
