import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine
import os
import ServiceManagement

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
    /// The input mode now, for the menu bar icon's letter.
    @Published private(set) var inputMode: InputMode?
    @Published private(set) var lastRecord: ConversionRecord?
    @Published private(set) var packLoaded = false
    @Published private(set) var learnedCount = 0
    /// Program names on this Mac taken as fixed English, for Settings.
    @Published private(set) var programNames: [String] = []
    /// What the switch taught, for Settings: keys, the language meant, how it reads.
    @Published private(set) var learnedList: [LearnedEntry] = []
    /// Words that work already but are not learned for good yet, by keys.
    @Published private(set) var newlyLearned: Set<String> = []
    /// The frontmost app is one keyboard-itda stays out of: a remote desktop, a virtual
    /// machine, or one the person turned it off for.
    @Published private(set) var inExcludedApp = false
    /// Why keyboard-itda is letting every key go by untouched just now, for the menu and the log:
    /// another app holding secure input (a password field, a terminal reading a password), or an
    /// excluded app in front. Nil while it follows the typing. On 2026-12-16 it stopped twice for
    /// minutes with nothing in the log to say why, as the log itself keeps out of both.
    @Published private(set) var restReason: String?
    /// The frontmost app, for the menu's "이 앱에서는 끄기".
    @Published private(set) var frontAppID = ""
    @Published private(set) var frontAppName = ""
    /// Apps the person turned keyboard-itda off for, by bundle identifier.
    @Published private(set) var disabledApps = Set(UserDefaults.standard.stringArray(forKey: "disabledApps") ?? [])
    /// The last word fixed, for the menu: as it was on screen and as it became. Kept in
    /// memory only.
    @Published private(set) var lastFix: (from: String, to: String, kind: String)?

    /// The menu's one switch for both ways of switching while typing.
    var switchesWhileTyping: Bool {
        get { switchWhileTyping && earlySwitch }
        set {
            switchWhileTyping = newValue
            earlySwitch = newValue
        }
    }

    /// Turns keyboard-itda off or on again for the frontmost app.
    func setDisabledForFrontApp(_ off: Bool) {
        setDisabled(frontAppID, off)
    }

    /// Turns keyboard-itda off or on again for an app.
    func setDisabled(_ bundleID: String, _ off: Bool) {
        guard !bundleID.isEmpty else { return }
        if off { disabledApps.insert(bundleID) } else { disabledApps.remove(bundleID) }
        UserDefaults.standard.set(disabledApps.sorted(), forKey: "disabledApps")
        session.contextLost()
        preview.hide()
        refreshExcluded()
    }

    #if DEBUG
    /// Sets the state the menu shows, for `--render-menu` (debug builds only).
    func showcase(_ state: String) {
        accessibility = state != "permission"
        inputMonitoring = state != "permission"
        tapRunning = state != "permission"
        packLoaded = true
        isPaused = state == "paused"
        sourceName = "한국어 두벌식"
        learnedCount = 13
        frontAppID = "com.mitchellh.ghostty"
        frontAppName = "Ghostty"
        disabledApps = state == "off-here" ? [frontAppID] : []
        inExcludedApp = state == "off-here"
        lastFix = state == "fresh" ? nil : ("ㅣㅐ햣ㄷ초", "logitech", "자동")
    }
    #endif

    /// Whether the frontmost app is one keyboard-itda always stays out of, whatever the person says.
    var frontAppAlwaysExcluded: Bool { ExcludedApps.bundleIDs.contains(frontAppID) }
    @Published var automatic = UserDefaults.standard.object(forKey: "automatic") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "automatic")
            session.automatic = automatic
        }
    }
    /// The label by the caret showing what the word being typed will become.
    @Published var showsPreview = UserDefaults.standard.object(forKey: "showsPreview") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsPreview, forKey: "showsPreview")
            session.previewEnabled = showsPreview
        session.previewAlways = previewAlways
            if !showsPreview { preview.hide() }
        }
    }
    /// When the label shows while typing.
    enum PreviewMode: String, CaseIterable {
        case off, mistyped, always

        var label: String {
            switch self {
            case .off: "끔"
            case .mistyped: "잘못 치는 것 같을 때만 (첫 키부터 판단)"
            case .always: "항상 (첫 키부터 다른 언어 읽기)"
            }
        }

        var shortLabel: String {
            switch self {
            case .off: "끔"
            case .mistyped: "틀릴 때"
            case .always: "항상"
            }
        }
    }

    var previewMode: PreviewMode {
        get { !showsPreview ? .off : previewAlways ? .always : .mistyped }
        set {
            showsPreview = newValue != .off
            previewAlways = newValue == .always
        }
    }
    @Published var previewAlways = UserDefaults.standard.bool(forKey: "previewAlways") {
        didSet {
            UserDefaults.standard.set(previewAlways, forKey: "previewAlways")
            session.previewAlways = previewAlways
        }
    }
    /// A word sure to be the other language is switched before the space.
    @Published var switchWhileTyping = UserDefaults.standard.object(forKey: "switchWhileTyping") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(switchWhileTyping, forKey: "switchWhileTyping")
            session.switchWhileTyping = switchWhileTyping
        }
    }
    /// A word is switched from its first 2–4 keys when the two languages' odds say so.
    @Published var earlySwitch = UserDefaults.standard.object(forKey: "earlySwitch") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(earlySwitch, forKey: "earlySwitch")
            session.earlySwitch = earlySwitch
        }
    }
    /// Tab finishes the Korean word being typed when one word is likely enough, shown by the
    /// caret first (`있스` → `있습니다 ⇥`).
    @Published var completesWords = UserDefaults.standard.object(forKey: "completesWords") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(completesWords, forKey: "completesWords")
            offer = nil
        }
    }
    /// Completion learns from the person's own Korean words (MyWords, kept on this Mac).
    /// Off unless they turn it on: it keeps what they type.
    @Published var completionLearns = UserDefaults.standard.bool(forKey: "completionLearns") {
        didSet {
            UserDefaults.standard.set(completionLearns, forKey: "completionLearns")
            if completionLearns { loadMyWords() } else { saveMyWords(); completer?.use(PersonalWords()) }
        }
    }
    /// How many different words completion has learned, for Settings.
    @Published private(set) var myWordCount = 0

    /// Deletes the words completion learned.
    func clearMyWords() {
        completer?.forgetAll()
        MyWords.delete()
        myWordsChanged = false
        myWordCount = 0
    }

    private var completer: Completer?
    private var myWordsChanged = false
    /// The Korean word finished last, for what tends to follow it.
    private var previousWord: String?
    /// The completion offered for the word being typed: its keys so far, the word, its keys.
    private var offer: (typed: String, word: String, keys: String)?

    private func loadMyWords() {
        guard completionLearns, completer != nil else { return }
        if let words = MyWords.load() {
            completer?.use(words)
            myWordCount = words.counts.count
            return
        }
        #if DEVLOG
        // None kept yet: the development log, where there is one, gives a start.
        Task.detached(priority: .utility) {
            guard let words = MyWords.fromDevelopmentLog() else { return }
            await MainActor.run {
                let model = AppModel.shared
                guard model.completionLearns, model.completer?.personal.counts.isEmpty == true else { return }
                model.completer?.use(words)
                model.myWordCount = words.counts.count
                MyWords.save(words)
                DevTypingLog.write("자동완성 내 단어 시작", ["words": words.counts.count])
            }
        }
        #endif
    }

    private func saveMyWords() {
        guard myWordsChanged, let completer else { return }
        myWordsChanged = false
        MyWords.save(completer.personal)
    }

    /// What Tab would finish the word being typed into; nil when nothing is likely enough.
    private func completion() -> TypingSession.Label? {
        offer = nil
        guard completesWords, let completer, inputSources.currentMode == .korean else { return nil }
        let buffer = session.buffer
        guard buffer.koreanReading == TypingSession.reading(buffer.current, .korean),
              let found = completer.complete(buffer.current, after: previousWord)
        else { return nil }
        offer = (buffer.current, found.word, found.keys)
        return TypingSession.Label(text: found.word, target: .korean, hint: "⇥",
                                   anchor: session.wordAnchor(screen: .korean, inTerminal: ScreenText.frontmostIsTerminal))
    }

    /// Tab on a completion that shows: the rest of the word's keys go to the input method as
    /// if typed, and the Tab goes nowhere. In a terminal the label may still be on its way
    /// (Ghostty reports its text late): Tab takes it then too.
    private func takeCompletion() -> Bool {
        let label = ScreenText.frontmostIsTerminal ? preview.asked : preview.showing
        guard let offer, offer.typed == session.buffer.current, inputSources.currentMode == .korean,
              label?.text == offer.word, label?.hint == "⇥"
        else { return false }
        let rest = String(offer.keys.dropFirst(offer.typed.count))
        EventPoster.keys(rest)
        session.typedForPerson(rest, screen: .korean)
        self.offer = nil
        preview.hide()
        DevTypingLog.write("자동완성", ["typed": TypingSession.reading(offer.typed, .korean), "word": offer.word])
        return true
    }

    /// macOS's own 한/A label by the caret on every switch (SystemIndicator): off unless the
    /// person turns it on, since quick switches leave the service drawing it at 100% CPU.
    @Published var showsSystemIndicator = UserDefaults.standard.bool(forKey: "showsSystemIndicator") {
        didSet {
            UserDefaults.standard.set(showsSystemIndicator, forKey: "showsSystemIndicator")
            SystemIndicator.apply(shown: showsSystemIndicator)
        }
    }
    /// Started when the person logs in to the Mac, as a login item (SMAppService). On by
    /// default from the first launch of an installed copy, as the Windows version starts with
    /// Windows: a keyboard helper that is off after a restart does nothing (user, 2026-12-23).
    /// The person can turn it off here or in System Settings › Login Items; the toggle shows
    /// what macOS says.
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            setLaunchAtLogin(launchAtLogin)
        }
    }

    /// macOS has it, but the person turned it off in System Settings, where only they can
    /// turn it back on.
    @Published private(set) var launchAtLoginNeedsApproval = SMAppService.mainApp.status == .requiresApproval

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLoginNeedsApproval = status == .requiresApproval
        if launchAtLogin != (status == .enabled) { launchAtLogin = status == .enabled }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            log.notice("login item \(on ? "registered" : "unregistered", privacy: .public): \(String(describing: SMAppService.mainApp.status), privacy: .public)")
        } catch {
            log.error("login item \(on ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        refreshLaunchAtLogin()
    }

    /// Once, at the first launch of a copy installed in an Applications folder (not a build
    /// run from the source tree): register, unless the person already said otherwise.
    private func defaultLaunchAtLogin() {
        guard !UserDefaults.standard.bool(forKey: "launchAtLoginDefaulted"),
              Bundle.main.bundlePath.contains("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: "launchAtLoginDefaulted")
        // Never registered reads as .notFound as well as .notRegistered (build 78 asked only
        // for the latter and did nothing, 2026-12-23).
        let status = SMAppService.mainApp.status
        log.notice("login item at first launch: \(String(describing: status), privacy: .public)")
        if status != .enabled, status != .requiresApproval { setLaunchAtLogin(true) }
    }

    private var restWatchTimer: Timer?
    /// The words around a fix of keys that are a word in both languages (sms: 는 or sms).
    let neighbors = NeighborJournal()

    /// Every second: whether keyboard-itda is resting and why; a change is logged once.
    private func watchRest() {
        restWatchTimer?.invalidate()
        restWatchTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshRest()
                self?.reviewDayIfDue()
            }
        }
    }

    private func refreshRest() {
        var reason: String?
        var fields: [String: Any] = [:]
        if IsSecureEventInputEnabled() {
            let session = CGSessionCopyCurrentDictionary() as? [String: Any]
            let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value
            let owner = pid.flatMap { NSRunningApplication(processIdentifier: $0) }
            let name = owner?.localizedName ?? pid.map { Self.processName($0) } ?? "?"
            reason = "보안 입력 (\(name))"
            fields = ["why": "보안 입력", "by": owner?.bundleIdentifier ?? name, "pid": Int(pid ?? 0)]
        } else if monitor.isLocked {
            reason = "화면 잠김"
            fields = ["why": "화면 잠김"]
        } else if inExcludedApp {
            reason = "제외 앱 (\(frontAppName))"
            fields = ["why": "제외 앱", "by": frontAppID]
        }
        guard reason != restReason else { return }
        let was = restReason
        restReason = reason
        log.notice("rest: \(reason ?? "-", privacy: .public) (was \(was ?? "-", privacy: .public))")
        if reason == nil { fields = ["why": "다시 동작", "was": was ?? ""] }
        DevTypingLog.write("쉼", fields, always: true)
    }

    /// The command name of a process with no app (a terminal's child reading a password).
    private static func processName(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 1024)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : "pid \(pid)"
    }

    private var serviceWatchTimer: Timer?
    private var serviceWatch = CursorServiceWatch()

    /// Every 30 s, the service drawing macOS's 한/A label: averaging 10% CPU or more over
    /// that time, or holding more than 300 MB, it is stuck (idle it uses 0–1% and about
    /// 30 MB; stuck it was seen at 100% and 3.2 GB), and it is restarted at once, unasked. It
    /// holds nothing; macOS starts a fresh one when it next needs it.
    /// The same tick tidies keyboard-itda's own memory once typing has paused.
    private func watchCursorService() {
        serviceWatchTimer?.invalidate()
        _ = serviceWatch.sample()
        serviceWatchTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for load in self.serviceWatch.sample() where load.percent >= 10 || load.megabytes > 300 {
                    kill(load.pid, SIGKILL)
                    self.log.notice("CursorUIViewService at \(Int(load.percent), privacy: .public)% CPU, \(Int(load.megabytes), privacy: .public) MB; restarted")
                    DevTypingLog.write("macOS 표시 프로그램 재시작", ["cpu": Int(load.percent), "mb": Int(load.megabytes)])
                }
                self.tidyMemory()
            }
        }
    }

    /// Takes the jamo Ghostty left behind a Backspace, once its text shows it after what
    /// the line holds (Ghostty reports text up to a second late), unless a key came first.
    /// Nothing is sent when it is not there: a Ghostty that takes the jamo itself loses
    /// nothing.
    private func takeStray(_ jamo: String) {
        let keyAt = lastKeyAt
        let before = session.line.beforeCaret + TypingSession.reading(session.buffer.current, .korean)
        func attempt(_ left: [Double]) {
            guard let delay = left.first else {
                return DevTypingLog.write("Ghostty 남은 자모", ["jamo": jamo, "taken": false])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
                guard lastKeyAt == keyAt, ScreenText.keyAppID == "com.mitchellh.ghostty" else { return }
                guard Self.lineShows(String(before.suffix(12)) + jamo) else { return attempt(Array(left.dropFirst())) }
                EventPoster.backspaces(1)
                DevTypingLog.write("Ghostty 남은 자모", ["jamo": jamo, "taken": true])
            }
        }
        attempt([0.06, 0.15, 0.3, 0.5])
    }

    /// Whether a row of the focused terminal ends with `text`, past blanks and the border of
    /// a full-screen program's input box (Claude Code's │; hints may follow below it).
    private static func lineShows(_ text: String) -> Bool {
        guard let screen = ScreenText.focusedValue() else { return false }
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
        let border: Set<Character> = [" ", "\u{00A0}", "│", "┃", "|", "▌", "█", "▏", "╯", "╰", "─"]
        for row in rows.reversed() {
            let content = String(row.reversed().drop { border.contains($0) }.reversed())
            if content.hasSuffix(text) { return true }
        }
        return false
    }

    /// A Tab in a terminal waits for its word's fix; the line starts over after it.
    private var startOverAfterConversion = false

    /// When the last key was pressed (uptime).
    private var lastKeyAt = ProcessInfo.processInfo.systemUptime
    /// Whether memory was tidied since then.
    private var tidiedSinceKey = false

    /// A minute after the last key, memory freed while typing (screen text read for labels
    /// and checks, finished conversions) is handed back to the system instead of being kept
    /// for reuse; once per pause. The word lists stay, as typing needs them at once.
    private func tidyMemory() {
        guard !tidiedSinceKey, ProcessInfo.processInfo.systemUptime - lastKeyAt >= 60 else { return }
        tidiedSinceKey = true
        ConversionLog.trimLogs()
        saveMyWords()
        let before = Self.ownMegabytes()
        malloc_zone_pressure_relief(nil, 0)
        let after = Self.ownMegabytes()
        DevTypingLog.write("메모리 정리", ["before": Int(before), "after": Int(after)])
        // Far above the usual 110–190 MB: something is held that should not be. Noted for a look.
        if after > 400 { log.notice("memory \(Int(after), privacy: .public) MB after tidying") }
    }

    private static func ownMegabytes() -> Double {
        CursorServiceWatch.usage(getpid()).map { Double($0.memory) / 1_048_576 } ?? 0
    }

    /// The key that ended a word waits until the word is fixed (`defaults write
    /// com.keyboarditda.mac holdBoundary -bool false` sends it first, as before).
    private let holdsBoundary = UserDefaults.standard.object(forKey: "holdBoundary") as? Bool ?? true
    /// The person's fixes per app and kind of field, leaning the first-keys decision there.
    private var adaptation: Adaptation = UserDefaults.standard.data(forKey: "fieldAdaptation")
        .flatMap { try? JSONDecoder().decode(Adaptation.self, from: $0) } ?? Adaptation()
    private var fieldKind: FieldKind = .text
    private var fieldSlot = ""
    /// Taking the caret back to a word shows it read in the other language.
    @Published var showsCheck = UserDefaults.standard.object(forKey: "showsCheck") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsCheck, forKey: "showsCheck")
            session.checkEnabled = showsCheck
        }
    }
    @Published var previewVertical = PreviewPlacement.current.vertical {
        didSet { PreviewPlacement.current.vertical = previewVertical }
    }
    @Published var previewHorizontal = PreviewPlacement.current.horizontal {
        didSet { PreviewPlacement.current.horizontal = previewHorizontal }
    }
    #if DEVLOG
    /// The development typing log: every word and what became of it (DevTypingLog).
    @Published var devTypingLog = DevTypingLog.isOn {
        didSet {
            UserDefaults.standard.set(devTypingLog, forKey: "devTypingLog")
            DevTypingLog.write(devTypingLog ? "기록 시작" : "기록 끝", [:])
        }
    }
    #endif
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
    /// What is decided while typing (TypingSession); this class carries it out.
    private var session = TypingSession()
    private var learned = LearnedWords.load()
    /// The converter's own input source switches are not the person's.
    private var ignoreSourceChangesUntil: TimeInterval = 0
    /// The mode before the last change, for the word typed so far when the person switches.
    private var lastMode: InputMode?
    private var checkGeneration = 0
    private var lastGenerationBump = ""
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "app")

    private init() {}

    func start() {
        SystemIndicator.apply(shown: showsSystemIndicator)
        watchCursorService()
        watchRest()
        defaultLaunchAtLogin()
        converter.switchMethod = switchMethod
        session.learned = learned.lessons(in: fieldSlot)
        session.switchedOnce = daily.fixedOnce
        // Counts from before the daily review, slips and trials of the key among them.
        try? FileManager.default.removeItem(at: LearnedWords.file.deletingLastPathComponent().appendingPathComponent("fixed-once.json"))
        session.automatic = automatic
        session.previewEnabled = showsPreview
        session.previewAlways = previewAlways
        session.checkEnabled = showsCheck
        session.switchWhileTyping = switchWhileTyping
        session.earlySwitch = earlySwitch
        monitor.onConvert = { [weak self] triggeredAt in self?.switchPressed(at: triggeredAt) }
        monitor.onKey = { [weak self] key in self?.keyPressed(key) ?? .goesOn }
        monitor.onShortcut = { [weak self] switchesSource in
            guard let self else { return }
            // ⌘L, ⌘T and the like move the keyboard to another field.
            if !switchesSource { self.session.contextLost(); self.refreshField() }
            self.labelAfterKey()
        }
        monitor.onClick = { [weak self] in
            DevTypingLog.write("편집", ["key": "클릭"])
            self?.session.contextLost()
            self?.caretRests()
            self?.refreshField()
        }
        monitor.onReset = { [weak self] in self?.resetAll() }
        monitor.onTogglePause = { [weak self] in self?.togglePause() }
        monitor.onKeyWhileExcluded = { [weak self] in self?.recheckExcluded() }
        inputSources.onChange = { [weak self] in self?.refreshSource() }
        // The lock screen is never followed: keys there go by untouched and unlogged.
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.monitor.isLocked = locked
                    self.session.contextLost()
                    self.preview.hide()
                    self.log.notice("screen \(locked ? "locked" : "unlocked", privacy: .public)")
                }
            }
        }
        monitor.isLocked = Self.screenIsLocked
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                ScreenText.forgetKeyApp()
                self?.session.contextLost()
                self?.preview.hide()
                self?.refreshExcluded()
                self?.refreshField()
            }
            // The system may still name the app before for a moment: asked again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                ScreenText.forgetKeyApp()
                self?.refreshExcluded()
            }
        }
        learnedChanged()
        lastMode = inputSources.currentMode
        refreshExcluded()
        refreshField()
        loadLanguagePack()
        refreshSource()
        refreshPermissions()
        if !accessibility || !inputMonitoring { Permissions.request() }
        startTapWhenAllowed()
        if !OnboardingWindow.isDone { OnboardingWindow.open(model: self) }
    }

    /// Whether the session's screen is locked now (at launch; notifications after that).
    private static var screenIsLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    func stop() {
        saveMyWords()
        daily.finish()
        inputSources.restoreStartup()
        SystemIndicator.restore()
    }

    func togglePause() {
        isPaused.toggle()
        monitor.isPaused = isPaused
        session.contextLost()
        preview.hide()
    }

    /// ⌃⌥⌘R: empty the buffer, resume, put the input source back as it was at launch.
    func resetAll() {
        session.contextLost()
        preview.hide()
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
                let completer = Completer(words: decider.koreanWords)
                let collisionKeys = LanguagePack.collisionKeys()
                let seconds = ProcessInfo.processInfo.systemUptime - started
                await MainActor.run {
                    AppModel.shared.session.decider = decider
                    AppModel.shared.completer = completer
                    AppModel.shared.neighbors.keys = collisionKeys
                    AppModel.shared.loadMyWords()
                    AppModel.shared.applyAdaptation(save: false)
                    AppModel.shared.dropLearnedNotWorthKeeping()
                    AppModel.shared.readProgramNames()
                    AppModel.shared.packLoaded = true
                    AppModel.shared.log.notice("language pack loaded in \(seconds, format: .fixed(precision: 2)) s")
                }
            } catch {
                await MainActor.run { AppModel.shared.log.error("language pack missing: \(error)") }
            }
        }
    }

    // MARK: Keys

    /// From the tap, for every key: whether it and the keys after it wait for a replacement.
    private func keyPressed(_ key: TypingSession.Key) -> KeyMonitor.KeyOutcome {
        var key = key
        lastKeyAt = ProcessInfo.processInfo.systemUptime
        tidiedSinceKey = false
        // A panel that takes keys without becoming the active app (Raycast, Spotlight) sends
        // no activation: the keys going elsewhere start over as a new app would.
        let keyApp = ScreenText.keyAppID
        if keyApp != lastKeyApp {
            lastKeyApp = keyApp
            session.contextLost()
            preview.hide()
            refreshExcluded()
            refreshField()
            previousWord = nil
        }
        if key == .boundary("\t"), takeCompletion() { return .swallowed }
        if key == .reset || key == .caretElsewhere { previousWord = nil }
        let terminal = ScreenText.frontmostIsTerminal
        // Tab ends the word in a terminal (fixed before the shell completes it); what the shell
        // then fills in is not known, so the line starts over once the Tab has gone out.
        let tabInTerminal = key == .boundary("\t") && terminal
        if key == .boundary("\t"), !terminal { key = .reset }
        // A word starting in another field than the last word (a modal opened from the
        // keyboard): what the line held belongs to the field behind.
        if case .letter = key, session.buffer.current.isEmpty, !terminal, ScreenText.focusMoved() == true {
            session.contextLost()
            DevTypingLog.write("입력칸 바뀜", [:])
        }
        // Ghostty keeps a lone composing jamo that Backspace should take (ㅣ⌫ leaves ㅣ, and a
        // switch after `/l⌫login` made /ㅣlogin): known here, taken once it shows.
        let stray: String? = {
            guard case .backspace = key, terminal, ScreenText.keyAppID == "com.mitchellh.ghostty",
                  inputSources.currentMode == .korean, session.buffer.composingOneJamo,
                  let last = session.buffer.current.last else { return nil }
            return TypingSession.reading(String(last), .korean)
        }()
        var effects = session.key(key, screen: inputSources.currentMode, inTerminal: terminal,
                                  at: ProcessInfo.processInfo.systemUptime)
        // The word is fixed before the key that ended it reaches the app.
        var outcome: KeyMonitor.KeyOutcome = effects.conversion == nil ? .goesOn : .holdsAfter
        // Not a word typed in Korean mode that stays Korean: its boundary goes first and
        // commits the syllable, so the fix needs no switch (Converter.koreanStaysKorean).
        let staysKorean = Converter.koreanStaysKorean
            && effects.conversion?.choices.allSatisfy({ $0.screen == .korean && $0.plan.target == .korean }) == true
        if holdsBoundary, !staysKorean, let ending = key.endsWord, let held = effects.conversion?.before(boundary: ending) {
            effects.conversion = held
            outcome = .heldWithIt
        }
        switch key {
        case .backspace:
            daily.backspace(app: keyApp ?? "?")
            DevTypingLog.write("편집", ["key": "⌫", "word": session.buffer.current])
        case .left: DevTypingLog.write("편집", ["key": "←"])
        case .right: DevTypingLog.write("편집", ["key": "→"])
        case .caretElsewhere: DevTypingLog.write("편집", ["key": "↕"])
        case .reset:
            daily.lineEnded(app: keyApp ?? "?")
            DevTypingLog.write("편집", ["key": "⏎ 등"])
            refreshField()  // Tab moves to the next field
        default: break
        }
        carryOut(effects)
        if let stray { takeStray(stray) }
        if tabInTerminal {
            DevTypingLog.write("편집", ["key": "⇥", "fixed": effects.conversion != nil])
            if effects.conversion == nil { session.contextLost() } else { startOverAfterConversion = true }
        }
        if effects.checkSoon {
            caretRests()
        } else {
            labelAfterKey()
        }
        return outcome
    }

    /// After the key has gone on to the app: what the word being typed will become.
    private func labelAfterKey() {
        checkGeneration += 1
        lastGenerationBump = "키"
        DispatchQueue.main.async { [self] in
            guard !isPaused, !inExcludedApp else { return preview.hide() }
            guard let label = session.preview(screen: inputSources.currentMode, inTerminal: ScreenText.frontmostIsTerminal)
            else {
                guard let offered = completion() else { return preview.hide() }
                return preview.show(offered)
            }
            offer = nil
            preview.show(label, reassure: reassuredWords < Self.reassureFor)
        }
    }

    /// Words fixed without the person's switch so far. Until there are this many, a label
    /// for a word about to be fixed also says to keep typing: someone new sees ㅗ디ㅣㅐ
    /// appear and would otherwise stop to press 한/영.
    private static let reassureFor = 50
    private var reassuredWords = UserDefaults.standard.integer(forKey: "reassuredWords") {
        didSet { UserDefaults.standard.set(reassuredWords, forKey: "reassuredWords") }
    }

    /// The caret moved; once it rests, the word before it in the other language.
    private func caretRests() {
        preview.hide()
        checkGeneration += 1
        lastGenerationBump = "커서 이동"
        guard showsCheck, !isPaused, !inExcludedApp else { return }
        let mine = checkGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            guard mine == self.checkGeneration else {
                DevTypingLog.write("되돌아가 확인 취소", ["by": self.lastGenerationBump])
                return
            }
            let terminal = ScreenText.frontmostIsTerminal
            let text = terminal ? nil : Self.screenAroundCaret()
            if !terminal, text == nil {
                DevTypingLog.write("되돌아가 확인 안 됨", ["why": "앱이 커서 앞 글자를 안 알려 줌"])
                return
            }
            guard let label = self.session.check(screenText: text, inTerminal: terminal) else {
                DevTypingLog.write("되돌아가 확인 안 됨", ["why": "커서 앞이 단어 끝이 아님",
                                                   "before": String((text?.before ?? self.session.line.beforeCaret).suffix(12)),
                                                   "after": String((text?.after ?? self.session.line.afterCaret).prefix(3))])
                return
            }
            self.preview.show(label)
            DevTypingLog.write("되돌아가 말풍선", ["label": label.text, "word": self.session.checked?.keys ?? ""])
        }
    }

    /// What the app reports just before and after its caret.
    private static func screenAroundCaret() -> (before: String, after: String)? {
        guard let before = ScreenText.textBeforeCaret(length: 40) else { return nil }
        return (before, ScreenText.textAfterCaret(length: 1) ?? "")
    }

    /// The day's fixes, gone over once a day.
    private lazy var daily = DailyLearning(learned: learned.lessons)

    /// Once a day, while nothing is being typed.
    private func reviewDayIfDue() {
        guard packLoaded, let decider = session.decider, daily.isDue,
              ProcessInfo.processInfo.systemUptime - lastKeyAt > 60 else { return }
        let before = learned.lessons
        let after = daily.review(live: before, decider: decider, collisions: neighbors.keys)
        if after != before { learned.lessons = after }
        session.switchedOnce = daily.fixedOnce
        session.undoneOnce = [:]
        learnedChanged()
        log.notice("daily review done, \(self.learnedCount) words learned")
    }

    /// The last lesson and what it replaced, where (a field kind, or nil for every place),
    /// so a switch taken straight back undoes only it.
    private var lastLesson: (keys: String, slot: String?, before: InputMode?, beforeMixed: Int?)?

    private func carryOut(_ effects: TypingSession.Effects) {
        if let press = effects.fix {
            daily.pressed(press, app: ScreenText.keyAppID ?? "?", place: fieldSlot)
        }
        for keys in effects.forgotten {
            // The lesson just made, taken straight back: only it is undone, where it was
            // kept; the word's lessons in other places stay.
            if let last = lastLesson, last.keys == keys {
                learned.restore(keys, meant: last.before, mixed: last.beforeMixed, onlyIn: last.slot)
                learnedChanged()
            } else {
                learned.forget(keys)
                learnedChanged()
            }
            lastLesson = nil
            neighbors.takenBack(keys)
            DevTypingLog.write("학습 취소", ["keys": keys])
        }
        for lesson in effects.learnedMixed {
            lastLesson = (lesson.keys, nil, learned.entries[lesson.keys], learned.mixed[lesson.keys])
            learned.learnMixed(lesson.keys, headKeys: lesson.headKeys)
            learnedChanged()
            DevTypingLog.write("학습", ["keys": lesson.keys, "meant": "섞음", "head": lesson.headKeys, "field": fieldSlot])
        }
        for lesson in effects.learned {
            let place = LessonPlace.of(meant: lesson.meant, everywhere: learned.entries[lesson.keys],
                                       here: learned.lesson(lesson.keys, onlyIn: fieldSlot),
                                       shortAndCommonTheOtherWay: session.learnsOnlyHere(lesson.keys, meant: lesson.meant))
            if place == .onlyHere {
                lastLesson = (lesson.keys, fieldSlot, learned.lesson(lesson.keys, onlyIn: fieldSlot), nil)
                learned.learn(lesson.keys, meant: lesson.meant, onlyIn: fieldSlot)
                learnedChanged()
            } else {
                lastLesson = (lesson.keys, nil, learned.entries[lesson.keys], learned.mixed[lesson.keys])
                remember(lesson.keys, meant: lesson.meant)
            }
            // Its neighbours, where the keys are a word either way; not the lesson that puts a
            // fix taken straight back as it was.
            if !effects.forgotten.contains(lesson.keys) {
                neighbors.fixed(keys: lesson.keys, meant: lesson.meant, line: session.line.beforeCaret,
                                app: ScreenText.keyAppID ?? "?")
            }
            // The place leans toward what the person meant there, from now on.
            adaptation.record(slot: fieldSlot, meant: lesson.meant)
            applyAdaptation()
            DevTypingLog.write("학습", ["keys": lesson.keys, "meant": lesson.meant == .korean ? "한" : "영",
                                      "field": fieldSlot, "place": place == .onlyHere ? "이 자리" : "어디서나", "bias": (session.englishBias * 100).rounded() / 100])
        }
        if let correction = effects.correction {
            // The score here leans toward what the fix said, from the next word on.
            adaptation.record(slot: fieldSlot, correction)
            applyAdaptation()
            DevTypingLog.write("고침 반영", ["correction": "\(correction)", "field": fieldSlot,
                                         "offsetEn": ((session.decider?.scoreOffsets[.english] ?? 0) * 100).rounded() / 100,
                                         "offsetKo": ((session.decider?.scoreOffsets[.korean] ?? 0) * 100).rounded() / 100])
        }
        if let note = effects.note {
            let word = MyWords.cleaned(note.result)
            if let word, completionLearns, completesWords, completer != nil {
                completer?.learn(word, after: previousWord)
                myWordsChanged = true
                myWordCount = completer?.personal.counts.count ?? 0
            }
            previousWord = word
            daily.word(note, app: ScreenText.keyAppID ?? "?", place: fieldSlot)
            neighbors.nextWord(keys: note.word, result: note.result, app: ScreenText.keyAppID ?? "?")
            DevTypingLog.write("단어", [
                "screen": note.screen == .korean ? "한" : "영", "keys": note.word, "trailing": note.trailing,
                "shown": note.shown, "result": note.result, "reason": note.reason,
                "margin": (note.margin * 100).rounded() / 100, "converted": note.converted,
                "previous": note.previousWasKorean.map { $0 ? "한" : "영" } ?? "?",
                "terminal": ScreenText.frontmostIsTerminal, "line": note.line,
            ])
            DecisionLog.append(app: ScreenText.keyAppID ?? "?",
                               screen: note.screen == .korean ? "한" : "영", keys: note.keys,
                               previous: note.previousWasKorean.map { $0 ? "한" : "영" } ?? "?",
                               reason: note.reason, margin: note.margin, converted: note.converted)
        }
        if effects.hideLabel { preview.hide() }
        // The switch with no word to fix: the other language from here on, as the person's
        // own switch (refreshSource tells the session).
        if effects.toggleSource, let current = inputSources.currentMode {
            inputSources.select(current == .korean ? .english : .korean)
        }
        if let conversion = effects.conversion { run(conversion) }
    }

    /// Hands a conversion to the converter and its outcome back to the session.
    private func run(_ conversion: TypingSession.Conversion) {
        let started = ProcessInfo.processInfo.systemUptime
        ignoreSourceChangesUntil = started + 0.6
        let kind: Converter.Kind = switch conversion.kind {
        case .automatic: .automatic
        case .manual: .manual
        case .undo: .undo
        case .whileTyping: .whileTyping
        }
        // Keys typed meanwhile are held for these; a word switched while typed goes on.
        let holds = conversion.kind == .automatic || conversion.kind == .whileTyping
        let automatic = conversion.kind == .automatic
        // Nothing before the word on its line since the caret last moved: the line holds the
        // word's result after a conversion at its end, and nothing yet while it is typed.
        let before = session.line.beforeCaret
        let startsField = switch conversion.kind {
        case .whileTyping: before.isEmpty
        case .automatic: !before.dropLast().contains(where: \.isWhitespace)
        case .manual, .undo: false
        }
        // After the key that asked for it has reached the app.
        DispatchQueue.main.async { [self] in
            converter.convert(kind: kind, plans: conversion.choices.map { ($0.screen, $0.plan) }, triggeredAt: started,
                              knownScreen: conversion.knownScreen, composeKeys: conversion.composeKeys,
                              startsField: startsField,
                              replaced: { [weak self] in
                                  guard holds, let self else { return }
                                  if automatic { self.session.dropWord() }
                                  self.monitor.releaseHeld()
                              },
                              done: { [weak self] record, carried in
                                  guard let self else { return }
                                  self.lastRecord = record
                                  if holds, record.result == .done, self.reassuredWords < Self.reassureFor {
                                      self.reassuredWords += 1
                                  }
                                  if let (_, plan) = carried {
                                      let from = plan.expectedOnScreen.trimmingCharacters(in: .whitespaces)
                                      let to = plan.insert.trimmingCharacters(in: .whitespaces)
                                      if !to.isEmpty || !from.isEmpty { self.lastFix = (from, to, record.kind) }
                                  }
                                  // A field that says nothing: what it is, to tell a text field
                                  // from a place where letters are commands (no text).
                                  if record.screenCheck == .unsupported, DevTypingLog.isOn {
                                      DevTypingLog.write("답하지 않는 칸", ScreenText.focusDescription())
                                  }
                                  DevTypingLog.write("변환", [
                                      "kind": record.kind, "result": record.result.rawValue,
                                      "direction": record.direction, "deleted": record.deleteCount,
                                      "inserted": carried?.1.insert ?? "", "screenCheck": record.screenCheck.rawValue,
                                      "ms": (record.replaceMs * 10).rounded() / 10,
                                  ])
                                  let choice = carried.map { TypingSession.Choice(screen: $0.0, plan: $0.1) }
                                  self.carryOut(self.session.finished(conversion, carried: choice))
                                  if self.startOverAfterConversion {
                                      self.startOverAfterConversion = false
                                      self.session.contextLost()
                                  }
                              })
        }
    }

    /// The kind of field with the keyboard and how English leans there. Read after the
    /// event that may have moved focus, off the tap's own turn.
    private func refreshField() {
        // At once, then again once the app has taken the key: ⌘L reaches the tap before
        // Chrome moves its focus to the address bar, and read at once the page still had it.
        for delay in [0, 0.12] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in readField() }
        }
    }

    /// The first-keys lean and the score's offsets for the place being typed in, from the
    /// person's fixes there; saved when they changed.
    private func applyAdaptation(save: Bool = true) {
        session.englishBias = adaptation.englishBias(slot: fieldSlot, kind: fieldKind)
        session.decider?.scoreOffsets = [.english: adaptation.scoreOffset(slot: fieldSlot, screen: .english),
                                        .korean: adaptation.scoreOffset(slot: fieldSlot, screen: .korean)]
        if save { UserDefaults.standard.set(try? JSONEncoder().encode(adaptation), forKey: "fieldAdaptation") }
    }

    /// The app the last key went to.
    private var lastKeyApp: String?

    private func readField() {
        // Nothing is asked of an app keyboard-itda stays out of, or of the lock screen.
        guard !inExcludedApp, !monitor.isLocked else { return }
        let kind = ScreenText.focusedFieldKind()
        let slot = Adaptation.slot(app: ScreenText.keyAppID ?? "?", kind: kind)
        guard slot != fieldSlot || kind != fieldKind else { return }
        fieldKind = kind
        fieldSlot = slot
        session.learned = learned.lessons(in: slot)
        applyAdaptation(save: false)
        DevTypingLog.write("입력칸", ["field": slot, "bias": (session.englishBias * 100).rounded() / 100])
    }

    private var excludedCheckedAt: TimeInterval = 0

    /// Keys typed while staying out: still in an app to stay out of? RustDesk forward for a
    /// moment left keyboard-itda off in Ghostty for 16 minutes (2026-12-05): the app asked
    /// at Ghostty's activation still said RustDesk, and nothing asked again.
    private func recheckExcluded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard inExcludedApp, now - excludedCheckedAt >= 0.5 else { return }
        excludedCheckedAt = now
        let was = frontAppID
        refreshExcluded()
        if !inExcludedApp {
            session.contextLost()
            refreshField()
            log.notice("no longer staying out: \(was, privacy: .public) → \(self.frontAppID, privacy: .public)")
            DevTypingLog.write("제외 풀림", ["from": was, "to": frontAppID])
        }
    }

    private func refreshExcluded() {
        let front = ScreenText.keyApp
        // The menu itself brings keyboard-itda forward; the app before it is the one meant.
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            frontAppID = front?.bundleIdentifier ?? ""
            frontAppName = front?.localizedName ?? frontAppID
        }
        let excluded = ExcludedApps.frontmostIsExcluded || disabledApps.contains(frontAppID)
        monitor.isExcluded = excluded
        inExcludedApp = excluded
    }

    // MARK: The switch

    private func switchPressed(at time: TimeInterval) {
        let terminal = ScreenText.frontmostIsTerminal
        let wordBefore = session.buffer.current
        checkGeneration += 1
        lastGenerationBump = "스위치"
        let effects = session.switchPressed(at: time, inTerminal: terminal) {
            terminal ? nil : Self.screenAroundCaret()
        }
        DevTypingLog.write("스위치", ["kind": effects.conversion?.kind.rawValue ?? (effects.toggleSource ? "한/영 전환" : "-"),
                                    "choices": effects.conversion?.choices.map { $0.plan.expectedOnScreen + " → " + $0.plan.insert } ?? [],
                                    "word": wordBefore, "line": String(session.line.beforeCaret.suffix(30))])
        carryOut(effects)
    }

    private func remember(_ keys: String, meant: InputMode) {
        learned.learn(keys, meant: meant)
        learnedChanged()
        log.info("learned a word (\(self.learnedCount) in all)")
    }

    /// Reads the program names off the disk and fixes them as English.
    func readProgramNames() {
        Task.detached(priority: .utility) {
            let names = ProgramNames.scan()
            await MainActor.run { AppModel.shared.applyProgramNames(names) }
        }
    }

    private var scannedProgramNames: Set<String> = []

    private func applyProgramNames(_ names: Set<String>) {
        scannedProgramNames = names
        let excluded = Set(UserDefaults.standard.stringArray(forKey: "programNamesExcluded") ?? [])
        let taken = session.decider?.fix(names.subtracting(excluded)) ?? []
        programNames = taken.sorted()
        log.info("program names: \(taken.count) fixed English of \(names.count)")
    }

    /// Takes a program name out of the fixed list (it stays out after the next scan).
    func excludeProgramName(_ name: String) {
        var excluded = UserDefaults.standard.stringArray(forKey: "programNamesExcluded") ?? []
        excluded.append(name)
        UserDefaults.standard.set(excluded, forKey: "programNamesExcluded")
        applyProgramNames(scannedProgramNames)
    }

    /// A word the person adds by hand: always English, as a learned word.
    func addEnglishWord(_ word: String) {
        let keys = word.trimmingCharacters(in: .whitespaces).lowercased()
        guard !keys.isEmpty, keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { return }
        remember(keys, meant: .english)
    }

    /// Learned words the switch would not teach now go (see TypingSession).
    private func dropLearnedNotWorthKeeping() {
        let drop = session.learnedNotWorthKeeping()
        guard !drop.isEmpty else { return }
        for keys in drop { forget(keys) }
        log.notice("dropped \(drop.count) learned words that make no word")
        DevTypingLog.write("학습 정리", ["dropped": drop])
    }

    func forget(_ keys: String) {
        learned.forget(keys)
        neighbors.forget(keys)
        daily.forget(keys)
        learnedChanged()
    }

    private func learnedChanged() {
        session.learned = learned.lessons(in: fieldSlot)
        session.learnedMixed = learned.mixed
        let here = learned.here.values.flatMap { $0.map { LearnedEntry(keys: $0.key, meant: $0.value) } }
        learnedCount = learned.entries.count + learned.mixed.count + here.count
        let kept = daily.book.kept
        newlyLearned = Set(learned.lessons.everywhere.filter { kept.everywhere[$0.key] != $0.value }.keys)
            .union(learned.here.flatMap { place, words in words.filter { kept.here[place]?[$0.key] != .language($0.value) }.keys })
        learnedList = (learned.entries.map { LearnedEntry(keys: $0.key, meant: $0.value) } + here
            + learned.mixed.map { LearnedEntry(keys: $0.key, meant: .korean, headKeys: $0.value) })
            .sorted { $0.keys < $1.keys }
    }

    func forgetLearnedWords() {
        learned.clear()
        neighbors.clear()
        daily.clear()
        session.switchedOnce = [:]
        session.undoneOnce = [:]
        learnedChanged()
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
        // Only a change of language: apps and the system post the notification for less
        // (a focus change, the same source chosen again), and taking that for a switch cut
        // the word being typed in two, so the switch then took only its end (ㅡ|ㅐㅇ디).
        let mode = inputSources.currentMode
        if mode != lastMode, ProcessInfo.processInfo.systemUptime > ignoreSourceChangesUntil {
            DevTypingLog.write("입력 소스", ["to": mode == .korean ? "한" : mode == .english ? "영" : "-",
                                         "word": session.buffer.current])
            carryOut(session.sourceSwitched(from: lastMode))
        }
        lastMode = mode
        inputMode = inputSources.currentMode
        switch inputSources.currentMode {
        case .korean: sourceName = "한국어 두벌식"
        case .english: sourceName = "영어 (\(InputSources.currentID()?.split(separator: ".").last ?? "?"))"
        case nil: sourceName = "지원 안 함 (\(InputSources.currentID() ?? "?"))"
        }
    }
}

/// A word the switch taught, as Settings lists it.
struct LearnedEntry: Identifiable, Hashable {
    let keys: String
    let meant: InputMode
    /// English for this many keys and Korean after (cps가 for cpsrk); nil for one language.
    var headKeys: Int? = nil
    var id: String { keys }
    /// How the word reads as meant: 것은 for rjtdms meant Korean, cps가 for cpsrk.
    var reading: String {
        if let headKeys { return String(keys.prefix(headKeys)) + TypingSession.reading(String(keys.dropFirst(headKeys)), .korean) }
        return meant == .korean ? TypingSession.reading(keys, .korean) : keys
    }
    /// How it reads otherwise, so the person sees what is no longer converted.
    var other: String {
        if headKeys != nil { return "\(keys)·\(TypingSession.reading(keys, .korean))" }
        return meant == .korean ? keys : TypingSession.reading(keys, .korean)
    }
}
