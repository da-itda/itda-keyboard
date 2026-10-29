#if DEBUG
import AppKit
import Carbon
import KeyboardItdaEngine

/// `keyboard-itda --probe-switch [method …]`: how reliably each switching method makes the
/// focused app type in the new language.
///
/// The truth is what a typed `r` turns into (ㄱ or r), never what TIS reports: TIS is the
/// thing that goes wrong. Each trial switches to the opposite of the last observed mode,
/// types `r` 40 ms later and again 400 ms later, and records both.
enum SwitchProbe {
    static let methods = ["tis", "tsm", "both", "tsm+tis", "shortcut"]

    static func run() {
        if CommandLine.arguments.contains("--stress") {
            Task { @MainActor in
                await stress()
                exit(0)
            }
            RunLoop.main.run()
        }
        if CommandLine.arguments.contains("--after-tsm") {
            Task { @MainActor in
                await hotkeyAfterSwitch()
                exit(0)
            }
            RunLoop.main.run()
        }
        let asked = CommandLine.arguments.drop { $0 != "--probe-switch" }.dropFirst().filter { methods.contains($0) }
        Task { @MainActor in
            await runAll(asked.isEmpty ? methods : Array(asked))
            exit(0)
        }
        RunLoop.main.run()
    }

    @MainActor
    private static func runAll(_ chosen: [String]) async {
        let sources = InputSources()
        do {
            try press(kVK_ANSI_A, flags: .maskCommand)
            try press(kVK_Delete)
            try await pause(100)
            var actual = try await observe()
            for method in chosen {
                var early = 0, late = 0, tisRight = 0
                let trials = 8
                var marks: [String] = []
                for _ in 0..<trials {
                    let target: InputMode = actual == .korean ? .english : .korean
                    select(target, method: method, believed: actual)
                    try await pause(40)
                    let first = try await observe()
                    try await pause(360)
                    let second = try await observe()
                    if InputSources.mode(for: InputSources.currentID()) == target { tisRight += 1 }
                    if first == target { early += 1 }
                    if second == target { late += 1 }
                    marks.append((first == target ? "✓" : "✗") + (second == target ? "✓" : "✗"))
                    actual = second
                }
                print("\(method)\t40ms \(early)/\(trials)\t400ms \(late)/\(trials)\tTIS 보고 일치 \(tisRight)/\(trials)\t\(marks.joined(separator: " "))")
            }
        } catch {
            print("중단: \(error)")
        }
        sources.restoreStartup()
    }

    /// `--probe-switch --after-tsm`: after keyboard-itda switches with TSM, does the
    /// person's own ⌃Space still go back? Each trial: TSM to the other mode, then ⌃Space
    /// the way a person presses it, and the typed `r` tells where each one landed.
    @MainActor
    private static func hotkeyAfterSwitch() async {
        let method = CommandLine.arguments.last.flatMap { methods.contains($0) ? $0 : nil } ?? "tsm"
        print("방식 \(method)")
        let sources = InputSources()
        do {
            try press(kVK_ANSI_A, flags: .maskCommand)
            try press(kVK_Delete)
            try await pause(100)
            var actual = try await observe()
            var tsmOK = 0, hotkeyOK = 0, marks: [String] = []
            let trials = 8
            for _ in 0..<trials {
                let target: InputMode = actual == .korean ? .english : .korean
                select(target, method: method, believed: actual)
                try await pause(300)
                let afterTSM = try await observe()
                if afterTSM == target { tsmOK += 1 }
                try press(kVK_Space, flags: .maskControl)
                try await pause(300)
                let afterHotkey = try await observe()
                let back: InputMode? = afterTSM == .korean ? .english : .korean
                if afterHotkey == back { hotkeyOK += 1 }
                marks.append("\(Probe.name(afterTSM))→\(Probe.name(afterHotkey))")
                actual = afterHotkey
            }
            print("전환 \(tsmOK)/\(trials)\t그 뒤 ⌃Space로 돌아감 \(hotkeyOK)/\(trials)\t\(marks.joined(separator: " "))")
        } catch {
            print("중단: \(error)")
        }
        sources.restoreStartup()
    }

