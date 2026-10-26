#if DEBUG
import AppKit
import Carbon
import KeyboardItdaEngine

/// `keyboard-itda --probe-switch`: one switch at a time, how each method behaves. After each
/// switch it samples what TIS reports, then types `r` and reads whether ㄱ or r landed.
enum SwitchProbe {
    static func run() {
        Task { @MainActor in
            await runAll()
            exit(0)
        }
        RunLoop.main.run()
    }

    @MainActor
    private static func runAll() async {
        let focus = FocusedAppSwitch.keyFocusPID().flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        print("key focus: \(focus ?? "?")")
        let methods = CommandLine.arguments.last.map { $0.hasPrefix("--") ? ["hotkey", "tsm", "tis"] : [$0] } ?? []
        for method in methods {
          for firstKeyDelay in [30, 150] as [UInt64] {
            for target in [InputMode.korean, .english, .korean, .english, .english, .korean] {
                do {
                    try await clear()
                    let ok = select(target, method: method)
                    var samples: [String] = []
                    var waited: UInt64 = 0
                    for wait in [0, firstKeyDelay] as [UInt64] {
                        try await pause(wait - waited)
                        waited = wait
                        samples.append("\(wait)ms:\(short(InputSources.currentID()))")
                    }
                    try press(kVK_ANSI_R)
                    try await pause(150)
                    let typed = ScreenText.focusedValue() ?? "?"
                    let landed = typed == "ㄱ" ? "한" : typed == "r" ? "영" : "?(\(typed))"
                    print("\(method)\t첫키 \(firstKeyDelay)ms\t→\(target == .korean ? "한" : "영")\tok=\(ok)\t\(samples.joined(separator: " "))\t첫 키: \(landed)\t\(landed == (target == .korean ? "한" : "영") ? "✓" : "✗")")
                } catch {
                    print("중단: \(error)")
                    return
                }
            }
          }
        }
    }

    @MainActor
    private static func select(_ mode: InputMode, method: String) -> Bool {
        let id = mode == .korean ? InputSources.koreanID : "com.apple.keylayout.ABC"
        let filter = [kTISPropertyInputSourceID: id] as CFDictionary
        guard let source = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.first
        else { return false }
        if method == "tsm" { return FocusedAppSwitch.select(source) }
        if method == "hotkey" {
            // ⌃Space, "select the previous input source": the path a person's own switch takes.
            if InputSources.currentID() == id { return true }
            let events = CGEventSource(stateID: .hidSystemState)
            for (key, down, flags) in [(kVK_Control, true, CGEventFlags.maskControl), (kVK_Space, true, .maskControl),
                                       (kVK_Space, false, .maskControl), (kVK_Control, false, [])] {
                let event = CGEvent(keyboardEventSource: events, virtualKey: CGKeyCode(key), keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
            return true
        }
        return TISSelectInputSource(source) == noErr
    }

    @MainActor
    private static func clear() async throws {
        // No Escape: the Korean IME can be set to switch to ABC on Escape.
        try press(kVK_ANSI_A, flags: .maskCommand)
        try press(kVK_Delete)
        try await pause(120)
    }

    private static func short(_ id: String?) -> String {
        guard let id else { return "?" }
        return id == InputSources.koreanID ? "한" : id.hasSuffix("ABC") ? "영" : id
    }

    @MainActor
    private static func press(_ keyCode: Int, flags: CGEventFlags = []) throws {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
            throw Probe.Stop(reason: "TextEdit이 앞에 있지 않아 멈춤")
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
