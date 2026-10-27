import AppKit
import ApplicationServices

/// Reads the few characters before the caret through Accessibility, to see which reading
/// of the word is on screen before anything is deleted (spec 6.2 step 2). Only the expected
/// length is read, and it is never kept or logged.
enum ScreenText {
    enum Check: String {
        case matched = "일치"
        case mismatched = "불일치"
        case unsupported = "AX 미지원"
        case untrusted = "터미널 (AX 안 씀)"
        case skipped = "확인 안 함"
    }

    /// Terminals report their screen through Accessibility, but the caret there is the
    /// terminal cursor, which a full-screen program (an editor, Claude Code's input box)
    /// puts anywhere. Their answer cannot be compared with the word, so it is not asked.
    private static let terminals: Set<String> = [
        "com.mitchellh.ghostty", "com.apple.Terminal", "com.googlecode.iterm2",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"
    ]

    /// An app that does not answer within this long is treated as not supporting
    /// Accessibility; the default wait is six seconds, during which typing would stall.
    private static let timeout: Float = 0.1

    static var frontmostIsTerminal: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(terminals.contains) ?? false
    }

    /// The whole value of the focused field, for the probe's checks.
    static func focusedValue() -> String? {
        guard let focused = focusedElement() else { return nil }
        return attribute(focused, kAXValueAttribute) as? String
    }

    /// nil when the field does not answer through Accessibility.
    static func textBeforeCaret(length: Int) -> String? {
        guard let focused = focusedElement(),
              let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection), selection.length == 0 else { return nil }
        // Near the start of a field there is less to read than asked for.
        let length = min(length, selection.location)

        var wanted = CFRange(location: selection.location - length, length: length)
        if let wantedValue = AXValueCreate(.cfRange, &wanted) {
            var result: CFTypeRef?
            let error = AXUIElementCopyParameterizedAttributeValue(
                focused, kAXStringForRangeParameterizedAttribute as CFString, wantedValue, &result)
            if error == .success, let text = result as? String { return text }
        }
        // Some fields answer only the whole value.
        guard let whole = attribute(focused, kAXValueAttribute) as? String else { return nil }
        let utf16 = Array(whole.utf16)
        guard selection.location <= utf16.count else { return nil }
        return String(decoding: utf16[(selection.location - length)..<selection.location], as: UTF16.self)
    }

    /// Where the caret is, in global top-left coordinates, nil when the field does not say.
    /// Only the position is read.
    static func caretRect() -> CGRect? {
        guard let focused = focusedElement(),
              let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection) else { return nil }
        // An empty range has no box in many fields; the character before it does.
        let ranges = [CFRange(location: selection.location, length: 0),
                      CFRange(location: selection.location - 1, length: 1)]
        for var range in ranges where range.location >= 0 {
            guard let rangeValue = AXValueCreate(.cfRange, &range) else { continue }
            var result: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(
                focused, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &result) == .success,
                  let result, CFGetTypeID(result) == AXValueGetTypeID()
            else { continue }
            var rect = CGRect.zero
            guard AXValueGetValue(result as! AXValue, .cgRect, &rect), rect.height > 0 else { continue }
            if range.length == 1 { rect = CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height) }
            return rect
        }
        return nil
    }

    /// The frontmost app's focused window, in global top-left coordinates.
    static func focusedWindowFrame() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let window = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID(),
              let position = attribute(window as! AXUIElement, kAXPositionAttribute),
              let size = attribute(window as! AXUIElement, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// Asked of the frontmost app rather than system-wide: the system-wide element failed
    /// with kAXErrorCannotComplete in Sublime Text where the app's own answered.
    private static func focusedElement() -> AXUIElement? {
        var candidates: [AXUIElement] = []
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            candidates.append(AXUIElementCreateApplication(pid))
        }
        candidates.append(AXUIElementCreateSystemWide())
        for owner in candidates {
            AXUIElementSetMessagingTimeout(owner, timeout)
            // A CF type cast never fails in Swift, so check the type ID before trusting it.
            if let focused = attribute(owner, kAXFocusedUIElementAttribute),
               CFGetTypeID(focused) == AXUIElementGetTypeID() {
                let element = focused as! AXUIElement
                AXUIElementSetMessagingTimeout(element, timeout)
                return element
            }
        }
        return nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
        else { return nil }
        return value
    }
}
