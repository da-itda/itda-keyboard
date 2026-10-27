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

    /// Presses the switch and reports the outcome as the app would.
    private func pressSwitch(_ session: inout TypingSession, at time: Double) -> TypingSession.Effects {
        let effects = session.switchPressed(at: time, inTerminal: true) { nil }
        guard let conversion = effects.conversion else { return effects }
        return session.finished(conversion, carried: conversion.choices.first { $0.screen == .english } ?? conversion.choices.first)
    }

    @Test func switchingANameToJamoTeachesNothing() throws {
        var session = try session()
        var time = 0.0
        // aside typed right, then the switch (a ⌘-click once did this in Finder): ㅁ냥ㄷ.
        _ = type("aside", &session, mode: .english, at: &time)
        #expect(pressSwitch(&session, at: time + 1).learned.isEmpty)
    }

    @Test func switchingStraightBackForgets() throws {
        var session = try session()
        var time = 0.0
        _ = type("secret ", &session, mode: .english, at: &time)
        // Flipped to Korean by mistake: jamo, so nothing learned …
        #expect(pressSwitch(&session, at: time + 1).learned.isEmpty)
        // … and flipped back: still nothing learned, nothing left behind.
        let back = pressSwitch(&session, at: time + 2)
        #expect(session.learned["secret"] == nil)
        #expect(back.learned.allSatisfy { $0.meant == .english })
    }

    @Test func labelWhileAWordLooksMistyped() throws {
        var session = try session()
        var time = 0.0
        // hell typed in Korean mode shows ㅗ디ㅣ: before any space, the label says hell.
        var label: TypingSession.Label?
        for character in "hell" {
            time += 0.1
            _ = session.key(.letter(character), screen: .korean, inTerminal: false, at: time)
            label = session.preview(screen: .korean, inTerminal: false)
        }
        #expect(label?.text == "hell")
        // 안녕하 typed right in Korean mode shows nothing.
        var quiet = try self.session()
        var shown = false
        for character in "dkssudgk" {
            time += 0.1
            _ = quiet.key(.letter(character), screen: .korean, inTerminal: false, at: time)
            if quiet.preview(screen: .korean, inTerminal: false) != nil { shown = true }
        }
        #expect(!shown)
    }

    @Test func alwaysShowsTheOtherReadingFromTheFirstKey() throws {
        var session = try session()
        session.previewAlways = true
        var time = 0.0
        var labels: [String] = []
        // ㅔ개 typed in Korean mode: p, pr, pro.
        for character in "pro" {
            time += 0.1
            _ = session.key(.letter(character), screen: .korean, inTerminal: false, at: time)
            labels.append(session.preview(screen: .korean, inTerminal: false)?.text ?? "-")
        }
        #expect(labels == ["p", "pr", "pro"])
        // And the other way: dk → 아.
        _ = session.key(.boundary(" "), screen: .english, inTerminal: false, at: time + 1)
        for character in "dk" { _ = session.key(.letter(character), screen: .english, inTerminal: false, at: time + 2) }
        #expect(session.preview(screen: .english, inTerminal: false)?.text == "아")
    }

    @Test func wrongModeShowsFromTheFirstKeys() throws {
        // ㅔ (p) in Korean mode: no Korean word starts with a vowel key.
        var korean = try session()
        _ = korean.key(.letter("p"), screen: .korean, inTerminal: false, at: 1)
        #expect(korean.preview(screen: .korean, inTerminal: false)?.text == "p")
        // dk (아) in English mode: no English word starts so.
        var english = try session()
        _ = english.key(.letter("d"), screen: .english, inTerminal: false, at: 1)
        _ = english.key(.letter("k"), screen: .english, inTerminal: false, at: 1.1)
        // dk may be listed; dks (안) is not.
        _ = english.key(.letter("s"), screen: .english, inTerminal: false, at: 1.2)
        #expect(english.preview(screen: .english, inTerminal: false)?.text == "안")
        // Typed right: ㅇ, 아, 안 show nothing; ㅠ alone (chat) neither.
        var right = try session()
        var shown = false
        for character in "dks" {
            _ = right.key(.letter(character), screen: .korean, inTerminal: false, at: 2)
            if right.preview(screen: .korean, inTerminal: false) != nil { shown = true }
        }
        #expect(!shown)
        var chat = try session()
        _ = chat.key(.letter("b"), screen: .korean, inTerminal: false, at: 3)
        #expect(chat.preview(screen: .korean, inTerminal: false) == nil)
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
