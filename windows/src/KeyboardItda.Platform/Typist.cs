using System.Collections.Concurrent;
using System.Diagnostics;
using KeyboardItda.Engine;

namespace KeyboardItda.Platform;

/// <summary>
/// keyboard-itda on Windows without its window: follows the keys (the Mac's KeyMonitor),
/// hands them to the TypingSession and carries out what it decides (the Mac's AppModel and
/// Converter). The session and the holding of keys live under one lock, touched by the hook
/// thread for each key (it must answer at once) and by the worker thread, which does all
/// that takes time: reading the screen, posting keys, asking the IME.
/// </summary>
public enum SwitchKey { LeftAlt, RightControl }

public sealed class Typist : IDisposable
{
    private readonly object gate = new();
    private readonly TypingSession session;
    private readonly KeyboardHook hook;
    private readonly BlockingCollection<Action> jobs = new();
    private readonly Thread worker;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private double Now => clock.Elapsed.TotalSeconds;

    // The app in front, as the hook knows it.
    private nint frontWindow;
    private string? focusId;
    private bool terminal;
    /// <summary>The front app is a browser (its address bar may hold a selected suggestion).</summary>
    private bool browser;
    private bool password;
    /// <summary>A remote desktop, virtual machine or game is in front: keys are left alone.</summary>
    private bool excluded;
    /// <summary>The kind of place the keys go (program, terminal or text): lessons of two keys common the other
    /// way hold only there (db in a terminal, its 유 is "you" in a chat).</summary>
    private string slot = "";
    /// <summary>Lessons for everywhere, and per slot; the session's are the two together.</summary>
    private readonly Dictionary<string, InputMode> learnedAll = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Dictionary<string, InputMode>> learnedHere = new(StringComparer.Ordinal);
    /// <summary>The app and field kind last logged.</summary>
    private string? lastPlace;
    /// <summary>The Korean IME's mode in the focused window: read when the focus moves, followed
    /// through the 한/영 key and the app's own switches. Null when it is not the Korean IME.</summary>
    private InputMode? mode;
    private int hangulKeys;
    private double lastHangulKey = double.NegativeInfinity;
    private readonly HashSet<uint> down = [];

    // Keys held while a word is replaced (the Mac's KeyMonitor.hold).
    private readonly List<(KeyboardHook.KeyEvent Key, nint Tag)> held = [];
    private double? holdingSince;
    private int outstanding;
    private double? releasedAt;
    /// <summary>Held keys are let go after this long whatever happens (spec 6.2: 200 ms limit).</summary>
    private const double HoldLimit = 0.3;

    // The switch, pressed and let go on its own within half a second.
    private double? switchDownAt;
    private bool keyWithSwitch;

    public bool Paused { get; set; }

    /// <summary>Converts words on its own; off, only the switch does.</summary>
    public bool Automatic
    {
        get { lock (gate) return session.Automatic; }
        set { lock (gate) session.Automatic = value; }
    }
    /// <summary>How long the app gets to take the switch to English (and close the open
    /// syllable) before Backspace reaches it.</summary>
    public int CommitWaitMs { get; set; } = 20;
    public bool CheckScreen { get; set; } = true;
    /// <summary>The 한자 key is the switch too (it is where right Ctrl is on Korean keyboards);
    /// then it no longer opens the Hanja list.</summary>
    public bool HanjaKeyIsSwitch { get; set; } = true;

    /// <summary>Which key is the switch. Right Alt cannot be: with the Korean IME it is the
    /// 한/영 key on most setups (keyboard type 1, kbd101a, as on the PC), as right Ctrl is 한자.</summary>
    public SwitchKey Switch { get; set; } = SwitchKey.LeftAlt;

    /// <summary>What happened, for the development log and tests (no typed text unless asked).</summary>
    public event Action<string>? Logged;
    /// <summary>The learned words changed (the switch taught one, or one was forgotten): save them,
    /// the words of one language and those English with Korean after it (how many keys stay English).</summary>
    public event Action<IReadOnlyDictionary<string, InputMode>, IReadOnlyDictionary<string, int>>? LearnedChanged;
    /// <summary>Logs the keys of each word judged (development builds, as the Mac's DevTypingLog).</summary>
    public bool LogWords { get; set; }

