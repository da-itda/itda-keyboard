using System.IO;
using KeyboardItda.Engine;
using KeyboardItda.Platform;

namespace KeyboardItda.Probe;

/// <summary>
/// The switch (right Ctrl, or the 한자 key) pressed by a person, with keyboard-itda running:
/// the word just typed in the wrong mode, the one the caret was moved back after, and an
/// automatic conversion taken back.
/// </summary>
internal static class Switching
{
    private const ushort RightControl = 0xA3, Hanja = 0x19, Left = 0x25, LeftAlt = 0xA4;

    public static void Run(Program.Field field, string root)
    {
        field.Open();
        Program.Settle();
        Program.Check("앞 창", Foreground.Bring(field.Window), Program.Describe(KoreanIme.Front()));
        Program.ownWindow = field.Window;
        InputPoster.Before = Program.Guard;
        using var typist = new Typist(LanguagePack.Load(Path.Combine(root, "LangPacks", "ko-en"))) { Verbose = Sentences.Only is not null };
        if (typist.Verbose) typist.Logged += line => Console.WriteLine($"          {line}");

        void Start(bool hangul, bool automatic)
        {
            field.Clear();
            KoreanIme.Switch(KoreanIme.Front(), hangul);
            typist.Automatic = automatic;
            typist.Reset();
        }
        void Press(ushort key)
        {
            InputPoster.Keys([key], 30, InputPoster.PersonTag);
            Thread.Sleep(300);
            typist.Settle();
            Thread.Sleep(150);
        }
        string Mode() => KoreanIme.Read(KoreanIme.Front())?.Hangul == true ? "한글" : "영어";
        void Expect(string what, string text, string mode) =>
            Program.Check(what, field.Text() == field.Expected(text) && Mode() == mode, $"{Program.Show(field.Text())} {Mode()}");

        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssudgktpdy", 35);
        Press(LeftAlt);
        Expect("왼쪽 Alt(영어 모드 → 한글)", "안녕하세요", "한글");
        // Alt alone would have put the focus on the menu bar: the next keys must still type.
        InputPoster.TypeAsPerson(" qksrkqtmqslek", 35);
        Thread.Sleep(300);
        typist.Settle();
        // A terminal shows the syllable being composed apart from its line.
        if (!field.SeesComposition) { KoreanIme.Switch(KoreanIme.Front(), hangul: false); Thread.Sleep(100); KoreanIme.Switch(KoreanIme.Front(), hangul: true); Thread.Sleep(100); }
        Expect("왼쪽 Alt 뒤에 이어 치기(메뉴 안 열림)", "안녕하세요 반갑습니다", "한글");

        Start(hangul: true, automatic: false);
        InputPoster.TypeAsPerson("rmfjsep", 35);
        Press(LeftAlt);
        Expect("왼쪽 Alt(한글 모드 → 영어)", "rmfjsep", "영어");

        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssud", 35);
        InputPoster.Hold(LeftAlt, 700, InputPoster.PersonTag);
        Thread.Sleep(300);
        typist.Settle();
        // Held long it is Windows' own Alt: the menu bar may take the focus; Esc gives it back
        // (in a terminal Esc clears the line, and the line is read without the focus).
        var heldLong = field.SeesComposition ? null : field.Text();
        InputPoster.Keys([InputPoster.Escape], 30, InputPoster.PersonTag);
        Thread.Sleep(300);
        heldLong ??= field.Text();
        Program.Check("왼쪽 Alt를 오래 누름(스위치 아님)", heldLong == field.Expected("dkssud"), Program.Show(heldLong));

        typist.Switch = SwitchKey.RightControl;
        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssudgktpdy", 35);
        Press(RightControl);
        Expect("오른쪽 Ctrl로 바꿔 둔 때", "안녕하세요", "한글");
        typist.Switch = SwitchKey.LeftAlt;

        Start(hangul: true, automatic: false);
        InputPoster.TypeAsPerson("rmfjsep", 35);
        Press(LeftAlt);
        Expect("치던 단어(한글 모드 → 영어)", "rmfjsep", "영어");

        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssud ", 35);
        Press(LeftAlt);
        Expect("띄어쓰기 뒤", "안녕 ", "한글");

        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssudgktpdy", 35);
        Press(Hanja);
        Expect("한자 키", "안녕하세요", "한글");

        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssud world", 35);
        for (var step = 0; step < 6; step++) InputPoster.Keys([Left], 30, InputPoster.PersonTag);
        Thread.Sleep(400);
        Press(LeftAlt);
        Expect("커서를 옮긴 뒤", "안녕 world", "한글");

        Start(hangul: false, automatic: true);
        InputPoster.TypeAsPerson("dkssud ", 35);
        Thread.Sleep(400);
        typist.Settle();
        var converted = field.Text();
        Press(LeftAlt);
        Expect($"자동 변환 되돌리기({Program.Show(converted)} 뒤)", "dkssud ", "영어");

        Start(hangul: false, automatic: false);
        InputPoster.TypeAsPerson("dkssud", 35);
        Press(LeftAlt);
        Press(LeftAlt);
        Expect("스위치 두 번(되돌아감)", "dkssud", "영어");
    }
}
