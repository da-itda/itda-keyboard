#if DEBUG
import AppKit
import Carbon
import KeyboardItdaEngine

/// `keyboard-itda --probe-inject`: which virtual key code lets a Unicode text event through
/// whatever input method is really active. Each trial types `r` first (ㄱ composing in Korean
/// mode, r in English), then posts 안녕 as one event, then reads the field.
enum InjectProbe {
    static func run() {
        Task { @MainActor in
            await runAll()
            exit(0)
        }
        RunLoop.main.run()
    }

    @MainActor
    private static func runAll() async {
        let candidates: [(String, Int)] = [
            ("0 (a)", 0), ("F20", kVK_F20)
        ]
        let sources = InputSources()
        for (name, keyCode) in candidates {
            var results: [String] = []
            for trial in 0..<4 {
                do {
                    try press(kVK_ANSI_A, flags: .maskCommand)
                    try press(kVK_Delete)
                    try await pause(80)
                    TISSelectInputSource(source(trial % 2 == 0 ? InputSources.koreanID : "com.apple.keylayout.ABC"))
                    try await pause(150)
                    try press(kVK_ANSI_R)
                    try await pause(80)
                    inject("안녕", keyCode: keyCode)
                    try await pause(150)
                    let value = ScreenText.focusedValue() ?? "?"
                    let good = value == "ㄱ안녕" || value == "r안녕"
                    results.append("\(good ? "✓" : "✗")\(value)")
                } catch {
                    print("중단: \(error)")
                    sources.restoreStartup()
                    return
                }
            }
            print("\(name)\t\(results.joined(separator: "  "))")
        }
        // Commit before Backspace: type 가 (composing) in Korean mode, try to commit it,
        // press Backspace once. A committed syllable goes whole; a composing one loses ㅏ.
        let commits: [(String, () -> Void)] = [
            ("없음", {}),
            ("F20 빈 문자열", { inject("", keyCode: kVK_F20) }),
            ("F20 키만", { plainKey(kVK_F20) })
        ]
        for (name, commit) in commits {
            var results: [String] = []
            for _ in 0..<3 {
                do {
                    try press(kVK_ANSI_A, flags: .maskCommand)
                    try press(kVK_Delete)
                    try await pause(80)
                    TISSelectInputSource(source(InputSources.koreanID))
                    try await pause(150)
                    try press(kVK_ANSI_D)
                    try press(kVK_ANSI_K)
                    try press(kVK_ANSI_R)
                    try press(kVK_ANSI_K)
                    try await pause(80)
                    commit()
                    try await pause(30)
                    try press(kVK_Delete)
                    try await pause(150)
                    let value = ScreenText.focusedValue() ?? "?"
                    results.append("\(value == "아" ? "✓" : "✗")\(value)")
                } catch {
                    print("중단: \(error)")
                    sources.restoreStartup()
                    return
                }
            }
            print("확정 \(name)\t\(results.joined(separator: "  "))")
        }
        sources.restoreStartup()
    }

    private static func plainKey(_ keyCode: Int) {
        let events = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: events, virtualKey: CGKeyCode(keyCode), keyDown: down)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func source(_ id: String) -> TISInputSource {
        let filter = [kTISPropertyInputSourceID: id] as CFDictionary
        return (TISCreateInputSourceList(filter, false)!.takeRetainedValue() as! [TISInputSource])[0]
    }

    private static func inject(_ text: String, keyCode: Int) {
        let units = Array(text.utf16)
        let events = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: events, virtualKey: CGKeyCode(keyCode), keyDown: down)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event?.post(tap: .cghidEventTap)
        }
    }

    @MainActor
    private static func press(_ keyCode: Int, flags: CGEventFlags = []) throws {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
            throw Probe.Stop(reason: "TextEdit이 앞에 있지 않아 멈춤")
        }
        let events = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: events, virtualKey: CGKeyCode(keyCode), keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func pause(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }
}
#endif
