#if DEBUG
import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine

/// `keyboard-itda --probe-commit` (through Tools/probe.sh with `--terminal` or alone for
/// TextEdit): what ends a syllable being composed before Backspace reaches the app. Each
/// trial types `pyth` in Korean mode (ㅔㅛ소, 소 composing), tries one way, sends the
/// Backspaces, and reads what is left; nothing left is right.
enum CommitProbe {
    static func run() {
        Task { @MainActor in
            await runAll()
            exit(0)
        }
        RunLoop.main.run()
    }

    private static var terminal: Bool { CommandLine.arguments.contains("--terminal") || CommandLine.arguments.contains("--ghostty") }
    private static var appID: String { terminal ? "com.apple.Terminal" : "com.apple.TextEdit" }

    @MainActor
    private static func runAll() async {
        let sources = InputSources()
        let ways: [(String, Int, () -> Void)] = [
            ("TIS 영문만", 3, { sources.select(.english) }),
            ("TIS 영문 + 오른쪽 ⌘", 3, { sources.select(.english); tapModifier(kVK_RightCommand, .maskCommand) }),
            ("오른쪽 ⌘ + TIS 영문", 3, { tapModifier(kVK_RightCommand, .maskCommand); sources.select(.english) }),
            ("한글 그대로 자소 단위", 4, {}),
        ]
        for (name, backspaces, way) in ways {
            var results: [String] = []
            for _ in 0..<3 {
                do {
                    try clear()
                    try await pause(80)
                    sources.select(.korean)
                    try await pause(150)
                    for key in [kVK_ANSI_P, kVK_ANSI_Y, kVK_ANSI_T, kVK_ANSI_H] {
                        try press(key)
                        try await pause(15)
                    }
                    try await pause(100)
                    way()
                    try await pause(30)
                    for _ in 0..<backspaces { try press(kVK_Delete, injected: true) }
                    try await pause(250)
                    results.append(line())
                } catch {
                    print("중단: \(error)")
                    sources.restoreStartup()
                    return
                }
            }
            print("\(name)\t\(results.map { $0.isEmpty ? "✓" : "✗\($0)" }.joined(separator: " "))")
        }
        try? clear()
        sources.restoreStartup()
    }

    private static func line() -> String {
        let value = ScreenText.focusedValue() ?? "?"
        guard terminal else { return value }
        var last = String(value.split(separator: "\n", omittingEmptySubsequences: false)
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "")
        if last.hasPrefix("> ") { last.removeFirst(2) } else if last == ">" { last = "" }
        return last.trimmingCharacters(in: .whitespaces)
    }

    @MainActor
    private static func clear() throws {
        if terminal { return try press(kVK_ANSI_U, flags: .maskControl) }
        try press(kVK_ANSI_A, flags: .maskCommand)
        try press(kVK_Delete)
    }

    struct NotFront: Error {}

    @MainActor
    private static func press(_ keyCode: Int, flags: CGEventFlags = [], injected: Bool = false) throws {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == appID else { throw NotFront() }
        if terminal {
            var window: CFTypeRef?
            var title: CFTypeRef?
            let app = AXUIElementCreateApplication(NSWorkspace.shared.frontmostApplication!.processIdentifier)
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
                  let window, CFGetTypeID(window) == AXUIElementGetTypeID(),
                  AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
                  (title as? String)?.contains(Probe.windowTitle) == true
            else { throw NotFront() }
        }
        let source = CGEventSource(stateID: injected ? .privateState : .hidSystemState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: keyDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func tapModifier(_ keyCode: Int, _ flag: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        for (down, flags) in [(true, flag), (false, CGEventFlags())] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: down)
            event?.type = .flagsChanged
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func pause(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }
}
#endif
