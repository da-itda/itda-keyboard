import ApplicationServices

/// Reads the few characters before the caret through Accessibility, to check the screen
/// still shows what the buffer expects before anything is deleted (spec 6.2 step 2).
/// Only the expected length is read, and it is never kept or logged.
enum ScreenText {
    enum Check: String {
        case matched = "일치"
        case mismatched = "불일치"
        case unsupported = "AX 미지원"
        case skipped = "확인 안 함"
    }

    static func check(expected: String) -> Check {
        guard let before = textBeforeCaret(length: expected.utf16.count) else { return .unsupported }
        return before == expected ? .matched : .mismatched
    }

    /// The whole value of the focused field, for the probe's checks.
    static func focusedValue() -> String? {
        guard let focusedRef = attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID()
        else { return nil }
        return attribute(focusedRef as! AXUIElement, kAXValueAttribute) as? String
    }

    /// nil when the field does not answer through Accessibility.
    static func textBeforeCaret(length: Int) -> String? {
        let system = AXUIElementCreateSystemWide()
        // A CF type cast never fails in Swift, so check the type ID before trusting it.
        guard let focusedRef = attribute(system, kAXFocusedUIElementAttribute),
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID(),
              case let focused = focusedRef as! AXUIElement,
              let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID(),
              case let rangeValue = rangeRef as! AXValue
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &selection), selection.length == 0 else { return nil }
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

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
        else { return nil }
        return value
    }
}
