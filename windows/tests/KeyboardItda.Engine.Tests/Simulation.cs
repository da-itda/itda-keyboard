using System.Text;

namespace KeyboardItda.Engine.Tests;

/// <summary>
/// The Mac's <c>langpack simulate</c> (Tools/langpack/Sources/langpack/Simulate.swift), ported to
/// check the C# session against it: a sentence typed under one habit into a simulated text
/// field, conversions carried out as the app would, then the wrong words gone back over with
/// the switch.
/// </summary>
internal static class Simulation
{
    /// <summary>How the person handles the input mode, in the Swift order.</summary>
    public enum Policy { Correct, AllEnglish, AllKorean, WordStart, ForgetBack }

    /// <summary>The text field: committed text, the caret in it, and the keys of the syllables
    /// being composed in Korean mode, shown at the caret.</summary>
    private sealed class Field(InputMode mode)
    {
        public List<char> Text = [];
        public int Caret;
        public string Composing = "";
        public InputMode Mode = mode;

        public string Shown => new string(Text.Take(Caret).ToArray()) + TypingSession.Reading(Composing, InputMode.Korean)
                               + new string(Text.Skip(Caret).ToArray());
        public string BeforeCaret => new string(Text.Take(Caret).ToArray()) + TypingSession.Reading(Composing, InputMode.Korean);
        public string AfterCaret => new(Text.Skip(Caret).ToArray());

        public void Commit()
        {
            if (Composing.Length == 0) return;
            var reading = TypingSession.Reading(Composing, InputMode.Korean);
            Text.InsertRange(Caret, reading);
            Caret += reading.Length;
            Composing = "";
        }

        public void Type(char character)
        {
            if (Mode == InputMode.Korean && Engine.Text.IsAsciiLetter(character))
            {
                Composing += character;
            }
            else
            {
                Commit();
                Text.Insert(Caret, character);
                Caret += 1;
            }
        }

        public void Left() { Commit(); if (Caret > 0) Caret -= 1; }
        public void Right() { Commit(); if (Caret < Text.Count) Caret += 1; }

        /// <summary>What a conversion does: commit, delete before the caret, type, switch.</summary>
        public void Replace(ReplacementPlan plan)
        {
            Commit();
            var count = Math.Min(plan.DeleteCount, Caret);
            Text.RemoveRange(Caret - count, count);
            Caret -= count;
            Text.InsertRange(Caret, plan.Insert);
            Caret += plan.Insert.Length;
            Mode = plan.Target;
        }
    }

    public sealed record Outcome(string Typed, string Fixed, int Conversions);

    private static List<(char Key, InputMode? Meant)> KeysOf(string sentence)
    {
        var result = new List<(char, InputMode?)>();
        foreach (var character in sentence)
        {
            if (character >= 0x1100 && TwoSetKorean.Decompose(character.ToString()) is { } strokes)
                foreach (var stroke in strokes) result.Add((stroke.Typed, InputMode.Korean));
            else if (Engine.Text.IsAsciiLetter(character)) result.Add((character, InputMode.English));
            else result.Add((character, null));
        }
        return result;
    }

    private static TypingSession.Key SessionKey(char character)
    {
        if (character == ' ' || ",;:!?'\")]}".Contains(character)) return TypingSession.Key.BoundaryKey(character);
        if ("([{".Contains(character)) return TypingSession.Key.OpenerKey(character);
        return TypingSession.Key.LetterKey(character);
    }

