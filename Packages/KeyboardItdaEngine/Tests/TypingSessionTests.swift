import Foundation
import KeyboardItdaEngine
import Testing

/// The session with the real pack: keys in, conversions and labels out.
@Suite("Typing session")
struct TypingSessionTests {
    /// Converting at the boundary only, unless a test says otherwise.
    private func session(whileTyping: Bool = false) throws -> TypingSession {
        var session = TypingSession(decider: try #require(DeciderTests.decider))
        session.switchWhileTyping = whileTyping
        return session
    }

    /// Types `keys` in `mode`, carrying out each conversion as the app would.
    private func type(_ keys: String, _ session: inout TypingSession, mode: InputMode, terminal: Bool = true,
                      at time: inout Double) -> [TypingSession.Conversion] {
        var conversions: [TypingSession.Conversion] = []
        for character in keys {
            time += 0.1
            let key: TypingSession.Key = " )\t".contains(character) ? .boundary(character)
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

    /// Tab after a command typed in Korean mode in a terminal: fixed first, then the Tab goes
    /// on, so the shell completes `git che`, not `햣 ㅊㅗㄷ`.
    @Test func aCommandEndedByTabIsFixedBeforeTheTab() throws {
        var session = try session()
        var time = 0.0
        let git = type("git\t", &session, mode: .korean, at: &time)
        #expect(git.first?.choices.first?.plan.insert == "git\t")
        #expect(git.first?.before(boundary: "\t")?.choices.first?.plan.insert == "git")
        session.contextLost()
        let checkout = type("git che\t", &session, mode: .korean, at: &time)
        #expect(checkout.last?.before(boundary: "\t")?.choices.first?.plan.insert == "che")
        // A word typed right in English mode is left alone.
        session.contextLost()
        #expect(type("git\t", &session, mode: .english, at: &time).isEmpty)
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

    /// A fix by hand says how the automatic decision did, for the place to lean on.
    @Test func fixesByHandAreReportedAsCorrections() throws {
        var session = try session()
        var time = 0.0
        // 그동안 typed in English mode converts; undone, it was wrong there.
        #expect(type("rmehddks ", &session, mode: .english, at: &time).count == 1)
        let undo = try #require(session.switchPressed(at: time + 0.5, inTerminal: true) { nil }.conversion)
        #expect(session.finished(undo, carried: undo.choices.first).correction == .wrong(.english))
        // A word left as typed and switched by hand was missed; switched straight back,
        // that is withdrawn.
        time += 1
        #expect(type("wlqrk ", &session, mode: .korean, at: &time).isEmpty)
        let fix = try #require(session.switchPressed(at: time + 0.5, inTerminal: true) { nil }.conversion)
        let fixed = session.finished(fix, carried: fix.choices.first { $0.screen == .korean })
        #expect(fixed.correction == .missed(.korean))
        let back = try #require(session.switchPressed(at: time + 0.8, inTerminal: true) { nil }.conversion)
        #expect(session.finished(back, carried: back.choices.first).correction == .withdrawn(.korean))
    }

    /// English with a Korean particle straight after it (cps가) is one word to Korean
    /// writers: typed all in one mode (cpsrk, 첸가), the switch offers it, learns it whole,
    /// and the next time it comes out so by itself.
    @Test func englishWithAParticleIsLearnedWhole() throws {
        var session = try session()
        session.learned["cps"] = .english
        var time = 0.0
        // A word taught English takes any particle after it, typed in either mode.
        for mode in [InputMode.korean, .english] {
            let converted = type("cpsrk ", &session, mode: mode, at: &time)
            #expect(converted.first?.choices.first?.plan.insert == "cps가 ", "\(mode)")
            time += 1
        }
        // Not taught: the switch goes round cps가, 첸가 and back as typed, and learns what it
        // is left at.
        session.learned = [:]
        session.automatic = false
        #expect(type("cpsrk", &session, mode: .english, at: &time).isEmpty)
        func press(_ screen: InputMode) throws -> (String, TypingSession.Effects) {
            time += 0.5
            let conversion = try #require(session.switchPressed(at: time, inTerminal: true) { nil }.conversion)
            let choice = try #require(conversion.choices.first { $0.screen == screen })
            return (choice.plan.insert, session.finished(conversion, carried: choice))
        }
        let inserts = try [press(.english), press(.korean), press(.korean)]
        #expect(Set(inserts.map(\.0)) == ["cps가", "cpsrk", "첸가"], "\(inserts.map(\.0))")
        #expect(inserts.last?.0 == "cpsrk")
        #expect(session.learned["cpsrk"] == nil && session.learnedMixed["cpsrk"] == nil)
        // Once more round to cps가, and left there.
        session.automatic = true
        time += 1
        #expect(type(" cpsrk", &session, mode: .english, at: &time).isEmpty)
        var (insert, effects) = try press(.english)
        if insert != "cps가" { (insert, effects) = try press(.korean) }
        #expect(insert == "cps가")
        #expect(effects.learnedMixed.map(\.keys) == ["cpsrk"])
        #expect(session.learnedMixed["cpsrk"] == 3)
        // From now on 첸가 is cps가 by itself.
        time += 1
        let next = type(" cpsrk ", &session, mode: .korean, at: &time)
        #expect(next.last?.choices.first?.plan.insert == "cps가 ")
    }

    /// The space after a word converted to English taken back and a particle typed on in
    /// English mode: the particle comes out Korean (cps, ⌫, rk is cps가).
    @Test func particleTypedOnToAConvertedWordIsKorean() throws {
        var session = try session()
        session.learned["cps"] = .english
        var time = 0.0
        #expect(type("cps ", &session, mode: .korean, at: &time).first?.choices.first?.plan.insert == "cps ")
        time += 0.2
        _ = session.key(.backspace, screen: .english, inTerminal: true, at: time)
        let particle = type("rk ", &session, mode: .english, at: &time)
        #expect(particle.first?.choices.first?.plan.insert == "가 ")
        #expect(session.line.text == "cps가 ")
    }

    /// Two of them glued together (cps가cps를): the space after the first taken back and the
    /// second typed on is a word of its own, not a fix of the first; and the switch on the line
    /// takes the word after the particle (첸, not 가첸).
    @Test func mixedWordsGluedTogether() throws {
        var session = try session()
        session.learned["cps"] = .english
        var time = 0.0
        #expect(type("cpsrk ", &session, mode: .korean, at: &time).first?.choices.first?.plan.insert == "cps가 ")
        time += 0.2
        _ = session.key(.backspace, screen: .korean, inTerminal: true, at: time)
        #expect(type("cpsfmf ", &session, mode: .korean, at: &time).first?.choices.first?.plan.insert == "cps를 ")
        #expect(TypingSession.wordEnding("- cps가첸", after: "")?.keys == "cps")
        #expect(TypingSession.wordEnding("통해 API를통해", after: "")?.keys == "xhdgo")
        #expect(TypingSession.wordEnding("사과를", after: "")?.keys == "tkrhkfmf")
    }

    /// An English word whose Korean reading has ㅡㅡ in it is no face: commandfmf typed in
    /// Korean mode is command를.
    @Test func englishIsNotChatJamo() throws {
        let decider = try #require(DeciderTests.decider)
        #expect(decider.verdict(word: "commandfmf", trailing: " ", screen: .korean).plan?.insert == "command를 ")
        #expect(decider.verdict(word: "gg", trailing: " ", screen: .korean).plan == nil)
        #expect(decider.verdict(word: "mm", trailing: " ", screen: .korean).plan == nil)
    }

    /// The tail after an English word is any of Korean's: a particle, the copula, 하다 and 되다,
    /// a noun suffix (docs/mixed-words.md). A slip in Korean, or a Korean word whole, is no
    /// English with a tail.
    @Test func everyKindOfKoreanTailAfterEnglish() throws {
        let decider = try #require(DeciderTests.decider)
        func fixed(_ keys: String, _ screen: InputMode) -> String? {
            decider.verdict(word: keys, trailing: " ", screen: screen, previousWasKorean: true).plan
                .map { plan in String(((screen == .korean ? TypingSession.reading(keys, .korean) : keys) + " ").dropLast(plan.deleteCount)) + plan.insert }
        }
        for (keys, meant) in [("commitgoTdjdy", "commit했어요"), ("deployehoTtmqslek", "deploy됐습니다"),
                              ("pushgowntpdy", "push해주세요"), ("useremfdl", "user들이"), ("adminsla", "admin님"),
                              ("apidPdy", "api예요"), ("videofh", "video로")] {
            for screen in [InputMode.english, .korean] { #expect(fixed(keys, screen) == meant + " ", "\(keys) \(screen)") }
        }
        #expect(fixed("atkgkqslek", .korean) == nil)        // ㅁ사합니다: a slip
        #expect(fixed("clago", .english) == "침해 ")          // a Korean word whole
    }

    /// A conversion gone back over and the same keys typed again teach the keys as typed, but
    /// never jamo as Korean: ㅕㄴㄷㄱ들이 typed again is trying once more, not meaning it.
    @Test func retypingJamoTeachesNothing() throws {
        var session = try session()
        var time = 0.0
        #expect(type("useremfdl ", &session, mode: .korean, at: &time).first?.choices.first?.plan.insert == "user들이 ")
        for _ in 0..<8 { time += 0.1; _ = session.key(.backspace, screen: .korean, inTerminal: true, at: time) }
        _ = type("useremfdl ", &session, mode: .korean, at: &time)
        #expect(session.learned["useremfdl"] == nil)
    }

    /// Real use, 2026-11-03: the switch pressed right after a word left right (이것을, 폰트는),
    /// nothing typed since, is for the next word's language; it flipped the word before.
    /// With no word at all it goes over too.
    @Test func theSwitchAfterARightWordIsForTheNextWord() throws {
        var session = try session()
        var time = 0.0
        #expect(type("rmflrh dlrjtdmf ", &session, mode: .korean, at: &time).isEmpty)
        let press = session.switchPressed(at: time + 0.3, inTerminal: true) { nil }
        #expect(press.conversion == nil)
        #expect(press.toggleSource)
        // A word left that may well be the other language's is still the switch's (so is 내).
        #expect(type("so ", &session, mode: .korean, at: &time).isEmpty)
        let fix = session.switchPressed(at: time + 0.3, inTerminal: true) { nil }
        #expect(fix.conversion?.choices.first { $0.screen == .korean }?.plan.insert == "so ")
        var empty = try self.session()
        let nothing = empty.switchPressed(at: 1, inTerminal: true) { nil }
        #expect(nothing.conversion == nil && nothing.toggleSource)
    }

    /// Real use: ⌫ back into a word and the rest typed again (어려울것 to 어, then 렵다고;
    /// 모르셨다는 to 르, then 셨다는) is no word of its own: it was switched to English
    /// while typed, and at its end taken for one.
    @Test func keysTypedOnToAWordAreLeft() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        #expect(type("djfudnfrjt ", &session, mode: .korean, at: &time).isEmpty)
        for _ in 0..<4 { time += 0.1; _ = session.key(.backspace, screen: .korean, inTerminal: true, at: time) }
        let conversions = type("fuqekrh ", &session, mode: .korean, at: &time)
        #expect(conversions.isEmpty, "\(conversions.map { $0.choices.map(\.plan.insert) })")
        #expect(session.line.text.hasSuffix("어렵다고 "), "\(session.line.text)")
    }

    /// Real use: a word taught as English switches as soon as its keys are all typed, even
    /// two (ㅖㅊ for PC, pressed for by hand three times running).
    @Test func aTaughtShortWordSwitchesWhileTyped() throws {
        var session = try session(whileTyping: true)
        session.learned["pc"] = .english
        var time = 0.0
        let conversions = type("PC", &session, mode: .korean, at: &time)
        #expect(conversions.first?.kind == .whileTyping)
        #expect(conversions.first?.choices.first?.plan.insert == "PC")
    }

    /// Real use (2026-12-09): an address typed in Korean mode in a new tab, where no space
    /// comes to judge it, switches once its ending is typed: 샨새교.채 becomes tistory.co and
    /// the m comes in English. A Korean word before a dot without a space stays.
    @Test func anAddressSwitchesAtItsEnding() throws {
        // docs switches at its own first keys already, and the rest comes in English.
        for (keys, wanted) in [("tistory.co", "tistory.co"), ("x.co", "x.co"), ("docs.google.co", "docs")] {
            var session = try session(whileTyping: true)
            var time = 0.0
            let conversions = type(keys, &session, mode: .korean, terminal: false, at: &time)
            #expect(conversions.last?.kind == .whileTyping, "\(keys)")
            #expect(conversions.last?.choices.first?.plan.insert == wanted,
                    "\(keys): \(conversions.map { $0.choices.map(\.plan.insert) })")
        }
        for keys in ["naver.co", "velog.io", "notion.so", "google.co", "kakao.co", "coupang.co", "github.co"] {
            var session = try session(whileTyping: true)
            var time = 0.0
            let conversions = type(keys, &session, mode: .korean, terminal: false, at: &time)
            // Switched at its name already or at its ending: either way the rest is English.
            #expect(!conversions.isEmpty, "\(keys)")
        }
        // Korean words before a dot with no space after it stay Korean.
        for keys in ["dkssud.co", "ajrdjdy.co", "tkdydgo.co", "gksk.co", "rkatk.co", "qksrkqtmqslek.co"] {
            var session = try session(whileTyping: true)
            var time = 0.0
            let conversions = type(keys, &session, mode: .korean, terminal: false, at: &time)
            #expect(conversions.allSatisfy { $0.choices.first?.plan.insert.contains(".") != true },
                    "\(keys): \(conversions.map { $0.choices.map(\.plan.insert) })")
        }
        #expect(TypingSession.isTypedAddress("tistory.com"))
        #expect(!TypingSession.isTypedAddress("tistory"))
        #expect(!TypingSession.isTypedAddress("Tistory.com"))
        #expect(!TypingSession.isTypedAddress("1.com"))
    }

    /// Real use (2026-11-09): 해주세요 with a key missed (gon…) switched to English at its
    /// third key after a Korean word, and the rest came out gonwtpdy.
    @Test func aMissedKeyInKoreanIsNoSwitch() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        let typed = typeFollowing("wprhdehlwl dksgehfhr gonwtpdy ", &session, from: .korean, at: &time)
        #expect(!typed.conversions.contains { $0.kind == .whileTyping }, "\(typed.shown)")
        #expect(!typed.shown.contains("gon"), "\(typed.shown)")
    }

    /// Real use (2026-11-04, 11-10): the space after a word switched while typed put back
    /// as typed what was no word there: 삼부골2로 as tkaqnrhf2로, ssh에 as ㄴ노에.
    @Test func theSpaceKeepsAWordSwitchedWhileTyped() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        var notes: [String] = []
        for character in "tkaqnrhf2fh " {
            time += 0.1
            let mode: InputMode = notes.isEmpty && session.buffer.current.count < 3 ? .english : .korean
            let effects = session.key(character == " " ? .boundary(" ") : .letter(character), screen: mode,
                                      inTerminal: false, at: time)
            if let conversion = effects.conversion {
                if conversion.kind == .automatic { session.dropWord() }
                _ = session.finished(conversion, carried: conversion.choices.first)
                notes.append(conversion.choices.first?.plan.insert ?? "")
            }
        }
        #expect(!notes.contains { $0.contains("tkaqnrhf") }, "\(notes)")
        #expect(session.line.text.hasSuffix("삼부골2로 "), "\(session.line.text)")

        var other = try self.session(whileTyping: true)
        let typed = typeFollowing("dlrjs sshdp ", &other, from: .korean, at: &time)
        #expect(!typed.shown.contains("ㄴ노"), "\(typed.shown)")
    }

