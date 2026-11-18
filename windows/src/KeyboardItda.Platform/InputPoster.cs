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

    /// <summary>A person's key held back during a replacement and sent on after it.</summary>
    public const nint ReleasedTag = 0x4B424955;
    /// <summary>The same, for the key that ended the word: the session has had it already.</summary>
    public const nint ReleasedBoundaryTag = 0x4B424956;
    /// <summary>Keys a test types as if a person did: the app treats them as the person's.</summary>
    public const nint PersonTag = 0;

    public const ushort Back = 0x08, Space = 0x20, Left = 0x25, Right = 0x27, Hangul = 0x15, Escape = 0x1B;

    private static Native.INPUT Key(ushort virtualKey, bool up, nint tag = Tag, ushort? scan = null, bool? extended = null)
    {
        var flags = up ? Native.KEYEVENTF_KEYUP : 0;
        if (extended ?? virtualKey is Left or Right or 0x21 or 0x22 or 0x23 or 0x24 or 0x26 or 0x28 or 0x2D or 0x2E)
            flags |= Native.KEYEVENTF_EXTENDEDKEY;
        return new Native.INPUT
        {
            type = Native.INPUT_KEYBOARD,
            u = new Native.InputUnion
            {
                ki = new Native.KEYBDINPUT
                {
                    wVk = virtualKey, wScan = scan ?? (ushort)Native.MapVirtualKeyW(virtualKey, 0), dwFlags = flags, dwExtraInfo = tag,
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
        for (var index = 0; index < inputs.Count; index += 2)
        {
            sent += (int)Native.SendInput(2, [inputs[index], inputs[index + 1]], Marshal.SizeOf<Native.INPUT>());
            Wait(milliseconds);
        }
        return sent;
    }

    /// <summary>Presses each virtual key in turn (down, up), <paramref name="pause"/> ms apart
    /// (0: in one burst).</summary>
    public static int Keys(IEnumerable<ushort> virtualKeys, double? pause = null, nint tag = Tag)
    {
        var inputs = new List<Native.INPUT>();
        foreach (var key in virtualKeys) { inputs.Add(Key(key, false, tag)); inputs.Add(Key(key, true, tag)); }
        return Send(inputs, pause);
    }

    /// <summary>Sends keys the hook caught as they were (down or up, scan code, extended), each
    /// with its tag, one at a time: in one burst Chrome took the letter after a 한/영 key, or
    /// after a switch, in the old mode (figma came out ㄹigma, 1 in 70).</summary>
    public static int Replay(IReadOnlyList<(KeyboardHook.KeyEvent Key, nint Tag)> keys)
    {
        var sent = 0;
        foreach (var (key, tag) in keys)
        {
            var input = Key((ushort)key.VirtualKey, !key.Down, tag, (ushort)key.ScanCode, key.Extended);
            sent += (int)Native.SendInput(1, [input], Marshal.SizeOf<Native.INPUT>());
            Wait(key.VirtualKey == Hangul ? 30 : 3);
        }
        return sent;
    }

    /// <summary>Holds <paramref name="virtualKey"/> down for <paramref name="milliseconds"/> (tests).</summary>
    public static void Hold(ushort virtualKey, int milliseconds, nint tag)
    {
        Before?.Invoke();
        Native.SendInput(1, [Key(virtualKey, false, tag)], Marshal.SizeOf<Native.INPUT>());
        Thread.Sleep(milliseconds);
        Native.SendInput(1, [Key(virtualKey, true, tag)], Marshal.SizeOf<Native.INPUT>());
    }

    /// <summary>Lets <paramref name="modifier"/> go after an unassigned key (0xE8, as AutoHotkey
    /// masks), so the app does not take it as pressed on its own (Alt alone opens the menu bar).</summary>
    public static int ReleaseMasked(ushort modifier)
    {
        Native.INPUT[] inputs = [Key(0xE8, false), Key(0xE8, true), Key(modifier, true)];
        return (int)Native.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Native.INPUT>());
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
    public static int Typed(string keys, double? pause = null, nint tag = Tag) =>
        Keys(keys.Select(c => (ushort)char.ToUpperInvariant(c)), pause ?? ComposePause, tag);

    /// <summary>Types <paramref name="keys"/> (US-layout characters: letters, digits, marks,
    /// with Shift where needed) as a person would, <paramref name="pause"/> ms apart, untagged
    /// unless <paramref name="tag"/> says otherwise. For tests that drive the app end to end.</summary>
    public static int TypeAsPerson(string keys, double pause, nint tag = PersonTag)
    {
        var sent = 0;
        foreach (var character in keys)
        {
            if (UsKeys.For(character) is not var (key, shift)) continue;
            var inputs = new List<Native.INPUT>();
            if (shift) inputs.Add(Key(UsKeys.LeftShift, false, tag));
            inputs.Add(Key(key, false, tag));
            inputs.Add(Key(key, true, tag));
            if (shift) inputs.Add(Key(UsKeys.LeftShift, true, tag));
            Before?.Invoke();
            sent += (int)Native.SendInput((uint)inputs.Count, [.. inputs], Marshal.SizeOf<Native.INPUT>());
            Wait(pause);
        }
        return sent;
    }

    private static void Wait(double milliseconds)
    {
        var until = Stopwatch.GetTimestamp() + (long)(milliseconds / 1000 * Stopwatch.Frequency);
        while (Stopwatch.GetTimestamp() < until) Thread.Yield();
    }

    /// <summary>Delete once: takes away text selected after the caret, such as the rest of an address a
    /// browser's address bar fills in as the person types (dri, then ve.google.com selected), which the first
    /// Backspace would take instead of a letter (ㅇdri left on the Mac, 2026-11-10). Nothing selected at the
    /// end of the text, it does nothing.</summary>
    public static int ForwardDelete() => Keys([0x2E], BackspacePause);

    public static int Backspaces(int count, double? pause = null) => Keys(Enumerable.Repeat(Back, count), pause ?? BackspacePause);

    /// <summary>Text as it is, past any input method (each UTF-16 unit as a Unicode key).</summary>
    public static int Text(string text, double? pause = null)
    {
        var inputs = new List<Native.INPUT>();
        foreach (var unit in text) { inputs.Add(Unit(unit, false)); inputs.Add(Unit(unit, true)); }
        return Send(inputs, pause);
    }
}
