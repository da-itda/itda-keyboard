import Carbon.HIToolbox

/// What each physical key prints on a US layout. The word buffer is kept in these
/// characters whatever input source is on, so the engine sees `dkssud` for 안녕.
enum USKeyboard {
    enum Action: Equatable {
        /// Part of the word: a letter, `-`, `_`, `.`, or anything else that makes the
        /// word unconvertible (a digit, `@`, `/`).
        case type(Character)
        /// Ends the word and keeps it convertible for a moment.
        case boundary(Character)
        case backspace
        /// Anything that may move the caret or start over (spec 6.3).
        case reset
    }

    private static let boundaries: Set<Character> = [",", ";", ":", "!", "?", "'", "\"", ")", "]", "}"]
    private static let openers: Set<Character> = ["(", "[", "{"]

    static func action(keyCode: Int, shift: Bool) -> Action {
        switch keyCode {
        case kVK_Space: return .boundary(" ")
        case kVK_Delete: return .backspace
        default: break
        }
        guard let pair = characters[keyCode] else { return .reset }
        let character = shift ? pair.shifted : pair.plain
        if boundaries.contains(character) { return .boundary(character) }
        if openers.contains(character) { return .reset }
        return .type(character)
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
