import AppKit
import ApplicationServices
import KeyboardItdaEngine
import os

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

    /// The app the keys go to: the owner of the focused element system-wide. A panel that
    /// takes keys without becoming the active app (Raycast, Spotlight, Alfred) is it, though
    /// the app behind it stays frontmost; asking that app for the word finds its own field
    /// and every fix was given up as a mismatch (2026-11-18, parallels typed in Raycast).
    static var keyApp: NSRunningApplication? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = keyAppCache, now - cached.at < 0.25 { return cached.app }
        var app = NSWorkspace.shared.frontmostApplication
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        var pid: pid_t = 0
        if let focused = attribute(system, kAXFocusedApplicationAttribute),
           CFGetTypeID(focused) == AXUIElementGetTypeID(),
           AXUIElementGetPid(focused as! AXUIElement, &pid) == .success,
           pid != app?.processIdentifier, pid != ProcessInfo.processInfo.processIdentifier,
           let owner = NSRunningApplication(processIdentifier: pid) {
            app = owner
        }
        keyAppCache = (now, app)
        return app
    }

    static var keyAppID: String? { keyApp?.bundleIdentifier }

    /// Another app came forward: the next ask goes to the system.
    static func forgetKeyApp() { keyAppCache = nil }

    /// Whether the field with the keyboard is another one than at the last call: a modal or
    /// a panel opened from the keyboard moves the focus without a click (Aside's modal kept
    /// the line of the page behind it). Nil when the app does not say.
    static func focusMoved() -> Bool? {
        guard let focused = focusedElement() else { return nil }
        defer { lastFocused = focused }
        guard let last = lastFocused else { return false }
        return !CFEqual(last, focused)
    }

    nonisolated(unsafe) private static var lastFocused: AXUIElement?

    nonisolated(unsafe) private static var keyAppCache: (at: TimeInterval, app: NSRunningApplication?)?

    static var frontmostIsTerminal: Bool {
        keyAppID.map(terminals.contains) ?? false
    }

    private static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary",
        "company.thebrowser.Browser", "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser",
        "com.naver.Whale", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "at.studio.AsideBrowser",
        "com.citrolabs.ego.lite"
    ]

    static var frontmostIsBrowser: Bool {
        keyAppID.map(browsers.contains) ?? false
    }

    /// How much is selected after the caret: an address bar's suggested rest of the address.
    /// Nil when the field does not say.
    static func selectionLength() -> Int? {
        guard let focused = focusedElement(),
              let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection) else { return nil }
        return selection.length
    }

    /// What kind of field has the keyboard: a browser's address bar is a one-line field of
    /// the browser's own, outside any page (a page's fields sit in an AXWebArea).
    static func focusedFieldKind() -> FieldKind {
        if frontmostIsTerminal { return .terminal }
        guard let focused = focusedElement() else { return .text }
        let role = attribute(focused, kAXRoleAttribute) as? String
        if attribute(focused, kAXSubroleAttribute) as? String == "AXSearchField" { return .search }
        guard let app = keyAppID, browsers.contains(app),
              role == kAXTextFieldRole || role == kAXComboBoxRole
        else { return .text }
        var element = focused
        for _ in 0..<20 {
            guard let parent = attribute(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { break }
            element = parent as! AXUIElement
            if attribute(element, kAXRoleAttribute) as? String == "AXWebArea" { return .text }
        }
        return .address
    }

    /// The focused field is a ProseMirror editor (TipTap; Aside's new tab field, many web
    /// chat inputs), by its DOM classes.
    static func focusedIsProseMirror() -> Bool {
        guard let focused = focusedElement(), let classes = attribute(focused, "AXDOMClassList") as? [String]
        else { return false }
        return classes.contains("ProseMirror")
    }

    /// The whole value of the focused field, for the probe's checks.
    static func focusedValue() -> String? {
        guard let focused = focusedElement() else { return nil }
        return attribute(focused, kAXValueAttribute) as? String
    }

    /// What the focused field says about itself, for the development log when its text does
    /// not match the keys: role, classes, selection, and lengths only, no text
    /// (Naver Works' mail editor read "" after every word, 2026-12-18).
    static func focusDescription() -> [String: Any] {
        guard let focused = focusedElement() else { return ["role": "없음"] }
        var out: [String: Any] = ["role": attribute(focused, kAXRoleAttribute) as? String ?? "?"]
        if let classes = attribute(focused, "AXDOMClassList") as? [String] { out["classes"] = classes.joined(separator: " ") }
        if let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute), CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            var r = CFRange()
            if AXValueGetValue(rangeRef as! AXValue, .cfRange, &r) { out["selection"] = "\(r.location),\(r.length)" }
        }
        if let n = attribute(focused, kAXNumberOfCharactersAttribute) as? Int { out["chars"] = n }
        if let v = attribute(focused, kAXValueAttribute) as? String { out["valueLength"] = v.utf16.count }
        if let line = attribute(focused, kAXInsertionPointLineNumberAttribute) as? Int { out["line"] = line }
        return out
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
            let error = ask(focused) {
                AXUIElementCopyParameterizedAttributeValue(
                    focused, kAXStringForRangeParameterizedAttribute as CFString, wantedValue, &result)
            }
            if error == .success, let text = result as? String { return text }
        }
        // Some fields answer only the whole value.
        guard let whole = attribute(focused, kAXValueAttribute) as? String else { return nil }
        let utf16 = Array(whole.utf16)
        guard selection.location <= utf16.count else { return nil }
        return String(decoding: utf16[(selection.location - length)..<selection.location], as: UTF16.self)
    }

    /// The characters just after the caret, nil when the field does not say.
    static func textAfterCaret(length: Int) -> String? {
        guard let focused = focusedElement(),
              let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection), selection.length == 0 else { return nil }
        var wanted = CFRange(location: selection.location, length: length)
        guard let wantedValue = AXValueCreate(.cfRange, &wanted) else { return nil }
        var result: CFTypeRef?
        let error = ask(focused) {
            AXUIElementCopyParameterizedAttributeValue(
                focused, kAXStringForRangeParameterizedAttribute as CFString, wantedValue, &result)
        }
        // No answer in time is not "nothing there": a browser is sent Delete for that.
        if error == .cannotComplete { return nil }
        // At the end of the field there is nothing to read, which some apps report as an error.
        return error == .success ? (result as? String ?? "") : ""
    }

    /// Where the caret is, in global top-left coordinates, nil when the field does not say.
    /// Only the position is read.
    static func caretRect() -> CGRect? {
        caretLookup().caret
    }

    /// The caret, and why there is none: the app gave no box, or one outside the field it
    /// is in (seen as a label at the screen's far corner, 2026-10-27), which is not trusted.
    static func caretLookup() -> (caret: CGRect?, note: String) {
        guard let focused = focusedElement() else { return (nil, "입력란 없음") }
        let field = frame(of: focused)
        guard let rangeRef = attribute(focused, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return (nil, "선택 범위 없음") }
        var selection = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection) else { return (nil, "선택 범위 없음") }
        // An empty range has no box in many fields; the character before it does.
        let ranges = [CFRange(location: selection.location, length: 0),
                      CFRange(location: selection.location - 1, length: 1)]
        var rejected = ""
        for var range in ranges where range.location >= 0 {
            guard let rangeValue = AXValueCreate(.cfRange, &range) else { continue }
            var result: CFTypeRef?
            guard ask(focused, { AXUIElementCopyParameterizedAttributeValue(
                focused, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &result) }) == .success,
                  let result, CFGetTypeID(result) == AXValueGetTypeID()
            else { continue }
            var rect = CGRect.zero
            guard AXValueGetValue(result as! AXValue, .cgRect, &rect), rect.height > 0, rect.height < 200 else { continue }
            if range.length == 1 { rect = CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height) }
            if let field, !field.insetBy(dx: -40, dy: -40).contains(CGPoint(x: rect.minX, y: rect.midY)) {
                rejected = "입력란 밖 \(rect.integral) (입력란 \(field.integral))"
                continue
            }
            return (rect, "앱이 알려 줌")
        }
        return (nil, rejected.isEmpty ? "앱이 위치를 안 알려 줌" : rejected)
    }

    /// An element's frame in global top-left coordinates.
    static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// Where the caret is in a terminal, found from the text around it, in global top-left
    /// coordinates. Terminals do not report their caret (Ghostty's selection is always 0),
    /// but they report the screen as rows of text: Ghostty gives exactly the visible grid,
    /// wide characters taking two columns.
    ///
    /// The same words often show elsewhere too (the conversation above Claude Code's input),
    /// so a row counts only if what follows the match is what follows the caret: nothing
    /// but blanks at the end of the input, or the rest of the line when the caret was moved
    /// back. The lowest such row is taken.
    /// - Parameters:
    ///   - before: what the line shows before the caret; at least two characters.
    ///   - after: what the line shows after the caret.
    ///   - pendingColumns: columns typed after `before` that the screen does not show yet
    ///     (a composing syllable is drawn apart from the text).
    static func terminalCaret(before: String, after: String = "", pendingColumns: Int) -> CGRect? {
        guard let focused = focusedElement(),
              let text = attribute(focused, kAXValueAttribute) as? String,
              let position = attribute(focused, kAXPositionAttribute),
              let size = attribute(focused, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        let rows = text.split(separator: "\n", omittingEmptySubsequences: false)
        let widths = rows.map { columns($0) }
        // A full-screen program (Claude Code) fills the grid and every row comes padded to
        // its width: that measures the cells. A shell's screen comes only down to its last
        // line, unpadded; then the size measured before is used, or a usual one.
        let cell: CGSize
        if rows.count >= 5, let width = widths.first, width > 0, widths.allSatisfy({ $0 == width }),
           extent.height / CGFloat(rows.count) < 80 {
            cell = CGSize(width: extent.width / CGFloat(width), height: extent.height / CGFloat(rows.count))
            measuredCell.withLock { $0 = cell }
        } else if CGFloat(rows.count) * 12 <= extent.height {
            cell = measuredCell.withLock { $0 } ?? CGSize(width: 9, height: 18)
        } else {
            return nil  // more rows than fit: a whole scrollback (Terminal.app)
        }
        let field = CGRect(origin: origin, size: extent)
        // The first key or two of a line leave nothing to look for: count from where this
        // field's line started last time (Claude Code's input starts in the same place).
        if before.count < 2 {
            guard after.isEmpty, let start = lineStart.withLock({ $0 }), start.field == field else { return nil }
            return CGRect(x: start.point.x + CGFloat(columns(before) + pendingColumns) * cell.width,
                          y: start.point.y, width: 0, height: cell.height)
        }
        let following = String(after.prefix(8))
        func follows(_ rest: Substring) -> Bool {
            if following.isEmpty { return rest.allSatisfy { $0.isWhitespace || "│┃|▌█▏".contains($0) } }
            return rest.hasPrefix(following)
        }
        // Ghostty reports text up to a second after drawing it, so the end of what was typed
        // may be missing: drop it from the end until the rest is found, and count the
        // dropped part as columns after it. The last 16 characters are what is looked for.
        var known = Substring(before), pending = pendingColumns
        while known.count >= 2, before.count - known.count <= 40 {
            let needle = known.suffix(16)
            for (index, row) in rows.enumerated().reversed() {
                var upper = row.endIndex
                while let match = row.range(of: needle, options: .backwards, range: row.startIndex..<upper) {
                    if follows(row[match.upperBound...]) {
                        let column = columns(row[..<match.upperBound]) + pending
                        let caret = CGRect(x: origin.x + CGFloat(column) * cell.width,
                                           y: origin.y + CGFloat(index) * cell.height, width: 0, height: cell.height)
                        // A cell size from another window can put it past the edge: not trusted.
                        guard field.insetBy(dx: -20, dy: -20).contains(CGPoint(x: caret.minX, y: caret.midY))
                        else { return nil }
                        if after.isEmpty {
                            let startX = caret.minX - CGFloat(columns(before) + pendingColumns) * cell.width
                            if startX >= field.minX - 1 {
                                lineStart.withLock { $0 = (field, CGPoint(x: startX, y: caret.minY)) }
                            }
                        }
                        return caret
                    }
                    upper = row.index(before: match.upperBound)
                }
            }
            pending += columns(String(known.removeLast()))
        }
        return nil
    }

    /// Where the line being typed started, in the field it was found in.
    private static let lineStart = OSAllocatedUnfairLock<(field: CGRect, point: CGPoint)?>(initialState: nil)

    /// The terminal cell size last measured from a full grid.
    private static let measuredCell = OSAllocatedUnfairLock<CGSize?>(initialState: nil)

    /// Terminal columns: Hangul and other East Asian wide characters take two.
    private static func columns<S: StringProtocol>(_ text: S) -> Int {
        text.unicodeScalars.reduce(0) { total, scalar in
            switch scalar.value {
            case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF00...0xFF60:
                total + 2
            default:
                total + 1
            }
        }
    }

    /// The frontmost app's focused window, in global top-left coordinates.
    static func focusedWindowFrame() -> CGRect? {
        guard let pid = keyApp?.processIdentifier else { return nil }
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
        if let pid = keyApp?.processIdentifier {
            let app = AXUIElementCreateApplication(pid)
            wakeAccessibility(app, pid)
            candidates.append(app)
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

    nonisolated(unsafe) private static var woken = Set<pid_t>()

    /// Electron apps (Obsidian, Figma, Slack, Codex …) and Chromium keep their accessibility
    /// tree off until an assistive app asks for it, so they answer no focused element and
    /// no caret. `AXManualAccessibility` turns it on in Electron and Chromium without the
    /// side effects of `AXEnhancedUserInterface` (window animations). Once per process; an
    /// app that knows nothing of it just refuses.
    private static func wakeAccessibility(_ app: AXUIElement, _ pid: pid_t) {
        guard !woken.contains(pid) else { return }
        woken.insert(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard ask(element, { AXUIElementCopyAttributeValue(element, name as CFString, &value) }) == .success
        else { return nil }
        return value
    }

    nonisolated(unsafe) private static var patience = Patience()

    /// Every question to an app goes through here: one that let two in a row time out is
    /// not asked for a while, and counts as an app that does not answer.
    private static func ask(_ element: AXUIElement, _ question: () -> AXError) -> AXError {
        var pid: pid_t = 0  // stays 0 for the system-wide element
        AXUIElementGetPid(element, &pid)
        let started = ProcessInfo.processInfo.systemUptime
        guard patience.mayAsk(pid, at: started) else { return .cannotComplete }
        let error = question()
        let now = ProcessInfo.processInfo.systemUptime
        // Refused at once is an answer.
        let timedOut = error == .cannotComplete && now - started >= Double(timeout) * 0.8
        patience.asked(pid, answered: !timedOut, at: now)
        return error
    }
}
