import KeyboardItdaEngine
import Testing

/// The session with the real pack: keys in, conversions and labels out.
@Suite("Typing session")
struct TypingSessionTests {
    private func session() throws -> TypingSession {
        TypingSession(decider: try #require(DeciderTests.decider))
    }

    /// Types `keys` in `mode`, carrying out each conversion as the app would.
    private func type(_ keys: String, _ session: inout TypingSession, mode: InputMode, terminal: Bool = true,
                      at time: inout Double) -> [TypingSession.Conversion] {
        var conversions: [TypingSession.Conversion] = []
        for character in keys {
            time += 0.1
            let key: TypingSession.Key = " )".contains(character) ? .boundary(character)
                : character == "(" ? .opener("(") : .letter(character)
            let effects = session.key(key, screen: mode, inTerminal: terminal, at: time)
            if let conversion = effects.conversion {
                conversions.append(conversion)
                session.dropWord()
                _ = session.finished(conversion, carried: conversion.choices.first)
            }
        }
        return conversions
    }

    @Test func oneUndoOfACommonWordTeachesNothing() throws {
        var session = try session()
        var time = 0.0
        // 그동안 typed in English mode converts; the switch at once undoes it.
        #expect(type("rmehddks ", &session, mode: .english, at: &time).count == 1)
        let undo = session.switchPressed(at: time + 0.5, inTerminal: true) { nil }
        let conversion = try #require(undo.conversion)
        #expect(conversion.kind == .undo)
        let learned = session.finished(conversion, carried: conversion.choices.first).learned
        #expect(learned.isEmpty)
    }

    @Test func bracketEndsAWord() throws {
        var session = try session()
        var time = 0.0
        // 먀오야오어족( : the word before the bracket converts.
        let conversions = type("aidhdidhdjwhr(", &session, mode: .english, at: &time)
        #expect(conversions.first?.choices.first?.plan.insert == "먀오야오어족(")
    }

    @Test func goingBackOverBracketsInATerminal() throws {
        var session = try session()
        var time = 0.0
        // ghostty typed in Korean mode (홴ㅅ쇼) converts at the bracket, and so does the rest.
        _ = type("ghostty(claude code)", &session, mode: .korean, at: &time)
        #expect(session.line.text == "ghostty(claude code)")
        // Back over the brackets: the label offers the other reading, the person decides.
        for _ in 0..<"(claude code)".count {
            _ = session.key(.left, screen: .english, inTerminal: true, at: time)
        }
        let label = session.check(screenText: nil, inTerminal: true)
        #expect(label?.text == "홴ㅅ쇼")
        #expect(label?.target == .korean)
    }

    @Test func goingBackToAWordLeftAlone() throws {
        var session = try session()
        var time = 0.0
        // 안녕 하루 typed right stays; going back to 하루 still offers its English keys.
        _ = type("dkssud gkfn ", &session, mode: .korean, at: &time)
        #expect(session.line.text == "안녕 하루 ")
        _ = session.key(.left, screen: .korean, inTerminal: true, at: time)
        #expect(session.check(screenText: nil, inTerminal: true)?.text == "gkfn")
    }
}
