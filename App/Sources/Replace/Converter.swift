import AppKit
import KeyboardItdaEngine
import os

/// How the input source is switched.
///
/// Plain TISSelectInputSource is not offered: on macOS 27 it worked a few times, then left
/// TIS reporting the new source while the focused app kept typing the old one, and in that
/// state the TSM request failed too (probe 2026-10-27, 3/8 and 5/8, then stuck). TSM alone
/// went 32/32 from a clean state; the shortcut 23/24 and it recovers the stuck state.
enum SwitchMethod: String, CaseIterable {
    /// Ask the focused app through its Text Services Manager port (FocusedAppSwitch).
    case focusedApp = "tsm"
    /// Press the system's "previous input source" shortcut (⌃Space).
    case shortcut

    var label: String {
        switch self {
        case .focusedApp: "앱에 직접 요청 (TSM, 기본)"
        case .shortcut: "단축키 흉내 (⌃Space)"
        }
    }
}

/// Runs one replacement: check the screen, commit, delete, type, switch (spec 6.2).
///
/// The caller offers a plan per input mode the word may have been typed in. The screen
/// (Accessibility) picks the one it shows, or TIS when the app does not answer. Text is
/// always typed while the app is in English mode: a Korean screen is switched to English
/// first, which also commits the syllable being composed, so Backspace removes whole
/// characters (spec 4.3 risk 2).
@MainActor
final class Converter {
    enum Kind: String {
        case automatic = "자동"
        case manual = "스위치"
        case undo = "되돌리기"
        case whileTyping = "치는 중"
    }

    /// A word typed in Korean mode that stays Korean (몌ㅑ를 → API를) is fixed without
    /// switching at all: the boundary is let through to commit the syllable, and text events
    /// type English in Korean mode too. Each switch makes macOS draw its input source label
    /// by the caret, so two switches there and back were two for nothing.
    /// Off until checked in real apps; `defaults write com.keyboarditda.mac koreanStaysKorean
    /// -bool true` turns it on.
    static let koreanStaysKorean = UserDefaults.standard.object(forKey: "koreanStaysKorean") as? Bool ?? false

