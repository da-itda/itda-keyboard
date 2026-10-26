import AppKit
import KeyboardItdaEngine
import os

/// How the input source is switched after a conversion. macOS 27 does not reliably make the
/// focused app follow a programmatic switch (spec 4.3 risk 1), so the PoC lets the person
/// compare the methods.
enum SwitchMethod: String, CaseIterable {
    /// Ask the focused app through its Text Services Manager port (FocusedAppSwitch).
    case focusedApp = "tsm"
    /// Plain TISSelectInputSource.
    case tis
    /// Press the system's "previous input source" shortcut (⌃Space).
    case shortcut

    var label: String {
        switch self {
        case .focusedApp: "앱에 직접 요청 (TSM)"
        case .tis: "시스템 API (TIS)"
        case .shortcut: "단축키 흉내 (⌃Space)"
        }
    }
}

/// Runs one manual conversion: commit, read the screen, delete, type, switch (spec 6.2).
///
/// The input mode the word was typed in comes from the screen, not from TIS: after a
/// programmatic switch TIS can name one source while the app types in the other.
@MainActor
final class Converter {
    private let inputSources: InputSources
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "replace")
    var checkScreen = true
    var switchMethod: SwitchMethod = .focusedApp

    /// A word ended by a space stays convertible this long. Spec 7 uses one second for Tab;
    /// a hotkey reached for after reading the word needs longer.
    let window: TimeInterval = 3

    /// How long the app gets to commit a composing syllable before Backspace reaches it.
    /// Tunable with `defaults write com.keyboarditda.mac commitWaitMs -float 40`.
    private var commitWaitMs: Double {
        UserDefaults.standard.object(forKey: "commitWaitMs") as? Double ?? 40
    }

    init(inputSources: InputSources) {
        self.inputSources = inputSources
    }

    func convert(buffer: WordBuffer, triggeredAt: TimeInterval, done: @escaping (ConversionRecord) -> Void) {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        func finish(_ result: ConversionRecord.Result, plan: ReplacementPlan? = nil, screen: InputMode? = nil,
                    check: ScreenText.Check = .skipped, commitWaited: Double = 0, landed: ScreenText.Check = .skipped) {
            let record = ConversionRecord(
                app: app,
                direction: screen.flatMap { from in plan.map { "\(Self.name(from))→\(Self.name($0.target))" } } ?? "-",
                deleteCount: plan?.deleteCount ?? 0,
                insertCount: plan?.insert.count ?? 0,
                screenCheck: check,
                resultCheck: landed,
                switchMethod: switchMethod.rawValue,
                commitWaitMs: commitWaited,
                totalMs: (ProcessInfo.processInfo.systemUptime - triggeredAt) * 1000,
                result: result
            )
            ConversionLog.append(record)
            log.info("conversion \(result.rawValue, privacy: .public) in \(record.totalMs, privacy: .public) ms")
            done(record)
        }

        guard let target = buffer.target(now: triggeredAt, window: window) else { return finish(.nothingToConvert) }
        let plans: [(InputMode, ReplacementPlan)] = [InputMode.english, .korean].compactMap { mode in
            ManualConversion.plan(word: target.word, trailing: target.trailing, screen: mode).map { (mode, $0) }
        }
        guard !plans.isEmpty else { return finish(.nothingToConvert) }

        let replace = { [self] (commitWaited: Double) in
            // Which reading is on screen tells the mode the word was typed in.
            let longest = plans.map(\.1.expectedOnScreen.utf16.count).max()!
            let untrusted = ScreenText.frontmostIsTerminal
            let before = checkScreen && !untrusted ? ScreenText.textBeforeCaret(length: longest) : nil
            let chosen: (InputMode, ReplacementPlan)
            let check: ScreenText.Check
            if let before {
                guard let match = plans.first(where: { before.hasSuffix($0.1.expectedOnScreen) }) else {
                    return finish(.screenMismatch, check: .mismatched, commitWaited: commitWaited)
                }
                chosen = match
                check = .matched
            } else {
                // No Accessibility answer: trust TIS, which is right unless a switch went astray.
                guard let mode = inputSources.currentMode else { return finish(.unsupportedSource) }
                guard let match = plans.first(where: { $0.0 == mode }) else { return finish(.nothingToConvert) }
                chosen = match
                check = !checkScreen ? .skipped : untrusted ? .untrusted : .unsupported
            }
            let (screen, plan) = chosen

            EventPoster.backspaces(plan.deleteCount)
            EventPoster.text(plan.insert)
            // The app was typing in `screen` mode; nothing has switched it yet.
            if plan.target != screen { switchSource(to: plan.target) }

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
                finish(.done, plan: plan, screen: screen, check: check, commitWaited: commitWaited, landed: landed)
            }
        }

        if target.trailing.isEmpty {
            // The word's last syllable may still be composing.
            EventPoster.commitComposition()
            let wait = commitWaitMs
            DispatchQueue.main.asyncAfter(deadline: .now() + wait / 1000) { replace(wait) }
        } else {
            replace(0)
        }
    }

    private func switchSource(to mode: InputMode) {
        switch switchMethod {
        case .focusedApp, .tis:
            inputSources.select(mode, viaFocusedApp: switchMethod == .focusedApp)
        case .shortcut:
            // The pair is two sources, so "previous" is the other one.
            if !EventPoster.previousInputSourceShortcut() {
                log.notice("previous-input-source shortcut is off; falling back to TIS")
                inputSources.select(mode, viaFocusedApp: false)
            }
        }
    }

    private static func name(_ mode: InputMode) -> String { mode == .korean ? "한" : "영" }
}
