import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine
import os

/// The event tap: keeps the word buffer, reports each finished word, and spots the app's own
/// keys.
///
/// Every event is handed straight back except the two ⌃⌥⌘ shortcuts and, while a word is
/// being replaced, the keys typed meanwhile: those are held and sent on afterwards, so they
/// land after the replacement and in its language. Nothing typed is stored beyond the
/// current word, and nothing is written anywhere (spec 13).
@MainActor
final class KeyMonitor {
    /// Marks the events the app posts itself, so the tap does not read them back.
    nonisolated static let injectedMarker: Int64 = 0x4B49_5444
    static let caretKeys: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
                                      kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown]

    var onConvert: ((_ triggeredAt: TimeInterval) -> Void)?
    /// The word being typed changed (empty when it ended or was dropped); for the preview.
    var onWordChanged: ((_ current: String) -> Void)?
    /// Backspace went through to the app; the word being typed before it.
    var onBackspace: ((_ wordBefore: String) -> Void)?
    /// The caret was moved by an arrow-like key (its key code; with Shift, a selection) or
    /// by a click (nil). `wordBefore` is the word that was being typed.
    var onCaretMoved: ((_ keyCode: Int?, _ shift: Bool, _ wordBefore: String) -> Void)?
    /// A space or punctuation ended a word. Return true to hold the keys that follow
    /// until `releaseHeld()`: the word is about to be replaced.
    var onWordEnded: ((_ word: String, _ trailing: String) -> Bool)?
    var onReset: (() -> Void)?
    /// The caret may have moved (click, arrow key, shortcut): what came before is unknown.
    var onContextLost: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var isPaused = false
    /// The frontmost app is one keyboard-itda stays out of (ExcludedApps).
    var isExcluded = false
    /// The input source the word is being typed in; Backspace means one key only in
    /// English mode.
    var screenMode: () -> InputMode? = { nil }

    private(set) var buffer = WordBuffer()
    /// Counts every key that reached the buffer, so a caller can tell whether anything was
    /// typed since a given moment.
    private(set) var typedCount = 0
    private var tap: CFMachPort?
    private var held: [CGEvent] = []
    private var holdingSince: TimeInterval?
    /// Held keys are let go after this long whatever happens (spec 6.2: 200 ms limit).
    private let holdLimit: TimeInterval = 0.3
    private var rightCommandDownAt: TimeInterval?
    private var keyPressedWithRightCommand = false
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "capture")

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Fails until Accessibility is granted; the caller retries.
    func start() -> Bool {
        if tap != nil { return true }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyMonitorCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        log.info("event tap started")
        return true
    }

    func resetBuffer() {
        buffer.reset()
        onWordChanged?("")
    }

    /// Sends the keys held during a replacement, in the order they were typed. They come
    /// back through the tap as ordinary keys.
    func releaseHeld() {
        holdingSince = nil
        let events = held
        held.removeAll()
        for event in events { event.post(tap: .cghidEventTap) }
    }

    /// Holds the event while a replacement runs; false when not holding.
    private func hold(_ event: CGEvent) -> Bool {
        guard let since = holdingSince else { return false }
        if let copy = event.copy() { held.append(copy) }
        if ProcessInfo.processInfo.systemUptime - since > holdLimit {
            // This key goes out behind the ones held before it, never ahead of them.
            log.notice("held keys released after the time limit")
            releaseHeld()
        }
        return true
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            buffer.reset()
            log.notice("event tap re-enabled after \(type.rawValue)")
            return pass
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // A click does not move a terminal's cursor (a shell, Claude Code's input), so
            // the word before it is still there for the switch.
            if ScreenText.frontmostIsTerminal { return pass }
            buffer.reset()
            onContextLost?()
            onCaretMoved?(nil, false, "")
            return pass
        case .flagsChanged:
            watchRightCommand(event)
            return pass
        case .keyDown:
            break
        case .keyUp:
            if event.getIntegerValueField(.eventSourceUserData) == Self.injectedMarker { return pass }
            return hold(event) ? nil : pass
        default:
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.injectedMarker { return pass }
        if hold(event) { return nil }

        let flags = event.flags
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if rightCommandDownAt != nil { keyPressedWithRightCommand = true }

        // ⌃⌥⌘R resets everything, ⌃⌥⌘P pauses (spec 10.1 item 8). Both are swallowed.
        let shortcut: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        if flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]) == shortcut {
            if keyCode == kVK_ANSI_R { onReset?(); return nil }
            if keyCode == kVK_ANSI_P { onTogglePause?(); return nil }
        }

        if isPaused || isExcluded || IsSecureEventInputEnabled() || !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
            || flags.contains(.maskAlphaShift) {
            buffer.reset()
            // ⌃Space switches the input source: a new word starts, but the sentence goes on,
            // and the word before still tells whether a particle may follow (ghostty가).
            let switchesSource = keyCode == kVK_Space && flags.contains(.maskControl) && !flags.contains(.maskCommand)
            if !switchesSource { onContextLost?() }
            onWordChanged?("")
            return pass
        }

        typedCount += 1
        switch USKeyboard.action(keyCode: keyCode, shift: flags.contains(.maskShift)) {
        case .type(let character):
            buffer.type(character)
        case .boundary(let character):
            buffer.boundary(character, at: ProcessInfo.processInfo.systemUptime)
            // The boundary itself goes through; whatever is typed after it waits.
            if let ended = buffer.ended, onWordEnded?(ended.word, ended.trailing) == true {
                holdingSince = ProcessInfo.processInfo.systemUptime
            }
        case .backspace:
            let before = buffer.current
            if screenMode() == .english { buffer.backspace() } else { buffer.reset() }
            onBackspace?(before)
        case .reset:
            let before = buffer.current
            buffer.reset()
            if Self.caretKeys.contains(keyCode) {
                // The sentence is still there; the app follows the caret (AppModel).
                onCaretMoved?(keyCode, flags.contains(.maskShift), before)
                return pass
            }
            onContextLost?()
        }
        onWordChanged?(buffer.current)
        return pass
    }

    /// Right ⌘ pressed and released on its own, within half a second, is the manual
    /// conversion key (spec 7, alternative keys).
    private func watchRightCommand(_ event: CGEvent) {
        guard Int(event.getIntegerValueField(.keyboardEventKeycode)) == kVK_RightCommand else {
            keyPressedWithRightCommand = true
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if event.flags.contains(.maskCommand) {
            rightCommandDownAt = now
            keyPressedWithRightCommand = false
        } else if let downAt = rightCommandDownAt {
            rightCommandDownAt = nil
            if !keyPressedWithRightCommand, now - downAt < 0.5, !isPaused, !isExcluded {
                // Act after the tap has handed this event back.
                DispatchQueue.main.async { [weak self] in self?.onConvert?(now) }
            }
        }
    }
}

private func keyMonitorCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<KeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    // The tap's run loop source is on the main run loop.
    return MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
}