    /// `--probe-switch --stress [n] [--gap ms] [--pairs] [method]`: what switching costs
    /// macOS's own input source label (CursorUIViewService, which draws it by the caret on
    /// every switch): its CPU and memory before, halfway, right after n switches `--gap` ms
    /// apart (50), and 10 s later. `--pairs`: each time there and back 20 ms apart, as a
    /// word typed in Korean mode and fixed to Korean was. No keys are typed.
    @MainActor
    private static func stress() async {
        let arguments = CommandLine.arguments
        let count = arguments.firstIndex(of: "--stress").flatMap { Int(arguments[min($0 + 1, arguments.count - 1)]) } ?? 500
        let method = arguments.last.flatMap { methods.contains($0) ? $0 : nil } ?? "tsm"
        let gap = arguments.firstIndex(of: "--gap").flatMap { UInt64(arguments[$0 + 1]) } ?? 50
        let pairs = arguments.contains("--pairs")
        func service() -> String {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/ps")
            task.arguments = ["-axo", "pid=,pcpu=,rss=,comm="]
            let pipe = Pipe()
            task.standardOutput = pipe
            try? task.run()
            // Read before waiting: ps fills the pipe and would wait on us as we wait on it.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            guard let line = text.split(separator: "\n").first(where: { $0.hasSuffix("CursorUIViewService") }) else { return "없음" }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            return "pid \(parts[0]) CPU \(parts[1])% \((Int(parts[2]) ?? 0) / 1024)MB"
        }
        let sources = InputSources()
        print("방식 \(method), \(count)번, 간격 \(gap)ms\(pairs ? ", 왕복" : "")")
        print("전\t\(service())")
        do {
            var mode: InputMode = sources.currentMode ?? .english
            for index in 0..<count {
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
                    throw Probe.Stop(reason: "TextEdit이 앞에 있지 않아 멈춤 (\(index)번째)")
                }
                mode = mode == .korean ? .english : .korean
                select(mode, method: method, believed: mode == .korean ? .english : .korean)
                if pairs {
                    try await pause(20)
                    mode = mode == .korean ? .english : .korean
                    select(mode, method: method, believed: mode == .korean ? .english : .korean)
                }
                try await pause(gap)
                if index == count / 2 { print("중간\t\(service())") }
            }
            print("직후\t\(service())")
            try await pause(10_000)
            print("10초 뒤\t\(service())")
        } catch {
            print("중단: \(error)")
        }
        sources.restoreStartup()
    }

    /// Types `r` and reads which language it came out in.
    @MainActor
    private static func observe() async throws -> InputMode? {
        try press(kVK_ANSI_R)
        try await pause(60)
        switch ScreenText.focusedValue()?.last {
        case "ㄱ": return .korean
        case "r": return .english
        default: return nil
        }
    }

    @MainActor
    private static func select(_ mode: InputMode, method: String, believed: InputMode?) {
        let id = mode == .korean ? InputSources.koreanID : "com.apple.keylayout.ABC"
        let filter = [kTISPropertyInputSourceID: id] as CFDictionary
        guard let source = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.first
        else { return }
        switch method {
        case "tis":
            TISSelectInputSource(source)
        case "tsm":
            _ = FocusedAppSwitch.select(source)
        case "both":
            TISSelectInputSource(source)
            _ = FocusedAppSwitch.select(source)
        case "tsm+tis":
            // The app first, then the system's own record, which ⌃Space goes back from.
            _ = FocusedAppSwitch.select(source)
            TISSelectInputSource(source)
        case "shortcut":
            // The observed mode is known to be the other one, so "previous" is the target.
            if believed != mode { _ = EventPoster.previousInputSourceShortcut() }
        default:
            break
        }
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
