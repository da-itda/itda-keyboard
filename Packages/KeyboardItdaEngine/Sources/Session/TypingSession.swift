/// Everything keyboard-itda decides while someone types, apart from the system itself: the
/// word being typed, the line it is on, the language of the word before (for particles),
/// the last automatic conversion (for undo and for going back over it), the preview while
/// a word is typed and the label for a word the caret went back to.
///
/// The app feeds it what the keyboard did and carries out what it returns; the simulator
/// (`Tools/langpack simulate`) feeds it the same events for thousands of sentences, so
/// what is measured there is what runs here. Times are seconds on any monotonic clock.
public struct TypingSession: Sendable {
    /// A key as far as the session cares.
    public enum Key: Equatable, Sendable {
        /// Part of a word: a letter, `-`, `_`, `.`, a digit or another symbol.
        case letter(Character)
        /// Ends the word: a space or punctuation.
        case boundary(Character)
        /// `(`, `[`, `{`: ends the word too, but nothing before it is converted with it.
        case opener(Character)
        case backspace
        /// The caret one character left or right (an arrow key without Shift).
        case left, right
        /// Up, down, Home, End, Shift with an arrow: the caret went somewhere unknown.
        case caretElsewhere
        /// Return, Tab, Escape or another key that starts over.
        case reset
    }

    public enum Kind: String, Sendable {
        case automatic, manual, undo
        /// The word being typed, switched before it ends; the keys after it go on with it.
        case whileTyping
    }

    /// One way to carry out a conversion: the plan if the word shows in `screen` mode.
    public struct Choice: Equatable, Sendable {
        public let screen: InputMode
        public let plan: ReplacementPlan

        public init(screen: InputMode, plan: ReplacementPlan) {
            self.screen = screen
            self.plan = plan
        }
    }

    /// A fix by hand, as a verdict on the automatic decision for a word typed in `screen`.
    public enum Correction: Equatable, Sendable {
        /// Left as typed, then switched by hand: it should have converted.
        case missed(InputMode)
        /// Converted, then undone: it should have been left.
        case wrong(InputMode)
        /// A switch taken straight back: the `missed` it counted was no miss.
        case withdrawn(InputMode)
    }

    /// A conversion for the app to carry out, then report with `finished`.
    public struct Conversion: Equatable, Sendable {
        public let id: Int
        public let kind: Kind
        /// The app picks the one the screen shows (or the input source says).
        public let choices: [Choice]
        /// The word's mode is known, so where the screen cannot be checked it is trusted.
        public let knownScreen: Bool
        /// Keys to press once the input source is Korean, after the plan's text: the last
        /// syllable, so the input method composes it and the next keys can join it (아 typed
        /// as text would never become 안).
        public var composeKeys = ""

        /// The same conversion made before `boundary`, the key that ended the word, reaches
        /// the app: the app holds that key and sends it after, so the app's own autocorrect
        /// never sees the wrong word (TextEdit made Swiftly of tqlvmxmfl before it was
        /// fixed). Nil when a plan does not end with it.
        public func before(boundary: Character) -> Conversion? {
            guard kind == .automatic else { return nil }
            var held: [Choice] = []
            for choice in choices {
                let plan = choice.plan
                guard plan.deleteCount > 0, plan.expectedOnScreen.last == boundary, plan.insert.last == boundary
                else { return nil }
                held.append(Choice(screen: choice.screen, plan: ReplacementPlan(
                    deleteCount: plan.deleteCount - 1, expectedOnScreen: String(plan.expectedOnScreen.dropLast()),
                    insert: String(plan.insert.dropLast()), target: plan.target)))
            }
            return Conversion(id: id, kind: kind, choices: held, knownScreen: knownScreen, composeKeys: composeKeys)
        }
    }

    /// The small label by the caret.
    public struct Label: Equatable, Sendable {
        public enum Anchor: Equatable, Sendable {
            /// The caret the app reports.
            case caret
            /// A terminal's caret, found on screen from the text around it.
            case terminal(before: String, after: String, pendingColumns: Int)
        }

        public let text: String
        /// The language `text` is in.
        public let target: InputMode
        /// A key to press, shown faintly.
        public let hint: String
        public let anchor: Anchor

        public init(text: String, target: InputMode, hint: String, anchor: Anchor) {
            self.text = text
            self.target = target
            self.hint = hint
            self.anchor = anchor
        }
    }

    /// Why a word was or was not converted, for the decision log. The word itself is only
    /// for the development typing log, which the person turns on (spec 13 otherwise).
    public struct Note: Equatable, Sendable {
        public let screen: InputMode
        public let keys: Int
        public let previousWasKorean: Bool?
        public let reason: String
        public let margin: Double
        public let converted: Bool
        /// The keys typed, what followed them, what the screen showed, what it became.
        public var word = ""
        public var trailing = ""
        public var shown = ""
        public var result = ""
        /// The line as followed, after the word.
        public var line = ""
    }

    /// What a call asks the app to do.
    public struct Effects: Equatable, Sendable {
        public var conversion: Conversion?
        public var note: Note?
        /// Words learned, to be saved.
        public var learned: [(keys: String, meant: InputMode)] = []
        /// Words to forget: a fix taken straight back.
        public var forgotten: [String] = []
        /// Words learned as English with Korean after it, to be saved: the keys and how many
        /// stay English. A word has one lesson: this one replaces one in `learned`.
        public var learnedMixed: [(keys: String, headKeys: Int)] = []
        /// What a fix by hand says about the automatic decision here, for the place it was
        /// made in (`Adaptation`).
        public var correction: Correction?
        /// A whole word fixed by hand, learned or not, for the day's review (`DailyReview`).
        public var fix: FixTracker.Press?
        /// Hide the label now.
        public var hideLabel = false
        /// Call `check` once the caret has rested a moment.
        public var checkSoon = false
        /// The switch found no word to fix: the person pressed it for the other language
        /// from here on, so the input source goes over.
        public var toggleSource = false

        public init() {}

        public static func == (a: Effects, b: Effects) -> Bool {
            a.conversion == b.conversion && a.note == b.note && a.hideLabel == b.hideLabel
                && a.checkSoon == b.checkSoon && a.forgotten == b.forgotten
                && a.learned.map { "\($0.keys)\($0.meant)" } == b.learned.map { "\($0.keys)\($0.meant)" }
                && a.correction == b.correction
                && a.learnedMixed.map { "\($0.keys)\($0.headKeys)" } == b.learnedMixed.map { "\($0.keys)\($0.headKeys)" }
                && a.toggleSource == b.toggleSource && a.fix == b.fix
        }
    }

    public var decider: Decider?
    /// Words fixed by hand: the language meant, by lowercased keys.
    public var learned: [String: InputMode] = [:]
    /// Words fixed by hand into English with Korean after it (cps가): how many keys stay English.
    public var learnedMixed: [String: Int] = [:]
    public var automatic = true
    public var previewEnabled = true
    /// Show the other reading of the word being typed from its first key, whatever the
    /// engine thinks of it (ㅔ shows p, ㅔ개 shows pro): the person's choice in Settings.
    public var previewAlways = false
    public var checkEnabled = true
    /// Switch the word being typed as soon as it is sure to be the other language, before
    /// the space (`Decider.surelyOtherLanguage`).
    public var switchWhileTyping = true

    public private(set) var buffer = WordBuffer()
    public private(set) var line = TerminalLine()
    /// The language of the word before, for the particle rule; nil when unknown.
    public private(set) var previousWasKorean: Bool?
    /// Keys handled; the switch undoes an automatic conversion only if none came since.
    public private(set) var typedCount = 0

    /// The switch right after an automatic conversion undoes it within this long.
    public var undoWindow = 3.0
    /// A word ended by a space stays the switch's while nothing else is typed.
    public var switchWindow = 600.0

    private struct Automatic {
        let id: Int
        let word: String
        let trailing: String
        let screen: InputMode
        let plan: ReplacementPlan
        let typedCount: Int
        let at: Double
        /// Typed on to letters on screen: taken back, it teaches nothing.
        var joined = false
    }

    private var lastAutomatic: Automatic?
    /// Set by Backspace straight after an automatic conversion: the next word is left as
    /// typed, and the same keys again are learned (spec 10.1 item 4).
    private var editing: (keys: String, screen: InputMode)?
    private var backspacesSinceAutomatic = 0
    /// The word by a caret the person moved back, while its other reading is shown.
    public private(set) var checked: (keys: String, screen: InputMode, trailing: String)?
    /// The last boundary closed a bracket or quote, and the word now typed came straight
    /// after it: a particle there is Korean (XIV)는).
    private var closingBefore = false
    private var wordAfterClosing = false
    private var previewWord = ""
    private var previewRun = 0
    private var mistypedRun = 0
    private var nextID = 0
    /// What each pending manual conversion acts on, to learn from once it is done, and
    /// whether the line has the word yet (a word still being typed is not in it).
    private var pendingManual: [Int: (word: String, trailing: String, inLine: Bool, breaks: [Int], whole: Bool,
                                      step: SwitchStep?)] = [:]
    private var pendingUndo: [Int: Automatic] = [:]
    /// The rounds of forms a first press of the switch offered, by the mode each is for.
    private var pendingRounds: [Int: [InputMode: [SwitchForm]]] = [:]
    public init(decider: Decider? = nil) {
        self.decider = decider
    }