    /// <summary>The words learned before, as saved.</summary>
    public void Learn(IReadOnlyDictionary<string, InputMode> words, IReadOnlyDictionary<string, int>? mixed = null)
    {
        lock (gate)
        {
            foreach (var (keys, meant) in words) learnedAll[keys] = meant;
            foreach (var (keys, head) in mixed ?? new Dictionary<string, int>()) session.LearnedMixed[keys] = head;
            ApplyLessons();
        }
    }

    public int LearnedCount
    {
        get { lock (gate) return learnedAll.Count + session.LearnedMixed.Count + learnedHere.Values.Sum(d => d.Count); }
    }

    /// <summary>Lessons that hold only in one kind of place, as saved (slot → keys → mode).</summary>
    public event Action<Dictionary<string, Dictionary<string, InputMode>>>? LearnedHereChanged;

    public void LearnHere(Dictionary<string, Dictionary<string, InputMode>>? here)
    {
        if (here is null) return;
        lock (gate)
        {
            foreach (var (place, words) in here) learnedHere[place] = new(words, StringComparer.Ordinal);
            ApplyLessons();
        }
    }

    /// <summary>Under the lock: the session's lessons for the place the keys go now.</summary>
    private void ApplyLessons()
    {
        session.Learned.Clear();
        foreach (var (keys, meant) in learnedAll) session.Learned[keys] = meant;
        if (learnedHere.TryGetValue(slot, out var local))
            foreach (var (keys, meant) in local) session.Learned[keys] = meant;
    }

    /// <summary>How often each word was fixed by hand without being learned yet (db shows as 유, a word common
    /// the other way, learned on its second fix days later and after a restart): saved as switched and undone.</summary>
    public event Action<FixCounts>? FixCountsChanged;
    public sealed record FixCounts(Dictionary<string, int> Switched, Dictionary<string, int> Undone);
    private string lastCounts = "";

    /// <summary>The counts as saved.</summary>
    public void RestoreFixCounts(FixCounts? counts)
    {
        if (counts is null) return;
        lock (gate)
        {
            foreach (var (keys, n) in counts.Switched ?? []) session.SwitchedOnce[keys] = n;
            foreach (var (keys, n) in counts.Undone ?? []) session.UndoneOnce[keys] = n;
            lastCounts = CountsKey();
        }
    }

    private string CountsKey() =>
        string.Join(",", session.SwitchedOnce.OrderBy(p => p.Key).Select(p => $"{p.Key}={p.Value}")) + "|"
        + string.Join(",", session.UndoneOnce.OrderBy(p => p.Key).Select(p => $"{p.Key}={p.Value}"));

    public void ForgetLearned()
    {
        lock (gate)
        {
            session.Learned.Clear(); session.LearnedMixed.Clear();
            learnedAll.Clear(); learnedHere.Clear();
            session.SwitchedOnce.Clear(); session.UndoneOnce.Clear();
            lastCounts = CountsKey();
        }
        LearnedChanged?.Invoke(new Dictionary<string, InputMode>(), new Dictionary<string, int>());
        FixCountsChanged?.Invoke(new FixCounts([], []));
        LearnedHereChanged?.Invoke([]);
    }
    /// <summary>Logs the screen around each conversion too (has typed text: tests only).</summary>
    public bool Verbose { get; set; }
    public int Conversions { get; private set; }

    public Typist(Decider decider)
    {
        session = new TypingSession(decider);
        worker = new Thread(Work) { IsBackground = true, Name = "Typist" };
        worker.Start();
        hook = KeyboardHook.Start(OnKey);
        hook.MouseDown = OnMouseDown;
        hook.FocusChanged = () => jobs.Add(RefreshFront);
        jobs.Add(RefreshFront);
    }

    private void Log(string line) => Logged?.Invoke(line);

