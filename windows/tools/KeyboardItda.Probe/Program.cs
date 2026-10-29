using System.Collections.Concurrent;
using System.Diagnostics;
using KeyboardItda.Platform;
using Native = KeyboardItda.Probe.Win32;

namespace KeyboardItda.Probe;

/// <summary>
/// Checks the Windows building blocks against the Microsoft Korean IME, in two fields this
/// program opens itself: a WPF text box (Text Services Framework, like most new apps) and a
/// Win32 edit box (IMM32, like older apps). Each check prints 통과/실패 with what it saw.
/// </summary>
internal static class Program
{
    private static readonly ConcurrentQueue<KeyboardHook.KeyEvent> Seen = new();
    private static volatile uint holdKey;
    private static int failures;

    [STAThread]
    private static int Main(string[] arguments)
    {
        // Field names, then options: --pace, --type <folder with LangPacks and windows/tests>
        // (sentences typed end to end through the app), --count n, --only <text>, --repeat n, --commit ms.
        var options = new Dictionary<string, string>(StringComparer.Ordinal);
        var fieldNames = new List<string>();
        for (var index = 0; index < arguments.Length; index++)
        {
            if (arguments[index] is "--pace" or "--switch" or "--clusters") options[arguments[index]] = "";
            else if (arguments[index].StartsWith("--", StringComparison.Ordinal)) options[arguments[index]] = arguments[++index];
            else fieldNames.Add(arguments[index]);
        }
        int? Number(string name) => options.TryGetValue(name, out var text) ? int.Parse(text, System.Globalization.CultureInfo.InvariantCulture) : null;
        var pacing = options.ContainsKey("--pace");
        var typeRoot = options.GetValueOrDefault("--type");
        var typeCount = Number("--count") ?? 12;
        Sentences.Only = options.GetValueOrDefault("--only");
        Sentences.Repeat = Number("--repeat") ?? 1;
        Sentences.CommitWait = Number("--commit");
        arguments = [.. fieldNames];
        var names = arguments.Length > 0 ? arguments : ["wpf", "edit", "notepad", "console", "terminal"];
        Console.OutputEncoding = System.Text.Encoding.UTF8;
        Console.WriteLine($"세션 {Process.GetCurrentProcess().SessionId}, 앞 창 {Describe(KoreanIme.Front())}");

        // With --type the app's own hook (Typist) is the one; there is one per process.
        using var hook = typeRoot is not null ? null : KeyboardHook.Start((in KeyboardHook.KeyEvent key) =>
        {
            Seen.Enqueue(key);
            return key.VirtualKey == holdKey;
        });
        if (hook is not null) Console.WriteLine("통과  키 가로채기 켜짐 (WH_KEYBOARD_LL)");

        foreach (var name in names)
        {
            Field field = name switch
            {
                "wpf" => new WpfField(),
                "edit" => new EditField(),
                "notepad" => new AppField("메모장", "Notepad", System.IO.Path.Combine(System.IO.Path.GetTempPath(), "kbitda-probe.txt"), lines: false,
                                          path => { System.IO.File.WriteAllText(path, ""); Process.Start(new ProcessStartInfo("notepad.exe", $"\"{path}\"") { UseShellExecute = true }); }),
                "console" => new AppField("콘솔(conhost)", "ConsoleWindowClass", null, lines: true,
                                          _ => Process.Start(new ProcessStartInfo("conhost.exe", "cmd.exe /k prompt $G") { UseShellExecute = true })),
                // A profile of its own, so nothing of the person's Chrome is touched.
                // A page with a text box, in a profile of its own so nothing of the person's
                // Chrome is touched. Started through the shell: Chrome must not inherit this
                // program's output (it outlives it and kept the run from ending).
                "chrome" => new AppField("크롬 글상자", "Chrome_WidgetWin_1", null, lines: false, _ =>
                {
                    var temp = System.IO.Path.GetTempPath();
                    var page = System.IO.Path.Combine(temp, "kbitda-textarea.html");
                    System.IO.File.WriteAllText(page, "<!doctype html><meta charset=utf-8><title>kbitda</title><textarea autofocus style='width:90%;height:200px'></textarea>");
                    Process.Start(new ProcessStartInfo(@"C:\Program Files\Google\Chrome\Application\chrome.exe",
                        $"--user-data-dir=\"{System.IO.Path.Combine(temp, "kbitda-chrome")}\" --no-first-run --no-default-browser-check --new-window \"{page}\"")
                        { UseShellExecute = true });
                }),
                // A terminal drawn in a page (xterm.js, as in VS Code, Cursor, Orca): keys go to a
                // hidden text area that stays empty; the line is echoed in the page and in its title.
                "xterm" => new AppField("크롬 xterm", "Chrome_WidgetWin_1", null, lines: true, _ =>
                {
                    var temp = System.IO.Path.GetTempPath();
                    var page = System.IO.Path.Combine(temp, "kbitda-xterm.html");
                    System.IO.File.WriteAllText(page, XtermPage);
                    Process.Start(new ProcessStartInfo(@"C:\Program Files\Google\Chrome\Application\chrome.exe",
                        $"--user-data-dir=\"{System.IO.Path.Combine(temp, "kbitda-chrome")}\" --no-first-run --no-default-browser-check --new-window \"{page}\"")
                        { UseShellExecute = true });
                }, read: window =>
                {
                    var title = KoreanIme.Front().Window == window ? KoreanIme.Front().Title : "";
                    var start = title.IndexOf("kbitda>", StringComparison.Ordinal);
                    var end = title.LastIndexOf('<');
                    return start < 0 || end < start ? "(읽을 수 없음)" : title[(start + 7)..end].TrimEnd();
                }),
                "terminal" => new AppField("Windows 터미널", "CASCADIA_HOSTING_WINDOW_CLASS", null, lines: true,
                                           _ => Process.Start(new ProcessStartInfo("wt.exe", "-w new cmd.exe /k prompt $G") { UseShellExecute = true })),
                _ => throw new ArgumentException(name),
            };
            Console.WriteLine();
            Console.WriteLine($"== {field.Name} ==");
            try
            {
                if (options.ContainsKey("--clusters")) Clusters(field);
                else if (typeRoot is not null && options.ContainsKey("--switch")) Switching.Run(field, typeRoot);
                else if (typeRoot is not null) Sentences.Run(field, typeRoot, typeCount);
                else if (pacing) Pace(field);
                else Run(field);
            }
            catch (FocusLost lost) { Fail("중단", lost.Message); }
            catch (Exception exception) { Fail("예외", exception.ToString()); }
            finally { ownWindow = 0; InputPoster.Before = null; field.Close(); }
        }
        Console.WriteLine();
        Console.WriteLine(failures == 0 ? "모두 통과" : $"실패 {failures}개");
        return failures == 0 ? 0 : 1;
    }

