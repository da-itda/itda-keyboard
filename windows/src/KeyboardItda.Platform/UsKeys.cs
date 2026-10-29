using KeyboardItda.Engine;

namespace KeyboardItda.Platform;

/// <summary>
/// What each key prints on a US layout (the Mac's USKeyboard). The word buffer is kept in
/// these characters whatever mode the Korean IME is in, so the engine sees <c>dkssud</c> for 안녕.
/// </summary>
public static class UsKeys
{
    public const ushort Shift = 0x10, Control = 0x11, Alt = 0x12, CapsLock = 0x14, Hanja = 0x19,
                        LeftShift = 0xA0, RightShift = 0xA1, LeftControl = 0xA2, RightControl = 0xA3,
                        LeftAlt = 0xA4, RightAlt = 0xA5, LeftWindows = 0x5B, RightWindows = 0x5C;

    private const string Boundaries = ",;:!?'\")]}";
    private const string Openers = "([{";

    private static readonly Dictionary<ushort, (char Plain, char Shifted)> Characters = Build();

    private static Dictionary<ushort, (char, char)> Build()
    {
        var map = new Dictionary<ushort, (char, char)>();
        for (var letter = 'a'; letter <= 'z'; letter++) map[(ushort)char.ToUpperInvariant(letter)] = (letter, char.ToUpperInvariant(letter));
        const string shiftedDigits = ")!@#$%^&*(";
        for (var digit = 0; digit <= 9; digit++) map[(ushort)('0' + digit)] = ((char)('0' + digit), shiftedDigits[digit]);
        map[0xBA] = (';', ':'); map[0xBB] = ('=', '+'); map[0xBC] = (',', '<'); map[0xBD] = ('-', '_');
        map[0xBE] = ('.', '>'); map[0xBF] = ('/', '?'); map[0xC0] = ('`', '~'); map[0xDB] = ('[', '{');
        map[0xDC] = ('\\', '|'); map[0xDD] = (']', '}'); map[0xDE] = ('\'', '"');
        return map;
    }

    public static bool IsModifier(uint virtualKey) => virtualKey is Shift or Control or Alt or LeftShift or RightShift
        or LeftControl or RightControl or LeftAlt or RightAlt or LeftWindows or RightWindows;

    /// <summary>What the key means to the TypingSession.</summary>
    public static TypingSession.Key Key(uint virtualKey, bool shift)
    {
        switch (virtualKey)
        {
            case 0x20: return TypingSession.Key.BoundaryKey(' ');
            case 0x08: return TypingSession.Key.Backspace;
            case 0x25 when !shift: return TypingSession.Key.Left;
            case 0x27 when !shift: return TypingSession.Key.Right;
            case 0x25 or 0x27 or 0x26 or 0x28 or 0x24 or 0x23 or 0x21 or 0x22: return TypingSession.Key.CaretElsewhere;
        }
        if (!Characters.TryGetValue((ushort)virtualKey, out var pair)) return TypingSession.Key.Reset;
        var character = shift ? pair.Shifted : pair.Plain;
        if (Boundaries.Contains(character)) return TypingSession.Key.BoundaryKey(character);
        if (Openers.Contains(character)) return TypingSession.Key.OpenerKey(character);
        return TypingSession.Key.LetterKey(character);
    }

    /// <summary>The key and Shift state that type <paramref name="character"/> on a US layout.</summary>
    public static (ushort Key, bool Shift)? For(char character)
    {
        if (character == ' ') return (0x20, false);
        foreach (var (key, pair) in Characters)
        {
            if (pair.Plain == character) return (key, false);
            if (pair.Shifted == character) return (key, true);
        }
        return null;
    }
}
