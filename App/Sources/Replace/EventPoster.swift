import Carbon.HIToolbox
import CoreGraphics

/// Posts Backspaces and text as keyboard events, tagged so the tap ignores them.
enum EventPoster {
    /// One event can carry at most 20 UTF-16 units of text.
    private static let maximumChunk = 20

    /// The key code text events ride on. Key code 0 is `a`, and the Korean IME takes it as ㅁ
    /// instead of the text (probe, macOS 27). 0x34 is on no current keyboard; both input
    /// methods pass it through and commit any syllable being composed first. F20 also
    /// passed but is a key people bind.
    private static let textKeyCode: CGKeyCode = 0x34

    static func backspaces(_ count: Int) {
        guard count > 0 else { return }
        let source = CGEventSource(stateID: .privateState)
        for _ in 0..<count {
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true))
            post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: false))
        }
    }

    /// Ends the syllable the Korean IME is composing without typing anything, so the
    /// Backspaces that follow remove whole characters, not single jamo (spec 4.3 risk 2).
    static func commitComposition() {
        text("", allowEmpty: true)
    }

    /// Whole chunks, not one event per character, so the text lands in one go (spec 6.2).
    static func text(_ text: String, allowEmpty: Bool = false) {
        let source = CGEventSource(stateID: .privateState)
        var chunk: [UniChar] = []
        func flush(force: Bool = false) {
            guard !chunk.isEmpty || force else { return }
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: textKeyCode, keyDown: keyDown)
                event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                post(event)
            }
            chunk.removeAll()
        }
        for character in text {
            let units = Array(String(character).utf16)
            if chunk.count + units.count > maximumChunk { flush() }
            chunk += units
        }
        flush(force: allowEmpty && text.isEmpty)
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