    internal static string Describe(KoreanIme.Target target) =>
        $"\"{target.Title}\" ({target.Class}, 언어 {target.Language:X4})";

    internal static void Check(string what, bool ok, string detail)
    {
        if (!ok) failures++;
        Console.WriteLine($"{(ok ? "통과" : "실패")}  {what}: {detail}");
    }

    private static void Fail(string what, string detail) => Check(what, false, detail);

    /// <summary>A check of text with a syllable still open: consoles draw it apart from their
    /// text, so UI Automation does not see it there.</summary>
    private static void CheckOpen(Field field, string what, bool ok, string detail)
    {
        if (field.SeesComposition) Check(what, ok, detail);
        else Note(what, $"{detail} (조합 중 글자는 화면 읽기에 안 보임)");
    }

    internal static void Note(string what, string detail) => Console.WriteLine($"관찰  {what}: {detail}");

    internal static void Settle() => Thread.Sleep(250);

    private static bool Eventually(Func<bool> condition)
    {
        for (var attempt = 0; attempt < 20; attempt++)
        {
            if (condition()) return true;
            Thread.Sleep(25);
        }
        return condition();
    }

    internal static string Show(string? text) => text is null ? "(없음)" : $"\"{text.Replace("\r", "\\r").Replace("\n", "\\n")}\"";

