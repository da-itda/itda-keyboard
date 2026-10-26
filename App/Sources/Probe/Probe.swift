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

    struct Stop: Error { let reason: String }

    static func run() {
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
        do {
            for testCase in cases {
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
        try press(kVK_ANSI_A, flags: .maskCommand)
        try press(kVK_Delete)
        try await pause(80)
        sources.select(testCase.startIn)
        try await pause(150)
        try await type(testCase.typed)
        try await pause(150)
        let before = ScreenText.focusedValue() ?? "?"
        let sourceBefore = InputSources.currentID() ?? "?"

        var buffer = WordBuffer()
        for character in testCase.buffer ?? testCase.typed {
            if character == " " {
                buffer.boundary(character, at: ProcessInfo.processInfo.systemUptime)
            } else {
                buffer.type(character)
            }
        }
        let record = await withCheckedContinuation { continuation in
            converter.convert(buffer: buffer, triggeredAt: ProcessInfo.processInfo.systemUptime) {
                continuation.resume(returning: $0)
            }
        }
        try await pause(200)
        let screen = ScreenText.focusedValue() ?? "?"
        let source = sources.currentMode
        try await type(testCase.thenType)
        try await pause(200)
        let after = ScreenText.focusedValue() ?? "?"

        let passed = screen == testCase.expected && source == testCase.expectedSource
            && after == testCase.expectedAfter
        let text = [testCase.name, passed ? "통과" : "실패",
                    mark(screen, testCase.expected), mark(name(source), name(testCase.expectedSource)),
                    mark(after, testCase.expectedAfter), record.screenCheck.rawValue,
                    String(format: "%.1f", record.totalMs),
                    "| 변환 전 화면 \"\(before)\" 소스 \(sourceBefore.split(separator: ".").last ?? "?")"
                    + " → \(record.direction) 삭제 \(record.deleteCount) \(record.result.rawValue)"].joined(separator: "\t")
        return (passed, text)
    }

    private static func mark(_ got: String, _ wanted: String) -> String {
        got == wanted ? "✓ \(got)" : "✗ \(got) (기대: \(wanted))"
    }

    private static func name(_ mode: InputMode?) -> String {
        switch mode {
        case .korean: "한"
        case .english: "영"
        case nil: "?"
        }
    }

    // MARK: Typing, only ever into TextEdit

    @MainActor
    private static func type(_ text: String) async throws {
        for character in text {
            guard let key = USKeyboard.key(for: character) else { throw Stop(reason: "모르는 글자 \(character)") }
            try press(key.keyCode, flags: key.shift ? .maskShift : [])
            try await pause(15)
        }
    }

    @MainActor
    private static func press(_ keyCode: Int, flags: CGEventFlags = []) throws {
        // Never type into anything else the person may have brought forward.
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
            throw Stop(reason: "TextEdit이 앞에 있지 않아 멈춤")
        }
        let source = CGEventSource(stateID: .hidSystemState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: keyDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func pause(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }
}
#endif
