import Carbon.HIToolbox
import KeyboardItdaEngine

/// What each physical key prints on a US layout. The word buffer is kept in these
/// characters whatever input source is on, so the engine sees `dkssud` for 안녕.
enum USKeyboard {
    private static let boundaries: Set<Character> = [",", ";", ":", "!", "?", "'", "\"", ")", "]", "}"]
    private static let openers: Set<Character> = ["(", "[", "{"]

    /// What the key means to the TypingSession.
    static func key(keyCode: Int, shift: Bool) -> TypingSession.Key {
        switch keyCode {
        case kVK_Space: return .boundary(" ")
        // A word before Tab is fixed first in a terminal, so the shell completes `git che`
        // and not `햣 ㅊㅗㄷ`; elsewhere Tab starts over (AppModel turns it back into .reset).
        case kVK_Tab where !shift: return .boundary("\t")
        case kVK_Delete: return .backspace
        case kVK_LeftArrow where !shift: return .left
        case kVK_RightArrow where !shift: return .right
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            return .caretElsewhere
        default: break
        }
        guard let pair = characters[keyCode] else { return .reset }
        let character = shift ? pair.shifted : pair.plain
        if boundaries.contains(character) { return .boundary(character) }
        if openers.contains(character) { return .opener(character) }
        return .letter(character)
    }

    /// What the key prints on a US layout; nil for keys that print nothing.
    static func character(keyCode: Int, shift: Bool) -> Character? {
        if keyCode == kVK_Space { return " " }
        return characters[keyCode].map { shift ? $0.shifted : $0.plain }
    }

    /// The key and Shift state that type `character` on a US layout.
    static func key(for character: Character) -> (keyCode: Int, shift: Bool)? {
        if character == " " { return (kVK_Space, false) }
        for (keyCode, pair) in characters {
            if pair.plain == character { return (keyCode, false) }
            if pair.shifted == character { return (keyCode, true) }
        }
        return nil
    }

    private static let characters: [Int: (plain: Character, shifted: Character)] = [
        kVK_ANSI_A: ("a", "A"), kVK_ANSI_B: ("b", "B"), kVK_ANSI_C: ("c", "C"),
        kVK_ANSI_D: ("d", "D"), kVK_ANSI_E: ("e", "E"), kVK_ANSI_F: ("f", "F"),
        kVK_ANSI_G: ("g", "G"), kVK_ANSI_H: ("h", "H"), kVK_ANSI_I: ("i", "I"),
        kVK_ANSI_J: ("j", "J"), kVK_ANSI_K: ("k", "K"), kVK_ANSI_L: ("l", "L"),
        kVK_ANSI_M: ("m", "M"), kVK_ANSI_N: ("n", "N"), kVK_ANSI_O: ("o", "O"),
        kVK_ANSI_P: ("p", "P"), kVK_ANSI_Q: ("q", "Q"), kVK_ANSI_R: ("r", "R"),
        kVK_ANSI_S: ("s", "S"), kVK_ANSI_T: ("t", "T"), kVK_ANSI_U: ("u", "U"),
        kVK_ANSI_V: ("v", "V"), kVK_ANSI_W: ("w", "W"), kVK_ANSI_X: ("x", "X"),
        kVK_ANSI_Y: ("y", "Y"), kVK_ANSI_Z: ("z", "Z"),
        kVK_ANSI_1: ("1", "!"), kVK_ANSI_2: ("2", "@"), kVK_ANSI_3: ("3", "#"),
        kVK_ANSI_4: ("4", "$"), kVK_ANSI_5: ("5", "%"), kVK_ANSI_6: ("6", "^"),
        kVK_ANSI_7: ("7", "&"), kVK_ANSI_8: ("8", "*"), kVK_ANSI_9: ("9", "("),
        kVK_ANSI_0: ("0", ")"),
        kVK_ANSI_Minus: ("-", "_"), kVK_ANSI_Equal: ("=", "+"),
        kVK_ANSI_LeftBracket: ("[", "{"), kVK_ANSI_RightBracket: ("]", "}"),
        kVK_ANSI_Backslash: ("\\", "|"), kVK_ANSI_Semicolon: (";", ":"),
        kVK_ANSI_Quote: ("'", "\""), kVK_ANSI_Comma: (",", "<"),
        kVK_ANSI_Period: (".", ">"), kVK_ANSI_Slash: ("/", "?"), kVK_ANSI_Grave: ("`", "~")
    ]
}