    private static string Mode()
    {
        var state = KoreanIme.Read(KoreanIme.Front());
        return state is null ? "모름" : $"{(state.Value.Hangul ? "한글" : "영어")}({(state.Value.Open ? "열림" : "닫힘")} {state.Value.Conversion:X})";
    }

    /// <summary>Set while a field is tested: keys are posted only while its window is in front.</summary>
    internal static nint ownWindow;

    private sealed class FocusLost(string front) : Exception($"다른 창이 앞으로 와서 멈춤: {front}");

    /// <summary>Runs before every posted key: something else in front (a person, another
    /// program) means the keys would go there, so the run stops.</summary>
    internal static void Guard()
    {
        if (ownWindow != 0 && Native.Front() != ownWindow) throw new FocusLost(Describe(KoreanIme.Front()));
    }

    private static List<KeyboardHook.KeyEvent> Drain()
    {
        var events = new List<KeyboardHook.KeyEvent>();
        while (Seen.TryDequeue(out var key)) events.Add(key);
        return events;
    }

    private static void Run(Field field)
    {
        field.Open();
        Settle();
        var front = KoreanIme.Front();
        Check("앞 창", Foreground.Bring(field.Window) && KoreanIme.Front().Window == field.Window, Describe(KoreanIme.Front()));
        ownWindow = field.Window;
        InputPoster.Before = Guard;
        Check("한국어 입력기", KoreanIme.IsKorean(front), $"언어 {front.Language:X4}");

        // 1. The mode: read and set.
        Check("모드 읽기", KoreanIme.Read(front) is not null, Mode());
        // TSF fields take the new mode a moment later.
        Check("영어로 바꾸기", KoreanIme.Set(front, hangul: false) && Eventually(() => Mode().StartsWith("영어", StringComparison.Ordinal)), Mode());
        // Before anything is typed, a TSF field may neither take nor report the mode reliably.
        Note("한글로 바꾸기(메시지만)", $"{KoreanIme.Set(front, hangul: true) && Eventually(() => Mode().StartsWith("한글", StringComparison.Ordinal))} {Mode()}");
        Note("한글로 바꾸기(확인·한영 키)", $"{KoreanIme.Switch(front, hangul: true)} {Mode()}");
        Note("영어로 바꾸기(확인·한영 키)", $"{KoreanIme.Switch(front, hangul: false)} {Mode()}");
        KoreanIme.Set(front, hangul: false);
        Settle();

        // 2. Keys typed in English mode reach the field, and the hook sees them as ours.
        Drain();
        InputPoster.Typed("dkssud ");
        Settle();
        Check("영어 모드 입력", field.Text() == field.Expected("dkssud "), Show(field.Text()));
        var events = Drain();
        Check("가로챈 키", events.Count == 14 && events.All(e => e.Injected && e.Ours), $"{events.Count}개, 우리 표시 {events.Count(e => e.Ours)}개");

        // 3. The screen check: the text before the caret.
        var around = FocusText.Read();
        Check("화면 읽기(UIA)", around?.Before.EndsWith("dkssud ", StringComparison.Ordinal) == true,
              $"앞 {Show(around?.Before)} 뒤 {Show(around?.After)}");

        // 4. A conversion: delete, type the other reading, switch the mode.
        InputPoster.Backspaces(7);
        InputPoster.Text("안녕 ");
        KoreanIme.Set(KoreanIme.Front(), hangul: true);
        Settle();
        Check("바꿔 쓰기", field.Text() == field.Expected("안녕 "), Show(field.Text()));
        Check("바꾼 뒤 모드", Mode().StartsWith("한글", StringComparison.Ordinal), Mode());

        // 5. Keys typed in Hangul mode are composed by the IME; the last syllable stays open.
        InputPoster.Typed("gksrmf");
        Settle();
        CheckOpen(field, "한글 모드 입력", field.Text() == field.Expected("안녕 한글"), Show(field.Text()));
        Note("조합 중 화면 읽기", Show(FocusText.Read()?.Before));

        // 6. Backspace on an open syllable takes back one key (jamo), not the syllable.
        InputPoster.Backspaces(1);
        Settle();
        Note("조합 중 ⌫ 1번", Show(field.Text()));

        // 7. Does switching the mode close the open syllable? Then ⌫ takes the whole syllable.
        KoreanIme.Set(KoreanIme.Front(), hangul: false);
        Settle();
        Note("모드 바꾼 뒤", $"{Show(field.Text())} {Mode()}");
        InputPoster.Backspaces(1);
        Settle();
        Note("그 뒤 ⌫ 1번", Show(field.Text()));

        // 8. Text posted while a syllable is open: does it close it first?
        field.Clear();
        KoreanIme.Set(KoreanIme.Front(), hangul: true);
        InputPoster.Typed("gk");
        Settle();
        InputPoster.Text("X");
        Settle();
        Note("조합 중 글자 넣기", Show(field.Text()));

        // 8b. So a conversion closes the open syllable first, by switching the mode (to the
        // target), then deletes and types: 안녕 typed meaning dkssud, with 녕 still open.
        field.Clear();
        KoreanIme.Set(KoreanIme.Front(), hangul: true);
        Settle();
        InputPoster.Typed("dkssud");
        Settle();
        var open = field.Text();
        KoreanIme.Set(KoreanIme.Front(), hangul: false);
        Settle();
        InputPoster.Backspaces(2);
        InputPoster.Text("dkssud");
        Settle();
        CheckOpen(field, "조합 중 화면", open == field.Expected("안녕"), Show(open));
        Check("조합 중 바꿔 쓰기(모드 먼저)", field.Text() == field.Expected("dkssud") && Mode().StartsWith("영어", StringComparison.Ordinal),
              $"{Show(open)} → {Show(field.Text())} {Mode()}");

        // 8c. The other way: English letters converted to Hangul, then typing goes on composing.
        field.Clear();
        InputPoster.Typed("dkssud");
        Settle();
        InputPoster.Backspaces(6);
        InputPoster.Text("안녕");
        KoreanIme.Set(KoreanIme.Front(), hangul: true);
        Settle();
        InputPoster.Typed("gktpdy ");
        Settle();
        Check("한글로 바꾼 뒤 이어 치기", field.Text() == field.Expected("안녕하세요 "), Show(field.Text()));
        KoreanIme.Set(KoreanIme.Front(), hangul: false);

        // 8d. Closing the open syllable without leaving Hangul: 한ㄱ then ㅏ is 한ㄱㅏ, not 한가.
        field.Clear();
        KoreanIme.Set(KoreanIme.Front(), hangul: true);
        Settle();
        InputPoster.Typed("gksr");
        Settle();
        KoreanIme.Commit(KoreanIme.Front());
        Settle();
        InputPoster.Typed("k ");
        Settle();
        Check("조합 닫기(한글 유지)", field.Text() == field.Expected("한ㄱㅏ ") && Mode().StartsWith("한글", StringComparison.Ordinal), $"{Show(field.Text())} {Mode()}");

        // 9. The 한/영 key (VK_HANGUL) switches the mode.
        field.Clear();
        var before = Mode();
        InputPoster.Keys([InputPoster.Hangul]);
        Settle();
        var after = Mode();
        Check("한/영 키", before[..2] != after[..2], $"{before} → {after}");

        // 10. A key the hook holds back never reaches the field.
        KoreanIme.Set(KoreanIme.Front(), hangul: false);
        field.Clear();
        Drain();
        holdKey = 'Q';
        InputPoster.Typed("aqb");
        Settle();
        holdKey = 0;
        Check("키 막기", field.Text() == field.Expected("ab"), $"{Show(field.Text())}, 가로챈 키 {Drain().Count}개");

        // 11. A long replacement in one burst.
        field.Clear();
        InputPoster.Typed("dkssudgktpdy qksrkqtmqslek ");
        Settle();
        InputPoster.Backspaces(27);
        InputPoster.Text("안녕하세요 반갑습니다 ");
        Settle();
        Check("긴 바꿔 쓰기", field.Text() == field.Expected("안녕하세요 반갑습니다 "), Show(field.Text()));
    }

