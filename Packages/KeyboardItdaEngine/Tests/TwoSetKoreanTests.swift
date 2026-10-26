import KeyboardItdaEngine
import Testing

private func compose(_ typed: String) -> String {
    TwoSetKorean.compose(KeyStroke.keys(typed: typed)!)
}

private func decompose(_ text: String) -> String? {
    TwoSetKorean.decompose(text)?.typedText
}

@Suite("Two-set Korean composition")
struct TwoSetCompositionTests {
    @Test(arguments: [
        ("dkssud", "안녕"),
        ("dkssudgktpdy", "안녕하세요"),
        ("rkskek", "가나다"),
        ("figma", "랴흠"),           // spec 5.1: whole syllables, but not a word
        ("hello", "ㅗ디ㅣㅐ")         // spec 6.2: five keys, four characters
    ])
    func composesWords(typed: String, expected: String) {
        #expect(compose(typed) == expected)
    }

    @Test(arguments: [
        ("dhk", "와"), ("rhkd", "광"), ("dml", "의"), ("dnjs", "원"), ("ehoT", "됐")
    ])
    func joinsCompoundVowels(typed: String, expected: String) {
        #expect(compose(typed) == expected)
    }

    @Test(arguments: [
        ("dlfr", "읽"), ("dlfrdj", "읽어"), ("dlfrj", "일거"),
        ("rkqt", "값"), ("rkqtdl", "값이"), ("dksgek", "않다"), ("dksgk", "안하"), ("dksgdk", "않아")
    ])
    func joinsAndSplitsFinalClusters(typed: String, expected: String) {
        #expect(compose(typed) == expected)
    }

    @Test(arguments: [
        ("dkQk", "아빠"), ("Qkd", "빵"), ("rkT", "갔"), ("rkTek", "갔다"), ("rkTj", "가써"),
        ("DKSSUD", "안녕"),           // Shift on a plain key types the plain jamo
        ("dkdho", "아왜"), ("dkdhO", "아오ㅒ")   // ㅗ+ㅐ joins, ㅗ+ㅒ does not
    ])
    func keepsShiftPerKey(typed: String, expected: String) {
        #expect(compose(typed) == expected)
    }

    @Test(arguments: [
        ("rr", "ㄱㄱ"), ("kk", "ㅏㅏ"), ("hk", "ㅘ"), ("APIfmf", "몌ㅑ를")
    ])
    func leavesLoneJamo(typed: String, expected: String) {
        #expect(compose(typed) == expected)
    }

    @Test func screenLengthCountsCharactersNotKeys() {
        let keys = KeyStroke.keys(typed: "hello")!
        #expect(keys.count == 5)
        #expect(TwoSetKorean.compose(keys).count == 4)
    }
}

@Suite("Two-set Korean decomposition")
struct TwoSetDecompositionTests {
    @Test(arguments: [
        ("안녕", "dkssud"), ("값", "rkqt"), ("와", "dhk"), ("빠", "Qk"), ("갔", "rkT"),
        ("ㅗ디ㅣㅐ", "hello"), ("ㄺ", "fr"), ("ㅢ", "ml")
    ])
    func typesHangul(text: String, typed: String) {
        #expect(decompose(text) == typed)
    }

    @Test(arguments: ["a", "가a", "1", " ", "ㆍ"])
    func rejectsNonHangul(text: String) {
        #expect(decompose(text) == nil)
    }

    @Test func everySyllableRoundTrips() {
        for value in UInt32(0xAC00)...UInt32(0xD7A3) {
            let syllable = String(Character(Unicode.Scalar(value)!))
            let keys = TwoSetKorean.decompose(syllable)!
            #expect(TwoSetKorean.compose(keys) == syllable)
        }
    }

    /// Syllables typed back to back move finals into the next initial and join clusters
    /// across the boundary; whole-syllable text must still come back unchanged.
    @Test func syllableRunsRoundTrip() {
        var random = SplitMix64(seed: 2026_10_26)
        for _ in 0..<5_000 {
            let length = Int(random.next() % 6) + 1
            let text = String((0..<length).map { _ in
                Character(Unicode.Scalar(0xAC00 + UInt32(random.next() % 11_172))!)
            })
            let keys = TwoSetKorean.decompose(text)!
            #expect(TwoSetKorean.compose(keys) == text, "\(text)")
        }
    }
}

/// Seeded so a failure names the same text on every run.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