    /// Real use (2026-11-09): sns switched by hand from 눈 went back to 눈 at the space, five
    /// times. As the switch left it, it stays, and is learned.
    @Test func aWordSwitchedByHandStaysAtTheSpace() throws {
        var session = try session()
        var time = 0.0
        _ = type("sns", &session, mode: .korean, at: &time)
        let switched = pressSwitch(&session, shown: .korean, at: time + 0.3)
        #expect(switched.conversion?.choices.first { $0.screen == .korean }?.plan.insert == "sns")
        time += 0.5
        let effects = session.key(.boundary(" "), screen: .english, inTerminal: true, at: time)
        #expect(effects.conversion == nil)
        #expect(session.learned["sns"] == .english)
    }

    /// Real use (2026-11-10): ego typed on to 사용했다는 (⌫ back into it), then the switch:
    /// it took all of 사용했다는ㄷ해 and learned it as English.
    @Test func theSwitchTakesOnlyKeysTypedOnToAWord() throws {
        var session = try session()
        var time = 0.0
        _ = type("tkdydgoTeksms ", &session, mode: .korean, at: &time)
        keys([.backspace], &session, mode: .korean, at: &time)
        _ = type("ego ", &session, mode: .korean, at: &time)
        keys([.backspace], &session, mode: .korean, at: &time)
        let switched = pressSwitch(&session, shown: .korean, at: time + 0.5)
        let plan = try #require(switched.conversion?.choices.first?.plan)
        #expect(plan.expectedOnScreen == "ㄷ해" && plan.insert == "ego", "\(plan)")
        #expect(switched.effects.learned.isEmpty)
    }

