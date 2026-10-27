import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine
import os

/// Wires the tap, the decision engine, the converter and the input sources together, and
/// holds what the menu shows.
///
/// Automatic conversion is the product: at each word boundary the Decider judges the word
/// and wrong-language words are replaced. The switch (right ⌘) is for what it misses: it
/// flips the word just typed and learns it, or, right after an automatic conversion, undoes
/// it and learns that too (spec 1.2, 7).
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var accessibility = false
    @Published private(set) var inputMonitoring = false
    @Published private(set) var tapRunning = false
    @Published private(set) var needsRelaunch = false
    @Published private(set) var isPaused = false
    @Published private(set) var sourceName = "-"
    @Published private(set) var lastRecord: ConversionRecord?
    @Published private(set) var packLoaded = false
    @Published private(set) var learnedCount = 0
    /// The frontmost app is a remote desktop or a virtual machine: nothing is converted.
    @Published private(set) var inExcludedApp = false
    @Published var automatic = UserDefaults.standard.object(forKey: "automatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "automatic") }
    }
    /// The label by the caret showing what the word being typed will become.
    @Published var showsPreview = UserDefaults.standard.object(forKey: "showsPreview") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsPreview, forKey: "showsPreview")
            if !showsPreview { preview.hide() }
        }
    }
    /// Taking the caret back to a word shows it read in the other language.
    @Published var showsCheck = UserDefaults.standard.object(forKey: "showsCheck") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsCheck, forKey: "showsCheck") }
    }
    @Published var previewVertical = PreviewPlacement.current.vertical {
        didSet { PreviewPlacement.current.vertical = previewVertical }
    }
    @Published var previewHorizontal = PreviewPlacement.current.horizontal {
        didSet { PreviewPlacement.current.horizontal = previewHorizontal }
    }
    @Published var checkScreen = true {
        didSet { converter.checkScreen = checkScreen }
    }
    @Published var switchMethod = SwitchMethod(rawValue: UserDefaults.standard.string(forKey: "switchMethod") ?? "")
        ?? .focusedApp {
        didSet {
            converter.switchMethod = switchMethod
            UserDefaults.standard.set(switchMethod.rawValue, forKey: "switchMethod")
        }
    }

    private let inputSources = InputSources()
    private let monitor = KeyMonitor()
    private lazy var converter = Converter(inputSources: inputSources)
    private var permissionTimer: Timer?
    private lazy var preview = PreviewPanel()
    /// The word the preview last saw, and how many of its prefixes in a row would convert.
    private var previewWord = ""
    private var previewRun = 0
    private var decider: Decider?
    private var learned = LearnedWords.load()
    /// The language of the last word, for the particle rule; nil after a change of app.
    private var previousWasKorean: Bool?
    /// The last automatic conversion, undone by the switch while nothing else was typed.
    private var lastAutomatic: (word: String, trailing: String, screen: InputMode, plan: ReplacementPlan,
                                typedCount: Int, at: TimeInterval)?
    /// Set by Backspace straight after an automatic conversion: the person is going back
    /// over what the app did, so the next word is left as typed, and if it is the same
    /// keys again, that is learned (spec 10.1 item 4). Keys of the converted word, its mode.
    private var editingAfterAutomatic: (keys: String, screen: InputMode)?
    private var backspacesSinceAutomatic = 0
    /// The converter's own input source switches must not reset the buffer.
    private var ignoreSourceChangesUntil: TimeInterval = 0
    /// The switch right after an automatic conversion undoes it within this long.
    private let undoWindow: TimeInterval = 3
    /// A word ended by a space stays the switch's while nothing else is typed: any other
    /// key starts a new word or resets the buffer. The limit only guards a forgotten one.
    private let switchWindow: TimeInterval = 600
    /// The line being typed and the caret on it, for terminals, which report neither
    /// (TerminalLine). Never stored or logged.
    private var line = TerminalLine()
    /// The word by a caret the person moved back, while its other reading is shown: the
    /// switch converts it. Keys, the mode it shows in, what follows it before the caret.
    private var checked: (keys: String, screen: InputMode, trailing: String)?
    private var checkGeneration = 0
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "app")

    private init() {}

    func start() {
        converter.switchMethod = switchMethod
        monitor.screenMode = { [inputSources] in inputSources.currentMode }
        monitor.onConvert = { [weak self] triggeredAt in self?.switchPressed(at: triggeredAt) }
        monitor.onWordEnded = { [weak self] word, trailing in self?.wordEnded(word, trailing) ?? false }
        monitor.onContextLost = { [weak self] in
            self?.previousWasKorean = nil
            self?.editingAfterAutomatic = nil
            self?.line.reset()
        }
        monitor.onBackspace = { [weak self] wordBefore in self?.backspacePressed(wordBefore) }
        monitor.onCaretMoved = { [weak self] keyCode, shift, wordBefore in
            DispatchQueue.main.async { self?.caretMoved(keyCode, shift: shift, wordBefore: wordBefore) }
        }
        // After the key has gone on to the app.
        monitor.onWordChanged = { [weak self] current in
            DispatchQueue.main.async { self?.wordChanged(current) }
        }
        monitor.onReset = { [weak self] in self?.resetAll() }
        monitor.onTogglePause = { [weak self] in self?.togglePause() }
        inputSources.onChange = { [weak self] in self?.refreshSource() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.monitor.resetBuffer()
                self?.previousWasKorean = nil
                self?.refreshExcluded()
            }
        }
        learnedCount = learned.entries.count
        refreshExcluded()
        loadLanguagePack()
        refreshSource()
        refreshPermissions()
        if !accessibility || !inputMonitoring { Permissions.request() }
        startTapWhenAllowed()
    }

    func stop() {
        inputSources.restoreStartup()
    }

    func togglePause() {
        isPaused.toggle()
        monitor.isPaused = isPaused
        monitor.resetBuffer()
    }

    /// ⌃⌥⌘R: empty the buffer, resume, put the input source back as it was at launch.
    func resetAll() {
        monitor.resetBuffer()
        isPaused = false
        monitor.isPaused = false
        inputSources.restoreStartup()
        log.info("reset")
    }

    private func loadLanguagePack() {
        Task.detached(priority: .userInitiated) {
            do {
                let started = ProcessInfo.processInfo.systemUptime
                let decider = try LanguagePack.load()
                let seconds = ProcessInfo.processInfo.systemUptime - started
                await MainActor.run {
                    AppModel.shared.decider = decider
                    AppModel.shared.packLoaded = true
                    AppModel.shared.log.notice("language pack loaded in \(seconds, format: .fixed(precision: 2)) s")
                }
            } catch {
                await MainActor.run { AppModel.shared.log.error("language pack missing: \(error)") }
            }
        }
    }

    // MARK: Automatic conversion

    /// Called from the tap as a space or punctuation goes through. True means a replacement
    /// starts and the keys that follow are held until it is done.
    private func wordEnded(_ word: String, _ trailing: String) -> Bool {
        guard automatic, !isPaused, var decider, let screen = inputSources.currentMode else {
            previousWasKorean = inputSources.currentMode.map { $0 == .korean }
            return false
        }
        let inTerminal = ScreenText.frontmostIsTerminal
        if let editing = editingAfterAutomatic {
            // Going back over a conversion: leave this word as typed. Typing the original
            // keys again says the conversion was wrong.
            editingAfterAutomatic = nil
            noteLine(word, trailing, screen, plan: nil)
            previousWasKorean = screen == .korean
            let keys = ManualConversion.convertiblePiece(of: word, trailing: trailing).map { $0.piece.lowercased() }
            let retyped = keys == editing.keys && screen == editing.screen
            if retyped { remember(editing.keys, meant: editing.screen) }
            DecisionLog.append(app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?",
                               screen: screen == .korean ? "한" : "영", keys: word.count, previous: "-",
                               reason: retyped ? "고쳐 다시 침 (학습)" : "고치는 중", margin: 0, converted: false)
            return false
        }
        decider.learned = learned.entries
        let verdict = decider.verdict(word: word, trailing: trailing, screen: screen,
                                      previousWasKorean: previousWasKorean, inTerminal: inTerminal)
        noteLine(word, trailing, screen, plan: verdict.plan)
        DecisionLog.append(app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?",
                           screen: screen == .korean ? "한" : "영", keys: word.count,
                           previous: previousWasKorean.map { $0 ? "한" : "영" } ?? "?",
                           reason: verdict.reason.rawValue, margin: verdict.margin, converted: verdict.plan != nil)
        previousWasKorean = (verdict.plan?.target ?? screen) == .korean
        guard let plan = verdict.plan else { return false }

        let typedCount = monitor.typedCount
        let started = ProcessInfo.processInfo.systemUptime
        // Recorded now, not when the check after it is done: a Backspace may come first.
        lastAutomatic = (word, trailing, screen, plan, typedCount, started)
        backspacesSinceAutomatic = 0
        ignoreSourceChangesUntil = started + 0.6
        // After the boundary has reached the app: the plan deletes it and types it again.
        DispatchQueue.main.async { [self] in
            converter.convert(kind: .automatic, plans: [(screen, plan)], triggeredAt: started,
                              replaced: { [weak self] in
                                  self?.monitor.resetBuffer()
                                  self?.monitor.releaseHeld()
                              },
                              done: { [weak self] record, carried in
                                  guard let self else { return }
                                  self.lastRecord = record
                                  if carried == nil, self.lastAutomatic?.at == started {
                                      self.lastAutomatic = nil
                                      self.editingAfterAutomatic = nil
                                  }
                              })
        }
        return true
    }

    /// Adds what the word leaves on screen to `line`.
    private func noteLine(_ word: String, _ trailing: String, _ screen: InputMode, plan: ReplacementPlan?) {
        line.type(Self.reading(word, screen) + trailing)
        if let plan { line.replaceBeforeCaret(plan.deleteCount, with: plan.insert) }
    }

    /// What `keys` show on screen in `screen` mode; letters only are composed.
    private static func reading(_ keys: String, _ screen: InputMode) -> String {
        guard screen == .korean, let strokes = KeyStroke.keys(typed: keys) else { return keys }
        return TwoSetKorean.compose(strokes)
    }

    private func refreshExcluded() {
        let excluded = ExcludedApps.frontmostIsExcluded
        monitor.isExcluded = excluded
        inExcludedApp = excluded
    }

    /// Backspace: follows the line, and notes going back over an automatic conversion.
    private func backspacePressed(_ wordBefore: String) {
        if wordBefore.isEmpty {
            line.backspace()
        } else if inputSources.currentMode == .korean {
            // A jamo of the syllable being composed went; the line cannot follow that.
            line.reset()
        }
        guard let last = lastAutomatic,
              monitor.typedCount - last.typedCount == backspacesSinceAutomatic + 1,
              let (piece, _) = ManualConversion.convertiblePiece(of: last.word, trailing: last.trailing)
        else { return }
        backspacesSinceAutomatic += 1
        editingAfterAutomatic = (piece.lowercased(), last.screen)
    }

    // MARK: Preview

    /// Shows what the word being typed becomes at the next space, if anything.
    ///
    /// A word cut short often reads oddly (있다 on its way is 있ㄷ), so the preview waits
    /// for three prefixes in a row, from three keys, that would all be converted, or for
    /// five keys whose other reading is a listed word (치명ㄷ is claude). Words typed in the
    /// right mode then show one 0.06% of the time; 7 in 10 typed in the wrong mode show it
    /// before their last key (`langpack eval`, PREVIEW_RUN=3 PREVIEW_KNOWN=1, 2026-10-27).
    private func wordChanged(_ current: String) {
        // Typing ends a look at a word the caret went back to.
        checked = nil
        checkGeneration += 1
        let grew = current.count == previewWord.count + 1 && current.hasPrefix(previewWord)
        previewWord = current
        if !grew { previewRun = 0 }
        guard showsPreview, automatic, !isPaused, editingAfterAutomatic == nil, current.count >= 3, var decider,
              let screen = inputSources.currentMode,
              let (piece, trailing) = ManualConversion.convertiblePiece(of: current, trailing: " "),
              let keys = KeyStroke.keys(typed: piece)
        else { previewRun = 0; return preview.hide() }
        decider.learned = learned.entries
        let verdict = decider.verdict(word: current, trailing: " ", screen: screen,
                                      previousWasKorean: previousWasKorean, inTerminal: ScreenText.frontmostIsTerminal)
        guard let plan = verdict.plan else { previewRun = 0; return preview.hide() }
        previewRun += 1
        guard previewRun >= 3 || (verdict.reason == .knownWord && current.count >= 5) else { return preview.hide() }
        // What the piece will read: the part the plan keeps, then what it types.
        let onScreen = screen == .english ? String(piece) : TwoSetKorean.compose(keys)
        let result = String(onScreen.dropLast(plan.deleteCount - trailing.count)) + plan.insert.dropLast(trailing.count)
        // A terminal draws the syllable being composed apart from its text: two columns.
        let prefix = Self.reading(String(current.dropLast(piece.count)), screen)
        let anchor: PreviewPanel.Anchor = ScreenText.frontmostIsTerminal
            ? .terminal(before: line.beforeCaret + prefix + (screen == .english ? onScreen : String(onScreen.dropLast())),
                        after: line.afterCaret, pendingColumns: screen == .english ? 0 : 2)
            : .caret
        preview.show(result, in: plan.target, at: anchor)
    }

    // MARK: Going back over a word

    /// An arrow key or a click moved the caret. Once it rests, the word just before it is
    /// shown read in the other language; whether that is what was meant is the person's
    /// call, made with the switch.
    private func caretMoved(_ keyCode: Int?, shift: Bool, wordBefore: String) {
        preview.hide()
        checked = nil
        checkGeneration += 1
        previousWasKorean = nil
        editingAfterAutomatic = nil
        if ScreenText.frontmostIsTerminal {
            if !wordBefore.isEmpty, let screen = inputSources.currentMode { line.type(Self.reading(wordBefore, screen)) }
            switch keyCode {
            case kVK_LeftArrow where !shift: line.left()
            case kVK_RightArrow where !shift: line.right()
            default: line.reset()
            }
        } else {
            line.reset()
        }
        guard showsCheck, !isPaused, !inExcludedApp else { return }
        let mine = checkGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, mine == self.checkGeneration else { return }
            self.showCheck()
        }
    }

    private func showCheck() {
        let terminal = ScreenText.frontmostIsTerminal
        let before: String, after: String
        if terminal {
            before = line.beforeCaret
            after = line.afterCaret
        } else {
            guard let read = ScreenText.textBeforeCaret(length: 40) else { return }
            before = read
            after = ScreenText.textAfterCaret(length: 1) ?? ""
        }
        guard let word = Self.wordEnding(before, after: after) else { return }
        let alternative: String
        if word.screen == .korean {
            alternative = word.keys
        } else {
            guard let strokes = KeyStroke.keys(typed: word.keys) else { return }
            alternative = TwoSetKorean.compose(strokes)
        }
        checked = word
        preview.show(alternative, in: word.screen == .korean ? .english : .korean, hint: "⌘",
                     at: terminal ? .terminal(before: before, after: after, pendingColumns: 0) : .caret)
    }

    /// The word that `before` ends with, possibly followed by one space: Hangul as the keys
    /// that typed it, or English letters. Nil inside a word or after anything else.
    private static func wordEnding(_ before: String, after: String) -> (keys: String, screen: InputMode, trailing: String)? {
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
            let run = String(text.reversed().prefix(while: isHangul).reversed())
            guard let keys = TwoSetKorean.decompose(run)?.typedText else { return nil }
            return (keys, .korean, trailing)
        }
        if isLetter(last) {
            return (String(text.reversed().prefix(while: isLetter).reversed()), .english, trailing)
        }
        return nil
    }

    // MARK: The switch

    private func switchPressed(at time: TimeInterval) {
        ignoreSourceChangesUntil = time + 0.6
        // Right after an automatic conversion, with nothing typed since: undo it, and
        // never convert that word again.
        if let last = lastAutomatic, monitor.typedCount == last.typedCount, time - last.at <= undoWindow {
            lastAutomatic = nil
            let undo = ReplacementPlan(deleteCount: last.plan.insert.count, expectedOnScreen: last.plan.insert,
                                       insert: last.plan.expectedOnScreen, target: last.screen)
            converter.convert(kind: .undo, plans: [(last.plan.target, undo)], triggeredAt: time,
                              replaced: {}, done: { [weak self] record, carried in
                                  guard let self else { return }
                                  self.lastRecord = record
                                  guard carried != nil,
                                        let (piece, _) = ManualConversion.convertiblePiece(of: last.word, trailing: last.trailing)
                                  else { return }
                                  self.remember(piece.lowercased(), meant: last.screen)
                              })
            monitor.resetBuffer()
            return
        }
        lastAutomatic = nil
        // Nothing typed since the caret moved: the word before it, read off the screen.
        let buffered = monitor.buffer.target(now: time, window: switchWindow)
            .map { (word: $0.word, trailing: $0.trailing, screen: InputMode?.none) }
        let shown = checked.map { (word: $0.keys, trailing: $0.trailing, screen: Optional($0.screen)) }
        guard let target = buffered ?? shown ?? wordBeforeCaret() else {
            converter.convert(kind: .manual, plans: [], triggeredAt: time, replaced: {}) { [weak self] record, _ in
                self?.lastRecord = record
            }
            return
        }
        let plans: [(InputMode, ReplacementPlan)] = [InputMode.english, .korean].compactMap { mode in
            if let only = target.screen, only != mode { return nil }
            return ManualConversion.plan(word: target.word, trailing: target.trailing, screen: mode).map { (mode, $0) }
        }
        checked = nil
        preview.hide()
        converter.convert(kind: .manual, plans: plans, triggeredAt: time, knownScreen: target.screen != nil,
                          replaced: {}) { [weak self] record, carried in
            guard let self else { return }
            self.lastRecord = record
            if let (_, plan) = carried, target.screen != nil {
                self.line.replaceBeforeCaret(plan.deleteCount, with: plan.insert)
            }
            // Fixed by hand once, done automatically from now on.
            if let (_, plan) = carried,
               let lesson = ManualConversion.lesson(word: target.word, trailing: target.trailing, plan: plan) {
                self.remember(lesson.keys, meant: lesson.meant)
                self.previousWasKorean = plan.target == .korean
            }
        }
        // Whatever happened, the next word starts fresh.
        monitor.resetBuffer()
    }

    /// The word just before the caret, as keys, when the app reports its text: after a
    /// click back into a sentence. Hangul gives the keys that typed it; English letters
    /// are the keys. One space after the word is kept as the trailing text.
    /// A terminal's comes from the line followed from the keys.
    private func wordBeforeCaret() -> (word: String, trailing: String, screen: InputMode?)? {
        let word: (keys: String, screen: InputMode, trailing: String)?
        if ScreenText.frontmostIsTerminal {
            word = Self.wordEnding(line.beforeCaret, after: line.afterCaret)
        } else if let before = ScreenText.textBeforeCaret(length: 40) {
            word = Self.wordEnding(before, after: ScreenText.textAfterCaret(length: 1) ?? "")
        } else {
            word = nil
        }
        return word.map { ($0.keys, $0.trailing, $0.screen) }
    }

    private func remember(_ keys: String, meant: InputMode) {
        learned.learn(keys, meant: meant)
        learnedCount = learned.entries.count
        log.info("learned a word (\(self.learnedCount) in all)")
    }

    func forgetLearnedWords() {
        learned.clear()
        learnedCount = 0
    }

    /// The tap cannot be created until Accessibility is granted, and the person grants it
    /// in System Settings while the app runs, so keep trying instead of asking for a relaunch.
    private func startTapWhenAllowed() {
        if monitor.start() {
            tapRunning = true
            return
        }
        refreshPermissions()
        log.notice("event tap unavailable (accessibility \(self.accessibility), input monitoring \(self.inputMonitoring))")
        var attempts = 0
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                self.refreshPermissions()
                attempts += 1
                if self.monitor.start() {
                    self.tapRunning = true
                    self.needsRelaunch = false
                    self.log.notice("event tap started after \(attempts) retries")
                    timer.invalidate()
                } else if attempts == 5, self.accessibility, self.inputMonitoring {
                    // Granted, yet still refused: macOS sometimes applies a fresh grant only
                    // to the next launch of the app.
                    self.needsRelaunch = true
                    self.log.notice("event tap still refused with both permissions granted")
                }
            }
        }
    }

    /// Opens a new copy of the app, then quits this one.
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let bundle = Bundle.main.bundleURL
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
    }

    func refreshPermissions() {
        accessibility = Permissions.accessibility
        inputMonitoring = Permissions.inputMonitoring
        tapRunning = monitor.isRunning
    }

    private func refreshSource() {
        // A switch by the person mid-word leaves keys of two languages in the buffer; the
        // converter's own switches do not.
        if ProcessInfo.processInfo.systemUptime > ignoreSourceChangesUntil { monitor.resetBuffer() }
        switch inputSources.currentMode {
        case .korean: sourceName = "한국어 두벌식"
        case .english: sourceName = "영어 (\(InputSources.currentID()?.split(separator: ".").last ?? "?"))"
        case nil: sourceName = "지원 안 함 (\(InputSources.currentID() ?? "?"))"
        }
    }
}