    /// <summary>How far apart the keys of a replacement must be for the field to take them all:
    /// each pause, five times, the long replacement.</summary>
    private static void Pace(Field field)
    {
        field.Open();
        Settle();
        Check("앞 창", Foreground.Bring(field.Window), Describe(KoreanIme.Front()));
        ownWindow = field.Window;
        InputPoster.Before = Guard;
        KoreanIme.Switch(KoreanIme.Front(), hangul: false);
        // Backspace and text paced apart, to see which of the two needs the pause.
        foreach (var (back, text) in new[] { (4.0, 0.0), (6, 0), (8, 0), (6, 2), (8, 2), (8, 4), (10, 0) })
        {
            var good = 0;
            var last = "";
            var elapsed = 0.0;
            for (var round = 0; round < 6; round++)
            {
                field.Clear();
                InputPoster.Typed("dkssudgktpdy qksrkqtmqslek ");
                Settle();
                var watch = Stopwatch.StartNew();
                InputPoster.Backspaces(27, back);
                InputPoster.Text("안녕하세요 반갑습니다 ", text);
                watch.Stop();
                elapsed += watch.Elapsed.TotalMilliseconds / 6;
                Settle();
                last = field.Text();
                if (last == field.Expected("안녕하세요 반갑습니다 ")) good++;
            }
            Note($"⌫ {back}ms·글자 {text}ms", $"{good}/6 맞음, {elapsed:F0}ms (마지막 {Show(last)})");
        }
    }

