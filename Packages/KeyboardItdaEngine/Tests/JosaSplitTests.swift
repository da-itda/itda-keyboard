import KeyboardItdaEngine
import Testing

@Suite("English word + Korean particle")
struct JosaSplitTests {
    @Test(arguments: [
        ("keyboard-itdark", "keyboard-itda가"),   // the case that started spec 5.2.1
        ("itdark", "itda가"),
        ("Pythondms", "Python은"),
        ("APIfmf", "API를"),                      // typed in Korean mode: 몌ㅑ를
        ("Node.jsdptj", "Node.js에서"),
        ("snake_casefh", "snake_case로"),
        ("figmaRkwl", "figma까지")
    ])
    func findsTheParticle(typed: String, fixed: String) {
        let replacements = JosaSplitter.candidates(typed: typed).map(\.replacement)
        #expect(replacements.contains(fixed))
    }

    @Test func listsLongerParticlesFirst() {
        let candidates = JosaSplitter.candidates(typed: "Swiftdmfh")
        #expect(candidates.map(\.replacement) == ["Swift으로", "Swiftdm로"])
    }

    @Test(arguments: ["rk", "dms", "fmf"])
    func needsSomethingInFront(typed: String) {
        #expect(JosaSplitter.candidates(typed: typed).isEmpty)
    }

    @Test(arguments: ["figma2rk", "me@siterk", "a/brk", "v1.2rk", "keyboard-", "hello", ""])
    func skipsWordsItMustNotTouch(typed: String) {
        #expect(JosaSplitter.candidates(typed: typed).isEmpty)
    }

    @Test func leavesEarlierPiecesAlone() {
        // `rk` before the hyphen is not the end of the word.
        #expect(JosaSplitter.candidates(typed: "parkrk-docs").isEmpty)
    }

    @Test func everyParticleIsTypeable() {
        for particle in JosaSplitter.particles {
            let keys = TwoSetKorean.decompose(particle)
            #expect(keys.map(TwoSetKorean.compose) == particle, "\(particle)")
        }
    }
}
