#if DEBUG
import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine

/// Drives the real replacement path against a TextEdit document, typing real key events,
/// so the PoC risks (spec 4.3: switch delay, composition) can be checked before a person
/// tests by hand. Run from a terminal that holds Accessibility; see Tools/probe.sh.
enum Probe {
    private struct Case {
        let name: String
        let startIn: InputMode
        let typed: String
        /// A buffer that disagrees with the screen, to prove the screen check stops it.
        var buffer: String?
        let expected: String
        let expectedSource: InputMode
        /// Typed after the conversion: shows whether the first key lands in the new language.
        let thenType: String
        let expectedAfter: String
        /// Via the app: press the switch after typing. Automatic cases leave it to the app.
        var pressSwitch = true
        /// Only where nothing autocorrects (TextEdit turned rkskek into risked).
        var terminalOnly = false
    }

    private static let cases = [
        Case(name: "영→한 단어", startIn: .english, typed: "dkssud", expected: "안녕",
             expectedSource: .korean, thenType: "gk", expectedAfter: "안녕하"),
        Case(name: "영→한 띄어쓰기 뒤", startIn: .english, typed: "dkssud ", expected: "안녕 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "안녕 하"),
        Case(name: "한→영 조합 중", startIn: .korean, typed: "figma", expected: "figma",
             expectedSource: .english, thenType: "x", expectedAfter: "figmax"),
        Case(name: "한→영 띄어쓰기 뒤", startIn: .korean, typed: "figma ", expected: "figma ",
             expectedSource: .english, thenType: "x", expectedAfter: "figma x"),
        Case(name: "조사 (영문 상태)", startIn: .english, typed: "keyboard-itdark", expected: "keyboard-itda가",
             expectedSource: .korean, thenType: "dy", expectedAfter: "keyboard-itda가요"),
        Case(name: "조사 (한글 상태)", startIn: .korean, typed: "APIfmf", expected: "API를",
             expectedSource: .korean, thenType: " gk", expectedAfter: "API를 하"),
        Case(name: "글자 수 ≠ 키 수", startIn: .korean, typed: "hello", expected: "hello",
             expectedSource: .english, thenType: "", expectedAfter: "hello"),
        Case(name: "화면 불일치면 취소", startIn: .english, typed: "dkssud", buffer: "abcdef", expected: "dkssud",
             expectedSource: .english, thenType: "", expectedAfter: "dkssud")
    ]

    /// `--auto` (with `--via-app`): the app converts at the space by itself; the switch is
    /// pressed only to fix a word it left alone, or to undo one it changed.
    private static let automaticCases = [
        Case(name: "자동 영→한", startIn: .english, typed: "dkssud ", expected: "안녕 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "안녕 하", pressSwitch: false),
        Case(name: "자동 한→영", startIn: .korean, typed: "hello ", expected: "hello ",
             expectedSource: .english, thenType: "x", expectedAfter: "hello x", pressSwitch: false),
        Case(name: "정상 영어는 그대로", startIn: .english, typed: "the quick ", expected: "the quick ",
             expectedSource: .english, thenType: "x", expectedAfter: "the quick x", pressSwitch: false),
        Case(name: "정상 한국어는 그대로", startIn: .korean, typed: "dkssud ", expected: "안녕 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "안녕 하", pressSwitch: false),
        Case(name: "빠른 연속 입력", startIn: .english, typed: "gksrmf tkdeofh ", expected: "한글 상대로 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "한글 상대로 하", pressSwitch: false),
        Case(name: "문장", startIn: .english, typed: "apsbqk zlqhem dkdlzhsdml ", expected: "메뉴바 키보드 아이콘의 ",
             expectedSource: .korean, thenType: "", expectedAfter: "메뉴바 키보드 아이콘의 ", pressSwitch: false),
        Case(name: "⌃Space 뒤 이름+조사", startIn: .korean, typed: "dkssud ⇄ghosttyrk ", expected: "안녕 ghostty가 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "안녕 ghostty가 하", pressSwitch: false),
        Case(name: "한글로도 읽히는 이름+조사", startIn: .korean, typed: "dkssud ⇄slackeh ", expected: "안녕 slack도 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "안녕 slack도 하", pressSwitch: false),
        Case(name: "문장 맨 앞 이름+조사", startIn: .english, typed: "ghosttydptj ", expected: "ghostty에서 ",
             expectedSource: .korean, thenType: "", expectedAfter: "ghostty에서 ", pressSwitch: false),
        // Two keys are too few to judge alone, so they are the switch's.
        Case(name: "놓친 단어는 스위치", startIn: .english, typed: "rk ", expected: "가 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "가 하"),
        // The person's own list may know a word already; these keys are no one's word.
        Case(name: "변환 직후 지우고 다시 치면 그대로", startIn: .english, typed: "dkssudgktpdy …⌫⌫⌫⌫⌫⌫ⓔdkssudgktpdy ",
             expected: "dkssudgktpdy ", expectedSource: .english, thenType: "x", expectedAfter: "dkssudgktpdy x",
             pressSwitch: false, terminalOnly: true),
        Case(name: "다시 친 단어는 학습됨", startIn: .english, typed: "dkssudgktpdy ", expected: "dkssudgktpdy ",
             expectedSource: .english, thenType: "x", expectedAfter: "dkssudgktpdy x", pressSwitch: false,
             terminalOnly: true),
        Case(name: "커서를 움직인 뒤 스위치 = 커서 앞 단어", startIn: .english, typed: "the gk ◀▶", expected: "the 하 ",
             expectedSource: .korean, thenType: "", expectedAfter: "the 하 "),
        // Each case its own keys: the switch learns, and a learned word converts by itself.
        Case(name: "되돌아가 스위치 = 그 단어만", startIn: .english, typed: "the tk ◀", expected: "the 사 ",
             expectedSource: .korean, thenType: "", expectedAfter: "the 사 "),
        // The person's own (2026-10-29 ㅣlogitech, 2026-11-16 /ㅣlogin in Claude Code): a word
        // starting with ㅣ, switched in Ghostty, kept its first ㅣ. A bare prompt first.
        // The shell's own completion (zsh -f completes command names) after the fix.
        // Korean completion: 있스 shows 있습니다 ⇥, and Tab finishes it, even before a
        // terminal's label has found its place.
        Case(name: "자동완성 있스 탭", startIn: .korean, typed: "dlTtm⇥", expected: "있습니다",
             expectedSource: .korean, thenType: " ", expectedAfter: "있습니다 ", pressSwitch: false),
        Case(name: "한글 상태 ech 탭 완성", startIn: .korean, typed: "ech⇥", expected: "echo",
             expectedSource: .english, thenType: "", expectedAfter: "echo", pressSwitch: false, terminalOnly: true),
        // What Backspace leaves while a syllable is being composed (keyboard-itda quit).
        Case(name: "지움 ㅣ", startIn: .korean, typed: "/l⌫", expected: "/", expectedSource: .korean,
             thenType: "", expectedAfter: "/", pressSwitch: false, terminalOnly: true),
        Case(name: "지움 가 두 번", startIn: .korean, typed: "/rk⌫⌫", expected: "/", expectedSource: .korean,
             thenType: "", expectedAfter: "/", pressSwitch: false, terminalOnly: true),
        Case(name: "지움 가 한 번", startIn: .korean, typed: "/rk⌫", expected: "/ㄱ", expectedSource: .korean,
             thenType: "", expectedAfter: "/ㄱ", pressSwitch: false, terminalOnly: true),
        Case(name: "지움 이 끝 ㅐ", startIn: .korean, typed: "/lo⌫", expected: "/ㅣ", expectedSource: .korean,
             thenType: "", expectedAfter: "/ㅣ", pressSwitch: false, terminalOnly: true),
        Case(name: "지움 안 끝까지", startIn: .korean, typed: "/dks⌫⌫⌫", expected: "/", expectedSource: .korean,
             thenType: "", expectedAfter: "/", pressSwitch: false, terminalOnly: true),
        Case(name: "글칸 l 지우고 login", startIn: .korean, typed: "l⌫login", expected: "login",
             expectedSource: .english, thenType: "", expectedAfter: "login", pressSwitch: true),
        Case(name: "한글 상태 /login 스위치", startIn: .korean, typed: "/login", expected: "/login",
             expectedSource: .english, thenType: "", expectedAfter: "/login", terminalOnly: true),
        Case(name: "한글 상태 /l 지우고 login 스위치", startIn: .korean, typed: "/l⌫login", expected: "/login",
             expectedSource: .english, thenType: "", expectedAfter: "/login", terminalOnly: true),
        Case(name: "한글 상태 logitech 치는 중", startIn: .korean, typed: "logitech", expected: "logitech",
             expectedSource: .english, thenType: "", expectedAfter: "logitech", pressSwitch: false, terminalOnly: true),
        Case(name: "터미널 짧은 명령어", startIn: .korean, typed: "cd ", expected: "cd ",
             expectedSource: .english, thenType: "x", expectedAfter: "cd x", pressSwitch: false, terminalOnly: true),
        Case(name: "자동 직후 스위치 = 되돌리기", startIn: .english, typed: "rkskek ", expected: "rkskek ",
             expectedSource: .english, thenType: "", expectedAfter: "rkskek ", terminalOnly: true),
        Case(name: "되돌린 단어는 학습됨", startIn: .english, typed: "rkskek ", expected: "rkskek ",
             expectedSource: .english, thenType: "rkskek ", expectedAfter: "rkskek rkskek ", pressSwitch: false,
             terminalOnly: true),
        // Switched while typed: no space yet, the word and the source are already right, and
        // the last syllable is still composing (the next key joins it).
        Case(name: "치는 중 영→한", startIn: .english, typed: "dkssudgktpdy", expected: "안녕하세요",
             expectedSource: .korean, thenType: " gk", expectedAfter: "안녕하세요 하", pressSwitch: false),
        Case(name: "치는 중 영→한 받침 이어짐", startIn: .english, typed: "rkatkgkqslek", expected: "감사합니다",
             expectedSource: .korean, thenType: "", expectedAfter: "감사합니다", pressSwitch: false),
        Case(name: "치는 중 한→영", startIn: .korean, typed: "function", expected: "function",
             expectedSource: .english, thenType: " x", expectedAfter: "function x", pressSwitch: false),
        Case(name: "치는 중 한→영 이름+조사", startIn: .korean, typed: "pythondms ", expected: "python은 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "python은 하", pressSwitch: false),
        Case(name: "치는 중 바꾼 뒤 스위치 = 되돌리기", startIn: .english, typed: "dkssudgk", expected: "dkssudgk",
             expectedSource: .english, thenType: "", expectedAfter: "dkssudgk"),
        Case(name: "바르게 친 한국어는 그대로", startIn: .korean, typed: "rkatkgkqslek ", expected: "감사합니다 ",
             expectedSource: .korean, thenType: "gk", expectedAfter: "감사합니다 하", pressSwitch: false)
    ]

    struct Stop: Error { let reason: String }

    /// `--via-app --preview`: the installed app's label by the caret while a word is typed
    /// (no space), or after the caret is taken back to a word. The label's text is read
    /// from the app through Accessibility; `--shots` also saves a screenshot of each case
    /// to App/.build/probe.
    private static var always: Bool {
        UserDefaults(suiteName: "com.keyboarditda.mac")?.bool(forKey: "previewAlways") == true
    }

    private static var previewCases: [(name: String, startIn: InputMode, typed: String, label: String?)] { [
        ("한글 상태로 claude가", .korean, "clauderk", "claude가"),
        // The first key already shows: no Korean word starts with ㅔ, so it is p; a terminal
        // finds it from where the line started before.
        ("첫 키 ㅔ → p", .korean, "p", "p"),
        ("영문 상태로 안녕하세요", .english, "dkssudgktpdy", "안녕하세요"),
        ("한글 상태로 바르게 안녕하세요", .korean, "dkssudgktpdy", always ? "dkssudgktpdy" : nil),
        ("영문 상태로 바르게 hello", .english, "hello", always ? "ㅗ디ㅣㅐ" : nil),
        // Typed in the wrong mode, not sure enough to convert yet: the other reading, ⌘.
        ("한글 상태로 hell", .korean, "hell", "hell"),
        // The caret taken back to a word: what the switch would make of it.
        ("되돌아간 영문 단어 → 한", .english, "the gk ◀", "하"),
        ("되돌아간 한글 단어 → A", .korean, "dkssud ◀", "dkssud"),
        // The person's own case: ghostty typed in Korean mode, then (claude code) after it,
        // and the caret taken back over the brackets to the word, which converted at the
        // bracket: the label offers the other reading back.
        ("괄호 너머로 되돌아가기", .korean, "ghostty(claude code)" + String(repeating: "◀", count: 13), "홴ㅅ쇼"),
    ] }

    @MainActor
    private static func runPreview(sources: InputSources) async -> Bool {
        var failures = 0
        do {
            for (index, testCase) in previewCases.enumerated() {
                sources.select(.english)
                try await pause(80)
                try await clear()
                sources.select(testCase.startIn)
                try await pause(150)
                try await type(testCase.typed)
                // A terminal's caret is looked for again for up to 0.9 s.
                try await pause(inTerminal ? 1300 : 500)
                let frame = previewLabelFrame()
                let text = frame == nil ? nil : previewLabelText()
                if CommandLine.arguments.contains("--shots") {
                    let shot = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                        .appendingPathComponent("../probe/preview-\(index).png").standardized.path
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", shot]
                    try? capture.run()
                    capture.waitUntilExit()
                }
                let passed = text == testCase.label
                if !passed { failures += 1 }
                print("\(testCase.name)\t\(passed ? "통과" : "실패")\t말풍선 \(text ?? "없음") (기대: \(testCase.label ?? "없음"))\t위치 \(frame.map { "\($0)" } ?? "-")")
                // A space would convert it; clear instead.
                try await clear()
            }
        } catch let stop as Stop {
            print("중단: \(stop.reason)")
            failures += 1
        } catch {
            failures += 1
        }
        sources.restoreStartup()
        print(failures == 0 ? "모두 통과" : "실패 \(failures)건")
        return failures == 0
    }

    /// The installed app's small on-screen window, if any.
    private static func previewLabelFrame() -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        for window in windows where window[kCGWindowOwnerName as String] as? String == "keyboard-itda" {
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let height = bounds["Height"], height < 60, height > 10
            else { continue }
            return CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: height)
        }
        return nil
    }

    /// The label's word, read from the installed app's windows: the longest text there that
    /// is not the badge (한, A) or the hint (⌘).
    private static func previewLabelText() -> String? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.keyboarditda.mac").first
        else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var texts: [String] = []
        func walk(_ node: AXUIElement, depth: Int) {
            guard depth < 8 else { return }
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXValueAttribute as CFString, &value) == .success,
               let text = value as? String, !text.isEmpty {
                texts.append(text)
            }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children) == .success,
                  let list = children as? [AXUIElement] else { return }
            for child in list { walk(child, depth: depth + 1) }
        }
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AXUIElement] else { return nil }
        for window in list { walk(window, depth: 0) }
        return texts.filter { !["한", "A", "⌘"].contains($0) }.max { $0.count < $1.count }
    }

    /// `--via-app --keys <file>`: each line `korean|english<TAB>keys<TAB>expected` types
    /// the keys exactly (⌫ Backspace, ⇄ ⌃Space, … a pause) from that input source and checks
    /// what the field shows, for the cases a person reported (an extra Backspace needed,
    /// ㅣlogitech, keys lost after switching).
    @MainActor
    private static func runKeyCases(sources: InputSources) async -> Bool {
        let arguments = CommandLine.arguments
        guard let path = arguments.firstIndex(of: "--keys").map({ arguments[$0 + 1] }),
              let file = try? String(contentsOfFile: path, encoding: .utf8)
        else { print("키 파일 없음"); return false }
        let cases = file.split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
            .filter { $0.count >= 3 }
        let repeats = arguments.firstIndex(of: "--repeat").flatMap { Int(arguments[$0 + 1]) } ?? 1
        var right = 0, done = 0
        do {
            for fields in cases {
                for _ in 0..<repeats {
                    sources.select(.english)
                    try await pause(80)
                    try await clear()
                    sources.select(fields[0] == "korean" ? .korean : .english)
                    try await pause(150)
                    try await type(fields[1])
                    try await pause(settle + 300)
                    let shown = inTerminal ? readWrapped() : trimmed(ScreenText.focusedValue() ?? "?")
                    done += 1
                    let ok = shown.lowercased() == fields[2].lowercased()
                    if ok { right += 1 }
                    print("\(ok ? "✓" : "✗")\t\(fields[0] == "korean" ? "한" : "영")\t\(fields[1])\t기대 \(fields[2])\t→ \(shown)")
                }
            }
        } catch let stop as Stop {
            print("중단: \(stop.reason)")
        } catch {}
        sources.restoreStartup()
        print("경우 \(right)/\(done) 일치")
        return right == done
    }

    /// `--via-app --sentences <file> [--start english|korean] [--limit n]`: types each
    /// scenario sentence with real keys, never switching the input source (the person who
    /// forgot to), then a space, and prints what the field shows.
    @MainActor
    private static func runSentences(sources: InputSources) async -> Bool {
        let arguments = CommandLine.arguments
        guard let path = arguments.firstIndex(of: "--sentences").map({ arguments[$0 + 1] }),
              let file = try? String(contentsOfFile: path, encoding: .utf8)
        else { print("문장 파일 없음"); return false }
        let start: InputMode = arguments.firstIndex(of: "--start").map { arguments[$0 + 1] == "korean" ? .korean : .english } ?? .english
        let limit = arguments.firstIndex(of: "--limit").flatMap { Int(arguments[$0 + 1]) } ?? .max
        let sentences = file.split(separator: "\n").filter { !$0.hasPrefix("#") && $0.contains("\t") }
            .map { String($0.split(separator: "\t", maxSplits: 1)[1]) }.prefix(limit)
        var right = 0, done = 0
        do {
            for sentence in sentences {
                sources.select(.english)
                try await pause(80)
                try await clear()
                sources.select(start)
                try await pause(150)
                var keys = ""
                for character in sentence + " " {
                    if character.unicodeScalars.allSatisfy({ $0.value >= 0x1100 }),
                       let strokes = TwoSetKorean.decompose(String(character)) {
                        keys += strokes.typedText
                    } else {
                        keys.append(character)
                    }
                }
                try await type(keys)
                try await pause(settle + 300)
                let shown = inTerminal ? readWrapped() : trimmed(ScreenText.focusedValue() ?? "?")
                done += 1
                let ok = shown.lowercased() == sentence.lowercased()
                if ok { right += 1 }
                print("\(ok ? "✓" : "✗")\t\(sentence)\t→ \(shown)")
            }
        } catch let stop as Stop {
            print("중단: \(stop.reason)")
        } catch {}
        sources.restoreStartup()
        print("문장 \(right)/\(done) 일치")
        return right == done
    }

    /// A terminal's prompt line, joined back where it wrapped.
    private static func readWrapped() -> String {
        let rows = (ScreenText.focusedValue() ?? "").split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0.reversed().drop { $0 == " " }.reversed()) }
            .filter { !$0.isEmpty }
        var line = rows.joined()
        if line.hasPrefix("> ") { line.removeFirst(2) }
        return trimmed(line)
    }

