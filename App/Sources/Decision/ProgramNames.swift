import Foundation

/// Names of the programs on this Mac, read from the application folders and the folders
/// command-line tools are installed in (spec 7: the person's own program names). They are
/// fixed English for the decision engine; only names are read, nothing else of the apps.
enum ProgramNames {
    static let applicationFolders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                                     NSHomeDirectory() + "/Applications"]
    static let commandFolders = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin",
                                 NSHomeDirectory() + "/.cargo/bin", NSHomeDirectory() + "/.bun/bin",
                                 NSHomeDirectory() + "/go/bin"]

    /// Each name as words: `Visual Studio Code` gives visual, studio, code and
    /// visualstudiocode; `FlutterFlow` gives flutter, flow and flutterflow; `python3.12`
    /// gives python.
    static func scan() -> Set<String> {
        var names = Set<String>()
        let files = FileManager.default
        for folder in applicationFolders {
            for item in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
                names.formUnion(words(in: String(item.dropLast(4))))
            }
        }
        for folder in commandFolders {
            for item in (try? files.contentsOfDirectory(atPath: folder)) ?? [] {
                names.formUnion(words(in: item))
            }
        }
        return names
    }

    static func words(in name: String) -> Set<String> {
        var words = Set<String>()
        var parts: [String] = []
        var current = ""
        var previousWasLower = false
        for character in name {
            guard character.isASCII, character.isLetter else {
                if !current.isEmpty { parts.append(current) }
                current = ""
                previousWasLower = false
                continue
            }
            // A capital after a small letter starts a part: Flutter|Flow.
            if character.isUppercase, previousWasLower, !current.isEmpty {
                parts.append(current)
                current = ""
            }
            current.append(character)
            previousWasLower = character.isLowercase
        }
        if !current.isEmpty { parts.append(current) }
        for part in parts where part.count >= 3 { words.insert(part.lowercased()) }
        // The whole name run together, letters only (flutterflow, kakaotalk).
        let whole = name.filter { $0.isASCII && $0.isLetter }.lowercased()
        if whole.count >= 3, parts.count > 1, whole.count <= 24 { words.insert(whole) }
        return words
    }
}
