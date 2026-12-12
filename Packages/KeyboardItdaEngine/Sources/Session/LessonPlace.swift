import Foundation

/// Where a lesson is kept: for every place, or only for the kind of field it was taught in
/// (app|kind). A word that means one thing in a terminal and another in a chat (co for a
/// command, 채 in a sentence) must not flip back and forth everywhere each time it is fixed.
public enum LessonPlace: Equatable, Sendable {
    case everywhere
    case onlyHere

    /// Where a fix of `keys` to `meant`, made in a place, goes.
    /// - Parameters:
    ///   - everywhere: what the word is learned as for every place, if anything.
    ///   - here: what it is learned as for this place only, if anything.
    ///   - shortAndCommonTheOtherWay: two keys or fewer and common in the other language
    ///     (db is 유, ro is 개): such a word is learned for its place from the start.
    public static func of(meant: InputMode, everywhere: InputMode?, here: InputMode?,
                          shortAndCommonTheOtherWay: Bool) -> LessonPlace {
        // This place has its own lesson for the word: the fix changes that one, or the
        // lesson for this place would keep overriding it (co stayed co in a terminal after
        // 채 was taught twice there, 2026-12-09).
        if here != nil { return .onlyHere }
        if shortAndCommonTheOtherWay { return .onlyHere }
        // Taught the other way already: the word means both, each in its own place. The
        // lesson stays where it was learned, and this place gets its own.
        if let everywhere, everywhere != meant { return .onlyHere }
        return .everywhere
    }
}