    private void Work()
    {
        foreach (var job in jobs.GetConsumingEnumerable())
        {
            try { job(); }
            catch (Exception exception) { Log($"오류: {exception}"); }
        }
    }

    /// <summary>Waits until every job so far has run (for tests).</summary>
    public void Settle()
    {
        using var done = new ManualResetEventSlim();
        jobs.Add(done.Set);
        done.Wait(2000);
    }

    /// <summary>Starts over: no word, nothing learned (for tests, between sentences).</summary>
    public void Reset()
    {
        lock (gate)
        {
            session.ContextLost();
            session.Learned.Clear();
            learnedAll.Clear();
            learnedHere.Clear();
        }
        jobs.Add(RefreshFront);
        Settle();
    }

    // MARK: The front app

    private void RefreshFront()
    {
        var app = FrontApp.Read();
        var target = KoreanIme.Front();
        var state = KoreanIme.IsKorean(target) ? KoreanIme.Read(target) : null;
        var field = FrontApp.FocusedField();
        var place = $"{app.Program}{(app.Terminal || field.Terminal ? " 터미널" : "")}{(state is null ? " 입력기 모름" : "")}{(app.Excluded ? " 제외" : "")}";
        lock (gate)
        {
            // Another window, or another field in it (Orca's chat box and its terminal are one
            // window): the word typed before is not where the caret is now.
            if (app.Window != frontWindow || (field.Id is not null && focusId is not null && field.Id != focusId)) session.ContextLost();
            frontWindow = app.Window;
            focusId = field.Id;
            terminal = app.Terminal || field.Terminal;
            browser = app.Browser;
            password = field.Password;
            excluded = app.Excluded;
            var kindOfPlace = $"{app.Program}|{(terminal ? "terminal" : "text")}";
            if (kindOfPlace != slot) { slot = kindOfPlace; ApplyLessons(); }
            mode = state is { } known ? known.Hangul ? InputMode.Korean : InputMode.English : null;
        }
        if (place != lastPlace) Log($"앞 {place}");
        lastPlace = place;
    }

    /// <summary>The mode, read again a moment after the 한/영 key (the IME takes it in its turn),
    /// and after each word: a mode followed wrong would judge every word after it wrong.</summary>
    private void ConfirmMode(int waitMs)
    {
        Thread.Sleep(waitMs);
        int flipsBefore;
        lock (gate) flipsBefore = hangulKeys;
        var target = KoreanIme.Front();
        if (!KoreanIme.IsKorean(target) || KoreanIme.Read(target) is not { } state) return;
        var confirmed = state.Hangul ? InputMode.Korean : InputMode.English;
        lock (gate)
        {
            // A 한/영 key on its way to the IME: the read may be from before it; the confirmation
            // after that key comes later.
            if (holdingSince is not null || outstanding != 0 || hangulKeys != flipsBefore || Now - lastHangulKey < 0.08) return;
            if (mode != confirmed) Log($"모드가 달라 있음: {(confirmed == InputMode.Korean ? "한" : "영")}");
            mode = confirmed;
        }
    }

    // MARK: Keys (hook thread)

