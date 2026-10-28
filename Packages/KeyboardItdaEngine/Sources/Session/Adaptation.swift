/// The kind of field the person types in, as far as the language goes.
public enum FieldKind: String, Codable, Sendable {
    case text
    /// A browser's address bar: mostly addresses and English searches.
    case address
    case search
    case terminal
}

/// What the person's own fixes say about each place they type: per app and kind of field,
/// how many words they put into English and into Korean (the switch, an undo, switching
/// a word back). It leans the first-keys decision there at once, and stays on this Mac.
public struct Adaptation: Codable, Sendable, Equatable {
    /// Per place (`slot`): words meant in English, words meant in Korean.
    public private(set) var counts: [String: [Int]] = [:]
    /// Per place and input mode (`slot|en`, `slot|ko`): words left as typed there and
    /// switched by hand (missed), and words converted and undone (wrong).
    public private(set) var corrections: [String: [Int]] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey { case counts, corrections }

    /// What an older version saved, without `corrections`, still reads.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        counts = try container.decodeIfPresent([String: [Int]].self, forKey: .counts) ?? [:]
        corrections = try container.decodeIfPresent([String: [Int]].self, forKey: .corrections) ?? [:]
    }

    private static func key(_ slot: String, _ screen: InputMode) -> String { "\(slot)|\(screen == .english ? "en" : "ko")" }

    public mutating func record(slot: String, _ correction: TypingSession.Correction) {
        let (screen, index, step) = switch correction {
        case .missed(let screen): (screen, 0, 1)
        case .wrong(let screen): (screen, 1, 1)
        case .withdrawn(let screen): (screen, 0, -1)
        }
        var pair = corrections[Self.key(slot, screen)] ?? [0, 0]
        pair[index] = max(0, pair[index] + step)
        corrections[Self.key(slot, screen)] = pair
    }

    /// How far the score leans toward converting words typed in `screen` mode here, as log
    /// odds: half the log ratio of misses to wrong conversions the person fixed, within
    /// ±1.5 so a few fixes shift the threshold without overriding the evidence of a word.
    public func scoreOffset(slot: String, screen: InputMode) -> Double {
        guard let pair = corrections[Self.key(slot, screen)] else { return 0 }
        return min(1.5, max(-1.5, 0.5 * log(Double(pair[0] + 1) / Double(pair[1] + 1))))
    }

    public static func slot(app: String, kind: FieldKind) -> String { "\(app)|\(kind.rawValue)" }

    public mutating func record(slot: String, meant: InputMode) {
        var pair = counts[slot] ?? [0, 0]
        pair[meant == .english ? 0 : 1] += 1
        counts[slot] = pair
    }

    /// How much likelier English is in that place, as log odds: where the field leans by its
    /// kind (an address bar, e^1), plus half the log ratio of the person's own fixes there,
    /// kept within ±2 so a few fixes cannot stop Korean (or English) there altogether.
    public func englishBias(slot: String, kind: FieldKind) -> Double {
        let prior = kind == .address ? 1.0 : 0
        guard let pair = counts[slot] else { return prior }
        let personal = 0.5 * log(Double(pair[0] + 1) / Double(pair[1] + 1))
        return prior + min(2, max(-2, personal))
    }
}
