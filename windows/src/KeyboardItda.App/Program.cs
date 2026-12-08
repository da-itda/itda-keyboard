using System.Drawing;
using System.Text.Json;
using System.Windows.Forms;
using KeyboardItda.Engine;
using KeyboardItda.Platform;

namespace KeyboardItda.App;

/// <summary>
/// The tray icon and its menu over the Typist: automatic conversion on or off, pause, the
/// switch key (left Alt or right Ctrl, and the 한자 key), the learned words, start with
/// Windows, quit. What it learns and its log stay in
/// %LOCALAPPDATA%\KeyboardItda.
/// </summary>
internal static class Program
{
    private static readonly string Folder = System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "KeyboardItda");
    private static string LearnedFile => System.IO.Path.Combine(Folder, "learned.json");
    /// <summary>Words learned as English with Korean after it (cpsrk as cps가): keys → English keys.</summary>
    private static string LearnedMixedFile => System.IO.Path.Combine(Folder, "learned-mixed.json");
    /// <summary>Words fixed by hand but not learned yet, and how often (learned on the second fix).</summary>
    private static string FixCountsFile => System.IO.Path.Combine(Folder, "fixed-once.json");
    /// <summary>Lessons that hold only in one kind of place (db in a terminal): program|kind → keys → mode.</summary>
    private static string LearnedHereFile => System.IO.Path.Combine(Folder, "learned-here.json");
    private static string SettingsFile => System.IO.Path.Combine(Folder, "settings.json");
    private static string LogFile => System.IO.Path.Combine(Folder, "log.txt");
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    private sealed class Settings
    {
        public bool Automatic { get; set; } = true;
        public bool HanjaKeyIsSwitch { get; set; } = true;
        public SwitchKey Switch { get; set; } = SwitchKey.LeftAlt;
    }

    [STAThread]
    private static void Main()
    {
        using var single = new Mutex(true, @"Local\KeyboardItda", out var first);
        if (!first) return;
        System.IO.Directory.CreateDirectory(Folder);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        var settings = Read<Settings>(SettingsFile) ?? new Settings();
        var decider = LanguagePack.Load(System.IO.Path.Combine(AppContext.BaseDirectory, "LangPacks", "ko-en"));
        using var typist = new Typist(decider) { Automatic = settings.Automatic, HanjaKeyIsSwitch = settings.HanjaKeyIsSwitch, Switch = settings.Switch, LogWords = true };
        typist.Learn(Read<Dictionary<string, InputMode>>(LearnedFile) ?? [], Read<Dictionary<string, int>>(LearnedMixedFile));
        typist.LearnedChanged += (words, mixed) => { Write(LearnedFile, words); Write(LearnedMixedFile, mixed); };
        typist.RestoreFixCounts(Read<Typist.FixCounts>(FixCountsFile));
        typist.LearnHere(Read<Dictionary<string, Dictionary<string, InputMode>>>(LearnedHereFile));
        typist.LearnedHereChanged += here => Write(LearnedHereFile, here);
        typist.FixCountsChanged += counts => Write(FixCountsFile, counts);
        Rotate(LogFile);
        var log = new System.IO.StreamWriter(LogFile, append: true) { AutoFlush = true };
        var logLock = new object();
        typist.Logged += line => { lock (logLock) log.WriteLine($"{DateTime.Now:HH:mm:ss.fff} {line}"); };
        log.WriteLine($"{DateTime.Now:yyyy-MM-dd HH:mm:ss} 시작");

        using var icon = new NotifyIcon { Icon = MakeIcon(paused: false), Visible = true, Text = "키보드잇다" };
        var menu = new ContextMenuStrip();
        var title = new ToolStripMenuItem("키보드잇다") { Enabled = false };
        var automatic = new ToolStripMenuItem("자동 변환") { Checked = settings.Automatic, CheckOnClick = true };
        var pause = new ToolStripMenuItem("일시정지") { CheckOnClick = true };
        var hanja = new ToolStripMenuItem("한자 키도 스위치로") { Checked = settings.HanjaKeyIsSwitch, CheckOnClick = true };
        var help = new ToolStripMenuItem("스위치: 혼자 눌렀다 떼기") { Enabled = false };
        var leftAlt = new ToolStripMenuItem("왼쪽 Alt") { Checked = settings.Switch == SwitchKey.LeftAlt };
        var rightControl = new ToolStripMenuItem("오른쪽 Ctrl") { Checked = settings.Switch == SwitchKey.RightControl };
        var words = new ToolStripMenuItem();
        var forget = new ToolStripMenuItem("학습한 단어 지우기");
        var startup = new ToolStripMenuItem("윈도우 시작 때 켜기") { Checked = StartsWithWindows(), CheckOnClick = true };
        var openLog = new ToolStripMenuItem("기록 폴더 열기");
        var quit = new ToolStripMenuItem("종료");
        menu.Items.AddRange([title, new ToolStripSeparator(), automatic, pause, new ToolStripSeparator(), help, leftAlt, rightControl, hanja,
                             new ToolStripSeparator(), words, forget, new ToolStripSeparator(), startup, openLog, quit]);
        icon.ContextMenuStrip = menu;

        var glyph = "itda";
        void Refresh()
        {
            words.Text = $"학습한 단어 {typist.LearnedCount}개";
            words.Enabled = false;
            icon.Icon = MakeIcon(typist.Paused, glyph);
            icon.Text = typist.Paused ? "키보드잇다 — 일시정지" : settings.Automatic ? "키보드잇다 — 자동 변환" : "키보드잇다 — 스위치만";
        }
        void Save() => Write(SettingsFile, settings);
        menu.Opening += (_, _) => Refresh();
        automatic.CheckedChanged += (_, _) => { settings.Automatic = typist.Automatic = automatic.Checked; Save(); Refresh(); };
        pause.CheckedChanged += (_, _) => { typist.Paused = pause.Checked; Refresh(); };
        void ChooseSwitch(SwitchKey key)
        {
            settings.Switch = typist.Switch = key;
            leftAlt.Checked = key == SwitchKey.LeftAlt;
            rightControl.Checked = key == SwitchKey.RightControl;
            Save();
        }
        leftAlt.Click += (_, _) => ChooseSwitch(SwitchKey.LeftAlt);
        rightControl.Click += (_, _) => ChooseSwitch(SwitchKey.RightControl);
        hanja.CheckedChanged += (_, _) => { settings.HanjaKeyIsSwitch = typist.HanjaKeyIsSwitch = hanja.Checked; Save(); };
        forget.Click += (_, _) =>
        {
            if (MessageBox.Show("학습한 단어를 모두 지울까요?", "키보드잇다", MessageBoxButtons.OKCancel) == DialogResult.OK) typist.ForgetLearned();
        };
        startup.CheckedChanged += (_, _) => SetStartsWithWindows(startup.Checked);
        openLog.Click += (_, _) => System.Diagnostics.Process.Start("explorer.exe", Folder);
        quit.Click += (_, _) => Application.Exit();
        // A click on the icon pauses or resumes.
        icon.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) pause.Checked = !pause.Checked; };
        // The letter follows the input mode: read off the UI thread (the input method answers
        // by message, up to 200 ms when an app hangs), shown on it when it changed.
        var reading = 0;
        using var ui = new Control();
        _ = ui.Handle;
        using var modeWatch = new System.Windows.Forms.Timer { Interval = 300 };
        modeWatch.Tick += (_, _) =>
        {
            if (Interlocked.Exchange(ref reading, 1) == 1) return;
            Task.Run(() =>
            {
                string now;
                try { now = ModeGlyph(); } catch { now = "itda"; }
                ui.BeginInvoke(() =>
                {
                    reading = 0;
                    if (now != glyph) { glyph = now; icon.Icon = MakeIcon(typist.Paused, glyph); }
                });
            });
        };
        modeWatch.Start();
        Refresh();
        icon.ShowBalloonTip(3000, "키보드잇다", $"켜졌습니다. 잘못된 모드로 친 단어를 고쳐 줍니다. 스위치는 {(settings.Switch == SwitchKey.LeftAlt ? "왼쪽 Alt" : "오른쪽 Ctrl")}.", ToolTipIcon.None);

        // Kept up for people who never shut the computer down: every half minute the key hook is
        // put up again if Windows dropped it, memory is handed back once typing has paused for a
        // minute, and the log is kept from growing without end.
        var lastTrim = Environment.TickCount64;
        using var upkeep = new System.Windows.Forms.Timer { Interval = 30_000 };
        upkeep.Tick += (_, _) =>
        {
            typist.CheckHook();
            // Once per pause: a minute without input, and not again until there has been some.
            var idle = Upkeep.IdleMs();
            if (idle >= 60_000 && Environment.TickCount64 - lastTrim > idle)
            {
                lastTrim = Environment.TickCount64;
                GC.Collect(GC.MaxGeneration, GCCollectionMode.Optimized, blocking: false, compacting: true);
                Upkeep.TrimWorkingSet();
            }
            lock (logLock)
            {
                if (log.BaseStream.Length > MaxLogBytes)
                {
                    log.Dispose();
                    Rotate(LogFile);
                    log = new System.IO.StreamWriter(LogFile, append: true) { AutoFlush = true };
                }
            }
        };
        upkeep.Start();
        // After sleep the hook is often gone without the input check seeing it yet.
        Microsoft.Win32.SystemEvents.PowerModeChanged += (_, e) =>
        {
            if (e.Mode == Microsoft.Win32.PowerModes.Resume) typist.CheckHook(always: true);
        };

        Application.Run();
        icon.Visible = false;
        lock (logLock)
        {
            log.WriteLine($"{DateTime.Now:yyyy-MM-dd HH:mm:ss} 종료");
            log.Dispose();
        }
    }

    /// <summary>The log is cut back past this (5 MB, about a month of typing).</summary>
    private const long MaxLogBytes = 5 * 1024 * 1024;

    /// <summary>A log past <see cref="MaxLogBytes"/> becomes log.old.txt (replacing the one before).</summary>
    private static void Rotate(string path)
    {
        try
        {
            var file = new System.IO.FileInfo(path);
            if (!file.Exists || file.Length <= MaxLogBytes) return;
            var old = System.IO.Path.ChangeExtension(path, ".old.txt");
            System.IO.File.Move(path, old, overwrite: true);
        }
        catch (System.IO.IOException) { /* a log must never stop the app */ }
        catch (UnauthorizedAccessException) { }
    }

    /// <summary>The app's key (Tools/make_icons.py) with the input mode's letter: ㅋ Hangul,
    /// K English, 잇 when it cannot be read; blue when on, grey when paused. Loaded once each.</summary>
    private static readonly Dictionary<string, Icon> Icons = [];

    private static Icon MakeIcon(bool paused, string glyph = "itda")
    {
        var name = $"KeyboardItda.App.Icons.tray-{glyph}{(paused ? "-paused" : "")}.ico";
        if (Icons.TryGetValue(name, out var icon)) return icon;
        using var stream = typeof(Program).Assembly.GetManifestResourceStream(name)!;
        return Icons[name] = new Icon(stream, SystemInformation.SmallIconSize);
    }

    /// <summary>The letter for the window in front: its Korean input method's mode, or English
    /// for any other keyboard layout.</summary>
    private static string ModeGlyph()
    {
        var target = KoreanIme.Front();
        if (!KoreanIme.IsKorean(target)) return "en";
        return KoreanIme.Read(target) is { } state ? (state.Open && state.Hangul ? "ko" : "en") : "itda";
    }

    private static T? Read<T>(string path)
    {
        try { return System.IO.File.Exists(path) ? JsonSerializer.Deserialize<T>(System.IO.File.ReadAllText(path)) : default; }
        catch (JsonException) { return default; }
    }

    private static void Write<T>(string path, T value)
    {
        var temporary = path + ".tmp";
        System.IO.File.WriteAllText(temporary, JsonSerializer.Serialize(value));
        System.IO.File.Move(temporary, path, overwrite: true);
    }

    private static bool StartsWithWindows()
    {
        using var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue("KeyboardItda") is string;
    }

    private static void SetStartsWithWindows(bool on)
    {
        using var key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) key.SetValue("KeyboardItda", $"\"{Environment.ProcessPath}\"");
        else key.DeleteValue("KeyboardItda", throwOnMissingValue: false);
    }
}