    private bool OnKey(in KeyboardHook.KeyEvent key)
    {
        // The app's own Backspaces, text and switches.
        if (key.Extra == InputPoster.Tag) return false;
        lock (gate)
        {
            if (UsKeys.IsModifier(key.VirtualKey))
            {
                if (key.Down) down.Add(key.VirtualKey);
                else down.Remove(key.VirtualKey);
            }
            if (Hold(key)) return true;
            if (key.Extra == InputPoster.ReleasedBoundaryTag) return false;
            var now = Now;

            if (!key.Down)
            {
                if (IsSwitchKey(key.VirtualKey)) return SwitchReleased(key.VirtualKey, now);
                return false;
            }
            if (IsSwitchKey(key.VirtualKey))
            {
                if (switchDownAt is null) { switchDownAt = now; keyWithSwitch = false; }
                return key.VirtualKey == UsKeys.Hanja;
            }
            if (switchDownAt is not null) keyWithSwitch = true;

            var window = Native.GetForegroundWindow();
            if (window != frontWindow)
            {
                // The focus event is on its way; until then, what the class says.
                session.ContextLost();
                frontWindow = window;
                terminal = FrontApp.LooksLikeTerminal(window);
                jobs.Add(RefreshFront);
            }

            if (key.VirtualKey == InputPoster.Hangul)
            {
                var previous = mode;
                if (mode is { } current) mode = current == InputMode.Korean ? InputMode.English : InputMode.Korean;
                hangulKeys++;
                lastHangulKey = now;
                jobs.Add(() => ConfirmMode(80));
                CarryOut(session.SourceSwitched(previous));
                return false;
            }
            if (UsKeys.IsModifier(key.VirtualKey)) return false;

            var shift = down.Contains(UsKeys.LeftShift) || down.Contains(UsKeys.RightShift) || down.Contains(UsKeys.Shift);
            var shortcut = down.Overlaps([UsKeys.Control, UsKeys.LeftControl, UsKeys.RightControl, UsKeys.Alt, UsKeys.LeftAlt,
                                          UsKeys.RightAlt, UsKeys.LeftWindows, UsKeys.RightWindows]);
            var capsLock = (Native.GetKeyState(UsKeys.CapsLock) & 1) != 0;
            if (Paused || password || excluded || shortcut || capsLock)
            {
                session.ContextLost();
                return false;
            }

            var sessionKey = UsKeys.Key(key.VirtualKey, shift);
            var effects = session.KeyPressed(sessionKey, mode, terminal, now);
            if (Verbose) Log($"  키 {sessionKey.Kind} {sessionKey.Character} 모드 {mode} {key.Extra:X}");
            var holdsAfter = effects.Conversion is not null;
            var heldWithIt = false;
            // The word is fixed before the key that ended it reaches the app.
            if (sessionKey.EndsWord is { } ending && effects.Conversion?.Before(ending) is { } withIt)
            {
                effects.Conversion = withIt;
                heldWithIt = true;
            }
            if (sessionKey.Kind == TypingSession.KeyKind.Reset) jobs.Add(RefreshFront);  // Tab may move to another field
            CarryOut(effects);
            if (!holdsAfter) return false;
            holdingSince = now;
            if (!heldWithIt) return false;
            // First of the held keys: keys that overtook a released one wait behind it.
            held.Insert(0, (key, InputPoster.ReleasedBoundaryTag));
            return true;
        }
    }

    private bool IsSwitchKey(uint virtualKey) =>
        virtualKey == (Switch == SwitchKey.LeftAlt ? UsKeys.LeftAlt : UsKeys.RightControl)
        || (HanjaKeyIsSwitch && virtualKey == UsKeys.Hanja);

    private bool SwitchReleased(uint virtualKey, double now)
    {
        var pressed = false;
        if (switchDownAt is { } at)
        {
            switchDownAt = null;
            pressed = !keyWithSwitch && now - at < 0.5 && !Paused && !password;
        }
        if (!pressed) return virtualKey == UsKeys.Hanja;
        if (virtualKey == UsKeys.LeftAlt)
        {
            // Alt let go on its own opens the app's menu bar (the next letters would pick menu
            // items). Held back here, it goes out after a key that means nothing, so Windows
            // takes it as Alt with a key, not on its own.
            jobs.Add(() => InputPoster.ReleaseMasked(UsKeys.LeftAlt));
            jobs.Add(() => SwitchPressed(now));
            return true;
        }
        jobs.Add(() => SwitchPressed(now));
        return virtualKey == UsKeys.Hanja;
    }

    private void OnMouseDown()
    {
        lock (gate)
        {
            if (switchDownAt is not null) keyWithSwitch = true;
            // A click does not move a terminal's cursor, so the word before it is still there.
            if (!terminal) session.ContextLost();
        }
    }

