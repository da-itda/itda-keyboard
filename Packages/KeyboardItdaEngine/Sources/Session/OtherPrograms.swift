import Foundation

/// Keys posted by another program (a snippet tool, dictation, an agent working the Mac).
public enum PostedKey {
    /// Whether a posted key event carries text of its own rather than what its key types.
    /// Programs that insert text post it on any key, mostly key 0: read by the key alone,
    /// "안녕 hello" is the letter a.
    /// - Parameters:
    ///   - text: what the event says it types; empty when it says nothing.
    ///   - key: what its key prints on a US layout.
    public static func carriesText(_ text: String, on key: Character) -> Bool {
        guard !text.isEmpty else { return false }
        let typed = String(key)
        if text.lowercased() == typed.lowercased() { return false }
        // In 2-set Korean the key types a jamo, and ` a won sign.
        if key == "`", text == "₩" { return false }
        return text != TypingSession.reading(typed, .korean) && text != TypingSession.reading(typed.lowercased(), .korean)
    }
}

/// Apps that leave a question unanswered are not asked again for a while. Every question
/// waits up to 0.1 s on the thread the keys go through, so an app that hangs or is still
/// starting would slow each word typed (measured while one started, 2026-12-29).
public struct Patience {
    /// One slow answer is no reason: a field that is only busy keeps its screen check.
    static let missesAllowed = 2
    static let firstRest: TimeInterval = 1, longestRest: TimeInterval = 8

    private var misses: [Int32: (count: Int, askAgainAt: TimeInterval)] = [:]

    public init() {}

    public func mayAsk(_ app: Int32, at now: TimeInterval) -> Bool {
        misses[app].map { $0.count < Self.missesAllowed || now >= $0.askAgainAt } ?? true
    }

    public mutating func asked(_ app: Int32, answered: Bool, at now: TimeInterval) {
        guard !answered else { misses[app] = nil; return }
        let count = (misses[app]?.count ?? 0) + 1
        let rest = min(Self.longestRest, Self.firstRest * pow(2, Double(max(0, count - Self.missesAllowed))))
        misses[app] = (count, now + rest)
    }
}
