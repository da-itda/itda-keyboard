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

/// Runs one manual conversion: read the screen, commit, delete, type, switch (spec 6.2).
///
/// The input mode the word was typed in comes from the screen when the app answers through
/// Accessibility, else from TIS. Text is always typed while the app is in English mode:
/// a Korean screen is switched to English first, which also commits the syllable being
/// composed, so Backspace removes whole characters (spec 4.3 risk 2).
@MainActor
final class Converter {
    private let inputSources: InputSources
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "replace")
    var checkScreen = true
    var switchMethod: SwitchMethod = .focusedApp

    /// A word ended by a space stays convertible this long. Spec 7 uses one second for Tab;
    /// a hotkey reached for after reading the word needs longer.
    let window: TimeInterval = 3

    /// How long the app gets to settle into English (and commit) before Backspace reaches it.
    /// Tunable with `defaults write com.keyboarditda.mac commitWaitMs -float 20`.
    private var commitWaitMs: Double {
        UserDefaults.standard.object(forKey: "commitWaitMs") as? Double ?? 20
    }

    init(inputSources: InputSources) {
        self.inputSources = inputSources
    }

    func convert(buffer: WordBuffer, triggeredAt: TimeInterval, done: @escaping (ConversionRecord) -> Void) {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        func finish(_ result: ConversionRecord.Result, plan: ReplacementPlan? = nil, screen: InputMode? = nil,
                    check: ScreenText.Check = .skipped, commitWaited: Double = 0, replaceMs: Double = 0,
                    landed: ScreenText.Check = .skipped) {
            let record = ConversionRecord(
                app: app,
                direction: screen.flatMap { from in plan.map { "\(Self.name(from))→\(Self.name($0.target))" } } ?? "-",
                deleteCount: plan?.deleteCount ?? 0,
                insertCount: plan?.insert.count ?? 0,
                screenCheck: check,
                resultCheck: landed,
                switchMethod: switchMethod.rawValue,
                commitWaitMs: commitWaited,
                replaceMs: replaceMs,
                result: result
            )
            ConversionLog.append(record)
            log.info("conversion \(result.rawValue, privacy: .public) in \(replaceMs, privacy: .public) ms")
            done(record)
        }

        guard let target = buffer.target(now: triggeredAt, window: window) else { return finish(.nothingToConvert) }
        let plans: [(InputMode, ReplacementPlan)] = [InputMode.english, .korean].compactMap { mode in
            ManualConversion.plan(word: target.word, trailing: target.trailing, screen: mode).map { (mode, $0) }
        }
        guard !plans.isEmpty else { return finish(.nothingToConvert) }

        // Which reading is on screen tells the mode the word was typed in. A composing
        // syllable counts as on screen.
        let untrusted = ScreenText.frontmostIsTerminal
        let longest = plans.map(\.1.expectedOnScreen.utf16.count).max()!
        let before = checkScreen && !untrusted ? ScreenText.textBeforeCaret(length: longest) : nil
        let screen: InputMode
        let plan: ReplacementPlan
        let check: ScreenText.Check
        if let before {
            guard let match = plans.first(where: { Self.shows(before, $0.1.expectedOnScreen, typedIn: $0.0) }) else {
                return finish(.screenMismatch, check: .mismatched)
            }
            (screen, plan) = match
            check = .matched
        } else {
            // No Accessibility answer: TIS, which stays right as long as only TSM switches.
            guard let mode = inputSources.currentMode else { return finish(.unsupportedSource) }
            guard let match = plans.first(where: { $0.0 == mode }) else { return finish(.nothingToConvert) }
            (screen, plan) = match
            check = !checkScreen ? .skipped : untrusted ? .untrusted : .unsupported
        }

        let replace = { [self] (commitWaited: Double) in
            EventPoster.backspaces(plan.deleteCount)
            EventPoster.text(plan.insert)
            // The app is in English now, whichever mode the word was typed in.
            if plan.target == .korean { switchSource(to: .korean, from: .english) }
            let replaceMs = (ProcessInfo.processInfo.systemUptime - triggeredAt) * 1000

            // Read back what landed, for the log only; the person sees it anyway.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                let landed: ScreenText.Check
                if untrusted {
                    landed = .untrusted
                } else if let after = ScreenText.textBeforeCaret(length: plan.insert.utf16.count) {
                    landed = after == plan.insert ? .matched : .mismatched
                } else {
                    landed = .unsupported
                }
                finish(.done, plan: plan, screen: screen, check: check, commitWaited: commitWaited,
                       replaceMs: replaceMs, landed: landed)
            }
        }

        if screen == .korean {
            switchSource(to: .english, from: .korean)
            let wait = commitWaitMs
            DispatchQueue.main.asyncAfter(deadline: .now() + wait / 1000) { replace(wait) }
        } else {
            replace(0)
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
