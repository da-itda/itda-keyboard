import Carbon.HIToolbox
import CoreGraphics

/// Posts Backspaces and text as keyboard events, tagged so the tap ignores them.
enum EventPoster {
    /// One event can carry at most 20 UTF-16 units of text.
    private static let maximumChunk = 20

    /// The key code text events ride on. Key code 0 is `a`, and the Korean IME takes it as ㅁ
    /// instead of the text (probe, macOS 27). 0x34 is on no current keyboard and both input
    /// methods pass its text through; F20 also did but is a key people bind. An event with
    /// no text must never be sent on it: 0x34 was the old PowerBook keypad Enter, and
    /// TextEdit types a newline for it.
    private static let textKeyCode: CGKeyCode = 0x34

    /// - Parameter paced: a few milliseconds between keys, for a terminal: posted back to
    ///   back, the Backspaces and the text after them reach the program as one read, and a
    ///   full-screen one (Claude Code's input) dropped them (`offfmf` left as typed).
    static func backspaces(_ count: Int, paced: Bool = false) {
        guard count > 0 else { return }
        let source = CGEventSource(stateID: .privateState)
        for _ in 0..<count {
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true))
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: false))
            if paced { usleep(pace) }
        }
    }

    /// Forward Delete once: takes away text selected after the caret, such as the rest of an
    /// address a browser's address bar fills in as the person types (dri, then ve.google.com
    /// selected), which the first Backspace would take instead of a letter (ㅇdri left).
    /// Nothing selected at the end of the text, it does nothing.
    static func forwardDelete() {
        let source = CGEventSource(stateID: .privateState)
        post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ForwardDelete), keyDown: true))
        post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ForwardDelete), keyDown: false))
    }

    /// ⌘A: selects the whole field, so the text typed next replaces all of it.
    static func selectAll() {
        let source = CGEventSource(stateID: .privateState)
        post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: true), flags: .maskCommand)
        post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: true), flags: .maskCommand)
        post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: false), flags: .maskCommand)
        post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false))
    }

    /// Between keys sent to a terminal.
    private static let pace: useconds_t = 4_000

    /// Whole chunks, not one event per character, so the text lands in one go (spec 6.2).
    static func text(_ text: String, paced: Bool = false) {
        let source = CGEventSource(stateID: .privateState)
        var chunk: [UniChar] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: textKeyCode, keyDown: keyDown)
                event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                post(event)
            }
            if paced { usleep(pace) }
            chunk.removeAll()
        }
        for character in text {
            let units = Array(String(character).utf16)
            if chunk.count + units.count > maximumChunk { flush() }
            chunk += units
        }
        flush()
    }

    /// Letters as the keys that type them on a US layout (Shift for capitals), for the input
    /// method to take as typed: what text events would skip.
    static func keys(_ letters: String) {
        guard !letters.isEmpty else { return }
        let codes: [Character: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        ]
        let source = CGEventSource(stateID: .privateState)
        for letter in letters {
            guard let code = codes[Character(letter.lowercased())] else { continue }
            let flags: CGEventFlags = letter.isUppercase ? .maskShift : []
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true), flags: flags)
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false), flags: flags)
        }
    }

    /// Presses the system's "Select the previous input source" shortcut (⌃Space unless the
    /// person changed it): the path a person's own switch takes, which the focused app
    /// follows. False when the shortcut is turned off.
    static func previousInputSourceShortcut() -> Bool {
        // Symbolic hot key 60; parameters are (character, key code, modifier flags).
        guard let hotKeys = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString,
                                                      "com.apple.symbolichotkeys" as CFString) as? [String: Any],
              let entry = hotKeys["60"] as? [String: Any],
              entry["enabled"] as? Bool == true,
              let parameters = (entry["value"] as? [String: Any])?["parameters"] as? [Int],
              parameters.count == 3
        else { return false }
        let key = CGKeyCode(parameters[1])
        let flags = CGEventFlags(rawValue: UInt64(parameters[2]))
        let modifiers: [(CGEventFlags, Int)] = [
            (.maskControl, kVK_Control), (.maskAlternate, kVK_Option),
            (.maskCommand, kVK_Command), (.maskShift, kVK_Shift)
        ].filter { flags.contains($0.0) }

        let source = CGEventSource(stateID: .privateState)
        var held: CGEventFlags = []
        for (flag, code) in modifiers {
            held.insert(flag)
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true), flags: held)
        }
        post(CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true), flags: held)
        post(CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false), flags: held)
        for (flag, code) in modifiers.reversed() {
            held.remove(flag)
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false), flags: held)
        }
        return true
    }

    private static func post(_ event: CGEvent?, flags: CGEventFlags = []) {
        guard let event else { return }
        // No modifier may leak in: the hotkey's ⌘ was just released, but Shift may be held.
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: KeyMonitor.injectedMarker)
        event.post(tap: .cghidEventTap)
    }
}