    /// <summary>Holds the key while a replacement runs, or while held keys it overtook are still
    /// on their way back; false when it goes on. Under the lock.</summary>
    private bool Hold(in KeyboardHook.KeyEvent key)
    {
        var now = Now;
        if (key.Extra is InputPoster.ReleasedTag or InputPoster.ReleasedBoundaryTag)
        {
            outstanding = Math.Max(0, outstanding - 1);
            // Back in its turn: on it goes, and the keys that overtook it follow once the last
            // is back. A replacement started meanwhile holds it again.
            if (holdingSince is null)
            {
                if (outstanding == 0) ReleaseHeld();
                return false;
            }
        }
        else if (holdingSince is null && outstanding > 0 && releasedAt is { } at && now - at > HoldLimit)
        {
            Log("보낸 키가 제때 돌아오지 않음");
            outstanding = 0;
        }
        if (holdingSince is null && outstanding == 0 && held.Count == 0) return false;
        held.Add((key, key.Extra == InputPoster.ReleasedBoundaryTag ? InputPoster.ReleasedBoundaryTag : InputPoster.ReleasedTag));
        if (holdingSince is { } since && now - since > HoldLimit)
        {
            Log("시간 제한으로 붙잡은 키를 보냄");
            ReleaseHeld();
        }
        else if (holdingSince is null && outstanding == 0)
        {
            ReleaseHeld();
        }
        return true;
    }

    /// <summary>Sends the keys held during a replacement, in the order they were typed; they come
    /// back through the hook as the person's. Under the lock; posted from the worker, never
    /// from inside the hook.</summary>
    private void ReleaseHeld()
    {
        holdingSince = null;
        if (held.Count == 0) return;
        var keys = held.ToList();
        held.Clear();
        outstanding += keys.Count;
        releasedAt = Now;
        jobs.Add(() => InputPoster.Replay(keys));
    }

    // MARK: Effects and conversions (worker)

    /// <summary>Under the lock.</summary>
    private void CarryOut(TypingSession.Effects effects)
    {
        // One entry per word: a lesson of one kind takes the other's place.
        var hereChanged = false;
        foreach (var keys in effects.Forgotten)
        {
            learnedAll.Remove(keys); session.LearnedMixed.Remove(keys);
            foreach (var local in learnedHere.Values) hereChanged |= local.Remove(keys);
        }
        foreach (var (keys, meant) in effects.Learned)
        {
            session.LearnedMixed.Remove(keys);
            if (session.LearnsOnlyHere(keys, meant))
            {
                if (!learnedHere.TryGetValue(slot, out var local)) learnedHere[slot] = local = new(StringComparer.Ordinal);
                local[keys] = meant;
                hereChanged = true;
            }
            else learnedAll[keys] = meant;
        }
        foreach (var (keys, head) in effects.LearnedMixed) { session.LearnedMixed[keys] = head; learnedAll.Remove(keys); }
        if (effects.Forgotten.Count > 0 || effects.Learned.Count > 0 || effects.LearnedMixed.Count > 0)
        {
            ApplyLessons();
            var copy = new Dictionary<string, InputMode>(learnedAll);
            var mixed = new Dictionary<string, int>(session.LearnedMixed);
            jobs.Add(() => LearnedChanged?.Invoke(copy, mixed));
        }
        if (hereChanged)
        {
            var copy = learnedHere.Where(p => p.Value.Count > 0)
                .ToDictionary(p => p.Key, p => new Dictionary<string, InputMode>(p.Value));
            jobs.Add(() => LearnedHereChanged?.Invoke(copy));
        }
        if (CountsKey() is var counts && counts != lastCounts)
        {
            lastCounts = counts;
            var saved = new FixCounts(new(session.SwitchedOnce), new(session.UndoneOnce));
            jobs.Add(() => FixCountsChanged?.Invoke(saved));
        }
        if (effects.Note is { } note)
            Log($"단어 {(note.Screen == InputMode.Korean ? "한" : "영")} {note.Reason} {note.Margin:F2}{(note.Converted ? " → 변환" : "")}{(Verbose || LogWords ? $" {note.Word}" : "")}");
        if (effects.Conversion is { } conversion) jobs.Add(() => Convert(conversion));
        if (effects.ToggleSource) jobs.Add(ToggleMode);
        if (effects.Note is not null) jobs.Add(() => ConfirmMode(0));
    }

