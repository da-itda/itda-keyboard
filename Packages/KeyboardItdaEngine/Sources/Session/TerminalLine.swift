/// What the line being typed shows and where the caret is on it, followed from the keys.
/// Terminals report neither their caret nor which row is the input, so this is what finds
/// them on screen and what the word before a moved-back caret is read from. When it can
/// no longer follow (an edit in the middle, history, Return), it starts again empty: it
/// then knows only what is typed afterwards.
public struct TerminalLine: Sendable {
    public private(set) var text = ""
    /// Characters between the caret and the end of the line.
    public private(set) var back = 0

    public init() {}

    public var beforeCaret: String { String(text.dropLast(back)) }
    public var afterCaret: String { String(text.suffix(back)) }

    /// Text that appeared at the caret.
    public mutating func type(_ shown: String) {
        guard back == 0 else { return reset() }
        // Only the end of the line is ever looked for.
        text = String((text + shown).suffix(160))
    }

    public mutating func left() {
        if back < text.count { back += 1 } else { reset() }
    }

    public mutating func right() {
        if back > 0 { back -= 1 }
    }

    /// Backspace removed the character before the caret.
    public mutating func backspace() {
        guard back < text.count else { return reset() }
        text.remove(at: text.index(text.endIndex, offsetBy: -back - 1))
    }

    /// A conversion replaced `count` characters before the caret.
    public mutating func replaceBeforeCaret(_ count: Int, with insert: String) {
        let before = beforeCaret
        guard count <= before.count else { return reset() }
        text = String(before.dropLast(count)) + insert + afterCaret
    }

    public mutating func reset() {
        text = ""
        back = 0
    }
}
