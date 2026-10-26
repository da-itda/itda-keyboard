import KeyboardItdaEngine
import Testing

@Suite("Key strokes")
struct KeyStrokeTests {
    @Test func uppercaseMeansShift() throws {
        let key = try #require(KeyStroke(typed: "Q"))
        #expect(key.letter == "q")
        #expect(key.shift)
        #expect(key.typed == "Q")
    }

    @Test func roundTripsTypedText() {
        #expect(KeyStroke.keys(typed: "dkssUD")?.typedText == "dkssUD")
    }

    @Test(arguments: ["figma2", "a-b", "é", "가", " "])
    func rejectsAnythingButAsciiLetters(text: String) {
        #expect(KeyStroke.keys(typed: text) == nil)
    }
}