    /// `--terminal`: the same cases at a bare zsh prompt in Terminal.app, the path a
    /// terminal takes (no Accessibility check, mode from TIS). Comparisons drop trailing
    /// spaces, which a terminal line does not keep apart from the empty rest of the line.
    nonisolated(unsafe) private static var inTerminal = false
    /// `--ghostty`: the terminal cases in a separate Ghostty instance.
    nonisolated(unsafe) private static var inGhostty = false
    private static var appID: String {
        inGhostty ? "com.mitchellh.ghostty" : inTerminal ? "com.apple.Terminal" : "com.apple.TextEdit"
    }
    /// Terminal windows are told this title by probe.sh; keys go nowhere else, so another
    /// window of the same app (this very session's Ghostty) is never typed into.
    static let windowTitle = "keyboard-itda-probe"
    /// How long the screen gets before it is read. Ghostty refreshes what it reports
    /// through Accessibility well after it draws.
    private static var settle: UInt64 { inGhostty ? 1000 : 200 }

    /// `--via-app`: leave the conversion to the installed, running keyboard-itda.app: type
    /// the keys, tap right ⌘, and read the screen. Covers the event tap, the buffer and the
    /// hotkey, which the default mode skips by calling the converter directly.
    nonisolated(unsafe) private static var viaApp = false