    // MARK: Keys

    /// - Parameters:
    ///   - screen: the input mode the key goes in, nil when it is neither.
    ///   - inTerminal: the frontmost app is a terminal.
    /// - Returns: for a boundary, possibly an automatic conversion; the app holds the keys
    ///   typed after it until the conversion is done.
    public mutating func key(_ key: Key, screen: InputMode?, inTerminal: Bool, at now: Double) -> Effects {
        typedCount += 1
        var effects = Effects()
        if case .letter = key {} else { surelyRun = 0 }
        if key != .backspace { erasedWord = false }
        switch key {
        case .letter(let character):
            endCheck()
            if buffer.current.isEmpty {
                wordAfterClosing = closingBefore
                // Keys typed straight on to letters on screen (⌫ back into a word, then the
                // rest typed again: 어|렵다고, 드릴|께요) go on a word whose start is not theirs.
                // After the person's own switch of the input source they are a part of their own
                // (1password, then 에 typed as dp).
                startedOnLetters = !goesOnFromSwitch && (line.beforeCaret.last.map { $0.isLetter || $0.isNumber } ?? false)
                wordIsWhole = !goesOnFromSwitch && !startedOnLetters
                goesOnFromSwitch = false
                switchedThisWord = false
                switchedFrom = nil
                switchedEarly = false
                keptByPerson = false
                setByPerson = nil
                lastContinued = nil
                surelyRun = 0
            }
            closingBefore = false
            buffer.type(character, korean: screen == .korean)
            effects.conversion = switchedWhileTyping(screen: screen, inTerminal: inTerminal)
        case .boundary(let character), .opener(let character):
            // `(` ends the word before it as a space does.
            endCheck()
            goesOnFromSwitch = false
            buffer.boundary(character, at: now)
            if let ended = buffer.ended {
                effects = wordEnded(ended.word, ended.trailing, breaks: ended.breaks, screen: screen, inTerminal: inTerminal,
                                    at: now)
            } else {
                line.type(String(character))
            }
            closingBefore = ")]}'\"".contains(character)
            wordAfterClosing = false
        case .backspace:
            endCheck()
            backspace(screen: screen)
        case .left, .right, .caretElsewhere:
            effects.hideLabel = true
            caretMoved(key, screen: screen, inTerminal: inTerminal)
            effects.checkSoon = checkEnabled
        case .reset:
            contextLost()
        }
        return effects
    }

    /// A shortcut (⌘, ⌃ or ⌥ with a key), a click outside a terminal, a change of app: the
    /// caret may be anywhere.
    public mutating func contextLost() {
        buffer.reset()
        line.reset()
        previousWasKorean = nil
        editing = nil
        // ⌘A then ⌫ is no going back over the last conversion.
        lastAutomatic = nil
        lastSwitch = nil
        leftAlone = nil
        goesOnFromSwitch = false
        endCheck()
    }

    /// The person switched the input source (⌃Space, Caps Lock, the menu): a new word
    /// starts, but the sentence goes on, and the word before still counts for a particle.
    /// - Parameter previous: the mode the word so far was typed in.
    ///
    /// Switched back, mid-word, to the mode the session switched the word from while it
    /// was typed: that switch was wrong. The word goes back to its keys in that mode and
    /// goes on there, and is kept so at its end (learned, as an undo would).
    @discardableResult
    public mutating func sourceSwitched(from previous: InputMode?) -> Effects {
        var effects = Effects()
        if automatic, let started = switchedFrom, let previous, previous != started, !buffer.current.isEmpty,
           buffer.breaks.isEmpty {
            let word = buffer.current
            if var plan = Self.manualPlan(word: word, trailing: "", screen: previous, breaks: []),
               plan.target == started, Self.flipsWhole(word: word, plan: plan, screen: previous) {
                var composeKeys = ""
                if started == .korean {
                    let tail = WordBuffer.lastSyllableLength(of: Substring(word))
                    composeKeys = String(word.suffix(tail))
                    let head = KeyStroke.keys(typed: word.dropLast(tail)).map(TwoSetKorean.compose) ?? ""
                    plan = ReplacementPlan(deleteCount: plan.deleteCount, expectedOnScreen: plan.expectedOnScreen,
                                           insert: head, target: .korean)
                }
                switchedFrom = nil
                switchedEarly = false
                keptByPerson = true
                buffer.restart(with: word, composingLast: composeKeys.count)
                effects.conversion = makeConversion(.whileTyping, [Choice(screen: previous, plan: plan)],
                                                    knownScreen: true, composeKeys: composeKeys)
                return effects
            }
        }
        commitWord(screen: previous)
        endCheck()
        return effects
    }

    /// Drops the word being typed, as after a conversion; the line keeps it.
    public mutating func dropWord() {
        buffer.reset()
    }

    /// The word being typed has ended without a boundary; the line takes what it shows.
    private mutating func commitWord(screen: InputMode?) {
        if !buffer.current.isEmpty, let screen {
            line.type(screen == .korean ? buffer.koreanReading : buffer.current)
            // The keys after it go on the same word on screen: what they make is part of one.
            goesOnFromSwitch = true
        }
        buffer.reset()
    }

    private mutating func backspace(screen: InputMode?) {
        let before = buffer.current
        if let screen {
            // Korean mode takes a jamo, or a syllable once nothing is being composed (WordBuffer).
            buffer.backspace(korean: screen == .korean)
        } else {
            buffer.reset()
        }
        if before.isEmpty { line.backspace() } else if buffer.current.isEmpty { erasedWord = true }
        // Going back over an automatic conversion, with nothing else typed since.
        guard let last = lastAutomatic,
              typedCount - last.typedCount == backspacesSinceAutomatic + 1,
              let (piece, _) = ManualConversion.convertiblePiece(of: last.word, trailing: last.trailing)
        else { return }
        backspacesSinceAutomatic += 1
        editing = (piece.lowercased(), last.screen)
    }

    private mutating func caretMoved(_ key: Key, screen: InputMode?, inTerminal: Bool) {
        commitWord(screen: screen)
        previousWasKorean = nil
        editing = nil
        endCheck()
        guard inTerminal else { return line.reset() }
        switch key {
        case .left: line.left()
        case .right: line.right()
        default: line.reset()
        }
    }

    private mutating func endCheck() {
        checked = nil
    }

    // MARK: Automatic conversion