    private void SwitchPressed(double at)
    {
        var inTerminal = terminal;
        // The screen is read here, on the worker, before the lock: the session asks for it only
        // when it has no word of its own, but it may not be asked from inside the lock.
        var text = inTerminal ? null : FocusText.Read(40);
        if (text is { } read) text = new FocusText.Around(WindowsHangul.Spread(read.Before), WindowsHangul.Spread(read.After));
        lock (gate)
        {
            var effects = session.SwitchPressed(at, inTerminal, () => text is { } t ? (t.Before, t.After) : null);
            Log($"스위치 {effects.Conversion?.Kind.ToString() ?? "-"}");
            CarryOut(effects);
        }
    }

    /// <summary>The switch with no word to fix: the other language from here on, as a 한/영 key would.</summary>
    private void ToggleMode()
    {
        var target = KoreanIme.Front();
        if (!KoreanIme.IsKorean(target) || KoreanIme.Read(target) is not { } state) return;
        KoreanIme.Switch(target, hangul: !state.Hangul);
        lock (gate) mode = state.Hangul ? InputMode.English : InputMode.Korean;
        Log($"스위치 한/영 전환 → {(state.Hangul ? "영" : "한")}");
    }

    private static bool Shows(string screen, string expected, InputMode typedIn) =>
        screen.EndsWith(expected, StringComparison.Ordinal)
        || (typedIn == InputMode.English && screen.EndsWith(expected, StringComparison.OrdinalIgnoreCase));