    /// <summary>Types <paramref name="sentence"/> and a closing space, then goes back over what is wrong.</summary>
    public static Outcome Run(string sentence, Policy policy, Decider decider, bool terminal, Action<string>? trace = null)
    {
        var session = new TypingSession(decider);
        var field = new Field(policy == Policy.AllEnglish ? InputMode.English : InputMode.Korean);
        var now = 0.0;
        var conversions = 0;

        void Perform(TypingSession.Effects effects)
        {
            if (effects.Conversion is not { } conversion) return;
            // The screen check: an app shows which plan applies; a terminal does not.
            var before = field.BeforeCaret;
            TypingSession.Choice? choice;
            if (terminal)
            {
                choice = conversion.KnownScreen && conversion.Choices.Count == 1
                    ? conversion.Choices[0]
                    : conversion.Choices.FirstOrDefault(c => c.Screen == field.Mode);
            }
            else
            {
                choice = conversion.Choices.FirstOrDefault(c =>
                    before.EndsWith(c.Plan.ExpectedOnScreen, StringComparison.Ordinal)
                    || (c.Screen == InputMode.English
                        && before.ToLowerInvariant().EndsWith(c.Plan.ExpectedOnScreen.ToLowerInvariant(), StringComparison.Ordinal)));
            }
            trace?.Invoke($"변환 {conversion.Kind} 화면 \"{field.BeforeCaret}\" 고름 {choice?.Plan.ExpectedOnScreen}→{choice?.Plan.Insert}");
            if (choice is not null)
            {
                field.Replace(choice.Plan);
                // The input method composes these as the person's own keys would be.
                field.Composing = conversion.ComposeKeys;
                conversions += 1;
                if (conversion.Kind == TypingSession.Kind.Automatic) session.DropWord();
            }
            session.Finished(conversion, choice);
        }

        void Press(TypingSession.Key key, char? character)
        {
            now += 0.12;
            if (key.EndsWord is { } boundary)
            {
                // The app holds the key that ended the word while the word is replaced.
                trace?.Invoke($"키 {key.Kind} {key.Character} 모드 {field.Mode}");
                var effects = session.KeyPressed(key, field.Mode, terminal, now);
                if (effects.Note is { } note) trace?.Invoke($"단어 {note.Word} {note.Reason} {note.Margin:F2} {note.Converted}");
                if (effects.Conversion?.Before(boundary) is { } held)
                {
                    effects.Conversion = held;
                    Perform(effects);
                    field.Type(boundary);
                    return;
                }
                field.Type(boundary);
                Perform(effects);
                return;
            }
            if (character is { } c) field.Type(c);
            if (key.Kind == TypingSession.KeyKind.Left) field.Left();
            else if (key.Kind == TypingSession.KeyKind.Right) field.Right();
            trace?.Invoke($"키 {key.Kind} {key.Character} 모드 {field.Mode}");
            Perform(session.KeyPressed(key, field.Mode, terminal, now));
        }

        void SwitchTo(InputMode mode)
        {
            if (field.Mode == mode) return;
            var previous = field.Mode;
            field.Commit();
            field.Mode = mode;
            trace?.Invoke($"전환 {previous}→{mode}");
            Perform(session.SourceSwitched(previous));
        }

        var wordStart = true;
        foreach (var (character, meant) in KeysOf(sentence + " "))
        {
            if (meant is { } language)
            {
                switch (policy)
                {
                    case Policy.Correct: SwitchTo(language); break;
                    case Policy.WordStart: if (wordStart) SwitchTo(language); break;
                    case Policy.ForgetBack: if (language == InputMode.English) SwitchTo(InputMode.English); break;
                }
                wordStart = false;
            }
            if (character == ' ') wordStart = true;
            Press(SessionKey(character), character);
        }
        field.Commit();
        var typed = field.Shown.Trim();
        // Counted as the Swift tool counts them: while the sentence is typed, not going back.
        var typedConversions = conversions;

        // Going back over each wrong word, from the last: caret to just after it, read the
        // label, press the switch. A word here is a run of letters, Hangul or English.
        static List<(string Text, int End)> Segments(string text)
        {
            var result = new List<(string, int)>();
            var current = new StringBuilder();
            for (var offset = 0; offset < text.Length; offset++)
            {
                if (char.IsLetter(text[offset])) current.Append(text[offset]);
                else
                {
                    if (current.Length > 0) result.Add((current.ToString(), offset));
                    current.Clear();
                }
            }
            if (current.Length > 0) result.Add((current.ToString(), text.Length));
            return result;
        }
        var meantSegments = Segments(sentence);
        for (var index = meantSegments.Count - 1; index >= 0; index--)
        {
            var shownSegments = Segments(field.Shown);
            if (shownSegments.Count != meantSegments.Count) break;
            if (shownSegments[index].Text == meantSegments[index].Text) continue;
            field.Commit();
            var target = shownSegments[index].End;
            while (field.Caret > target) Press(TypingSession.Key.Left, null);
            while (field.Caret < target) Press(TypingSession.Key.Right, null);
            var label = session.Check(terminal ? null : (field.BeforeCaret, field.AfterCaret), terminal);
            if (label?.Text == meantSegments[index].Text)
            {
                now += 1;
                Perform(session.SwitchPressed(now, terminal, () => (field.BeforeCaret, field.AfterCaret)));
            }
        }
        return new Outcome(typed, field.Shown.Trim(), typedConversions);
    }
}