    private mutating func wordEnded(_ word: String, _ trailing: String, breaks: [Int], screen: InputMode?,
                                    inTerminal: Bool, at now: Double) -> Effects {
        var effects = Effects()
        let left = leftAlone
        leftAlone = nil
        endedSure = nil
        lastContinued = nil
        let set = setByPerson
        setByPerson = nil
        let shownWord = screen == .korean ? WordBuffer.koreanReading(word, breaks: breaks) : word
        guard automatic, var decider, let screen else {
            if screen != nil { line.type(shownWord + trailing) }
            previousWasKorean = screen.map { $0 == .korean }
            return effects
        }
        // Fixed with Backspace in a way plain composing would not show (가ㄱ, not 각): the
        // screen is the person's, left as it is; the switch still takes it.
        if shownWord != Self.reading(word, screen) {
            line.type(shownWord + trailing)
            previousWasKorean = screen == .korean
            effects.note = Note(screen: screen, keys: word.count, previousWasKorean: nil, reason: "고치는 중", margin: 0,
                                converted: false, word: word, trailing: trailing, shown: shownWord,
                                result: shownWord + trailing, line: line.text)
            return effects
        }
        // Switched by the person while typed, nothing typed after: the word is what the switch
        // made it (sns, not 눈 again at the space). Learned when it would have been changed.
        if set == word {
            let before = previousWasKorean
            line.type(shownWord + trailing)
            previousWasKorean = screen == .korean
            decider.learned = learned
            decider.learnedMixed = learnedMixed
            if decider.verdict(word: word, trailing: trailing, screen: screen, previousWasKorean: before,
                               inTerminal: inTerminal).plan != nil,
               let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing), piece.count >= 2,
               !Self.saysNothing(piece, as: screen) {
                effects.learned.append(learn(piece.lowercased(), meant: screen))
                effects.fix = settledFix(piece.lowercased(), as: screen, length: shownWord.count)
            }
            effects.note = Note(screen: screen, keys: word.count, previousWasKorean: nil, reason: "스위치로 정함",
                                margin: 0, converted: false, word: word, trailing: trailing, shown: shownWord,
                                result: shownWord + trailing, line: line.text)
            return effects
        }
        if keptByPerson {
            // Switched back by the person: as typed, and learned.
            keptByPerson = false
            line.type(shownWord + trailing)
            previousWasKorean = screen == .korean
            if let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing), piece.count >= 2,
               !Self.saysNothing(piece, as: screen) {
                effects.learned.append(learn(piece.lowercased(), meant: screen))
                effects.fix = settledFix(piece.lowercased(), as: screen, length: shownWord.count)
            }
            effects.note = Note(screen: screen, keys: word.count, previousWasKorean: nil, reason: "치는 중 바꿈을 되돌림 (학습)",
                                margin: 0, converted: false, word: word, trailing: trailing, shown: shownWord,
                                result: shownWord + trailing, line: line.text)
            return effects
        }
        // Only the space after a conversion taken back: a word glued on to it (cps가, then
        // cpsfmf for cps를), not the conversion gone back over; it is judged as any word.
        let gluedOn = lastAutomatic.map { $0.trailing == " " && backspacesSinceAutomatic == 1 } ?? false
        let wasEditing = editing
        if editing != nil {
            // Only the space after a word converted to English taken back, and a particle typed
            // on to it in English mode (cps, ⌫, rk): the particle is Korean (cps가).
            if let last = lastAutomatic, last.trailing == " ", last.plan.target == .english, backspacesSinceAutomatic == 1,
               screen == .english, word.allSatisfy({ $0.isASCII && $0.isLetter }), let keys = KeyStroke.keys(typed: word),
               JosaSplitter.particles.contains(TwoSetKorean.compose(keys)) {
                self.editing = nil
                lastAutomatic = nil
                let particle = TwoSetKorean.compose(keys)
                let plan = ReplacementPlan(deleteCount: word.count + trailing.count, expectedOnScreen: word + trailing,
                                           insert: particle + trailing, target: .korean)
                line.type(particle + trailing)
                previousWasKorean = true
                effects.note = Note(screen: screen, keys: word.count, previousWasKorean: false, reason: "조사 이어 붙임",
                                    margin: 0, converted: true, word: word, trailing: trailing, shown: word,
                                    result: particle + trailing, line: line.text)
                effects.conversion = makeConversion(.automatic, [Choice(screen: screen, plan: plan)], knownScreen: false)
                return effects
            }
            self.editing = nil
        }
        decider.learned = learned
        decider.learnedMixed = learnedMixed
        // Typed on to letters on screen, and sure all the same: judged by what stands before it.
        let joined = startedOnLetters && !gluedOn && wasEditing?.keys != word.lowercased()
            && !(line.afterCaret.first?.isLetter ?? false)
            ? decider.joinedVerdict(word: word, trailing: trailing, before: line.beforeCaret, screen: screen) : nil
        // Gone back over a conversion, then a different word typed whole in the mode it left
        // (gowntpdy for 해주세요 after gonwtpdy): the mode was the session's, not the person's,
        // so a word sure to be the other language is converted as any.
        let typedOverSwitch = wasEditing.map { editing in
            !startedOnLetters && wordIsWhole && editing.keys != word.lowercased()
                && { () -> Bool in
                    let verdict = decider.verdict(word: word, trailing: trailing, screen: screen,
                                                  previousWasKorean: previousWasKorean, inTerminal: inTerminal)
                    guard let plan = verdict.plan else { return false }
                    // Korean in the English mode the conversion left: that mode was never the
                    // person's (ia, then 일러스트 typed dlffjtmxm), so any reason will do.
                    return [.commonWord, .knownWord, .learned].contains(verdict.reason)
                        || (screen == .english && editing.screen == .korean && plan.target == .korean)
                }()
        } ?? false
        if let editing = wasEditing, !gluedOn, !typedOverSwitch, joined == nil {
            // Going back over a conversion: leave this word as typed. Typing the original
            // keys again says the conversion was wrong.
            line.type(Self.reading(word, screen) + trailing)
            previousWasKorean = screen == .korean
            let keys = ManualConversion.convertiblePiece(of: word, trailing: trailing).map { $0.piece.lowercased() }
            // Never jamo kept as Korean (ㅕㄴㄷㄱ들이): typed again, that was trying it once more.
            let retyped = keys == editing.keys && screen == editing.screen
                && !(screen == .korean && Self.reading(word, screen).contains(where: ManualConversion.isLoneJamo))
            if retyped, lastAutomatic?.joined != true {
                effects.learned.append(learn(editing.keys, meant: editing.screen))
                effects.fix = settledFix(editing.keys, as: editing.screen, length: Self.reading(word, screen).count)
            }
            effects.note = Note(screen: screen, keys: word.count, previousWasKorean: nil,
                                reason: retyped ? "고쳐 다시 침 (학습)" : "고치는 중", margin: 0, converted: false,
                                word: word, trailing: trailing, shown: Self.reading(word, screen),
                                result: Self.reading(word, screen), line: line.text)
            return effects
        }
        // Typed on to letters on screen: the rest of a word whose start the session never saw
        // (셨다는 after 르, 께요 after 드릴), no word to judge. Left as typed; the switch still
        // takes it.
        if startedOnLetters, !gluedOn, joined == nil {
            let shown = Self.reading(word, screen)
            lastContinued = word
            line.type(shown + trailing)
            previousWasKorean = screen == .korean
            effects.note = Note(screen: screen, keys: word.count, previousWasKorean: nil, reason: "이어 친 단어", margin: 0,
                                converted: false, word: word, trailing: trailing, shown: shown, result: shown + trailing,
                                line: line.text)
            return effects
        }
        var verdict = joined ?? decider.verdict(word: word, trailing: trailing, screen: screen,
                                                previousWasKorean: previousWasKorean, inTerminal: inTerminal,
                                                afterClosing: wordAfterClosing)
        // 못한ㄱ ㅓㅅ: the rest of 것 after a space one key early, no jt.
        if screen == .korean, verdict.plan != nil, verdict.reason != .learned, !startedOnLetters,
           decider.spaceCameEarly(before: line.beforeCaret, word: word) {
            verdict = .init(plan: nil, reason: .koreanTypo, margin: verdict.margin)
        }
        let shown = Self.reading(word, screen)
        var plan = verdict.plan
        var reason = (joined == nil ? "" : "이어 친 단어+") + verdict.reason.rawValue
        // Switched while typed: the space decides as if it had not been, from the mode the
        // word was started in (iterm보다, macOS용으로 typed in Korean mode), and the screen
        // is brought to that. Never flipped back whole: the switch said otherwise.
        if let started = switchedFrom {
            plan = nil
            reason = "치는 중 바꿈"
            let then = decider.verdict(word: word, trailing: trailing, screen: started,
                                       previousWasKorean: previousWasKorean, inTerminal: inTerminal,
                                       afterClosing: wordAfterClosing)
            let before = Self.reading(word, started) + trailing
            let meant = then.plan.map { String(before.dropLast($0.deleteCount)) + $0.insert } ?? before
            let now = shown + trailing
            // Switched by the odds alone: the whole word takes it back when it is sure the
            // word was meant as typed (a word of that language, a command, a learned word),
            // or a Korean slip (aben is 모두 mistyped, 뮤두), not when it is merely too short
            // to tell (dl at a sentence's start is 이) or broken (dlallw is no English).
            // Unclear, the keys' look decides (margin: Korean over English).
            let leansAsTyped = then.reason == .unclear && (started == .korean) == (then.margin > 0)
            let sureAsTyped = then.plan == nil && (Self.sureReasons.contains(then.reason) || leansAsTyped)
            // Never a head put back as typed that is no sure word there (tkaqnrhf of 삼부골2로,
            // switched to Korean from its first keys): the switch read it better.
            let unsureHead = then.plan != nil && !Self.keptHeadIsSure(word: word, before: before, meant: meant,
                                                                     screen: started, decider: decider,
                                                                     previousWasKorean: previousWasKorean,
                                                                     inTerminal: inTerminal)
            if meant != now, !unsureHead, meant != before || (switchedEarly && sureAsTyped) {
                let kept = zip(now, meant).prefix { $0 == $1 }.count
                let insert = String(meant.dropFirst(kept))
                plan = ReplacementPlan(deleteCount: now.count - kept, expectedOnScreen: String(now.dropFirst(kept)),
                                       insert: insert,
                                       target: insert.contains(where: { !$0.isASCII && $0.isLetter }) ? .korean : .english)
                reason = "치는 중 바꿈+" + then.reason.rawValue
            }
        }
        // Sure of this word as Korean, the word just before, left as English for being short
        // or unclear, goes with it when it is a Korean word too: dj dkssud is 어 안녕.
        if let left, let current = plan, screen == .english, current.target == .korean,
           current.expectedOnScreen == word + trailing, left.typedCount + word.count + 1 == typedCount,
           left.trailing == " ", decider.koreanInContext(left.word) {
            let leftKorean = Self.reading(left.word, .korean)
            plan = ReplacementPlan(deleteCount: left.word.count + 1 + current.deleteCount,
                                   expectedOnScreen: left.word + " " + current.expectedOnScreen,
                                   insert: leftKorean + " " + current.insert, target: .korean)
            reason += "+앞 단어"
        }
        line.type(shown + trailing)
        if let plan { line.replaceBeforeCaret(plan.deleteCount, with: plan.insert) }
        effects.note = Note(screen: screen, keys: word.count, previousWasKorean: previousWasKorean,
                            reason: reason, margin: verdict.margin, converted: plan != nil,
                            word: word, trailing: trailing, shown: shown,
                            result: plan.map { String((shown + trailing).dropLast(min($0.deleteCount, shown.count + trailing.count))) + $0.insert }
                                ?? shown + trailing,
                            line: line.text)
        previousWasKorean = (plan?.target ?? screen) == .korean
        guard let plan else {
            if switchedFrom == nil, Self.sureAsTyped(word, trailing: trailing, screen: screen, reason: verdict.reason,
                                                    decider: decider) {
                endedSure = typedCount
            }
            if screen == .english, [.tooShort, .unclear, .chat].contains(verdict.reason) {
                leftAlone = (word, trailing, typedCount)
            }
            if let started = switchedFrom {
                recordSwitchWhileTyped(word, trailing, from: started, shown: shown + trailing, target: screen, at: now)
            }
            return effects
        }
        let conversion = makeConversion(.automatic, [Choice(screen: screen, plan: plan)], knownScreen: false)
        // Recorded now, not when it is done: a Backspace may come first.
        lastAutomatic = Automatic(id: conversion.id, word: word, trailing: trailing, screen: screen, plan: plan,
                                  typedCount: typedCount, at: now, joined: joined != nil)
        if let started = switchedFrom, plan.deleteCount <= shown.count + trailing.count {
            let fixed = String((shown + trailing).dropLast(plan.deleteCount)) + plan.insert
            recordSwitchWhileTyped(word, trailing, from: started, shown: fixed, target: plan.target, at: now,
                                   id: conversion.id)
        }
        backspacesSinceAutomatic = 0
        effects.conversion = conversion
        return effects
    }

    /// Reasons that say a word left as typed is a word of its screen's language, not merely
    /// left for want of a better reading.
    static let sureReasons: Set<Decider.Reason> = [.learned, .commonWord, .knownWord, .command, .installed,
                                                   .englishCapital, .chat, .shortKorean, .conversational, .koreanTypo]

    /// Whether the start of `meant` that the space would put back as typed in `screen` (all
    /// of it before the part the verdict changed) is a sure word there. True when nothing is
    /// put back as typed, or the keys of that start cannot be told.
    static func keptHeadIsSure(word: String, before: String, meant: String, screen: InputMode, decider: Decider,
                               previousWasKorean: Bool?, inTerminal: Bool) -> Bool {
        let kept = String(zip(before, meant).prefix { $0 == $1 }.map(\.0))
        let letters = String(kept.prefix { $0.isLetter })
        guard letters.count >= 2,
              let length = (1...word.count).reversed().first(where: { reading(String(word.prefix($0)), screen) == letters })
        else { return true }
        let head = decider.verdict(word: String(word.prefix(length)), trailing: "", screen: screen,
                                   previousWasKorean: previousWasKorean, inTerminal: inTerminal)
        return head.plan == nil && sureReasons.contains(head.reason)
    }

    /// A word switched while typed, now ended, counts as converted automatically from the
    /// mode it was started in: the switch straight after takes it all back, and Backspace
    /// over it then the same keys again keep them (dkssudgktpdy typed again stays).
    private mutating func recordSwitchWhileTyped(_ word: String, _ trailing: String, from started: InputMode,
                                                 shown: String, target: InputMode, at now: Double, id: Int? = nil) {
        let before = Self.reading(word, started) + trailing
        let conversionID = id ?? { nextID += 1; return nextID }()
        lastAutomatic = Automatic(id: conversionID, word: word, trailing: trailing, screen: started,
                                  plan: ReplacementPlan(deleteCount: before.count, expectedOnScreen: before,
                                                        insert: shown, target: target),
                                  typedCount: typedCount, at: now)
        backspacesSinceAutomatic = 0
    }

    /// A word left as typed for sure: common in its screen's language, or taught so, and
    /// its other reading no common word of the other (이것을, 폰트는: not dlrjtdmf; so is 내
    /// as well, which the switch may be for).
    static func sureAsTyped(_ word: String, trailing: String, screen: InputMode, reason: Decider.Reason,
                            decider: Decider) -> Bool {
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return false }
        let form = piece.lowercased()
        guard reason == .commonWord || (reason == .learned && decider.learned[form] == screen) else { return false }
        switch screen {
        case .korean: return decider.englishWords.count(form) < decider.thresholds.commonEnglish
        case .english: return decider.koreanCount(TwoSetKorean.compose(keys)) < decider.thresholds.commonKorean
        }
    }

    // MARK: The switch

    /// Right ⌘ on its own.
    /// - Parameter screenText: for an app that reports its text, what is before and after
    ///   the caret; asked only when the session has no word of its own.
    public mutating func switchPressed(at now: Double, inTerminal: Bool,
                                       screenText: () -> (before: String, after: String)?) -> Effects {
        var effects = Effects()
        effects.hideLabel = true
        // Right after an automatic conversion, with nothing typed since: undo it.
        if let last = lastAutomatic, typedCount == last.typedCount, now - last.at <= undoWindow {
            lastAutomatic = nil
            let undo = ReplacementPlan(deleteCount: last.plan.insert.count, expectedOnScreen: last.plan.insert,
                                       insert: last.plan.expectedOnScreen, target: last.screen)
            effects.conversion = makeConversion(.undo, [Choice(screen: last.plan.target, plan: undo)], knownScreen: true)
            pendingUndo[effects.conversion!.id] = last
            buffer.reset()
            return effects
        }
        lastAutomatic = nil
        // Straight after a word left as typed for sure, nothing typed since: the switch is for
        // the language of what comes next (이것을 then ⌘, px), not for that word.
        if buffer.current.isEmpty, checked == nil, lastSwitch.map({ $0.typedCount != typedCount }) ?? true,
           endedSure == typedCount {
            endedSure = nil
            effects.toggleSource = true
            return effects
        }
        // The switch again with nothing typed since: the next form of the word (cpsrk, cps가,
        // 첸가), and from the last the word goes back as it was.
        if let done = lastSwitch, typedCount == done.typedCount {
            lastSwitch = nil
            let conversion: Conversion
            if let round = done.round {
                let next = SwitchStep(forms: round.forms, at: (round.at + 1) % round.forms.count)
                let from = round.forms[round.at]
                conversion = makeConversion(.manual, [Choice(screen: from.mode, plan: from.plan(to: next.form))],
                                            knownScreen: true)
                pendingManual[conversion.id] = (done.word, done.trailing, done.inLine, done.breaks, done.whole, next)
            } else {
                let back = ReplacementPlan(deleteCount: done.plan.insert.count, expectedOnScreen: done.plan.insert,
                                           insert: done.plan.expectedOnScreen, target: done.screen)
                conversion = makeConversion(.manual, [Choice(screen: done.plan.target, plan: back)], knownScreen: true)
                pendingManual[conversion.id] = (done.word, done.trailing, done.inLine, done.breaks, done.whole, nil)
            }
            buffer.reset()
            effects.conversion = conversion
            return effects
        }
        // The word being typed was erased: the switch is for typing it again in the other
        // language. The word now before the caret was finished long before.
        if erasedWord, buffer.current.isEmpty {
            erasedWord = false
            endCheck()
            buffer.reset()
            effects.toggleSource = true
            return effects
        }
        // The word being typed or just ended; else the one a moved caret rests after; else
        // the one before the caret on screen.
        var target: (word: String, trailing: String, screen: InputMode?, inLine: Bool, breaks: [Int])?
        var whole = true
        if let buffered = buffer.target(now: now, window: switchWindow) {
            target = (buffered.word, buffered.trailing, nil, !buffered.trailing.isEmpty, buffered.breaks)
            whole = wordIsWhole
        } else if let checked {
            target = (checked.keys, checked.trailing, checked.screen, inTerminal, [])
        } else if inTerminal {
            target = Self.wordEnding(line.beforeCaret, after: line.afterCaret).map { ($0.keys, $0.trailing, $0.screen, true, []) }
        } else if let text = screenText() {
            target = Self.wordEnding(text.before, after: text.after).map { ($0.keys, $0.trailing, $0.screen, false, []) }
        }
        // Only the keys typed on to the word before, never that word: it was finished.
        if let continued = lastContinued, let found = target, found.word.count > continued.count,
           found.word.lowercased().hasSuffix(continued.lowercased()) {
            target = (continued, found.trailing, found.screen, found.inLine, [])
            whole = false
        }
        lastContinued = nil
        endCheck()
        buffer.reset()
        // No word to fix: the switch is for the other language from here on.
        guard let target else {
            effects.toggleSource = true
            return effects
        }
        var rounds: [InputMode: [SwitchForm]] = [:]
        let choices = [InputMode.english, .korean].compactMap { mode -> Choice? in
            if let only = target.screen, only != mode { return nil }
            guard let flip = Self.switchPlan(word: target.word, trailing: target.trailing, screen: mode,
                                             breaks: target.breaks, decider: decider)
            else { return nil }
            guard let forms = switchRound(word: target.word, trailing: target.trailing, screen: mode, flip: flip)
            else { return Choice(screen: mode, plan: flip) }
            rounds[mode] = forms
            return Choice(screen: mode, plan: forms[0].plan(to: forms[1]))
        }
        let conversion = makeConversion(.manual, choices, knownScreen: target.screen != nil)
        pendingManual[conversion.id] = (target.word, target.trailing, target.inLine, target.breaks, whole, nil)
        pendingRounds[conversion.id] = rounds
        effects.conversion = conversion
        return effects
    }

    /// A form the switch turns a word into: the text over the word's letters (and what
    /// follows them), the mode it leaves the input source in, and, for English with Korean
    /// after it, how many keys stay English.
    struct SwitchForm: Equatable, Sendable {
        let text: String
        let mode: InputMode
        let headKeys: Int?

        func plan(to other: SwitchForm) -> ReplacementPlan {
            ReplacementPlan(deleteCount: text.count, expectedOnScreen: text, insert: other.text, target: other.mode)
        }
    }

    /// Where a press of the switch got to in a word's round of forms (0: back as typed).
    struct SwitchStep: Equatable, Sendable {
        let forms: [SwitchForm]
        let at: Int
        var form: SwitchForm { forms[at] }
    }

    /// For a word that may be English with a Korean particle (cpsrk, 첸가), the forms the
    /// switch goes round: as typed, then the likelier of cps가 and the whole word flipped,
    /// then the other. Nil for any other word: the switch flips it and back.
    private func switchRound(word: String, trailing: String, screen: InputMode, flip: ReplacementPlan) -> [SwitchForm]? {
        guard let decider, let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let particle = decider.particleSplit(String(piece)),
              let mixed = ManualConversion.mixedPlan(word: word, trailing: trailing, screen: screen, headKeys: particle.headKeys),
              // The flip already splits it (APIfmf is API를).
              flip.insert != mixed.insert, flip.deleteCount == mixed.deleteCount
        else { return nil }
        let asTyped = SwitchForm(text: flip.expectedOnScreen, mode: screen, headKeys: nil)
        let flipped = SwitchForm(text: flip.insert, mode: flip.target, headKeys: nil)
        let split = SwitchForm(text: mixed.insert, mode: .korean, headKeys: particle.headKeys)
        return particle.first ? [asTyped, split, flipped] : [asTyped, flipped, split]
    }

    /// How a Korean screen shows `piece`, the letters `word` ends with.
    static func koreanPiece(_ word: String, piece: Substring, breaks: [Int]) -> String {
        let start = word.count - piece.count
        return WordBuffer.koreanReading(String(piece), breaks: breaks.filter { $0 > start }.map { $0 - start })
    }

    /// The switch's plan, with the Korean reading as the screen has it after Backspace
    /// (가ㄱ is two characters to delete, 각 one).
    static func manualPlan(word: String, trailing: String, screen: InputMode, breaks: [Int]) -> ReplacementPlan? {
        guard let plan = ManualConversion.plan(word: word, trailing: trailing, screen: screen) else { return nil }
        guard screen == .korean, !breaks.isEmpty,
              let (piece, moved) = ManualConversion.convertiblePiece(of: word, trailing: trailing),
              let keys = KeyStroke.keys(typed: piece)
        else { return plan }
        // The piece ends the word, before any separators moved to the trailing text.
        let end = word.count - (moved.count - trailing.count), start = end - piece.count
        let shown = WordBuffer.koreanReading(String(piece), breaks: breaks.filter { $0 > start && $0 < end }.map { $0 - start })
        let extra = shown.count - TwoSetKorean.compose(keys).count
        guard extra != 0 else { return plan }
        return ReplacementPlan(deleteCount: plan.deleteCount + extra, expectedOnScreen: shown + moved,
                               insert: plan.insert, target: plan.target)
    }

    /// The switch's plan for a word with digits or marks in it: the letters on both sides
    /// flip and the digits and marks stay (ㅇㅁ3ㅗㅕㅜㅜㅛ is da3hunny, ㅡㅔ3 is mp3, not
    /// ㅇㅁ3hunny), back to a part that reads right as it is (했다.ㅗ디ㅣㅐ keeps 했다,
    /// llama.체ㅔ keeps llama).
    static func switchPlan(word: String, trailing: String, screen: InputMode, breaks: [Int],
                           decider: Decider?) -> ReplacementPlan? {
        let characters = Array(word)
        func isLetter(_ character: Character) -> Bool { character.isASCII && character.isLetter }
        func shown(_ start: Int, _ end: Int) -> String {
            let keys = String(characters[start..<end])
            return screen == .english
                ? keys : WordBuffer.koreanReading(keys, breaks: breaks.filter { $0 > start && $0 < end }.map { $0 - start })
        }
        // Digits and marks after the last letters stay where they are, after the word.
        var end = characters.count
        while end > 0, !isLetter(characters[end - 1]) { end -= 1 }
        var start = end
        while start > 0, isLetter(characters[start - 1]) { start -= 1 }
        guard start < end else { return nil }
        let after = String(characters[end...]) + trailing
        guard let last = manualPlan(word: String(characters[start..<end]), trailing: after, screen: screen,
                                    breaks: breaks.filter { $0 > start && $0 < end }.map { $0 - start })
        else { return nil }
        // Only when the last letters flip whole: cps가 typed on English keeps what is before it.
        guard start > 0, last.expectedOnScreen == shown(start, end) + after else { return last }
        var shownBefore = "", insertBefore = ""
        var cut = start
        while cut > 0 {
            var marks = cut
            while marks > 0, !isLetter(characters[marks - 1]) { marks -= 1 }
            var letters = marks
            while letters > 0, isLetter(characters[letters - 1]) { letters -= 1 }
            guard letters < marks else { break }
            let keys = String(characters[letters..<marks]), reading = shown(letters, marks)
            guard Self.flipsBesides(keys, reading: reading, screen: screen, decider: decider),
                  let strokes = KeyStroke.keys(typed: Substring(keys))
            else { break }
            let between = String(characters[marks..<cut])
            shownBefore = reading + between + shownBefore
            insertBefore = (screen == .english ? TwoSetKorean.compose(strokes) : keys) + between + insertBefore
            cut = letters
        }
        guard !insertBefore.isEmpty else { return last }
        return ReplacementPlan(deleteCount: shownBefore.count + last.deleteCount,
                               expectedOnScreen: shownBefore + last.expectedOnScreen,
                               insert: insertBefore + last.insert, target: last.target)
    }

    /// Whether letters before a digit or mark flip with the word after it: they show no
    /// word of their screen as typed (ㅇㅁ, 첸), and on English keys they read as Korean.
    static func flipsBesides(_ keys: String, reading: String, screen: InputMode, decider: Decider?) -> Bool {
        switch screen {
        case .korean:
            if reading.contains(where: ManualConversion.isLoneJamo) { return true }
            guard let decider else { return false }
            return decider.koreanCount(reading) < decider.thresholds.commonKorean
        case .english:
            guard let decider, let strokes = KeyStroke.keys(typed: Substring(keys)) else { return false }
            let korean = TwoSetKorean.compose(strokes)
            return !korean.contains(where: ManualConversion.isLoneJamo)
                && decider.englishWords.count(keys.lowercased()) < decider.thresholds.knownEnglish
                && decider.koreanCount(korean) >= decider.thresholds.commonKorean
        }
    }

    /// The app carried out `conversion` (`carried` is the choice made) or gave it up (nil).
    public mutating func finished(_ conversion: Conversion, carried: Choice?) -> Effects {
        var effects = Effects()
        switch conversion.kind {
        case .automatic:
            if carried == nil, lastAutomatic?.id == conversion.id {
                lastAutomatic = nil
                editing = nil
            }
        case .whileTyping:
            // Not carried out: what the screen shows is no longer known.
            if carried == nil { buffer.reset() }
        case .undo:
            guard let last = pendingUndo.removeValue(forKey: conversion.id), let carried else { return effects }
            line.replaceBeforeCaret(carried.plan.deleteCount, with: carried.plan.insert)
            if !last.joined, let (piece, _) = ManualConversion.convertiblePiece(of: last.word, trailing: last.trailing) {
                let keys = piece.lowercased()
                if keys.count >= 2 {
                    effects.fix = .init(keys: keys, from: .language(carried.screen), form: .language(last.screen),
                                        length: carried.plan.insert.count - last.trailing.count)
                }
                // A common word is learned on the second undo: one ⌘ pressed for something
                // else must not stop 것은 or 그동안 from ever converting again.
                undoneOnce[keys, default: 0] += 1
                if undoneOnce[keys]! >= 2 || !isCommon(keys, convertedTo: carried.screen) {
                    effects.learned.append(learn(keys, meant: last.screen))
                }
            }
            previousWasKorean = last.screen == .korean
            effects.correction = .wrong(last.screen)
        case .manual:
            let rounds = pendingRounds.removeValue(forKey: conversion.id)
            guard let target = pendingManual.removeValue(forKey: conversion.id), let carried else { return effects }
            let step = target.step ?? rounds?[carried.screen].map { SwitchStep(forms: $0, at: 1) }
            // The word being typed, flipped whole: the keys after it go on with it (SSH, then
            // eh, is SSH도; ㅔ flipped to p, then ro, is pro).
            let continues = !target.inLine && Self.flipsWhole(word: target.word, plan: carried.plan, screen: carried.screen)
            if continues {
                buffer.restart(with: target.word)
                setByPerson = target.word
            } else if target.inLine {
                line.replaceBeforeCaret(carried.plan.deleteCount, with: carried.plan.insert)
            } else {
                line.type(carried.plan.insert)
            }
            // Typed into the line now, unless it went on as the word being typed.
            lastSwitch = (carried.plan, carried.screen, target.word, target.trailing, target.inLine || !continues,
                          target.breaks, target.whole, typedCount, step)
            previousWasKorean = carried.plan.target == .korean
            if let step { return learnRound(step, word: target.word, trailing: target.trailing, whole: target.whole,
                                            screen: carried.screen, length: carried.plan.insert.count - target.trailing.count,
                                            effects: effects) }
            guard let lesson = ManualConversion.lesson(word: target.word, trailing: target.trailing, plan: carried.plan)
            else { return effects }
            if target.whole, lesson.keys.count >= 2 {
                effects.fix = .init(keys: lesson.keys, from: .language(carried.screen), form: .language(lesson.meant),
                                    length: carried.plan.insert.count - target.trailing.count)
            }
            // The same word switched straight back: the first switch was a mistake, so
            // whatever it taught goes, and the word is as it was.
            if let last = lastManual, last.keys == lesson.keys, typedCount == last.typedCount {
                lastManual = nil
                if let before = last.before { learned[lesson.keys] = before } else { learned[lesson.keys] = nil }
                if last.taught { effects.forgotten.append(lesson.keys) }
                if let before = last.before, last.taught { effects.learned.append((lesson.keys, before)) }
                if last.countedMiss { effects.correction = .withdrawn(last.screen) }
                // Nor does it count toward learning the word.
                if !last.taught, let count = switchedOnce[lesson.keys] {
                    switchedOnce[lesson.keys] = count > 1 ? count - 1 : nil
                }
                return effects
            }
            // Fixed by hand once, done automatically from now on, if the fix makes a word.
            // Nor does a key or part of a word (ㅔ for the p of pro). A fix that makes no word
            // the lists know (db, 한번 to gksqjs, aside to ㅁ냥ㄷ) and a word common the other way
            // (ro is 개) are learned the second time: one may be a slip, two are meant.
            // A word switched while typed and switched back: the person said what it is, as
            // with an undo, whatever it makes.
            let takesBackSwitchWhileTyping = switchedThisWord && !target.inLine
            let makesWord = takesBackSwitchWhileTyping
                || makesAWord(lesson.keys, meant: lesson.meant, insert: carried.plan.insert)
            var taught = target.whole && lesson.keys.count >= 2
            if taught, !makesWord || isCommon(lesson.keys, convertedTo: carried.screen) {
                switchedOnce[lesson.keys, default: 0] += 1
                taught = switchedOnce[lesson.keys]! >= 2
            }
            // A whole word left as typed and switched by hand was a miss here; taking back a
            // switch while typing is the first keys' call, not the word's.
            let missed = target.whole && !takesBackSwitchWhileTyping
            if missed { effects.correction = .missed(carried.screen) }
            lastManual = (lesson.keys, learned[lesson.keys], learnedMixed[lesson.keys], typedCount, taught, false,
                          carried.screen, missed)
            if taught { effects.learned.append(learn(lesson.keys, meant: lesson.meant)) }
        }
        return effects
    }

    /// The last switch by hand, for taking it straight back: the word's keys, what was
    /// learned for it before, the key count then, and whether it taught anything.
    private var lastManual: (keys: String, before: InputMode?, beforeMixed: Int?, typedCount: Int, taught: Bool,
                             taughtMixed: Bool, screen: InputMode, countedMiss: Bool)?

    /// What a press in a word's round teaches: the form it got to, learned for the word's
    /// keys (cps가 for cpsrk), in place of what the press before taught; back as typed, the
    /// word is as it was before the round.
    private mutating func learnRound(_ step: SwitchStep, word: String, trailing: String, whole: Bool,
                                     screen: InputMode, length: Int, effects: Effects) -> Effects {
        var effects = effects
        guard let (piece, _) = ManualConversion.convertiblePiece(of: word, trailing: trailing) else { return effects }
        let keys = piece.lowercased()
        let now = (meant: learned[keys], mixed: learnedMixed[keys])
        var before = now
        var countedMiss = false
        var firstScreen = screen
        if let last = lastManual, last.keys == keys, typedCount == last.typedCount {
            before = (last.before, last.beforeMixed)
            countedMiss = last.countedMiss
            firstScreen = last.screen
        }
        // What the word is learned as after this press: as before the round, or the form got to.
        var after = before
        let taught = step.at != 0 && whole && keys.count >= 2
        if whole, keys.count >= 2 {
            effects.fix = .init(keys: keys, from: .language(screen),
                                form: step.form.headKeys.map { .mixed(headKeys: $0) } ?? .language(step.form.mode),
                                length: length)
        }
        if taught {
            after = step.form.headKeys.map { (nil, $0) } ?? (step.form.mode, nil)
        }
        learned[keys] = after.meant
        learnedMixed[keys] = after.mixed
        // Only what changed, as one lesson: the app keeps one entry per word.
        if after.meant != now.meant || after.mixed != now.mixed {
            if let head = after.mixed { effects.learnedMixed.append((keys, head)) }
            else if let meant = after.meant { effects.learned.append((keys, meant)) }
            else { effects.forgotten.append(keys) }
        }
        guard step.at != 0 else {
            lastManual = nil
            if countedMiss { effects.correction = .withdrawn(firstScreen) }
            return effects
        }
        // A whole word left as typed and switched by hand was a miss here, once a round.
        if whole, !countedMiss {
            countedMiss = true
            effects.correction = .missed(screen)
        }
        lastManual = (keys, before.meant, before.mixed, typedCount, taught, step.form.headKeys != nil, firstScreen, countedMiss)
        return effects
    }

    /// Learned words that would not be learned now (from before the rule, or a ⌘-click
    /// taken for the switch): 것은 kept English, aside turned to ㅁ냥ㄷ.
    public func learnedNotWorthKeeping() -> [String] {
        learned.compactMap { keys, meant in
            // A key on its own (ㅠ kept as b): part of a word switched on the way.
            if keys.count < 2 { return keys }
            // A word taught English with a particle after it, kept whole (첸가 or cpsrk from
            // before the switch offered cps가): the taught word and the particle decide it.
            if JosaSplitter.candidates(typed: keys).contains(where: { $0.head.count >= 2 && learned[$0.head] == .english }) {
                return keys
            }
            // Words that make no listed word, or two keys common the other way (db as 유), are
            // learned only on a second fix now: kept, they were meant. Dropping them here undid
            // what the person taught at every launch (db, sns, dns, do; 2026-11-18, 11-26).
            return nil
        }
    }

    /// Whether a lesson holds only where it was taught (the app keeps it per kind of field):
    /// a word of two keys or fewer that is common the other way. db is meant in a terminal,
    /// but its 유 is "you" in a chat (롱 에즈 유), so learned everywhere it would turn that to db.
    public func learnsOnlyHere(_ keys: String, meant: InputMode) -> Bool {
        keys.count <= 2 && isCommon(keys, convertedTo: meant == .english ? .korean : .english)
    }

    /// Broken Korean that no one writes (츠ㅛㅏ for cmyk): the switch pressed once too often,
    /// never learned. Jamo of a chat (ㅇㅋ, ㅠㅠ) are written so.
    public static func saysNothing(_ keys: some StringProtocol, as meant: InputMode) -> Bool {
        guard meant == .korean, let strokes = KeyStroke.keys(typed: keys) else { return false }
        let reading = TwoSetKorean.compose(strokes)
        return reading.contains(where: ManualConversion.isLoneJamo) && !Decider.isKoreanChat(String(keys))
            && !reading.allSatisfy { ManualConversion.isLoneJamo($0) && !Decider.isVowelJamo($0) }
    }

    /// Whether a fix by hand turned the word into something worth learning: Korean with no
    /// lone jamo, or English that is a listed word or came from broken Korean.
    private func makesAWord(_ keys: String, meant: InputMode, insert: String) -> Bool {
        guard let decider, let strokes = KeyStroke.keys(typed: keys) else { return true }
        let korean = TwoSetKorean.compose(strokes)
        switch meant {
        case .korean:
            return !insert.contains(where: ManualConversion.isLoneJamo)
        case .english:
            return decider.englishWords.count(keys) >= decider.thresholds.knownEnglish
                || korean.contains(where: ManualConversion.isLoneJamo)
        }
    }

    /// Undos per word, for common words learned on the second. The app keeps them across
    /// launches: counted only since launch, a word fixed once a day was never learned (db).
    public var undoneOnce: [String: Int] = [:]
    /// Switches by hand per word, for words common the other way (db is 유); kept as above.
    public var switchedOnce: [String: Int] = [:]
    /// The last switch by hand, for the switch again to take back: what it did, the mode the
    /// word was in, the word, and the key count when it was done.
    private var lastSwitch: (plan: ReplacementPlan, screen: InputMode, word: String, trailing: String, inLine: Bool,
                             breaks: [Int], whole: Bool, typedCount: Int, round: SwitchStep?)?
    /// The word typed from its start: not keys that went on from a switch of input source.
    private var wordIsWhole = true
    /// The word being typed started straight after letters on screen.
    private var startedOnLetters = false
    /// The last word ended was left as typed for sure (a common word of its screen, its
    /// other reading no word), at this key count: the switch straight after it, with nothing
    /// typed, is for the next word's language, not for it (이것을 then ⌘ for px).
    private var endedSure: Int?
    /// The word being typed was taken back by ⌫ to nothing, and only ⌫ came after: a
    /// switch now is for the word about to be typed again, not for one before it on screen
    /// (예로들어 then id typed and erased: ⌘ is the language of the id, not 예로들어 → dPfhemfdj).
    private var erasedWord = false
    /// The input source was switched in the middle of a word: the next keys go on with it.
    private var goesOnFromSwitch = false
    /// The word being typed as the person's switch left it.
    private var setByPerson: String?
    /// The keys of the last word, typed on to letters on screen: the switch after it takes
    /// them, not the earlier word they are glued to (ego of 사용했다는ㄷ해).
    private var lastContinued: String?
    /// The last word, left as typed on an English screen for being short or unclear, and the
    /// key count when it ended: the next word may show it was Korean.
    private var leftAlone: (word: String, trailing: String, typedCount: Int)?

    /// Whether `plan` turned all of `word` (shown in `screen` mode) into the other language,
    /// so the word now reads as its keys in the plan's target mode.
    static func flipsWhole(word: String, plan: ReplacementPlan, screen: InputMode) -> Bool {
        guard plan.target != screen, let (piece, moved) = ManualConversion.convertiblePiece(of: word, trailing: ""),
              moved.isEmpty, let keys = KeyStroke.keys(typed: piece)
        else { return false }
        return plan.insert == (plan.target == .english ? String(piece) : TwoSetKorean.compose(keys))
    }

    /// Whether what the app had made of `keys` is a common word in that language.
    private func isCommon(_ keys: String, convertedTo mode: InputMode) -> Bool {
        guard let decider else { return false }
        if mode == .korean, let strokes = KeyStroke.keys(typed: keys) {
            return decider.koreanWords.count(TwoSetKorean.compose(strokes)) >= decider.thresholds.commonKorean * 10
        }
        return decider.englishWords.count(keys) >= decider.thresholds.commonEnglish
    }

    /// A word the person finished as they had made it: meant, with nothing left to see.
    private func settledFix(_ keys: String, as screen: InputMode, length: Int) -> FixTracker.Press {
        .init(keys: keys, from: .language(screen == .korean ? .english : .korean), form: .language(screen), length: length, settled: true)
    }

    private mutating func learn(_ keys: String, meant: InputMode) -> (keys: String, meant: InputMode) {
        learned[keys] = meant
        return (keys, meant)
    }

    private mutating func makeConversion(_ kind: Kind, _ choices: [Choice], knownScreen: Bool,
                                         composeKeys: String = "") -> Conversion {
        nextID += 1
        return Conversion(id: nextID, kind: kind, choices: choices, knownScreen: knownScreen, composeKeys: composeKeys)
    }

    /// Prefixes in a row sure to be the other language.
    private var surelyRun = 0
    /// Switch a word from its first keys when the odds say so (`Decider.earlyOtherLanguage`).
    public var earlySwitch = true
    /// How much likelier English is where the person types now (an address bar, a terminal,
    /// their own corrections there), as log odds; the app sets it per field.
    public var englishBias = 0.0
    /// The word was switched by the odds alone, which the whole word may overrule.
    private var switchedEarly = false
    /// The person switched a word back after the session switched it while typed.
    private var keptByPerson = false
    /// The word being typed was switched while typed, by the session.
    private var switchedThisWord = false
    /// The mode it was started in.
    private var switchedFrom: InputMode?

    /// The word being typed, switched now if it is sure to be the other language: replaced
    /// by its other reading and the input source switched, so its rest is typed right.
    /// Once per word; a word typed over a switch or fixed with Backspace is left to the
    /// person.
    private mutating func switchedWhileTyping(screen: InputMode?, inTerminal: Bool) -> Conversion? {
        // Letters only, or an address typed in Korean mode once its ending is there
        // (tistory.co, x.co: a new tab or an address bar has no space to judge it at; the
        // user, 2026-12-09). Other links and paths are judged whole at their end.
        let link = screen == .korean && Self.isTypedAddress(buffer.current)
        guard switchWhileTyping, automatic, !switchedThisWord, wordIsWhole, editing == nil, checked == nil,
              buffer.breaks.isEmpty, link || buffer.current.allSatisfy({ $0.isASCII && $0.isLetter }),
              let screen, var decider
        else { surelyRun = 0; return nil }
        decider.learned = learned
        decider.learnedMixed = learnedMixed
        let word = buffer.current
        // Its name must be English as a word of its own would be at a space, or likelier
        // English by its keys (tistory), or a lone jamo read as Korean (x as ㅌ); 먹어요.채소
        // typed without a space is no address.
        if link {
            let name = String(word.prefix { $0 != "." })
            let english = decider.verdict(word: name, trailing: " ", screen: .korean,
                                          previousWasKorean: previousWasKorean).plan != nil
            let reading = Self.reading(name, .korean)
            guard english || decider.earlyOdds(word: name, screen: .korean) > 0
                    || (reading.count == 1 && reading.allSatisfy(ManualConversion.isLoneJamo))
            else { return nil }
            // Whole: the manual plan splits at dots and would turn only 채 into co.
            let shown = Self.reading(word, .korean)
            let plan = ReplacementPlan(deleteCount: shown.count, expectedOnScreen: shown, insert: word, target: .english)
            surelyRun = 0
            switchedEarly = false
            switchedThisWord = true
            switchedFrom = screen
            buffer.restart(with: word, composingLast: 0)
            return makeConversion(.whileTyping, [Choice(screen: screen, plan: plan)], knownScreen: true, composeKeys: "")
        }
        // A key missed in a Korean word after a Korean word (해ㅜ typed gon for 해주…): left
        // for the space, which judges the whole word.
        if screen == .korean, previousWasKorean == true, decider.missedKeyOfKorean(word) {
            surelyRun = 0
            return nil
        }
        let sure = decider.surelyOtherLanguage(word: word, screen: screen, previousWasKorean: previousWasKorean,
                                               inTerminal: inTerminal)
        surelyRun = sure ? surelyRun + 1 : 0
        // From the first keys, by the odds of the two languages; the space then has the
        // last word and takes it back if the whole word says so.
        let early = earlySwitch && decider.earlyOtherLanguage(word: word, screen: screen,
                                                              bias: screen == .korean ? englishBias : -englishBias)
        let byRule = surelyRun >= decider.thresholds.switchRun
        guard early || byRule,
              var plan = Self.manualPlan(word: word, trailing: "", screen: screen, breaks: []),
              Self.flipsWhole(word: word, plan: plan, screen: screen)
        else { return nil }
        surelyRun = 0
        switchedEarly = !byRule
        switchedThisWord = true
        switchedFrom = screen
        var composeKeys = ""
        if plan.target == .korean {
            // The last syllable is pressed as keys once the source is Korean; the rest is text.
            let tail = WordBuffer.lastSyllableLength(of: Substring(word))
            composeKeys = String(word.suffix(tail))
            let head = KeyStroke.keys(typed: word.dropLast(tail)).map(TwoSetKorean.compose) ?? ""
            plan = ReplacementPlan(deleteCount: plan.deleteCount, expectedOnScreen: plan.expectedOnScreen,
                                   insert: head, target: .korean)
        }
        // The word just before, left as English for being short (dj, rhe), goes with it
        // when it is a Korean word too, as at the space: dj dkssu is 어 안녀.
        if plan.target == .korean, let left = leftAlone, left.trailing == " ",
           left.typedCount + word.count == typedCount, decider.koreanInContext(left.word) {
            leftAlone = nil
            let leftKorean = Self.reading(left.word, .korean)
            line.replaceBeforeCaret(left.word.count + 1, with: leftKorean + " ")
            plan = ReplacementPlan(deleteCount: left.word.count + 1 + plan.deleteCount,
                                   expectedOnScreen: left.word + " " + plan.expectedOnScreen,
                                   insert: leftKorean + " " + plan.insert, target: .korean)
            previousWasKorean = true
        }
        buffer.restart(with: word, composingLast: composeKeys.count)
        return makeConversion(.whileTyping, [Choice(screen: screen, plan: plan)], knownScreen: true,
                              composeKeys: composeKeys)
    }

    /// Endings of web addresses, as typed keys.
    static let addressEndings: Set<String> = [
        "com", "net", "org", "io", "co", "kr", "so", "ai", "dev", "app", "me", "tv", "gg", "xyz", "info",
        "biz", "edu", "gov", "us", "uk", "jp", "cn", "de", "fr", "ca", "au", "in", "ly", "to", "sh", "im",
        "page", "site", "shop", "store", "blog", "cloud", "tech"
    ]

    /// Keys that spell a web address: lower-case names and dots, ending in a known ending
    /// (tistory.com, docs.google.co, x.co).
    public static func isTypedAddress(_ keys: String) -> Bool {
        let parts = keys.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let ending = parts.last, addressEndings.contains(String(ending)) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.first != "-" && part.last != "-"
                && part.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }
        } && parts.first!.contains(where: \.isLetter)
    }

    // MARK: Labels

    /// What the word being typed becomes at the next space, if anything; called after each
    /// key. Nil means no label.
    ///
    /// A word cut short often reads oddly (있다 on its way is 있ㄷ), so the label waits for
    /// three prefixes in a row, from three keys, that would all be converted, or for five
    /// keys whose other reading is a listed word (치명ㄷ is claude). Words typed in the right
    /// mode then show one 0.06% of the time; 7 in 10 typed in the wrong mode show it before
    /// their last key (`langpack eval`, PREVIEW_RUN=3 PREVIEW_KNOWN=1, 2026-10-27).
    public mutating func preview(screen: InputMode?, inTerminal: Bool) -> Label? {
        let current = buffer.current
        let grew = current.count == previewWord.count + 1 && current.hasPrefix(previewWord)
        previewWord = current
        if !grew { previewRun = 0; mistypedRun = 0 }
        if previewAlways {
            guard previewEnabled, checked == nil, let screen else { return nil }
            return liveReading(current, screen: screen, inTerminal: inTerminal)
        }
        // From the first key: keys that cannot be this language (ㅔ for p, dk for 아).
        if previewEnabled, editing == nil, checked == nil, let screen, let decider,
           decider.cannotBeThisLanguage(word: current, screen: screen) {
            return liveReading(current, screen: screen, inTerminal: inTerminal)
        }
        guard previewEnabled, automatic, editing == nil, checked == nil, current.count >= 3, var decider,
              let screen,
              let (piece, trailing) = ManualConversion.convertiblePiece(of: current, trailing: " "),
              KeyStroke.keys(typed: piece) != nil
        else { previewRun = 0; mistypedRun = 0; return nil }
        decider.learned = learned
        decider.learnedMixed = learnedMixed
        let verdict = decider.verdict(word: current, trailing: " ", screen: screen,
                                      previousWasKorean: previousWasKorean, inTerminal: inTerminal)
        let onScreen = screen == .english ? String(piece) : Self.koreanPiece(current, piece: piece, breaks: buffer.breaks)
        // A terminal draws the syllable being composed apart from its text: two columns.
        let prefix = Self.reading(String(current.dropLast(piece.count)), screen)
        let anchor: Label.Anchor = inTerminal
            ? .terminal(before: line.beforeCaret + prefix + (screen == .english ? onScreen : String(onScreen.dropLast())),
                        after: line.afterCaret, pendingColumns: screen == .english ? 0 : 2)
            : .caret
        // Fixed with Backspace into what composing alone would not show: the space leaves it.
        let edited = screen == .korean && buffer.koreanReading != Self.reading(current, .korean)
        previewRun = verdict.plan == nil || edited ? 0 : previewRun + 1
        mistypedRun = decider.looksMistyped(word: current, screen: screen) ? mistypedRun + 1 : 0
        if let plan = verdict.plan, previewRun >= 3 || (verdict.reason == .knownWord && current.count >= 5) {
            // What the space will make of it: the part the plan keeps, then what it types.
            let result = String(onScreen.dropLast(plan.deleteCount - trailing.count)) + plan.insert.dropLast(trailing.count)
            return Label(text: result, target: plan.target, hint: "", anchor: anchor)
        }
        // Not sure enough to convert, but it reads like the other language: show what the
        // keys say there; the switch takes it (two prefixes in a row, from three keys, or
        // keys no word of this language starts with, from the first: words typed right show
        // it 0.00% of the time; 96% of Korean typed in English mode and 74% the other way
        // show it before their last key, `langpack eval`, 2026-10-27).
        if mistypedRun >= 2, let plan = ManualConversion.plan(word: current, trailing: "", screen: screen) {
            let other = String(onScreen.dropLast(plan.deleteCount)) + plan.insert
            return Label(text: other, target: plan.target, hint: "⌘", anchor: anchor)
        }
        return nil
    }

    /// The word being typed read the other way, from its first key: what the switch would
    /// make of it (a particle stays Korean). Nil for a word with nothing to read.
    private func liveReading(_ current: String, screen: InputMode, inTerminal: Bool) -> Label? {
        guard !current.isEmpty, let (piece, _) = ManualConversion.convertiblePiece(of: current, trailing: ""),
              KeyStroke.keys(typed: piece) != nil,
              let plan = ManualConversion.plan(word: current, trailing: "", screen: screen)
        else { return nil }
        let onScreen = screen == .english ? String(piece) : Self.koreanPiece(current, piece: piece, breaks: buffer.breaks)
        let other = String(onScreen.dropLast(plan.deleteCount)) + plan.insert
        let prefix = Self.reading(String(current.dropLast(piece.count)), screen)
        let anchor: Label.Anchor = inTerminal
            ? .terminal(before: line.beforeCaret + prefix + (screen == .english ? onScreen : String(onScreen.dropLast())),
                        after: line.afterCaret, pendingColumns: screen == .english ? 0 : 2)
            : .caret
        return Label(text: other, target: plan.target, hint: "⌘", anchor: anchor)
    }

    /// Where a label for the word being typed goes: in a terminal, after the line's text and
    /// the word's composed part (the syllable being composed is drawn apart: two columns).
    public func wordAnchor(screen: InputMode, inTerminal: Bool) -> Label.Anchor {
        guard inTerminal else { return .caret }
        let shown = Self.reading(buffer.current, screen)
        let composing = screen == .korean && buffer.composing
        return .terminal(before: line.beforeCaret + (composing ? String(shown.dropLast()) : shown),
                         after: line.afterCaret, pendingColumns: composing ? 2 : 0)
    }

    /// Keys sent for the person to finish the word they were typing (Tab on a completion):
    /// part of the word, with nothing decided on them.
    public mutating func typedForPerson(_ letters: String, screen: InputMode) {
        for letter in letters { buffer.type(letter, korean: screen == .korean) }
    }

    /// The caret has rested after moving: the word just before it, read in the other
    /// language, whatever the word. Whether that is what was meant is the person's call,
    /// made with the switch.
    /// - Parameter screenText: what the app reports around the caret; nil in a terminal,
    ///   where the line followed from the keys is used.
    public mutating func check(screenText: (before: String, after: String)?, inTerminal: Bool) -> Label? {
        guard checkEnabled else { return nil }
        let before = screenText?.before ?? (inTerminal ? line.beforeCaret : "")
        let after = screenText?.after ?? (inTerminal ? line.afterCaret : "")
        // What the switch would make of it: a particle stays Korean (Docsfh → Docs로).
        guard let word = Self.wordEnding(before, after: after),
              let plan = ManualConversion.plan(word: word.keys, trailing: "", screen: word.screen)
        else { return nil }
        let shown = Self.reading(word.keys, word.screen)
        let other = String(shown.dropLast(plan.deleteCount)) + plan.insert
        checked = word
        return Label(text: other, target: plan.target, hint: "⌘",
                     anchor: inTerminal ? .terminal(before: before, after: after, pendingColumns: 0) : .caret)
    }

    // MARK: Reading

    /// What `keys` show on screen in `mode`: in Korean mode each run of letters composes,
    /// anything else shows as it is.
    public static func reading(_ keys: String, _ mode: InputMode) -> String {
        guard mode == .korean else { return keys }
        var result = "", run = ""
        func flush() {
            if !run.isEmpty, let strokes = KeyStroke.keys(typed: run) { result += TwoSetKorean.compose(strokes) }
            run = ""
        }
        for character in keys {
            if character.isASCII, character.isLetter {
                run.append(character)
            } else {
                flush()
                result.append(character)
            }
        }
        flush()
        return result
    }

    /// The word typed with `keys` in `mode`, read in the other language.
    public static func otherReading(_ keys: String, typedIn mode: InputMode) -> String? {
        if mode == .korean { return keys }
        return KeyStroke.keys(typed: keys).map(TwoSetKorean.compose)
    }

    /// The word that `before` ends with, possibly followed by one space: Hangul as the keys
    /// that typed it, or English letters as they are. Nil inside a word or after anything
    /// else.
    public static func wordEnding(_ before: String, after: String) -> (keys: String, screen: InputMode, trailing: String)? {
        func isHangul(_ c: Character) -> Bool {
            c.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x3163).contains($0.value) }
        }
        func isLetter(_ c: Character) -> Bool { c.isASCII && c.isLetter }
        var text = Substring(before)
        var trailing = ""
        if text.last == " " { trailing = " "; text.removeLast() }
        guard let last = text.last else { return nil }
        // The caret in the middle of a word: what to convert is unclear.
        if trailing.isEmpty, let next = after.first, isHangul(next) || isLetter(next) { return nil }
        if isHangul(last) {
            var run = String(text.reversed().prefix(while: isHangul).reversed())
            // Straight after English, a particle at its start goes with the English: in cps가첸
            // the word is 첸.
            if text.dropLast(run.count).last.map(isLetter) == true,
               let particle = JosaSplitter.particles.filter({ run.hasPrefix($0) && run.count > $0.count })
                   .max(by: { $0.count < $1.count }) {
                run.removeFirst(particle.count)
            }
            guard let keys = TwoSetKorean.decompose(run)?.typedText else { return nil }
            return (keys, .korean, trailing)
        }
        if isLetter(last) {
            return (String(text.reversed().prefix(while: isLetter).reversed()), .english, trailing)
        }
        return nil
    }
}

extension TypingSession.Key {
    /// The character of a key that ends the word before it: a boundary or an opener.
    public var endsWord: Character? {
        switch self {
        case .boundary(let character), .opener(let character): character
        default: nil
        }
    }
}
