import Carbon
import Foundation
import KeyboardItdaEngine

/// How several languages share the keys of one keyboard, before any of them has a pack
/// (docs/multilingual.md): the keys that type each language's common words, how many of
/// those need a key the engine takes for the end of a word, and how often one language's
/// keys are also a word of another.
///
///     langpack layouts data/raw/multi [--min 0.5] [--out docs/multilingual]
///
/// Words come from `Tools/langdata/export_wordfreq_all.py` (Korean from LangPacks/ko-en,
/// whose words are written with their particles). Direct layouts are read from macOS, not
/// written here. Romaji and pinyin come from the system's own transcription, which is close
/// to what is typed but not checked by a reader of either language.
enum Layouts {
    struct Language {
        let code: String
        let name: String
        let source: Source
    }
    enum Source {
        case korean, latin, layout(String), romaji, pinyin, telex
    }

    static let languages: [Language] = [
        Language(code: "ko", name: "한국어 두벌식", source: .korean),
        Language(code: "en", name: "영어", source: .latin),
        Language(code: "ru", name: "러시아어", source: .layout("com.apple.keylayout.Russian")),
        Language(code: "uk", name: "우크라이나어", source: .layout("com.apple.keylayout.Ukrainian")),
        Language(code: "el", name: "그리스어", source: .layout("com.apple.keylayout.Greek")),
        Language(code: "he", name: "히브리어", source: .layout("com.apple.keylayout.Hebrew")),
        Language(code: "ar", name: "아랍어", source: .layout("com.apple.keylayout.Arabic")),
        Language(code: "ja", name: "일본어 로마자", source: .romaji),
        Language(code: "zh", name: "중국어 병음", source: .pinyin),
        Language(code: "vi", name: "베트남어 Telex", source: .telex),
        Language(code: "fr", name: "프랑스어 AZERTY", source: .layout("com.apple.keylayout.French")),
        Language(code: "de", name: "독일어", source: .layout("com.apple.keylayout.German")),
        Language(code: "es", name: "스페인어", source: .layout("com.apple.keylayout.Spanish-ISO"))
    ]

    /// Keys that end a word now (App/Sources/Capture/USKeyboard.swift: boundaries, openers).
    static let wordEnds: Set<Character> = [",", ";", ":", "!", "?", "'", "\"", ")", "]", "}", "(", "[", "{"]

    static func main(arguments: [String]) throws {
        guard arguments.count > 2 else { return print("langpack layouts <data/raw/multi> [--min n] [--out dir]") }
        let folder = URL(fileURLWithPath: arguments[2])
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        let least = value("--min").flatMap(Double.init) ?? 0.5

        // keys → per million, per language.
        var typed: [String: [String: Double]] = [:]
        var rows: [[String]] = []
        for language in languages {
            var words = try read(language, folder: folder)
            words = words.filter { $0.value >= least }
            guard let toKeys = keys(for: language) else {
                print("\(language.code): 이 Mac에 자판 없음")
                continue
            }
            var table: [String: Double] = [:]
            var all = 0.0, lost = 0.0, marks = 0.0, ends = 0.0
            for (word, count) in words where word.contains(where: \.isLetter) {
                all += count
                guard let keys = toKeys(word), !keys.isEmpty else { lost += count; continue }
                table[keys, default: 0] += count
                if keys.contains(where: { !($0.isASCII && $0.isLetter) }) { marks += count }
                if keys.contains(where: wordEnds.contains) { ends += count }
            }
            typed[language.code] = table
            let read = max(all - lost, 1)
            rows.append([language.code, language.name, String(table.count), percent(lost / max(all, 1)),
                         percent(marks / read), percent(ends / read)])
        }
        var text = "code\tlanguage\tkey_strings\tunread\tneeds_non_letter_key\tneeds_word_end_key\n"
        text += rows.map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n"
        print(text)

        // Of the words typed in one language, how many are also a word of the other, and how
        // many the other uses at least as often (word frequency alone would get them wrong).
        let codes = languages.map(\.code).filter { typed[$0] != nil }
        func matrix(_ title: String, _ counts: (Double, Double) -> Bool, minLength: Int = 1) -> String {
            var out = "\(title)\n친 언어\t" + codes.joined(separator: "\t") + "\n"
            for from in codes {
                let words = typed[from]!.filter { $0.key.count >= minLength }
                let all = words.values.reduce(0, +)
                out += from
                for to in codes {
                    if from == to { out += "\t-"; continue }
                    let hit = words.reduce(0.0) { sum, item in
                        guard let other = typed[to]![item.key], counts(item.value, other) else { return sum }
                        return sum + item.value
                    }
                    out += "\t" + percent(hit / max(all, 1))
                }
                out += "\n"
            }
            return out
        }
        let overlap = matrix("# 다른 언어에서도 단어인 비율(쓰인 횟수 기준)", { _, _ in true })
        let wrong = matrix("# 다른 언어가 같거나 더 자주 쓰는 비율(빈도만 보면 틀림)", { $1 >= $0 })
        let longer = matrix("# 5키 이상 단어만, 다른 언어에서도 단어인 비율", { _, _ in true }, minLength: 5)
        print(overlap, wrong, longer, separator: "\n")
        if let out = value("--out") {
            try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            try text.write(toFile: out + "/keys.tsv", atomically: true, encoding: .utf8)
            try [overlap, wrong, longer].joined(separator: "\n").write(toFile: out + "/overlap.tsv", atomically: true, encoding: .utf8)
        }
        for sample in value("--show")?.split(separator: ",") ?? [] {
            let pair = sample.split(separator: ":").map(String.init)
            guard pair.count == 2, let a = typed[pair[0]], let b = typed[pair[1]] else { continue }
            let both = a.compactMap { key, count in b[key].map { (key, count, $0) } }.sorted { min($0.1, $0.2) > min($1.1, $1.2) }
            print(sample, both.count, both.prefix(25).map(\.0).joined(separator: " "))
        }
    }