    private let inputSources: InputSources
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "replace")
    var checkScreen = true
    var switchMethod: SwitchMethod = .focusedApp

    /// How long the app gets to settle into English (and commit) before Backspace reaches it.
    /// Tunable with `defaults write com.keyboarditda.mac commitWaitMs -float 20`.
    private var commitWaitMs: Double {
        UserDefaults.standard.object(forKey: "commitWaitMs") as? Double ?? 20
    }
    /// A boundary key is still on its way to the app when the word ends; the screen is read
    /// again after these waits (ms) before it counts as not matching.
    private let screenRetries: [Double] = [0, 10, 20, 40]

    init(inputSources: InputSources) {
        self.inputSources = inputSources
    }

    /// - Parameters:
    ///   - plans: what to do for each input mode the word may have been typed in.
    ///   - replaced: called once the screen has been changed and the source switched, or
    ///     the attempt given up; the caller lets held keys go here.
    ///   - done: the record, and the mode and plan that were carried out (nil if none).
    ///   - composeKeys: keys to press once the source is Korean, after the text.
    ///   - knownScreen: the plans' mode is known (read off the screen or followed from the
    ///     keys), so where the screen cannot be checked, TIS is not asked.
    ///   - startsField: nothing was typed before the word since the caret last moved: in a
    ///     browser that does not say what is selected, it may be the address bar.
    func convert(kind: Kind, plans: [(InputMode, ReplacementPlan)], triggeredAt: TimeInterval,
                 knownScreen: Bool = false, composeKeys: String = "", startsField: Bool = false,
                 replaced: @escaping () -> Void,
                 done: @escaping (ConversionRecord, (InputMode, ReplacementPlan)?) -> Void) {
        let app = ScreenText.keyAppID ?? "?"
        func finish(_ result: ConversionRecord.Result, chosen: (InputMode, ReplacementPlan)? = nil,
                    check: ScreenText.Check = .skipped, commitWaited: Double = 0, replaceMs: Double = 0,
                    landed: ScreenText.Check = .skipped) {
            if chosen == nil || result != .done { replaced() }
            let record = ConversionRecord(
                kind: kind.rawValue,
                app: app,
                direction: chosen.map { "\(Self.name($0.0))→\(Self.name($0.1.target))" } ?? "-",
                deleteCount: chosen?.1.deleteCount ?? 0,
                insertCount: chosen?.1.insert.count ?? 0,
                screenCheck: check,
                resultCheck: landed,
                switchMethod: switchMethod.rawValue,
                commitWaitMs: commitWaited,
                replaceMs: replaceMs,
                result: result
            )
            ConversionLog.append(record)
            log.info("\(kind.rawValue, privacy: .public) \(result.rawValue, privacy: .public) in \(replaceMs, privacy: .public) ms")
            done(record, result == .done ? chosen : nil)
        }

        guard !plans.isEmpty else { return finish(.nothingToConvert) }
        let untrusted = ScreenText.frontmostIsTerminal

        // Which reading is on screen tells the mode the word was typed in. A composing
        // syllable counts as on screen.
        func judge(attempt: Int) {
            let longest = plans.map(\.1.expectedOnScreen.utf16.count).max()!
            // Nothing at all before the caret, just after a word was typed into the field, is
            // a field that does not keep its Accessibility up to date, not a different word:
            // Naver Works' mail editor (an iframe) answered the caret at 0,0 and the text as it
            // was before any typing, so every word was given up (2026-12-18). Such a field is
            // treated as one that does not answer.
            if checkScreen, !untrusted, let before = ScreenText.textBeforeCaret(length: longest) {
                if let match = plans.first(where: { Self.shows(before, $0.1.expectedOnScreen, typedIn: $0.0) }) {
                    return carryOut(match, check: .matched)
                }
                if attempt + 1 < screenRetries.count {
                    let wait = screenRetries[attempt + 1] - screenRetries[attempt]
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait / 1000) { judge(attempt: attempt + 1) }
                    return
                }
                // What was there, for the development log only: why a field never matches
                // (Aside's modal, 2026-11-26).
                DevTypingLog.write(before.isEmpty ? "화면 읽기 비어 있음" : "화면 확인 다름",
                                   ["read": before, "expected": plans.map(\.1.expectedOnScreen)]
                    .merging(ScreenText.focusDescription()) { a, _ in a })
                guard before.isEmpty else { return finish(.screenMismatch, check: .mismatched) }
                // On as for a field with no answer: the keys, else the input source, say
                // which mode the word was typed in.
            }
            if knownScreen, plans.count == 1 {
                let check: ScreenText.Check = !checkScreen ? .skipped : untrusted ? .untrusted : .unsupported
                // The letter that asked for it is still on its way, and nothing on screen says
                // when it has landed: switched first, it came out in the other mode (ㅔㅛㅅh,
                // then three Backspaces left ㅔ). A space lands the same in either mode.
                guard kind == .whileTyping, attempt == 0 else { return carryOut(plans[0], check: check) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { carryOut(plans[0], check: check) }
                return
            }
            // No Accessibility answer: TIS, which stays right as long as only TSM switches.
            guard let mode = inputSources.currentMode else { return finish(.unsupportedSource) }
            guard let match = plans.first(where: { $0.0 == mode }) else { return finish(.nothingToConvert) }
            carryOut(match, check: !checkScreen ? .skipped : untrusted ? .untrusted : .unsupported)
        }

        func carryOut(_ chosen: (InputMode, ReplacementPlan), check: ScreenText.Check) {
            let (screen, plan) = chosen
            let staysKorean = Self.koreanStaysKorean && kind == .automatic && screen == .korean && plan.target == .korean
            // An address bar fills in the rest of an address, selected, as the person types: the
            // first Backspace took that, and a letter of the word stayed (ㅇdri, e디도서 in a
            // browser that tells nothing). Taken first where it may be there.
            // In a browser Delete also goes when nothing is said to be after the caret: it then
            // takes only what may be there unannounced, a suggestion, and nothing of the text.
            let selected = untrusted ? 0 : ScreenText.selectionLength()
            let browser = !untrusted && ScreenText.frontmostIsBrowser
            let nothingAfter = browser && ScreenText.textAfterCaret(length: 1) == ""
            let clearsSelection = selected.map { $0 > 0 } ?? (startsField && browser) || nothingAfter
            // Aside's new tab field, a ProseMirror editor, took one Backspace fewer than sent
            // whenever more than one letter went, and the first letter stayed (ㅜnaver.com,
            // 촘chatgpt.com; 2026-12-09; not its address bar, plain pages, Chrome, Safari or
            // TextEdit). Where the word is all such an editor holds, it is selected whole and
            // typed over. Not in plain fields: in a Chrome page the text typed over went (er.com).
            let wholeField = browser && startsField && plan.deleteCount > 1
                && ScreenText.focusedIsProseMirror()
                && ScreenText.focusedValue()?.trimmingCharacters(in: .whitespacesAndNewlines) == plan.expectedOnScreen
            if browser {
                DevTypingLog.write("지우기 전", ["selected": selected ?? -1, "nothingAfter": nothingAfter,
                                              "startsField": startsField, "delete": clearsSelection,
                                              "wholeField": wholeField])
            }
            // Korean typed where the screen cannot be read (Codex, Claude, other Electron
            // apps): the switch commits the syllable being composed, but late, and a Backspace
            // that comes first takes only its vowel, so the word's first letter stayed (ㅣlogin,
            // reported 10+ times a day, 2026-12-01). Given longer to commit, Backspaces spaced.
            let unreadableKorean = screen == .korean && check == .unsupported
            // Elsewhere in such an editor, a Backspace at a time, each followed by a look at
            // what is left of the word, until none is: whichever one it drops.
            let stepwise = !wholeField && browser && plan.deleteCount > 1 && ScreenText.focusedIsProseMirror()
            let context = stepwise ? ScreenText.textBeforeCaret(length: plan.expectedOnScreen.utf16.count + 40) : nil
            let typeOver = { [self] (commitWaited: Double) in
                EventPoster.text(plan.insert, paced: untrusted)
                // The app is in English now, whichever mode the word was typed in, unless it
                // stayed Korean throughout.
                if plan.target == .korean, !staysKorean { switchSource(to: .korean, from: .english) }
                confirmSource(plan.target)
                let replaceMs = (ProcessInfo.processInfo.systemUptime - triggeredAt) * 1000
                // Keys held meanwhile go out once the app has taken the switch: sent at once,
                // the next word came out in English now and then (상대로 as tkdeofh).
                if screen != plan.target || plan.target == .korean {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) {
                        // A word switched while typed: its last syllable as keys, for the
                        // input method to compose and the next keys to join.
                        EventPoster.keys(composeKeys)
                        replaced()
                    }
                } else {
                    replaced()
                }

                // Read back what landed, for the development log only; the person sees it
                // anyway, and it is one more question to the app.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    let landed: ScreenText.Check
                    if !DevTypingLog.isOn {
                        landed = .skipped
                    } else if untrusted {
                        landed = .untrusted
                    } else if let after = ScreenText.textBeforeCaret(length: plan.insert.utf16.count) {
                        landed = Self.shows(after, plan.insert, typedIn: .english) ? .matched : .mismatched
                    } else {
                        landed = .unsupported
                    }
                    finish(.done, chosen: chosen, check: check, commitWaited: commitWaited,
                           replaceMs: replaceMs, landed: landed)
                }
            }
            let replace = { [self] (commitWaited: Double) in
                if wholeField {
                    EventPoster.selectAll()
                    typeOver(commitWaited)
                } else if stepwise, let context, context.hasSuffix(plan.expectedOnScreen) {
                    if clearsSelection { EventPoster.forwardDelete() }
                    let prefix = String(context.dropLast(plan.expectedOnScreen.count))
                    Self.deleteStepwise(word: plan.expectedOnScreen, after: prefix, window: context.utf16.count,
                                        tries: plan.deleteCount + 3, sent: 0) { typeOver(commitWaited) }
                } else {
                    if clearsSelection { EventPoster.forwardDelete() }
                    EventPoster.backspaces(plan.deleteCount, paced: untrusted || unreadableKorean)
                    typeOver(commitWaited)
                }
            }
            if staysKorean {
                // The boundary that ended the word commits the last syllable on its way.
                let wait = commitWaitMs
                DispatchQueue.main.asyncAfter(deadline: .now() + wait / 1000) { replace(wait) }
            } else if screen == .korean {
                switchSource(to: .english, from: .korean)
                let wait = unreadableKorean ? max(commitWaitMs, 80) : commitWaitMs
                DispatchQueue.main.asyncAfter(deadline: .now() + wait / 1000) { replace(wait) }
            } else {
                replace(0)
            }
        }

        judge(attempt: 0)
    }

    /// The focused app now and then takes the TSM request without switching (probe
    /// 2026-10-27: 2 of 6 switch cases in a row, the next key typed English). Ask again,
    /// this time of the system as well: Codex (2026-11-30) answered every request as done
    /// while the system's source stayed English, so the next word was read as English and
    /// fixed a second time, eating the text before it.
    private func confirmSource(_ mode: InputMode) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [self] in
            guard let current = inputSources.currentMode, current != mode else { return }
            log.notice("input source did not follow; asking again")
            inputSources.select(mode)
            if inputSources.currentMode != mode { inputSources.select(mode, viaFocusedApp: false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                DevTypingLog.write("입력 소스 안 따라옴", [
                    "want": mode == .korean ? "한" : "영",
                    "now": inputSources.currentMode.map { $0 == .korean ? "한" : "영" } ?? "?",
                ])
            }
        }
    }

    /// One Backspace, a look at the field, and again, until nothing of `word` is left after
    /// `prefix` (what was before it): for an editor that drops a Backspace now and then.
    /// Stops, leaving the rest, when the field reads as neither.
    private static func deleteStepwise(word: String, after prefix: String, window: Int, tries: Int, sent: Int,
                                       then: @escaping () -> Void) {
        let now = ScreenText.textBeforeCaret(length: window) ?? ""
        let left = (0...word.count).reversed().first { now.hasSuffix(prefix + String(word.prefix($0))) }
        guard let left, left > 0, tries > 0 else {
            DevTypingLog.write("단계 지우기", ["sent": sent, "word": word, "left": left ?? -1])
            return then()
        }
        EventPoster.backspaces(1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            deleteStepwise(word: word, after: prefix, window: window, tries: tries - 1, sent: sent + 1, then: then)
        }
    }

    private func switchSource(to mode: InputMode, from current: InputMode) {
        switch switchMethod {
        case .focusedApp:
            inputSources.select(mode)
        case .shortcut:
            // The pair is two sources, so "previous" is the other one.
            if mode != current, !EventPoster.previousInputSourceShortcut() {
                log.notice("previous-input-source shortcut is off; using TSM")
                inputSources.select(mode)
            }
        }
    }

    /// Whether `screen` ends with `expected`. English text may differ in case only: apps
    /// capitalise the first word of a sentence (TextEdit turned `dkssud ` into `Dkssud `),
    /// and the replacement is built from the keys, not from the screen, so that is safe.
    private static func shows(_ screen: String, _ expected: String, typedIn mode: InputMode) -> Bool {
        if screen.hasSuffix(expected) { return true }
        return mode == .english && screen.lowercased().hasSuffix(expected.lowercased())
    }

    private static func name(_ mode: InputMode) -> String { mode == .korean ? "한" : "영" }
}