    /// `text` on screen, the caret right after it: typed in its own mode with a space, and
    /// the space taken back.
    private func stand(_ text: String, in session: inout TypingSession, at time: inout Double) throws {
        let korean = TwoSetKorean.decompose(text)?.typedText
        let automatic = session.automatic
        session.automatic = false
        _ = type((korean ?? text) + " ", &session, mode: korean == nil ? .english : .korean, at: &time)
        keys([.backspace], &session, mode: korean == nil ? .english : .korean, at: &time)
        session.automatic = automatic
        #expect(session.line.beforeCaret == text)
    }

    /// What the word typed straight after `line` becomes at the space, or nil when left.
    private func joined(_ word: String, after line: String, mode: InputMode) throws -> String? {
        var session = try session()
        var time = 0.0
        try stand(line, in: &session, at: &time)
        let result = type(word + " ", &session, mode: mode, at: &time).last?.choices.first?.plan
        if let result { #expect(result.deleteCount <= TypingSession.reading(word, mode).count + 1, "\(line)|\(word): \(result)") }
        return result.map { String((TypingSession.reading(word, mode) + " ").dropLast($0.deleteCount)) + $0.insert }?
            .trimmingCharacters(in: .whitespaces)
    }

    /// Real use (2026-12): words put into the middle of a line, or typed with no space, were
    /// never converted and made half of the finished words changed by hand.
    @Test func aWordTypedOnToLettersIsConvertedWhenSure() throws {
        for (line, word, meant) in [("필드가", "disable", "disable"), ("카테고리의", "icon", "icon"), ("맞춰", "group", "group"),
                                    ("있는", "nfc", "nfc"), ("그렇지만", "fast", "fast")] {
            #expect(try joined(word, after: line, mode: .korean) == meant, "\(line)|\(word)")
        }
        for (line, word, meant) in [("cli", "fmf", "를"), ("ux", "fh", "로"), ("진행", "dmf", "을"), ("버전", "dl", "이"),
                                    ("40px", "dml", "의"), ("g", "gkskfmf", "하나를"), ("b", "dksdmfh", "안으로"),
                                    ("bible", "maindptj", "main에서")] {
            #expect(try joined(word, after: line, mode: .english) == meant, "\(line)|\(word)")
        }
    }

    /// Parts of words stay: the end of a Korean word (관|련 is no fus), a slip (입력허|ㅈ지 is no
    /// wwl), the end of an English word (wo|rk is no wo가).
    @Test func partOfAWordTypedOnToLettersStays() throws {
        for (line, word) in [("관", "fus"), ("이해", "furrhk"), ("입력허", "wwl"), ("이슈가", "ssn"), ("사용했다는", "ego"),
                             ("어", "fuqekrh"), ("드릴", "Rpdy")] {
            #expect(try joined(word, after: line, mode: .korean) == nil, "\(line)|\(word)")
        }
        for (line, word) in [("wo", "rk"), ("New Yo", "rk"), ("di", "sk"), ("hi", "gh"), ("ta", "sk"), ("dev", "elop"),
                             ("back", "end"), ("thro", "ugh")] {
            #expect(try joined(word, after: line, mode: .english) == nil, "\(line)|\(word)")
        }
    }

    /// Taken back, such a word teaches nothing: it was part of what stands before it.
    @Test func aWordTypedOnToLettersTeachesNothing() throws {
        var session = try session()
        var time = 0.0
        try stand("필드가", in: &session, at: &time)
        #expect(type("disable ", &session, mode: .korean, at: &time).count == 1)
        let undo = try #require(session.switchPressed(at: time + 0.5, inTerminal: true) { nil }.conversion)
        let effects = session.finished(undo, carried: undo.choices.first)
        #expect(effects.learned.isEmpty && effects.fix == nil)
        #expect(session.undoneOnce.isEmpty)
    }

    /// Real use (2026-12): a slip turned English (nq of 부분은), erased and the word typed again
    /// right, in the English mode the conversion had left: it stayed qnqnsdms.
    @Test func koreanTypedAgainAfterASlipTurnedEnglishIsConverted() throws {
        for (word, meant) in [("qnqnsdms", "부분은"), ("dkdlvhs", "아이폰"), ("dlffjtmxm", "일러스트")] {
            var session = try session()
            var time = 0.0
            #expect(type("apple ", &session, mode: .korean, at: &time).count == 1)
            keys(Array(repeating: .backspace, count: 6), &session, mode: .english, at: &time)
            let again = type(word + " ", &session, mode: .english, at: &time)
            #expect(again.first?.choices.first?.plan.insert == meant + " ", "\(word)")
        }
        // English typed again in that mode stays English.
        var session = try session()
        var time = 0.0
        #expect(type("apple ", &session, mode: .korean, at: &time).count == 1)
        keys(Array(repeating: .backspace, count: 6), &session, mode: .english, at: &time)
        #expect(type("orange ", &session, mode: .english, at: &time).isEmpty)
    }

    /// Real use (2026-12-22): cmyk switched once too often stood as 츠ㅛㅏ at the space, was
    /// learned so, and came out wrong three times that day.
    @Test func brokenKoreanIsNotLearned() throws {
        #expect(TypingSession.saysNothing("cmyk", as: .korean))
        #expect(!TypingSession.saysNothing("cmyk", as: .english))
        for keys in ["dhk", "rltk", "dkssud", "dz", "gg", "bb"] { #expect(!TypingSession.saysNothing(keys, as: .korean), "\(keys)") }
        var session = try session()
        var time = 0.0
        _ = type("cmyk", &session, mode: .english, at: &time)
        let press = try #require(session.switchPressed(at: time + 0.3, inTerminal: true) { nil }.conversion)
        _ = session.finished(press, carried: press.choices.first { $0.screen == .english })
        time += 0.5
        let effects = session.key(.boundary(" "), screen: .korean, inTerminal: true, at: time)
        #expect(effects.learned.isEmpty && session.learned["cmyk"] == nil)
    }

    /// Real use (2026-11-11): an id with a digit typed in Korean mode, ㅇㅁ3ㅗㅕㅜㅜㅛ, and the
    /// switch: only ㅗㅕㅜㅜㅛ changed. The digit stays and the letters on both sides flip.
    @Test func theSwitchFlipsLettersOnBothSidesOfADigit() throws {
        var session = try session()
        var time = 0.0
        _ = type("xz3hello", &session, mode: .korean, at: &time)
        let switched = pressSwitch(&session, shown: .korean, at: time + 0.3)
        let plan = try #require(switched.conversion?.choices.first { $0.screen == .korean }?.plan)
        #expect(plan.expectedOnScreen == "ㅌㅋ3ㅗ디ㅣㅐ" && plan.insert == "xz3hello", "\(plan)")
        // Ending in a digit: mp3 typed in Korean mode is ㅡㅔ3.
        var other = try self.session()
        time = 0
        _ = type("mp3", &other, mode: .korean, at: &time)
        let mp3 = pressSwitch(&other, shown: .korean, at: time + 0.3)
        #expect(mp3.conversion?.choices.first { $0.screen == .korean }?.plan.insert == "mp3")
    }

    /// A Korean word before a mark stays: 했다.ㅗ디ㅣㅐ is 했다.hello, and 17qnxj is 17부터.
    @Test func theSwitchKeepsAWordBeforeAMark() throws {
        var session = try session()
        var time = 0.0
        _ = type("goTek.hello", &session, mode: .korean, at: &time)
        let switched = pressSwitch(&session, shown: .korean, at: time + 0.3)
        let plan = try #require(switched.conversion?.choices.first { $0.screen == .korean }?.plan)
        #expect(plan.expectedOnScreen == "ㅗ디ㅣㅐ" && plan.insert == "hello", "\(plan)")
        var other = try self.session()
        time = 0
        _ = type("17qnxj", &other, mode: .english, at: &time)
        let digits = pressSwitch(&other, shown: .english, at: time + 0.3)
        let insert = digits.conversion?.choices.first { $0.screen == .english }?.plan.insert
        #expect(insert == "부터", "\(String(describing: insert))")
    }

    /// Real use (2026-11-11, and 계속, herdr, 예로들어 before it): a word typed after 예로들어,
    /// erased with ⌫, and the switch: it changed 예로들어, finished long before, to
    /// dPfhemfdj. Erasing the word being typed makes the switch the language for typing it
    /// again.
    @Test func theSwitchAfterErasingAWordChangesNoEarlierWord() throws {
        var session = try session()
        var time = 0.0
        _ = type("dPfhemfdj ", &session, mode: .korean, at: &time)
        _ = type("dah", &session, mode: .korean, at: &time)
        keys(Array(repeating: .backspace, count: 3), &session, mode: .korean, at: &time)
        let effects = session.switchPressed(at: time + 0.5, inTerminal: true) { nil }
        #expect(effects.conversion == nil)
        #expect(effects.toggleSource)
        // ⌫ over only the space after a word still fixes that word (눈 then ⌫, the switch: sns).
        var other = try self.session()
        time = 0
        _ = type("sns ", &other, mode: .korean, at: &time)
        keys([.backspace], &other, mode: .korean, at: &time)
        let fixed = other.switchPressed(at: time + 0.5, inTerminal: true) { nil }
        #expect(fixed.conversion?.choices.first?.plan.insert == "sns")
    }

    /// Real use (2026-11-18): db typed in Korean mode shows 유, a common Korean syllable, so
    /// the first switch teaches nothing; the count lived only until the app restarted, and db
    /// switched on two days was never learned. The app carries the count over.
    @Test func aSecondSwitchAfterARestartTeaches() throws {
        var first = try session()
        var time = 0.0
        _ = type("db ", &first, mode: .korean, at: &time)
        let once = pressSwitch(&first, shown: .korean, at: time + 0.3)
        #expect(once.conversion?.choices.first { $0.screen == .korean }?.plan.insert == "db ")
        #expect(first.learned["db"] == nil)
        #expect(first.switchedOnce["db"] == 1)
        var later = try session()
        later.switchedOnce = first.switchedOnce
        time = 0
        _ = type("db ", &later, mode: .korean, at: &time)
        let twice = pressSwitch(&later, shown: .korean, at: time + 0.3)
        #expect(twice.effects.learned.contains { $0.keys == "db" && $0.meant == .english })
    }

    /// Real use (2026-11-18, 11-26): the cleanup at launch dropped what the person taught on a
    /// second fix (db, sns, dns). It keeps them now; db, common the other way as 유 ("you" in
    /// a chat), is a lesson for where it was taught only.
    @Test func taughtWordsSurviveTheLaunchCleanup() throws {
        var session = try session()
        session.learned = ["db": .english, "sns": .english, "dns": .english, "b": .english]
        #expect(session.learnedNotWorthKeeping() == ["b"])
        #expect(session.learnsOnlyHere("db", meant: .english))
        #expect(!session.learnsOnlyHere("sns", meant: .english))
        #expect(!session.learnsOnlyHere("github", meant: .english))
    }

    /// A word the session switched, gone back over and typed again as another word in the
    /// mode the switch left: judged as any word (해주세요 typed gowntpdy in English mode).
    @Test func aWordTypedOverASwitchIsJudged() throws {
        var session = try session()
        var time = 0.0
        let first = type("apple ", &session, mode: .korean, at: &time)
        #expect(first.first?.choices.first?.plan.insert == "apple ")
        keys(Array(repeating: .backspace, count: 6), &session, mode: .english, at: &time)
        let second = type("gowntpdy ", &session, mode: .english, at: &time)
        #expect(second.first?.choices.first?.plan.insert == "해주세요 ", "\(second.map { $0.choices.map(\.plan) })")
    }

    /// Every whole word fixed by hand is told to the app, learned or not, for the day's review.
    @Test func fixesByHandAreToldForTheReview() throws {
        var session = try session()
        var time = 0.0
        // 그동안 converted and undone: not learned the first time, told all the same.
        #expect(type("rmehddks ", &session, mode: .english, at: &time).count == 1)
        let undo = try #require(session.switchPressed(at: time + 0.5, inTerminal: true) { nil }.conversion)
        let undone = session.finished(undo, carried: undo.choices.first)
        #expect(undone.learned.isEmpty)
        #expect(undone.fix?.keys == "rmehddks")
        #expect(undone.fix?.from == .language(.korean) && undone.fix?.form == .language(.english))
        // A word switched before the space is told with what it became and how long that is.
        session.contextLost()
        session.automatic = false
        time += 5
        #expect(type("tkrhkfmf", &session, mode: .english, at: &time).isEmpty)
        let press = try #require(session.switchPressed(at: time + 0.5, inTerminal: true) { nil }.conversion)
        let choice = try #require(press.choices.first { $0.screen == .english })
        let fix = session.finished(press, carried: choice).fix
        #expect(fix == .init(keys: "tkrhkfmf", from: .language(.english), form: .language(.korean), length: 3))
        // A single key is part of a word being typed, not a word.
        session.contextLost()
        time += 5
        #expect(type("r", &session, mode: .english, at: &time).isEmpty)
        let one = session.switchPressed(at: time + 0.5, inTerminal: true) { nil }
        if let one = one.conversion {
            #expect(session.finished(one, carried: one.choices.first).fix == nil)
        }
    }

    /// A Korean word ending in a particle is never offered split: 사과를 flips and back.
    @Test func koreanWithAParticleIsNotSplitBySwitch() throws {
        var session = try session()
        session.automatic = false
        var time = 0.0
        #expect(type("tkrhkfmf", &session, mode: .english, at: &time).isEmpty)
        var inserts: [String] = []
        for screen in [InputMode.english, .korean] {
            time += 0.5
            let conversion = try #require(session.switchPressed(at: time, inTerminal: true) { nil }.conversion)
            let choice = try #require(conversion.choices.first { $0.screen == screen })
            inserts.append(choice.plan.insert)
            _ = session.finished(conversion, carried: choice)
        }
        #expect(inserts == ["사과를", "tkrhkfmf"])
    }

    @Test func theScoreLeansWhereThePersonFixes() {
        var adaptation = Adaptation()
        let slot = Adaptation.slot(app: "app", kind: .text)
        #expect(adaptation.scoreOffset(slot: slot, screen: .korean) == 0)
        for _ in 0..<3 { adaptation.record(slot: slot, .missed(.korean)) }
        #expect(adaptation.scoreOffset(slot: slot, screen: .korean) > 0.6)
        #expect(adaptation.scoreOffset(slot: slot, screen: .english) == 0)
        for _ in 0..<200 { adaptation.record(slot: slot, .wrong(.korean)) }
        #expect(adaptation.scoreOffset(slot: slot, screen: .korean) == -1.5)
        // Saved before corrections were kept, it still reads.
        let old = try? JSONDecoder().decode(Adaptation.self, from: Data(#"{"counts":{"a|text":[2,1]}}"#.utf8))
        #expect(old?.counts["a|text"] == [2, 1])
    }

    /// ㅋㅋㅋ typed in English mode first in a line waits for the word after it: Korean
    /// after it takes it along; English after it (zz as sleep) leaves it.
    @Test func chatJamoTypedInEnglishGoesWithTheKoreanAfter() throws {
        var session = try session()
        var time = 0.0
        let conversions = type("zzz rmfjrpdy ", &session, mode: .english, terminal: false, at: &time)
        #expect(conversions.last?.choices.first?.plan.insert == "ㅋㅋㅋ 그러게요 ")
        var english = try self.session()
        #expect(type("zzz good ", &english, mode: .english, terminal: false, at: &time).isEmpty)
    }

    @Test func theWordIsFixedBeforeTheKeyThatEndedIt() throws {
        var session = try session()
        var time = 0.0
        // 그동안 typed in English mode: fixed with the space held back, then the space.
        let conversion = try #require(type("rmehddks ", &session, mode: .english, at: &time).first)
        let held = try #require(conversion.before(boundary: " "))
        #expect(held.id == conversion.id)
        #expect(held.choices.map(\.plan) == [ReplacementPlan(deleteCount: 8, expectedOnScreen: "rmehddks",
                                                              insert: "그동안", target: .korean)])
        // Not a key the plan ends with.
        #expect(conversion.before(boundary: ",") == nil)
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

    /// The space came a key early: 못한 것 typed ahtgksr jt is no jt. The same keys after a
    /// whole word are English.
    @Test func aSpaceOneKeyEarlyIsNoEnglish() throws {
        for (typed, line) in [("ahtgksr jt ", "못한ㄱ ㅓㅅ "), ("ahtgks jt ", "못한 jt "), ("ahtgksr ui ", "못한ㄱ ui ")] {
            var session = try session()
            var time = 0.0
            _ = type(typed, &session, mode: .korean, at: &time)
            #expect(session.line.text == line, "\(typed)")
        }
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

    /// Presses the switch and carries out the choice for a word shown in `shown` mode.
    private func pressSwitch(_ session: inout TypingSession, shown: InputMode, at time: Double)
        -> (conversion: TypingSession.Conversion?, effects: TypingSession.Effects) {
        let effects = session.switchPressed(at: time, inTerminal: true) { nil }
        guard let conversion = effects.conversion else { return (nil, effects) }
        return (conversion, session.finished(conversion, carried: conversion.choices.first { $0.screen == shown }))
    }

    private func keys(_ keys: [TypingSession.Key], _ session: inout TypingSession, mode: InputMode, at time: inout Double) {
        for key in keys {
            time += 0.1
            _ = session.key(key, screen: mode, inTerminal: true, at: time)
        }
    }

    @Test func backspaceInKoreanKeepsTheWordForTheSwitch() throws {
        var session = try session()
        var time = 0.0
        // model in Korean mode with a slip: ㅡㅐㅇ다, ⌫ takes ㅏ, l makes 디.
        _ = type("modek", &session, mode: .korean, at: &time)
        keys([.backspace], &session, mode: .korean, at: &time)
        #expect(session.buffer.koreanReading == "ㅡㅐㅇㄷ")
        _ = type("l", &session, mode: .korean, at: &time)
        let flip = pressSwitch(&session, shown: .korean, at: time + 0.5)
        let plan = try #require(flip.conversion?.choices.first { $0.screen == .korean }?.plan)
        #expect(plan.expectedOnScreen == "ㅡㅐㅇ디")
        #expect(plan.insert == "model")
    }

    @Test func backspaceCommitsTheSyllablesBefore() throws {
        var session = try session()
        var time = 0.0
        // 가가, ⌫ ⌫ leaves 가 committed; ㄴ then stands apart: 가ㄴ, not 간.
        _ = type("rkrk", &session, mode: .korean, at: &time)
        keys([.backspace, .backspace], &session, mode: .korean, at: &time)
        _ = type("s", &session, mode: .korean, at: &time)
        #expect(session.buffer.koreanReading == "가ㄴ")
        let flip = pressSwitch(&session, shown: .korean, at: time + 0.5)
        let plan = try #require(flip.conversion?.choices.first { $0.screen == .korean }?.plan)
        #expect(plan.deleteCount == 2)
        #expect(plan.expectedOnScreen == "가ㄴ")
        // A whole syllable goes once nothing is being composed: 각 then ⌫ ⌫ ⌫ … is empty.
        var other = try self.session()
        _ = type("rkr", &other, mode: .korean, at: &time)
        keys([.backspace], &other, mode: .korean, at: &time)
        #expect(other.buffer.koreanReading == "가")
        keys([.backspace, .backspace], &other, mode: .korean, at: &time)
        #expect(other.buffer.current.isEmpty)
    }

    @Test func switchAgainTakesItBack() throws {
        var session = try session()
        var time = 0.0
        _ = type("itda", &session, mode: .english, at: &time)
        let first = pressSwitch(&session, shown: .english, at: time + 0.5)
        #expect(first.conversion?.choices.first { $0.screen == .english }?.plan.insert == "ㅑㅅㅇㅁ")
        let second = pressSwitch(&session, shown: .korean, at: time + 1)
        let back = try #require(second.conversion?.choices.first)
        #expect(back.plan.expectedOnScreen == "ㅑㅅㅇㅁ")
        #expect(back.plan.insert == "itda")
        #expect(session.learned["itda"] == nil)
    }

    @Test func wordGoesOnAfterTheSwitch() throws {
        var session = try session()
        var time = 0.0
        // SSH typed in Korean mode (ㄴㄴㅗ), switched, then 도 typed on in English mode.
        _ = type("SSH", &session, mode: .korean, at: &time)
        _ = pressSwitch(&session, shown: .korean, at: time + 0.5)
        let conversions = type("eh ", &session, mode: .english, at: &time)
        #expect(conversions.first?.choices.first?.plan.insert == "도 ")
        // ㅔ switched to p, then ro typed in English mode: pro, and the p is not learned.
        var other = try self.session()
        _ = type("p", &other, mode: .korean, at: &time)
        #expect(pressSwitch(&other, shown: .korean, at: time + 0.5).effects.learned.isEmpty)
        #expect(type("ro ", &other, mode: .english, at: &time).isEmpty)
        #expect(other.line.beforeCaret == "pro ")
    }

    @Test func aShortWordBeforeGoesWithTheKoreanAfter() throws {
        var session = try session()
        var time = 0.0
        let conversions = type("dj dkssud ", &session, mode: .english, at: &time)
        let plan = try #require(conversions.first?.choices.first?.plan)
        #expect(plan.expectedOnScreen == "dj dkssud ")
        #expect(plan.insert == "어 안녕 ")
        // An English word before stays: the 안녕 alone changes.
        var other = try self.session()
        let alone = type("the dkssud ", &other, mode: .english, at: &time)
        #expect(alone.first?.choices.first?.plan.insert == "안녕 ")
        #expect(alone.first?.choices.first?.plan.expectedOnScreen == "dkssud ")
    }

    @Test func keysAfterASourceSwitchAreNoWordToLearn() throws {
        var session = try session()
        var time = 0.0
        // ㅎ typed in Korean mode, ⌃Space, then dkssud in English mode and the switch: 안녕
        // comes, but the keys were a piece of a word on screen, so nothing is learned.
        _ = type("g", &session, mode: .korean, at: &time)
        session.sourceSwitched(from: .korean)
        _ = type("dkssud", &session, mode: .english, at: &time)
        let flip = pressSwitch(&session, shown: .english, at: time + 0.5)
        #expect(flip.conversion?.choices.first { $0.screen == .english }?.plan.insert == "안녕")
        #expect(flip.effects.learned.isEmpty)
        // Typed from its start, the same is learned.
        var whole = try self.session()
        _ = type("dkssud", &whole, mode: .english, at: &time)
        #expect(pressSwitch(&whole, shown: .english, at: time + 0.5).effects.learned.count == 1)
    }

    /// Types `keys` from `mode` as the app would, following the switches made while typing:
    /// the screen as it ends up, the conversions made, and the mode at the end.
    private func typeFollowing(_ keys: String, _ session: inout TypingSession, from start: InputMode,
                               at time: inout Double) -> (shown: String, conversions: [TypingSession.Conversion], mode: InputMode) {
        var mode = start, committed = "", composing = "", conversions: [TypingSession.Conversion] = []
        func commit() { committed += TypingSession.reading(composing, .korean); composing = "" }
        for character in keys {
            time += 0.1
            if character == " " { commit(); committed.append(" ") }
            else if mode == .korean { composing.append(character) }
            else { committed.append(character) }
            let effects = session.key(character == " " ? .boundary(" ") : .letter(character), screen: mode,
                                      inTerminal: false, at: time)
            guard let conversion = effects.conversion, let choice = conversion.choices.first else { continue }
            conversions.append(conversion)
            commit()
            committed = String(committed.dropLast(choice.plan.deleteCount)) + choice.plan.insert
            mode = choice.plan.target
            composing = conversion.composeKeys
            if conversion.kind == .automatic { session.dropWord() }
            _ = session.finished(conversion, carried: choice)
        }
        commit()
        return (committed, conversions, mode)
    }

    @Test func koreanSureBeforeItsEndSwitchesWhileTyped() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        let typed = typeFollowing("dkssudgktpdy ", &session, from: .english, at: &time)
        #expect(typed.shown == "안녕하세요 ")
        #expect(typed.mode == .korean)
        let first = try #require(typed.conversions.first)
        #expect(first.kind == .whileTyping)
        // The last syllable goes to the input method as keys, to go on composing.
        #expect(!first.composeKeys.isEmpty)
        #expect(first.choices.first?.plan.expectedOnScreen.count ?? 0 < "dkssudgktpdy".count)
    }

    @Test func englishSureBeforeItsEndSwitchesWhileTyped() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        let typed = typeFollowing("design ", &session, from: .korean, at: &time)
        #expect(typed.shown == "design ")
        #expect(typed.mode == .english)
        #expect(typed.conversions.first?.kind == .whileTyping)
        #expect(typed.conversions.first?.composeKeys == "")
    }

    @Test func wordsTypedRightAreNotSwitchedWhileTyped() throws {
        var time = 0.0
        for (keys, mode) in [("dkssudgktpdy rPthr wkqdkwntpdy ", InputMode.korean),
                             ("hello world please design the model ", .english)] {
            var session = try session(whileTyping: true)
            let typed = typeFollowing(keys, &session, from: mode, at: &time)
            #expect(typed.conversions.isEmpty, "\(keys)")
        }
    }

    @Test func theSwitchTakesBackASwitchWhileTyped() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        let typed = typeFollowing("dkssudgk", &session, from: .english, at: &time)
        #expect(typed.conversions.first?.kind == .whileTyping)
        // Meant as typed after all: the switch flips the word back and learns it.
        let flip = session.switchPressed(at: time + 0.5, inTerminal: false) { nil }
        let back = try #require(flip.conversion?.choices.first { $0.screen == .korean })
        #expect(back.plan.insert == "dkssudgk")
        let done = session.finished(try #require(flip.conversion), carried: back)
        #expect(done.learned.first?.meant == .english)
    }

    @Test func theSpaceJudgesASwitchedWordAsIfItWereNot() throws {
        var time = 0.0
        // Switched to English on the way, the particle after it still comes out Korean.
        for (keys, meant) in [("pythondms ", "python은 "), ("macOSdyddmfh ", "macOS용으로 ")] {
            var session = try session(whileTyping: true)
            let typed = typeFollowing(keys, &session, from: .korean, at: &time)
            #expect(typed.shown == meant)
            #expect(typed.conversions.first?.kind == .whileTyping, "\(keys)")
        }
    }

    @Test func aSwitchWhileTypedUndoesWholeRightAfterTheSpace() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        let typed = typeFollowing("dkssudgktpdy ", &session, from: .english, at: &time)
        #expect(typed.shown == "안녕하세요 ")
        // As after an automatic conversion: the switch puts back the keys as typed.
        let flip = session.switchPressed(at: time + 0.3, inTerminal: false) { nil }
        let undo = try #require(flip.conversion)
        #expect(undo.kind == .undo)
        #expect(undo.choices.first?.plan.insert == "dkssudgktpdy ")
        #expect(undo.choices.first?.plan.target == .english)
    }