    /// <summary>How the IME composes keys typed in Korean mode, against the engine's reading
    /// (the Mac's 2-set): consonants with no vowel, vowels with no consonant, clusters.</summary>
    private static void Clusters(Field field)
    {
        field.Open();
        Settle();
        Check("앞 창", Foreground.Bring(field.Window), Describe(KoreanIme.Front()));
        ownWindow = field.Window;
        InputPoster.Before = Guard;
        string[] cases = ["rt", "sw", "sg", "fr", "fa", "fq", "ft", "fx", "fv", "fg", "qt", "rr", "tt", "sr", "rtk", "swi", "fqt",
                          "hk", "ho", "hl", "nj", "np", "nl", "ml", "hkl", "rhk", "rkrt", "rkrtk", "ekfrt", "dkssudrt", "Rt", "Qt", "rT"];
        foreach (var keys in cases)
        {
            field.Clear();
            KoreanIme.Switch(KoreanIme.Front(), hangul: true);
            InputPoster.TypeAsPerson(keys + " ", 30, InputPoster.Tag);
            Thread.Sleep(250);
            var shown = field.Text().Trim();
            var reading = KeyboardItda.Engine.TypingSession.Reading(keys, KeyboardItda.Engine.InputMode.Korean);
            var modeled = WindowsHangul.Shown(reading);
            Check($"{keys,-9} 윈도우 {Show(shown)}", shown == modeled, $"엔진 {Show(reading)}{(modeled != reading ? $" → 윈도우식 {Show(modeled)}" : "")}");
        }
    }

