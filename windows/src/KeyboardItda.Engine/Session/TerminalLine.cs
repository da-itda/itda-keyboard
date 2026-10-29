namespace KeyboardItda.Engine;

/// <summary>
/// What the line being typed shows and where the caret is on it, followed from the keys.
/// Terminals report neither their caret nor which row is the input, so this is what finds
/// them on screen and what the word before a moved-back caret is read from. When it can no
/// longer follow (an edit in the middle, history, Return), it starts again empty.
/// </summary>
public sealed class TerminalLine
{
    public string Text { get; private set; } = "";
    /// <summary>Characters between the caret and the end of the line.</summary>
    public int Back { get; private set; }

    public TerminalLine Copy() => new() { Text = Text, Back = Back };

    public string BeforeCaret => Engine.Text.DropLast(Text, Back);
    public string AfterCaret => Engine.Text.Suffix(Text, Back);

    /// <summary>Text that appeared at the caret.</summary>
    public void Type(string shown)
    {
        if (Back != 0) { Reset(); return; }
        // Only the end of the line is ever looked for.
        Text = Engine.Text.Suffix(Text + shown, 160);
    }

    public void Left()
    {
        if (Back < Text.Length) Back += 1; else Reset();
    }

    public void Right()
    {
        if (Back > 0) Back -= 1;
    }

    /// <summary>Backspace removed the character before the caret.</summary>
    public void Backspace()
    {
        if (Back >= Text.Length) { Reset(); return; }
        Text = Text.Remove(Text.Length - Back - 1, 1);
    }

    /// <summary>A conversion replaced <paramref name="count"/> characters before the caret.</summary>
    public void ReplaceBeforeCaret(int count, string insert)
    {
        var before = BeforeCaret;
        if (count > before.Length) { Reset(); return; }
        Text = Engine.Text.DropLast(before, count) + insert + AfterCaret;
    }

    public void Reset()
    {
        Text = "";
        Back = 0;
    }
}
