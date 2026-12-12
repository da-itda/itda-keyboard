import KeyboardItdaEngine
import Testing

@Suite("Lesson place")
struct LessonPlaceTests {
    /// Real use (2026-12-09): co was English for the terminal only, and 채 taught twice
    /// there went to every place, so the terminal kept turning 채 into co.
    @Test func aFixWhereThePlaceHasItsOwnLessonChangesThatOne() {
        #expect(LessonPlace.of(meant: .korean, everywhere: nil, here: .english, shortAndCommonTheOtherWay: false) == .onlyHere)
        #expect(LessonPlace.of(meant: .korean, everywhere: .korean, here: .english, shortAndCommonTheOtherWay: false) == .onlyHere)
    }

    /// ux, ssh, alt flipped back and forth between a terminal and a chat: a fix against
    /// what the word is learned as everywhere holds only where it was made.
    @Test func aFixAgainstTheLessonEverywhereHoldsOnlyHere() {
        #expect(LessonPlace.of(meant: .korean, everywhere: .english, here: nil, shortAndCommonTheOtherWay: false) == .onlyHere)
        #expect(LessonPlace.of(meant: .english, everywhere: .korean, here: nil, shortAndCommonTheOtherWay: false) == .onlyHere)
    }

    @Test func aNewWordIsLearnedEverywhere() {
        #expect(LessonPlace.of(meant: .english, everywhere: nil, here: nil, shortAndCommonTheOtherWay: false) == .everywhere)
        #expect(LessonPlace.of(meant: .english, everywhere: .english, here: nil, shortAndCommonTheOtherWay: false) == .everywhere)
    }

    @Test func aShortWordCommonTheOtherWayIsLearnedForItsPlace() {
        #expect(LessonPlace.of(meant: .english, everywhere: nil, here: nil, shortAndCommonTheOtherWay: true) == .onlyHere)
    }
}