    /// <summary>A text field this program opens and types into.</summary>
    internal abstract class Field
    {
        public abstract string Name { get; }
        public nint Window { get; protected set; }
        public abstract void Open();
        public abstract string Text();
        public abstract void Clear();

        public virtual bool SeesComposition => true;

        /// <summary>The text a check expects, as this field shows it.</summary>
        public virtual string Expected(string text) => text;

        protected static void CloseSyllable() { KoreanIme.Commit(KoreanIme.Front()); Settle(); }
        public abstract void Close();
    }

    /// <summary>A real app's window, opened for the run and closed after. Its text is read
    /// back through UI Automation: the whole document, or (a console) the line being typed,
    /// after the prompt "&gt;".</summary>
    private const string XtermPage = """
        <!doctype html><meta charset=utf-8><title>kbitda></title>
        <link rel=stylesheet href="https://cdn.jsdelivr.net/npm/xterm@5.3.0/css/xterm.css">
        <script src="https://cdn.jsdelivr.net/npm/xterm@5.3.0/lib/xterm.js"></script>
        <div id=t></div>
        <script>
        const term = new Terminal({ cols: 100, rows: 10 });
        term.open(document.getElementById('t'));
        let line = [], caret = 0;
        const show = () => {
          const before = line.slice(0, caret).join('');
          term.write('\r\x1b[2K> ' + line.join('') + '\r\x1b[' + (2 + [...before].reduce((w, c) => w + (c.codePointAt(0) >= 0x1100 ? 2 : 1), 0)) + 'C');
          document.title = 'kbitda>' + line.join('') + '<';
        };
        // As a shell's line: Esc clears it, ← → move the caret, Backspace takes the character before it.
        term.onData(data => {
          if (data === '\x1b') { line = []; caret = 0; }
          else if (data === '\x1b[D') caret = Math.max(0, caret - 1);
          else if (data === '\x1b[C') caret = Math.min(line.length, caret + 1);
          else if (data.startsWith('\x1b')) return;
          else for (const c of data) {
            if (c === '\x7f') { if (caret > 0) { line.splice(caret - 1, 1); caret--; } }
            else if (c >= ' ') line.splice(caret++, 0, c);
          }
          show();
        });
        show(); term.focus();
        </script>
        """;

    private sealed class AppField(string name, string windowClass, string? file, bool lines, Action<string> launch,
                                  Func<nint, string>? read = null) : Field
    {
        private System.Windows.Automation.AutomationElement? element;

        public override string Name => $"{name} ({windowClass})";

        private static List<System.Windows.Automation.AutomationElement> TopWindows(string className) =>
            System.Windows.Automation.AutomationElement.RootElement
                .FindAll(System.Windows.Automation.TreeScope.Children,
                         new System.Windows.Automation.PropertyCondition(System.Windows.Automation.AutomationElement.ClassNameProperty, className))
                .Cast<System.Windows.Automation.AutomationElement>().ToList();

        public override void Open()
        {
            var before = TopWindows(windowClass).Select(w => w.Current.NativeWindowHandle).ToHashSet();
            // Someone's own document may be open there: leave it alone.
            if (file is not null && before.Count > 0) throw new InvalidOperationException($"{name}이 이미 열려 있어 건너뜀");
            launch(file ?? "");
            for (var attempt = 0; attempt < 80 && element is null; attempt++)
            {
                Thread.Sleep(100);
                element = TopWindows(windowClass).FirstOrDefault(w => !before.Contains(w.Current.NativeWindowHandle));
            }
            if (element is null) throw new InvalidOperationException($"{name} 창이 열리지 않음");
            Window = element.Current.NativeWindowHandle;
            Thread.Sleep(1200);
            Foreground.Bring(Window);
            Thread.Sleep(300);
        }

        public override string Text()
        {
            if (read is not null) return read(Window);
            if (!lines) return (FocusText.Document() ?? "(읽을 수 없음)").TrimEnd('\r', '\n');
            var document = FocusText.Document();
            if (document is null) return "(읽을 수 없음)";
            var line = document.Split('\n').Select(l => l.TrimEnd('\r', ' ')).LastOrDefault(l => l.StartsWith('>')) ?? "";
            return line.Length > 0 ? line[1..] : "";
        }

        public override string Expected(string text) => lines ? text.TrimEnd() : text;
        public override bool SeesComposition => !lines;

        public override void Clear()
        {
            CloseSyllable();
            if (lines) InputPoster.Keys([InputPoster.Escape]);
            else { InputPoster.Chord(0x11, (ushort)'A'); InputPoster.Keys([0x2E]); }
            Settle();
        }

        public override void Close()
        {
            if (element is null) return;
            try
            {
                if (file is not null && Native.Front() == Window) { InputPoster.Chord(0x11, (ushort)'S'); Thread.Sleep(500); }
                ((System.Windows.Automation.WindowPattern)element.GetCurrentPattern(System.Windows.Automation.WindowPattern.Pattern)).Close();
            }
            catch (Exception exception) { Console.WriteLine($"관찰  창 닫기: {exception.Message}"); }
        }
    }

