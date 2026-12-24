import Foundation
import KeyboardItdaEngine

/// When the person fixes a word whose keys are a word in both languages (sms: 는 or sms, to:
/// 새 or to), the words around it: two before, one after. Later the language of such keys
/// comes from its neighbours ("sms 인증", "pc 는") instead of one answer per word, which
/// flips each time it is fixed the other way (user, 2026-12-23; docs/collisions.md).
///
/// Only those keys (the pack's collisions.tsv), only on this Mac:
/// ~/Library/Application Support/keyboard-itda/neighbors.jsonl, one line per fix. Forgetting a
/// learned word forgets its lines; forgetting all learned words removes the file.
@MainActor
final class NeighborJournal {
    struct Entry: Codable {
        var t: String
        let keys: String
        /// The language the person fixed it into, by name (InputMode.name).
        let meant: String
        /// Up to two words before it, nearest last.
        let before: [String]
        var after: String?
        let app: String
        /// The fix was taken straight back: a slip, not what was meant.
        var takenBack = false
    }

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/keyboard-itda/neighbors.jsonl")

    /// The keys to keep neighbours for; empty until the pack is in.
    var keys: Set<String> = []
    private var pending: Entry?
    /// The fixed word's own note, when the fix came before its space: not its next word.
    private var ownNoteSeen = false
    private var flushWork: DispatchWorkItem?

    func wants(_ keys: String) -> Bool { self.keys.contains(keys.lowercased()) }

    /// A fix of `keys` into `meant`, with the line as it stands before the caret.
    func fixed(keys: String, meant: InputMode, line: String, app: String) {
        let keys = keys.lowercased()
        guard wants(keys) else { return }
        flush()
        var words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        // The word itself is the last one when the fix came after its space.
        let readings = [keys, TypingSession.reading(keys, .korean)]
        // The same word, quotes and brackets aside: 쓸때는 before 는 is a neighbour, not it.
        let marks = CharacterSet.punctuationCharacters.union(.symbols)
        if let last = words.last, readings.contains(last.lowercased().trimmingCharacters(in: marks)) { words.removeLast() }
        pending = Entry(t: ISO8601DateFormatter().string(from: Date()), keys: keys, meant: meant.name,
                        before: Array(words.suffix(2)), after: nil, app: app)
        ownNoteSeen = false
        // Nothing typed after it for a while: kept without a next word.
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        flushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    /// The next word typed (as it ended on screen), in `app`.
    func nextWord(keys: String, result: String, app: String) {
        guard var entry = pending else { return }
        guard entry.app == app else { return flush() }
        if !ownNoteSeen, keys.lowercased() == entry.keys {
            ownNoteSeen = true
            return
        }
        let word = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        entry.after = word
        pending = entry
        flush()
    }

    /// The fix of `keys` was taken straight back.
    func takenBack(_ keys: String) {
        let keys = keys.lowercased()
        if pending?.keys == keys {
            pending?.takenBack = true
            return
        }
        guard wants(keys) else { return }
        rewrite { entries in
            if let index = entries.lastIndex(where: { $0.keys == keys }) { entries[index].takenBack = true }
        }
    }

    func forget(_ keys: String) {
        let keys = keys.lowercased()
        if pending?.keys == keys { pending = nil }
        rewrite { $0.removeAll { $0.keys == keys } }
    }

    func clear() {
        pending = nil
        try? FileManager.default.removeItem(at: Self.file)
    }

    func flush() {
        flushWork?.cancel()
        flushWork = nil
        guard let entry = pending else { return }
        pending = nil
        guard let data = try? JSONEncoder().encode(entry), var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        DevTypingLog.write("이웃 기록", ["keys": entry.keys, "meant": entry.meant, "before": entry.before,
                                       "after": entry.after ?? "", "takenBack": entry.takenBack])
        let folder = Self.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: Self.file) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: Self.file)
        }
    }

    static func load() -> [Entry] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Entry.self, from: Data($0.utf8)) }
    }

    private func rewrite(_ change: (inout [Entry]) -> Void) {
        var entries = Self.load()
        change(&entries)
        let text = entries.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }
            .map { $0 + "\n" }.joined()
        if text.isEmpty { try? FileManager.default.removeItem(at: Self.file) } else { try? Data(text.utf8).write(to: Self.file) }
    }
}