    private static func percent(_ share: Double) -> String { String(format: "%.1f%%", share * 100) }

    private static func read(_ language: Language, folder: URL) throws -> [String: Double] {
        let korean = language.code == "ko"
        let url = korean ? URL(fileURLWithPath: "LangPacks/ko-en/ko.words") : folder.appendingPathComponent("\(language.code).tsv")
        var words: [String: Double] = [:]
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let count = Double(parts[1]) else { continue }
            words[String(parts[0]), default: 0] += count
        }
        guard korean else { return words }
        let all = words.values.reduce(0, +)
        return words.mapValues { $0 / all * 1e6 }
    }

    /// The word as the keys that type it, named as a US layout prints them.
    static func keys(for language: Language) -> ((String) -> String?)? {
        switch language.source {
        case .latin:
            return { $0.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "'") } ? $0.lowercased() : nil }
        case .korean:
            return { TwoSetKorean.decompose($0).map { String($0.map(\.typed)) } }
        case .layout(let id):
            guard let table = layout(id) else { return nil }
            return { word in
                var keys = ""
                // wordfreq writes the final ς as σ.
                let word = language.code == "el" && word.hasSuffix("σ") ? word.dropLast() + "ς" : word
                for character in word.precomposedStringWithCanonicalMapping {
                    guard let key = table[character] else { return nil }
                    keys += key
                }
                return keys
            }
        case .romaji: return { transcribed($0, locale: "ja") }
        case .pinyin: return { transcribed($0, locale: "zh") }
        case .telex: return telex
        }
    }

    /// character → US keys of a direct layout, dead keys included (´ then e).
    private static func layout(_ id: String) -> [Character: String]? {
        guard let us = keyTable("com.apple.keylayout.US"), let its = keyTable(id) else { return nil }
        var table: [Character: String] = [:]
        for (press, text) in its.sorted(by: { $0.key.count < $1.key.count }) where text.count == 1 {
            var name = ""
            for key in press {
                guard let label = us[[key]] else { name = ""; break }
                name += label
            }
            if !name.isEmpty, table[Character(text)] == nil { table[Character(text)] = name }
        }
        return table
    }

    struct Press: Hashable { let code: UInt16; let shift: Bool }

    private static func keyTable(_ id: String) -> [[Press]: String]? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let source = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first,
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        func translate(_ presses: [Press]) -> (text: String, dead: UInt32) {
            var dead: UInt32 = 0
            var text = ""
            data.withUnsafeBytes { bytes in
                let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!
                for press in presses {
                    var length = 0
                    var characters = [UniChar](repeating: 0, count: 4)
                    UCKeyTranslate(layout, press.code, UInt16(kUCKeyActionDown), press.shift ? UInt32(shiftKey >> 8) : 0,
                                   UInt32(LMGetKbdType()), 0, &dead, 4, &length, &characters)
                    text += String(utf16CodeUnits: characters, count: length)
                }
            }
            return (text, dead)
        }
        // The main block of an ANSI keyboard, without space, return and the like.
        let codes = (0...50).map(UInt16.init).filter { ![10, 36, 48, 49].contains($0) }
        let presses = codes.flatMap { [Press(code: $0, shift: false), Press(code: $0, shift: true)] }
        var table: [[Press]: String] = [:]
        var dead: [Press] = []
        for press in presses {
            let result = translate([press])
            if result.dead != 0 { dead.append(press) } else if !result.text.isEmpty { table[[press]] = result.text }
        }
        for first in dead {
            for second in presses {
                let result = translate([first, second])
                // The high half keeps the accent just used; the low half is one still waiting.
                if result.dead & 0xFFFF == 0, result.text.count == 1 { table[[first, second]] = result.text }
            }
        }
        return table
    }

    private static func transcribed(_ word: String, locale: String) -> String? {
        // Latin letters in the list are English in a Japanese or Chinese text, not typed as such.
        guard !word.contains(where: { $0.isASCII }) else { return nil }
        let text = word as CFString
        let tokenizer = CFStringTokenizerCreate(nil, text, CFRangeMake(0, CFStringGetLength(text)),
                                                kCFStringTokenizerUnitWordBoundary, Locale(identifier: locale) as CFLocale)
        var keys = ""
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            guard let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
            else { return nil }
            // ü is typed v in pinyin.
            keys += latin.replacingOccurrences(of: "[üǖǘǚǜ]", with: "v", options: .regularExpression)
                .folding(options: .diacriticInsensitive, locale: nil).lowercased().filter { $0.isASCII && $0.isLetter }
        }
        return keys.isEmpty ? nil : keys
    }

    private static func telex(_ word: String) -> String? {
        let tones: [Unicode.Scalar: Character] = ["\u{0301}": "s", "\u{0300}": "f", "\u{0309}": "r", "\u{0303}": "x", "\u{0323}": "j"]
        var keys = "", tone = ""
        for scalar in word.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            if let mark = tones[scalar] { tone = String(mark); continue }
            switch scalar {
            case "\u{0302}": keys.last.map { keys.append($0) }
            case "\u{0306}", "\u{031B}": keys += "w"
            case "đ": keys += "dd"
            default:
                guard scalar.isASCII, scalar.properties.isAlphabetic else { return nil }
                keys.unicodeScalars.append(scalar)
            }
        }
        return keys + tone
    }
}