    private sealed class WpfField : Field
    {
        private System.Windows.Window? window;
        private System.Windows.Controls.TextBox? box;
        private Thread? thread;

        public override string Name => "WPF 글상자 (TSF)";

        public override void Open()
        {
            var ready = new ManualResetEventSlim();
            thread = new Thread(() =>
            {
                box = new System.Windows.Controls.TextBox { FontSize = 20, AcceptsReturn = true };
                window = new System.Windows.Window { Title = "키보드잇다 시험 (WPF)", Width = 640, Height = 240, Content = box, Topmost = true };
                window.Show();
                window.Activate();
                box.Focus();
                Window = new System.Windows.Interop.WindowInteropHelper(window).Handle;
                ready.Set();
                System.Windows.Threading.Dispatcher.Run();
            });
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            ready.Wait();
        }

        public override string Text() => box!.Dispatcher.Invoke(() => box.Text);
        public override void Clear() { CloseSyllable(); box!.Dispatcher.Invoke(() => box.Clear()); Settle(); }

        public override void Close()
        {
            window?.Dispatcher.Invoke(() => { window.Close(); System.Windows.Threading.Dispatcher.CurrentDispatcher.InvokeShutdown(); });
            thread?.Join(2000);
        }
    }

    private sealed class EditField : Field
    {
        private System.Windows.Forms.Form? form;
        private System.Windows.Forms.TextBox? box;
        private Thread? thread;

        public override string Name => "Win32 편집 상자 (IMM32)";

        public override void Open()
        {
            var ready = new ManualResetEventSlim();
            thread = new Thread(() =>
            {
                box = new System.Windows.Forms.TextBox { Multiline = true, Dock = System.Windows.Forms.DockStyle.Fill, Font = new System.Drawing.Font("Malgun Gothic", 14) };
                form = new System.Windows.Forms.Form { Text = "키보드잇다 시험 (Win32)", Width = 640, Height = 240, TopMost = true };
                form.Controls.Add(box);
                form.Shown += (_, _) => { form.Activate(); box.Focus(); Window = form.Handle; ready.Set(); };
                System.Windows.Forms.Application.Run(form);
            });
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            ready.Wait();
        }

        public override string Text() => (string)form!.Invoke(() => box!.Text);
        public override void Clear() { CloseSyllable(); form!.Invoke(() => box!.Clear()); Settle(); }
        public override void Close() { form?.Invoke(() => form.Close()); thread?.Join(2000); }
    }
}

internal static partial class Win32
{
    [System.Runtime.InteropServices.LibraryImport("user32.dll", EntryPoint = "GetForegroundWindow")]
    public static partial nint Front();
}