    @Test func aSwitchWhileTypedErasedAndTypedAgainIsKept() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        _ = typeFollowing("dkssudgktpdy ", &session, from: .english, at: &time)
        for _ in 0..<6 {
            time += 0.1
            _ = session.key(.backspace, screen: .korean, inTerminal: false, at: time)
        }
        let again = typeFollowing("dkssudgktpdy ", &session, from: .english, at: &time)
        #expect(again.conversions.isEmpty)
        #expect(again.shown == "dkssudgktpdy ")
        #expect(session.learned["dkssudgktpdy"] == .english)
    }

    @Test func wordsKeptInThisLanguageAreNotSwitchedWhileTyped() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        session.learned["rkskek"] = .english
        let typed = typeFollowing("rkskek ", &session, from: .english, at: &time)
        #expect(typed.conversions.isEmpty)
        #expect(typed.shown == "rkskek ")
    }

    @Test func wrongModeIsToldFromTheFirstKeys() throws {
        var time = 0.0
        for (keys, start) in [("dkssudgktpdy ", InputMode.english), ("rkatkgkqslek ", .english), ("please ", .korean)] {
            var session = try session(whileTyping: true)
            let typed = typeFollowing(keys, &session, from: start, at: &time)
            let first = try #require(typed.conversions.first, "\(keys)")
            // Switched by its third key at the latest.
            #expect(first.choices.first!.plan.deleteCount <= 3, "\(keys)")
        }
    }

    @Test func chatInKoreanModeIsNotEnglish() throws {
        var session = try session(whileTyping: true)
        var time = 0.0
        let typed = typeFollowing("zzz ", &session, from: .korean, at: &time)
        #expect(typed.conversions.isEmpty)
        #expect(typed.shown == "ㅋㅋㅋ ")
    }

    @Test func theWholeWordTakesBackAnEarlySwitch() throws {
        // 쟈니즈 typed right: its first keys read as wis(dom), the whole word is Korean. With
        // the switch from the third key no common Korean word switches on the way any more
        // (2026-11-02); from the second, as before, this one did, and the space takes it back.
        var session = try session(whileTyping: true)
        session.decider?.thresholds.earlyFrom = 2
        var time = 0.0
        let typed = typeFollowing("wislwm ", &session, from: .korean, at: &time)
        #expect(typed.conversions.first?.kind == .whileTyping)
        #expect(typed.shown == "쟈니즈 ")
    }

    /// A slip in Korean makes keys no Korean word starts with, but no English word either:
    /// 그러나 typed rfjsk (ㅡ left out) stays Korean while typed; English in Korean mode still
    /// switches by its third key (`langpack typos`).
    @Test func slipsInKoreanAreNotSwitchedWhileTyped() throws {
        for keys in ["rfjsk", "eoks", "dln", "rdml"] {
            var session = try session(whileTyping: true)
            var time = 0.0
            #expect(typeFollowing(keys + " ", &session, from: .korean, at: &time).conversions.allSatisfy { $0.kind != .whileTyping }, "\(keys)")
        }
        var session = try session(whileTyping: true)
        var time = 0.0
        #expect(typeFollowing("this ", &session, from: .korean, at: &time).conversions.first?.kind == .whileTyping)
    }

    @Test func switchingBackMidWordUndoesTheSwitchAndLearns() throws {
        var session = try session(whileTyping: true)
        // si switches at its second key with the first-keys switch from the second key.
        session.decider?.thresholds.earlyFrom = 2
        var time = 0.0
        var mode = InputMode.korean
        for character in "sid" {
            time += 0.1
            let effects = session.key(.letter(character), screen: mode, inTerminal: false, at: time)
            if let conversion = effects.conversion, let choice = conversion.choices.first {
                mode = choice.plan.target
                _ = session.finished(conversion, carried: choice)
            }
        }
        #expect(mode == .english)
        // The person switches back to Korean: the word goes back to its Korean reading.
        let back = session.sourceSwitched(from: .english)
        let choice = try #require(back.conversion?.choices.first)
        #expect(choice.plan.target == .korean)
        #expect(choice.plan.insert + TypingSession.reading(back.conversion!.composeKeys, .korean) == "냥")
        _ = session.finished(back.conversion!, carried: choice)
        _ = session.key(.letter("d"), screen: .korean, inTerminal: false, at: time + 0.1)
        _ = session.key(.letter("l"), screen: .korean, inTerminal: false, at: time + 0.15)
        let end = session.key(.boundary(" "), screen: .korean, inTerminal: false, at: time + 0.2)
        #expect(end.conversion == nil)
        #expect(end.learned.first?.meant == .korean)
    }

    @Test func fixesLeanThePlaceTheyWereMadeIn() {
        var adaptation = Adaptation()
        let address = Adaptation.slot(app: "com.apple.Safari", kind: .address)
        #expect(adaptation.englishBias(slot: address, kind: .address) == 1)
        for _ in 0..<3 { adaptation.record(slot: address, meant: .korean) }
        #expect(adaptation.englishBias(slot: address, kind: .address) < 1)
        let chat = Adaptation.slot(app: "com.kakao.KakaoTalkMac", kind: .text)
        for _ in 0..<1000 { adaptation.record(slot: chat, meant: .english) }
        // Never more than ±2 from the person's fixes.
        #expect(adaptation.englishBias(slot: chat, kind: .text) == 2)
    }
}
