import Foundation
import KeyboardItdaEngine

/// Loads LangPacks/ko-en into a Decider. About 10 MB of text, so it is read off the main
/// thread at launch; automatic conversion waits until it is in.
enum LanguagePack {
    static func load() throws -> Decider {
        let folder = try location()
        func read(_ name: String) throws -> String {
            try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }
        var decider = Decider(korean: KeyModel(parsing: try read("ko.ngram")),
                              english: KeyModel(parsing: try read("en.ngram")),
                              koreanWords: Lexicon(parsing: try read("ko.words")),
                              englishWords: Lexicon(parsing: try read("en.words")))
        decider.dictionaryParticleLike = Set(try read("en.dict").split(separator: "\n").map(String.init))
        if let tails = try? read("tails.tsv") { JosaSplitter.useTails(parsing: tails) }
        // The learned score over the rules; without it the rules decide alone.
        decider.wordScore = (try? read("score.tsv")).flatMap(WordScore.init(parsing:))
        return decider
    }

    /// Keys that are a word in both languages (collisions.tsv), where a fix keeps its
    /// neighbours (NeighborJournal); empty if the pack has none.
    static func collisionKeys() -> Set<String> {
        guard let folder = try? location(),
              let text = try? String(contentsOf: folder.appendingPathComponent("collisions.tsv"), encoding: .utf8)
        else { return [] }
        return Set(text.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.hasPrefix("keys\t") }
            .compactMap { $0.split(separator: "\t").first.map(String.init) })
    }

    /// Inside the app bundle; a debug build run from the source tree reads the repository's.
    private static func location() throws -> URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("LangPacks/ko-en"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("ko.words").path) {
            return bundled
        }
        #if DEBUG
        // App/Sources/Decision/LanguagePack.swift → repository root.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return root.appendingPathComponent("LangPacks/ko-en")
        #else
        throw CocoaError(.fileNoSuchFile)
        #endif
    }
}

/// Words the person fixed with the switch, and the language they meant (spec 1.2, 8.3).
/// Kept in ~/Library/Application Support/keyboard-itda/learned.json, shown and clearable from
/// the menu (spec 13); nothing else typed is ever written.
struct LearnedWords {
    private(set) var entries: [String: InputMode] = [:]
    /// Words meant as English with Korean after it (cpsrk as cps가): how many keys stay
    /// English. Saved as `mixed:3`.
    private(set) var mixed: [String: Int] = [:]

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/keyboard-itda/learned.json")

    static func load() -> LearnedWords {
        var words = LearnedWords()
        words.loadHere()
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode([String: String].self, from: data)
        else { return words }
        for (keys, language) in stored {
            if language.hasPrefix("mixed:") {
                if let head = Int(language.dropFirst(6)) { words.mixed[keys] = head }
            } else {
                words.entries[keys] = language == "korean" ? .korean : .english
            }
        }
        return words
    }

    mutating func learn(_ keys: String, meant: InputMode) {
        entries[keys] = meant
        mixed[keys] = nil
        save()
    }

    /// Lessons that hold only in the kind of field they were taught in (app|kind, as the
    /// adaptation's slots): db is meant in a terminal, its 유 is "you" in a chat. Kept in
    /// learned-here.json.
    private(set) var here: [String: [String: InputMode]] = [:]

    static let hereFile = file.deletingLastPathComponent().appendingPathComponent("learned-here.json")

    mutating func loadHere() {
        guard let data = try? Data(contentsOf: Self.hereFile),
              let stored = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else { return }
        here = stored.mapValues { $0.mapValues { $0 == "korean" ? .korean : .english } }
    }

    mutating func learn(_ keys: String, meant: InputMode, onlyIn slot: String) {
        here[slot, default: [:]][keys] = meant
        saveHere()
    }

    /// What a word is learned as for one kind of field only, if anything.
    func lesson(_ keys: String, onlyIn slot: String) -> InputMode? { here[slot]?[keys] }

    /// Puts a word back as it was before a lesson taken straight back: for every place
    /// (with its mixed form), or for one kind of field.
    mutating func restore(_ keys: String, meant: InputMode?, mixed head: Int?, onlyIn slot: String?) {
        if let slot {
            here[slot, default: [:]][keys] = meant
            here = here.filter { !$0.value.isEmpty }
            saveHere()
        } else {
            entries[keys] = meant
            mixed[keys] = head
            save()
        }
    }

    /// The lessons for a field: everywhere's, then this kind of field's over them.
    func lessons(in slot: String) -> [String: InputMode] {
        entries.merging(here[slot] ?? [:]) { _, local in local }
    }

    private func saveHere() {
        let stored = here.mapValues { $0.mapValues { $0 == .korean ? "korean" : "english" } }
        try? JSONEncoder().encode(stored).write(to: Self.hereFile, options: .atomic)
    }

    mutating func learnMixed(_ keys: String, headKeys: Int) {
        mixed[keys] = headKeys
        entries[keys] = nil
        save()
    }

    mutating func forget(_ keys: String) {
        entries[keys] = nil
        mixed[keys] = nil
        save()
        if here.values.contains(where: { $0[keys] != nil }) {
            for slot in here.keys { here[slot]?[keys] = nil }
            here = here.filter { !$0.value.isEmpty }
            saveHere()
        }
    }

    mutating func clear() {
        entries.removeAll()
        mixed.removeAll()
        save()
        here.removeAll()
        saveHere()
    }

    private func save() {
        var stored = entries.mapValues { $0 == .korean ? "korean" : "english" }
        for (keys, head) in mixed { stored[keys] = "mixed:\(head)" }
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(stored).write(to: Self.file, options: .atomic)
        } catch {
            // Losing a lesson must never stop typing.
        }
    }
}

/// How often each word was fixed by hand without being learned yet: a word common the
/// other way (db shows as 유, ro as 개) is learned on its second fix, which may come days
/// later and after a restart. Kept next to learned.json, cleared with it.
struct FixCounts: Codable, Equatable {
    var switched: [String: Int] = [:]
    var undone: [String: Int] = [:]

    static let file = LearnedWords.file.deletingLastPathComponent().appendingPathComponent("fixed-once.json")

    static func load() -> FixCounts {
        guard let data = try? Data(contentsOf: file),
              let counts = try? JSONDecoder().decode(FixCounts.self, from: data)
        else { return FixCounts() }
        return counts
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
        } catch {
            // Losing a count must never stop typing.
        }
    }
}
