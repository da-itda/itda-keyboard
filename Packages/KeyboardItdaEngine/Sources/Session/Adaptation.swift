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

    public init() {}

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