    private void Convert(TypingSession.Conversion conversion)
    {
        bool inTerminal, inBrowser, startsField;
        InputMode? current;
        lock (gate)
        {
            inTerminal = terminal; inBrowser = browser; current = mode;
            // Nothing before the word on its line since the caret last moved: in a browser that does not say
            // what is selected, it may be the address bar (as on the Mac).
            var before = session.Line.BeforeCaret;
            startsField = conversion.Kind switch
            {
                TypingSession.Kind.WhileTyping => before.Length == 0,
                TypingSession.Kind.Automatic => !before[..Math.Max(0, before.Length - 1)].Any(char.IsWhiteSpace),
                _ => false,
            };
        }
        var holds = conversion.Kind is TypingSession.Kind.Automatic or TypingSession.Kind.WhileTyping;
        var replacedDone = false;
        void Replaced()
        {
            if (replacedDone || !holds) return;
            replacedDone = true;
            lock (gate)
            {
                if (conversion.Kind == TypingSession.Kind.Automatic) session.DropWord();
                ReleaseHeld();
            }
        }
        void Finish(TypingSession.Choice? chosen, string result)
        {
            Replaced();
            Log($"변환 {conversion.Kind} {result}{(chosen is null ? "" : $" ⌫{chosen.Plan.DeleteCount} +{chosen.Plan.Insert.Length}")}");
            lock (gate) CarryOut(session.Finished(conversion, chosen));
        }

        if (conversion.Choices.Count == 0) { Finish(null, "바꿀 것 없음"); return; }
        // Korean on screen as this IME shows it (ㄴㅈ is ㄵ here); the session gets back the
        // choice it made.
        ReplacementPlan PlanOf(TypingSession.Choice c) => c.Screen == InputMode.Korean ? WindowsHangul.OnScreen(c.Plan) : c.Plan;

        // Which reading is on screen tells the mode the word was typed in. A syllable being
        // composed counts as on screen (UI Automation shows it in TSF and IMM32 fields).
        TypingSession.Choice? choice = null;
        if (CheckScreen && !inTerminal)
        {
            var longest = conversion.Choices.Max(c => PlanOf(c).ExpectedOnScreen.Length);
            var readable = false;
            // The key that ended or switched the word may still be on its way: Notepad took more
            // than the Mac's 40ms now and then (swift typed in Korean mode, 1 in 200).
            foreach (var wait in new[] { 0, 10, 10, 20, 40, 60 })
            {
                if (wait > 0) Thread.Sleep(wait);
                if (FocusText.Read(longest + 2) is not { } around) break;
                readable = true;
                if (Verbose) Log($"  화면 \"{around.Before}\" 기대 {string.Join(" / ", conversion.Choices.Select(c => $"\"{PlanOf(c).ExpectedOnScreen}\"→\"{c.Plan.Insert}\""))}");
                choice = conversion.Choices.FirstOrDefault(c => Shows(around.Before, PlanOf(c).ExpectedOnScreen, c.Screen));
                if (choice is not null) break;
            }
            if (readable && choice is null) { Finish(null, "화면이 다름"); return; }
        }
        if (choice is null)
        {
            if (conversion.KnownScreen && conversion.Choices.Count == 1)
            {
                choice = conversion.Choices[0];
                // The letter that asked for it is still on its way; switched first, it would come
                // out in the other mode.
                if (conversion.Kind == TypingSession.Kind.WhileTyping) Thread.Sleep(30);
            }
            else
            {
                // Nothing on screen to go by: the IME's mode as it is now, over the one followed.
                var live = KoreanIme.Front() is var front && KoreanIme.IsKorean(front) ? KoreanIme.Read(front) : null;
                if (live is { } state) current = state.Hangul ? InputMode.Korean : InputMode.English;
                choice = conversion.Choices.FirstOrDefault(c => c.Screen == current);
                if (choice is null) { Finish(null, current is null ? "입력기 모름" : "바꿀 것 없음"); return; }
            }
        }

        var plan = PlanOf(choice);
        var target = KoreanIme.Front();
        // Korean on screen: to English first, which also closes the syllable being composed, so
        // text lands after it and Backspace takes whole characters (W2: IMM32 fields put text
        // before an open syllable).
        if (choice.Screen == InputMode.Korean)
        {
            KoreanIme.Switch(target, hangul: false);
            Thread.Sleep(CommitWaitMs);
        }
        // An address bar's selected suggestion would take the first Backspace: taken first where it may be.
        var selected = inTerminal ? 0 : FocusText.SelectionLength();
        if (selected is { } length ? length > 0 : startsField && inBrowser) InputPoster.ForwardDelete();
        InputPoster.Backspaces(plan.DeleteCount);
        InputPoster.Text(plan.Insert);
        if (plan.Target == InputMode.Korean)
        {
            KoreanIme.Switch(target, hangul: true);
            // Keys held meanwhile go out once the app has taken the switch: at once, Chrome
            // dropped the first of them (보낼게요 came out ㅗ낼게요). The Mac waits the same.
            Thread.Sleep(15);
        }
        else if (choice.Screen == InputMode.Korean || current == InputMode.Korean) KoreanIme.Switch(target, hangul: false);
        lock (gate) mode = plan.Target;
        Conversions++;
        if (conversion.ComposeKeys.Length > 0)
        {
            // A word switched while typed: its last syllable as keys, for the IME to compose and
            // the next keys to join.
            Thread.Sleep(15);
            InputPoster.Typed(conversion.ComposeKeys);
        }
        if (Verbose) { Thread.Sleep(60); Log($"  뒤 화면 \"{FocusText.Read(12)?.Before}\" 모드 {KoreanIme.Read(KoreanIme.Front())?.Hangul}"); }
        Finish(choice, "완료");
    }

    /// <summary>
    /// Puts the key hook up again if Windows has dropped it (or <paramref name="always"/>, after
    /// the computer wakes); true when it did. Called every half minute by the app.
    /// </summary>
    public bool CheckHook(bool always = false)
    {
        if (!always && !KeyboardHook.LooksDropped()) return false;
        hook.Reinstall();
        Log(hook.Installed ? "키 가로채기 다시 걺" : "키 가로채기 다시 걸기 실패");
        return true;
    }

    public void Dispose()
    {
        hook.Dispose();
        jobs.CompleteAdding();
        worker.Join(1000);
        jobs.Dispose();
    }
}