    /// `--probe-close-terminal`: closes the probe's own Terminal windows (titled after
    /// probe.command) once its shell has ended; other windows are left alone.
    static func closeTerminalWindows() {
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal") {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            for window in attribute(element, kAXWindowsAttribute) as? [AXUIElement] ?? []
            where (attribute(window, kAXTitleAttribute) as? String)?.contains("probe") == true {
                if let close = attribute(window, kAXCloseButtonAttribute) {
                    AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString)
                }
            }
        }
    }

    static func run() {
        inGhostty = CommandLine.arguments.contains("--ghostty")
        inTerminal = inGhostty || CommandLine.arguments.contains("--terminal")
        viaApp = CommandLine.arguments.contains("--via-app")
        // Each result line as soon as it is known, even through a pipe.
        setvbuf(stdout, nil, _IOLBF, 0)
        // A run that stops making progress (once it sat for minutes typing nothing) records
        // where its threads are and ends, rather than holding the probe window open.
        let limit = CommandLine.arguments.firstIndex(of: "--limit-s")
            .flatMap { Double(CommandLine.arguments[$0 + 1]) } ?? 180
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
            let out = FileManager.default.currentDirectoryPath + "/App/.build/probe/hang-sample.txt"
            let sample = Process()
            sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            sample.arguments = [String(getpid()), "2", "-file", out]
            try? sample.run()
            sample.waitUntilExit()
            print("중단: \(Int(limit))초 넘게 걸려 멈춤 (스레드 기록 \(out))")
            exit(2)
        }
        Task { @MainActor in
            let passed = await runAll()
            exit(passed ? 0 : 1)
        }
        RunLoop.main.run()
    }

    @MainActor
    private static func runAll() async -> Bool {
        let sources = InputSources()
        let converter = Converter(inputSources: sources)
        var failures = 0
        print("case\tresult\tscreen\tsource\tafter\tscreen_check\ttotal_ms")
        if CommandLine.arguments.contains("--preview") { return await runPreview(sources: sources) }
        if CommandLine.arguments.contains("--sentences") { return await runSentences(sources: sources) }
        if CommandLine.arguments.contains("--keys") { return await runKeyCases(sources: sources) }
        do {
            // A terminal has no screen check, so a wrong buffer is not caught there.
            let automatic = CommandLine.arguments.contains("--auto")
            let chosen = automatic ? automaticCases : cases
            // Through the app, a word ended by a space is the automatic list's business.
            // `--only <text>`: just the cases whose name has it, to repeat one.
            let only = CommandLine.arguments.firstIndex(of: "--only").map { CommandLine.arguments[$0 + 1] }
            for testCase in chosen where only.map(testCase.name.contains) ?? true
                && !((inTerminal || viaApp) && testCase.buffer != nil)
                && !(viaApp && !automatic && testCase.typed.hasSuffix(" ")) && !(testCase.terminalOnly && !inTerminal) {
                let line = try await run(testCase, sources: sources, converter: converter)
                if !line.passed { failures += 1 }
                print(line.text)
            }
        } catch let stop as Stop {
            print("중단: \(stop.reason)")
            failures += 1
        } catch {
            failures += 1
        }
        sources.restoreStartup()
        print(failures == 0 ? "모두 통과" : "실패 \(failures)건")
        return failures == 0
    }

    @MainActor
    private static func run(_ testCase: Case, sources: InputSources,
                            converter: Converter) async throws -> (passed: Bool, text: String) {
        sources.select(.english)
        try await pause(80)
        try await clear()
        sources.select(testCase.startIn)
        try await pause(150)
        try await type(testCase.typed)
        try await pause(150)
        let before = read()
        let sourceBefore = InputSources.currentID() ?? "?"

        let record: ConversionRecord?
        if viaApp {
            // A wrong buffer cannot be handed to the app; those cases are skipped below.
            if testCase.pressSwitch {
                try tapRightCommand()
                try await pause(150)
            }
            record = nil
        } else {
            var buffer = WordBuffer()
            for character in testCase.buffer ?? testCase.typed {
                if character == " " {
                    buffer.boundary(character, at: ProcessInfo.processInfo.systemUptime)
                } else {
                    buffer.type(character)
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            let plans: [(InputMode, ReplacementPlan)] = buffer.target(now: now, window: 3).map { target in
                [InputMode.english, .korean].compactMap { mode in
                    ManualConversion.plan(word: target.word, trailing: target.trailing, screen: mode).map { (mode, $0) }
                }
            } ?? []
            record = await withCheckedContinuation { continuation in
                converter.convert(kind: .manual, plans: plans, triggeredAt: now, replaced: {}) { record, _ in
                    continuation.resume(returning: record)
                }
            }
        }
        try await pause(settle)
        let screen = read()
        let source = sources.currentMode
        // Ghostty draws a composing syllable apart from the terminal text and reports it
        // only once committed, so a space ends it before reading.
        let commitAfter = inGhostty && testCase.expectedSource == .korean && !testCase.thenType.isEmpty
        try await type(testCase.thenType + (commitAfter ? " " : ""))
        try await pause(settle)
        let after = read()

        let expected = inTerminal ? trimmed(testCase.expected) : testCase.expected
        let expectedAfter = inTerminal ? trimmed(testCase.expectedAfter) : testCase.expectedAfter
        // Case is not compared: TextEdit capitalises the first word of a sentence however
        // it was typed (figma␣ → Figma␣), as it would for a person typing it in English.
        let passed = screen.lowercased() == expected.lowercased() && source == testCase.expectedSource
            && after.lowercased() == expectedAfter.lowercased()
        let text = [testCase.name, passed ? "통과" : "실패",
                    mark(screen, expected), mark(name(source), name(testCase.expectedSource)),
                    mark(after, expectedAfter), record?.screenCheck.rawValue ?? "앱",
                    record.map { String(format: "%.1f", $0.replaceMs) } ?? "-",
                    "| 변환 전 화면 \"\(before)\" 소스 \(sourceBefore.split(separator: ".").last ?? "?")"
                    + (record.map { " → \($0.direction) 삭제 \($0.deleteCount) \($0.result.rawValue)" } ?? "")].joined(separator: "\t")
        return (passed, text)
    }

    /// Stops unless the probe's own window has keyboard focus.
    /// The Ghostty instance probe.sh started for probe.command.
    nonisolated(unsafe) private static let ghosttyProbePID: pid_t? = {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-nf", "ghostty.*probe.command"]
        let pipe = Pipe()
        task.standardOutput = pipe
        try? task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(data: data, encoding: .utf8).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }()

    @MainActor
    private static func guardFocus() throws {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == appID else {
            throw Stop(reason: "\(appID)이 앞에 있지 않아 멈춤")
        }
        guard inTerminal else { return }
        // Ghostty replaces the title the probe's shell sets with the folder (`~`), so its
        // window is known by its own process: the instance started for probe.command.
        if inGhostty {
            guard front.processIdentifier == ghosttyProbePID else {
                throw Stop(reason: "시험 창이 아닌 창에 포커스가 있어 멈춤")
            }
            return
        }
        var window: CFTypeRef?
        var title: CFTypeRef?
        let app = AXUIElementCreateApplication(front.processIdentifier)
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
              (title as? String)?.contains(windowTitle) == true
        else { throw Stop(reason: "시험 창이 아닌 창에 포커스가 있어 멈춤") }
    }

    /// Right ⌘ pressed and released alone: the app's conversion key.
    @MainActor
    private static func tapRightCommand() throws {
        try guardFocus()
        let source = CGEventSource(stateID: .hidSystemState)
        for (down, flags) in [(true, CGEventFlags.maskCommand), (false, [])] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_RightCommand), keyDown: down)
            event?.type = .flagsChanged
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    @MainActor
    private static func clear() async throws {
        if inTerminal {
            try press(kVK_ANSI_U, flags: .maskControl)  // the tty's line kill
            try await pause(80)
            return
        }
        // Select-all can miss right after a conversion; clear until the field is empty.
        for _ in 0..<3 where ScreenText.focusedValue()?.isEmpty == false {
            try press(kVK_ANSI_A, flags: .maskCommand)
            try await pause(40)
            try press(kVK_Delete)
            try await pause(80)
        }
    }

    /// The field, or in a terminal the line being typed.
    private static func read() -> String {
        let value = ScreenText.focusedValue() ?? "?"
        guard inTerminal else { return value }
        var line = String(value.split(separator: "\n", omittingEmptySubsequences: false)
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "")
        if line.hasPrefix("> ") { line.removeFirst(2) }  // the probe shell's prompt
        return trimmed(line)
    }

    private static func trimmed(_ text: String) -> String {
        String(text.reversed().drop { $0 == " " }.reversed())
    }

    private static func mark(_ got: String, _ wanted: String) -> String {
        let shown = got.replacingOccurrences(of: "\n", with: "⏎")
        return got.lowercased() == wanted.lowercased() ? "✓ \(shown)" : "✗ \(shown) (기대: \(wanted))"
    }

    static func name(_ mode: InputMode?) -> String {
        switch mode {
        case .korean: "한"
        case .english: "영"
        case nil: "?"
        }
    }

    // MARK: Typing, only ever into the probe's own window

    @MainActor
    private static func type(_ text: String) async throws {
        for character in text {
            // ⇄ presses the system's input source shortcut (⌃Space), as a person would.
            if character == "⇄" {
                try press(kVK_Space, flags: .maskControl)
                try await pause(150)
                continue
            }
            // ⇥ is Tab.
            if character == "⇥" {
                try press(kVK_Tab)
                try await pause(60)
                continue
            }
            // ⌫ is Backspace; … waits as a person reading the screen would.
            if character == "⌫" {
                try press(kVK_Delete)
                try await pause(60)
                continue
            }
            // ⓔ switches to English the way keyboard-itda does (TSM), apart from ⌃Space.
            if character == "ⓔ" {
                InputSources().select(.english)
                try await pause(150)
                continue
            }
            // ◀ ▶ move the caret, which drops the word from the buffer.
            if character == "◀" || character == "▶" {
                try press(character == "◀" ? kVK_LeftArrow : kVK_RightArrow)
                try await pause(60)
                continue
            }
            if character == "…" {
                try await pause(400)
                continue
            }
            guard let key = USKeyboard.key(for: character) else { throw Stop(reason: "모르는 글자 \(character)") }
            try press(key.keyCode, flags: key.shift ? .maskShift : [])
            try await pause(keyPause)
        }
    }

    @MainActor
    private static func press(_ keyCode: Int, flags: CGEventFlags = []) throws {
        // Never type into anything else the person may have brought forward.
        try guardFocus()
        let source = CGEventSource(stateID: .hidSystemState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: keyDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    /// `--key-ms n`: the gap between keys, 15 ms unless given (a person types 80–200).
    private static let keyPause: UInt64 = CommandLine.arguments.firstIndex(of: "--key-ms")
        .flatMap { UInt64(CommandLine.arguments[$0 + 1]) } ?? 15

    private static func pause(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }
}
#endif
