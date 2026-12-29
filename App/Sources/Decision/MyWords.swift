import Foundation
import KeyboardItdaEngine

/// The person's Korean words for completion (PersonalWords), kept in
/// ~/Library/Application Support/keyboard-itda/my-words.json only while they have it on, and
/// cleared from Settings. Nothing leaves the Mac.
enum MyWords {
    static let file = LearnedWords.file.deletingLastPathComponent().appendingPathComponent("my-words.json")

    static func load() -> PersonalWords? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(PersonalWords.self, from: data)
    }

    static func save(_ words: PersonalWords) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(words).write(to: file, options: .atomic)
        } catch {
            // Losing a count must never stop typing.
        }
    }

    static func delete() {
        try? FileManager.default.removeItem(at: file)
    }

    #if DEVLOG
    /// The Korean words of the development typing log, in order, each with the word before
    /// it: a start for someone who kept that log.
    static func fromDevelopmentLog() -> PersonalWords? {
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/keyboard-itda/typing-dev.jsonl")
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        var words = PersonalWords()
        for line in text.split(separator: "\n") where line.contains("\"단어\"") {
            guard let data = line.data(using: .utf8),
                  let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = entry["result"] as? String,
                  let word = cleaned(result)
            else { continue }
            let before = (entry["line"] as? String ?? "").split(whereSeparator: \.isWhitespace)
            words.add(word, after: before.count >= 2 ? cleaned(String(before[before.count - 2])) : nil)
        }
        return words.counts.isEmpty ? nil : words
    }
    #endif

    /// A finished word as a word to count: punctuation around it dropped; nil when it is not
    /// a Korean word.
    static func cleaned(_ text: String) -> String? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
        return Completer.isWord(word) ? word : nil
    }
}
